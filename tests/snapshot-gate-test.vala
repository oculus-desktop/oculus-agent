using OculusAgent;

Sandbox sandbox;

// Stands in for the person: answers as told, and records what was asked and said
class Person : SnapshotPerson {
    public bool at_terminal = true;
    public bool says_yes = true;
    public bool software_opens = true;
    public int questions = 0;
    public int waits = 0;
    public string opened = "";
    public string said = "";
    // What happens in Software before Enter is pressed: "install", "update" or nothing
    public string does = "";

    public override bool interactive () {
        return at_terminal;
    }

    public override bool ask (string question) {
        questions++;
        return says_yes;
    }

    public override void open_software (string uri) throws Error {
        if (!software_opens) throw new IOError.NOT_SUPPORTED ("Nothing opens it");
        opened = uri;
    }

    public override void wait_for_enter (string prompt) {
        waits++;
        if (does == "install") sandbox.strata.appear ();
        if (does == "update") sandbox.strata.methods.too_old = false;
    }

    public override void say (string line) {
        said += line + "\n";
    }
}

SnapshotGate.Outcome enter (Person person, bool from_app, out string? snapshot, string? directory = null) {
    return new SnapshotGate (person, "Test Agent", from_app).enter (directory ?? sandbox.home, out snapshot);
}

// Without a snapshot an app's link starts the agent asking, and --auto does not start it
void assert_without (Person person, bool from_app, string reason, string? directory = null) {
    string? snapshot;
    var outcome = enter (person, from_app, out snapshot, directory);
    assert_true (outcome == (from_app ? SnapshotGate.Outcome.ASK : SnapshotGate.Outcome.REFUSE));
    assert_null (snapshot);
    assert_true (reason in person.said);
    assert_true ((from_app ? "asking for your approval" : "--no-snapshot") in person.said);
}

void assert_snapshot (Person person, bool from_app) {
    string? snapshot;
    assert_true (enter (person, from_app, out snapshot) == SnapshotGate.Outcome.SNAPSHOT);
    assert_cmpstr (snapshot, CompareOperator.EQ, "snap-1");
    assert_cmpstr (sandbox.strata.methods.calls.try_pop (), CompareOperator.EQ, "CreateSnapshot Before a Test Agent session");
}

delegate void Scenario (bool from_app);

void both (Scenario scenario) {
    foreach (var from_app in new bool[] { true, false }) {
        sandbox.strata.reset ();
        scenario (from_app);
    }
}

void test_present () {
    both ((from_app) => {
        sandbox.strata.appear ();
        var person = new Person ();
        assert_snapshot (person, from_app);
        assert_cmpint (person.questions, CompareOperator.EQ, 0);
    });
}

void test_outside_home () {
    both ((from_app) => {
        sandbox.strata.appear ();
        assert_without (new Person (), from_app, "outside your home folder", sandbox.services);
        assert_null (sandbox.strata.methods.calls.try_pop ());
    });
}

void test_missing_no_terminal () {
    both ((from_app) => {
        var person = new Person () { at_terminal = false };
        assert_without (person, from_app, "not installed");
        assert_cmpint (person.questions, CompareOperator.EQ, 0);
        assert_cmpstr (person.opened, CompareOperator.EQ, "");
    });
}

void test_offer_declined () {
    both ((from_app) => {
        var person = new Person () { says_yes = false };
        assert_without (person, from_app, "not installed");
        assert_cmpint (person.questions, CompareOperator.EQ, 1);
        assert_cmpstr (person.opened, CompareOperator.EQ, "");
    });
}

void test_software_will_not_open () {
    both ((from_app) => {
        var person = new Person () { software_opens = false };
        assert_without (person, from_app, "Could not open Software");
        assert_cmpint (person.waits, CompareOperator.EQ, 0);
    });
}

void test_offer_installed () {
    both ((from_app) => {
        var person = new Person () { does = "install" };
        assert_snapshot (person, from_app);
        assert_cmpstr (person.opened, CompareOperator.EQ, "appstream://com.oculusdesktop.strata");
        assert_cmpint (person.waits, CompareOperator.EQ, 1);
    });
}

void test_offer_still_missing () {
    both ((from_app) => {
        var person = new Person ();
        assert_without (person, from_app, "not installed");
        assert_cmpint (person.waits, CompareOperator.EQ, 1);
    });
}

void test_too_old () {
    both ((from_app) => {
        sandbox.strata.appear ();
        sandbox.strata.methods.too_old = true;
        var person = new Person ();
        assert_without (person, from_app, "needs an update");
        assert_cmpint (person.questions, CompareOperator.EQ, 1);
    });
}

void test_updated () {
    both ((from_app) => {
        sandbox.strata.appear ();
        sandbox.strata.methods.too_old = true;
        var person = new Person () { does = "update" };
        string? snapshot;
        assert_true (enter (person, from_app, out snapshot) == SnapshotGate.Outcome.SNAPSHOT);
        assert_cmpstr (snapshot, CompareOperator.EQ, "snap-1");
    });
}

void test_snapshot_fails () {
    both ((from_app) => {
        sandbox.strata.appear ();
        sandbox.strata.methods.refuse = "Not done: this needs your password";
        var person = new Person ();
        assert_without (person, from_app, "Could not take a snapshot: Not done: this needs your password.");
        assert_cmpint (person.questions, CompareOperator.EQ, 0);
    });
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
    var suite = new TestSuite ("gate");
    suite.add (new TestCase ("present", set_up, (fixture) => test_present (), tear_down));
    suite.add (new TestCase ("outside-home", set_up, (fixture) => test_outside_home (), tear_down));
    suite.add (new TestCase ("too-old", set_up, (fixture) => test_too_old (), tear_down));
    suite.add (new TestCase ("updated", set_up, (fixture) => test_updated (), tear_down));
    suite.add (new TestCase ("snapshot-fails", set_up, (fixture) => test_snapshot_fails (), tear_down));
    var missing = new TestSuite ("missing");
    missing.add (new TestCase ("no-terminal", set_up, (fixture) => test_missing_no_terminal (), tear_down));
    missing.add (new TestCase ("declined", set_up, (fixture) => test_offer_declined (), tear_down));
    missing.add (new TestCase ("software-will-not-open", set_up, (fixture) => test_software_will_not_open (), tear_down));
    missing.add (new TestCase ("installed", set_up, (fixture) => test_offer_installed (), tear_down));
    missing.add (new TestCase ("still-missing", set_up, (fixture) => test_offer_still_missing (), tear_down));
    suite.add_suite ((owned) missing);
    TestSuite.get_root ().add_suite ((owned) suite);
    var status = Test.run ();
    sandbox.close ();
    return status;
}
