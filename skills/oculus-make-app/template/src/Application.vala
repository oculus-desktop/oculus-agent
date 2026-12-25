public class App.Application : Gtk.Application {
    public Application () {
        Object (
            application_id: "@APP_ID@",
            // A look must not hand over to a copy that is already open
            flags: Look.wanted () ? ApplicationFlags.NON_UNIQUE : ApplicationFlags.DEFAULT_FLAGS
        );
    }

    protected override void startup () {
        base.startup ();
        Granite.init ();

        var quit = new SimpleAction ("quit", null);
        quit.activate.connect (() => this.quit ());
        add_action (quit);
        set_accels_for_action ("app.quit", { "<Control>q" });
    }

    protected override void activate () {
        if (active_window != null) {
            active_window.present ();
            return;
        }

        var placeholder = new Granite.Placeholder ("@NAME@") {
            description = "Nothing here yet.",
            icon = new ThemedIcon ("application-default-icon")
        };

        var window = new Gtk.ApplicationWindow (this) {
            title = "@NAME@",
            titlebar = new Gtk.HeaderBar (),
            child = placeholder,
            default_width = 600,
            default_height = 400
        };
        window.present ();
        Look.at (window);
    }

    public static int main (string[] args) {
        return new App.Application ().run (args);
    }
}
