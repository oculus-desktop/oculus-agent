// Asks the person whether an app may give an agent a task. The service starts this and reads its exit status:
// 0 allow this time, 10 always allow, 1 no.
// usage: oculus-agent-consent APP-NAME AGENT-NAME VENDOR commands|read [local]

int main (string[] args) {
    if (args.length != 5 && !(args.length == 6 && args[5] == "local")) return 2;
    int status = 1;
    var app = new Gtk.Application ("com.oculusdesktop.agent.consent", ApplicationFlags.NON_UNIQUE);
    app.activate.connect (() => {
        var commands = args[4] == "commands";
        var text = "%s will work on files the app hands over, which are sent to %s.".printf (args[2], args[3]);
        if (args.length == 6) {
            text = ("%s will work on files the app hands over, using a model on this computer. If you choose Always Allow, "
                + "later tasks may also send files to %s.").printf (args[2], args[3]);
        }
        if (commands) text += " It can also run programs, in a sandbox that can reach the internet but not your files.";
        var dialog = new Granite.MessageDialog.with_image_from_icon_name (
            "Allow “%s” to use your AI agent?".printf (args[1]), text, "dialog-question", Gtk.ButtonsType.NONE
        ) { modal = false };
        dialog.add_button ("Don’t Allow", Gtk.ResponseType.REJECT);
        dialog.add_button ("Always Allow", Gtk.ResponseType.ACCEPT);
        var once = dialog.add_button ("Allow This Time", Gtk.ResponseType.OK);
        once.add_css_class (Granite.STYLE_CLASS_SUGGESTED_ACTION);
        dialog.response.connect ((response) => {
            if (response == Gtk.ResponseType.OK) status = 0;
            else if (response == Gtk.ResponseType.ACCEPT) status = 10;
            dialog.destroy ();
        });
        app.add_window (dialog);
        dialog.present ();
    });
    app.run ({ args[0] });
    return status;
}
