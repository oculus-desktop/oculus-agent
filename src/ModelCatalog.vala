namespace OculusAgent {

// A model that can be chosen for an agent
public class ModelOption : Object {
    public string id;
    public string name;
    // A moving name such as "opus", which goes on to newer versions by itself
    public bool follows = false;
    // An earlier version, listed apart
    public bool older = false;

    public ModelOption (string id, string name, bool follows = false, bool older = false) {
        this.id = id;
        this.name = name;
        this.follows = follows;
        this.older = older;
    }
}

// The models an agent's vendor offers, asked of the agent itself with the person's own sign-in. Nothing here runs a
// model. Answers are kept for a day, and a failed look keeps the last list.
public class ModelCatalog : Object {
    const int64 REUSE_SECONDS = 24 * 3600;
    const int64 RETRY_SECONDS = 600;
    const int TIMEOUT_SECONDS = 30;

    public static async ModelOption[] cloud (Agent agent) {
        if (agent.models == null || agent.find () == null) return {};
        var now = new DateTime.now_utc ().to_unix ();
        var cache = read_cache ();
        ModelOption[] kept = {};
        var entry = object (cache, agent.id);
        if (entry != null) {
            kept = from_cache (entry);
            var age = now - entry.get_int_member_with_default ("fetched_at", 0);
            if (kept.length > 0 && age < REUSE_SECONDS) return kept;
            if (now - entry.get_int_member_with_default ("tried_at", 0) < RETRY_SECONDS) {
                return kept.length > 0 ? kept : fallback (agent);
            }
        }
        ModelOption[] found = {};
        try {
            found = yield fetch (agent);
        } catch (Error e) {
            debug ("Could not list %s's models: %s", agent.name, e.message);
        }
        remember (agent.id, found.length > 0 ? found : kept, found.length > 0 ? now : 0, now);
        if (found.length > 0) return found;
        return kept.length > 0 ? kept : fallback (agent);
    }

    static ModelOption[] fallback (Agent agent) {
        ModelOption[] list = {};
        foreach (unowned var id in agent.models.fallback) {
            list += new ModelOption (id, id.substring (0, 1).up () + id.substring (1), true);
        }
        return list;
    }

    // ---- What can be chosen ----

    // The flags and environment that have an agent use one of its vendor's models
    public static string[] cloud_args (Agent agent, string model) {
        string[] args = {};
        if (agent.models != null) {
            foreach (unowned var a in agent.models.args) args += a.replace ("{model}", model);
        }
        return args;
    }

    // What `--models` prints: the saved choice and everything that can be chosen instead. A saved model that is not in
    // the lists is still listed, marked missing, so that a picker never silently shows another one.
    public static Json.Node describe (Agent agent, Choice choice, ModelOption[] cloud, ModelOption[] local, string? automatic) {
        var current = choice.to_string ();
        if (choice.kind == Choice.Kind.LOCAL && choice.id == "" && automatic != null) current = "local:" + automatic;
        var b = new Json.Builder ();
        b.begin_object ();
        b.set_member_name ("agent").add_string_value (agent.id);
        b.set_member_name ("choice").add_string_value (current);
        b.set_member_name ("models").begin_array ();
        var found = current == "";
        foreach (var older in new bool[] { false, true }) {
            foreach (var m in cloud) {
                if (m.older != older) continue;
                found = found || current == "cloud:" + m.id;
                add (b, "cloud:" + m.id, m.name, older ? "older" : "cloud", m.follows, false);
            }
        }
        foreach (var m in local) {
            found = found || current == "local:" + m.id;
            add (b, "local:" + m.id, m.name, "local", false, false);
        }
        if (!found) add (b, current, choice.id != "" ? choice.id : "", choice.kind == Choice.Kind.LOCAL ? "local" : "cloud", false, true);
        b.end_array ().end_object ();
        return b.get_root ();
    }

    static void add (Json.Builder b, string id, string name, string group, bool follows, bool missing) {
        b.begin_object ();
        b.set_member_name ("id").add_string_value (id);
        b.set_member_name ("name").add_string_value (name);
        b.set_member_name ("group").add_string_value (group);
        b.set_member_name ("follows").add_boolean_value (follows);
        b.set_member_name ("missing").add_boolean_value (missing);
        b.end_object ();
    }

    // The local models for an agent that can use them, with the one "local:" stands for. Empty when the model service
    // cannot be asked.
    public static ModelOption[] local (Agent agent, out string? automatic) {
        automatic = null;
        if (!agent.local.supported) return {};
        try {
            Models.wake ();
            automatic = Models.pick (null);
            return Models.installed_for_agents ();
        } catch (Error e) {
            debug ("Could not list the models on this computer: %s", e.message);
            return {};
        }
    }

    // ---- Asking the agent ----

    static async ModelOption[] fetch (Agent agent) throws Error {
        var binary = agent.find ();
        var empty = DirUtils.make_tmp ("oculus-agent-models-XXXXXX");
        try {
            var launcher = new SubprocessLauncher (SubprocessFlags.STDIN_PIPE | SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_SILENCE);
            launcher.set_cwd (empty);
            // Some agents open a browser when they need a sign-in, even to list
            var shadow = Path.build_filename (Environment.get_user_cache_dir (), "oculus-agent", "no-browser");
            DirUtils.create_with_parents (shadow, 0700);
            FileUtils.symlink ("/usr/bin/true", Path.build_filename (shadow, "xdg-open"));
            launcher.setenv ("PATH", shadow + ":" + Provision.prepared_path (agent), true);
            launcher.setenv ("BROWSER", "/usr/bin/true", true);
            launcher.unsetenv ("CLAUDECODE");

            string[] argv = { "timeout", "%d".printf (TIMEOUT_SECONDS), binary };
            switch (agent.models.list) {
                case "claude":
                    foreach (unowned var a in new string[] { "-p", "--input-format", "stream-json", "--output-format", "stream-json",
                            "--verbose", "--no-session-persistence", "--strict-mcp-config", "--safe-mode", "--tools", "" }) argv += a;
                    break;
                case "codex":
                    foreach (unowned var a in new string[] { "-s", "read-only", "-a", "on-request", "app-server" }) argv += a;
                    break;
                default:
                    foreach (unowned var a in agent.models.argv) argv += a;
                    break;
            }
            var child = spawn_argv (launcher, argv);
            try {
                switch (agent.models.list) {
                    case "claude": return yield claude (child);
                    case "codex": return yield codex (child);
                    case "acp": return yield acp (child, empty);
                    default:
                        string? output;
                        yield child.communicate_utf8_async (null, null, out output, null);
                        if (agent.models.list == "agy") return parse_agy (output ?? "");
                        if (agent.models.list == "gemini") return parse_gemini (output ?? "");
                        return parse_lines (output ?? "");
                }
            } finally {
                child.force_exit ();
            }
        } finally {
            Tasks.remove_tree (empty);
        }
    }

    static void send (Subprocess child, string line) throws Error {
        var input = child.get_stdin_pipe ();
        input.write_all ((line + "\n").data, null);
        input.flush ();
    }

    // The first line that answers, past anything else; null when the agent stops first
    static async Json.Object? answer (DataInputStream output, string? rpc_id) throws Error {
        string? line;
        while ((line = yield output.read_line_utf8_async ()) != null) {
            var message = parse (line);
            if (message == null) continue;
            if (rpc_id == null) {
                if (text (message, "type") == "control_response") return object (object (message, "response"), "response");
            } else if (!message.has_member ("method") && message.has_member ("id")
                       && Json.to_string (message.get_member ("id"), false) == rpc_id) {
                return message;
            }
        }
        return null;
    }

    static async ModelOption[] claude (Subprocess child) throws Error {
        var output = new DataInputStream (child.get_stdout_pipe ());
        send (child, "{\"type\":\"control_request\",\"request_id\":\"1\",\"request\":{\"subtype\":\"initialize\"}}");
        return parse_claude (yield answer (output, null));
    }

    static async ModelOption[] codex (Subprocess child) throws Error {
        var output = new DataInputStream (child.get_stdout_pipe ());
        send (child, "{\"id\":1,\"method\":\"initialize\",\"params\":{\"clientInfo\":{\"name\":\"oculus-agent\",\"version\":\"1\"}}}");
        ModelOption[] found = {};
        if ((yield answer (output, "1")) != null) {
            send (child, "{\"method\":\"initialized\",\"params\":{}}");
            send (child, "{\"id\":2,\"method\":\"model/list\",\"params\":{}}");
            found = parse_codex (object (yield answer (output, "2"), "result"));
        }
        if (found.length > 0) return found;
        // Codex keeps the list it last had
        var home = Environment.get_variable ("CODEX_HOME");
        if (home == null || home == "") home = Path.build_filename (Environment.get_home_dir (), ".codex");
        try {
            string data;
            FileUtils.get_contents (Path.build_filename (home, "models_cache.json"), out data);
            return parse_codex (parse (data));
        } catch (FileError e) {
            return {};
        }
    }

    // The Agent Client Protocol: a session says which models it can use. It is closed again, so none pile up.
    static async ModelOption[] acp (Subprocess child, string folder) throws Error {
        var output = new DataInputStream (child.get_stdout_pipe ());
        send (child, "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"initialize\",\"params\":{\"protocolVersion\":1,\"clientCapabilities\":{}}}");
        var hello = object (yield answer (output, "1"), "result");
        if (hello == null) return {};
        send (child, "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"session/new\",\"params\":{\"cwd\":%s,\"mcpServers\":[]}}".printf (quote (folder)));
        var session = object (yield answer (output, "2"), "result");
        var found = parse_acp (session);
        var id = text (session, "sessionId");
        var sessions = object (object (hello, "agentCapabilities"), "sessionCapabilities");
        if (id != "" && sessions != null) {
            var method = sessions.has_member ("delete") ? "session/delete" : sessions.has_member ("close") ? "session/close" : null;
            if (method != null) {
                send (child, "{\"jsonrpc\":\"2.0\",\"id\":3,\"method\":\"%s\",\"params\":{\"sessionId\":%s}}".printf (method, quote (id)));
                yield answer (output, "3");
            }
        }
        return found;
    }

    static string quote (string value) {
        var node = new Json.Node (Json.NodeType.VALUE);
        node.set_string (value);
        return Json.to_string (node, false);
    }

    // ---- Reading what each agent says ----

    public static ModelOption[] parse_claude (Json.Object? response) {
        ModelOption[] found = {};
        each (response, "models", (m) => {
            var id = text (m, "value");
            // "default" is the agent's own choice, which is offered anyway
            if (id == "default" || Choice.parse ("cloud:" + id) == null) return;
            var older = m.get_boolean_member_with_default ("overflow", false);
            var name = text (m, "displayName");
            found += new ModelOption (id, name != "" ? name : id, !older && text (m, "resolvedModel") != id, older);
        });
        return found;
    }

    // model/list answers {"data": [...]}; the cache file holds {"models": [...]}
    public static ModelOption[] parse_codex (Json.Object? result) {
        ModelOption[] found = {};
        var member = result != null && result.has_member ("data") ? "data" : "models";
        each (result, member, (m) => {
            var id = text (m, "model");
            if (id == "") id = text (m, "slug");
            if (id == "") id = text (m, "id");
            var visibility = text (m, "visibility");
            if (m.get_boolean_member_with_default ("hidden", false) || (visibility != "" && visibility != "list")) return;
            if (Choice.parse ("cloud:" + id) == null) return;
            var name = text (m, "displayName");
            if (name == "") name = text (m, "display_name");
            found += new ModelOption (id, name != "" ? name : id);
        });
        return found;
    }

    // "id<tab>name" lines, among whatever else is said
    public static ModelOption[] parse_agy (string output) {
        ModelOption[] found = {};
        foreach (unowned var line in output.split ("\n")) {
            var parts = line.strip ().split ("\t");
            if (parts.length == 2 && Choice.parse ("cloud:" + parts[0]) != null) found += new ModelOption (parts[0], parts[1]);
        }
        return found;
    }

    // "provider/model" lines
    public static ModelOption[] parse_lines (string output) {
        ModelOption[] found = {};
        foreach (unowned var line in output.split ("\n")) {
            var id = line.strip ();
            if ("/" in id && Choice.parse ("cloud:" + id) != null) found += new ModelOption (id, id);
        }
        return found;
    }

    public static ModelOption[] parse_gemini (string output) {
        ModelOption[] found = {};
        var start = output.index_of ("[");
        if (start < 0) return found;
        try {
            var parser = new Json.Parser ();
            parser.load_from_data (output.substring (start));
            var root = parser.get_root ();
            if (root == null || root.get_node_type () != Json.NodeType.ARRAY) return found;
            root.get_array ().foreach_element ((a, i, node) => {
                if (node.get_node_type () != Json.NodeType.OBJECT) return;
                var m = node.get_object ();
                var id = text (m, "id");
                // "auto" is the agent's own choice
                if (id == "auto" || Choice.parse ("cloud:" + id) == null) return;
                var name = text (m, "displayName");
                found += new ModelOption (id, name != "" ? name : id);
            });
        } catch (Error e) {
            debug ("Gemini's model list: %s", e.message);
        }
        return found;
    }

    // Either a `models` object or a setting called "model", whichever the agent gives
    public static ModelOption[] parse_acp (Json.Object? session) {
        ModelOption[] found = {};
        var seen = new GenericSet<string> (str_hash, str_equal);
        each (object (session, "models"), "availableModels", (m) => {
            var id = text (object (m, "_meta"), "baseModelId");
            if (id == "") id = text (m, "modelId");
            if (Choice.parse ("cloud:" + id) == null || id in seen) return;
            seen.add (id);
            var name = text (m, "name");
            found += new ModelOption (id, name != "" ? name : id);
        });
        if (found.length > 0) return found;
        each (session, "configOptions", (option) => {
            if (text (option, "id") != "model") return;
            each (option, "options", (m) => {
                var id = text (m, "value");
                if (Choice.parse ("cloud:" + id) == null || id in seen) return;
                seen.add (id);
                var name = text (m, "name");
                found += new ModelOption (id, name != "" ? name : id);
            });
        });
        return found;
    }

    // ---- JSON ----

    delegate void Member (Json.Object o);

    static void each (Json.Object? o, string member, Member take) {
        if (o == null || !o.has_member (member) || o.get_member (member).get_node_type () != Json.NodeType.ARRAY) return;
        o.get_array_member (member).foreach_element ((a, i, node) => {
            if (node.get_node_type () == Json.NodeType.OBJECT) take (node.get_object ());
        });
    }

    static Json.Object? object (Json.Object? o, string member) {
        if (o == null || !o.has_member (member) || o.get_member (member).get_node_type () != Json.NodeType.OBJECT) return null;
        return o.get_object_member (member);
    }

    static string text (Json.Object? o, string member) {
        if (o == null || !o.has_member (member)) return "";
        var node = o.get_member (member);
        return node.get_node_type () == Json.NodeType.VALUE && node.get_value_type () == typeof (string) ? node.get_string () : "";
    }

    static Json.Object? parse (string data) {
        try {
            var parser = new Json.Parser ();
            parser.load_from_data (data);
            var root = parser.get_root ();
            return root != null && root.get_node_type () == Json.NodeType.OBJECT ? root.get_object () : null;
        } catch (Error e) {
            return null;
        }
    }

    // ---- The last answers ----

    static string cache_file () {
        return Path.build_filename (Environment.get_user_cache_dir (), "oculus-agent", "models.json");
    }

    static Json.Object? read_cache () {
        try {
            string data;
            FileUtils.get_contents (cache_file (), out data);
            return parse (data);
        } catch (FileError e) {
            return null;
        }
    }

    static ModelOption[] from_cache (Json.Object entry) {
        ModelOption[] found = {};
        each (entry, "models", (m) => {
            found += new ModelOption (text (m, "id"), text (m, "name"),
                m.get_boolean_member_with_default ("follows", false), m.get_boolean_member_with_default ("older", false));
        });
        return found;
    }

    static void remember (string agent, ModelOption[] models, int64 fetched_at, int64 tried_at) {
        // Read again: another agent's list may have been written while this one was asked
        var root = read_cache () ?? new Json.Object ();
        var entry = new Json.Object ();
        entry.set_int_member ("fetched_at", fetched_at);
        entry.set_int_member ("tried_at", tried_at);
        var list = new Json.Array ();
        foreach (var m in models) {
            var o = new Json.Object ();
            o.set_string_member ("id", m.id);
            o.set_string_member ("name", m.name);
            o.set_boolean_member ("follows", m.follows);
            o.set_boolean_member ("older", m.older);
            list.add_object_element (o);
        }
        entry.set_array_member ("models", list);
        root.set_object_member (agent, entry);
        var node = new Json.Node (Json.NodeType.OBJECT);
        node.set_object (root);
        try {
            DirUtils.create_with_parents (Path.get_dirname (cache_file ()), 0700);
            FileUtils.set_contents_full (cache_file (), Json.to_string (node, false), -1, FileSetContentsFlags.CONSISTENT, 0600);
        } catch (FileError e) {
            warning ("Could not keep the model list: %s", e.message);
        }
    }
}

}
