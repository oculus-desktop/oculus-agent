namespace OculusAgent {

// Strata takes the snapshot, so a session that ran without asking can be undone. The first one asks for the
// password, as any snapshot does.
public class Snapshot {
    const string NAME = "com.oculusdesktop.Services.com.oculusdesktop.strata.manager";
    const string PATH = "/com/oculusdesktop/Strata";
    const string IFACE = "com.oculusdesktop.Strata";

    public static string? take (string comment) throws Error {
        var name = Environment.get_variable ("OCULUS_AGENT_STRATA_NAME") ?? NAME;
        var bus = Bus.get_sync (BusType.SESSION);
        var reply = bus.call_sync (name, PATH, IFACE, "CreateSnapshot", new Variant ("(s)", comment),
                                   new VariantType ("(s)"), DBusCallFlags.NONE, 120000);
        string snapshot;
        reply.get ("(s)", out snapshot);
        return snapshot;
    }
}

}
