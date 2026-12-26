using OculusAgent;

// The usage limits, with every vendor stood in for: an HTTP server on this computer, and agents that answer as the
// real ones do. Each check runs in a process of its own (Test.subprocess), where no GLib type is registered yet, as in
// the launcher.

const string CLAUDE_BODY = """{"five_hour": {"utilization": 42}, "seven_day": {"utilization": 60}}""";
const string COPILOT_BODY = """{"copilot_plan": "pro",
    "quota_snapshots": {"premium_interactions": {"entitlement": 300, "remaining": 225}}}""";
const string OPENCODE_BODY = """{"usage": {"rolling": {"percent": 5}, "weekly": {"percent": 50}}}""";

const string CODEX = """#!/bin/sh
read line; echo '{"id":1,"result":{}}'
read line; read line
echo '{"id":2,"result":{"rateLimits":{"planType":"plus","primary":{"usedPercent":8,"windowDurationMins":300}}}}'
""";

const string AGY = """#!/bin/sh
echo '{"status":"SUCCESS","command":{"data":{"buckets":[{"window":"weekly","remainingFraction":0.7}]}}}'
""";

// On a thread of its own: the test waits for its subprocesses without running a main loop
class Vendors {
    private MainContext context = new MainContext ();
    private MainLoop loop;
    private Thread<void*> thread;
    private AsyncQueue<string> ready = new AsyncQueue<string> ();
    public string address;

    public Vendors () {
        loop = new MainLoop (context);
        thread = new Thread<void*> ("vendors", () => {
            context.push_thread_default ();
            var server = new Soup.Server (null);
            server.add_handler (null, (s, message, path, query) => {
                var body = path == "/api/oauth/usage" ? CLAUDE_BODY
                    : path == "/copilot_internal/user" ? COPILOT_BODY : OPENCODE_BODY;
                message.set_status (200, null);
                message.set_response ("application/json", Soup.MemoryUse.COPY, body.data);
            });
            try {
                server.listen_local (0, Soup.ServerListenOptions.IPV4_ONLY);
            } catch (Error e) {
                error (e.message);
            }
            ready.push ("http://127.0.0.1:%d".printf (server.get_uris ().data.get_port ()));
            loop.run ();
            server.disconnect ();
            context.pop_thread_default ();
            return null;
        });
        address = ready.pop ();
    }

    public void stop () {
        var quit = new IdleSource ();
        quit.set_callback (() => {
            loop.quit ();
            return Source.REMOVE;
        });
        quit.attach (context);
        thread.join ();
    }
}

void put_file (string path, string contents, int mode = 0600) {
    try {
        DirUtils.create_with_parents (Path.get_dirname (path), 0700);
        FileUtils.set_contents (path, contents);
    } catch (FileError e) {
        error (e.message);
    }
    FileUtils.chmod (path, mode);
}

// A home of the test's own with every agent installed and signed in. Subprocesses inherit it through the environment.
void make_home (string root, string catalog, string address) {
    put_file (Path.build_filename (root, "claude", ".credentials.json"), """{"claudeAiOauth":{"accessToken":"t"}}""");
    put_file (Path.build_filename (root, "codex", "auth.json"), """{"tokens":{}}""");
    put_file (Path.build_filename (root, "data", "opencode", "auth.json"), """{"opencode-go":{"key":"k"}}""");
    put_file (Path.build_filename (root, "bin", "codex"), CODEX, 0700);
    put_file (Path.build_filename (root, "bin", "agy"), AGY, 0700);
    Environment.set_variable ("HOME", root, true);
    Environment.set_variable ("CLAUDE_CONFIG_DIR", Path.build_filename (root, "claude"), true);
    Environment.set_variable ("CODEX_HOME", Path.build_filename (root, "codex"), true);
    Environment.set_variable ("XDG_DATA_HOME", Path.build_filename (root, "data"), true);
    Environment.set_variable ("XDG_CACHE_HOME", Path.build_filename (root, "cache"), true);
    Environment.set_variable ("GH_TOKEN", "gh", true);
    Environment.unset_variable ("COPILOT_QUOTA_TOKEN");
    Environment.unset_variable ("CODEX_ACCESS_TOKEN");
    Environment.unset_variable ("OPENCODE_API_KEY");
    Environment.unset_variable ("OPENCODE_GO_API_KEY");
    Environment.set_variable ("OCULUS_AGENT_USAGE_BASE", address, true);
    Environment.set_variable ("OCULUS_AGENT_CATALOG", catalog, true);
    Environment.set_variable ("OCULUS_AGENT_CODEX_BINARY", Path.build_filename (root, "bin", "codex"), true);
    Environment.set_variable ("OCULUS_AGENT_AGY_BINARY", Path.build_filename (root, "bin", "agy"), true);
    // Only asked whether they are there
    foreach (var name in new string[] { "CLAUDE", "COPILOT", "OPENCODE" }) {
        Environment.set_variable ("OCULUS_AGENT_%s_BINARY".printf (name), "/usr/bin/true", true);
    }
    foreach (var name in new string[] { "GEMINI", "QWEN", "GOOSE" }) {
        Environment.set_variable ("OCULUS_AGENT_%s_BINARY".printf (name), "", true);
    }
}

// "id status percent,percent" for each agent
string summary (Usage[] usage) {
    string[] lines = {};
    foreach (var u in usage) {
        string[] percents = {};
        for (int i = 0; i < u.limits.length; i++) percents += "%.0f".printf (u.limits[i].percent * 100);
        lines += "%s %s %s".printf (u.agent.id, u.status, string.joinv (",", percents));
    }
    qsort_with_data<string> (lines, sizeof (string), (a, b) => strcmp (a, b));
    return string.joinv ("; ", lines);
}

const string ALL = "agy ok 30; claude ok 42,60; codex ok 8; copilot ok 25; opencode ok 5,50";

void test_every_agent () {
    if (Test.subprocess ()) {
        assert_cmpstr (summary (Usage.collect ()), CompareOperator.EQ, ALL);
        // And again from the cache
        assert_cmpstr (summary (Usage.collect ()), CompareOperator.EQ, ALL);
        return;
    }
    Test.trap_subprocess (null, 30 * TimeSpan.SECOND, 0);
    Test.trap_assert_passed ();
}

// Checks asked at once must never wait on each other. They deadlocked about one start in two when each had a thread.
void test_never_hangs () {
    if (Test.subprocess ()) {
        FileUtils.unlink (Path.build_filename (Environment.get_variable ("XDG_CACHE_HOME"), "oculus-agent", "usage.json"));
        assert_cmpstr (summary (Usage.collect ()), CompareOperator.EQ, ALL);
        return;
    }
    for (int i = 0; i < 30; i++) {
        Test.trap_subprocess (null, 30 * TimeSpan.SECOND, 0);
        Test.trap_assert_passed ();
    }
}

Vendors? vendors = null;
string root;

void remove_tree (string path) {
    if (FileUtils.test (path, FileTest.IS_DIR) && !FileUtils.test (path, FileTest.IS_SYMLINK)) {
        try {
            var dir = Dir.open (path);
            unowned string? name;
            while ((name = dir.read_name ()) != null) {
                remove_tree (Path.build_filename (path, name));
            }
        } catch (FileError e) {
            error (e.message);
        }
    }
    assert_cmpint (FileUtils.remove (path), CompareOperator.EQ, 0);
}

// A subprocess of a case runs these too, but has its parent's environment, home and vendors already
void set_up (void* fixture) {
    if (Test.subprocess ()) {
        return;
    }
    vendors = new Vendors ();
    try {
        root = DirUtils.make_tmp ("oculus-agent-usage-XXXXXX");
    } catch (FileError e) {
        error (e.message);
    }
    make_home (root, Environment.get_variable ("USAGE_TEST_CATALOG"), vendors.address);
}

void tear_down (void* fixture) {
    if (Test.subprocess ()) {
        return;
    }
    vendors.stop ();
    vendors = null;
    remove_tree (root);
}

int main (string[] args) {
    Test.init (ref args);
    var suite = new TestSuite ("usage");
    suite.add (new TestCase ("every-agent", set_up, (fixture) => test_every_agent (), tear_down));
    suite.add (new TestCase ("never-hangs", set_up, (fixture) => test_never_hangs (), tear_down));
    TestSuite.get_root ().add_suite ((owned) suite);
    return Test.run ();
}
