namespace OculusAgent {

public enum State {
    NOT_INSTALLED,
    SIGNED_IN,
    NOT_SIGNED_IN,
    // Installed, and this agent has no command that says whether it is signed in
    UNKNOWN;

    public string to_string () {
        switch (this) {
            case NOT_INSTALLED: return "not-installed";
            case SIGNED_IN: return "signed-in";
            case NOT_SIGNED_IN: return "not-signed-in";
            default: return "unknown";
        }
    }
}

// Installing an agent with mise, signing in, and finding out where things stand. Everything that runs here is a
// command from the agent list, never something the person or an agent typed.
public class Provision : Object {
    static string mise_program () {
        return Environment.get_variable ("OCULUS_AGENT_MISE") ?? "mise";
    }

    static string mise_data () {
        return Environment.get_variable ("MISE_DATA_DIR") ?? Path.build_filename (Environment.get_home_dir (), ".local", "share", "mise");
    }

    // The real program for a command: what mise says is installed, then the PATH, then mise's shims (a shell started
    // by a shortcut or the panel has no mise on its PATH).
    public static string? which (string binary) {
        var installed = mise_which (binary);
        if (installed != null) return installed;
        var found = Environment.find_program_in_path (binary);
        if (found != null) return found;
        var shim = Path.build_filename (mise_data (), "shims", binary);
        if (FileUtils.test (shim, FileTest.IS_EXECUTABLE)) return shim;
        // Where some agents' own installers put them, which the panel's PATH may not have
        var local = Path.build_filename (Environment.get_home_dir (), ".local", "bin", binary);
        return FileUtils.test (local, FileTest.IS_EXECUTABLE) ? local : null;
    }

    // What mise itself has installed
    static string? mise_which (string binary) {
        try {
            string output;
            int status;
            Process.spawn_sync (null, { mise_program (), "which", binary }, null,
                SpawnFlags.SEARCH_PATH | SpawnFlags.STDERR_TO_DEV_NULL, null, out output, null, out status);
            var path = output.strip ();
            if (Process.if_exited (status) && Process.exit_status (status) == 0 && path != "" && FileUtils.test (path, FileTest.IS_EXECUTABLE)) {
                return path;
            }
        } catch (SpawnError e) {
        }
        return null;
    }

    // The PATH an agent runs with: what it needs (Node, for the agents that are npm packages) in front, found through
    // mise, because a shell started by a shortcut or the panel has none of mise's tools on its PATH.
    public static string prepared_path (Agent agent) {
        var path = Environment.get_variable ("PATH") ?? "/usr/bin:/bin";
        foreach (var need in agent.needs) {
            var found = mise_which (need);
            if (found != null) path = Path.get_dirname (found) + ":" + path;
        }
        return path;
    }

    public static bool interactive () {
        return Posix.isatty (Posix.STDIN_FILENO) && Posix.isatty (Posix.STDERR_FILENO);
    }

    // y/n on the terminal; `assume` answers when nothing can be asked
    public static bool ask (string question, bool default_yes, bool assume_yes) {
        if (assume_yes) return true;
        if (!interactive ()) return false;
        stderr.printf ("%s %s ", question, default_yes ? "[Y/n]" : "[y/N]");
        var line = stdin.read_line ();
        if (line == null) return false;
        line = line.strip ().down ();
        if (line == "") return default_yes;
        return line == "y" || line == "yes";
    }

    static int run (string[] argv, string[]? env_extra = null, bool quiet = false, string? path = null) {
        try {
            var launcher = new SubprocessLauncher (quiet ? SubprocessFlags.STDOUT_SILENCE | SubprocessFlags.STDERR_SILENCE : SubprocessFlags.NONE);
            if (path != null) launcher.setenv ("PATH", path, true);
            if (env_extra != null) {
                for (int i = 0; i + 1 < env_extra.length; i += 2) launcher.setenv (env_extra[i], env_extra[i + 1], true);
            }
            var child = spawn_argv (launcher, argv);
            child.wait ();
            return child.get_if_exited () ? child.get_exit_status () : 128 + child.get_term_sig ();
        } catch (Error e) {
            stderr.printf ("Could not run %s: %s\n", argv[0], e.message);
            return 127;
        }
    }

    // A supervised account has a lock only root can change, /var/lib/oculus-family-ai/<uid>, with one allowed feature per
    // line; no file means nobody restricts the account. OCULUS_AI_POLICY_DIR moves it (tests).
    public static bool parent_permits (string feature) {
        var dir = Environment.get_variable ("OCULUS_AI_POLICY_DIR") ?? "/var/lib/oculus-family-ai";
        string text;
        try {
            FileUtils.get_contents (Path.build_filename (dir, ((uint) Posix.getuid ()).to_string ()), out text);
        } catch (FileError e) {
            // Missing means no restriction; unreadable must not open the door
            return e.code == FileError.NOENT;
        }
        foreach (var line in text.split ("\n")) {
            if (line.strip () == feature) return true;
        }
        return false;
    }

    // Installing an agent downloads and runs someone else's program: on a supervised account a parent has to allow it,
    // and asking is Family's job. Best effort: the account may have no parent, or Family may not be running.
    public static bool install_allowed () {
        if (parent_permits ("agent-installs")) return true;
        try {
            Bus.get_sync (BusType.SYSTEM).call_sync ("com.oculusdesktop.Family1", "/com/oculusdesktop/Family1",
                "com.oculusdesktop.Family1", "AskAi", new Variant ("(s)", "agent-installs"), null, DBusCallFlags.NONE, 5000);
            stderr.printf ("A parent has to allow installing coding agents. A request has been sent.\n");
        } catch (Error e) {
            stderr.printf ("A parent has to allow installing coding agents.\n");
        }
        return false;
    }

    // Installs the agent for this account with mise, as the shell's missing-command fallback does for other tools
    // (made the default, so its shim works from any folder). What it needs to run (Node) comes first.
    public static bool install (Agent agent) {
        if (!install_allowed ()) return false;
        foreach (var need in agent.needs) {
            if (mise_which (need) == null) {
                stderr.printf ("Installing %s, which %s needs...\n", need, agent.name);
                if (run ({ mise_program (), "use", "--global", need + "@lts" }) != 0 && run ({ mise_program (), "use", "--global", need + "@latest" }) != 0) return false;
            }
        }
        stderr.printf ("Installing %s...\n", agent.name);
        return run ({ mise_program (), "use", "--global", agent.mise + "@latest" }) == 0 && agent.find () != null;
    }

    public static State state (Agent agent) {
        var binary = agent.find ();
        if (binary == null) return State.NOT_INSTALLED;
        if (agent.status_argv == null) return State.UNKNOWN;
        string[] argv = { "timeout", "20", binary };
        foreach (var a in agent.status_argv) argv += a;
        return run (argv, null, true, prepared_path (agent)) == 0 ? State.SIGNED_IN : State.NOT_SIGNED_IN;
    }

    // Opens the agent's own sign-in on the terminal, where the person can see and answer it. `device` asks for a code to
    // type on another device, for a computer with no browser (or one the person is reaching over SSH).
    public static bool login (Agent agent, bool device) {
        var binary = agent.find ();
        if (binary == null) return false;
        if (agent.login_kind != "command") {
            if (agent.login_hint != null) stderr.printf ("%s signs in when it starts. %s\n", agent.name, agent.login_hint);
            return true;
        }
        string[] argv = { binary };
        foreach (var a in (device && agent.login_device_argv != null ? agent.login_device_argv : agent.login_argv)) argv += a;
        return run (argv, null, false, prepared_path (agent)) == 0;
    }
}

}
