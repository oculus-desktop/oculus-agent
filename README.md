# oculus-agent

Opens the user's coding agent (Claude Code, Codex or OpenCode) with the safety Oculus Desktop adds. Part of
ADR 0041. Written in Vala.

    oculus-agent [--agent ID] [--auto] [--no-snapshot] [--local] [-- AGENT ARGS]
    oculus-agent --list
    oculus-agent --undo [--undo-home]

- **Default agent** comes from `com.oculusdesktop.agent default-agent`; `--agent` overrides it. If the agent is not
  installed it says how to install it. Nothing is installed by this program.
- **`--auto`** runs the agent without asking for approval (`--dangerously-skip-permissions` for Claude Code,
  `--full-auto` for Codex; OpenCode has no such flag and refuses). Before it starts, Strata takes a snapshot of the home
  folder (`CreateSnapshot` on its service); the first one asks for the password. If the snapshot cannot be taken the
  agent is **not** started, unless `--no-snapshot` is passed. When the session ends, the snapshot to restore from is
  printed. The setting `snapshot-before-auto` (default on) controls this.
- **`--undo`** puts back the folder the last session that ran without asking worked in, from that session's
  snapshot, through Strata's `Restore` (which keeps what was there under a "before restore" name, so an undo can itself
  be undone). `--undo-home` restores the whole home folder instead. The last session is recorded in
  `$XDG_STATE_HOME/oculus-agent/last-session.ini`.
- **`--local`** (or the setting `use-local-models`) starts a loopback-only bridge to the model service for the
  length of the session and sets `OPENAI_BASE_URL` and `OPENAI_API_KEY` for the agent. Other users on the same
  computer could connect to that port while it runs. Per-agent configuration (Anthropic-style endpoints, Codex
  providers) is not done yet; only the environment variables are set.
- **Sessions** are recorded as `$XDG_RUNTIME_DIR/oculus-agent/<pid>.json` while running (agent, pid, directory,
  whether it runs without asking, the snapshot), for the panel tray.
- `data/com.oculusdesktop.agent.desktop.in` opens it in Terminal ("AI Agent"), the target for a shortcut.

Not verified: the `--full-auto` flag name for Codex against the installed Codex; a real Strata snapshot (the test
uses a stand-in service); running inside the Terminal app.

    meson setup build && ninja -C build && meson test -C build
