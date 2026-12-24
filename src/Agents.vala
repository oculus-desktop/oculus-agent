namespace OculusAgent {

// A coding agent the launcher knows about.
public class Agent : Object {
    public string id;
    public string name;
    public string binary;
    // The flags (space separated) that make it run without asking, or null when it has none
    public string? auto_flag;
    public string install_hint;
    // How a first message is given: a flag, or null for a plain argument
    public string? prompt_flag = null;

    public Agent (string id, string name, string binary, string? auto_flag, string install_hint) {
        this.id = id;
        this.name = name;
        this.binary = binary;
        this.auto_flag = auto_flag;
        this.install_hint = install_hint;
    }

    public string? find () {
        var override_path = Environment.get_variable ("OCULUS_AGENT_" + id.up () + "_BINARY");
        return (override_path != null && override_path != "") ? override_path : Environment.find_program_in_path (binary);
    }

    public static Agent? lookup (string id) {
        foreach (var a in all ()) {
            if (a.id == id) return a;
        }
        return null;
    }

    public static Agent[] all () {
        return {
            new Agent ("claude", "Claude Code", "claude", "--dangerously-skip-permissions",
                       "Install it from https://claude.com/claude-code"),
            new Agent ("codex", "Codex", "codex", "--sandbox workspace-write --ask-for-approval never",
                       "Install it with: npm install -g @openai/codex"),
            new Agent ("opencode", "OpenCode", "opencode", null,
                       "Install it from https://opencode.ai") { prompt_flag = "--prompt" }
        };
    }
}

}
