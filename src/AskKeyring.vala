namespace OculusAgent {

// A stand-in for the keyring on the sandbox's private bus. It holds the one entry Antigravity signs in with, so the rest
// of the person's keyring is not there to be asked for. What the agent saves stays in the sandbox.
public struct KeyringSecret {
    public ObjectPath session;
    public uint8[] parameters;
    public uint8[] value;
    public string content_type;
}

class KeyringPath {
    public const string ROOT = "/org/freedesktop/secrets";
    public const string COLLECTION = "/org/freedesktop/secrets/collection/login";
    public const string ITEM = "/org/freedesktop/secrets/collection/login/1";
    public const string SESSION = "/org/freedesktop/secrets/session/1";
}

static bool keyring_matches (HashTable<string, string> want) {
    var ok = true;
    want.foreach ((k, v) => {
        if (!((k == "service" && v == "gemini") || (k == "username" && v == "antigravity-unified"))) ok = false;
    });
    return ok;
}

static ObjectPath[] keyring_found (HashTable<string, string> want) {
    ObjectPath[] found = {};
    if (keyring_matches (want)) found += new ObjectPath (KeyringPath.ITEM);
    return found;
}

[DBus (name = "org.freedesktop.Secret.Service")]
public class KeyringService : Object {
    string secret;

    public KeyringService (string secret) {
        this.secret = secret;
    }

    public ObjectPath[] collections {
        owned get { return { new ObjectPath (KeyringPath.COLLECTION) }; }
    }

    public void open_session (string algorithm, Variant input, out Variant output, out ObjectPath result) throws DBusError, IOError {
        if (algorithm != "plain") throw new DBusError.NOT_SUPPORTED ("plain only");
        output = new Variant.string ("");
        result = new ObjectPath (KeyringPath.SESSION);
    }

    public void search_items (HashTable<string, string> attributes, out ObjectPath[] unlocked, out ObjectPath[] locked) throws DBusError, IOError {
        unlocked = keyring_found (attributes);
        locked = {};
    }

    public void unlock (ObjectPath[] objects, out ObjectPath[] unlocked, out ObjectPath prompt) throws DBusError, IOError {
        unlocked = objects;
        prompt = new ObjectPath ("/");
    }

    public HashTable<ObjectPath, KeyringSecret?> get_secrets (ObjectPath[] items, ObjectPath session) throws DBusError, IOError {
        var result = new HashTable<ObjectPath, KeyringSecret?> (str_hash, str_equal);
        foreach (var item in items) {
            if (item == KeyringPath.ITEM) result.insert (item, KeyringItem.pack (secret));
        }
        return result;
    }

    public ObjectPath read_alias (string name) throws DBusError, IOError {
        return new ObjectPath (KeyringPath.COLLECTION);
    }
}

[DBus (name = "org.freedesktop.Secret.Collection")]
public class KeyringCollection : Object {
    public ObjectPath[] items {
        owned get { return { new ObjectPath (KeyringPath.ITEM) }; }
    }
    public string label { owned get { return "Login"; } }
    public bool locked { get { return false; } }

    public ObjectPath[] search_items (HashTable<string, string> attributes) throws DBusError, IOError {
        return keyring_found (attributes);
    }

    public void create_item (HashTable<string, Variant> properties, KeyringSecret secret, bool replace, out ObjectPath item, out ObjectPath prompt) throws DBusError, IOError {
        item = new ObjectPath (KeyringPath.ITEM);
        prompt = new ObjectPath ("/");
    }
}

[DBus (name = "org.freedesktop.Secret.Item")]
public class KeyringItem : Object {
    string secret;

    public KeyringItem (string secret) {
        this.secret = secret;
    }

    internal static KeyringSecret pack (string value) {
        return KeyringSecret () {
            session = new ObjectPath (KeyringPath.SESSION),
            parameters = {},
            value = value.data,
            content_type = "text/plain"
        };
    }

    public HashTable<string, string> attributes {
        owned get {
            var a = new HashTable<string, string> (str_hash, str_equal);
            a.insert ("service", "gemini");
            a.insert ("username", "antigravity-unified");
            return a;
        }
    }
    public string label { owned get { return "Antigravity"; } }
    public bool locked { get { return false; } }

    public KeyringSecret get_secret (ObjectPath session) throws DBusError, IOError {
        return pack (secret);
    }

    public void set_secret (KeyringSecret value) throws DBusError, IOError {
    }
}

[DBus (name = "org.freedesktop.Secret.Session")]
public class KeyringSession : Object {
    public void close () throws DBusError, IOError {
    }
}

// Puts the stand-in on the bus at `address` and takes the keyring's name
public void serve_keyring (string address, string secret) throws Error {
    var bus = new DBusConnection.for_address_sync (address,
        DBusConnectionFlags.AUTHENTICATION_CLIENT | DBusConnectionFlags.MESSAGE_BUS_CONNECTION);
    bus.register_object (KeyringPath.ROOT, new KeyringService (secret));
    var collection = new KeyringCollection ();
    bus.register_object (KeyringPath.COLLECTION, collection);
    bus.register_object (KeyringPath.ROOT + "/aliases/default", collection);
    bus.register_object (KeyringPath.ITEM, new KeyringItem (secret));
    bus.register_object (KeyringPath.SESSION, new KeyringSession ());
    bus.call_sync ("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "RequestName",
        new Variant ("(su)", "org.freedesktop.secrets", 4), null, DBusCallFlags.NONE, -1);
    keyring_bus = bus;
}

static DBusConnection? keyring_bus = null;

}
