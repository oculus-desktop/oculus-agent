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
    assert_false (available ());
    sandbox.strata.appear ();
    assert_true (available ());
}

// Installed while the launcher waits: the bus has to be asked to look again
void test_available_when_activatable () {
    Environment.set_variable ("OCULUS_AGENT_STRATA_NAME", "test.Activatable", true);
    assert_false (available ());
    add_activatable ("test.Activatable");
    assert_true (available ());
    Environment.unset_variable ("OCULUS_AGENT_STRATA_NAME");
}

void test_take () {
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
    sandbox.strata.appear ();
    var folder = Path.build_filename (sandbox.home, "proj");
    DirUtils.create (folder, 0700);
    var kept = undo (folder);
    assert_call ("Restore snap-1 proj");
    assert_cmpint (kept.length, CompareOperator.EQ, 1);
    assert_cmpstr (kept[0], CompareOperator.EQ, Path.build_filename (sandbox.home, "proj (before restore)"));
}

void test_undo_home () {
    sandbox.strata.appear ();
    var kept = undo (sandbox.home);
    assert_call ("ListDirectory snap-1 ''");
    assert_call ("Restore snap-1 docs");
    assert_call ("Restore snap-1 old");
    assert_null (sandbox.strata.methods.calls.try_pop ());
    assert_cmpint (kept.length, CompareOperator.EQ, 2);
}

void set_up (void* fixture) {
    sandbox.reset ();
}

void tear_down (void* fixture) {
    sandbox.reset ();
}

int main (string[] args) {
    Test.init (ref args);
    sandbox = new Sandbox ();
    var suite = new TestSuite ("snapshot");
    suite.add (new TestCase ("take", set_up, (fixture) => test_take (), tear_down));
    var available_suite = new TestSuite ("available");
    available_suite.add (new TestCase ("running", set_up, (fixture) => test_available_when_running (), tear_down));
    available_suite.add (new TestCase ("activatable", set_up, (fixture) => test_available_when_activatable (), tear_down));
    suite.add_suite ((owned) available_suite);
    var take_suite = new TestSuite ("take");
    take_suite.add (new TestCase ("errors", set_up, (fixture) => test_take_errors (), tear_down));
    suite.add_suite ((owned) take_suite);
    var undo_suite = new TestSuite ("undo");
    undo_suite.add (new TestCase ("folder", set_up, (fixture) => test_undo_folder (), tear_down));
    undo_suite.add (new TestCase ("home", set_up, (fixture) => test_undo_home (), tear_down));
    suite.add_suite ((owned) undo_suite);
    TestSuite.get_root ().add_suite ((owned) suite);
    var status = Test.run ();
    sandbox.close ();
    return status;
}
