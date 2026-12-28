using OculusAgent;

const string REMOTE = "git@github.com:octo/repo.git";

// The case's home, its runtime folder, and a checkout in the home
string home;
string checkout;

void remove_tree (string path) {
    if (FileUtils.test (path, FileTest.IS_DIR) && !FileUtils.test (path, FileTest.IS_SYMLINK)) {
        try {
            var dir = Dir.open (path);
            unowned string? name;
            while ((name = dir.read_name ()) != null) remove_tree (Path.build_filename (path, name));
        } catch (FileError e) {
            error (e.message);
        }
    }
    assert_cmpint (FileUtils.remove (path), CompareOperator.EQ, 0);
}

void put (string path, string text) {
    assert_cmpint (DirUtils.create_with_parents (Path.get_dirname (path), 0700), CompareOperator.EQ, 0);
    try {
        FileUtils.set_contents (path, text);
    } catch (FileError e) {
        error (e.message);
    }
}

string ask_link (string dir, string repo = REMOTE, string prompt = "Help me with this.\nThanks") {
    return "oculus-agent://ask?dir=%s&repo=%s&prompt=%s".printf (
        Uri.escape_string (dir, null, false), Uri.escape_string (repo, null, false),
        Uri.escape_string (prompt, null, false));
}

void test_accepted () {
    var request = Request.from_url (ask_link (checkout));
    assert_nonnull (request);
    assert_cmpstr (request.directory, CompareOperator.EQ, checkout);
    assert_cmpstr (request.prompt, CompareOperator.EQ, "Help me with this.\nThanks");
}

void test_agent () {
    assert_null (Request.from_url (ask_link (checkout)).agent);
    assert_cmpstr (Request.from_url (ask_link (checkout) + "&agent=codex").agent, CompareOperator.EQ, "codex");
    foreach (var bad in new string[] { "--auto", "Codex", "a%20b", "..%2Fx" }) {
        assert_null (Request.from_url (ask_link (checkout) + "&agent=" + bad));
    }
}

void test_worktree () {
    var tree = Path.build_filename (home, "tree");
    put (Path.build_filename (tree, ".git"), "gitdir: ../repo/.git/worktrees/tree\n");
    put (Path.build_filename (checkout, ".git/worktrees/tree/commondir"), "../..\n");
    assert_nonnull (Request.from_url (ask_link (tree)));
}

void test_folders_refused () {
    var plain = Path.build_filename (home, "plain");
    assert_cmpint (DirUtils.create (plain, 0700), CompareOperator.EQ, 0);
    put (Path.build_filename (home, "file/.git"), "not a link\n");
    put (Path.build_filename (home, ".git/config"), "[remote \"origin\"]\n\turl = " + REMOTE + "\n");
    var outside = Path.build_filename (Path.get_dirname (home), "outside");
    put (Path.build_filename (outside, ".git/config"), "[remote \"origin\"]\n\turl = " + REMOTE + "\n");
    assert_cmpint (FileUtils.symlink (outside, Path.build_filename (home, "sneaky")), CompareOperator.EQ, 0);

    foreach (var dir in new string[] {
        plain, home, outside, Path.build_filename (home, "sneaky"), Path.build_filename (home, "file"),
        Path.build_filename (home, "missing"), "repo"
    }) {
        assert_null (Request.from_url (ask_link (dir)));
    }
    assert_null (Request.from_url (ask_link (checkout, "git@github.com:octo/other.git")));
}

void test_messages_refused () {
    foreach (var prompt in new string[] {
        "", "--dangerously-skip-permissions", "/clear", "!rm -rf ~", "Hidden\x1b[2Jtext", "Over\rwritten",
        "Re\xe2\x80\xaeordered", "Line\xe2\x80\xa8separator", string.nfill (Request.MOST_TEXT + 1, 'a')
    }) {
        assert_null (Request.from_url (ask_link (checkout, REMOTE, prompt)));
    }
}

void test_links_refused () {
    foreach (var url in new string[] {
        "oculus-agent://ask", "oculus-agent://ask?dir=/x", "https://ask?dir=/x&repo=y&prompt=z",
        "oculus-agent://cabinet?dir=/x&repo=y&prompt=z", "nonsense"
    }) {
        assert_null (Request.from_url (url));
    }
    assert_true (Request.is_ask (ask_link (checkout)));
    assert_false (Request.is_ask ("oculus-agent://cabinet?dir=/x"));
}

void test_kept_once () {
    try {
        var url = ask_link (checkout);
        var path = Request.keep (url);
        var argv = Request.terminal_argv ("term", path);
        string[] words;
        assert_true (Shell.parse_argv (argv[2], out words));
        assert_cmpstr (words[1], CompareOperator.EQ, "--request");
        assert_cmpstr (words[2], CompareOperator.EQ, path);
        assert_cmpstr (Request.take (path), CompareOperator.EQ, url);
        assert_null (Request.take (path));
    } catch (Error e) {
        error (e.message);
    }
    // Only a kept link is read, and nothing else is removed
    var other = Path.build_filename (home, "keep-me");
    put (other, "x");
    assert_null (Request.take (other));
    assert_true (FileUtils.test (other, FileTest.EXISTS));
}

int main (string[] args) {
    // The home and runtime folder are read once, so one of each serves every case
    try {
        var work = Posix.realpath (DirUtils.make_tmp ("request-test-XXXXXX"));
        home = Path.build_filename (work, "home");
        checkout = Path.build_filename (home, "repo");
        Environment.set_variable ("HOME", home, true);
        Environment.set_variable ("XDG_RUNTIME_DIR", Path.build_filename (work, "run"), true);
        put (Path.build_filename (checkout, ".git/config"),
            "[core]\n\turl = nope\n[remote \"origin\"]\n\turl = " + REMOTE + "\n");
        Test.init (ref args);
        Test.add_func ("/request/accepted", test_accepted);
        Test.add_func ("/request/worktree", test_worktree);
        Test.add_func ("/request/agent", test_agent);
        Test.add_func ("/request/folders-refused", test_folders_refused);
        Test.add_func ("/request/messages-refused", test_messages_refused);
        Test.add_func ("/request/links-refused", test_links_refused);
        Test.add_func ("/request/kept-once", test_kept_once);
        var status = Test.run ();
        remove_tree (work);
        return status;
    } catch (FileError e) {
        error (e.message);
    }
}
