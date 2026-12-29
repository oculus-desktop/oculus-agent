#!/bin/bash
# Runs the launcher against a fake Strata, a fake model socket and a fake agent. usage: run-test.sh OCULUS_AGENT_BINARY
bin=$1
for tool in python3 curl gdbus; do command -v $tool >/dev/null || { echo "$tool not installed"; exit 77; }; done
python3 -c 'import gi; gi.require_version("Gio","2.0")' 2>/dev/null || { echo "python gi missing"; exit 77; }
if [ -z "$AGENT_TEST_INSIDE" ]; then
    export AGENT_TEST_INSIDE=1
    exec dbus-run-session -- "$0" "$@"
fi
work=$(mktemp -d); trap 'kill $(jobs -p) 2>/dev/null; rm -rf $work' EXIT
export XDG_RUNTIME_DIR=$work/run; mkdir -p $XDG_RUNTIME_DIR/oculus-models; chmod 700 $XDG_RUNTIME_DIR
export GSETTINGS_BACKEND=memory
export XDG_CACHE_HOME=$work/cache
fail() { echo "FAIL: $1"; exit 1; }

# Fake Strata: records the comment it is asked to snapshot with
cat > $work/strata.py <<PY
import sys
from gi.repository import Gio, GLib
XML = '<node><interface name="com.oculusdesktop.strata.Snapshots"><method name="CreateSnapshot"><arg type="s" direction="in"/><arg type="s" direction="out"/></method><method name="ListDirectory"><arg type="s" direction="in"/><arg type="s" direction="in"/><arg type="s" direction="out"/></method><method name="Restore"><arg type="s" direction="in"/><arg type="s" direction="in"/><arg type="s" direction="out"/></method></interface></node>'
def call(conn, sender, path, iface, method, params, inv):
    if "$work/strata-fails":
        pass
    import os
    if os.path.exists("$work/strata-fails"):
        inv.return_dbus_error("org.freedesktop.DBus.Error.AccessDenied", "Not authorized"); return
    if method == "ListDirectory":
        inv.return_value(GLib.Variant("(s)", ('[{"name":"docs","status":"changed"},{"name":".config","status":"same"},{"name":"old","status":"deleted"}]',))); return
    if method == "Restore":
        open("$work/restore.log", "a").write(" ".join(params.unpack()) + "\n")
        inv.return_value(GLib.Variant("(s)", ("old.before-restore",))); return
    open("$work/strata.log", "a").write(params.unpack()[0] + "\n")
    inv.return_value(GLib.Variant("(s)", ("snap-1",)))
def acquired(conn, name):
    conn.register_object("/com/oculusdesktop/strata/Snapshots", Gio.DBusNodeInfo.new_for_xml(XML).interfaces[0], call, None, None)
Gio.bus_own_name(Gio.BusType.SESSION, "test.Strata", Gio.BusNameOwnerFlags.NONE, acquired, None, None)
GLib.MainLoop().run()
PY
python3 $work/strata.py & sleep 0.5
export OCULUS_AGENT_STRATA_NAME=test.Strata

# Fake model service socket: answers any request with a fixed body
cat > $work/models.py <<PY
import socketserver, os
class H(socketserver.StreamRequestHandler):
    def handle(self):
        path = self.rfile.readline().split()[1]
        while self.rfile.readline().strip(): pass
        body = b'{"data":[{"id":"fake"}]}'
        if path == b"/oculus/v1/catalog": body = b'{"models":[{"id":"other","kind":"image","tools":false},{"id":"fake","kind":"coding","tools":true}]}'
        self.wfile.write(b"HTTP/1.1 200 OK\r\nContent-Length: %d\r\nConnection: close\r\n\r\n" % len(body) + body)
socketserver.UnixStreamServer("$XDG_RUNTIME_DIR/oculus-models/api.sock", H).serve_forever()
PY
python3 $work/models.py & sleep 0.5

# Fake agent: prints its arguments and environment, and looks for its session record
cat > $work/fakeagent <<'AGENT'
#!/bin/bash
# Signing in and the check for it, which only the agents with such commands have
case "$*" in
    "auth status"|"login status"|"login --status") [ -z "$FAKE_STATE" ] || [ -e "$FAKE_STATE" ]; exit $? ;;
    "auth login"|"login"|"configure") echo "LOGIN:$*"; [ -z "$FAKE_STATE" ] || touch "$FAKE_STATE"; exit 0 ;;
esac
echo "ARGS:$*"
echo "BASE:$OPENAI_BASE_URL"
env | grep -E '^(OPENAI_BASE_URL|CLAUDE_CONFIG_DIR|ANTHROPIC_|OCULUS_LOCAL_KEY|OPENAI_|GOOSE_|COPILOT_|OPENCODE_CONFIG)' | sed 's/^/ENV:/'
[ -n "$OPENCODE_CONFIG" ] && echo "CONFIG:$(cat "$OPENCODE_CONFIG")"
[ -n "$FAKE_KILL" ] && kill -9 $PPID
# The launcher writes the record once it knows this process's id, which may be a moment after it starts
for _ in $(seq 100); do ls "$XDG_RUNTIME_DIR/oculus-agent/$$.json" >/dev/null 2>&1 && break; sleep 0.05; done
ls "$XDG_RUNTIME_DIR/oculus-agent" | sed 's/^/SESSION:/'
LOCAL_URL=${OPENAI_BASE_URL:-${ANTHROPIC_BASE_URL:+$ANTHROPIC_BASE_URL/v1}}
[ -n "$LOCAL_URL" ] && echo "MODELS:$(curl -s --max-time 5 $LOCAL_URL/models)"
exit ${FAKE_EXIT:-0}
AGENT
chmod +x $work/fakeagent
export OCULUS_AGENT_CODEX_BINARY=$work/fakeagent OCULUS_AGENT_CLAUDE_BINARY=$work/fakeagent OCULUS_AGENT_OPENCODE_BINARY=$work/fakeagent OCULUS_AGENT_AGY_BINARY=$work/fakeagent
export OCULUS_AGENT_CATALOG=$(dirname "$(readlink -f "$0")")/../data/agents.json
# Start in a home of the test's own: --auto wants a folder that snapshots cover, wherever the build folder is
export HOME=$work/home; mkdir -p $HOME/start; cd $HOME/start

# With AI turned off for the account nothing starts
out=$(OCULUS_AGENT_AI_ENABLED=0 $bin -- hello 2>&1); [ $? = 1 ] || fail "ran with AI off: $out"
[ "$out" = "AI is turned off for this account." ] || fail "wrong message with AI off: $out"

# Plain run: the default agent, no snapshot, no local endpoint, and the session record is gone afterwards
out=$($bin -- hello 2>&1) || fail "plain run failed: $out"
echo "$out" | grep -q "ARGS:hello" || fail "arguments not passed: $out"
echo "$out" | grep -q "BASE:$" || fail "endpoint set without --local: $out"
echo "$out" | grep -q "SESSION:.*json" || fail "no session record while running: $out"
[ -z "$(ls $XDG_RUNTIME_DIR/oculus-agent)" ] || fail "session record left behind"
[ ! -f $work/strata.log ] || fail "snapshot taken without --auto"

# --auto takes the snapshot first and adds the agent's flag
out=$($bin --auto 2>&1) || fail "auto run failed: $out"
echo "$out" | grep -q "ARGS:--dangerously-skip-permissions" || fail "auto flag missing: $out"
grep -q "Before a Claude Code session" $work/strata.log || fail "no snapshot comment: $(cat $work/strata.log)"
echo "$out" | grep -q "oculus-agent --undo" || fail "no undo hint: $out"

# --undo puts back the folder the session ran in, from its snapshot; --undo-home the whole home folder
# Strata takes paths inside the home, relative, and never the home itself
export XDG_STATE_HOME=$work/state HOME=$work/home; mkdir -p $work/home/proj/deep $work/outside
( cd $work/home/proj && $bin --auto >/dev/null 2>&1 )
[ "$(ls $XDG_STATE_HOME/oculus-agent/sessions | wc -l)" = 1 ] || fail "session not recorded"
out=$($bin --undo 2>&1) || fail "undo failed: $out"
grep -qx "snap-1 proj" $work/restore.log || fail "wrong restore: $(cat $work/restore.log)"
echo "$out" | grep -q "$work/home/proj (before restore)\|$work/home/old.before-restore" || fail "kept name not reported: $out"
echo "$out" | grep -q "anything you changed yourself" || fail "no warning about the person's own changes: $out"
$bin --undo >/dev/null 2>&1 && fail "second undo ran again instead of finding nothing recorded"
( cd $work/home/proj/deep && $bin --auto >/dev/null 2>&1 ); : > $work/restore.log
$bin --undo >/dev/null 2>&1 || fail "undo of a subfolder failed"
grep -qx "snap-1 proj/deep" $work/restore.log || fail "wrong subfolder restore: $(cat $work/restore.log)"
( cd $work/home && $bin --auto >/dev/null 2>&1 ); : > $work/restore.log
# A session that started in the home is not undone by plain --undo: it would put back the person's own work too
out=$($bin --undo 2>&1) && fail "plain undo of a session in the home ran: $out"
echo "$out" | grep -q -- "--undo-home" || fail "no pointer to --undo-home: $out"
[ ! -s $work/restore.log ] || fail "restore ran for the home without --undo-home"
$bin --undo --undo-home >/dev/null 2>&1 || fail "undo of the home failed"
[ "$(sort $work/restore.log | tr '\n' ,)" = "snap-1 docs,snap-1 old," ] || fail "home restore should put back each changed top-level entry: $(cat $work/restore.log)"
# A killed launcher has still recorded its snapshot
( cd $work/home/proj && FAKE_KILL=1 $bin --auto >/dev/null 2>&1 ); : > $work/restore.log
$bin --undo >/dev/null 2>&1 || fail "undo after a killed session failed"
# A folder outside the home has no snapshot, so nothing starts there without asking; with --no-snapshot it does, with nothing to undo
: > $work/strata.log
out=$(cd $work/outside && $bin --auto 2>&1) && fail "auto run outside the home started: $out"
echo "$out" | grep -q "outside your home folder" || fail "wrong refusal outside the home: $out"
echo "$out" | grep -q "ARGS:" && fail "agent ran outside the home"
[ ! -s $work/strata.log ] || fail "snapshot taken outside the home"
( cd $work/outside && $bin --auto --no-snapshot >/dev/null 2>&1 ) || fail "--no-snapshot outside the home refused"
# Two sessions from one snapshot each have a record; undoing the newest says the other shares its snapshot, and keeps the other's record
rm -rf $work/state
( cd $work/home/proj && $bin --auto >/dev/null 2>&1 ); sleep 0.01
( cd $work/home/proj/deep && $bin --auto >/dev/null 2>&1 )
[ "$(ls $XDG_STATE_HOME/oculus-agent/sessions | wc -l)" = 2 ] || fail "two sessions should have two records"
: > $work/restore.log
out=$($bin --undo 2>&1) || fail "undo of the newer session failed: $out"
grep -qx "snap-1 proj/deep" $work/restore.log || fail "undid the wrong session: $(cat $work/restore.log)"
echo "$out" | grep -q "1 other session started from the same snapshot" || fail "shared snapshot not said: $out"
[ "$(ls $XDG_STATE_HOME/oculus-agent/sessions | wc -l)" = 1 ] || fail "the other session's record was lost"
rm -rf $work/state; $bin --undo >/dev/null 2>&1 && fail "undo with nothing recorded succeeded"

# If the snapshot fails, the agent is not started without asking
touch $work/strata-fails
out=$($bin --auto 2>&1) && fail "agent started although the snapshot failed: $out"
echo "$out" | grep -q "ARGS:" && fail "agent ran: $out"
echo "$out" | grep -q "no-snapshot" || fail "no way forward offered: $out"
# From a Cabinet link it starts all the same, asking before it acts
mkdir -p $HOME/Cabinet/snake
out=$(OCULUS_AGENT_CABINET_DIR=$HOME/Cabinet $bin --url "oculus-agent://cabinet?dir=$HOME/Cabinet/snake" 2>&1) || fail "cabinet run after a failed snapshot did not start: $out"
echo "$out" | grep -q "ARGS:Read GAME.md" || fail "cabinet run without a snapshot was not asking: $out"
out=$($bin --auto --no-snapshot 2>&1) || fail "--no-snapshot run failed: $out"
echo "$out" | grep -q "ARGS:--dangerously-skip-permissions" || fail "no-snapshot auto run did not start: $out"
rm $work/strata-fails

# With no Strata to be found, the same: a link starts it asking, --auto refuses. Nothing is offered without a terminal
export OCULUS_AGENT_STRATA_NAME=test.Missing
out=$(OCULUS_AGENT_CABINET_DIR=$HOME/Cabinet $bin --url "oculus-agent://cabinet?dir=$HOME/Cabinet/snake" 2>&1 < /dev/null) || fail "cabinet run without Strata did not start: $out"
echo "$out" | grep -q "ARGS:Read GAME.md" || fail "cabinet run without Strata was not asking: $out"
echo "$out" | grep -q "not installed" || fail "Strata not named: $out"
out=$($bin --auto 2>&1 < /dev/null) && fail "--auto started without Strata: $out"
echo "$out" | grep -q "ARGS:" && fail "agent ran without Strata: $out"
export OCULUS_AGENT_STRATA_NAME=test.Strata

# Codex gets its own flags, as separate arguments (it has no --full-auto)
out=$($bin --agent codex --auto --no-snapshot 2>&1) || fail "codex auto run failed: $out"
echo "$out" | grep -q "ARGS:--sandbox workspace-write --ask-for-approval never" || fail "codex flags wrong: $out"

# An agent with no run-without-asking mode refuses --auto

echo '{"agents":[{"id":"noauto","name":"No Auto","binary":"noauto","mise":"noauto"}]}' > $work/catalog-noauto.json
out=$(OCULUS_AGENT_NOAUTO_BINARY=$work/fakeagent OCULUS_AGENT_CATALOG=$work/catalog-noauto.json $bin --agent noauto --auto 2>&1) && fail "an agent with no run-without-asking mode accepted --auto"
echo "$out" | grep -q "no run-without-asking" || fail "wrong refusal: $out"

# Local models are for the session asked for, set up for the agent in the way that agent takes it, and touch nothing else.
# Without --local the agent is started exactly as before: no endpoint, no extra flags, its own models and sign-in.
out=$($bin --no-snapshot 2>&1) || fail "claude cloud run failed: $out"
echo "$out" | grep -q "CLAUDE_CONFIG_DIR" && fail "Claude's config folder changed for a cloud run: $out"
echo "$out" | grep -q "ENV:" && fail "environment set up for local models without asking: $out"
out=$($bin --agent codex 2>&1) || fail "codex cloud run failed: $out"
echo "$out" | grep -q "ARGS:$" || fail "codex got flags it was not asked for: $out"
echo "$out" | grep -q "ENV:" && fail "environment set up for codex without asking: $out"
# Claude Code: its own address (no /v1), a token, one model; nothing OpenAI-shaped that could change a ChatGPT sign-in
out=$($bin --local 2>&1) || fail "local run failed: $out"
echo "$out" | grep -Eq "ENV:ANTHROPIC_BASE_URL=http://127.0.0.1:[0-9]+$" || fail "no Anthropic endpoint: $out"
echo "$out" | grep -q "ENV:ANTHROPIC_MODEL=fake" || fail "wrong or no model: $out"
echo "$out" | grep -q "ENV:ANTHROPIC_AUTH_TOKEN=local" || fail "no token: $out"
echo "$out" | grep -q "ENV:OPENAI_" && fail "OpenAI variables set for Claude: $out"
# Its own config folder (with no sign-in) so the stored login is never sent to the local address; the person's own is not changed
echo "$out" | grep -Eq "ENV:CLAUDE_CONFIG_DIR=.*/oculus-agent/claude-local" || fail "no separate config folder: $out"
[ -f "$XDG_STATE_HOME/oculus-agent/claude-local/.claude.json" ] || fail "config folder not set up"
[ ! -e $work/home/.claude/.claude.json ] || fail "the person's own Claude folder was changed"
echo "$out" | grep -q '"id":"fake"' || fail "bridge did not reach the model socket: $out"
# Codex: flags for this run only (its own provider list is not edited), the Responses API, a key it reads from a variable
out=$($bin --agent codex --local 2>&1) || fail "codex local run failed: $out"
echo "$out" | grep -Eq 'ARGS:-c model_providers.oculus=\{name="Oculus",base_url="http://127.0.0.1:[0-9]+/v1",wire_api="responses",env_key="OCULUS_LOCAL_KEY"\} -c model_provider="oculus" -c model="fake"' || fail "codex flags wrong: $out"
echo "$out" | grep -q "ENV:OCULUS_LOCAL_KEY=local" || fail "codex key not set: $out"
echo "$out" | grep -q "ENV:OPENAI_API_KEY" && fail "OPENAI_API_KEY set for codex, which would override its own sign-in: $out"
# Qwen Code: forced to its OpenAI mode, because a stored sign-in choice would otherwise win over the environment
out=$(OCULUS_AGENT_QWEN_BINARY=$work/fakeagent $bin --agent qwen --local 2>&1) || fail "qwen local run failed: $out"
echo "$out" | grep -q "ARGS:--auth-type openai" || fail "qwen not forced to its OpenAI mode: $out"
echo "$out" | grep -q "ENV:OPENAI_BASE_URL=http://127.0.0.1:[0-9]*/v1" || fail "qwen endpoint missing: $out"
# --local with --auto: the local flags come first, then the run-without-asking ones
out=$($bin --agent codex --local --auto --no-snapshot 2>&1) || fail "codex local auto failed: $out"
echo "$out" | grep -Eq 'ARGS:-c .* --sandbox workspace-write --ask-for-approval never' || fail "flag order wrong: $out"
# --model picks one of the agent's own models for that run, ahead of everything else on its command line
out=$($bin --model cloud:opus -- hello 2>&1) || fail "cloud model run failed: $out"
echo "$out" | grep -q "ARGS:--model opus hello" || fail "model flag missing: $out"
out=$($bin --agent codex --model cloud:gpt-x 2>&1) || fail "codex model run failed: $out"
echo "$out" | grep -q "ARGS:-m gpt-x" || fail "codex model flag missing: $out"
out=$($bin --model local:fake 2>&1) || fail "local model run failed: $out"
echo "$out" | grep -q "ENV:ANTHROPIC_MODEL=fake" || fail "local model not used: $out"
out=$($bin --model local:absent 2>&1) && fail "a model that is not installed started: $out"
out=$($bin --model 'cloud:--yolo' 2>&1) && fail "a model that is an option was accepted: $out"
# --models says what can be chosen: the aliases when Claude Code gives no list, and this computer's models
out=$($bin --models 2>&1) || fail "--models failed: $out"
python3 - "$out" <<'PY' || fail "wrong models: $out"
import json, sys
a = json.loads(sys.argv[1])
ids = [m["id"] for m in a["models"]]
assert a["choice"] == "" and "cloud:opus" in ids and "local:fake" in ids, a
PY
# An agent that is tied to its vendor's models refuses --local, and with the setting alone would just run its own
out=$($bin --agent agy --local 2>&1) && fail "agy accepted --local: $out"
echo "$out" | grep -q "only talks to Google" || fail "no reason given: $out"
echo "$out" | grep -q "ARGS:" && fail "agy ran with --local"
# A config file written for one run, readable by the person only, gone afterwards
out=$($bin --agent opencode --local 2>&1) || fail "opencode local run failed: $out"
echo "$out" | grep -Eq 'CONFIG:.*"baseURL":"http://127.0.0.1:[0-9]+/v1".*"model":"oculus/fake"' || fail "opencode config wrong: $out"
# OpenCode's background service would not see that config, so it gets one of its own
echo "$out" | grep -q "ARGS:--standalone" || fail "opencode local run shares the service: $out"
# Its screen has no --model, so a cloud model goes in the config too
out=$($bin --agent opencode --model cloud:opencode/big 2>&1) || fail "opencode model run failed: $out"
echo "$out" | grep -q "ARGS:--standalone$" || fail "opencode model args wrong: $out"
echo "$out" | grep -qF 'ENV:OPENCODE_CONFIG_CONTENT={"model":"opencode/big"}' || fail "opencode model not set: $out"
[ -z "$(ls $XDG_RUNTIME_DIR/oculus-agent | grep -- -local.json)" ] || fail "temporary config left behind: $(ls $XDG_RUNTIME_DIR/oculus-agent)"
# No model that can use tools: refused, never quietly sent to a cloud model
cat > $work/models-empty.py <<PY
import socketserver, os
class H(socketserver.StreamRequestHandler):
    def handle(self):
        path = self.rfile.readline().split()[1]
        while self.rfile.readline().strip(): pass
        body = b'{"data":[{"id":"other"}]}' if path != b"/oculus/v1/catalog" else b'{"models":[{"id":"other","kind":"image","tools":false}]}'
        self.wfile.write(b"HTTP/1.1 200 OK\r\nContent-Length: %d\r\nConnection: close\r\n\r\n" % len(body) + body)
PY
mv $XDG_RUNTIME_DIR/oculus-models/api.sock $XDG_RUNTIME_DIR/oculus-models/api.sock.real
python3 - <<PY &
import runpy, sys
sys.argv = ["x"]
exec(open("$work/models-empty.py").read() + '\nsocketserver.UnixStreamServer("$XDG_RUNTIME_DIR/oculus-models/api.sock", H).serve_forever()')
PY
sleep 0.5
out=$($bin --local 2>&1) && fail "local run started with no usable model: $out"
echo "$out" | grep -q "No model that can use tools" || fail "wrong message with no usable model: $out"
echo "$out" | grep -q "ARGS:" && fail "agent ran with no usable model"
kill %3 2>/dev/null; rm -f $XDG_RUNTIME_DIR/oculus-models/api.sock; mv $XDG_RUNTIME_DIR/oculus-models/api.sock.real $XDG_RUNTIME_DIR/oculus-models/api.sock

# The agent list says what is installed, signed in, and able to use the models on this computer
list=$($bin --list --json) || fail "list failed"
echo "$list" | python3 -c '
import json, sys
a = {x["id"]: x for x in json.load(sys.stdin)}
assert sorted(a) == ["agy", "claude", "codex", "copilot", "gemini", "goose", "opencode", "qwen"], sorted(a)
assert a["claude"]["state"] == "signed-in" and a["claude"]["local"] == "yes", a["claude"]
assert a["agy"]["local"] == "no" and a["gemini"]["local"] == "no"
assert a["qwen"]["state"] == "not-installed" and a["qwen"]["local"] == "yes"
assert a["opencode"]["auto"] is True and a["claude"]["auto"] is True and a["goose"]["auto"] is True
' || fail "list wrong: $list"

# Installing with mise, then signing in. mise is a stand-in that records what it was asked and puts the program on the PATH.
mkdir -p $work/bin
cat > $work/fakemise <<MISE
#!/bin/bash
echo "mise \$*" >> $work/mise.log
case "\$1 \$2" in
    "which node") [ -e $work/bin/node ] && echo $work/bin/node; exit \$? ;;
    "which "*) [ -x $work/bin/\$2 ] && echo $work/bin/\$2; exit \$? ;;
    "use --global") tool=\${3%@*}; for b in goose-agent:goose npm:@qwen-code/qwen-code:qwen node:node; do [ "\${b%:*}" = "\$tool" ] && cp $work/fakeagent $work/bin/\${b##*:}; done; exit 0 ;;
esac
exit 1
MISE
chmod +x $work/fakemise
export OCULUS_AGENT_MISE=$work/fakemise PATH=$work/bin:$PATH
out=$($bin --agent goose --yes -- hello 2>&1) || fail "install and run failed: $out"
grep -qx "mise use --global goose-agent@latest" $work/mise.log || fail "goose not installed with mise: $(cat $work/mise.log)"
echo "$out" | grep -q "ARGS:hello" || fail "goose did not start after installing: $out"
# Not asked (no terminal, no --yes): nothing is installed, and the way to do it is said
: > $work/mise.log
out=$($bin --agent qwen < /dev/null 2>&1) && fail "qwen started without being installed: $out"
echo "$out" | grep -q "oculus-agent --install --agent qwen" || fail "no way to install said: $out"
! grep -q 'use --global' $work/mise.log || fail "installed without being asked: $(cat $work/mise.log)"
# For a shell that did not find a command: offered only for an agent we know, and with nothing said when AI is off
out=$(OCULUS_AGENT_AI_ENABLED=0 $bin --offer --agent goose --yes 2>&1); [ $? = 127 ] && [ -z "$out" ] || fail "--offer said something with AI off: $out"
out=$($bin --offer --agent not-an-agent 2>&1); [ $? = 127 ] && [ -z "$out" ] || fail "--offer said something for an unknown command: $out"
rm -f $work/bin/goose; : > $work/mise.log
$bin --path --agent goose >/dev/null 2>&1 && fail "--path found an agent that is not installed"
$bin --offer --agent goose --yes >/dev/null 2>&1 || fail "--offer failed"
grep -qx "mise use --global goose-agent@latest" $work/mise.log || fail "--offer did not install: $(cat $work/mise.log)"
[ "$($bin --path --agent goose)" = "$work/bin/goose" ] || fail "--path wrong: $($bin --path --agent goose)"
# A supervised account: a parent who allowed the agent launcher has not allowed installing one
mkdir -p $work/policy; export OCULUS_AI_POLICY_DIR=$work/policy
printf 'agents\nask\n' > $work/policy/$(id -u)
: > $work/mise.log; rm -f $work/bin/qwen
out=$($bin --agent qwen --yes 2>&1) && fail "installed on a supervised account without a parent's yes: $out"
echo "$out" | grep -q "A parent has to allow installing coding agents" || fail "no reason given: $out"
! grep -q 'use --global' $work/mise.log || fail "mise ran for a supervised account: $(cat $work/mise.log)"
out=$($bin --install --agent qwen --yes 2>&1) && fail "--install worked on a supervised account: $out"
! grep -q 'use --global' $work/mise.log || fail "mise ran for --install on a supervised account"
printf 'agents\nask\nagent-installs\n' > $work/policy/$(id -u)
$bin --install --agent qwen --yes >/dev/null 2>&1 || fail "install failed after a parent allowed it"
grep -q 'use --global' $work/mise.log || fail "nothing installed after a parent allowed it"
unset OCULUS_AI_POLICY_DIR; rm -f $work/bin/qwen $work/bin/node; : > $work/mise.log
# Node first for the agents that run on it
out=$($bin --install --agent qwen --yes 2>&1) || fail "--install failed: $out"
[ "$(grep -n 'use --global' $work/mise.log | sed 's/.*global //' | tr '\n' ' ')" = "node@lts npm:@qwen-code/qwen-code@latest " ] || fail "node not installed first: $(cat $work/mise.log)"
# Installed but not signed in: offered, done on the terminal, and checked before the agent starts
export FAKE_STATE=$work/signed-in
out=$($bin --yes -- hi 2>&1) || fail "sign-in run failed: $out"
echo "$out" | grep -q "LOGIN:auth login" || fail "claude sign-in not run: $out"
echo "$out" | grep -q "ARGS:hi" || fail "claude did not start after signing in: $out"
rm -f $FAKE_STATE
out=$($bin -- hi < /dev/null 2>&1) && fail "agent started without being signed in: $out"
echo "$out" | grep -q "oculus-agent --login --agent claude" || fail "no way to sign in said: $out"
[ "$($bin --status)" = "not-signed-in" ] || fail "status wrong"
touch $FAKE_STATE; [ "$($bin --status)" = "signed-in" ] || fail "status wrong when signed in"
unset FAKE_STATE

# The exit status passes through; unknown and missing agents say so
FAKE_EXIT=3 $bin >/dev/null 2>&1; [ $? = 3 ] || fail "exit status not passed on"
$bin --agent nope >/dev/null 2>&1; [ $? = 2 ] || fail "unknown agent accepted"
OCULUS_AGENT_CODEX_BINARY= PATH=/nonexistent $bin --agent codex 2>&1 | grep -q "not installed" || fail "missing agent not reported"
# Cabinet links: only a folder directly inside the Cabinet directory is accepted, and the agent starts there with a snapshot
export OCULUS_AGENT_CABINET_DIR=$work/home/Cabinet; mkdir -p $work/home/Cabinet/pong $work/outside; ln -s $work/outside $work/home/Cabinet/sneaky
rm -f $work/strata.log
out=$($bin --url "oculus-agent://cabinet?dir=$work/home/Cabinet/pong" 2>&1) || fail "cabinet link failed: $out"
echo "$out" | grep -q "ARGS:--dangerously-skip-permissions Read GAME.md" || fail "cabinet run not automatic with a first message: $out"
grep -q "Before a Claude Code session" $work/strata.log || fail "cabinet run took no snapshot"
out=$($bin --agent opencode --url "oculus-agent://cabinet?dir=$work/home/Cabinet/pong" 2>&1) || fail "opencode cabinet link failed: $out"
echo "$out" | grep -q "ARGS:--auto --prompt Read GAME.md" || fail "opencode first message wrong: $out"
for bad in "$work/outside" "$work/home/Cabinet" "$work/home/Cabinet/sneaky" "$work/home/Cabinet/pong/../../outside" "$work/home/Cabinet/nothing" "relative"; do
    out=$($bin --url "oculus-agent://cabinet?dir=$bad" 2>&1) && fail "accepted $bad: $out"
    echo "$out" | grep -q "ARGS:" && fail "agent ran for $bad"
done
$bin --url "http://cabinet?dir=$work/home/Cabinet/pong" >/dev/null 2>&1 && fail "accepted another scheme"
$bin --url "oculus-agent://evil?dir=$work/home/Cabinet/pong" >/dev/null 2>&1 && fail "accepted another host"

# Ask links: a checkout in the home, and nothing starts without a yes at a terminal
mkdir -p $work/home/checkout/.git
printf '[remote "origin"]\n\turl = https://github.com/octo/repo.git\n' > $work/home/checkout/.git/config
ask="oculus-agent://ask?dir=$work/home/checkout&repo=https%3A%2F%2Fgithub.com%2Focto%2Frepo.git&prompt=Help%20me"
out=$($bin --url "$ask" 2>&1 < /dev/null) && fail "ask link started without a yes: $out"
echo "$out" | grep -q "Help me" || fail "ask link did not show the message: $out"
echo "$out" | grep -q "ARGS:" && fail "agent ran without a yes"
out=$($bin --yes --url "$ask" 2>&1 < /dev/null) && fail "--yes started an ask link: $out"
out=$($bin --auto --url "$ask" 2>&1 < /dev/null) && fail "--auto accepted with an ask link: $out"
echo "$out" | grep -q "not allowed" || fail "--auto refusal not explained: $out"
# At a terminal, a yes starts it with the message and no flags
out=$(python3 -I -c 'import os, pty, sys
pid, fd = pty.fork()
if pid == 0:
    os.execv(sys.argv[1], [sys.argv[1], "--url", sys.argv[2]])
seen = b""
answered = False
while True:
    try:
        piece = os.read(fd, 4096)
    except OSError:
        break
    if not piece:
        break
    seen += piece
    if not answered and b"[y/N]" in seen:
        os.write(fd, b"y\n")
        answered = True
sys.stdout.write(seen.decode(errors="replace"))
sys.exit(os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1]))' "$bin" "$ask") || fail "ask link failed after a yes: $out"
echo "$out" | grep -q "ARGS:Help me" || fail "agent did not get the message, or got flags: $out"
$bin --request /etc/passwd >/dev/null 2>&1 && fail "read a request from elsewhere"

# Usage limits. Every vendor is stood in for: an HTTP server on this computer, and agents that answer as the real ones do.
export XDG_CACHE_HOME=$work/cache XDG_DATA_HOME=$work/data CLAUDE_CONFIG_DIR=$work/claude CODEX_HOME=$work/codex GH_TOKEN=gh-test
unset OPENCODE_API_KEY OPENCODE_GO_API_KEY COPILOT_QUOTA_TOKEN GITHUB_TOKEN CODEX_ACCESS_TOKEN
rm -f $work/bin/goose $work/bin/qwen $work/bin/node
mkdir -p $CLAUDE_CONFIG_DIR $CODEX_HOME $XDG_DATA_HOME/opencode
future=$(( ($(date +%s) + 3600) * 1000 ))
claude_signin() { echo '{"claudeAiOauth":{"accessToken":"claude-token","expiresAt":'$1',"subscriptionType":"max","rateLimitTier":"default_claude_max_20x"}}' > $CLAUDE_CONFIG_DIR/.credentials.json; }
claude_signin $future
echo '{"tokens":{"access_token":"x"}}' > $CODEX_HOME/auth.json
echo '{"opencode-go":{"type":"api","key":"go-key"}}' > $XDG_DATA_HOME/opencode/auth.json

cat > $work/vendors.py <<VENDORS
import http.server, json, os
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self):
        open("$work/http.log", "a").write("%s %s %s\n" % (self.path, self.headers.get("Authorization"), self.headers.get("anthropic-beta")))
        code = 200
        if os.path.exists("$work/http-status"): code = int(open("$work/http-status").read())
        if self.path == "/api/oauth/usage":
            body = {"five_hour": {"utilization": 42, "resets_at": "2099-01-01T10:00:00.5+00:00"}, "seven_day": {"utilization": 0.6, "resets_at": "2099-01-05T00:00:00Z"},
                    "limits": [{"kind": "weekly_scoped", "percent": 10, "resets_at": None, "scope": {"model": {"display_name": "Fable"}}}]}
        elif self.path == "/copilot_internal/user":
            body = {"copilot_plan": "pro", "quota_reset_date_utc": "2099-02-01T00:00:00Z", "quota_snapshots": {"premium_interactions": {"entitlement": 300, "remaining": 225}}}
        else:
            body = {"usage": {"rolling": {"percent": 5, "resetInSec": 600}, "weekly": {"percent": 50}, "monthly": {"percent": 1, "status": "rate-limited"}}}
        data = json.dumps(body).encode() if code == 200 else b""
        self.send_response(code)
        if code == 302: self.send_header("Location", "/elsewhere")
        self.send_header("Content-Length", str(len(data))); self.end_headers(); self.wfile.write(data)
s = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H)
open("$work/port", "w").write(str(s.server_port)); s.serve_forever()
VENDORS
python3 $work/vendors.py &
for i in $(seq 50); do [ -s $work/port ] && break; sleep 0.1; done
[ -s $work/port ] || fail "the stand-in vendors did not start"
export OCULUS_AGENT_USAGE_BASE=http://127.0.0.1:$(cat $work/port)

cat > $work/fakecodex <<'CODEX'
#!/bin/bash
[ "$*" = "-s read-only -a on-request app-server" ] || exit 2
read line; echo '{"method":"note","params":{}}'; echo '{"id":1,"result":{}}'
read line; read line
echo '{"id":2,"result":{"rateLimitsByLimitId":{"codex":{"planType":"plus","primary":{"usedPercent":8,"windowDurationMins":300,"resetsAt":4070000000},"secondary":{"usedPercent":21,"windowDurationMins":10080,"resetsAt":4070500000}}}}}'
CODEX
cat > $work/fakeagy <<'AGY'
#!/bin/bash
[ "$1 $2" = "-p /usage" ] || exit 2
cat <<'JSON'
{"status":"SUCCESS","command":{"data":{"groups":[
 {"displayName":"Gemini Models","buckets":[{"window":"weekly","remainingFraction":0.7,"resetTime":"2099-01-04T00:00:00Z"},{"window":"5h","resetTime":"2099-01-01T00:00:00Z"}]},
 {"displayName":"Claude and GPT models","buckets":[{"window":"5h","remainingFraction":1}]}]}}}
JSON
AGY
chmod +x $work/fakecodex $work/fakeagy
export OCULUS_AGENT_CODEX_BINARY=$work/fakecodex OCULUS_AGENT_AGY_BINARY=$work/fakeagy OCULUS_AGENT_COPILOT_BINARY=$work/fakeagent OCULUS_AGENT_GEMINI_BINARY=$work/fakeagent

check() { echo "$1" | python3 -c '
import json, sys
a = {x["id"]: x for x in json.load(sys.stdin)}
def w(i): return [(l["window"], l["name"], round(l["percent"], 3)) for l in a[i]["limits"]]
'"$2" || fail "$3: $1"; }

out=$($bin --installed --json) || fail "--installed failed"
check "$out" 'assert sorted(a) == ["agy", "claude", "codex", "copilot", "gemini", "opencode"], sorted(a); assert "status" not in a["claude"]' "installed list"
[ ! -e $work/http.log ] || fail "--installed asked a vendor"

usage=$($bin --usage --json) || fail "--usage failed"
check "$usage" '
assert w("claude") == [("5h", "", 0.42), ("week", "", 0.006), ("week", "Fable", 0.1)], w("claude")
assert a["claude"]["plan"] == "Max 20x" and a["claude"]["status"] == "ok"
assert w("codex") == [("5h", "", 0.08), ("week", "", 0.21)] and a["codex"]["plan"] == "Plus", a["codex"]
assert w("agy") == [("5h", "", 1.0), ("week", "", 0.3)], w("agy")
assert w("copilot") == [("month", "", 0.25)], w("copilot")
assert w("opencode") == [("5h", "", 0.05), ("week", "", 0.5), ("month", "", 1.0)], w("opencode")
assert a["gemini"]["status"] == "unsupported" and not a["gemini"]["limits"]
' "usage"
grep -qx "/api/oauth/usage Bearer claude-token oauth-2025-04-20" $work/http.log || fail "claude request wrong: $(cat $work/http.log)"
[ "$(stat -c %a $XDG_CACHE_HOME/oculus-agent/usage.json)" = 600 ] || fail "cache readable by others"
grep -q "claude-token\|go-key\|gh-test" $XDG_CACHE_HOME/oculus-agent/usage.json && fail "a token was kept in the cache"
# Asked again within a minute, nothing is asked of anyone
: > $work/http.log; $bin --usage --json >/dev/null; [ ! -s $work/http.log ] || fail "asked again at once: $(cat $work/http.log)"

# A check that fails keeps the last numbers, marked as old
again() { sed -i 's/"retry_at" *: *[0-9]*/"retry_at":0/g' $XDG_CACHE_HOME/oculus-agent/usage.json; }
echo 429 > $work/http-status; again
check "$($bin --usage --json)" 'assert a["claude"]["status"] == "unavailable" and a["claude"]["stale"] and len(w("claude")) == 3, a["claude"]' "429"
echo 302 > $work/http-status; again; : > $work/http.log
check "$($bin --usage --json)" 'assert a["claude"]["status"] == "unavailable", a["claude"]' "redirect"
grep -q elsewhere $work/http.log && fail "a redirect was followed with the token"
echo 401 > $work/http-status; again
check "$($bin --usage --json)" 'assert a["claude"]["status"] == "signed-out" and not w("claude"), a["claude"]' "401"
rm $work/http-status; again
$bin --usage --json >/dev/null
# The plan's own name wins over the one made from the sign-in
echo '{"oauthAccount":{"planDisplayName":"Ultra"}}' > $CLAUDE_CONFIG_DIR/.claude.json; again
check "$($bin --usage --json)" 'assert a["claude"]["plan"] == "Ultra", a["claude"]' "plan name"
rm $CLAUDE_CONFIG_DIR/.claude.json; again
# An expired sign-in is left for Claude Code to renew, and nothing is sent
claude_signin 1000; before=$(md5sum $CLAUDE_CONFIG_DIR/.credentials.json); again; : > $work/http.log
check "$($bin --usage --json)" 'assert a["claude"]["status"] == "paused" and a["claude"]["stale"] and w("claude"), a["claude"]' "expired"
grep -q oauth/usage $work/http.log && fail "an expired token was sent"
[ "$(md5sum $CLAUDE_CONFIG_DIR/.credentials.json)" = "$before" ] || fail "the credentials were written"
rm $CLAUDE_CONFIG_DIR/.credentials.json $CODEX_HOME/auth.json; again
check "$($bin --usage --json)" 'assert a["claude"]["status"] == "signed-out" and a["codex"]["status"] == "signed-out"' "no sign-in"
echo '{"auth_mode":"apikey","OPENAI_API_KEY":"sk"}' > $CODEX_HOME/auth.json; again
check "$($bin --usage --json)" 'assert a["codex"]["status"] == "unsupported"' "api key"
out=$(OCULUS_AGENT_AI_ENABLED=0 $bin --usage --json 2>&1) && fail "usage read with AI off: $out"

echo OK
