// A stand-in for the Strata app on a private bus, on a thread and a connection of its own: the launcher calls it
// synchronously, so it cannot answer from the test's own main loop

[DBus (name = "com.oculusdesktop.strata.Snapshots")]
public class FakeSnapshots : Object {
    [DBus (visible = false)]
    public AsyncQueue<string> calls = new AsyncQueue<string> ();
    // What the next calls answer instead of working
    [DBus (visible = false)]
    public string refuse = "";
    [DBus (visible = false)]
    public bool too_old = false;
    [DBus (visible = false)]
    public string listing = """[{"name": "docs", "status": "changed"}, {"name": ".config", "status": "same"},
                                {"name": "old", "status": "deleted"}]""";

    private string answer (string call, string reply) throws Error {
        calls.push (call);
        if (too_old) throw new DBusError.UNKNOWN_METHOD ("No such method");
        if (refuse != "") throw new IOError.PERMISSION_DENIED (refuse);
        return reply;
    }

    public string create_snapshot (string comment) throws Error {
        return answer ("CreateSnapshot " + comment, "snap-1");
    }

    public string restore (string snapshot, string path) throws Error {
        return answer ("Restore %s %s".printf (snapshot, path), path + " (before restore)");
    }

    public string list_directory (string snapshot, string folder) throws Error {
        return answer ("ListDirectory %s '%s'".printf (snapshot, folder), listing);
    }
}

public class FakeStrata {
    public const string NAME = "com.oculusdesktop.strata";
    public FakeSnapshots methods = new FakeSnapshots ();
    private MainContext context = new MainContext ();
    private MainLoop loop;
    private Thread<void*> thread;
    private DBusConnection bus;
    private AsyncQueue<string> ready = new AsyncQueue<string> ();

    // Exports the object, without the name yet
    public FakeStrata (string address) {
        loop = new MainLoop (context);
        thread = new Thread<void*> ("strata", () => {
            context.push_thread_default ();
            try {
                bus = new DBusConnection.for_address_sync (address,
                    DBusConnectionFlags.AUTHENTICATION_CLIENT | DBusConnectionFlags.MESSAGE_BUS_CONNECTION);
                bus.register_object ("/com/oculusdesktop/strata/Snapshots", methods);
                ready.push ("ready");
                loop.run ();
                bus.close_sync ();
            } catch (Error e) {
                error (e.message);
            }
            context.pop_thread_default ();
            return null;
        });
        ready.pop ();
    }

    private void on_bus (string method, Variant arguments) {
        try {
            bus.call_sync ("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", method, arguments,
                           null, DBusCallFlags.NONE, -1);
        } catch (Error e) {
            error (e.message);
        }
    }

    public void appear () {
        on_bus ("RequestName", new Variant ("(su)", NAME, 0));
    }

    public void disappear () {
        on_bus ("ReleaseName", new Variant ("(s)", NAME));
    }

    // As new: not on the bus, working, nothing asked
    public void reset () {
        disappear ();
        methods.refuse = "";
        methods.too_old = false;
        while (methods.calls.try_pop () != null) {}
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

// A private bus, with `services` as a folder of service files, and a home of the test's own
public class Sandbox {
    public TestDBus bus = new TestDBus (TestDBusFlags.NONE);
    public string root;
    public string home;
    public string services;
    public FakeStrata strata;

    public Sandbox () {
        try {
            root = DirUtils.make_tmp ("oculus-agent-test-XXXXXX");
        } catch (FileError e) {
            error (e.message);
        }
        home = Path.build_filename (root, "home");
        services = Path.build_filename (root, "services");
        DirUtils.create (home, 0700);
        DirUtils.create (services, 0700);
        // Before anything asks GLib where home is
        Environment.set_variable ("HOME", home, true);
        Environment.unset_variable ("OCULUS_AGENT_STRATA_NAME");
        bus.add_service_dir (services);
        bus.up ();
        try {
            // Stopping the private bus at the end must not end the test
            Bus.get_sync (BusType.SESSION).exit_on_close = false;
        } catch (Error e) {
            error (e.message);
        }
        strata = new FakeStrata (bus.get_bus_address ());
    }

    public void close () {
        strata.stop ();
        bus.stop ();
    }
}
