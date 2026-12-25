namespace OculusAgent {

// The skills Oculus gives coding agents: what they need to know to work on this system. The system's copies are under
// /usr, which a sandboxed agent app and a toolbox do not see, so they are copied into the home folder and linked from
// each agent's skills folder. A skill the person put there under the same name always wins.
public class Skills : Object {
    // Read by several agents each; made whether or not one is installed yet, so the first run already finds them
    const string[] SHARED = { ".claude/skills", ".agents/skills" };
    // One agent's own folder, linked only once that agent has made its configuration folder
    const string[] OWN = { ".qwen/skills", ".config/goose/skills", ".gemini/config/skills" };

    static string source_dir () {
        return Environment.get_variable ("OCULUS_AGENT_SKILLS_DIR") ?? "/usr/share/oculus/skills";
    }

    static string store_dir () {
        return Path.build_filename (Environment.get_user_data_dir (), "oculus", "skills");
    }

    // Brings the account up to date. When the skills are not wanted (AI off, turned off in settings, or a parent has not
    // allowed agents) what was put there before is taken away again.
    public static void sync (bool wanted) {
        try {
            string[] names = wanted ? names_in (source_dir ()) : new string[0];
            var store = store_dir ();
            if (names.length > 0) DirUtils.create_with_parents (store, 0700);
            foreach (var name in names) replace (Path.build_filename (source_dir (), name), Path.build_filename (store, name));

            foreach (var rel in SHARED) link_into (rel, names, true);
            foreach (var rel in OWN) link_into (rel, names, FileUtils.test (Path.get_dirname (in_home (rel)), FileTest.IS_DIR));

            // Copies of skills that are no longer shipped or wanted
            if (FileUtils.test (store, FileTest.IS_DIR)) {
                var dir = Dir.open (store);
                unowned string? entry;
                while ((entry = dir.read_name ()) != null) {
                    if (!(entry in names)) remove_tree (File.new_for_path (Path.build_filename (store, entry)));
                }
                if (names.length == 0) DirUtils.remove (store);
            }
        } catch (Error e) {
            // An agent without them still runs
            stderr.printf ("Could not set up the Oculus agent skills: %s\n", e.message);
        }
    }

    static string in_home (string relative) {
        return Path.build_filename (Environment.get_home_dir (), relative);
    }

    // The folders that hold a SKILL.md
    static string[] names_in (string path) throws FileError {
        string[] names = {};
        if (!FileUtils.test (path, FileTest.IS_DIR)) return names;
        var dir = Dir.open (path);
        unowned string? entry;
        while ((entry = dir.read_name ()) != null) {
            if (FileUtils.test (Path.build_filename (path, entry, "SKILL.md"), FileTest.EXISTS)) names += entry;
        }
        return names;
    }

    // Puts a fresh copy beside the old one first, so an agent reading it now never sees half a skill
    static void replace (string from, string to) throws Error {
        var fresh = File.new_for_path (to + ".new");
        remove_tree (fresh);
        copy_tree (File.new_for_path (from), fresh);
        var target = File.new_for_path (to);
        remove_tree (target);
        fresh.move (target, FileCopyFlags.NONE);
    }

    static void copy_tree (File from, File to) throws Error {
        if (from.query_file_type (FileQueryInfoFlags.NOFOLLOW_SYMLINKS) != FileType.DIRECTORY) {
            from.copy (to, FileCopyFlags.NOFOLLOW_SYMLINKS | FileCopyFlags.ALL_METADATA);
            return;
        }
        to.make_directory ();
        var children = from.enumerate_children (FileAttribute.STANDARD_NAME, FileQueryInfoFlags.NOFOLLOW_SYMLINKS);
        FileInfo? info;
        while ((info = children.next_file ()) != null) {
            copy_tree (from.get_child (info.get_name ()), to.get_child (info.get_name ()));
        }
    }

    static void remove_tree (File file) throws Error {
        var type = file.query_file_type (FileQueryInfoFlags.NOFOLLOW_SYMLINKS);
        if (type == FileType.UNKNOWN) return;
        if (type == FileType.DIRECTORY) {
            var children = file.enumerate_children (FileAttribute.STANDARD_NAME, FileQueryInfoFlags.NOFOLLOW_SYMLINKS);
            FileInfo? info;
            while ((info = children.next_file ()) != null) remove_tree (file.get_child (info.get_name ()));
        }
        file.delete ();
    }

    // Relative, so that it still resolves where the home folder is mounted somewhere else
    static string relative_path (string from_dir, string to) {
        var a = from_dir.split ("/");
        var b = to.split ("/");
        int same = 0;
        while (same < a.length && same < b.length && a[same] == b[same]) same++;
        var parts = new StringBuilder ();
        for (int i = same; i < a.length; i++) parts.append ("../");
        parts.append (string.joinv ("/", b[same:b.length]));
        return parts.str;
    }

    static void link_into (string relative, string[] names, bool make) throws Error {
        var folder = in_home (relative);
        // A skills folder that is itself a link, to dotfiles for example, is followed
        var real = Posix.realpath (folder) ?? folder;
        var store = Posix.realpath (store_dir ()) ?? store_dir ();
        var ours = relative_path (real, store) + "/";

        if (FileUtils.test (real, FileTest.IS_DIR)) {
            var dir = Dir.open (real);
            unowned string? entry;
            while ((entry = dir.read_name ()) != null) {
                var path = Path.build_filename (real, entry);
                if (!FileUtils.test (path, FileTest.IS_SYMLINK)) continue;
                if (FileUtils.read_link (path).has_prefix (ours) && !(entry in names)) FileUtils.unlink (path);
            }
        }
        if (!make || names.length == 0) return;

        if (DirUtils.create_with_parents (real, 0755) != 0) return;
        real = Posix.realpath (real) ?? real;
        foreach (var name in names) {
            var path = Path.build_filename (real, name);
            var target = relative_path (real, store) + "/" + name;
            if (FileUtils.test (path, FileTest.IS_SYMLINK)) {
                if (FileUtils.read_link (path) == target) continue;
                if (!FileUtils.read_link (path).has_prefix (ours)) continue;
                FileUtils.unlink (path);
            } else if (FileUtils.test (path, FileTest.EXISTS)) {
                continue;
            }
            File.new_for_path (path).make_symbolic_link (target);
        }
    }
}

}
