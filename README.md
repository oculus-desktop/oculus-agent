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
  be undone; the record is forgotten after a successful undo). Strata only snapshots the home, so `--auto` refuses to start in a folder outside it (pass `--no-snapshot` to go ahead
  with nothing to go back to). A session started in the home itself is not undone by plain `--undo`, because that would
  put back the person's own work too: it asks for `--undo --undo-home`, which puts back each top-level entry of the
  home that is not as it was (entries made at the top level since stay). Each session has its own record in
  `$XDG_STATE_HOME/oculus-agent/sessions/`; `--undo` takes the newest, and says when other sessions share its snapshot
  (two started in the same second get the same one), because putting it back undoes their changes in those folders too.
  Codex's `--full-auto` has not been checked against an installed Codex.
- **`--local`** (or the setting `use-local-models`) starts a loopback-only bridge to the model service for the
  length of the session and sets `OPENAI_BASE_URL` and `OPENAI_API_KEY` for the agent. Other users on the same
  computer could connect to that port while it runs. Per-agent configuration (Anthropic-style endpoints, Codex
  providers) is not done yet; only the environment variables are set.
- **Sessions** are recorded as `$XDG_RUNTIME_DIR/oculus-agent/<pid>.json` while running (agent, pid, directory,
  whether it runs without asking, the snapshot), for the panel tray.
- `data/com.oculusdesktop.agent.desktop.in` opens it in Terminal ("AI Agent"), the target for a shortcut.

Verified against Strata's real helper on btrfs in a VM (create, restore, undo of a folder and of the home, a killed
launcher, a person's own edits). Not verified: the `--full-auto` flag name for Codex against the installed Codex (it is
deprecated upstream); the Strata manager service with polkit; running inside the Terminal app.

    meson setup build && ninja -C build && meson test -C build
