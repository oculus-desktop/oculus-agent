using OculusAgent;

// Which model an agent runs with: the saved choice, each agent's list, and the gate a task reaches this computer's
// models through.

Json.Object json (string text) {
    try {
        var parser = new Json.Parser ();
        parser.load_from_data (text);
        return parser.get_root ().get_object ();
    } catch (Error e) {
        error (e.message);
    }
}

string ids (ModelOption[] models) {
    var all = new StringBuilder ();
    foreach (var m in models) all.append_printf ("%s%s%s ", m.id, m.follows ? "+" : "", m.older ? "-" : "");
    return all.str.strip ();
}

void test_choice () {
    assert_cmpstr (Choice.parse ("").to_string (), CompareOperator.EQ, "");
    assert_cmpstr (Choice.parse ("cloud:claude-opus-5[1m]").to_string (), CompareOperator.EQ, "cloud:claude-opus-5[1m]");
    assert_cmpstr (Choice.parse ("cloud:opencode/big-pickle").id, CompareOperator.EQ, "opencode/big-pickle");
    assert_true (Choice.parse ("local:").kind == Choice.Kind.LOCAL);
    // Nothing that could be read as an option, or that is not a choice at all
    foreach (unowned var bad in new string[] { "cloud:", "cloud:--yolo", "cloud:a b", "local:x;y", "opus", "paired:x" }) {
        assert_null (Choice.parse (bad));
    }
}

void test_saved () {
    // The older switch counts only for an agent with no entry, and only if it can use local models
    assert_cmpstr (Choice.from_saved (null, true, "m", true).to_string (), CompareOperator.EQ, "local:m");
    assert_cmpstr (Choice.from_saved (null, true, "", true).to_string (), CompareOperator.EQ, "local:");
    assert_cmpstr (Choice.from_saved (null, true, "m", false).to_string (), CompareOperator.EQ, "");
    assert_cmpstr (Choice.from_saved (null, false, "m", true).to_string (), CompareOperator.EQ, "");
    assert_cmpstr (Choice.from_saved ("", true, "m", true).to_string (), CompareOperator.EQ, "");
    assert_cmpstr (Choice.from_saved ("cloud:opus", true, "m", true).to_string (), CompareOperator.EQ, "cloud:opus");
    assert_cmpstr (Choice.from_saved ("nonsense", true, "m", true).to_string (), CompareOperator.EQ, "");
}

void test_claude () {
    var found = ModelCatalog.parse_claude (json ("""{"models":[
        {"value":"default","resolvedModel":"claude-sonnet-9","displayName":"Default"},
        {"value":"opus","resolvedModel":"claude-opus-9","displayName":"Opus 9"},
        {"value":"claude-opus-8","resolvedModel":"claude-opus-8","displayName":"Opus 8","overflow":true}]}"""));
    assert_cmpstr (ids (found), CompareOperator.EQ, "opus+ claude-opus-8-");
    assert_cmpstr (found[0].name, CompareOperator.EQ, "Opus 9");
    assert_cmpuint (ModelCatalog.parse_claude (null).length, CompareOperator.EQ, 0);
}

void test_codex () {
    assert_cmpstr (ids (ModelCatalog.parse_codex (json ("""{"data":[{"id":"a","model":"gpt-a","displayName":"GPT A"},
        {"id":"b","model":"gpt-b","hidden":true}]}"""))), CompareOperator.EQ, "gpt-a");
    assert_cmpstr (ids (ModelCatalog.parse_codex (json ("""{"models":[{"slug":"gpt-c","display_name":"GPT C","visibility":"list"},
        {"slug":"gpt-d","visibility":"hide"}]}"""))), CompareOperator.EQ, "gpt-c");
}

void test_lines () {
    var agy = ModelCatalog.parse_agy ("Fetching available models...\ngemini-x-high\tGemini X (High)\nnoise\n");
    assert_cmpstr (ids (agy), CompareOperator.EQ, "gemini-x-high");
    assert_cmpstr (agy[0].name, CompareOperator.EQ, "Gemini X (High)");
    assert_cmpstr (ids (ModelCatalog.parse_lines ("opencode/a\nSome words here\nopenai/b\n")), CompareOperator.EQ, "opencode/a openai/b");
    var gemini = ModelCatalog.parse_gemini ("""warning
[{"id":"auto","displayName":"Auto"},{"id":"gemini-9","displayName":"Gemini 9"}]""");
    assert_cmpstr (ids (gemini), CompareOperator.EQ, "gemini-9");
    assert_cmpuint (ModelCatalog.parse_gemini ("not signed in").length, CompareOperator.EQ, 0);
}

void test_acp () {
    var qwen = ModelCatalog.parse_acp (json ("""{"models":{"availableModels":[
        {"modelId":"$runtime|openai|foo(openai)","name":"foo","_meta":{"baseModelId":"foo"}}]}}"""));
    assert_cmpstr (ids (qwen), CompareOperator.EQ, "foo");
    var goose = ModelCatalog.parse_acp (json ("""{"configOptions":[
        {"id":"provider","options":[{"value":"openai","name":"OpenAI"}]},
        {"id":"model","options":[{"value":"m1","name":"M1"},{"value":"m1"},{"value":"m2"}]}]}"""));
    assert_cmpstr (ids (goose), CompareOperator.EQ, "m1 m2");
    assert_cmpuint (ModelCatalog.parse_acp (null).length, CompareOperator.EQ, 0);
}

void test_describe () {
    var agent = Agent.lookup ("claude");
    ModelOption[] cloud = { new ModelOption ("claude-opus-8", "Opus 8", false, true), new ModelOption ("opus", "Opus 9", true) };
    ModelOption[] local = { new ModelOption ("qwen-local", "Qwen") };
    var shown = ModelCatalog.describe (agent, Choice.parse ("local:"), cloud, local, "qwen-local").get_object ();
    assert_cmpstr (shown.get_string_member ("choice"), CompareOperator.EQ, "local:qwen-local");
    var list = shown.get_array_member ("models");
    assert_cmpuint (list.get_length (), CompareOperator.EQ, 3);
    // The newest come before the older versions
    assert_cmpstr (list.get_object_element (0).get_string_member ("id"), CompareOperator.EQ, "cloud:opus");
    assert_cmpstr (list.get_object_element (1).get_string_member ("group"), CompareOperator.EQ, "older");
    // A choice that is no longer offered is kept and said to be missing
    var gone = ModelCatalog.describe (agent, Choice.parse ("cloud:gone"), cloud, local, null).get_object ().get_array_member ("models");
    assert_true (gone.get_object_element (3).get_boolean_member ("missing"));
    assert_cmpstrv (ModelCatalog.cloud_args (agent, "opus"), { "--model", "opus" });
}

// The model service's place: keeps the last request and answers it
class Upstream : SocketService {
    public string request = "";

    public Upstream (string path) throws Error {
        SocketAddress used;
        add_address (new UnixSocketAddress (path), SocketType.STREAM, SocketProtocol.DEFAULT, null, out used);
        incoming.connect ((client) => {
            serve.begin (client);
            return true;
        });
        start ();
    }

    async void serve (SocketConnection client) {
        try {
            var buffer = new uint8[65536];
            var text = new StringBuilder ();
            // The whole request has arrived once its body closes the JSON it opened
            while (!text.str.has_suffix ("}")) {
                var n = yield client.input_stream.read_async (buffer);
                if (n <= 0) break;
                text.append_len ((string) buffer, n);
            }
            request = text.str;
            yield client.output_stream.write_all_async ("HTTP/1.1 200 OK\r\nConnection: close\r\n\r\nanswered".data, Priority.DEFAULT, null, null);
            yield client.close_async ();
        } catch (Error e) {
            error (e.message);
        }
    }
}

async string exchange (string path, string request) throws Error {
    var connection = yield new SocketClient ().connect_async (new UnixSocketAddress (path));
    yield connection.output_stream.write_all_async (request.data, Priority.DEFAULT, null, null);
    var all = new StringBuilder ();
    var buffer = new uint8[65536];
    while (true) {
        var n = yield connection.input_stream.read_async (buffer);
        if (n <= 0) break;
        all.append_len ((string) buffer, n);
    }
    return all.str;
}

string ask (string path, string request) {
    var loop = new MainLoop ();
    string answer = "";
    exchange.begin (path, request, (obj, res) => {
        try {
            answer = exchange.end (res);
        } catch (Error e) {
            error (e.message);
        }
        loop.quit ();
    });
    loop.run ();
    return answer;
}

string post (string path, string body) {
    return "POST %s HTTP/1.1\r\nHost: x\r\nAuthorization: Bearer secret\r\nContent-Length: %d\r\n\r\n%s".printf (path, body.length, body);
}

void test_gate () {
    try {
        var dir = DirUtils.make_tmp ("models-test-XXXXXX");
        var upstream_path = Path.build_filename (dir, "api.sock");
        var gate_path = Path.build_filename (dir, "gate.sock");
        var upstream = new Upstream (upstream_path);
        var gate = new LocalGate (gate_path, upstream_path, "the-local-one");

        // A cloud model asked for by name is replaced, and nothing of the caller's headers goes on
        var answer = ask (gate_path, post ("/v1/messages?beta=true", "{\"model\":\"anthropic:claude\",\"max_tokens\":5}"));
        assert_true (answer.has_suffix ("answered"));
        assert_true (upstream.request.has_prefix ("POST /v1/messages HTTP/1.1"));
        assert_true ("\"model\":\"the-local-one\"" in upstream.request);
        assert_false ("anthropic" in upstream.request);
        assert_false ("secret" in upstream.request);

        // One request to a connection: a second one behind it goes nowhere
        upstream.request = "";
        answer = ask (gate_path, post ("/v1/responses", "{}") + post ("/oculus/v1/providers", "{\"model\":\"openai:x\"}"));
        assert_false ("openai:x" in upstream.request);
        assert_false ("providers" in upstream.request);

        upstream.request = "";
        assert_true ("the-local-one" in ask (gate_path, "GET /v1/models HTTP/1.1\r\nHost: x\r\n\r\n"));
        assert_true (ask (gate_path, "GET /oculus/v1/catalog HTTP/1.1\r\n\r\n").has_prefix ("HTTP/1.1 403"));
        assert_true (ask (gate_path, post ("/v1/embeddings", "{}")).has_prefix ("HTTP/1.1 403"));
        assert_true (ask (gate_path, post ("/v1/messages", "[1]")).has_prefix ("HTTP/1.1 400"));
        assert_true (ask (gate_path, "POST /v1/messages HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n0\r\n\r\n").has_prefix ("HTTP/1.1 411"));
        assert_cmpstr (upstream.request, CompareOperator.EQ, "");

        gate.stop ();
        upstream.stop ();
        upstream.close ();
        Tasks.remove_tree (dir);
    } catch (Error e) {
        error (e.message);
    }
}

int main (string[] args) {
    Test.init (ref args);
    Environment.set_variable ("OCULUS_AGENT_CATALOG", Environment.get_variable ("MODELS_TEST_CATALOG") ?? "data/agents.json", true);
    Test.add_func ("/models/choice", test_choice);
    Test.add_func ("/models/saved", test_saved);
    Test.add_func ("/models/claude", test_claude);
    Test.add_func ("/models/codex", test_codex);
    Test.add_func ("/models/lines", test_lines);
    Test.add_func ("/models/acp", test_acp);
    Test.add_func ("/models/describe", test_describe);
    Test.add_func ("/models/gate", test_gate);
    return Test.run ();
}
