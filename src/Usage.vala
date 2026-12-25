namespace OculusAgent {

// How much of each agent's subscription allowance is used. Each agent is asked in its own way: with the sign-in it
// stored (read, never written or renewed, and sent only to that agent's vendor), or by running the agent's own
// command and letting it handle the sign-in. The ways follow Omarchy's agent usage collectors. Most of these
// interfaces are not documented by their vendors, so any of them can fail, and a failure is only that agent's.

public class Limit : Object {
    // "5h", "week", "month" or "other" (then `minutes` says how long, 0 when unknown)
    public string window = "other";
    // The model or model group the window is for; empty for the plan's own
    public string name = "";
    public int minutes;
    // 0 to 1
    public double percent;
    // Unix time, 0 when not known
    public int64 resets_at;

    public Limit (string window, double percent, int64 resets_at, string name = "", int minutes = 0) {
        this.window = window;
        this.percent = percent.clamp (0.0, 1.0);
        this.resets_at = resets_at;
        this.name = name;
        this.minutes = minutes;
    }

    // The order shown: the plan's own windows before a model's, shortest first
    public int rank () {
        var span = window == "5h" ? 0 : window == "week" ? 1 : window == "month" ? 2 : 3;
        return (name == "" ? 0 : 10) + span;
    }
}

public class Usage : Object {
    // "ok", "signed-out", "paused" (the stored sign-in waits for the agent to renew it), "unsupported" (there are no
    // limits to read for this agent or plan) or "unavailable" (the check failed)
    public string status = "ok";
    public string plan = "";
    public string message = "";
    // The limits are from an earlier check, because the last one failed
    public bool stale;
    public int64 fetched_at;
    // Not asked again before this
    public int64 retry_at;
    public GenericArray<Limit> limits = new GenericArray<Limit> ();

    // Set before the check runs
    public Agent agent;
    public string binary;
    public string path;

    const int REUSE_SECONDS = 60;
    const int RATE_LIMITED_SECONDS = 300;

    public Usage.failed (string status, string message) {
        this.status = status;
        this.message = message;
    }

    static int64 now () {
        return new DateTime.now_utc ().to_unix ();
    }

    // What the check in progress found
    private Usage? answer;

    // Every installed agent, asked at the same time so that a slow one does not hold up the rest. All on this thread:
    // checks in threads of their own could deadlock in GLib, each registering types the other was waiting for.
    public static Usage[] collect () {
        var cache = read_cache ();
        Usage[] results = {};
        bool[] asked = {};
        var loop = new MainLoop ();
        int running = 0;
        foreach (var a in Agent.all ()) {
            var binary = a.find ();
            if (binary == null) continue;
            var kept = cache.lookup (a.id);
            if (kept != null && kept.retry_at > now ()) {
                kept.agent = a;
                results += kept;
                asked += false;
                continue;
            }
            var request = new Usage () { agent = a, binary = binary, path = Provision.prepared_path (a) };
            results += request;
            asked += true;
            running++;
            request.check.begin ((source, res) => {
                var checked = (Usage) source;
                checked.answer = checked.check.end (res);
                if (--running == 0) loop.quit ();
            });
        }
        if (running > 0) loop.run ();
        for (int i = 0; i < results.length; i++) {
            if (asked[i]) {
                var a = results[i].agent;
                results[i] = merge (results[i].answer, cache.lookup (a.id));
                results[i].agent = a;
                cache.insert (a.id, results[i]);
            }
            results[i].expire ();
        }
        write_cache (cache);
        return results;
    }

    async Usage check () {
        Usage result;
        switch (agent.id) {
            case "claude": result = yield claude (); break;
            case "codex": result = yield codex (); break;
            case "agy": result = yield antigravity (); break;
            case "copilot": result = yield copilot (); break;
            case "opencode": result = yield opencode (); break;
            default: result = new Usage.failed ("unsupported", ""); break;
        }
        return result;
    }

    // What is shown after a check: a good answer as it is; after a check that could not be made, the last good numbers
    static Usage merge (Usage fresh, Usage? kept) {
        var time = now ();
        if (fresh.status == "ok") fresh.fetched_at = time;
        if (fresh.retry_at == 0) fresh.retry_at = time + REUSE_SECONDS;
        if ((fresh.status == "unavailable" || fresh.status == "paused") && kept != null && kept.limits.length > 0) {
            fresh.limits = kept.limits;
            fresh.plan = kept.plan;
            fresh.fetched_at = kept.fetched_at;
            fresh.stale = true;
        }
        var sorted = fresh.limits;
        sorted.sort ((a, b) => a.rank () - b.rank ());
        return fresh;
    }

    // A window whose reset has passed since it was read has nothing used in it
    void expire () {
        for (int i = 0; i < limits.length; i++) {
            var l = limits[i];
            if (l.resets_at > 0 && l.resets_at <= now ()) {
                l.percent = 0;
                l.resets_at = 0;
            }
        }
    }

    // ---- JSON ----

    static Json.Object? object (Json.Object? o, string member) {
        if (o == null || !o.has_member (member)) return null;
        var node = o.get_member (member);
        return node.get_node_type () == Json.NodeType.OBJECT ? node.get_object () : null;
    }

    static Json.Array? array (Json.Object? o, string member) {
        if (o == null || !o.has_member (member)) return null;
        var node = o.get_member (member);
        return node.get_node_type () == Json.NodeType.ARRAY ? node.get_array () : null;
    }

    static string text (Json.Object? o, string member) {
        if (o == null || !o.has_member (member)) return "";
        var node = o.get_member (member);
        return node.get_node_type () == Json.NodeType.VALUE && node.get_value_type () == typeof (string) ? node.get_string () : "";
    }

    static bool number (Json.Object? o, string member, out double value) {
        value = 0;
        if (o == null || !o.has_member (member)) return false;
        var node = o.get_member (member);
        if (node.get_node_type () != Json.NodeType.VALUE) return false;
        var type = node.get_value_type ();
        if (type == typeof (int64)) value = (double) node.get_int ();
        else if (type == typeof (double)) value = node.get_double ();
        else if (type == typeof (string)) return double.try_parse (node.get_string (), out value) && value.is_finite ();
        else return false;
        return true;
    }

    static int64 time_of (string iso) {
        if (iso == "") return 0;
        var time = new DateTime.from_iso8601 (iso, new TimeZone.utc ());
        return time == null ? 0 : time.to_unix ();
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

    static Json.Object? read_json (string file) {
        try {
            string data;
            FileUtils.get_contents (file, out data);
            return parse (data);
        } catch (FileError e) {
            return null;
        }
    }

    // ---- HTTP ----

    // The vendor's address. The tests point it at a server of their own, and only one on this computer is accepted,
    // because a sign-in is sent there.
    static string address (string origin, string path) {
        var base_url = Environment.get_variable ("OCULUS_AGENT_USAGE_BASE");
        if (base_url != null) {
            try {
                if (GLib.Uri.parse (base_url, UriFlags.NONE).get_host () == "127.0.0.1") return base_url + path;
            } catch (Error e) {
                warning ("Ignoring OCULUS_AGENT_USAGE_BASE: %s", e.message);
            }
        }
        return origin + path;
    }

    // A GET with a bearer token. Redirects are not followed, so the token only goes to the address given.
    static async Json.Object? get_json (string url, string token, string? header, string? value, out uint code) {
        code = 0;
        var session = new Soup.Session () { timeout = 10, user_agent = "oculus-agent" };
        var message = new Soup.Message ("GET", url);
        if (message == null) return null;
        message.add_flags (Soup.MessageFlags.NO_REDIRECT);
        message.request_headers.append ("Authorization", "Bearer " + token);
        message.request_headers.append ("Accept", "application/json");
        if (header != null) message.request_headers.append (header, value);
        try {
            var bytes = yield session.send_and_read_async (message, Priority.DEFAULT, null);
            code = message.status_code;
            if (code != 200 || bytes.get_size () == 0) return null;
            var parser = new Json.Parser ();
            parser.load_from_stream (new MemoryInputStream.from_bytes (bytes));
            var root = parser.get_root ();
            return root != null && root.get_node_type () == Json.NodeType.OBJECT ? root.get_object () : null;
        } catch (Error e) {
            return null;
        }
    }

    static Usage http_failure (uint code, string vendor) {
        if (code == 401 || code == 403) return new Usage.failed ("signed-out", "%s refused the sign-in.".printf (vendor));
        var failure = new Usage.failed ("unavailable", code == 0 ? "%s could not be reached.".printf (vendor) : "%s answered %u.".printf (vendor, code));
        if (code == 429) failure.retry_at = now () + RATE_LIMITED_SECONDS;
        return failure;
    }

    // ---- Claude Code ----

    async Usage claude () {
        var dir = Environment.get_variable ("CLAUDE_CONFIG_DIR");
        if (dir == null || dir == "") dir = Path.build_filename (Environment.get_home_dir (), ".claude");
        var oauth = object (read_json (Path.build_filename (dir, ".credentials.json")), "claudeAiOauth");
        var token = text (oauth, "accessToken");
        if (token == "") return new Usage.failed ("signed-out", "No Claude subscription sign-in.");
        double expires, refresh_expires;
        if (number (oauth, "expiresAt", out expires) && expires > 0 && expires / 1000 <= now ()) {
            // Claude Code renews it when it next runs. Renewing it here would replace the sign-in it holds.
            if (number (oauth, "refreshTokenExpiresAt", out refresh_expires) && refresh_expires / 1000 <= now ()) {
                return new Usage.failed ("signed-out", "The sign-in has expired.");
            }
            return new Usage.failed ("paused", "The sign-in is renewed when Claude Code next runs.");
        }

        uint code;
        var data = yield get_json (address ("https://api.anthropic.com", "/api/oauth/usage"), token, "anthropic-beta", "oauth-2025-04-20", out code);
        if (data == null) return http_failure (code, "Anthropic");

        var result = new Usage ();
        result.plan = capitalize (text (oauth, "subscriptionType"));
        MatchInfo match;
        if (/max_([0-9]+x)/.match (text (oauth, "rateLimitTier"), 0, out match)) {
            result.plan = "%s %s".printf (result.plan == "" ? "Max" : result.plan, match.fetch (1));
        }
        // The plan's own name, as Claude Code last read it, is better than one put together from the sign-in
        var override_dir = Environment.get_variable ("CLAUDE_CONFIG_DIR");
        var settings_dir = override_dir != null && override_dir != "" ? override_dir : Environment.get_home_dir ();
        var display = text (object (read_json (Path.build_filename (settings_dir, ".claude.json")), "oauthAccount"), "planDisplayName");
        if (display != "") result.plan = display;
        // Percentages from 0 to 100
        double used;
        var session = object (data, "five_hour");
        if (number (session, "utilization", out used)) result.limits.add (new Limit ("5h", used / 100, time_of (text (session, "resets_at"))));
        var week = object (data, "seven_day");
        if (number (week, "utilization", out used)) result.limits.add (new Limit ("week", used / 100, time_of (text (week, "resets_at"))));
        var scoped = array (data, "limits");
        if (scoped != null) {
            var seen = new GenericSet<string> (str_hash, str_equal);
            for (uint i = 0; i < scoped.get_length (); i++) {
                var node = scoped.get_element (i);
                if (node.get_node_type () != Json.NodeType.OBJECT) continue;
                var entry = node.get_object ();
                var model = object (object (entry, "scope"), "model");
                var name = text (model, "display_name");
                if (name == "") name = text (model, "id");
                var kind = text (entry, "kind").down ();
                // The plan's own 5-hour window, should it come only in this list
                if (model == null && kind == "session" && session == null && number (entry, "percent", out used)) {
                    result.limits.add (new Limit ("5h", used / 100, time_of (text (entry, "resets_at"))));
                    continue;
                }
                if (name == "" || seen.contains (name + kind) || !number (entry, "percent", out used)) continue;
                seen.add (name + kind);
                var window = kind.contains ("month") ? "month" : (kind.contains ("week") || kind.contains ("day")) ? "week"
                    : (kind.contains ("hour") || kind.contains ("session")) ? "5h" : "other";
                result.limits.add (new Limit (window, used / 100, time_of (text (entry, "resets_at")), name));
            }
        }
        if (result.limits.length == 0) return new Usage.failed ("unavailable", "Anthropic returned no limits.");
        return result;
    }

    static string capitalize (string word) {
        return word == "" ? "" : word.substring (0, 1).up () + word.substring (1).replace ("_", " ");
    }

    // ---- Codex ----

    // Codex's own app-server is asked, which handles the sign-in itself
    async Usage codex () {
        var home = Environment.get_variable ("CODEX_HOME");
        if (home == null || home == "") home = Path.build_filename (Environment.get_home_dir (), ".codex");
        var auth = read_json (Path.build_filename (home, "auth.json"));
        var access = Environment.get_variable ("CODEX_ACCESS_TOKEN");
        // Without a sign-in the app-server is not started: starting it is not free
        if (auth == null && (access == null || access == "")) return new Usage.failed ("signed-out", "Codex is not signed in.");
        if (text (auth, "auth_mode") == "apikey" || (text (auth, "OPENAI_API_KEY") != "" && object (auth, "tokens") == null)) {
            return new Usage.failed ("unsupported", "An API key has no plan limits.");
        }

        Subprocess child;
        try {
            var launcher = new SubprocessLauncher (SubprocessFlags.STDIN_PIPE | SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_SILENCE);
            launcher.setenv ("PATH", path, true);
            child = spawn_argv (launcher, { "timeout", "20", binary, "-s", "read-only", "-a", "on-request", "app-server" });
        } catch (Error e) {
            return new Usage.failed ("unavailable", e.message);
        }
        Json.Object? answer = null;
        try {
            var input = child.get_stdin_pipe ();
            var output = new DataInputStream (child.get_stdout_pipe ());
            send (input, "{\"id\":1,\"method\":\"initialize\",\"params\":{\"clientInfo\":{\"name\":\"oculus-agent\",\"version\":\"1\"}}}");
            if ((yield reply (output, 1)) != null) {
                send (input, "{\"method\":\"initialized\",\"params\":{}}");
                send (input, "{\"id\":2,\"method\":\"account/rateLimits/read\",\"params\":{}}");
                answer = yield reply (output, 2);
            }
        } catch (Error e) {
            debug ("Codex app-server: %s", e.message);
        }
        child.force_exit ();

        var error = object (answer, "error");
        if (error != null && text (error, "message").down ().contains ("auth")) return new Usage.failed ("signed-out", text (error, "message"));
        var data = object (answer, "result");
        var result = new Usage ();
        var buckets = object (data, "rateLimitsByLimitId");
        if (buckets != null && buckets.get_size () > 0) {
            foreach (var id in buckets.get_members ()) {
                var bucket = object (buckets, id);
                var name = text (bucket, "limitName");
                // The "codex" bucket is the plan's own; any other is a model's allowance
                var general = id == "codex" || (buckets.get_size () == 1 && name == "");
                codex_bucket (result, bucket, general ? "" : (name == "" ? id : name), general);
            }
        } else {
            codex_bucket (result, object (data, "rateLimits"), "", true);
        }
        if (result.limits.length == 0) return new Usage.failed ("unavailable", "Codex gave no rate limits.");
        return result;
    }

    static void send (OutputStream input, string line) throws Error {
        input.write_all ((line + "\n").data, null);
        input.flush ();
    }

    // The answer with this id, past any notifications; null when the server stops first
    static async Json.Object? reply (DataInputStream output, int id) throws Error {
        string? line;
        while ((line = yield output.read_line_async ()) != null) {
            var message = parse (line);
            double got;
            if (number (message, "id", out got) && (int) got == id && !message.has_member ("method")) return message;
        }
        return null;
    }

    static void codex_bucket (Usage result, Json.Object? bucket, string name, bool general) {
        if (bucket == null) return;
        if (general && text (bucket, "planType") != "") result.plan = capitalize (text (bucket, "planType"));
        foreach (var member in new string[] { "primary", "secondary" }) {
            var window = object (bucket, member);
            double used, minutes, resets;
            if (!number (window, "usedPercent", out used)) continue;
            number (window, "windowDurationMins", out minutes);
            number (window, "resetsAt", out resets);
            var span = minutes == 300 ? "5h" : minutes == 10080 ? "week" : minutes >= 28 * 24 * 60 ? "month" : "other";
            result.limits.add (new Limit (span, used / 100, (int64) resets, name, (int) minutes));
        }
    }

    // ---- Antigravity ----

    // agy's own /usage command is run, which handles the sign-in itself
    async Usage antigravity () {
        string output, errors;
        int exit;
        try {
            // Even with nothing on its input, agy opens a browser when it needs a sign-in
            var shadow = Path.build_filename (cache_dir (), "no-browser");
            DirUtils.create_with_parents (shadow, 0700);
            FileUtils.symlink ("/usr/bin/true", Path.build_filename (shadow, "xdg-open"));
            var launcher = new SubprocessLauncher (SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_PIPE);
            launcher.setenv ("PATH", shadow + ":" + path, true);
            launcher.setenv ("BROWSER", "/usr/bin/true", true);
            var child = spawn_argv (launcher, { "timeout", "30", binary, "-p", "/usage", "--output-format", "json", "--log-file", "/dev/null" });
            yield child.communicate_utf8_async (null, null, out output, out errors);
            exit = child.get_if_exited () ? child.get_exit_status () : 1;
        } catch (Error e) {
            return new Usage.failed ("unavailable", e.message);
        }
        if ((output + errors).down ().contains ("authentication required")) return new Usage.failed ("signed-out", "Antigravity is not signed in.");
        var payload = parse (output);
        var status = text (payload, "status").up ();
        if (exit != 0 || (status != "" && status != "SUCCESS")) {
            var why = (text (payload, "error") + " " + errors).down ();
            var auth = why.contains ("unauthenticated") || why.contains ("unauthorized") || why.contains ("sign in") || why.contains ("login");
            return new Usage.failed (auth ? "signed-out" : "unavailable", "agy could not read the usage.");
        }
        var data = object (object (payload, "command"), "data");
        if (data == null) return new Usage.failed ("unavailable", "agy gave no usage.");

        var result = new Usage ();
        var groups = array (data, "groups");
        if (groups != null && groups.get_length () > 0) {
            for (uint i = 0; i < groups.get_length (); i++) {
                var node = groups.get_element (i);
                if (node.get_node_type () != Json.NodeType.OBJECT) continue;
                var group = node.get_object ();
                var title = text (group, "displayName");
                if (title == "") title = text (group, "name");
                // The Gemini group is the plan's own limits; the others are shown once they have been used
                var gemini = title.down ().contains ("gemini");
                var name = gemini ? "" : title.down ().contains ("claude") ? "Claude/GPT" : title;
                antigravity_buckets (result, array (group, "buckets"), name, !gemini);
            }
        } else {
            antigravity_buckets (result, array (data, "buckets"), "", false);
        }
        if (result.limits.length == 0) return new Usage.failed ("unavailable", "agy gave no limits.");
        return result;
    }

    static void antigravity_buckets (Usage result, Json.Array? buckets, string name, bool used_only) {
        if (buckets == null) return;
        for (uint i = 0; i < buckets.get_length (); i++) {
            var node = buckets.get_element (i);
            if (node.get_node_type () != Json.NodeType.OBJECT) continue;
            var bucket = node.get_object ();
            if (bucket.has_member ("disabled") && bucket.get_boolean_member ("disabled")) continue;
            var reset = text (bucket, "resetTime");
            if (reset == "") reset = text (bucket, "reset_time");
            double remaining, amount;
            if (!number (bucket, "remainingFraction", out remaining) && !number (bucket, "remaining_fraction", out remaining)) {
                // An amount gives no share of the whole unless it is zero. A zero fraction is left out altogether.
                if (number (bucket, "remainingAmount", out amount) || number (bucket, "remaining_amount", out amount)) {
                    if (amount != 0) continue;
                } else if (reset == "") {
                    continue;
                }
                remaining = 0;
            }
            if (used_only && remaining >= 1) continue;
            var label = (text (bucket, "window") + " " + text (bucket, "bucketId") + " " + text (bucket, "displayName")).down ();
            var window = (label.contains ("5h") || label.contains ("five")) ? "5h" : label.contains ("week") ? "week" : "other";
            result.limits.add (new Limit (window, 1 - remaining, time_of (reset), name));
        }
    }

    // ---- GitHub Copilot ----

    static async string github_token () {
        foreach (var name in new string[] { "COPILOT_QUOTA_TOKEN", "GH_TOKEN", "GITHUB_TOKEN" }) {
            var value = Environment.get_variable (name);
            if (value != null && value.strip () != "") return value.strip ();
        }
        try {
            var launcher = new SubprocessLauncher (SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_SILENCE);
            var child = spawn_argv (launcher, { "timeout", "10", "gh", "auth", "token", "--hostname", "github.com" });
            string output;
            yield child.communicate_utf8_async (null, null, out output, null);
            return child.get_successful () ? output.strip () : "";
        } catch (Error e) {
            return "";
        }
    }

    async Usage copilot () {
        var token = yield github_token ();
        if (token == "") return new Usage.failed ("signed-out", "No GitHub token. Sign in with: gh auth login");
        uint code;
        var data = yield get_json (address ("https://api.github.com", "/copilot_internal/user"), token, null, null, out code);
        if (data == null) return http_failure (code, "GitHub");
        var snapshot = object (object (data, "quota_snapshots"), "premium_interactions");
        if (snapshot == null) return new Usage.failed ("unsupported", "This account has no Copilot allowance.");
        var result = new Usage () { plan = capitalize (text (data, "copilot_plan")) };
        if (snapshot.has_member ("unlimited") && snapshot.get_boolean_member ("unlimited")) {
            result.status = "unsupported";
            return result;
        }
        double entitlement, used, left;
        if (!number (snapshot, "entitlement", out entitlement) || entitlement <= 0) return new Usage.failed ("unavailable", "GitHub gave no allowance.");
        if (!number (snapshot, "credits_used", out used)) {
            if (number (snapshot, "remaining", out left) || number (snapshot, "quota_remaining", out left)) {
                used = entitlement - left;
            } else if (number (snapshot, "percent_remaining", out left)) {
                used = entitlement * (100 - left) / 100;
            } else {
                return new Usage.failed ("unavailable", "GitHub gave no amount used.");
            }
        }
        result.limits.add (new Limit ("month", used / entitlement, time_of (text (data, "quota_reset_date_utc"))));
        return result;
    }

    // ---- OpenCode Go ----

    // The key of an OpenCode Go plan; other providers OpenCode is used with have their own sign-ins, not read here
    static string opencode_key () {
        foreach (var name in new string[] { "OPENCODE_API_KEY", "OPENCODE_GO_API_KEY" }) {
            var value = Environment.get_variable (name);
            if (value != null && value.strip () != "") return value.strip ();
        }
        var auth = read_json (Path.build_filename (Environment.get_user_data_dir (), "opencode", "auth.json"));
        foreach (var provider in new string[] { "opencode-go", "opencode" }) {
            var key = text (object (auth, provider), "key");
            if (key == "") key = text (auth, provider);
            // "$VAR" and "!command" entries are for the program that wrote them
            if (key != "" && !key.has_prefix ("$") && !key.has_prefix ("!")) return key;
        }
        return "";
    }

    async Usage opencode () {
        var key = opencode_key ();
        if (key == "") return new Usage.failed ("unsupported", "No OpenCode Go plan.");
        uint code;
        var data = yield get_json (address ("https://opencode.ai", "/zen/go/v1/usage"), key, null, null, out code);
        // A key with no Go plan behind it
        if (code == 403) return new Usage.failed ("unsupported", "No OpenCode Go plan.");
        if (data == null) return http_failure (code, "OpenCode");
        var usage = object (data, "usage") ?? data;
        var result = new Usage () { plan = "Go" };
        string[] names = { "rolling", "weekly", "monthly" };
        string[] windows = { "5h", "week", "month" };
        for (int i = 0; i < names.length; i++) {
            var window = object (usage, names[i]) ?? object (data, names[i] + "Usage");
            double used, seconds = 0;
            if (!number (window, "percent", out used) && !number (window, "usagePercent", out used)) continue;
            var resets = time_of (text (window, "resetsAt"));
            if (resets == 0 && number (window, "resetInSec", out seconds)) resets = now () + (int64) seconds;
            if (text (window, "status") == "rate-limited") used = 100;
            result.limits.add (new Limit (windows[i], used / 100, resets));
        }
        if (result.limits.length == 0) return new Usage.failed ("unavailable", "OpenCode returned no limits.");
        return result;
    }

    // ---- The last answers, so that opening the panel often does not ask the vendors often ----

    static string cache_dir () {
        return Path.build_filename (Environment.get_user_cache_dir (), "oculus-agent");
    }

    public void write (Json.Builder b) {
        b.set_member_name ("plan").add_string_value (plan);
        b.set_member_name ("status").add_string_value (status);
        b.set_member_name ("message").add_string_value (message);
        b.set_member_name ("stale").add_boolean_value (stale);
        b.set_member_name ("fetched_at").add_int_value (fetched_at);
        b.set_member_name ("limits").begin_array ();
        for (int i = 0; i < limits.length; i++) {
            var l = limits[i];
            b.begin_object ();
            b.set_member_name ("window").add_string_value (l.window);
            b.set_member_name ("name").add_string_value (l.name);
            b.set_member_name ("minutes").add_int_value (l.minutes);
            b.set_member_name ("percent").add_double_value (l.percent);
            b.set_member_name ("resets_at").add_int_value (l.resets_at);
            b.end_object ();
        }
        b.end_array ();
    }

    static HashTable<string, Usage> read_cache () {
        var cache = new HashTable<string, Usage> (str_hash, str_equal);
        var root = read_json (Path.build_filename (cache_dir (), "usage.json"));
        if (root == null) return cache;
        foreach (var id in root.get_members ()) {
            var o = object (root, id);
            if (o == null) continue;
            var usage = new Usage () { status = text (o, "status"), plan = text (o, "plan"), message = text (o, "message") };
            double value;
            usage.stale = o.has_member ("stale") && o.get_boolean_member ("stale");
            if (number (o, "fetched_at", out value)) usage.fetched_at = (int64) value;
            if (number (o, "retry_at", out value)) usage.retry_at = (int64) value;
            var limits = array (o, "limits");
            for (uint i = 0; limits != null && i < limits.get_length (); i++) {
                var l = limits.get_element (i).get_object ();
                double percent, resets, minutes;
                number (l, "percent", out percent);
                number (l, "resets_at", out resets);
                number (l, "minutes", out minutes);
                usage.limits.add (new Limit (text (l, "window"), percent, (int64) resets, text (l, "name"), (int) minutes));
            }
            cache.insert (id, usage);
        }
        return cache;
    }

    static void write_cache (HashTable<string, Usage> cache) {
        var b = new Json.Builder ();
        b.begin_object ();
        foreach (var id in cache.get_keys ()) {
            var usage = cache.lookup (id);
            b.set_member_name (id).begin_object ();
            usage.write (b);
            b.set_member_name ("retry_at").add_int_value (usage.retry_at);
            b.end_object ();
        }
        b.end_object ();
        var gen = new Json.Generator () { root = b.get_root () };
        try {
            DirUtils.create_with_parents (cache_dir (), 0700);
            FileUtils.set_contents_full (Path.build_filename (cache_dir (), "usage.json"), gen.to_data (null), -1,
                FileSetContentsFlags.CONSISTENT, 0600);
        } catch (FileError e) {
            warning ("Could not keep the usage: %s", e.message);
        }
    }
}

}
