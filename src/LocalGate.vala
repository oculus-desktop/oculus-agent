namespace OculusAgent {

// A task's only way to the models on this computer, over a socket in a folder bound into its sandbox. The model
// service's own socket is never bound in: it also reaches the person's cloud providers, with their keys. So only the
// inference routes get through, every request is made to name the model the task was given, and each connection carries
// one request.
public class LocalGate : Object {
    const int MOST_BODY = 64 * 1024 * 1024;
    const int MOST_HEADERS = 100;
    const string[] ROUTES = {
        "/v1/messages", "/v1/messages/count_tokens", "/v1/responses", "/v1/responses/input_tokens", "/v1/chat/completions"
    };

    SocketService service = new SocketService ();
    string model;
    string upstream;

    public LocalGate (string socket_path, string upstream, string model) throws Error {
        this.upstream = upstream;
        this.model = model;
        SocketAddress used;
        service.add_address (new UnixSocketAddress (socket_path), SocketType.STREAM, SocketProtocol.DEFAULT, null, out used);
        service.incoming.connect ((client) => {
            serve.begin (client);
            return true;
        });
        service.start ();
    }

    async void serve (SocketConnection client) {
        try {
            yield answer (client);
            yield client.close_async ();
        } catch (Error e) {
            debug ("Local models: %s", e.message);
        }
    }

    async void answer (SocketConnection client) throws Error {
        var head = new DataInputStream (client.input_stream) { newline_type = DataStreamNewlineType.ANY };
        var request = yield head.read_line_async ();
        if (request == null) return;
        int64 length = -1;
        bool chunked = false;
        for (int i = 0; ; i++) {
            var line = yield head.read_line_async ();
            if (line == null || i > MOST_HEADERS) {
                yield reply (client, "400 Bad Request", "{}");
                return;
            }
            if (line == "") break;
            var lower = line.down ();
            if (lower.has_prefix ("content-length:")) {
                if (!int64.try_parse (line.substring (15).strip (), out length)) length = -1;
            } else if (lower.has_prefix ("transfer-encoding:")) {
                chunked = true;
            }
        }
        var words = request.split (" ");
        var method = "", path = "";
        if (words.length > 1) {
            method = words[0];
            var query = words[1].index_of_char ('?');
            path = query < 0 ? words[1] : words[1].substring (0, query);
        }
        if (method == "GET" && path == "/v1/models") {
            yield reply (client, "200 OK", "{\"object\":\"list\",\"data\":[%s]}".printf (entry ()));
            return;
        }
        if (method != "POST" || !(path in ROUTES)) {
            debug ("Local models, refused: %s", request);
            yield reply (client, "403 Forbidden", "{}");
            return;
        }
        if (chunked || length < 0 || length > MOST_BODY) {
            yield reply (client, "411 Length Required", "{}");
            return;
        }
        var body = new uint8[length + 1];
        size_t got = 0;
        if (length > 0) yield head.read_all_async (body[0:length], Priority.DEFAULT, null, out got);
        if (got != length) return;

        string forwarded;
        try {
            var parser = new Json.Parser ();
            parser.load_from_data ((string) body, (ssize_t) length);
            var root = parser.get_root ();
            if (root == null || root.get_node_type () != Json.NodeType.OBJECT) throw new IOError.INVALID_DATA ("not an object");
            root.get_object ().set_string_member ("model", model);
            forwarded = Json.to_string (root, false);
        } catch (Error e) {
            yield reply (client, "400 Bad Request", "{}");
            return;
        }

        var far = yield new SocketClient ().connect_async (new UnixSocketAddress (upstream));
        var header = "POST %s HTTP/1.1\r\nHost: localhost\r\nContent-Type: application/json\r\nContent-Length: %d\r\nConnection: close\r\n\r\n"
            .printf (path, forwarded.length);
        yield far.output_stream.write_all_async (header.data, Priority.DEFAULT, null, null);
        yield far.output_stream.write_all_async (forwarded.data, Priority.DEFAULT, null, null);
        yield client.output_stream.splice_async (far.input_stream, OutputStreamSpliceFlags.CLOSE_SOURCE, Priority.DEFAULT);
    }

    string entry () {
        var o = new Json.Object ();
        o.set_string_member ("id", model);
        o.set_string_member ("object", "model");
        o.set_string_member ("owned_by", "oculus");
        var node = new Json.Node (Json.NodeType.OBJECT);
        node.set_object (o);
        return Json.to_string (node, false);
    }

    static async void reply (SocketConnection client, string status, string body) throws Error {
        var text = "HTTP/1.1 %s\r\nContent-Type: application/json\r\nContent-Length: %d\r\nConnection: close\r\n\r\n%s"
            .printf (status, body.length, body);
        yield client.output_stream.write_all_async (text.data, Priority.DEFAULT, null, null);
    }

    public void stop () {
        service.stop ();
        service.close ();
    }
}

}
