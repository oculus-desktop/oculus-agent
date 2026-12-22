namespace OculusAgent {

// The Cabinet app asks for an agent in a game's folder with a link: oculus-agent://cabinet?dir=<folder>. Only folders
// directly inside ~/Cabinet are accepted, so a link cannot point the agent (which runs without asking) at anything else.
public class Cabinet : Object {
    public static string root () {
        var override_dir = Environment.get_variable ("OCULUS_AGENT_CABINET_DIR");
        return (override_dir != null && override_dir != "") ? override_dir : Path.build_filename (Environment.get_home_dir (), "Cabinet");
    }

    public static string? folder_from_url (string url) {
        Uri uri;
        try {
            uri = Uri.parse (url, UriFlags.NONE);
        } catch (Error e) {
            return null;
        }
        if (uri.get_scheme () != "oculus-agent" || uri.get_host () != "cabinet" || uri.get_query () == null) return null;
        HashTable<string, string> params;
        try {
            params = Uri.parse_params (uri.get_query (), -1, "&", UriParamsFlags.NONE);
        } catch (Error e) {
            return null;
        }
        var dir = params.lookup ("dir");
        if (dir == null || !Path.is_absolute (dir)) return null;
        // Resolve links and ".." before comparing
        var real = Posix.realpath (dir);
        var base_dir = Posix.realpath (root ());
        if (real == null || base_dir == null) return null;
        if (Path.get_dirname (real) != base_dir) return null;
        if (!FileUtils.test (real, FileTest.IS_DIR)) return null;
        return real;
    }
}

}
