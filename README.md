# oculus-agent

Opens the user's coding agent (Claude Code, Codex, Antigravity, Gemini CLI, GitHub Copilot, OpenCode, Qwen Code or Goose) with the safety Oculus Desktop adds, installs it and signs it in when it is missing. Part of
ADR 0041. Written in Vala.

    oculus-agent [--agent ID] [--auto] [--no-snapshot] [--local] [-- AGENT ARGS]
    oculus-agent --list [--json]
    oculus-agent --installed | --usage [--json]
    oculus-agent --install | --login [--device] | --status  [--agent ID]
    oculus-agent --undo [--undo-home]

- **`--usage`** says how much of its limits each installed agent has used (5-hour, weekly, monthly, per model, as the
  vendor reports them), for the panel. Claude Code, Copilot and an OpenCode Go plan are asked with the sign-in they
  stored, which is read only and sent only to that vendor; Codex and Antigravity are asked through their own commands.
  These vendor interfaces are mostly undocumented. Answers are reused for a minute and kept in
  `$XDG_CACHE_HOME/oculus-agent/usage.json` (no tokens); after a failed check the last numbers are marked stale.
  Gemini CLI, Qwen Code and Goose have no limits to read. `--installed` only lists what is installed, which is cheap.

- **The agents** are listed in `data/agents.json` (installed to `/usr/share/oculus-agent/agents.json`): the mise tool that
  installs each, its sign-in command and the command that says whether it is signed in, the flags that make it run
  without asking, how a first message is given, and how it is pointed at local models. Adding an agent is a change to
  that file. `--list` shows each one's state (not-installed, signed-in, not-signed-in, or unknown when the agent has
  no command that says), and `--list --json` is what AI Settings reads.
- **Default agent** comes from `com.oculusdesktop.agent default-agent`; `--agent` overrides it.
- **Installing and signing in.** When the agent asked for is missing, the launcher asks on the terminal (or takes
  `--yes`) and runs `mise use --global <tool>@latest`, with Node first for the agents that need it. Then, if the agent
  has a sign-in command and says it is not signed in, it asks and runs the agent's own sign-in on the terminal; for
  agents that ask when they start (Gemini CLI, OpenCode, Qwen Code) it says what to choose. `--login --device` uses the
  device-code form where an agent has one, for a computer without a browser. Only agents in the list can be installed.
  With AI turned off, nothing is offered. Nothing is installed without asking.
- **Models.** Each agent runs with its own choice of model, one of its vendor's, or a model on this computer. The choice
  is kept per agent in the setting `models` (`""`, `cloud:<id>`, `local:<id>`, or `local:` for an automatic pick); AI
  Settings and the agents panel change it, `--model` overrides it for one run, and `--models` prints as JSON what can be
  chosen. An agent with no entry follows the older `use-local-models` and `local-model` keys. A vendor's list is asked
  of the agent itself (no model is run): Claude Code's initialize reply (moving aliases such as `opus`, and pinned
  earlier versions), Codex's app-server, `agy models`, `opencode models`, `gemini models list`, and the Agent Client
  Protocol for Copilot, Qwen Code and Goose. Lists are kept for a day in `$XDG_CACHE_HOME/oculus-agent/models.json`.
  Copilot's list has only been tried against sample replies.
- **Local models** (a `local:` choice, or `--local`; `--cloud` overrides a local choice) set the agent up for
  that run only: environment variables, flags, or a temporary config file named by a variable. The agent's own config,
  models and sign-in are not changed, so it uses its own models whenever this is not asked for. Claude Code is pointed
  at `/v1/messages` and Codex at `/v1/responses` (llama-server serves both). Claude Code keeps a stored sign-in that
  wins over any setting and would be sent to the local address, so for local runs it gets a separate config folder
  (`$XDG_STATE_HOME/oculus-agent/claude-local`) with no sign-in, linked to the person's `CLAUDE.md`, commands, agents and
  skills. Antigravity and Gemini CLI only talk to Google's models and refuse `--local`. The model is the person's
  choice or an installed one made for coding that can call tools; if there is none the agent is not
  started, never quietly sent to a cloud model. Claude Code and Codex were run against a stand-in model socket with
  their real sign-ins; Copilot, OpenCode, Qwen Code and Goose are set up from their documentation and say "not tested".
- **`--auto`** runs the agent without asking for approval (`--dangerously-skip-permissions` for Claude Code,
  `--sandbox workspace-write --ask-for-approval never` for Codex, which dropped `--full-auto`; OpenCode has no such flag and refuses). Before it starts, Strata takes a snapshot of the home
  folder (`CreateSnapshot`); the first one asks for the password. Strata's service answers only Strata's own app, so
  the launcher asks the app (`com.oculusdesktop.strata.Snapshots`), which passes it on. If Strata is missing or too
  old, a launcher in a terminal offers to open it in Software and waits. Without a snapshot, `--auto` does **not** start
  the agent (unless `--no-snapshot` is passed), and a Cabinet link starts it asking for approval instead. When the
  session ends, the snapshot to restore from is printed. The setting `snapshot-before-auto` (default on) controls this.
- **`--undo`** puts back the folder the last session that ran without asking worked in, from that session's
  snapshot, through Strata's `Restore` (which keeps what was there under a "before restore" name, so an undo can itself
  be undone; the record is forgotten after a successful undo). Strata only snapshots the home, so `--auto` refuses to start in a folder outside it (pass `--no-snapshot` to go ahead
  with nothing to go back to). A session started in the home itself is not undone by plain `--undo`, because that would
  put back the person's own work too: it asks for `--undo --undo-home`, which puts back each top-level entry of the
  home that is not as it was (entries made at the top level since stay). Each session has its own record in
  `$XDG_STATE_HOME/oculus-agent/sessions/`; `--undo` takes the newest, and says when other sessions share its snapshot
  (two started in the same second get the same one), because putting it back undoes their changes in those folders too.
- **The bridge.** Most agents want an http address and the model service is on a private socket, so a loopback-only
  bridge runs for the length of the session. Other users on the same computer could connect to that port while it runs.
- **Sessions** are recorded as `$XDG_RUNTIME_DIR/oculus-agent/<pid>.json` while running (agent, pid, directory,
  whether it runs without asking, the snapshot), for the panel tray.
- `data/com.oculusdesktop.agent.desktop.in` opens it in Terminal ("AI Agent"), the target for a shortcut.
- `data/com.oculusdesktop.agent.url.desktop.in` handles `oculus-agent://` links with `--open-url`, which checks the
  link before Terminal types anything into a shell. Two kinds are accepted:
  - `oculus-agent://cabinet?dir=` starts the agent in a game's folder directly inside `~/Cabinet`.
  - `oculus-agent://ask?dir=&repo=&prompt=` starts it in a git checkout inside the home that has `repo` as a remote,
    with `prompt` as the first message (Lookout's "Ask Agent"). A web page can open such a link too, so the terminal
    shows the folder and the whole message and starts nothing unless the answer is yes; the agent never runs without
    asking. The message may hold only printable text and new lines, at most 8000 bytes, and must start with a letter or
    digit. The folder's git configuration is read as text; `git` is not run there. The link is kept in a private file
    in `$XDG_RUNTIME_DIR` so that only the file's name is typed into the shell.

Verified against Strata's real helper on btrfs in a VM (create, restore, undo of a folder and of the home, a killed
launcher, a person's own edits). Codex's flags were checked against codex-cli 0.180.0 (`--help` and parsing). Not verified: the calls through the Strata app with its real service and polkit; running inside the Terminal app.

    meson setup build && ninja -C build && meson test -C build

## Asking an agent from a program

`oculus-agent --ask` reads `{"system": "...", "prompt": "..."}` from standard input and prints one answer from the default
agent (`--agent` picks another). `oculus-agent --ask-info` says as JSON which agent that is, who it sends the text to and
whether it can be used here. Asking the person first is the caller's job.

The prompt may carry text other people wrote, so the agent is run with its tools turned off, inside a bubblewrap sandbox
with an empty home whose only network is a proxy to the vendor's hosts, and with the refresh token removed from its
sign-in. Renewing the sign-in happens outside, by the agent, with a fixed prompt. Antigravity keeps its sign-in in the
keyring, so the sandbox gets a stand-in keyring holding that one entry. This works for Claude Code, Codex and
Antigravity (`"ask"` in `data/agents.json`). Supervised accounts are refused.

Exit status: 0 answered, 3 not possible here, 4 tried and failed. `OCULUS_AGENT_DEBUG=1` shows what the agent prints.

## Tasks from apps

A sandboxed app can give an agent a task in the background over the session bus, at `com.oculusdesktop.AgentTasks`
(`/com/oculusdesktop/AgentTasks`): `ListAgents`, `ListModels (agent)`, `Run (title, prompt, folder, options)`, `Status`,
`Result`, `Cancel`, `Remove` and the `Changed` signal. The folder is passed as a file descriptor. Options are `agent`
(an ID), `commands` (may run programs) and `model` (an ID from `ListModels`; else the one chosen for the agent). The person is asked before an app's first task: this time, always, or not at all.

The agent works in a sandbox on a writable layer over the folder, which itself is never changed, and leaves result
files in `/out`. With commands it has the internet, but not this computer or the local network. Its sign-in is inside
the sandbox, so code it runs could read it. Claude Code, Codex and Antigravity have a `task` entry in `agents.json`.

A task with a local model (Claude Code and Codex) gets no sign-in and no vendor hosts. It reaches the model service
through `LocalGate`, which lets only the inference routes through, forces the chosen model and takes one request per
connection: the service's own socket would also reach the person's cloud providers.

## Skills

`skills/` holds what coding agents are told about Oculus Desktop (ADR 0045), installed to `/usr/share/oculus/skills`.
`oculus-agent --sync-skills` gives this account's agents the current ones, or takes them away when AI is off, a parent
has not allowed agents or `system-skills` is off. When a command, setting or path that a skill names changes, change the
skill too: the OS image build checks them.
