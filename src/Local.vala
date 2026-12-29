namespace OculusAgent {

// What an agent is given to use the models on this computer for one session: environment, flags, and sometimes a
// temporary config file. The agent's own settings and sign-in are not touched, so it goes back to its own models the
// next time it is started without this.
public class LocalSession : Object {
    public string[] args = {};
    public HashTable<string, string> env = new HashTable<string, string> (str_hash, str_equal);
    public string? model = null;
    string? config_path = null;

    public void cleanup () {
        if (config_path != null) FileUtils.unlink (config_path);
    }

    // `base_url` is the loopback bridge, with no path; `model` is the model's id in the service.
    public static LocalSession build (Agent agent, string base_url, string model) throws Error {
        var s = new LocalSession ();
        s.model = model;
        var map = substitutions (base_url, model);
        s.args = arguments (agent, base_url, model);
        s.env = environment (agent, base_url, model);
        if (agent.local.isolate_env != null) {
            var dir = Path.build_filename (Environment.get_user_state_dir (), "oculus-agent", "%s-local".printf (agent.id));
            DirUtils.create_with_parents (dir, 0700);
            var from = agent.local.isolate_from.replace ("~", Environment.get_home_dir ());
            foreach (var name in agent.local.isolate_link) {
                var source = Path.build_filename (from, name);
                var target = Path.build_filename (dir, name);
                if (FileUtils.test (source, FileTest.EXISTS) && !FileUtils.test (target, FileTest.IS_SYMLINK)) {
                    FileUtils.symlink (source, target);
                }
            }
            foreach (var name in agent.local.isolate_seed.get_keys ()) {
                var target = Path.build_filename (dir, name);
                if (!FileUtils.test (target, FileTest.EXISTS)) FileUtils.set_contents (target, agent.local.isolate_seed.lookup (name));
            }
            s.env.insert (agent.local.isolate_env, dir);
        }
        if (agent.local.config != null) {
            var dir = Session.directory ();
            DirUtils.create_with_parents (dir, 0700);
            s.config_path = Path.build_filename (dir, "%s-%d-local.json".printf (agent.id, (int) Posix.getpid ()));
            FileUtils.set_contents (s.config_path, fill_json (agent.local.config, map));
            FileUtils.chmod (s.config_path, 0600);
            s.env.insert (agent.local.config_env, s.config_path);
        }
        return s;
    }

    static string[] substitutions (string base_url, string model) {
        return { "{base}", base_url, "{url}", base_url + "/v1", "{key}", "local", "{model}", model };
    }

    public static string[] arguments (Agent agent, string base_url, string model) {
        var map = substitutions (base_url, model);
        string[] flags = {};
        foreach (var a in agent.local.args) flags += fill (a, map);
        return flags;
    }

    public static HashTable<string, string> environment (Agent agent, string base_url, string model) {
        var map = substitutions (base_url, model);
        var env = new HashTable<string, string> (str_hash, str_equal);
        foreach (var key in agent.local.env.get_keys ()) env.insert (key, fill (agent.local.env.lookup (key), map));
        return env;
    }

    static string fill (string template, string[] map) {
        var result = template;
        for (int i = 0; i + 1 < map.length; i += 2) result = result.replace (map[i], map[i + 1]);
        return result;
    }

    // Values go into JSON text: keep them from breaking out of their string
    static string fill_json (string template, string[] map) {
        string[] safe = {};
        foreach (var m in map) safe += m.replace ("\\", "\\\\").replace ("\"", "\\\"");
        return fill (template, safe);
    }
}

// Asks the model service, over its private socket, which models are installed.
public class Models : Object {
    public static string socket_path () {
        return Path.build_filename (Environment.get_variable ("XDG_RUNTIME_DIR") ?? "", "oculus-models", "api.sock");
    }

    // Starting the service creates the socket
    public static void wake () throws Error {
        if (FileUtils.test (socket_path (), FileTest.EXISTS)) return;
        Bus.get_sync (BusType.SESSION).call_sync ("com.oculusdesktop.Models1", "/com/oculusdesktop/Models1",
            "com.oculusdesktop.Models1", "ListInstalled", null, null, DBusCallFlags.NONE, 10000);
    }

    static string get_text (string path) throws Error {
        var connection = new SocketClient ().connect (new UnixSocketAddress (socket_path ()));
        var request = "GET %s HTTP/1.0\r\nHost: localhost\r\nConnection: close\r\n\r\n".printf (path);
        connection.output_stream.write_all (request.data, null);
        var data = new DataInputStream (connection.input_stream) { newline_type = DataStreamNewlineType.ANY };
        var all = new StringBuilder ();
        string? line;
        while ((line = data.read_line ()) != null) all.append (line).append_c ('\n');
        var text = all.str;
        var split = text.index_of ("\n\n");
        if (split < 0 || !text.has_prefix ("HTTP/1.") || !text.substring (0, 14).contains (" 200")) {
            throw new IOError.FAILED ("The model service said: %s".printf (text.substring (0, int.min (60, text.length)).strip ()));
        }
        return text.substring (split + 2);
    }

    static Json.Object parse (string text) throws Error {
        var parser = new Json.Parser ();
        parser.load_from_data (text);
        return parser.get_root ().get_object ();
    }

    // The installed models an agent can use: the ones that can call tools, as the catalog names them
    public static ModelOption[] installed_for_agents () throws Error {
        var installed = new GenericSet<string> (str_hash, str_equal);
        parse (get_text ("/v1/models")).get_array_member ("data").foreach_element ((a, i, n) => {
            installed.add (n.get_object ().get_string_member ("id"));
        });
        ModelOption[] found = {};
        parse (get_text ("/oculus/v1/catalog")).get_array_member ("models").foreach_element ((a, i, n) => {
            var m = n.get_object ();
            var id = m.get_string_member ("id");
            var kind = m.get_string_member ("kind");
            if ((kind != "coding" && kind != "chat") || !m.get_boolean_member ("tools") || !(id in installed)) return;
            found += new ModelOption (id, m.has_member ("name") ? m.get_string_member ("name") : id);
        });
        return found;
    }

    // The model an agent should use: the one the person chose in settings if it is installed, otherwise an installed
    // model that can call tools (an agent without tools can do nothing).
    // Returns null when there is none, so that an agent is never quietly sent to a cloud model instead.
    public static string? pick (string? chosen) throws Error {
        string[] installed = {};
        parse (get_text ("/v1/models")).get_array_member ("data").foreach_element ((a, i, n) => {
            installed += n.get_object ().get_string_member ("id");
        });
        if (chosen != null && chosen != "") {
            foreach (var id in installed) if (id == chosen) return id;
            return null;
        }
        // A model made for coding first, then any chat model that can call tools, each the first the catalog lists
        string? coding = null, chat = null;
        parse (get_text ("/oculus/v1/catalog")).get_array_member ("models").foreach_element ((a, i, n) => {
            var m = n.get_object ();
            var id = m.get_string_member ("id");
            var kind = m.get_string_member ("kind");
            if ((kind != "coding" && kind != "chat") || !m.get_boolean_member ("tools")) return;
            bool have = false;
            foreach (var installed_id in installed) if (installed_id == id) have = true;
            if (!have) return;
            if (kind == "coding" && coding == null) coding = id;
            if (kind == "chat" && chat == null) chat = id;
        });
        var best = coding ?? chat;
        return best;
    }
}

}
