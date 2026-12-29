namespace OculusAgent.Ask {

// One answer from an agent to one prompt, for programs to call. The prompt may carry text other people wrote, so three
// things keep that text from doing harm:
// the agent is run with its tools turned off; it is shut in a bubblewrap sandbox with an empty home, no network but a
// proxy to its vendor, and none of the person's files; and the sandbox is given only the short-lived half of the sign-in,
// never the refresh token. Renewing the sign-in is done outside, by the agent itself, with a fixed harmless prompt.
//
// Exit status: 0 answered, 3 this agent cannot be used for this here, 4 it was tried and failed.

const int UNAVAILABLE = 3;
const int FAILED = 4;
const int TIMEOUT_SECONDS = 120;
const int RENEW_BEFORE_SECONDS = 600;

// What the sandbox is given of a sign-in
internal class SignIn {
    // Path under the home folder, and what goes in it; null for a keyring entry
    public string? file = null;
    public string content;
    // When the short-lived token stops working, or 0 when it does not
    public int64 expires = 0;
}

// A parent has a say over supervised accounts, and nothing asks a parent about this yet
internal static bool supervised () {
    var dir = Environment.get_variable ("OCULUS_AI_POLICY_DIR") ?? "/var/lib/oculus-family-ai";
    return FileUtils.test (Path.build_filename (dir, ((uint) Posix.getuid ()).to_string ()), FileTest.EXISTS);
}

static string? unavailable (Agent? agent) {
    if (agent == null || agent.ask == null) return "This agent cannot answer a prompt on its own here.";
    if (supervised ()) return "Agents do not answer prompts for other programs on a supervised account.";
    if (agent.find () == null) return "%s is not installed.".printf (agent.name);
    if (Environment.find_program_in_path ("bwrap") == null) return "bubblewrap is not installed.";
    return null;
}

int info (string id) {
    var agent = Agent.lookup (id);
    var why = unavailable (agent);
    var b = new Json.Builder ();
    b.begin_object ();
    b.set_member_name ("id").add_string_value (id);
    b.set_member_name ("name").add_string_value (agent != null ? agent.name : id);
    b.set_member_name ("vendor").add_string_value (agent != null && agent.ask != null ? agent.ask.vendor : "");
    b.set_member_name ("available").add_boolean_value (why == null);
    b.set_member_name ("reason").add_string_value (why ?? "");
    b.end_object ();
    print ("%s\n", Json.to_string (b.get_root (), false));
    return 0;
}

internal static Json.Object parse_object (string text) throws Error {
    var parser = new Json.Parser ();
    parser.load_from_data (text);
    var root = parser.get_root ();
    if (root == null || root.get_node_type () != Json.NodeType.OBJECT) throw new IOError.INVALID_DATA ("not a JSON object");
    return root.dup_object ();
}

internal static string object_text (Json.Object o) {
    var node = new Json.Node (Json.NodeType.OBJECT);
    node.set_object (o);
    return Json.to_string (node, false);
}

static string home_file (string relative) throws Error {
    string text;
    FileUtils.get_contents (Path.build_filename (Environment.get_home_dir (), relative), out text);
    return text;
}

// The expiry written into a JWT, or 0
static int64 jwt_expiry (string token) {
    var parts = token.split (".");
    if (parts.length != 3) return 0;
    var payload = parts[1].replace ("-", "+").replace ("_", "/");
    while (payload.length % 4 != 0) payload += "=";
    try {
        var bytes = Base64.decode (payload);
        var o = parse_object (((string) bytes).substring (0, bytes.length));
        return o.has_member ("exp") ? o.get_int_member ("exp") : 0;
    } catch (Error e) {
        return 0;
    }
}

static string? keyring_entry () throws Error {
    var override_file = Environment.get_variable ("OCULUS_AGENT_KEYRING_FILE");
    if (override_file != null) {
        string text;
        FileUtils.get_contents (override_file, out text);
        return text;
    }
    var schema = new Secret.Schema ("org.freedesktop.Secret.Generic", Secret.SchemaFlags.DONT_MATCH_NAME,
        "service", Secret.SchemaAttributeType.STRING, "username", Secret.SchemaAttributeType.STRING);
    return Secret.password_lookup_sync (schema, null, "service", "gemini", "username", "antigravity-unified");
}

// The agent's sign-in with the refresh token taken out
internal static SignIn read_sign_in (Agent agent) throws Error {
    var s = new SignIn ();
    if (agent.id == "claude") {
        s.file = ".claude/.credentials.json";
        var o = parse_object (home_file (s.file));
        var oauth = o.get_object_member ("claudeAiOauth");
        if (oauth == null) throw new IOError.NOT_FOUND ("Claude Code is not signed in with a Claude account.");
        oauth.remove_member ("refreshToken");
        if (oauth.has_member ("expiresAt")) s.expires = oauth.get_int_member ("expiresAt") / 1000;
        var only = new Json.Object ();
        only.set_object_member ("claudeAiOauth", oauth);
        s.content = object_text (only);
    } else if (agent.id == "codex") {
        s.file = ".codex/auth.json";
        var o = parse_object (home_file (s.file));
        if (o.has_member ("tokens") && !o.get_null_member ("tokens")) {
            var tokens = o.get_object_member ("tokens");
            tokens.set_string_member ("refresh_token", "");
            s.expires = jwt_expiry (tokens.get_string_member ("access_token"));
        }
        s.content = object_text (o);
    } else if (agent.id == "agy") {
        var stored = keyring_entry ();
        if (stored == null) throw new IOError.NOT_FOUND ("Antigravity is not signed in.");
        const string PREFIX = "go-keyring-base64:";
        var wrapped = stored.has_prefix (PREFIX);
        var plain = stored;
        if (wrapped) {
            var bytes = Base64.decode (stored.substring (PREFIX.length));
            plain = ((string) bytes).substring (0, bytes.length);
        }
        var o = parse_object (plain);
        var token = o.get_object_member ("token");
        if (token == null) throw new IOError.INVALID_DATA ("Antigravity's sign-in is in a form this version does not know.");
        token.remove_member ("refresh_token");
        if (token.has_member ("expiry")) {
            var when = new DateTime.from_iso8601 (token.get_string_member ("expiry"), null);
            if (when != null) s.expires = when.to_unix ();
        }
        var text = object_text (o);
        s.content = wrapped ? PREFIX + Base64.encode (text.data) : text;
    } else {
        throw new IOError.NOT_SUPPORTED ("No way is known to sign this agent in inside the sandbox.");
    }
    return s;
}

internal static bool expires_within (SignIn s, int seconds) {
    return s.expires != 0 && s.expires - new DateTime.now_utc ().to_unix () < seconds;
}

// What an agent prints besides its answer, which is only wanted when looking for a fault
static SubprocessFlags chatter () {
    return Environment.get_variable ("OCULUS_AGENT_DEBUG") != null ? SubprocessFlags.NONE : SubprocessFlags.STDERR_SILENCE;
}

// What goes on the agent's standard input
internal static string agent_input (string kind, string system, string prompt) {
    if (kind == "prompt") return prompt;
    var both = system + "\n\n" + prompt;
    if (kind != "agy") return both;
    var message = new Json.Object ();
    message.set_string_member ("role", "user");
    message.set_string_member ("content", both);
    var line = new Json.Object ();
    line.set_string_member ("event", "user");
    line.set_object_member ("message", message);
    return object_text (line) + "\n";
}

// The answer in what the agent printed
internal static string? agent_answer (string kind, string output) {
    if (kind != "agy") return output.strip () == "" ? null : output.strip ();
    foreach (var line in output.split ("\n")) {
        try {
            var o = parse_object (line);
            if (!o.has_member ("event") || o.get_string_member ("event") != "result") continue;
            var result = o.get_object_member ("result");
            if (result.get_string_member ("status") != "SUCCESS") return null;
            var text = result.get_string_member ("response").strip ();
            return text == "" ? null : text;
        } catch (Error e) {
            continue;
        }
    }
    return null;
}

static string[] agent_argv (Agent agent, string binary, string system) {
    string[] argv = { binary };
    foreach (var a in agent.ask.args) argv += a.replace ("{system}", system);
    return argv;
}

// Runs a program with `input` on its standard input, ending it if it takes too long
static bool communicate (SubprocessLauncher launcher, string[] argv, string input, out string output,
                         int seconds = TIMEOUT_SECONDS) throws Error {
    var child = spawn_argv (launcher, argv);
    var loop = new MainLoop ();
    string? out_text = null;
    Error? failure = null;
    child.communicate_utf8_async.begin (input, null, (obj, res) => {
        try {
            child.communicate_utf8_async.end (res, out out_text, null);
        } catch (Error e) {
            failure = e;
        }
        loop.quit ();
    });
    var timeout = Timeout.add_seconds (seconds, () => {
        child.force_exit ();
        return Source.CONTINUE;
    });
    loop.run ();
    Source.remove (timeout);
    if (failure != null) throw failure;
    output = out_text ?? "";
    return child.get_if_exited () && child.get_exit_status () == 0;
}

// The agent renews its own sign-in when it needs to. It is run here outside the sandbox with nothing from anyone else.
internal static void renew (Agent agent, string binary) throws Error {
    var empty = DirUtils.make_tmp ("oculus-agent-renew-XXXXXX");
    var launcher = new SubprocessLauncher (SubprocessFlags.STDIN_PIPE | SubprocessFlags.STDOUT_PIPE | chatter ());
    launcher.set_cwd (empty);
    launcher.setenv ("PATH", Provision.prepared_path (agent), true);
    var system = "Answer in one word.";
    string ignored;
    try {
        communicate (launcher, agent_argv (agent, binary, system), agent_input (agent.ask.input, system, "Reply with OK."), out ignored);
    } finally {
        DirUtils.remove (empty);
    }
}

// What of the computer the sandbox sees beyond the system itself: the folder the agent is installed in
internal static string install_root (string binary) {
    var marker = "/mise/installs/";
    var at = binary.index_of (marker);
    if (at >= 0) {
        var parts = binary.substring (at + marker.length).split ("/");
        if (parts.length > 2) return binary.substring (0, at + marker.length) + parts[0] + "/" + parts[1];
    }
    return binary;
}

static string[] sandbox_argv (string binary, string self, string dir) {
    const string HOME = "/home/agent";
    string[] b = {
        "bwrap", "--unshare-all", "--die-with-parent", "--new-session", "--clearenv",
        "--ro-bind", "/usr", "/usr", "--symlink", "usr/bin", "/bin", "--symlink", "usr/lib", "/lib",
        "--symlink", "usr/lib64", "/lib64", "--symlink", "usr/sbin", "/sbin",
        "--proc", "/proc", "--dev", "/dev", "--tmpfs", "/tmp", "--tmpfs", HOME, "--dir", "/work",
        // The bus looks up its own user; this is the only account in here
        "--ro-bind", Path.build_filename (dir, "passwd"), "/etc/passwd",
        "--ro-bind", Path.build_filename (dir, "proxy"), "/proxy"
    };
    foreach (var p in new string[] { "/etc/ssl", "/etc/pki", "/etc/crypto-policies", "/etc/ld.so.cache", "/etc/hosts", "/etc/localtime", "/etc/machine-id" }) {
        b += "--ro-bind-try";
        b += p;
        b += p;
    }
    var root = install_root (binary);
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
        "HOME", HOME, "PATH", "/usr/bin", "LANG", "C.UTF-8", "XDG_RUNTIME_DIR", "/tmp", "GIO_USE_VFS", "local",
        "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC", "1"
    };
    for (int i = 0; i < env.length; i += 2) {
        b += "--setenv";
        b += env[i];
        b += env[i + 1];
    }
    if (Environment.get_variable ("OCULUS_AGENT_DEBUG") != null) {
        b += "--setenv";
        b += "OCULUS_AGENT_DEBUG";
        b += "1";
    }
    b += "--chdir";
    b += "/work";
    b += launcher;
    b += "--ask-inner";
    return b;
}

static string read_all_input () {
    var text = new StringBuilder ();
    var buffer = new uint8[65536];
    size_t n;
    while ((n = stdin.read (buffer)) > 0) text.append_len ((string) buffer, (ssize_t) n);
    return text.str;
}

int run (string id) {
    var agent = Agent.lookup (id);
    var why = unavailable (agent);
    if (why != null) {
        stderr.printf ("%s\n", why);
        return UNAVAILABLE;
    }
    // Resolved, because a link such as mise's "latest" is not there inside the sandbox
    var found = agent.find ();
    var binary = Posix.realpath (found) ?? found;
    string system, prompt;
    try {
        var request = parse_object (read_all_input ());
        system = request.get_string_member ("system");
        prompt = request.get_string_member ("prompt");
    } catch (Error e) {
        stderr.printf ("Expected {\"system\",\"prompt\"} on standard input: %s\n", e.message);
        return 2;
    }

    SignIn sign_in;
    try {
        sign_in = read_sign_in (agent);
        if (expires_within (sign_in, RENEW_BEFORE_SECONDS)) {
            renew (agent, binary);
            sign_in = read_sign_in (agent);
            // An agent may leave a token that still has a few minutes; only one that has run out stops us
            if (expires_within (sign_in, 60)) {
                stderr.printf ("%s's sign-in has run out. Sign in again with: oculus-agent --login --agent %s\n", agent.name, agent.id);
                return UNAVAILABLE;
            }
        }
    } catch (Error e) {
        stderr.printf ("%s is not signed in in a way that can be used here: %s\n", agent.name, e.message);
        return UNAVAILABLE;
    }

    string? dir = null;
    AskProxy? proxy = null;
    try {
        dir = DirUtils.mkdtemp (Path.build_filename (Environment.get_user_runtime_dir (), "oculus-agent-ask-XXXXXX"));
        if (dir == null) throw new IOError.FAILED ("could not make a folder");
        DirUtils.create (Path.build_filename (dir, "proxy"), 0700);
        FileUtils.set_contents (Path.build_filename (dir, "passwd"),
            "agent:x:%u:%u::/home/agent:/bin/sh\n".printf ((uint) Posix.getuid (), (uint) Posix.getgid ()));
        proxy = new AskProxy (Path.build_filename (dir, "proxy", "proxy.sock"), agent.ask.hosts);

        // Everything the sandbox is told goes over its standard input, not on a command line others can read
        var order = new Json.Object ();
        var argv = new Json.Array ();
        foreach (var a in agent_argv (agent, binary, system)) argv.add_string_element (a);
        order.set_array_member ("argv", argv);
        order.set_string_member ("input", agent_input (agent.ask.input, system, prompt));
        if (sign_in.file != null) {
            order.set_string_member ("file", sign_in.file);
            order.set_string_member ("content", sign_in.content);
        } else {
            order.set_string_member ("keyring", sign_in.content);
        }

        var self = FileUtils.read_link ("/proc/self/exe");
        var launcher = new SubprocessLauncher (SubprocessFlags.STDIN_PIPE | SubprocessFlags.STDOUT_PIPE);
        string output;
        var ok = communicate (launcher, sandbox_argv (binary, self, dir), object_text (order), out output);
        var answer = ok ? agent_answer (agent.ask.input, output) : null;
        if (answer == null) {
            stderr.printf ("%s did not give an answer.\n", agent.name);
            return FAILED;
        }
        print ("%s\n", answer);
        return 0;
    } catch (Error e) {
        stderr.printf ("Could not run %s: %s\n", agent.name, e.message);
        return FAILED;
    } finally {
        if (proxy != null) proxy.stop ();
        if (dir != null) {
            FileUtils.unlink (Path.build_filename (dir, "proxy", "proxy.sock"));
            FileUtils.unlink (Path.build_filename (dir, "passwd"));
            DirUtils.remove (Path.build_filename (dir, "proxy"));
            DirUtils.remove (dir);
        }
    }
}

// Runs inside the sandbox: puts the sign-in in place, opens the way out, and runs the agent
int inner () {
    Subprocess? bus = null;
    try {
        var order = parse_object (read_all_input ());
        if (order.has_member ("file")) {
            var path = Path.build_filename (Environment.get_home_dir (), order.get_string_member ("file"));
            DirUtils.create_with_parents (Path.get_dirname (path), 0700);
            FileUtils.set_contents_full (path, order.get_string_member ("content"), -1, FileSetContentsFlags.NONE, 0600);
        }

        var launcher = new SubprocessLauncher (SubprocessFlags.STDIN_PIPE | SubprocessFlags.STDOUT_PIPE | chatter ());
        Bridge? bridge = null;
        Bridge? models = null;
        string? models_address = null;
        if (order.has_member ("local")) {
            models = new Bridge (order.get_string_member ("local"));
            models_address = "http://127.0.0.1:%u".printf (models.port);
            launcher.setenv ("NO_PROXY", "127.0.0.1,localhost", true);
            var env = order.get_object_member ("env");
            foreach (unowned var key in env.get_members ()) {
                launcher.setenv (key, env.get_string_member (key).replace ("{base}", models_address), true);
            }
        }
        if (!order.has_member ("direct") && !order.has_member ("local")) {
            bridge = new Bridge ("/proxy/proxy.sock");
            var address = "http://127.0.0.1:%u".printf (bridge.port);
            launcher.setenv ("HTTPS_PROXY", address, true);
            launcher.setenv ("HTTP_PROXY", address, true);
        }

        if (order.has_member ("keyring")) {
            // Antigravity looks under this name only when this file is there
            var marker = Path.build_filename (Environment.get_home_dir (), ".gemini", "antigravity-unified-session");
            DirUtils.create_with_parents (Path.get_dirname (marker), 0700);
            FileUtils.set_contents (marker, "");
            var address_of_bus = "unix:path=/tmp/bus";
            bus = new Subprocess (SubprocessFlags.STDOUT_PIPE, "dbus-daemon", "--session", "--nofork", "--print-address", "--address=" + address_of_bus);
            new DataInputStream (bus.get_stdout_pipe ()).read_line ();
            serve_keyring (address_of_bus, order.get_string_member ("keyring"));
            launcher.setenv ("DBUS_SESSION_BUS_ADDRESS", address_of_bus, true);
        }

        string[] argv = {};
        order.get_array_member ("argv").foreach_element ((a, i, n) => {
            var arg = n.get_string ();
            argv += models_address != null ? arg.replace ("{base}", models_address) : arg;
        });
        string output;
        var seconds = order.has_member ("seconds") ? (int) order.get_int_member ("seconds") : TIMEOUT_SECONDS;
        var ok = communicate (launcher, argv, order.get_string_member ("input"), out output, seconds);
        print ("%s", output);
        return ok ? 0 : FAILED;
    } catch (Error e) {
        stderr.printf ("Inside the sandbox: %s\n", e.message);
        return FAILED;
    } finally {
        if (bus != null) bus.force_exit ();
    }
}

}
