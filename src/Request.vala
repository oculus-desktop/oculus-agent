namespace OculusAgent {

// An app asks for an agent in a checkout with a link: oculus-agent://ask?dir=<folder>&repo=<remote>&prompt=<text>,
// with agent=<id> to name which. A web
// page can open such a link as well as an app can, so what it names is checked here and the person is shown the folder
// and the whole message before anything starts.
//
// The message is long, and Terminal types its command into a shell, so --open-url keeps the link in a private file and
// only the file's name is typed.
public class Request : Object {
    public const int MOST_TEXT = 8000;

    public string directory { get; construct; }
    public string prompt { get; construct; }
    // null for the default agent
    public string? agent { get; construct; }

    private Request (string directory, string prompt, string? agent) {
        Object (directory: directory, prompt: prompt, agent: agent);
    }

    public static bool is_ask (string url) {
        return url.has_prefix ("oculus-agent://ask?");
    }

    // The request a link makes, or null for one not accepted
    public static Request? from_url (string url) {
        HashTable<string, string> params;
        try {
            var uri = Uri.parse (url, UriFlags.NONE);
            if (uri.get_scheme () != "oculus-agent" || uri.get_host () != "ask" || uri.get_query () == null) return null;
            params = Uri.parse_params (uri.get_query (), -1, "&", UriParamsFlags.NONE);
        } catch (Error e) {
            return null;
        }
        var dir = params.lookup ("dir");
        var repo = params.lookup ("repo");
        var prompt = params.lookup ("prompt");
        if (dir == null || repo == null || prompt == null) return null;
        if (!Path.is_absolute (dir) || !readable (prompt)) return null;

        // Resolve links and ".." before comparing: only a folder inside the home, never the home itself
        var real = Posix.realpath (dir);
        var home = Posix.realpath (Environment.get_home_dir ());
        if (real == null || home == null || !real.has_prefix (home + "/")) return null;
        // It is shown to the person, so nothing in its name may rewrite the screen
        if (!plain (real) || "\n" in real) return null;
        if (!has_remote (real, repo)) return null;
        // Only the shape of an id here; the launcher knows which agents there are
        var agent = params.lookup ("agent");
        if (agent != null && !Regex.match_simple ("^[a-z][a-z0-9-]{0,31}$", agent)) return null;
        return new Request (real, prompt, agent);
    }

    // Nothing that would hide or reorder text on a terminal
    private static bool plain (string text) {
        if (!text.validate ()) return false;
        unichar c;
        for (int i = 0; text.get_next_char (ref i, out c);) {
            if (c == '\n') continue;
            var type = c.type ();
            if (type == UnicodeType.CONTROL || type == UnicodeType.FORMAT
                || type == UnicodeType.LINE_SEPARATOR || type == UnicodeType.PARAGRAPH_SEPARATOR) return false;
        }
        return true;
    }

    // What the person reads must be all the agent gets. A first message that starts with punctuation could be taken
    // for an option or for one of the agent's own commands.
    private static bool readable (string prompt) {
        return prompt.length <= MOST_TEXT && plain (prompt) && prompt != "" && prompt.get_char (0).isalnum ();
    }

    // Whether the folder is a git checkout with that remote. Its configuration is read as text: running git there
    // would run whatever the folder's configuration says to.
    private static bool has_remote (string folder, string remote) {
        var git = Path.build_filename (folder, ".git");
        try {
            var config = Path.build_filename (git, "config");
            if (!FileUtils.test (git, FileTest.IS_DIR)) {
                // A worktree has a file naming its own folder inside the main checkout's
                string link;
                FileUtils.get_contents (git, out link);
                if (!link.has_prefix ("gitdir:")) return false;
                var own = absolute (folder, link.substring (7).strip ());
                var common = Path.build_filename (own, "commondir");
                if (FileUtils.test (common, FileTest.EXISTS)) {
                    string at;
                    FileUtils.get_contents (common, out at);
                    own = absolute (own, at.strip ());
                }
                config = Path.build_filename (own, "config");
            }
            string text;
            FileUtils.get_contents (config, out text);
            bool in_remote = false;
            foreach (unowned var line in text.split ("\n")) {
                var trimmed = line.strip ();
                if (trimmed.has_prefix ("[")) {
                    in_remote = trimmed.has_prefix ("[remote ");
                } else if (in_remote) {
                    var equals = trimmed.index_of_char ('=');
                    if (equals > 0 && trimmed.substring (0, equals).strip () == "url"
                        && trimmed.substring (equals + 1).strip () == remote) return true;
                }
            }
        } catch (FileError e) {
            return false;
        }
        return false;
    }

    private static string absolute (string folder, string path) {
        return Path.is_absolute (path) ? path : Path.build_filename (folder, path);
    }

    private static string waiting_folder () {
        return Path.build_filename (Environment.get_user_runtime_dir (), "oculus-agent", "requests");
    }

    // Keeps a link until the terminal picks it up
    public static string keep (string url) throws Error {
        var folder = waiting_folder ();
        if (DirUtils.create_with_parents (folder, 0700) != 0) {
            throw new IOError.FAILED ("could not make %s", folder);
        }
        var path = Path.build_filename (folder, Uuid.string_random ());
        FileUtils.set_contents_full (path, url, -1, FileSetContentsFlags.NONE, 0600);
        return path;
    }

    // The kept link, which is used once; null for any other file
    public static string? take (string path) {
        if (Path.get_dirname (path) != waiting_folder () || !Uuid.string_is_valid (Path.get_basename (path))) return null;
        try {
            string url;
            FileUtils.get_contents (path, out url);
            FileUtils.remove (path);
            return url;
        } catch (FileError e) {
            return null;
        }
    }

    public static string[] terminal_argv (string terminal, string path) {
        return { terminal, "-e", "oculus-agent --request %s".printf (Shell.quote (path)) };
    }
}

}
