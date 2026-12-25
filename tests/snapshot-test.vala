using OculusAgent;

Sandbox sandbox;

void assert_call (string expected) {
    var call = sandbox.strata.methods.calls.try_pop ();
    assert_cmpstr (call, CompareOperator.EQ, expected);
}

bool available () {
    try {
        return Snapshot.available ();
    } catch (Error e) {
        error (e.message);
    }
}

void add_activatable (string name) {
    try {
        FileUtils.set_contents (Path.build_filename (sandbox.services, name + ".service"),
                                "[D-BUS Service]\nName=%s\nExec=/bin/false\n".printf (name));
    } catch (FileError e) {
        error (e.message);
    }
}

void test_available_when_running () {
    sandbox.strata.reset ();
    assert_false (available ());
    sandbox.strata.appear ();
    assert_true (available ());
}

// Installed while the launcher waits: the bus has to be asked to look again
void test_available_when_activatable () {
    sandbox.strata.reset ();
    Environment.set_variable ("OCULUS_AGENT_STRATA_NAME", "test.Activatable", true);
    assert_false (available ());
    add_activatable ("test.Activatable");
    assert_true (available ());
    Environment.unset_variable ("OCULUS_AGENT_STRATA_NAME");
}

void test_take () {
    sandbox.strata.reset ();
    sandbox.strata.appear ();
    try {
        assert_cmpstr (Snapshot.take ("Before a test session"), CompareOperator.EQ, "snap-1");
    } catch (Error e) {
        error (e.message);
    }
    assert_call ("CreateSnapshot Before a test session");
}

void assert_take_fails (string contains, DBusError? code) {
    try {
        Snapshot.take ("c");
        assert_not_reached ();
    } catch (Error e) {
        if (code != null) assert_true (e.matches (code.domain, code.code));
        assert_true (contains in e.message);
    }
}

void test_take_errors () {
    sandbox.strata.reset ();
    assert_take_fails ("", new DBusError.SERVICE_UNKNOWN (""));
    sandbox.strata.appear ();
    sandbox.strata.methods.refuse = "Not done: this needs your password";
    assert_take_fails ("this needs your password", null);
    sandbox.strata.methods.refuse = "";
    sandbox.strata.methods.too_old = true;
    assert_take_fails ("", new DBusError.UNKNOWN_METHOD (""));
}

string[] undo (string target) {
    try {
        return Snapshot.undo ("snap-1", target);
    } catch (Error e) {
        error (e.message);
    }
}

void test_undo_folder () {
    sandbox.strata.reset ();
    sandbox.strata.appear ();
    var folder = Path.build_filename (sandbox.home, "proj");
    DirUtils.create (folder, 0700);
    var kept = undo (folder);
    assert_call ("Restore snap-1 proj");
    assert_cmpint (kept.length, CompareOperator.EQ, 1);
    assert_cmpstr (kept[0], CompareOperator.EQ, Path.build_filename (sandbox.home, "proj (before restore)"));
}

void test_undo_home () {
    sandbox.strata.reset ();
    sandbox.strata.appear ();
    var kept = undo (sandbox.home);
    assert_call ("ListDirectory snap-1 ''");
    assert_call ("Restore snap-1 docs");
    assert_call ("Restore snap-1 old");
    assert_null (sandbox.strata.methods.calls.try_pop ());
    assert_cmpint (kept.length, CompareOperator.EQ, 2);
}

int main (string[] args) {
    Test.init (ref args);
    sandbox = new Sandbox ();
    Test.add_func ("/snapshot/available/running", test_available_when_running);
    Test.add_func ("/snapshot/available/activatable", test_available_when_activatable);
    Test.add_func ("/snapshot/take", test_take);
    Test.add_func ("/snapshot/take/errors", test_take_errors);
    Test.add_func ("/snapshot/undo/folder", test_undo_folder);
    Test.add_func ("/snapshot/undo/home", test_undo_home);
    var status = Test.run ();
    sandbox.close ();
    return status;
}
