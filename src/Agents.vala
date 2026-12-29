namespace OculusAgent {

// How an agent is pointed at the models on this computer, for one session. Nothing here touches the agent's own
// configuration: it is environment variables, command-line flags, or a temporary config file named by an
// environment variable, so the agent's own cloud models keep working the rest of the time.
public class LocalSetup : Object {
    // false when the agent cannot use a model that is not its vendor's
    public bool supported = false;
    // Checked against the real agent (true) or written from its documentation (false)
    public bool verified = false;
    public string? note = null;
    public string[] args = {};
    public HashTable<string, string> env = new HashTable<string, string> (str_hash, str_equal);
    public string? config_env = null;
    public string? config = null;
    // An agent whose stored sign-in takes precedence over the settings above would send that sign-in to the local
    // address. It is given a separate config folder for local sessions instead: the person's own folder is only read
    // for the files named in `link`, never changed, and holds no sign-in.
    public string? isolate_env = null;
    public string? isolate_from = null;
    public string[] isolate_link = {};
    public HashTable<string, string> isolate_seed = new HashTable<string, string> (str_hash, str_equal);
}

// How an agent answers one prompt with no tools (see Ask.vala)
public class AskSetup : Object {
    // Who the text is sent to, named to the person before they allow it
    public string vendor;
    // {system} is replaced by the instructions
    public string[] args = {};
    // What goes on standard input: "prompt", "combined" (instructions then prompt) or "agy" (its JSON line)
    public string input;
    // The only hosts the sandbox can reach
    public string[] hosts = {};
}

// How an agent works on a folder an app hands it (see Tasks.vala)
public class TaskSetup : Object {
    public string vendor;
    // With commands allowed; {prompt} is not replaced here, the prompt goes on standard input
    public string[] args = {};
    // Without commands; empty when the agent has no way to work without them
    public string[] no_commands_args = {};
    public string input;
    public string[] hosts = {};
}

// How an agent is told which model to use, and where the list of its vendor's models comes from (see ModelCatalog.vala)
public class ModelSetup : Object {
    // {model} is replaced by the model's id
    public string[] args = {};
    public HashTable<string, string> env = new HashTable<string, string> (str_hash, str_equal);
    // claude, codex, agy, gemini, lines or acp
    public string list;
    public string[] argv = {};
    // Offered when the list cannot be had
    public string[] fallback = {};
}

// A coding agent the launcher knows about, read from agents.json.
public class Agent : Object {
    public string id;
    public string name;
    public string binary;
    // The mise tool that installs it (a registry name or backend:package)
    public string mise;
    public string[] needs = {};

    // "command": a command signs in; "in-app": the agent asks when it starts; "none"
    public string login_kind = "none";
    public string[] login_argv = {};
    public string[]? login_device_argv = null;
    public string? login_hint = null;
    // Run with the agent's binary; exit status 0 means signed in. null when the agent has no such command.
    public string[]? status_argv = null;

    public string[]? auto_args = null;
    public HashTable<string, string> auto_env = new HashTable<string, string> (str_hash, str_equal);
    // How a first message is given, with {prompt} where it goes; null when this is not known
    public string[]? prompt_args = null;

    public LocalSetup local = new LocalSetup ();
    // null when the agent's model cannot be chosen from here
    public ModelSetup? models = null;
    // null when the agent cannot be run that way safely
    public AskSetup? ask = null;
    // null when the agent cannot work on a task in the background
    public TaskSetup? task = null;

    public bool can_run_without_asking {
        get { return auto_args != null || auto_env.size () > 0; }
    }

    public string install_hint {
        owned get { return "Install it with: oculus-agent --install --agent %s".printf (id); }
    }

    public string? find () {
        var override_path = Environment.get_variable ("OCULUS_AGENT_" + id.up () + "_BINARY");
        if (override_path != null && override_path != "") return override_path;
        return Provision.which (binary);
    }

    public static Agent? lookup (string id) {
        foreach (var a in all ()) {
            if (a.id == id) return a;
        }
        return null;
    }

    static Agent[]? cache = null;

    public static Agent[] all () {
        if (cache == null) cache = Catalog.load ();
        return cache;
    }
}

// The agents the launcher knows, from agents.json. Adding an agent is a change to that file.
public class Catalog : Object {
    public static string path () {
        var override_path = Environment.get_variable ("OCULUS_AGENT_CATALOG");
        if (override_path != null && override_path != "") return override_path;
        foreach (var dir in Environment.get_system_data_dirs ()) {
            var candidate = Path.build_filename (dir, "oculus-agent", "agents.json");
            if (FileUtils.test (candidate, FileTest.EXISTS)) return candidate;
        }
        return "/usr/share/oculus-agent/agents.json";
    }

    static string[] strings (Json.Object o, string member) {
        string[] result = {};
        if (!o.has_member (member)) return result;
        o.get_array_member (member).foreach_element ((a, i, n) => { result += n.get_string (); });
        return result;
    }

    static void fill (HashTable<string, string> into, Json.Object o, string member) {
        if (!o.has_member (member)) return;
        var env = o.get_object_member (member);
        foreach (var key in env.get_members ()) into.insert (key, env.get_string_member (key));
    }

    public static Agent[] load () {
        Agent[] result = {};
        try {
            var parser = new Json.Parser ();
            parser.load_from_file (path ());
            parser.get_root ().get_object ().get_array_member ("agents").foreach_element ((a, i, node) => {
                var o = node.get_object ();
                var agent = new Agent () {
                    id = o.get_string_member ("id"),
                    name = o.get_string_member ("name"),
                    binary = o.get_string_member ("binary"),
                    mise = o.get_string_member ("mise"),
                    needs = strings (o, "needs")
                };
                if (o.has_member ("login")) {
                    var login = o.get_object_member ("login");
                    agent.login_kind = login.get_string_member ("kind");
                    agent.login_argv = strings (login, "argv");
                    if (login.has_member ("device")) agent.login_device_argv = strings (login, "device");
                    if (login.has_member ("status")) agent.status_argv = strings (login, "status");
                    if (login.has_member ("hint")) agent.login_hint = login.get_string_member ("hint");
                }
                if (o.has_member ("auto")) {
                    var auto = o.get_object_member ("auto");
                    if (auto.has_member ("args")) agent.auto_args = strings (auto, "args");
                    fill (agent.auto_env, auto, "env");
                }
                if (o.has_member ("prompt")) agent.prompt_args = strings (o, "prompt");
                if (o.has_member ("models")) {
                    var models = o.get_object_member ("models");
                    agent.models = new ModelSetup () {
                        list = models.get_string_member ("list"),
                        args = strings (models, "args"),
                        argv = strings (models, "argv"),
                        fallback = strings (models, "fallback")
                    };
                    fill (agent.models.env, models, "env");
                }
                if (o.has_member ("ask")) {
                    var ask = o.get_object_member ("ask");
                    agent.ask = new AskSetup () {
                        vendor = ask.get_string_member ("vendor"),
                        args = strings (ask, "args"),
                        input = ask.get_string_member ("input"),
                        hosts = strings (ask, "hosts")
                    };
                }
                if (o.has_member ("task")) {
                    var task = o.get_object_member ("task");
                    agent.task = new TaskSetup () {
                        vendor = task.get_string_member ("vendor"),
                        args = strings (task, "args"),
                        no_commands_args = strings (task, "no_commands_args"),
                        input = task.get_string_member ("input"),
                        hosts = strings (task, "hosts")
                    };
                }
                if (o.has_member ("local")) {
                    var local = o.get_object_member ("local");
                    agent.local.verified = local.has_member ("verified") && local.get_boolean_member ("verified");
                    agent.local.args = strings (local, "args");
                    fill (agent.local.env, local, "env");
                    if (local.has_member ("note")) agent.local.note = local.get_string_member ("note");
                    if (local.has_member ("isolate")) {
                        var iso = local.get_object_member ("isolate");
                        agent.local.isolate_env = iso.get_string_member ("env");
                        agent.local.isolate_from = iso.get_string_member ("from");
                        agent.local.isolate_link = strings (iso, "link");
                        fill (agent.local.isolate_seed, iso, "seed");
                    }
                    if (local.has_member ("config")) {
                        agent.local.config = local.get_string_member ("config");
                        agent.local.config_env = local.get_string_member ("config_env");
                    }
                    agent.local.supported = agent.local.args.length > 0 || agent.local.env.size () > 0 || agent.local.config != null;
                }
                result += agent;
            });
        } catch (Error e) {
            warning ("Could not read the agent list %s: %s", path (), e.message);
        }
        return result;
    }
}

}
