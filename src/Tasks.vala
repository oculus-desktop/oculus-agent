namespace OculusAgent.Tasks {

// The service apps hand work to: a prompt and a folder go in, the agent's answer and the files it left in /out come
// back. It knows nothing about what the folder holds or what the work is.
//
// A sandboxed app reaches it over the session bus. The person is asked before an app's first task, and the agent works in
// a sandbox on a layer over the folder, so the folder itself is never changed.

public const string NAME = "com.oculusdesktop.AgentTasks";
public const string OBJECT = "/com/oculusdesktop/AgentTasks";
const int RUNNING_AT_ONCE = 2;
const int TASK_SECONDS = 1800;
const int MOST_PROMPT = 200000;
const int MOST_TITLE = 200;
// Kept for the app to fetch, this many at most for each
const int MOST_KEPT = 20;

public struct ModelInfo {
    public string id;
    public string name;
    // "cloud", "older" (an earlier version) or "local"
    public string group;
}

public struct AgentInfo {
    public string id;
    public string name;
    public bool runs_tasks;
    public bool is_default;
}

[DBus (name = "com.oculusdesktop.AgentTasks.Error")]
public errordomain TaskError {
    REFUSED,
    INVALID,
    NOT_FOUND
}

class Task {
    public string id;
    public string app_id;
    public string app_name;
    public string title;
    public string prompt;
    public Agent agent;
    public bool commands;
    public Choice choice;
    public int folder_fd = -1;
    public string folder;
    // asking, queued, running, done, failed, cancelled or denied
    public string state = "asking";
    public string message = "";
    public string answer = "";
    public ResultFile[] files = {};
    public Subprocess? child = null;
    public bool cancelled = false;
    public bool out_of_time = false;

    public bool over () {
        return state != "asking" && state != "queued" && state != "running";
    }

    ~Task () {
        if (folder_fd >= 0) Posix.close (folder_fd);
    }
}

[DBus (name = "com.oculusdesktop.AgentTasks")]
public class Service : Object {
    public signal void changed (string id, string state, string message);

    GenericArray<Task> tasks = new GenericArray<Task> ();
    DBusConnection bus;

    internal Service (DBusConnection bus) {
        this.bus = bus;
    }

    // The app a caller is, from its own sandbox (ADR 0016). Programs outside a sandbox can run the launcher themselves.
    async string caller (BusName sender) throws Error {
        var override_id = Environment.get_variable ("OCULUS_AGENT_TASKS_CALLER");
        if (override_id != null) return override_id;
        var reply = yield bus.call ("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
            "GetConnectionUnixProcessID", new Variant ("(s)", sender), new VariantType ("(u)"), DBusCallFlags.NONE, -1);
        uint32 pid;
        reply.get ("(u)", out pid);
        var info = new KeyFile ();
        try {
            info.load_from_file ("/proc/%u/root/.flatpak-info".printf (pid), KeyFileFlags.NONE);
            var id = info.get_string ("Application", "name");
            if (GLib.Application.id_is_valid (id)) return id;
        } catch (Error e) {
            debug ("%s", e.message);
        }
        throw new TaskError.REFUSED ("Only apps in a sandbox can hand over tasks");
    }

    static void require_ai () throws TaskError {
        if (!ai_enabled () || !Provision.parent_permits ("agents")) throw new TaskError.REFUSED ("AI is turned off for this account");
        if (Ask.supervised ()) throw new TaskError.REFUSED ("Apps cannot give agents tasks on a supervised account");
    }

    static string default_agent () {
        var settings = open_settings ();
        return settings != null ? settings.get_string ("default-agent") : "claude";
    }

    // The agents that are installed, and whether each can take a task
    public async AgentInfo[] list_agents (BusName sender) throws Error {
        yield caller (sender);
        require_ai ();
        AgentInfo[] found = {};
        var preferred = default_agent ();
        foreach (var agent in Agent.all ()) {
            if (agent.find () == null) continue;
            found += AgentInfo () {
                id = agent.id, name = agent.name, runs_tasks = agent.task != null, is_default = agent.id == preferred
            };
        }
        return found;
    }

    // The models a task can be given for an agent, and the one the person chose for it
    public async void list_models (string agent_id, BusName sender, out ModelInfo[] models, out string preferred) throws Error {
        models = {};
        preferred = "";
        yield caller (sender);
        require_ai ();
        var agent = Agent.lookup (agent_id != "" ? agent_id : default_agent ());
        if (agent == null || agent.task == null || agent.find () == null) return;
        var cloud = yield ModelCatalog.cloud (agent);
        string? automatic;
        var local = ModelCatalog.local (agent, out automatic);
        var choice = Choice.saved (open_settings (), agent);
        var description = ModelCatalog.describe (agent, choice, cloud, local, automatic).get_object ();
        preferred = description.get_string_member ("choice");
        ModelInfo[] found = {};
        description.get_array_member ("models").foreach_element ((a, i, node) => {
            var m = node.get_object ();
            if (m.get_boolean_member ("missing")) return;
            found += ModelInfo () {
                id = m.get_string_member ("id"), name = m.get_string_member ("name"), group = m.get_string_member ("group")
            };
        });
        models = found;
    }

    // The folder an open file descriptor stands for, as this service sees it
    static string folder_of (int fd, string app_id) throws Error {
        var path = host_path (FileUtils.read_link ("/proc/self/fd/%d".printf (fd)), fd, app_id);
        if (path == null) throw new TaskError.INVALID ("The folder cannot be used from here");
        if (path == "/" || path == Environment.get_home_dir ()) throw new TaskError.INVALID ("That folder is too wide");
        return path;
    }

    // Options: "agent" (s, else the default), "commands" (b: may run programs and use the network) and "model" (s: an ID
    // from ListModels, else the one chosen for the agent)
    public async string run (string title, string prompt, UnixInputStream folder, HashTable<string, Variant> options, BusName sender) throws Error {
        var app_id = yield caller (sender);
        require_ai ();
        if (title.strip () == "" || title.length > MOST_TITLE || prompt == "" || prompt.length > MOST_PROMPT
            || !title.validate () || !prompt.validate ()) {
            throw new TaskError.INVALID ("The title or the prompt cannot be used");
        }
        var wanted = options.lookup ("agent");
        var id = wanted != null && wanted.is_of_type (VariantType.STRING) && wanted.get_string () != "" ? wanted.get_string () : default_agent ();
        var agent = Agent.lookup (id);
        if (agent == null || agent.task == null || agent.find () == null) {
            throw new TaskError.INVALID ("%s cannot take a task here".printf (agent != null ? agent.name : id));
        }
        var commands_option = options.lookup ("commands");
        var commands = commands_option != null && commands_option.is_of_type (VariantType.BOOLEAN) && commands_option.get_boolean ();
        if (!commands && agent.task.no_commands_args.length == 0) {
            throw new TaskError.INVALID ("%s only works on a task with commands allowed".printf (agent.name));
        }

        var model_option = options.lookup ("model");
        var choice = Choice.saved (open_settings (), agent);
        if (model_option != null && model_option.is_of_type (VariantType.STRING) && model_option.get_string () != "") {
            choice = Choice.parse (model_option.get_string ());
            if (choice == null) throw new TaskError.INVALID ("That is not a model");
        }
        // A choice the agent cannot use leaves it with its own models, as when it is started by hand
        if (choice.kind == Choice.Kind.LOCAL && !agent.local.supported) choice = new Choice ();
        if (choice.kind == Choice.Kind.CLOUD && agent.models == null) choice = new Choice ();
        if (choice.kind == Choice.Kind.LOCAL) {
            // Settled now, so that the person is told where the files will go
            string? model = null;
            try {
                Models.wake ();
                model = Models.pick (choice.id);
            } catch (Error e) {
                debug ("%s", e.message);
            }
            if (model == null) throw new TaskError.INVALID ("The model on this computer that was chosen is not installed");
            choice = new Choice (Choice.Kind.LOCAL, model);
        }

        var task = new Task () {
            id = Uuid.string_random (), app_id = app_id, app_name = name_of (app_id),
            title = title.strip (), prompt = prompt, agent = agent, commands = commands, choice = choice
        };
        task.folder_fd = Posix.dup (folder.fd);
        task.folder = folder_of (task.folder_fd, task.app_id);
        forget_old (app_id);
        tasks.add (task);
        approve.begin (task);
        return task.id;
    }

    static string name_of (string app_id) {
        var info = new DesktopAppInfo (app_id + ".desktop");
        return info != null ? info.get_display_name () : app_id;
    }

    void forget_old (string app_id) throws TaskError {
        int kept = 0, waiting = 0;
        for (int i = (int) tasks.length - 1; i >= 0; i--) {
            if (tasks[i].app_id != app_id) continue;
            if (!tasks[i].over ()) waiting++;
            else if (++kept >= MOST_KEPT) tasks.remove_index (i);
        }
        if (waiting >= MOST_KEPT) throw new TaskError.REFUSED ("Too many tasks are waiting");
    }

    void set_state (Task task, string state, string message = "") {
        task.state = state;
        task.message = message;
        changed (task.id, state, message);
    }

    // Exit status of the question: 0 this time, 10 always, anything else no
    async void approve (Task task) {
        var settings = open_settings ();
        if (settings != null && task.app_id in settings.get_strv ("task-apps")) {
            set_state (task, "queued");
            start_waiting ();
            return;
        }
        var program = Environment.get_variable ("OCULUS_AGENT_CONSENT") ?? "oculus-agent-consent";
        var status = -1;
        try {
            string[] question = {
                program, task.app_name, task.agent.name, task.agent.task.vendor, task.commands ? "commands" : "read"
            };
            if (task.choice.kind == Choice.Kind.LOCAL) question += "local";
            var asking = new Subprocess.newv (question, SubprocessFlags.NONE);
            yield asking.wait_async ();
            if (asking.get_if_exited ()) status = asking.get_exit_status ();
        } catch (Error e) {
            warning ("Could not ask: %s", e.message);
        }
        if (task.cancelled) return;
        if (status == 10 && settings != null) {
            string[] apps = settings.get_strv ("task-apps");
            if (!(task.app_id in apps)) {
                apps += task.app_id;
                settings.set_strv ("task-apps", apps);
            }
        }
        if (status != 0 && status != 10) {
            set_state (task, "denied", "You did not allow it.");
            return;
        }
        set_state (task, "queued");
        start_waiting ();
    }

    void start_waiting () {
        int running = 0;
        foreach (var task in tasks.data) if (task.state == "running") running++;
        foreach (var task in tasks.data) {
            if (running >= RUNNING_AT_ONCE) break;
            if (task.state != "queued") continue;
            set_state (task, "running");
            running++;
            work.begin (task);
        }
    }

    async void work (Task task) {
        try {
            yield carry_out (task);
            set_state (task, "done");
        } catch (Error e) {
            if (task.cancelled) set_state (task, "cancelled");
            else set_state (task, "failed", e.message);
        }
        task.child = null;
        start_waiting ();
    }

    async void carry_out (Task task) throws Error {
        var agent = task.agent;
        var found = agent.find ();
        var binary = Posix.realpath (found) ?? found;
        // The folder may have been removed while it waited
        task.folder = folder_of (task.folder_fd, task.app_id);

        // A run on this computer needs no sign-in, so none goes into its sandbox
        var is_local = task.choice.kind == Choice.Kind.LOCAL;
        Ask.SignIn? sign_in = null;
        if (!is_local) {
            sign_in = Ask.read_sign_in (agent);
            if (Ask.expires_within (sign_in, TASK_SECONDS)) {
                Ask.renew (agent, binary);
                sign_in = Ask.read_sign_in (agent);
                if (Ask.expires_within (sign_in, 60)) {
                    throw new IOError.FAILED ("%s's sign-in has run out. Sign in again with: oculus-agent --login --agent %s".printf (agent.name, agent.id));
                }
            }
        }

        var parent = Environment.get_variable ("OCULUS_AGENT_TASK_TMP") ?? "/var/tmp";
        var job = DirUtils.mkdtemp (Path.build_filename (parent, "oculus-agent-task-XXXXXX"));
        if (job == null) throw new IOError.FAILED ("Could not make a folder for the task");
        AskProxy? proxy = null;
        LocalGate? gate = null;
        Session? session = null;
        uint timeout = 0;
        try {
            foreach (unowned var name in new string[] { "upper", "work", "out", "proxy", "local" }) {
                DirUtils.create (Path.build_filename (job, name), 0700);
            }
            FileUtils.set_contents (Path.build_filename (job, "passwd"),
                "agent:x:%u:%u::/home/agent:/bin/sh\n".printf ((uint) Posix.getuid (), (uint) Posix.getgid ()));

            var self = FileUtils.read_link ("/proc/self/exe");
            var argv = sandbox_argv (binary, self, job, task.folder, task.commands, Tools.load (), is_local);
            if (task.commands) {
                FileUtils.set_contents (Path.build_filename (job, "resolv.conf"), "nameserver %s\n".printf (DNS));
                var rules = Path.build_filename (job, "net.nft");
                FileUtils.set_contents (rules, firewall (local_prefixes (yield routes ())));
                argv = networked (rules, argv);
            } else if (!is_local) {
                proxy = new AskProxy (Path.build_filename (job, "proxy", "proxy.sock"), agent.task.hosts);
            }
            if (is_local) {
                gate = new LocalGate (Path.build_filename (job, "local", "models.sock"), Models.socket_path (), task.choice.id);
            }
            argv = limited (supervised_by_group (argv));

            // What the sandbox is told goes over its standard input, not on a command line others can read
            var order = new Json.Object ();
            var run = new Json.Array ();
            run.add_string_element (binary);
            // {base} is filled in inside the sandbox, where the bridge's port is known
            var model_args = is_local ? LocalSession.arguments (agent, "{base}", task.choice.id)
                : task.choice.kind == Choice.Kind.CLOUD ? ModelCatalog.cloud_args (agent, task.choice.id) : new string[0];
            foreach (var a in model_args) run.add_string_element (a);
            foreach (var a in task.commands ? agent.task.args : agent.task.no_commands_args) run.add_string_element (a);
            if (is_local) {
                order.set_string_member ("local", "/local/models.sock");
                var env = new Json.Object ();
                var variables = LocalSession.environment (agent, "{base}", task.choice.id);
                foreach (unowned var key in variables.get_keys ()) env.set_string_member (key, variables.lookup (key));
                order.set_object_member ("env", env);
            }
            order.set_array_member ("argv", run);
            order.set_string_member ("input", Ask.agent_input (agent.task.input, "", task.prompt));
            order.set_int_member ("seconds", TASK_SECONDS);
            if (task.commands) order.set_boolean_member ("direct", true);
            if (sign_in == null) {
                // Nothing to hand over
            } else if (sign_in.file != null) {
                order.set_string_member ("file", sign_in.file);
                order.set_string_member ("content", sign_in.content);
            } else {
                order.set_string_member ("keyring", sign_in.content);
            }

            if (task.cancelled) throw new IOError.CANCELLED ("Cancelled");
            var launcher = new SubprocessLauncher (SubprocessFlags.STDIN_PIPE | SubprocessFlags.STDOUT_PIPE);
            // Its own process group, so that stopping it stops everything it started
            launcher.set_child_setup (() => { Posix.setsid (); });
            task.child = spawn_argv (launcher, argv);
            session = new Session (agent, task.child.get_identifier (), true, "", task.folder, task.title);
            timeout = Timeout.add_seconds (TASK_SECONDS + 60, () => {
                timeout = 0;
                task.out_of_time = true;
                stop (task);
                return Source.REMOVE;
            });
            string? output = null;
            yield task.child.communicate_utf8_async (Ask.object_text (order), null, out output, null);
            if (task.cancelled) throw new IOError.CANCELLED ("Cancelled");
            if (task.out_of_time) throw new IOError.TIMED_OUT ("It ran out of time.");
            // Stopped from the panel
            if (task.child.get_if_signaled ()) {
                task.cancelled = true;
                throw new IOError.CANCELLED ("Cancelled");
            }
            var ok = task.child.get_exit_status () == 0;
            var answer = ok ? Ask.agent_answer (agent.task.input, output ?? "") : null;
            if (answer == null) throw new IOError.FAILED ("%s did not finish the task.".printf (agent.name));
            var secrets = sign_in != null ? secrets_in (sign_in.content) : new string[0];
            task.answer = redact (answer, secrets);
            task.files = collect (Path.build_filename (job, "out"), secrets);
        } finally {
            if (timeout != 0) Source.remove (timeout);
            if (session != null) session.end ();
            if (proxy != null) proxy.stop ();
            if (gate != null) gate.stop ();
            remove_tree (job);
        }
    }

    static async string routes () throws Error {
        var all = new StringBuilder ("[");
        foreach (unowned var family in new string[] { "-4", "-6" }) {
            var ip = new Subprocess (SubprocessFlags.STDOUT_PIPE, "ip", "-j", family, "route", "show");
            string? output;
            yield ip.communicate_utf8_async (null, null, out output, null);
            var inner = (output ?? "").strip ();
            if (inner.length > 2) {
                if (all.len > 1) all.append (",");
                all.append (inner.substring (1, inner.length - 2));
            }
        }
        all.append ("]");
        return all.str;
    }

    static void stop (Task task) {
        if (task.child == null) return;
        var id = task.child.get_identifier ();
        if (id != null) Posix.kill (-(Posix.pid_t) int.parse (id), Posix.Signal.KILL);
        task.child.force_exit ();
    }

    async Task own (string id, BusName sender) throws Error {
        var app_id = yield caller (sender);
        foreach (var task in tasks.data) {
            if (task.id == id && task.app_id == app_id) return task;
        }
        throw new TaskError.NOT_FOUND ("There is no such task");
    }

    public async void status (string id, BusName sender, out string state, out string message) throws Error {
        var task = yield own (id, sender);
        state = task.state;
        message = task.message;
    }

    public async void result (string id, BusName sender, out string answer, out ResultFile[] files) throws Error {
        var task = yield own (id, sender);
        if (task.state != "done") throw new TaskError.INVALID ("The task has no result");
        answer = task.answer;
        files = task.files;
    }

    public async void cancel (string id, BusName sender) throws Error {
        var task = yield own (id, sender);
        if (task.over ()) return;
        task.cancelled = true;
        if (task.state == "running") stop (task);
        else set_state (task, "cancelled");
    }

    // Forgets a finished task and its result
    public async void remove (string id, BusName sender) throws Error {
        var task = yield own (id, sender);
        if (!task.over ()) throw new TaskError.INVALID ("The task is still going");
        tasks.remove (task);
    }
}

// Removes what an earlier service left, for instance after a crash
static void sweep () {
    var parent = Environment.get_variable ("OCULUS_AGENT_TASK_TMP") ?? "/var/tmp";
    try {
        var dir = Dir.open (parent);
        unowned string? name;
        while ((name = dir.read_name ()) != null) {
            var path = Path.build_filename (parent, name);
            Posix.Stat info = {};
            if (name.has_prefix ("oculus-agent-task-") && Posix.lstat (path, out info) == 0 && info.st_uid == Posix.getuid ()) {
                remove_tree (path);
            }
        }
    } catch (FileError e) {
        debug ("%s", e.message);
    }
}

public static int serve () {
    var loop = new MainLoop ();
    int status = 0;
    Bus.own_name (BusType.SESSION, NAME, BusNameOwnerFlags.NONE, (bus) => {
        try {
            bus.register_object (OBJECT, new Service (bus));
        } catch (IOError e) {
            warning ("%s", e.message);
            status = 1;
            loop.quit ();
        }
    }, () => { sweep (); }, () => {
        status = 1;
        loop.quit ();
    });
    loop.run ();
    return status;
}

}
