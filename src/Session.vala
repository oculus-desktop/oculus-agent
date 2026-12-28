namespace OculusAgent {

// A record of a running session in $XDG_RUNTIME_DIR/oculus-agent, for the panel tray to list.
public class Session {
    string path;

    public static string directory () {
        return Path.build_filename (Environment.get_variable ("XDG_RUNTIME_DIR") ?? Environment.get_tmp_dir (), "oculus-agent");
    }

    public Session (Agent agent, string pid, bool auto, string? snapshot, string cwd, string? title = null) {
        DirUtils.create_with_parents (directory (), 0700);
        path = Path.build_filename (directory (), "%s.json".printf (pid));
        var b = new Json.Builder ();
        b.begin_object ();
        b.set_member_name ("agent").add_string_value (agent.id);
        b.set_member_name ("name").add_string_value (agent.name);
        b.set_member_name ("pid").add_int_value (int64.parse (pid));
        b.set_member_name ("auto").add_boolean_value (auto);
        b.set_member_name ("snapshot").add_string_value (snapshot ?? "");
        b.set_member_name ("cwd").add_string_value (cwd);
        b.set_member_name ("started").add_int_value (new DateTime.now_utc ().to_unix ());
        if (title != null) b.set_member_name ("title").add_string_value (title);
        b.end_object ();
        var gen = new Json.Generator ();
        gen.root = b.get_root ();
        try {
            FileUtils.set_contents (path, gen.to_data (null));
        } catch (Error e) {
            warning ("Could not record the session: %s", e.message);
        }
    }

    public void end () {
        FileUtils.unlink (path);
    }
}

}
