// For look.sh: with OCULUS_LOOK set to a file name, the window draws itself into that PNG and the app quits.
namespace App.Look {
    public bool wanted () {
        return Environment.get_variable ("OCULUS_LOOK") != null;
    }

    public void at (Gtk.Window window) {
        var path = Environment.get_variable ("OCULUS_LOOK");
        if (path == null) {
            return;
        }

        // The person's own light or dark preference must not mix into the one asked for
        var settings = Gtk.Settings.get_default ();
        var dark = Environment.get_variable ("OCULUS_LOOK_SCHEME") == "dark";
        settings.gtk_application_prefer_dark_theme = dark;
        var scheme = settings.get_class ().find_property ("gtk-interface-color-scheme");
        if (scheme != null) {
            var value = Value (scheme.value_type);
            value.set_enum (dark ? 2 : 3);
            settings.set_property ("gtk-interface-color-scheme", value);
        }

        // Long enough to lay out, load icons and finish opening animations
        Timeout.add (1500, () => {
            var width = window.get_width ();
            var height = window.get_height ();
            var snapshot = new Gtk.Snapshot ();
            new Gtk.WidgetPaintable (window).snapshot (snapshot, width, height);
            var node = snapshot.free_to_node ();
            if (node != null) {
                var bounds = Graphene.Rect ().init (0, 0, width, height);
                window.get_renderer ().render_texture (node, bounds).save_to_png (path);
            }

            window.application.quit ();
            return Source.REMOVE;
        });
    }
}
