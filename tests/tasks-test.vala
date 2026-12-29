// The task service over a private session bus, with a stand-in agent, consent question and pasta.

string root;
string folder;
TestDBus bus;
Subprocess service;
DBusConnection connection;

const string NAME = "com.oculusdesktop.AgentTasks";
const string OBJECT = "/com/oculusdesktop/AgentTasks";

const string AGENT = """#!/bin/bash
# Asked which models there are
case "$*" in *--input-format*)
    read request
    echo '{"type":"control_response","response":{"response":{"models":[{"value":"opus","resolvedModel":"claude-opus-9","displayName":"Opus 9"}]}}}'
    exit 0 ;;
esac
prompt=$(cat)
case "$prompt" in *sleep*) sleep 60 ;; esac
echo changed > /work/file
[ -e "$TASKS_TEST_PRIVATE" ] && echo VISIBLE-ENV
[ -e /home/agent/private.txt ] || ls /var/home/*/private.txt 2>/dev/null
id -u > /out/uid
cat $HOME/.claude/.credentials.json > /out/signin.json
echo "$@" > /out/args
env | grep -E '^ANTHROPIC_' > /out/env
[ -n "$ANTHROPIC_BASE_URL" ] && curl -s --max-time 10 -d '{"model":"anthropic:other"}' $ANTHROPIC_BASE_URL/v1/messages > /out/gate
echo "$prompt" > /out/review.json
ln -s /etc/passwd /out/link
echo "read $(cat /work/other)"
""";

const string CONSENT = """#!/bin/sh
here=$(dirname "$0")
echo "$@" >> "$here/asked"
exit $(cat "$here/answer")
""";

// Takes pasta's place: drops its options and the firewall step, and runs the sandbox
const string PASTA = """#!/bin/bash
while [ "$1" != -- ]; do shift; done
shift 5
exec "$@"
""";

void put (string path, string text, int mode = 0600) {
    try {
        DirUtils.create_with_parents (Path.get_dirname (path), 0700);
        FileUtils.set_contents (path, text);
    } catch (FileError e) {
        error (e.message);
    }
    FileUtils.chmod (path, mode);
}

string contents (string path) {
    try {
        string text;
        FileUtils.get_contents (path, out text);
        return text;
    } catch (FileError e) {
        return "";
    }
}

string at (string name) {
    return Path.build_filename (root, name);
}

Variant call (string method, Variant? args, string reply, UnixFDList? fds = null) throws Error {
    return connection.call_with_unix_fd_list_sync (NAME, OBJECT, NAME, method, args, new VariantType (reply),
        DBusCallFlags.NONE, 20000, fds);
}

// The model service's place: one installed model, and a note of what reaches it
void serve_models (SocketListener listener) {
    try {
        while (true) {
            var client = listener.accept ();
            var buffer = new uint8[65536];
            var request = new StringBuilder ();
            var input = client.input_stream;
            while (true) {
                var n = input.read (buffer);
                if (n <= 0) break;
                request.append_len ((string) buffer, n);
                if ("\r\n\r\n" in request.str && (request.str.has_prefix ("GET ") || request.str.has_suffix ("}"))) break;
            }
            var body = "{\"data\":[{\"id\":\"fake-local\"}]}";
            if ("/oculus/v1/catalog" in request.str) {
                body = "{\"models\":[{\"id\":\"fake-local\",\"name\":\"Fake Local\",\"kind\":\"coding\",\"tools\":true}]}";
            } else if (request.str.has_prefix ("POST ")) {
                put (at ("reached"), request.str);
                body = "served";
            }
            client.output_stream.write_all ("HTTP/1.1 200 OK\r\nContent-Length: %d\r\nConnection: close\r\n\r\n%s".printf (body.length, body).data, null);
            client.close ();
        }
    } catch (Error e) {
        debug ("%s", e.message);
    }
}

string run (string prompt, bool commands, string title = "A task", string? where = null, string model = "") throws Error {
    var fds = new UnixFDList ();
    var fd = Posix.open (where ?? folder, Posix.O_RDONLY);
    var index = fds.append (fd);
    Posix.close (fd);
    var options = new VariantBuilder (new VariantType ("a{sv}"));
    options.add ("{sv}", "agent", new Variant.string ("claude"));
    options.add ("{sv}", "commands", new Variant.boolean (commands));
    if (model != "") options.add ("{sv}", "model", new Variant.string (model));
    var reply = call ("Run", new Variant ("(ssha{sv})", title, prompt, index, options), "(s)", fds);
    string id;
    reply.get ("(s)", out id);
    return id;
}

string state_of (string id) throws Error {
    string state, message;
    call ("Status", new Variant ("(s)", id), "(ss)").get ("(ss)", out state, out message);
    return state;
}

string finish (string id) throws Error {
    for (int i = 0; i < 600; i++) {
        var state = state_of (id);
        if (state != "asking" && state != "queued" && state != "running") return state;
        Thread.usleep (50000);
    }
    return "stuck";
}

int asked () {
    var lines = contents (at ("asked")).split ("\n");
    return lines.length > 0 ? lines.length - 1 : 0;
}

void forget (string answer) {
    FileUtils.unlink (at ("asked"));
    put (at ("config/glib-2.0/settings/keyfile"), "[com/oculusdesktop/agent]\ntask-apps=@as []\n");
    put (at ("answer"), answer);
}

// The service notices a changed settings file a moment later
void settle () {
    Thread.usleep (500000);
}

void test_agents () {
    try {
        var reply = call ("ListAgents", null, "(a(ssbb))");
        var agents = reply.get_child_value (0);
        bool found = false;
        for (size_t i = 0; i < agents.n_children (); i++) {
            string id, name;
            bool runs, preferred;
            agents.get_child_value (i).get ("(ssbb)", out id, out name, out runs, out preferred);
            if (id == "claude") found = runs && preferred;
        }
        assert_true (found);
    } catch (Error e) {
        error (e.message);
    }
}

void test_denied () {
    forget ("1");
    settle ();
    try {
        var id = run ("review", false);
        assert_cmpstr (finish (id), CompareOperator.EQ, "denied");
    } catch (Error e) {
        error (e.message);
    }
    assert_cmpint (asked (), CompareOperator.EQ, 1);
    assert_true ("Claude Code Anthropic read" in contents (at ("asked")));
}

void test_once () {
    forget ("0");
    settle ();
    // Progress is announced under the name apps listen for
    var states = new StringBuilder ();
    var watch = connection.signal_subscribe (NAME, NAME, "Changed", OBJECT, null, DBusSignalFlags.NONE,
        (c, sender, path, iface, name, parameters) => {
            states.append (parameters.get_child_value (1).get_string () + " ");
        });
    try {
        foreach (var commands in new bool[] { false, true }) {
            var id = run ("the prompt", commands);
            assert_cmpstr (finish (id), CompareOperator.EQ, "done");
        }
    } catch (Error e) {
        error (e.message);
    }
    assert_cmpint (asked (), CompareOperator.EQ, 2);
    while (MainContext.default ().iteration (false)) {
    }
    assert_true ("queued running done " in states.str);
    connection.signal_unsubscribe (watch);
}

void test_results () {
    forget ("0");
    settle ();
    try {
        foreach (var commands in new bool[] { false, true }) {
            var id = run ("the prompt", commands);
            assert_cmpstr (finish (id), CompareOperator.EQ, "done");
            var reply = call ("Result", new Variant ("(s)", id), "(sa(say))");
            var answer = reply.get_child_value (0).get_string ();
            assert_true ("read from the folder" in answer);
            assert_false ("VISIBLE-ENV" in answer);
            assert_false ("private.txt" in answer);
            var files = reply.get_child_value (1);
            var seen = new HashTable<string, string> (str_hash, str_equal);
            for (size_t i = 0; i < files.n_children (); i++) {
                var data = files.get_child_value (i).get_child_value (1).get_data_as_bytes ();
                var text = data.get_size () > 0 ? ((string) data.get_data ()).substring (0, (long) data.get_size ()) : "";
                assert_false ("ACCESS-SECRET-0123456789" in text);
                assert_false ("REFRESH-SECRET" in text);
                seen.insert (files.get_child_value (i).get_child_value (0).get_string (), text.strip ());
            }
            assert_false (seen.contains ("link"));
            assert_true ("[removed]" in seen.lookup ("signin.json"));
            assert_cmpstr (seen.lookup ("uid"), CompareOperator.EQ, "%u".printf ((uint) Posix.getuid ()));
            assert_cmpstr (seen.lookup ("review.json"), CompareOperator.EQ, "the prompt");
        }
        // The folder handed over is as it was, and nothing of a job is left
        assert_cmpstr (contents (Path.build_filename (folder, "file")), CompareOperator.EQ, "original");
        assert_null (Dir.open (at ("jobs")).read_name ());
    } catch (Error e) {
        error (e.message);
    }
}

HashTable<string, string> files_of (string id) throws Error {
    var files = call ("Result", new Variant ("(s)", id), "(sa(say))").get_child_value (1);
    var seen = new HashTable<string, string> (str_hash, str_equal);
    for (size_t i = 0; i < files.n_children (); i++) {
        var data = files.get_child_value (i).get_child_value (1).get_data_as_bytes ();
        var text = data.get_size () > 0 ? ((string) data.get_data ()).substring (0, (long) data.get_size ()) : "";
        seen.insert (files.get_child_value (i).get_child_value (0).get_string (), text.strip ());
    }
    return seen;
}

void test_models () {
    forget ("0");
    settle ();
    try {
        var reply = call ("ListModels", new Variant ("(s)", "claude"), "(a(sss)s)");
        var models = reply.get_child_value (0);
        var all = new StringBuilder ();
        for (size_t i = 0; i < models.n_children (); i++) {
            string id, name, group;
            models.get_child_value (i).get ("(sss)", out id, out name, out group);
            all.append_printf ("%s=%s ", id, group);
        }
        assert_true ("local:fake-local=local" in all.str);
        assert_true ("cloud:opus=cloud" in all.str);

        foreach (var commands in new bool[] { false, true }) {
            FileUtils.unlink (at ("reached"));
            var id = run ("the prompt", commands, "A task", null, "local:");
            assert_cmpstr (finish (id), CompareOperator.EQ, "done");
            var seen = files_of (id);
            // The agent is pointed at this computer, and its vendor sign-in stays outside
            assert_true ("ANTHROPIC_MODEL=fake-local" in seen.lookup ("env"));
            assert_cmpstr (seen.lookup ("signin.json"), CompareOperator.EQ, "");
            assert_cmpstr (seen.lookup ("gate"), CompareOperator.EQ, "served");
            assert_true ("\"model\":\"fake-local\"" in contents (at ("reached")));
        }
        assert_true ("Claude Code Anthropic commands local" in contents (at ("asked")));

        var id = run ("the prompt", false, "A task", null, "cloud:opus");
        assert_cmpstr (finish (id), CompareOperator.EQ, "done");
        assert_true (files_of (id).lookup ("args").has_prefix ("--model opus -p"));
    } catch (Error e) {
        error (e.message);
    }
    refused_model ("opus");
    refused_model ("local:not-installed");
}

void refused_model (string model) {
    try {
        run ("prompt", false, "A task", null, model);
        assert_not_reached ();
    } catch (Error e) {
        assert_true ("com.oculusdesktop.AgentTasks.Error" in e.message);
    }
}

void test_always () {
    forget ("10");
    settle ();
    try {
        assert_cmpstr (finish (run ("one", false)), CompareOperator.EQ, "done");
        assert_cmpstr (finish (run ("two", false)), CompareOperator.EQ, "done");
        assert_cmpint (asked (), CompareOperator.EQ, 1);
        assert_true ("org.example.App" in contents (at ("config/glib-2.0/settings/keyfile")));
        // Removed in Settings, the app is asked about again
        forget ("1");
        settle ();
        assert_cmpstr (finish (run ("three", false)), CompareOperator.EQ, "denied");
        assert_cmpint (asked (), CompareOperator.EQ, 1);
    } catch (Error e) {
        error (e.message);
    }
}

void test_cancel () {
    forget ("0");
    settle ();
    try {
        foreach (var commands in new bool[] { false, true }) {
            string[] ids = {};
            for (int i = 0; i < 3; i++) ids += run ("sleep", commands);
            // Two at once; the third waits, whichever it turns out to be
            int running = 0;
            for (int i = 0; i < 100 && running < 2; i++) {
                Thread.usleep (50000);
                running = 0;
                foreach (var id in ids) if (state_of (id) == "running") running++;
            }
            Thread.usleep (500000);
            string waiting = "";
            running = 0;
            foreach (var id in ids) {
                if (state_of (id) == "running") running++;
                if (state_of (id) == "queued") waiting = id;
            }
            assert_cmpint (running, CompareOperator.EQ, 2);
            assert_cmpstr (waiting, CompareOperator.NE, "");
            // The waiting one first, so that it cannot start in another's place
            call ("Cancel", new Variant ("(s)", waiting), "()");
            foreach (var id in ids) {
                call ("Cancel", new Variant ("(s)", id), "()");
                assert_cmpstr (finish (id), CompareOperator.EQ, "cancelled");
            }
        }
        assert_null (Dir.open (at ("jobs")).read_name ());
    } catch (Error e) {
        error (e.message);
    }
}

void refused (string title, string prompt, string? where = null) {
    try {
        run (prompt, false, title, where);
        assert_not_reached ();
    } catch (Error e) {
        assert_true ("com.oculusdesktop.AgentTasks.Error" in e.message);
    }
}

void test_refused () {
    forget ("0");
    refused ("", "prompt");
    refused ("A task", "");
    refused ("A task", "prompt", at ("home"));
    refused ("A task", "prompt", "/");
    put (at ("policy/%u".printf ((uint) Posix.getuid ())), "");
    refused ("A task", "prompt");
    FileUtils.unlink (at ("policy/%u".printf ((uint) Posix.getuid ())));
    assert_cmpint (asked (), CompareOperator.EQ, 0);
}

bool sandbox_works () {
    try {
        var probe = new Subprocess (SubprocessFlags.STDERR_SILENCE, "bwrap", "--unshare-all", "--ro-bind", "/", "/",
            "--proc", "/proc", "--dev", "/dev", "--tmpfs", "/tmp", "true");
        probe.wait ();
        return probe.get_successful ();
    } catch (Error e) {
        return false;
    }
}

void remove_all (string path) {
    try {
        new Subprocess (SubprocessFlags.NONE, "sh", "-c", "chmod -R u+rwx \"$0\"; rm -rf \"$0\"", path).wait ();
    } catch (Error e) {
        error (e.message);
    }
}

int main (string[] args) {
    Test.init (ref args);
    // Nothing may connect to the session's own bus before the private one stands in for it
    Environment.set_variable ("GIO_USE_VFS", "local", true);
    var binary = Environment.get_variable ("TASKS_TEST_AGENT");
    var source = Environment.get_variable ("TASKS_TEST_SOURCE");
    if (binary == null || source == null || !sandbox_works ()) {
        // Under TAP a skip is a plan of no tests. print() would turn it into a comment
        stdout.printf ("1..0 # SKIP no sandbox here\n");
        return 0;
    }
    try {
        root = DirUtils.make_tmp ("tasks-test-XXXXXX");
    } catch (FileError e) {
        error (e.message);
    }
    bus = new TestDBus (TestDBusFlags.NONE);
    bus.up ();
    folder = at ("folder");
    put (Path.build_filename (folder, "file"), "original");
    put (Path.build_filename (folder, "other"), "from the folder");
    put (at ("home/private.txt"), "private");
    var expires = (new DateTime.now_utc ().to_unix () + 7200) * 1000;
    put (at ("home/.claude/.credentials.json"),
        "{\"claudeAiOauth\":{\"accessToken\":\"ACCESS-SECRET-0123456789\",\"refreshToken\":\"REFRESH-SECRET\",\"expiresAt\":%s}}".printf (expires.to_string ()));
    put (at ("claude"), AGENT, 0700);
    put (at ("consent"), CONSENT, 0700);
    put (at ("pasta"), PASTA, 0700);
    put (at ("answer"), "0");
    DirUtils.create (at ("jobs"), 0700);
    DirUtils.create (at ("run"), 0700);
    DirUtils.create (at ("policy"), 0700);
    DirUtils.create (at ("schemas"), 0700);

    try {
        var xml = "com.oculusdesktop.agent.gschema.xml";
        File.new_build_filename (source, "data", xml).copy (File.new_for_path (at ("schemas/" + xml)), FileCopyFlags.NONE);
        new Subprocess (SubprocessFlags.NONE, "glib-compile-schemas", at ("schemas")).wait_check ();

        var launcher = new SubprocessLauncher (SubprocessFlags.NONE);
        string[,] env = {
            { "HOME", at ("home") }, { "XDG_RUNTIME_DIR", at ("run") }, { "XDG_CONFIG_HOME", at ("config") },
            { "XDG_CACHE_HOME", at ("cache") },
            { "GSETTINGS_BACKEND", "keyfile" }, { "GSETTINGS_SCHEMA_DIR", at ("schemas") },
            { "OCULUS_AI_POLICY_DIR", at ("policy") }, { "OCULUS_AGENT_CATALOG", source + "/data/agents.json" },
            { "OCULUS_AGENT_TASK_TOOLS", source + "/data/task-tools.json" }, { "OCULUS_AGENT_TASK_TMP", at ("jobs") },
            { "OCULUS_AGENT_CLAUDE_BINARY", at ("claude") }, { "OCULUS_AGENT_CONSENT", at ("consent") },
            { "OCULUS_AGENT_PASTA", at ("pasta") }, { "OCULUS_AGENT_SCOPE", "" },
            { "OCULUS_AGENT_TASKS_CALLER", "org.example.App" }, { "TASKS_TEST_PRIVATE", at ("home/private.txt") }
        };
        for (int i = 0; i < env.length[0]; i++) launcher.setenv (env[i, 0], env[i, 1], true);
        DirUtils.create (at ("run/oculus-models"), 0700);
        var listener = new SocketListener ();
        SocketAddress used;
        listener.add_address (new UnixSocketAddress (at ("run/oculus-models/api.sock")), SocketType.STREAM, SocketProtocol.DEFAULT, null, out used);
        new Thread<void> ("models", () => serve_models (listener));
        service = launcher.spawn (binary, "--tasks-service");

        connection = Bus.get_sync (BusType.SESSION);
        for (int i = 0; i < 100; i++) {
            var reply = connection.call_sync ("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
                "NameHasOwner", new Variant ("(s)", NAME), new VariantType ("(b)"), DBusCallFlags.NONE, -1);
            if (reply.get_child_value (0).get_boolean ()) break;
            Thread.usleep (100000);
        }
    } catch (Error e) {
        error (e.message);
    }

    Test.add_func ("/tasks/agents", test_agents);
    Test.add_func ("/tasks/denied", test_denied);
    Test.add_func ("/tasks/once", test_once);
    Test.add_func ("/tasks/results", test_results);
    Test.add_func ("/tasks/models", test_models);
    Test.add_func ("/tasks/always", test_always);
    Test.add_func ("/tasks/cancel", test_cancel);
    Test.add_func ("/tasks/refused", test_refused);
    var status = Test.run ();

    service.force_exit ();
    connection = null;
    bus.down ();
    remove_all (root);
    return status;
}
