using OculusAgent;

// The case's home, and the Cabinet in it
string home;
string cabinet;

void remove_tree (string path) {
    if (FileUtils.test (path, FileTest.IS_DIR) && !FileUtils.test (path, FileTest.IS_SYMLINK)) {
        try {
            var dir = Dir.open (path);
            unowned string? name;
            while ((name = dir.read_name ()) != null) {
                remove_tree (Path.build_filename (path, name));
            }
        } catch (FileError e) {
            error (e.message);
        }
    }
    assert_cmpint (FileUtils.remove (path), CompareOperator.EQ, 0);
}

string make_folder (string parent, string name) {
    var path = Path.build_filename (parent, name);
    assert_cmpint (DirUtils.create (path, 0700), CompareOperator.EQ, 0);
    return path;
}

string link_to (string folder) {
    return "oculus-agent://cabinet?dir=%s".printf (Uri.escape_string (folder, null, false));
}

// What Terminal is given: -e and the whole command as one string
string command_for (string url) {
    var argv = Cabinet.terminal_argv ("term", url);
    assert_nonnull (argv);
    assert_cmpint (argv.length, CompareOperator.EQ, 3);
    assert_cmpstr (argv[0], CompareOperator.EQ, "term");
    assert_cmpstr (argv[1], CompareOperator.EQ, "-e");
    return argv[2];
}

// The words a shell makes of the command: the program, the option and a link that still names the folder
void assert_inert (string folder, string url) {
    var command = command_for (url);
    string[] words = {};
    try {
        assert_true (Shell.parse_argv (command, out words));
    } catch (ShellError e) {
        error (e.message);
    }
    assert_cmpint (words.length, CompareOperator.EQ, 3);
    assert_cmpstr (words[0], CompareOperator.EQ, "oculus-agent");
    assert_cmpstr (words[1], CompareOperator.EQ, "--url");
    assert_cmpstr (Cabinet.folder_from_url (words[2]), CompareOperator.EQ, folder);
    // Nothing of the folder's name reaches the shell unescaped, nor anything that would act as a key press
    foreach (var unsafe in new string[] { "\n", ";", "$", "`", "&", "|", " touch" }) {
        assert_false (unsafe in words[2]);
    }
    assert_false ("\n" in command);
}

void test_argv () {
    var folder = make_folder (cabinet, "snake");
    assert_cmpstr (command_for (link_to (folder)), CompareOperator.EQ,
        "oculus-agent --url %s".printf (Shell.quote (link_to (folder))));
}

void test_quoting () {
    foreach (var name in new string[] { "a game", "x'; touch pwned; '", "$(touch pwned)", "`touch pwned`", "two\nlines" }) {
        var folder = make_folder (cabinet, name);
        assert_inert (folder, link_to (folder));
    }
}

void test_extra_parameters_are_dropped () {
    var folder = make_folder (cabinet, "pong");
    assert_inert (folder, link_to (folder) + "&x=';touch pwned;'");
}

void test_outside () {
    var folder = make_folder (cabinet, "tetris");
    foreach (var url in new string[] {
        link_to (Path.get_dirname (cabinet)),
        link_to (cabinet),
        link_to (folder + "/../.."),
        link_to (Path.build_filename (cabinet, "missing")),
        "https://cabinet?dir=%s".printf (folder),
        "oculus-agent://cabinet",
        "oculus-agent://cabinet?other=1",
        "nonsense"
    }) {
        assert_null (Cabinet.terminal_argv ("term", url));
    }
}

void set_up (void* fixture) {
    try {
        home = DirUtils.make_tmp ("cabinet-test-XXXXXX");
        cabinet = make_folder (home, "Cabinet");
        // Links are resolved before they are compared, the temporary folder may be behind one
        cabinet = Posix.realpath (cabinet);
    } catch (FileError e) {
        error (e.message);
    }
    Environment.set_variable ("OCULUS_AGENT_CABINET_DIR", cabinet, true);
}

void tear_down (void* fixture) {
    Environment.unset_variable ("OCULUS_AGENT_CABINET_DIR");
    remove_tree (home);
}

int main (string[] args) {
    Test.init (ref args);
    var suite = new TestSuite ("cabinet");
    var open = new TestSuite ("open");
    open.add (new TestCase ("argv", set_up, (fixture) => test_argv (), tear_down));
    open.add (new TestCase ("quoting", set_up, (fixture) => test_quoting (), tear_down));
    open.add (new TestCase ("extra-parameters", set_up, (fixture) => test_extra_parameters_are_dropped (), tear_down));
    open.add (new TestCase ("outside", set_up, (fixture) => test_outside (), tear_down));
    suite.add_suite ((owned) open);
    TestSuite.get_root ().add_suite ((owned) suite);
    return Test.run ();
}
