using OculusAgent.Tasks;

string make_dir () {
    try {
        return DirUtils.make_tmp ("task-parts-XXXXXX");
    } catch (FileError e) {
        error (e.message);
    }
}

void put (string path, string text) {
    try {
        DirUtils.create_with_parents (Path.get_dirname (path), 0700);
        FileUtils.set_contents (path, text);
    } catch (FileError e) {
        error (e.message);
    }
}

void test_firewall () {
    var rules = firewall ({ "203.0.113.0/24", "2001:db8:5::/64" });
    assert_true ("127.0.0.0/8" in rules);
    assert_true ("192.168.0.0/16, 224.0.0.0/4, 203.0.113.0/24 }" in rules);
    assert_true ("ff00::/8, 2001:db8:5::/64 }" in rules);
    assert_true ("ip daddr " + DNS + " udp dport 53 accept" in rules);
}

void test_local_prefixes () {
    var found = local_prefixes ("""[
        {"dst":"default","gateway":"192.168.1.254"},
        {"dst":"192.168.1.0/24","dev":"eth0"},
        {"dst":"203.0.113.0/24","dev":"eth1"},
        {"dst":"198.51.100.0/24","gateway":"192.168.1.254"},
        {"dst":"2001:db8:5::/64","dev":"eth0"},
        {"dst":"fe80::/64","dev":"eth0"}
    ]""");
    assert_cmpstrv (found, { "203.0.113.0/24", "2001:db8:5::/64" });
}

void test_secrets () {
    var found = secrets_in ("""{"claudeAiOauth":{"accessToken":"sk-ant-0123456789abcdef","expiresAt":1}}""");
    assert_cmpstrv (found, { "sk-ant-0123456789abcdef" });
    var agy = "go-keyring-base64:" + Base64.encode ("""{"token":{"access_token":"ya29.0123456789abcdef"}}""".data);
    assert_true ("ya29.0123456789abcdef" in secrets_in (agy));
    assert_cmpstr (redact ("got sk-ant-0123456789abcdef.", found), CompareOperator.EQ, "got [removed].");
}

void test_collect () {
    var dir = make_dir ();
    var folder = Path.build_filename (dir, "out");
    put (Path.build_filename (folder, "a.json"), "token SECRET-TOKEN-VALUE here");
    put (Path.build_filename (dir, "private"), "not for the app");
    FileUtils.symlink (Path.build_filename (dir, "private"), Path.build_filename (folder, "link"));
    DirUtils.create (Path.build_filename (folder, "sub"), 0700);
    try {
        var files = collect (folder, { "SECRET-TOKEN-VALUE" });
        assert_cmpint (files.length, CompareOperator.EQ, 1);
        assert_cmpstr (files[0].name, CompareOperator.EQ, "a.json");
        assert_cmpmem (files[0].data, "token [removed] here".data);
    } catch (Error e) {
        error (e.message);
    }
    remove_tree (dir);
}

// A link in a job's folder is removed, not followed
void test_remove_tree () {
    var dir = make_dir ();
    var keep = Path.build_filename (dir, "keep", "file");
    put (keep, "kept");
    var job = Path.build_filename (dir, "job");
    put (Path.build_filename (job, "work", "x"), "x");
    FileUtils.symlink (Path.get_dirname (keep), Path.build_filename (job, "link"));
    FileUtils.chmod (Path.build_filename (job, "work"), 0);
    remove_tree (job);
    assert_false (FileUtils.test (job, FileTest.EXISTS));
    assert_true (FileUtils.test (keep, FileTest.EXISTS));
    remove_tree (dir);
}

void test_host_path () {
    var dir = make_dir ();
    Environment.set_variable ("HOME", dir, true);
    var real = Path.build_filename (dir, ".var/app/org.example.App/cache/tmp/job");
    DirUtils.create_with_parents (real, 0700);
    var fd = Posix.open (real, Posix.O_RDONLY);
    assert_cmpstr (host_path (real, fd, "org.example.App"), CompareOperator.EQ, real);
    // As the app names it
    assert_cmpstr (host_path ("/var/tmp/job", fd, "org.example.App"), CompareOperator.EQ, real);
    // Another app's folder of the same name is not it
    assert_null (host_path ("/var/tmp/job", fd, "org.example.Other"));
    // A name that stands for another folder here
    assert_null (host_path (dir, fd, "org.example.App"));
    Posix.close (fd);
    remove_tree (dir);
}

int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/task-parts/firewall", test_firewall);
    Test.add_func ("/task-parts/local-prefixes", test_local_prefixes);
    Test.add_func ("/task-parts/secrets", test_secrets);
    Test.add_func ("/task-parts/collect", test_collect);
    Test.add_func ("/task-parts/remove-tree", test_remove_tree);
    Test.add_func ("/task-parts/host-path", test_host_path);
    return Test.run ();
}
