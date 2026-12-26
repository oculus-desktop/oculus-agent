// The two stand-ins the --ask sandbox relies on, on their own: these need no sandbox, so they also run where the
// ask test has to be skipped.

using OculusAgent;

private delegate bool Condition ();

private void run_until (Condition condition) {
    var deadline = get_monotonic_time () + 5 * TimeSpan.SECOND;
    while (!condition ()) {
        assert_true (get_monotonic_time () < deadline);
        MainContext.default ().iteration (false);
        Thread.usleep (1000);
    }
}

// What the proxy answers to one request
private string ask_proxy (string socket_path, string request) {
    string? answer = null;
    new Thread<void> ("client", () => {
        try {
            var connection = new SocketClient ().connect (new UnixSocketAddress (socket_path));
            connection.output_stream.write_all (request.data, null);
            var reply = new DataInputStream (connection.input_stream);
            var first = reply.read_line () ?? "";
            answer = first.strip ();
        } catch (Error e) {
            answer = e.message;
        }
    });
    run_until (() => answer != null);
    return answer;
}

private string folder;
private string path;
private AskProxy proxy;
private TestDBus test_bus;

private void set_up_proxy (void* fixture) {
    try {
        folder = DirUtils.make_tmp ("ask-proxy-XXXXXX");
        path = Path.build_filename (folder, "proxy");
        proxy = new AskProxy (path, { "api.example.com" });
    } catch (Error e) {
        error (e.message);
    }
}

private void tear_down_proxy (void* fixture) {
    proxy.stop ();
    proxy = null;
    assert_cmpint (FileUtils.remove (path), CompareOperator.EQ, 0);
    assert_cmpint (DirUtils.remove (folder), CompareOperator.EQ, 0);
}

private void only_the_named_hosts_on_443_are_let_out () {
    const string REFUSED = "HTTP/1.1 403 Forbidden";

    assert_cmpstr (ask_proxy (path, "CONNECT evil.example.org:443 HTTP/1.1\r\nHost: x\r\n\r\n"), CompareOperator.EQ, REFUSED);
    assert_cmpstr (ask_proxy (path, "CONNECT api.example.com:80 HTTP/1.1\r\n\r\n"), CompareOperator.EQ, REFUSED);
    assert_cmpstr (ask_proxy (path, "CONNECT api.example.com HTTP/1.1\r\n\r\n"), CompareOperator.EQ, REFUSED);
    assert_cmpstr (ask_proxy (path, "GET http://api.example.com/ HTTP/1.1\r\n\r\n"), CompareOperator.EQ, REFUSED);
    assert_cmpstr (ask_proxy (path, "rubbish\r\n\r\n"), CompareOperator.EQ, REFUSED);
}

private Variant? call (DBusConnection bus, string path, string iface, string method, Variant? parameters) {
    Variant? reply = null;
    var done = false;
    bus.call.begin (
        "org.freedesktop.secrets", path, iface, method, parameters, null, DBusCallFlags.NONE, 2000, null,
        (obj, res) => {
            try {
                reply = bus.call.end (res);
            } catch (Error e) {
                reply = null;
            }
            done = true;
        }
    );
    run_until (() => done);
    return reply;
}

private Variant attributes (string service, string username) {
    var table = new VariantBuilder (new VariantType ("a{ss}"));
    table.add ("{ss}", "service", service);
    table.add ("{ss}", "username", username);
    return table.end ();
}

private void set_up_bus (void* fixture) {
    test_bus = new TestDBus (TestDBusFlags.NONE);
    test_bus.up ();
}

// The stand-in's own connection stays open, so the bus is stopped rather than taken down
private void tear_down_bus (void* fixture) {
    test_bus.stop ();
}

private void the_keyring_holds_the_one_sign_in () {
    try {
        serve_keyring (test_bus.get_bus_address (), "the-token");
        var client = new DBusConnection.for_address_sync (
            test_bus.get_bus_address (),
            DBusConnectionFlags.AUTHENTICATION_CLIENT | DBusConnectionFlags.MESSAGE_BUS_CONNECTION
        );
        const string ROOT = "/org/freedesktop/secrets";
        const string SERVICE = "org.freedesktop.Secret.Service";

        // Asked for the entry, it is found; asked for anything else, nothing is
        var reply = call (client, ROOT, SERVICE, "SearchItems",
            new Variant ("(@a{ss})", attributes ("gemini", "antigravity-unified")));
        assert_cmpuint ((uint) reply.get_child_value (0).n_children (), CompareOperator.EQ, 1);
        var item = reply.get_child_value (0).get_child_value (0).get_string ();
        reply = call (client, ROOT, SERVICE, "SearchItems", new Variant ("(@a{ss})", attributes ("mail", "me")));
        assert_cmpuint ((uint) reply.get_child_value (0).n_children (), CompareOperator.EQ, 0);

        reply = call (client, ROOT, SERVICE, "OpenSession",
            new Variant ("(sv)", "plain", new Variant.string ("")));
        var session = reply.get_child_value (1).get_string ();
        assert_null (call (client, ROOT, SERVICE, "OpenSession",
            new Variant ("(sv)", "dh-ietf1024-sha256-aes128-cbc-pkcs7", new Variant.string (""))));

        reply = call (client, item, "org.freedesktop.Secret.Item", "GetSecret",
            new Variant ("(o)", new ObjectPath (session)));
        var bytes = reply.get_child_value (0).get_child_value (2);
        assert_cmpuint ((uint) bytes.n_children (), CompareOperator.EQ, "the-token".length);
        assert_true (bytes.get_child_value (0).get_byte () == 't');

        client.close_sync ();
    } catch (Error e) {
        error (e.message);
    }
}

public static int main (string[] args) {
    Test.init (ref args);
    var suite = new TestSuite ("ask");
    suite.add (new TestCase ("proxy", set_up_proxy, (fixture) => only_the_named_hosts_on_443_are_let_out (),
                             tear_down_proxy));
    if (Environment.find_program_in_path ("dbus-daemon") != null) {
        suite.add (new TestCase ("keyring", set_up_bus, (fixture) => the_keyring_holds_the_one_sign_in (),
                                 tear_down_bus));
    }
    TestSuite.get_root ().add_suite ((owned) suite);
    return Test.run ();
}
