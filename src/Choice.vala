namespace OculusAgent {

// Which model an agent runs with: its own choice, one of its vendor's, or one on this computer. Written as "",
// "cloud:<id>", "local:<id>", or "local:" for whichever model on this computer suits agents best.
public class Choice : Object {
    public enum Kind { OWN, CLOUD, LOCAL }

    public Kind kind = Kind.OWN;
    public string id = "";

    public Choice (Kind kind = Kind.OWN, string id = "") {
        this.kind = kind;
        this.id = id;
    }

    // null when the text is not a choice. A cloud id goes on a command line, so it may only hold what model names do.
    public static Choice? parse (string text) {
        if (text == "") return new Choice ();
        if (text.has_prefix ("local:")) {
            var id = text.substring (6);
            return id == "" || is_model_id (id) ? new Choice (Kind.LOCAL, id) : null;
        }
        if (text.has_prefix ("cloud:")) {
            var id = text.substring (6);
            return is_model_id (id) ? new Choice (Kind.CLOUD, id) : null;
        }
        return null;
    }

    static bool is_model_id (string id) {
        if (id == "" || id.length > 200 || id.has_prefix ("-")) return false;
        for (int i = 0; i < id.length; i++) {
            var c = id[i];
            if (!(c.isalnum () || c in "._:/-[]@+".data)) return false;
        }
        return true;
    }

    public string to_string () {
        switch (kind) {
            case Kind.CLOUD: return "cloud:" + id;
            case Kind.LOCAL: return "local:" + id;
            default: return "";
        }
    }

    // What the person chose for an agent. `saved` is the agent's entry in the `models` setting; without one, the older
    // "use the models on this computer" switch still counts for the agents that can.
    public static Choice from_saved (string? saved, bool use_local, string local_model, bool supports_local) {
        if (saved != null) return parse (saved) ?? new Choice ();
        if (use_local && supports_local) return new Choice (Kind.LOCAL, local_model);
        return new Choice ();
    }

    public static Choice saved (GLib.Settings? settings, Agent agent) {
        if (settings == null) return new Choice ();
        string? entry = null;
        if (settings.settings_schema.has_key ("models")) {
            var map = settings.get_value ("models");
            var value = map.lookup_value (agent.id, VariantType.STRING);
            if (value != null) entry = value.get_string ();
        }
        return from_saved (entry, settings.get_boolean ("use-local-models"), settings.get_string ("local-model"),
            agent.local.supported);
    }
}

}
