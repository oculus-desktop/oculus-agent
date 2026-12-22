namespace OculusAgent {

// Most agents want an http address, and the model service is on a private socket. For the length of a session this
// listens on a loopback port and passes everything through to the socket. It is not reachable from other computers,
// but other users on this one could connect to the port while the session runs.
public class Bridge : Object {
    SocketService service = new SocketService ();
    string socket_path;
    public uint16 port { get; private set; }

    public Bridge (string socket_path) throws Error {
        this.socket_path = socket_path;
        port = service.add_any_inet_port (null);
        service.incoming.connect (on_incoming);
        service.start ();
    }

    bool on_incoming (SocketConnection client) {
        forward.begin (client);
        return true;
    }

    async void forward (SocketConnection client) {
        try {
            var upstream = yield new SocketClient ().connect_async (new UnixSocketAddress (socket_path));
            copy.begin (client.input_stream, upstream.output_stream);
            yield copy (upstream.input_stream, client.output_stream);
            client.close ();
            upstream.close ();
        } catch (Error e) {
            debug ("Bridge: %s", e.message);
            try { client.close (); } catch (Error ignored) {}
        }
    }

    async void copy (InputStream from, OutputStream to) {
        try {
            yield to.splice_async (from, OutputStreamSpliceFlags.CLOSE_TARGET, Priority.DEFAULT);
        } catch (Error e) {
            debug ("Bridge copy: %s", e.message);
        }
    }

    public void stop () {
        service.stop ();
    }
}

}
