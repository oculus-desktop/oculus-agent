namespace OculusAgent {

// Strata takes the snapshot, so a session that ran without asking can be undone. The first one asks for the
// password, as any snapshot does. Strata's service answers only Strata, so the calls go to the app, which passes
// them on (it is started for them).
public class Snapshot {
    const string NAME = "com.oculusdesktop.strata";
    const string PATH = "/com/oculusdesktop/strata/Snapshots";
    const string IFACE = "com.oculusdesktop.strata.Snapshots";

    static string bus_name () {
        return Environment.get_variable ("OCULUS_AGENT_STRATA_NAME") ?? NAME;
    }

    // Whether Strata can be asked: it is running, or the bus can start it
    public static bool available () throws Error {
        var bus = Bus.get_sync (BusType.SESSION);
        if (reachable (bus)) return true;
        // It may have been installed since the bus last looked
        bus.call_sync ("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "ReloadConfig", null,
                       null, DBusCallFlags.NONE, -1);
        return reachable (bus);
    }

    static bool reachable (DBusConnection bus) throws Error {
        var owned = bus.call_sync ("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
                                   "NameHasOwner", new Variant ("(s)", bus_name ()), new VariantType ("(b)"),
                                   DBusCallFlags.NONE, -1);
        if (owned.get_child_value (0).get_boolean ()) return true;
        var reply = bus.call_sync ("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
                                   "ListActivatableNames", null, new VariantType ("(as)"), DBusCallFlags.NONE, -1);
        foreach (var name in reply.get_child_value (0).get_strv ()) {
            if (name == bus_name ()) return true;
        }
        return false;
    }

    public static string? take (string comment) throws Error {
        var bus = Bus.get_sync (BusType.SESSION);
        var reply = bus.call_sync (bus_name (), PATH, IFACE, "CreateSnapshot", new Variant ("(s)", comment),
                                   new VariantType ("(s)"), DBusCallFlags.NONE, 120000);
        string snapshot;
        reply.get ("(s)", out snapshot);
        return snapshot;
    }

    // What Strata keeps in place of what was there, or "" when nothing was in the way. Strata takes a path inside the
    // home folder (no leading slash, never the home itself), so callers go through undo ().
    static string restore (string snapshot, string path) throws Error {
        var bus = Bus.get_sync (BusType.SESSION);
        var reply = bus.call_sync (bus_name (), PATH, IFACE, "Restore", new Variant ("(ss)", snapshot, path),
                                   new VariantType ("(s)"), DBusCallFlags.NONE, 120000);
        string kept;
        reply.get ("(s)", out kept);
        return kept;
    }

    // The part of the snapshot's top level that is not as it was, as names
    static string[] changed_at_top (string snapshot) throws Error {
        var bus = Bus.get_sync (BusType.SESSION);
        var reply = bus.call_sync (bus_name (), PATH, IFACE, "ListDirectory", new Variant ("(ss)", snapshot, ""),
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

    // One record per session that ran without asking, so two sessions that start together (and so can share a snapshot)
    // each keep their own, and "--undo" needs no arguments: it takes the newest. The name sorts by start time.
    static string records_dir () {
        return Path.build_filename (Environment.get_user_state_dir (), "oculus-agent", "sessions");
    }

    // Returns the record, to hand to forget () once undone
    public static string remember (string snapshot, string directory) {
        var file = new KeyFile ();
        file.set_string ("session", "snapshot", snapshot);
        file.set_string ("session", "directory", directory);
        DirUtils.create_with_parents (records_dir (), 0700);
        var record = Path.build_filename (records_dir (), "%020lld-%d.ini".printf (GLib.get_real_time (), (int) Posix.getpid ()));
        try {
            file.save_to_file (record);
        } catch (Error e) {
            warning ("Could not record the session for --undo: %s", e.message);
        }
        return record;
    }

    // Once undone, nothing is left to undo: the record must not outlive that, because putting the home folder back can
    // bring an older session's record with it, and a second --undo would then roll back that session instead.
    public static void forget (string record) {
        FileUtils.unlink (record);
    }

    static KeyFile? load (string record) {
        var file = new KeyFile ();
        try {
            file.load_from_file (record, KeyFileFlags.NONE);
            return file.get_string ("session", "snapshot") != "" && file.get_string ("session", "directory") != "" ? file : null;
        } catch (Error e) {
            return null;
        }
    }

    static string[] records () {
        string[] names = {};
        try {
            var dir = Dir.open (records_dir ());
            string? name;
            while ((name = dir.read_name ()) != null) {
                if (name.has_suffix (".ini")) names += name;
            }
        } catch (FileError e) {
            return {};
        }
        for (int i = 1; i < names.length; i++) {
            for (int j = i; j > 0 && strcmp (names[j - 1], names[j]) > 0; j--) {
                var t = names[j]; names[j] = names[j - 1]; names[j - 1] = t;
            }
        }
        return names;
    }

    // The newest session's snapshot and folder. `others` is how many other recorded sessions share that snapshot:
    // putting it back also undoes their changes in the same folders, which the caller should say.
    public static bool recall (out string snapshot, out string directory, out string record, out int others) {
        snapshot = "";
        directory = "";
        record = "";
        others = 0;
        var names = records ();
        for (int i = names.length - 1; i >= 0; i--) {
            var path = Path.build_filename (records_dir (), names[i]);
            var file = load (path);
            if (file == null) continue;
            try {
                snapshot = file.get_string ("session", "snapshot");
                directory = file.get_string ("session", "directory");
                record = path;
            } catch (Error e) {
                continue;
            }
            foreach (var other in names) {
                var other_path = Path.build_filename (records_dir (), other);
                if (other_path == path) continue;
                var f = load (other_path);
                try {
                    if (f != null && f.get_string ("session", "snapshot") == snapshot) others++;
                } catch (Error e) {
                }
            }
            return true;
        }
        return false;
    }
}

}
