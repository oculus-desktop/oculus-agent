namespace OculusAgent.Tasks {

// Where a task's agent runs. It is the sandbox of --ask with two differences: the folder an app handed over is at /work,
// read-only under a private writable layer, and a task that may run commands has the internet, so that builds can
// fetch what they need. This computer and the local network stay out of reach.

// Tools and download caches of this computer that a task running commands can use (task-tools.json)
public class Tools : Object {
    // Read as they are
    public string[] paths = {};
    // Read, with a private writable layer of the task's own
    public string[] caches = {};

    public static string file () {
        var override_path = Environment.get_variable ("OCULUS_AGENT_TASK_TOOLS");
        if (override_path != null && override_path != "") return override_path;
        foreach (var dir in Environment.get_system_data_dirs ()) {
            var candidate = Path.build_filename (dir, "oculus-agent", "task-tools.json");
            if (FileUtils.test (candidate, FileTest.EXISTS)) return candidate;
        }
        return "/usr/share/oculus-agent/task-tools.json";
    }

    public static Tools load () {
        var tools = new Tools ();
        try {
            var parser = new Json.Parser ();
            parser.load_from_file (file ());
            var root = parser.get_root ().get_object ();
            string[] paths = {}, caches = {};
            root.get_array_member ("paths").foreach_element ((a, i, n) => { paths += n.get_string (); });
            root.get_array_member ("caches").foreach_element ((a, i, n) => { caches += n.get_string (); });
            tools.paths = paths;
            tools.caches = caches;
        } catch (Error e) {
            warning ("Could not read %s: %s", file (), e.message);
        }
        return tools;
    }
}

static string expand (string path) {
    return path.has_prefix ("~/") ? Path.build_filename (Environment.get_home_dir (), path.substring (2)) : path;
}

// A path under the person's home, as the same place in the sandbox's home
static string inside (string path) {
    return path.has_prefix ("~/") ? "/home/agent/" + path.substring (2) : path;
}

// The bubblewrap command. `job` holds what the sandbox is given and collects; `folder` is what the app handed over.
public static string[] sandbox_argv (string binary, string self, string job, string folder, bool commands, Tools tools,
                              bool local_models = false) throws Error {
    const string HOME = "/home/agent";
    string[] b = { "bwrap" };
    if (commands) {
        // pasta's namespace calls us root; agents refuse to work unattended as root
        b += "--unshare-user";
        b += "--uid";
        b += "%u".printf ((uint) Posix.getuid ());
        b += "--gid";
        b += "%u".printf ((uint) Posix.getgid ());
        b += "--unshare-pid";
        b += "--unshare-ipc";
        b += "--unshare-uts";
        b += "--unshare-cgroup-try";
    } else {
        b += "--unshare-all";
    }
    foreach (unowned var a in new string[] {
        "--die-with-parent", "--cap-drop", "ALL", "--clearenv",
        "--ro-bind", "/usr", "/usr", "--symlink", "usr/bin", "/bin", "--symlink", "usr/lib", "/lib",
        "--symlink", "usr/lib64", "/lib64", "--symlink", "usr/sbin", "/sbin",
        "--proc", "/proc", "--dev", "/dev", "--tmpfs", "/tmp", "--tmpfs", HOME
    }) b += a;
    string[] rest = {
        "--ro-bind", Path.build_filename (job, "passwd"), "/etc/passwd",
        "--overlay-src", folder, "--overlay", Path.build_filename (job, "upper"), Path.build_filename (job, "work"), "/work",
        "--bind", Path.build_filename (job, "out"), "/out"
    };
    foreach (unowned var a in rest) b += a;
    if (commands) {
        b += "--ro-bind";
        b += Path.build_filename (job, "resolv.conf");
        b += "/etc/resolv.conf";
    } else {
        b += "--ro-bind";
        b += Path.build_filename (job, "proxy");
        b += "/proxy";
    }
    if (local_models) {
        b += "--ro-bind";
        b += Path.build_filename (job, "local");
        b += "/local";
    }
    foreach (unowned var p in new string[] { "/etc/ssl", "/etc/pki", "/etc/crypto-policies", "/etc/alternatives", "/etc/ld.so.cache", "/etc/hosts", "/etc/localtime", "/etc/machine-id" }) {
        b += "--ro-bind-try";
        b += p;
        b += p;
    }

    var path = "/usr/bin";
    if (commands) {
        foreach (unowned var tool in tools.paths) {
            var real = expand (tool);
            if (!FileUtils.test (real, FileTest.EXISTS)) continue;
            b += "--ro-bind";
            b += real;
            b += inside (tool);
            // mise keeps each tool's programs under installs/<tool>/<version>
            if (tool.has_suffix ("/mise/installs")) {
                var dir = Dir.open (real);
                unowned string? name;
                while ((name = dir.read_name ()) != null) {
                    foreach (unowned var sub in new string[] { "latest/bin", "latest" }) {
                        if (!FileUtils.test (Path.build_filename (real, name, sub), FileTest.IS_DIR)) continue;
                        path += ":" + Path.build_filename (inside (tool), name, sub);
                        break;
                    }
                }
            }
        }
        for (int i = 0; i < tools.caches.length; i++) {
            var real = expand (tools.caches[i]);
            if (!FileUtils.test (real, FileTest.IS_DIR)) continue;
            var upper = Path.build_filename (job, "caches", "%d-upper".printf (i));
            var work = Path.build_filename (job, "caches", "%d-work".printf (i));
            DirUtils.create_with_parents (upper, 0700);
            DirUtils.create_with_parents (work, 0700);
            foreach (unowned var a in new string[] { "--overlay-src", real, "--overlay", upper, work, inside (tools.caches[i]) }) b += a;
        }
    }

    var root = Ask.install_root (binary);
    if (!root.has_prefix ("/usr/")) {
        b += "--ro-bind";
        b += root;
        b += root;
    }
    var launcher = self;
    if (!self.has_prefix ("/usr/")) {
        b += "--ro-bind";
        b += self;
        b += "/launcher";
        launcher = "/launcher";
    }
    string[] env = {
        "HOME", HOME, "PATH", path, "LANG", "C.UTF-8", "XDG_RUNTIME_DIR", "/tmp", "GIO_USE_VFS", "local",
        "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC", "1"
    };
    for (int i = 0; i < env.length; i += 2) {
        b += "--setenv";
        b += env[i];
        b += env[i + 1];
    }
    b += "--chdir";
    b += "/work";
    b += launcher;
    b += "--ask-inner";
    return b;
}

// The sandbox in a network of its own that reaches the internet, but not this computer: pasta carries the traffic, with
// nothing forwarded either way, and the firewall goes up before anything runs
public static string[] networked (string rules, string[] sandbox) {
    var pasta = Environment.get_variable ("OCULUS_AGENT_PASTA") ?? "pasta";
    string[] argv = {
        pasta, "--config-net", "--no-map-gw", "-t", "none", "-u", "none", "-T", "none", "-U", "none",
        "--dns-forward", DNS, "--quiet", "--",
        "sh", "-c", "nft -f \"$0\" && exec \"$@\"", rules
    };
    foreach (unowned var a in sandbox) argv += a;
    return argv;
}

// The process the panel is told about. Stopping it takes everything the task started with it: pasta does not take its
// children along when it is stopped. The service starts it in a process group of its own.
public static string[] supervised_by_group (string[] command) {
    string[] argv = {
        "sh", "-c", "trap 'kill -s KILL 0' TERM INT HUP; exec 3<&0; \"$@\" <&3 3<&- & exec 3<&-; wait $!", "oculus-agent-task"
    };
    foreach (unowned var a in command) argv += a;
    return argv;
}

// Memory and process limits, in a scope of the person's own systemd
public static string[] limited (string[] command) {
    var scope = Environment.get_variable ("OCULUS_AGENT_SCOPE") ?? "systemd-run";
    if (scope == "") return command;
    string[] argv = {
        scope, "--user", "--scope", "--quiet", "--collect", "-p", "MemoryMax=50%", "-p", "MemorySwapMax=0",
        "-p", "TasksMax=4096", "--"
    };
    foreach (unowned var a in command) argv += a;
    return argv;
}

}
