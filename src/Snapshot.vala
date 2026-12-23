namespace OculusAgent {

// Strata takes the snapshot, so a session that ran without asking can be undone. The first one asks for the
// password, as any snapshot does.
public class Snapshot {
    const string NAME = "com.oculusdesktop.Services.com.oculusdesktop.strata.manager";
    const string PATH = "/com/oculusdesktop/Strata";
    const string IFACE = "com.oculusdesktop.Strata";

    public static string? take (string comment) throws Error {
        var name = Environment.get_variable ("OCULUS_AGENT_STRATA_NAME") ?? NAME;
        var bus = Bus.get_sync (BusType.SESSION);
        var reply = bus.call_sync (name, PATH, IFACE, "CreateSnapshot", new Variant ("(s)", comment),
                                   new VariantType ("(s)"), DBusCallFlags.NONE, 120000);
        string snapshot;
        reply.get ("(s)", out snapshot);
        return snapshot;
    }

    // What Strata keeps in place of what was there, or "" when nothing was in the way
    public static string restore (string snapshot, string path) throws Error {
        var name = Environment.get_variable ("OCULUS_AGENT_STRATA_NAME") ?? NAME;
        var bus = Bus.get_sync (BusType.SESSION);
        var reply = bus.call_sync (name, PATH, IFACE, "Restore", new Variant ("(ss)", snapshot, path),
                                   new VariantType ("(s)"), DBusCallFlags.NONE, 120000);
        string kept;
        reply.get ("(s)", out kept);
        return kept;
    }

    // The snapshot of the last session that ran without asking, and where it ran, so that "--undo" needs no arguments
    static string last_file () {
        return Path.build_filename (Environment.get_user_state_dir (), "oculus-agent", "last-session.ini");
    }

    public static void remember (string snapshot, string directory) {
        var file = new KeyFile ();
        file.set_string ("session", "snapshot", snapshot);
        file.set_string ("session", "directory", directory);
        DirUtils.create_with_parents (Path.get_dirname (last_file ()), 0700);
        try {
            file.save_to_file (last_file ());
        } catch (Error e) {
            warning ("Could not record the session for --undo: %s", e.message);
        }
    }

    public static bool recall (out string snapshot, out string directory) {
        snapshot = "";
        directory = "";
        var file = new KeyFile ();
        try {
            file.load_from_file (last_file (), KeyFileFlags.NONE);
            snapshot = file.get_string ("session", "snapshot");
            directory = file.get_string ("session", "directory");
            return snapshot != "" && directory != "";
        } catch (Error e) {
            return false;
        }
    }
}

}
