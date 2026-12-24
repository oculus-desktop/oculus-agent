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

    // What Strata keeps in place of what was there, or "" when nothing was in the way. Strata takes a path inside the
    // home folder (no leading slash, never the home itself), so callers go through undo ().
    static string restore (string snapshot, string path) throws Error {
        var name = Environment.get_variable ("OCULUS_AGENT_STRATA_NAME") ?? NAME;
        var bus = Bus.get_sync (BusType.SESSION);
        var reply = bus.call_sync (name, PATH, IFACE, "Restore", new Variant ("(ss)", snapshot, path),
                                   new VariantType ("(s)"), DBusCallFlags.NONE, 120000);
        string kept;
        reply.get ("(s)", out kept);
        return kept;
    }

    // The part of the snapshot's top level that is not as it was, as names
    static string[] changed_at_top (string snapshot) throws Error {
        var name = Environment.get_variable ("OCULUS_AGENT_STRATA_NAME") ?? NAME;
        var bus = Bus.get_sync (BusType.SESSION);
        var reply = bus.call_sync (name, PATH, IFACE, "ListDirectory", new Variant ("(ss)", snapshot, ""),
                                   new VariantType ("(s)"), DBusCallFlags.NONE, 120000);
        string json;
        reply.get ("(s)", out json);
        var parser = new Json.Parser ();
        parser.load_from_data (json);
        string[] names = {};
        parser.get_root ().get_array ().foreach_element ((array, i, node) => {
            var entry = node.get_object ();
            if (entry.get_string_member ("status") != "same") names += entry.get_string_member ("name");
        });
        return names;
    }

    // `target` relative to the home folder, "" for the home itself, or null when it is not inside it
    public static string? inside_home (string target) {
        var home = Posix.realpath (Environment.get_home_dir ()) ?? Environment.get_home_dir ();
        var resolved = Posix.realpath (target) ?? target;
        if (resolved == home) return "";
        return resolved.has_prefix (home + "/") ? resolved.substring (home.length + 1) : null;
    }

    // Puts `target` back as it was in `snapshot`. Returns what was kept in its place, as paths. A folder is put back
    // whole: what is there now is renamed, so files made since are no longer in it and files deleted since are back.
    // The home folder itself cannot be swapped like that while it is in use, so each top-level entry that is not as
    // it was is put back instead; entries made at the top level since stay where they are.
    public static string[] undo (string snapshot, string target) throws Error {
        var relative = inside_home (target);
        if (relative == null) {
            throw new IOError.NOT_SUPPORTED ("%s is not inside the home folder, so it has no snapshot".printf (target));
        }
        var home = Posix.realpath (Environment.get_home_dir ()) ?? Environment.get_home_dir ();
        string[] kept = {};
        string[] paths = relative != "" ? new string[] { relative } : changed_at_top (snapshot);
        foreach (var path in paths) {
            var old = restore (snapshot, path);
            if (old == "") continue;
            var folder = Path.get_dirname (path);
            kept += Path.build_filename (home, folder == "." ? "" : folder, old);
        }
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

    // Once undone, nothing is left to undo: the record must not outlive that, because putting the home folder back can
    // bring an older session's record with it, and a second --undo would then roll back that session instead.
    public static void forget () {
        FileUtils.unlink (last_file ());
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
