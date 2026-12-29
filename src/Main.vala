using OculusAgent;

static string? opt_agent = null;
static bool opt_auto = false;
static bool opt_no_snapshot = false;
static bool opt_local = false;
static bool opt_list = false;
static bool opt_json = false;
static bool opt_installed = false;
static bool opt_usage = false;
static bool opt_install = false;
static bool opt_login = false;
static bool opt_device = false;
static bool opt_status = false;
static bool opt_offer = false;
static bool opt_path = false;
static bool opt_yes = false;
static bool opt_cloud = false;
static bool opt_undo = false;
static bool opt_undo_home = false;
static bool opt_ask = false;
static bool opt_ask_info = false;
static bool opt_sync_skills = false;
static string? opt_url = null;
static string? opt_request = null;
static bool opt_tasks_service = false;
static bool opt_models = false;
static string? opt_model = null;
static string? opt_open_url = null;
[CCode (array_length = false, array_null_terminated = true)]
static string[]? opt_rest = null;

const OptionEntry[] OPTIONS = {
    { "agent", 'a', 0, OptionArg.STRING, ref opt_agent, "The agent to run (see --list); default from settings", "ID" },
    { "auto", 0, 0, OptionArg.NONE, ref opt_auto, "Run without asking for approval, after taking a snapshot", null },
    { "no-snapshot", 0, 0, OptionArg.NONE, ref opt_no_snapshot, "With --auto, skip the snapshot (nothing to go back to)", null },
    { "local", 0, 0, OptionArg.NONE, ref opt_local, "Point the agent at the models on this computer", null },
    { "url", 0, 0, OptionArg.STRING, ref opt_url, "Open a request from an app: oculus-agent://cabinet?dir=... (a ~/Cabinet folder) or oculus-agent://ask?dir=... (a checkout, after asking you)", "URL" },
    { "request", 0, 0, OptionArg.FILENAME, ref opt_request, "Used by --open-url: take the link kept in this file", "FILE" },
    { "tasks-service", 0, 0, OptionArg.NONE, ref opt_tasks_service, "Run the service apps hand tasks to (started by D-Bus)", null },
    { "open-url", 0, 0, OptionArg.STRING, ref opt_open_url, "Open such a request in a new terminal (what the link handler runs)", "URL" },
    { "undo", 0, 0, OptionArg.NONE, ref opt_undo, "Put back the folder the last session that ran without asking worked in, as it was before (Strata keeps what is there now)", null },
    { "undo-home", 0, 0, OptionArg.NONE, ref opt_undo_home, "With --undo, put back the whole home folder, not only that session's folder", null },
    { "list", 0, 0, OptionArg.NONE, ref opt_list, "List the agents, whether they are installed and signed in, and whether they can use the models on this computer", null },
    { "json", 0, 0, OptionArg.NONE, ref opt_json, "With --list, --installed or --usage, print JSON", null },
    { "installed", 0, 0, OptionArg.NONE, ref opt_installed, "List only the installed agents, without checking their sign-in", null },
    { "usage", 0, 0, OptionArg.NONE, ref opt_usage, "Say how much of its usage limits each installed agent has used", null },
    { "install", 0, 0, OptionArg.NONE, ref opt_install, "Install the agent with mise, then sign in", null },
    { "login", 0, 0, OptionArg.NONE, ref opt_login, "Sign in to the agent", null },
    { "device", 0, 0, OptionArg.NONE, ref opt_device, "With --login, sign in with a code to type on another device, for a computer without a browser", null },
    { "status", 0, 0, OptionArg.NONE, ref opt_status, "Say whether the agent is installed and signed in", null },
    { "ask", 0, 0, OptionArg.NONE, ref opt_ask, "Read {\"system\",\"prompt\"} from standard input and print one answer. The agent gets no tools and is shut in a sandbox", null },
    { "ask-info", 0, 0, OptionArg.NONE, ref opt_ask_info, "Say as JSON whether the agent can be used with --ask, and who it sends the text to", null },
    { "offer", 0, 0, OptionArg.NONE, ref opt_offer, "For a shell that did not find the agent's command: offer to install it and sign in (silent when AI is off)", null },
    { "sync-skills", 0, 0, OptionArg.NONE, ref opt_sync_skills, "Give this account's coding agents the current Oculus skills, or take them away if they are not wanted", null },
    { "path", 0, 0, OptionArg.NONE, ref opt_path, "Print where the agent's program is, or exit 1", null },
    { "yes", 0, 0, OptionArg.NONE, ref opt_yes, "Answer yes to the install and sign-in questions", null },
    { "cloud", 0, 0, OptionArg.NONE, ref opt_cloud, "Use the agent's own models even when the setting points agents at this computer", null },
    { "models", 0, 0, OptionArg.NONE, ref opt_models, "Print as JSON the models that can be chosen for the agent, and the one chosen", null },
    { "model", 'm', 0, OptionArg.STRING, ref opt_model, "Run with this model, this once: \"cloud:ID\", \"local:ID\" or \"local:\" (see --models)", "MODEL" },
    { "", 0, 0, OptionArg.STRING_ARRAY, ref opt_rest, null, "[-- AGENT ARGUMENTS]" },
    { null }
};

GLib.Settings? open_settings () {
    var source = SettingsSchemaSource.get_default ();
    if (source == null || source.lookup ("com.oculusdesktop.agent", true) == null) return null;
    return new GLib.Settings ("com.oculusdesktop.agent");
}

// The global per-user AI switch (AI Settings). A missing schema counts as on; OCULUS_AGENT_AI_ENABLED=0/1 overrides it for tests.
internal bool ai_enabled () {
    var override = Environment.get_variable ("OCULUS_AGENT_AI_ENABLED");
    if (override != null) return override != "0";
    var source = SettingsSchemaSource.get_default ();
    if (source == null || source.lookup ("com.oculusdesktop.ai", true) == null) return true;
    return new GLib.Settings ("com.oculusdesktop.ai").get_boolean ("enabled");
}

// Whether this account's agents are given the Oculus skills
bool skills_wanted (GLib.Settings? settings) {
    return ai_enabled () && Provision.parent_permits ("agents") && (settings == null || settings.get_boolean ("system-skills"));
}

// The agent asked for is not installed or not signed in: offers to fix that, on the terminal. Returns 0 when it is ready,
// otherwise the status to exit with.
int ensure_ready (Agent agent) {
    if (agent.find () == null) {
        if (!Provision.install_allowed ()) return 127;
        if (!Provision.ask ("%s is not installed. Install it with mise?".printf (agent.name), true, opt_yes)) {
            stderr.printf ("%s is not installed. %s\n", agent.name, agent.install_hint);
            return 127;
        }
        if (!Provision.install (agent)) {
            stderr.printf ("%s could not be installed. Run oculus-agent --install --agent %s to try again.\n", agent.name, agent.id);
            return 127;
        }
    }
    if (agent.login_kind == "command" && Provision.state (agent) == State.NOT_SIGNED_IN) {
        if (!Provision.ask ("%s is not signed in. Sign in now?".printf (agent.name), true, opt_yes)) {
            stderr.printf ("Sign in with: oculus-agent --login --agent %s\n", agent.id);
            return 1;
        }
        if (!Provision.login (agent, opt_device) || Provision.state (agent) == State.NOT_SIGNED_IN) {
            stderr.printf ("%s is still not signed in.\n", agent.name);
            return 1;
        }
    }
    return 0;
}

// The installed agents, with their usage limits when asked for
void print_agents (bool with_usage) {
    Usage[] usage = {};
    Agent[] agents = {};
    if (with_usage) {
        usage = Usage.collect ();
        foreach (var u in usage) agents += u.agent;
    } else {
        foreach (var a in Agent.all ()) if (a.find () != null) agents += a;
    }
    var list = new Json.Builder ();
    list.begin_array ();
    for (int i = 0; i < agents.length; i++) {
        if (!opt_json) {
            var line = new StringBuilder ("%s\t%s".printf (agents[i].id, agents[i].name));
            if (with_usage) {
                line.append ("\t" + usage[i].status);
                for (int j = 0; j < usage[i].limits.length; j++) {
                    var l = usage[i].limits[j];
                    line.append ("\t%s%s %.0f%%".printf (l.name == "" ? "" : l.name + " ", l.window, l.percent * 100));
                }
            }
            print ("%s\n", line.str);
            continue;
        }
        list.begin_object ();
        list.set_member_name ("id").add_string_value (agents[i].id);
        list.set_member_name ("name").add_string_value (agents[i].name);
        if (with_usage) usage[i].write (list);
        list.end_object ();
    }
    list.end_array ();
    if (opt_json) {
        var gen = new Json.Generator () { root = list.get_root () };
        print ("%s\n", gen.to_data (null));
    }
}

void print_models (Agent agent, GLib.Settings? settings) {
    var loop = new MainLoop ();
    ModelOption[] cloud = {};
    ModelCatalog.cloud.begin (agent, (obj, res) => {
        cloud = ModelCatalog.cloud.end (res);
        loop.quit ();
    });
    loop.run ();
    string? automatic;
    var local = ModelCatalog.local (agent, out automatic);
    var description = ModelCatalog.describe (agent, Choice.saved (settings, agent), cloud, local, automatic);
    print ("%s\n", Json.to_string (description, false));
}

int main (string[] args) {
    // Inside the sandbox --ask starts itself again like this; there are no settings or home there
    if (args.length == 2 && args[1] == "--ask-inner") return Ask.inner ();

    var ctx = new OptionContext ("- run a coding agent");
    ctx.add_main_entries (OPTIONS, null);
    try {
        ctx.parse (ref args);
    } catch (Error e) {
        stderr.printf ("%s\n", e.message);
        return 2;
    }

    // Before the AI check: with AI off this takes the skills away, and says nothing about AI
    if (opt_sync_skills) {
        Skills.sync (skills_wanted (open_settings ()));
        return 0;
    }

    if (!ai_enabled ()) {
        // A shell asking about a command it did not find must not show that AI exists
        if (opt_offer || opt_path) return 127;
        stderr.printf ("AI is turned off for this account.\n");
        return 1;
    }

    if (opt_open_url != null) {
        var terminal = Environment.get_variable ("OCULUS_AGENT_TERMINAL") ?? "com.oculusdesktop.terminal";
        string[]? command = null;
        if (Request.is_ask (opt_open_url)) {
            if (Request.from_url (opt_open_url) != null) {
                try {
                    command = Request.terminal_argv (terminal, Request.keep (opt_open_url));
                } catch (Error e) {
                    stderr.printf ("Could not keep the request: %s\n", e.message);
                    return 1;
                }
            }
        } else {
            command = Cabinet.terminal_argv (terminal, opt_open_url);
        }
        if (command == null) {
            stderr.printf ("Not a request this launcher accepts: %s\n", opt_open_url);
            return 2;
        }
        try {
            spawn_argv (new SubprocessLauncher (SubprocessFlags.NONE), command);
        } catch (Error e) {
            stderr.printf ("Could not open a terminal: %s\n", e.message);
            return 127;
        }
        return 0;
    }

    if (opt_undo) {
        string snap, dir, record;
        int others;
        if (!Snapshot.recall (out snap, out dir, out record, out others)) {
            stderr.printf ("No session that ran without asking has been recorded.\n");
            return 1;
        }
        var target = opt_undo_home ? Environment.get_home_dir () : dir;
        if (!opt_undo_home && Snapshot.inside_home (dir) == "") {
            // Everything in the home is "the session's folder", including what the person did there themselves
            stderr.printf ("That session started in your home folder, so undoing it would put back everything in it, including your own work since.\n");
            stderr.printf ("If that is what you want, run: oculus-agent --undo --undo-home\n");
            return 1;
        }
        try {
            var kept = Snapshot.undo (snap, target);
            print ("Put %s back as it was in snapshot %s.\n", target, snap);
            foreach (var k in kept) print ("What was there before is kept as %s.\n", k);
            if (kept.length > 0) print ("That includes anything you changed yourself since the session started.\n");
            if (others > 0) print ("%d other session%s started from the same snapshot, so what they changed in these folders is back as it was too.\n", others, others == 1 ? "" : "s");
            Snapshot.forget (record);
        } catch (Error e) {
            stderr.printf ("Could not restore %s: %s\n", target, e.message);
            return 1;
        }
        return 0;
    }

    if (opt_installed || opt_usage) {
        print_agents (opt_usage);
        return 0;
    }

    if (opt_list) {
        var list = new Json.Builder ();
        list.begin_array ();
        foreach (var a in Agent.all ()) {
            var state = Provision.state (a);
            if (opt_json) {
                list.begin_object ();
                list.set_member_name ("id").add_string_value (a.id);
                list.set_member_name ("name").add_string_value (a.name);
                list.set_member_name ("state").add_string_value (state.to_string ());
                list.set_member_name ("login").add_string_value (a.login_kind);
                list.set_member_name ("auto").add_boolean_value (a.can_run_without_asking);
                list.set_member_name ("local").add_string_value (a.local.supported ? (a.local.verified ? "yes" : "untested") : "no");
                if (a.local.note != null) list.set_member_name ("local_note").add_string_value (a.local.note);
                list.end_object ();
            } else {
                print ("%s\t%s\t%s\t%s\n", a.id, a.name, a.find () ?? "not installed", state.to_string ());
            }
        }
        list.end_array ();
        if (opt_json) {
            var gen = new Json.Generator ();
            gen.root = list.get_root ();
            print ("%s\n", gen.to_data (null));
        }
        return 0;
    }

    if (opt_tasks_service) return Tasks.serve ();

    var settings = open_settings ();
    if (opt_request != null) {
        var kept = Request.take (opt_request);
        if (kept == null) {
            stderr.printf ("There is no request waiting there.\n");
            return 2;
        }
        opt_url = kept;
    }
    // A link may name the agent; an --agent given by hand wins
    var linked = opt_url != null && Request.is_ask (opt_url) ? Request.from_url (opt_url) : null;
    var id = opt_agent ?? (linked != null ? linked.agent : null)
        ?? (settings != null ? settings.get_string ("default-agent") : "claude");
    if (opt_ask_info) return Ask.info (id);
    if (opt_ask) return Ask.run (id);
    var agent = Agent.lookup (id);
    if (agent == null) {
        if (opt_offer || opt_path) return 127;
        stderr.printf ("Unknown agent '%s'. See oculus-agent --list.\n", id);
        return 2;
    }
    if (opt_models) {
        print_models (agent, settings);
        return 0;
    }
    if (opt_status) {
        print ("%s\n", Provision.state (agent).to_string ());
        return 0;
    }
    if (opt_path) {
        var found = agent.find ();
        if (found == null) return 1;
        print ("%s\n", found);
        return 0;
    }
    if (opt_offer) {
        var offered = ensure_ready (agent);
        if (offered == 0) Skills.sync (skills_wanted (settings));
        return offered;
    }
    if (opt_install || opt_login) {
        if (opt_install && agent.find () == null && !Provision.install (agent)) {
            stderr.printf ("%s was not installed.\n", agent.name);
            return 1;
        }
        Skills.sync (skills_wanted (settings));
        return Provision.login (agent, opt_device) ? 0 : 1;
    }

    var not_ready = ensure_ready (agent);
    if (not_ready != 0) return not_ready;
    var binary = agent.find ();
    Skills.sync (skills_wanted (settings));

    string? first_prompt = null;
    if (opt_url != null && Request.is_ask (opt_url)) {
        // Anything can send this link, so it never starts an agent that runs without asking, and the person decides
        // after seeing all of it
        var request = Request.from_url (opt_url);
        if (request == null || opt_auto || opt_rest != null) {
            stderr.printf ("Not a request this launcher accepts: %s\n", request == null ? opt_url : "--auto and extra arguments are not allowed with it");
            return 2;
        }
        stderr.printf ("An app or a web page asks to start %s in:\n\n  %s\n\nwith this message:\n\n%s\n", agent.name, request.directory, request.prompt);
        if (!Provision.ask ("Start it?", false, false)) return 1;
        if (Environment.set_current_dir (request.directory) != 0) {
            stderr.printf ("Could not open %s\n", request.directory);
            return 1;
        }
        first_prompt = request.prompt;
    } else if (opt_url != null) {
        // From the Cabinet app, which cannot start programs itself. It names a game's folder; the agent works only there,
        // and runs without asking only after a snapshot (unless the person turned that off).
        string? dir = Cabinet.folder_from_url (opt_url);
        if (dir == null) {
            stderr.printf ("Not a request this launcher accepts: %s\n", opt_url);
            return 2;
        }
        if (Environment.set_current_dir (dir) != 0) {
            stderr.printf ("Could not open %s\n", dir);
            return 1;
        }
        first_prompt = "Read GAME.md in this folder and build the game it describes, following its rules. Work only in this folder.";
        opt_auto = agent.can_run_without_asking;
    }

    var argv = new GenericArray<string> ();
    argv.add (binary);
    string? snapshot = null;
    if (opt_auto) {
        if (!agent.can_run_without_asking) {
            stderr.printf ("%s has no run-without-asking mode to turn on from here.\n", agent.name);
            return 2;
        }
        var want_snapshot = !opt_no_snapshot && (settings == null || settings.get_boolean ("snapshot-before-auto"));
        if (want_snapshot) {
            var gate = new SnapshotGate (new SnapshotPerson (), agent.name, opt_url != null);
            var outcome = gate.enter (Environment.get_current_dir (), out snapshot);
            if (outcome == SnapshotGate.Outcome.REFUSE) return 1;
            if (outcome == SnapshotGate.Outcome.ASK) {
                opt_auto = false;
            } else {
                stderr.printf ("Took snapshot %s. If the session goes wrong, restore from it in Strata.\n", snapshot);
                // Recorded now, not when the session ends: if this launcher is killed, --undo still knows where to go back to
                Snapshot.remember (snapshot, Environment.get_current_dir ());
            }
        }
        if (opt_auto && agent.auto_args != null) foreach (var flag in agent.auto_args) argv.add (flag);
    }
    if (first_prompt != null) {
        if (agent.prompt_args == null) {
            stderr.printf ("%s cannot be given a first message from here.\n", agent.name);
            return 2;
        }
        foreach (var part in agent.prompt_args) argv.add (part.replace ("{prompt}", first_prompt));
    }
    if (opt_rest != null) {
        foreach (var r in opt_rest) argv.add (r);
    }

    var launcher = new SubprocessLauncher (SubprocessFlags.NONE);
    launcher.setenv ("PATH", Provision.prepared_path (agent), true);
    foreach (var key in agent.auto_env.get_keys ()) {
        if (opt_auto) launcher.setenv (key, agent.auto_env.lookup (key), true);
    }

    // The model is the one chosen for this agent unless this run says otherwise. With no choice, nothing about the agent
    // changes, and it uses its own models and sign-in as it always has.
    var saved = Choice.saved (settings, agent);
    var choice = saved;
    bool asked_local = opt_local;
    if (opt_model != null) {
        choice = Choice.parse (opt_model);
        if (choice == null) {
            stderr.printf ("Not a model: %s. See oculus-agent --models.\n", opt_model);
            return 2;
        }
        asked_local = choice.kind == Choice.Kind.LOCAL;
    } else if (opt_local) {
        var id_of_local = saved.kind == Choice.Kind.LOCAL ? saved.id : settings != null ? settings.get_string ("local-model") : "";
        choice = new Choice (Choice.Kind.LOCAL, id_of_local);
    } else if (opt_cloud && saved.kind == Choice.Kind.LOCAL) {
        choice = new Choice ();
    }

    Bridge? bridge = null;
    LocalSession? local = null;
    string[] model_args = {};
    if (choice.kind == Choice.Kind.LOCAL) {
        if (!agent.local.supported) {
            // Said plainly, and the agent runs with its own models only when the person did not ask for local on this run
            stderr.printf ("%s %s\n", agent.name, agent.local.note ?? "cannot use the models on this computer.");
            if (asked_local) return 2;
            stderr.printf ("It runs with its own models.\n");
        } else {
            try {
                Models.wake ();
                var model = Models.pick (choice.id);
                if (model == null) {
                    stderr.printf ("No model that can use tools is installed, or the chosen one is not, so %s was not started with the models on this computer.\n", agent.name);
                    stderr.printf ("Install one in AI Settings, or run with --cloud to use %s's own models.\n", agent.name);
                    return 1;
                }
                bridge = new Bridge (Models.socket_path ());
                local = LocalSession.build (agent, "http://127.0.0.1:%u".printf (bridge.port), model);
                foreach (var key in local.env.get_keys ()) launcher.setenv (key, local.env.lookup (key), true);
                model_args = local.args;
                stderr.printf ("%s uses %s on this computer.%s\n", agent.name, model, agent.local.verified ? "" : " (Not tested with this agent yet.)");
            } catch (Error e) {
                stderr.printf ("Could not set up the models on this computer: %s\n", e.message);
                return 1;
            }
        }
    } else if (choice.kind == Choice.Kind.CLOUD) {
        if (agent.models == null) {
            stderr.printf ("%s's model cannot be chosen from here.\n", agent.name);
            if (opt_model != null) return 2;
        } else {
            model_args = ModelCatalog.cloud_args (agent, choice.id);
            foreach (var key in agent.models.env.get_keys ()) {
                launcher.setenv (key, agent.models.env.lookup (key).replace ("{model}", choice.id), true);
            }
        }
    }
    if (model_args.length > 0) {
        // After the binary, before everything else the person gave
        var with_model = new GenericArray<string> ();
        with_model.add (argv.get (0));
        foreach (var a in model_args) with_model.add (a);
        for (int i = 1; i < argv.length; i++) with_model.add (argv.get (i));
        argv = with_model;
    }

    Subprocess child;
    try {
        string[] command = {};
        foreach (var part in argv.data) command += part;
        child = spawn_argv (launcher, command);
    } catch (Error e) {
        stderr.printf ("Could not start %s: %s\n", agent.name, e.message);
        return 127;
    }
    var session_dir = Environment.get_current_dir ();
    var session = new Session (agent, child.get_identifier (), opt_auto, snapshot, session_dir);

    var loop = new MainLoop ();
    int status = 0;
    child.wait_async.begin (null, (obj, res) => {
        try {
            child.wait_async.end (res);
            status = child.get_if_exited () ? child.get_exit_status () : 128 + child.get_term_sig ();
        } catch (Error e) {
            status = 1;
        }
        loop.quit ();
    });
    loop.run ();

    session.end ();
    if (bridge != null) bridge.stop ();
    if (local != null) local.cleanup ();
    if (snapshot != null) {
        stderr.printf ("This session ran without asking. To undo it: oculus-agent --undo (add --undo-home for the whole home folder), or restore from snapshot %s in Strata.\n", snapshot);
    }
    return status;
}
