namespace OculusAgent {

// The person a session without asking is for: what is said to them and asked of them. Tests stand in for them.
public class SnapshotPerson : Object {
    public virtual bool interactive () {
        return Provision.interactive ();
    }

    public virtual bool ask (string question) {
        return Provision.ask (question, true, false);
    }

    public virtual void wait_for_enter (string prompt) {
        stderr.printf ("%s ", prompt);
        stdin.read_line ();
    }

    public virtual void open_software (string uri) throws Error {
        AppInfo.launch_default_for_uri (uri, null);
    }

    public virtual void say (string line) {
        stderr.printf ("%s\n", line);
    }
}

// Whether an agent may run without asking: only with a snapshot to go back to
public class SnapshotGate : Object {
    public enum Outcome {
        SNAPSHOT,
        ASK,        // start it, with its approval prompts on
        REFUSE
    }

    public const string STRATA_PAGE = "appstream://com.oculusdesktop.strata";

    private SnapshotPerson person;
    private string agent_name;
    // From an app's link (Cabinet), where nobody chose to run without asking: then it asks instead of not starting
    private bool from_app;
    private bool offered = false;

    public SnapshotGate (SnapshotPerson person, string agent_name, bool from_app) {
        this.person = person;
        this.agent_name = agent_name;
        this.from_app = from_app;
    }

    // With SNAPSHOT, `snapshot` is its name
    public Outcome enter (string directory, out string? snapshot) {
        snapshot = null;
        if (Snapshot.inside_home (directory) == null) {
            return without ("%s is outside your home folder, and snapshots only cover the home".printf (directory));
        }
        try {
            if (!Snapshot.available () && !offer ()) return without (missing ());
            try {
                snapshot = Snapshot.take ("Before a %s session".printf (agent_name));
            } catch (Error e) {
                if (!too_old (e)) throw e;
                if (!offer ()) return without (missing ());
                snapshot = Snapshot.take ("Before a %s session".printf (agent_name));
            }
            return Outcome.SNAPSHOT;
        } catch (Error e) {
            if (too_old (e)) return without (missing ());
            DBusError.strip_remote_error (e);
            return without ("Could not take a snapshot: %s".printf (e.message));
        }
    }

    static bool too_old (Error e) {
        return e is DBusError.UNKNOWN_METHOD || e is DBusError.UNKNOWN_INTERFACE || e is DBusError.UNKNOWN_OBJECT;
    }

    static string missing () {
        return "Strata, which takes the snapshot, is not installed or needs an update (Software has it)";
    }

    // Opens Strata's page in Software and waits. True when Strata can be asked afterwards.
    private bool offer () throws Error {
        if (offered || !person.interactive ()) return false;
        offered = true;
        if (!person.ask ("Strata takes a snapshot first, so what %s does can be undone, and it needs to be installed or updated. Open it in Software?".printf (agent_name))) return false;
        try {
            person.open_software (STRATA_PAGE);
        } catch (Error e) {
            person.say ("Could not open Software: %s".printf (e.message));
            return false;
        }
        person.wait_for_enter ("Press Enter once Strata is installed or updated.");
        return Snapshot.available ();
    }

    private Outcome without (string reason) {
        person.say (reason + ".");
        if (from_app) {
            person.say ("%s was started asking for your approval before it acts.".printf (agent_name));
            return Outcome.ASK;
        }
        person.say ("%s was not started without asking. Run it without --auto, or pass --no-snapshot to go ahead with nothing to go back to.".printf (agent_name));
        return Outcome.REFUSE;
    }
}

}
