namespace OculusAgent.Tasks {

// The parts of the task service that stand on their own: what may be reached, which folder was meant, and what may leave.

public const string DNS = "10.255.255.1";
const int MOST_FILES = 32;
const int MOST_RESULT = 4 * 1024 * 1024;

public struct ResultFile {
    public string name;
    public uint8[] data;
}

// The rules inside the sandbox's own network. It has no capability to change them.
public static string firewall (string[] local_prefixes) {
    var v4 = new StringBuilder ("0.0.0.0/8, 10.0.0.0/8, 100.64.0.0/10, 127.0.0.0/8, 169.254.0.0/16, 172.16.0.0/12, 192.168.0.0/16, 224.0.0.0/4");
    var v6 = new StringBuilder ("::1, fc00::/7, fe80::/10, ff00::/8");
    // A network the computer is on may use public addresses (usual with IPv6); those are local too
    foreach (unowned var prefix in local_prefixes) {
        (":" in prefix ? v6 : v4).append (", " + prefix);
    }
    return """table inet oculus {
  chain out {
    type filter hook output priority 0;
    oif "lo" accept
    ip daddr %s udp dport 53 accept
    ip daddr %s tcp dport 53 accept
    icmpv6 type { nd-neighbor-solicit, nd-neighbor-advert, nd-router-solicit } accept
    ip daddr { %s } reject
    ip6 daddr { %s } reject
  }
}
""".printf (DNS, DNS, v4.str, v6.str);
}

// The networks this computer is directly on, from `ip -j route`
public static string[] local_prefixes (string routes) {
    string[] found = {};
    try {
        var parser = new Json.Parser ();
        parser.load_from_data (routes);
        parser.get_root ().get_array ().foreach_element ((a, i, node) => {
            var route = node.get_object ();
            // A route through a router leads away from here
            if (route.has_member ("gateway") || !route.has_member ("dst")) return;
            var dst = route.get_string_member ("dst");
            var parts = dst.split ("/");
            var address = new InetAddress.from_string (parts[0]);
            if (address == null || dst == "default" || address.is_loopback || address.is_link_local || address.is_multicast) return;
            // The ranges already refused would make nft complain of an overlap
            if (private_address (address)) return;
            found += dst;
        });
    } catch (Error e) {
        warning ("Could not read the routes: %s", e.message);
    }
    return found;
}

static bool private_address (InetAddress address) {
    uint8* b = address.to_bytes ();
    if (address.family == SocketFamily.IPV4) {
        return b[0] == 10 || (b[0] == 172 && (b[1] & 0xf0) == 16) || (b[0] == 192 && b[1] == 168)
            || (b[0] == 100 && (b[1] & 0xc0) == 64) || b[0] == 0;
    }
    return (b[0] & 0xfe) == 0xfc;
}

// A sandboxed app's folder is named as the app sees it. Its own /var folders are somewhere else out here, so each place
// the name could stand for is tried, and only the very folder the descriptor holds is accepted.
public static string? host_path (string seen, int fd, string app_id) {
    Posix.Stat held = {};
    if (Posix.fstat (fd, out held) != 0 || !Posix.S_ISDIR (held.st_mode)) return null;
    string[] candidates = { seen };
    var own = Path.build_filename (Environment.get_home_dir (), ".var", "app", app_id);
    string[] inside = { "/var/tmp", "/var/data", "/var/cache", "/var/config" };
    string[] outside = { "cache/tmp", "data", "cache", "config" };
    for (int i = 0; i < inside.length; i++) {
        if (seen == inside[i] || seen.has_prefix (inside[i] + "/")) {
            candidates += Path.build_filename (own, outside[i]) + seen.substring (inside[i].length);
        }
    }
    foreach (unowned var candidate in candidates) {
        Posix.Stat named = {};
        if (Posix.stat (candidate, out named) == 0 && held.st_dev == named.st_dev && held.st_ino == named.st_ino) return candidate;
    }
    return null;
}

// The tokens in a sign-in, to be taken out of anything that goes back to the app
public static string[] secrets_in (string content) {
    string[] found = {};
    var text = content;
    const string PREFIX = "go-keyring-base64:";
    if (text.has_prefix (PREFIX)) {
        var bytes = Base64.decode (text.substring (PREFIX.length));
        text = ((string) bytes).substring (0, bytes.length);
        found += content;
    }
    try {
        var tokens = new Regex ("\"[A-Za-z_]*[Tt]oken\"\\s*:\\s*\"([^\"]{16,})\"");
        MatchInfo match;
        tokens.match (text, 0, out match);
        while (match.matches ()) {
            found += match.fetch (1);
            match.next ();
        }
    } catch (RegexError e) {
        warning ("%s", e.message);
    }
    return found;
}

public static string redact (string text, string[] secrets) {
    var clean = text;
    foreach (unowned var secret in secrets) clean = clean.replace (secret, "[removed]");
    return clean;
}

// The regular files the agent left in /out, as text with the sign-in taken out. Links are not followed.
public static ResultFile[] collect (string folder, string[] secrets) throws Error {
    ResultFile[] files = {};
    int total = 0;
    var dir = Dir.open (folder);
    unowned string? name;
    while ((name = dir.read_name ()) != null && files.length < MOST_FILES) {
        var path = Path.build_filename (folder, name);
        Posix.Stat info;
        if (Posix.lstat (path, out info) != 0 || !Posix.S_ISREG (info.st_mode) || !name.validate ()) continue;
        if (info.st_size > MOST_RESULT - total) continue;
        uint8[] data;
        FileUtils.get_data (path, out data);
        total += data.length;
        var text = (string) data;
        if (text.validate (data.length)) {
            var clean = redact (text.substring (0, data.length), secrets);
            data = clean.data;
        }
        files += ResultFile () { name = name, data = data };
    }
    return files;
}

// Takes away a job's folder. Nothing in it is followed out of it.
public static void remove_tree (string path) {
    if (!FileUtils.test (path, FileTest.IS_SYMLINK) && FileUtils.test (path, FileTest.IS_DIR)) {
        // An overlay leaves a folder nobody may read
        FileUtils.chmod (path, 0700);
        try {
            var dir = Dir.open (path);
            unowned string? name;
            while ((name = dir.read_name ()) != null) remove_tree (Path.build_filename (path, name));
        } catch (FileError e) {
            debug ("%s", e.message);
        }
        DirUtils.remove (path);
    } else {
        FileUtils.unlink (path);
    }
}

}
