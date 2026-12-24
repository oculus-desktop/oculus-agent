using OculusAgent;

static string? opt_agent = null;
static bool opt_auto = false;
static bool opt_no_snapshot = false;
static bool opt_local = false;
static bool opt_list = false;
static bool opt_undo = false;
static bool opt_undo_home = false;
static string? opt_url = null;
[CCode (array_length = false, array_null_terminated = true)]
static string[]? opt_rest = null;

const OptionEntry[] OPTIONS = {
    { "agent", 'a', 0, OptionArg.STRING, ref opt_agent, "The agent to run (claude, codex, opencode); default from settings", "ID" },
    { "auto", 0, 0, OptionArg.NONE, ref opt_auto, "Run without asking for approval, after taking a snapshot", null },
    { "no-snapshot", 0, 0, OptionArg.NONE, ref opt_no_snapshot, "With --auto, skip the snapshot (nothing to go back to)", null },
    { "local", 0, 0, OptionArg.NONE, ref opt_local, "Point the agent at the models on this computer", null },
    { "url", 0, 0, OptionArg.STRING, ref opt_url, "Open a request from an app (oculus-agent://cabinet?dir=...); only ~/Cabinet folders are accepted", "URL" },
    { "undo", 0, 0, OptionArg.NONE, ref opt_undo, "Put back the folder the last session that ran without asking worked in, as it was before (Strata keeps what is there now)", null },
    { "undo-home", 0, 0, OptionArg.NONE, ref opt_undo_home, "With --undo, put back the whole home folder, not only that session's folder", null },
    { "list", 0, 0, OptionArg.NONE, ref opt_list, "List the agents and whether they are installed", null },
    { "", 0, 0, OptionArg.STRING_ARRAY, ref opt_rest, null, "[-- AGENT ARGUMENTS]" },
    { null }
};

GLib.Settings? open_settings () {
    var source = SettingsSchemaSource.get_default ();
    if (source == null || source.lookup ("com.oculusdesktop.agent", true) == null) return null;
    return new GLib.Settings ("com.oculusdesktop.agent");
}

// The global per-user AI switch (AI Settings). A missing schema counts as on; OCULUS_AGENT_AI_ENABLED=0/1 overrides it for tests.
bool ai_enabled () {
    var override = Environment.get_variable ("OCULUS_AGENT_AI_ENABLED");
    if (override != null) return override != "0";
    var source = SettingsSchemaSource.get_default ();
    if (source == null || source.lookup ("com.oculusdesktop.ai", true) == null) return true;
    return new GLib.Settings ("com.oculusdesktop.ai").get_boolean ("enabled");
}

int main (string[] args) {
    var ctx = new OptionContext ("- run a coding agent");
    ctx.add_main_entries (OPTIONS, null);
    try {
        ctx.parse (ref args);
    } catch (Error e) {
        stderr.printf ("%s\n", e.message);
        return 2;
    }

    if (!ai_enabled ()) {
        stderr.printf ("AI is turned off for this account.\n");
        return 1;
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

    if (opt_list) {
        foreach (var a in Agent.all ()) {
            var found = a.find ();
            print ("%s\t%s\t%s\n", a.id, a.name, found ?? "not installed");
        }
        return 0;
    }

    var settings = open_settings ();
    var id = opt_agent ?? (settings != null ? settings.get_string ("default-agent") : "claude");
    var agent = Agent.lookup (id);
    if (agent == null) {
        stderr.printf ("Unknown agent '%s'. Known: claude, codex, opencode.\n", id);
        return 2;
    }
    var binary = agent.find ();
    if (binary == null) {
        stderr.printf ("%s is not installed. %s\n", agent.name, agent.install_hint);
        return 127;
    }

    string? first_prompt = null;
    if (opt_url != null) {
        // From the Cabinet app, which cannot start programs itself. It names a game's folder; the agent works only there,
        // and always after a snapshot when it can run without asking.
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
        opt_auto = agent.auto_flag != null;
    }

    var argv = new GenericArray<string> ();
    argv.add (binary);
    string? snapshot = null;
    if (opt_auto) {
        if (agent.auto_flag == null) {
            stderr.printf ("%s has no run-without-asking mode to turn on from here.\n", agent.name);
            return 2;
        }
        var want_snapshot = !opt_no_snapshot && (settings == null || settings.get_boolean ("snapshot-before-auto"));
        if (want_snapshot) {
            if (Snapshot.inside_home (Environment.get_current_dir ()) == null) {
                stderr.printf ("%s is outside your home folder, and snapshots only cover the home, so %s was not started without asking.\n", Environment.get_current_dir (), agent.name);
                stderr.printf ("Run it without --auto, or pass --no-snapshot to go ahead with nothing to go back to.\n");
                return 1;
            }
            try {
                snapshot = Snapshot.take ("Before a %s session".printf (agent.name));
                stderr.printf ("Took snapshot %s. If the session goes wrong, restore from it in Strata.\n", snapshot);
                // Recorded now, not when the session ends: if this launcher is killed, --undo still knows where to go back to
                Snapshot.remember (snapshot, Environment.get_current_dir ());
            } catch (Error e) {
                stderr.printf ("Could not take a snapshot, so %s was not started without asking: %s\n", agent.name, e.message);
                stderr.printf ("Run it without --auto, or pass --no-snapshot to go ahead with nothing to go back to.\n");
                return 1;
            }
        }
        foreach (var flag in agent.auto_flag.split (" ")) argv.add (flag);
    }
    if (first_prompt != null) {
        if (agent.prompt_flag != null) argv.add (agent.prompt_flag);
        argv.add (first_prompt);
    }
    if (opt_rest != null) {
        foreach (var r in opt_rest) argv.add (r);
    }

    var launcher = new SubprocessLauncher (SubprocessFlags.NONE);
    Bridge? bridge = null;
    if (opt_local || (settings != null && settings.get_boolean ("use-local-models"))) {
        var sock = Path.build_filename (Environment.get_variable ("XDG_RUNTIME_DIR") ?? "", "oculus-models", "api.sock");
        if (!FileUtils.test (sock, FileTest.EXISTS)) {
            // Starting the service creates the socket
            try {
                Bus.get_sync (BusType.SESSION).call_sync ("com.oculusdesktop.Models1", "/com/oculusdesktop/Models1",
                    "com.oculusdesktop.Models1", "ListInstalled", null, null, DBusCallFlags.NONE, 10000);
            } catch (Error e) {
                stderr.printf ("The model service did not start: %s\n", e.message);
                return 1;
            }
        }
        try {
            bridge = new Bridge (sock);
            launcher.setenv ("OPENAI_BASE_URL", "http://127.0.0.1:%u/v1".printf (bridge.port), true);
            launcher.setenv ("OPENAI_API_KEY", "local", true);
        } catch (Error e) {
            stderr.printf ("Could not reach the local models: %s\n", e.message);
            return 1;
        }
    }

    Subprocess child;
    try {
        string[] command = {};
        foreach (var part in argv.data) command += part;
        child = launcher.spawnv (command);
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
    if (snapshot != null) {
        stderr.printf ("This session ran without asking. To undo it: oculus-agent --undo (add --undo-home for the whole home folder), or restore from snapshot %s in Strata.\n", snapshot);
    }
    return status;
}
