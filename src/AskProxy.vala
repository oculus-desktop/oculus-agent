namespace OculusAgent {

// The sandbox's only way out: CONNECT, to the named hosts on port 443, over a socket in a folder bound into it.
public class AskProxy : Object {
    SocketService service = new SocketService ();
    string[] hosts;

    public AskProxy (string socket_path, string[] hosts) throws Error {
        this.hosts = hosts;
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
            var head = new DataInputStream (client.input_stream) { newline_type = DataStreamNewlineType.ANY };
            var request = yield head.read_line_async ();
            if (request == null) return;
            string? line = null;
            do { line = yield head.read_line_async (); } while (line != null && line != "");

            var words = request.split (" ");
            var target = words.length > 1 ? words[1].split (":") : new string[0];
            if (words[0] != "CONNECT" || target.length != 2 || target[1] != "443" || !(target[0] in hosts)) {
                debug ("Refused: %s", request);
                yield client.output_stream.write_all_async ("HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\n\r\n".data, Priority.DEFAULT, null, null);
                yield client.close_async ();
                return;
            }
            var far = yield new SocketClient ().connect_to_host_async (target[0], 443);
            yield client.output_stream.write_all_async ("HTTP/1.1 200 Connection established\r\n\r\n".data, Priority.DEFAULT, null, null);
            copy.begin (client.input_stream, far.output_stream);
            yield copy (far.input_stream, client.output_stream);
        } catch (Error e) {
            debug ("Proxy: %s", e.message);
        }
    }

    async void copy (InputStream from, OutputStream to) {
        try {
            yield to.splice_async (from, OutputStreamSpliceFlags.CLOSE_TARGET, Priority.DEFAULT);
        } catch (Error e) {
            debug ("Proxy copy: %s", e.message);
        }
    }

    public void stop () {
        service.stop ();
        service.close ();
    }
}

}
