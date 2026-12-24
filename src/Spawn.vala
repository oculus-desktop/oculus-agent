namespace OculusAgent {
    // The launcher's spawnv with the argument list's const kept; see spawn-compat.h
    [CCode (cheader_filename = "spawn-compat.h", cname = "oculus_agent_spawnv")]
    extern Subprocess spawn_argv (SubprocessLauncher launcher, [CCode (array_length = false)] string[] argv) throws Error;
}
