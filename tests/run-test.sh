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
fail() { echo "FAIL: $1"; exit 1; }

# Fake Strata: records the comment it is asked to snapshot with
cat > $work/strata.py <<PY
import sys
from gi.repository import Gio, GLib
XML = '<node><interface name="com.oculusdesktop.Strata"><method name="CreateSnapshot"><arg type="s" direction="in"/><arg type="s" direction="out"/></method><method name="ListDirectory"><arg type="s" direction="in"/><arg type="s" direction="in"/><arg type="s" direction="out"/></method><method name="Restore"><arg type="s" direction="in"/><arg type="s" direction="in"/><arg type="s" direction="out"/></method></interface></node>'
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
    conn.register_object("/com/oculusdesktop/Strata", Gio.DBusNodeInfo.new_for_xml(XML).interfaces[0], call, None, None)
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
        while self.rfile.readline().strip(): pass
        body = b'{"data":[{"id":"fake"}]}'
        self.wfile.write(b"HTTP/1.1 200 OK\r\nContent-Length: %d\r\nConnection: close\r\n\r\n" % len(body) + body)
socketserver.UnixStreamServer("$XDG_RUNTIME_DIR/oculus-models/api.sock", H).serve_forever()
PY
python3 $work/models.py & sleep 0.5

# Fake agent: prints its arguments and environment, and looks for its session record
cat > $work/fakeagent <<'AGENT'
#!/bin/bash
echo "ARGS:$*"
echo "BASE:$OPENAI_BASE_URL"
[ -n "$FAKE_KILL" ] && kill -9 $PPID
ls "$XDG_RUNTIME_DIR/oculus-agent" | sed 's/^/SESSION:/'
[ -n "$OPENAI_BASE_URL" ] && echo "MODELS:$(curl -s --max-time 5 $OPENAI_BASE_URL/models)"
exit ${FAKE_EXIT:-0}
AGENT
chmod +x $work/fakeagent
export OCULUS_AGENT_CODEX_BINARY=$work/fakeagent OCULUS_AGENT_CLAUDE_BINARY=$work/fakeagent OCULUS_AGENT_OPENCODE_BINARY=$work/fakeagent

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
out=$($bin --auto --no-snapshot 2>&1) || fail "--no-snapshot run failed: $out"
echo "$out" | grep -q "ARGS:--dangerously-skip-permissions" || fail "no-snapshot auto run did not start: $out"
rm $work/strata-fails

# Codex gets its own flags, as separate arguments (it has no --full-auto)
out=$($bin --agent codex --auto --no-snapshot 2>&1) || fail "codex auto run failed: $out"
echo "$out" | grep -q "ARGS:--sandbox workspace-write --ask-for-approval never" || fail "codex flags wrong: $out"

# An agent with no run-without-asking mode refuses --auto
out=$($bin --agent opencode --auto 2>&1) && fail "opencode accepted --auto"
echo "$out" | grep -q "no run-without-asking" || fail "wrong refusal: $out"

# Local models: the agent gets a loopback address that reaches the model socket
out=$($bin --local 2>&1) || fail "local run failed: $out"
echo "$out" | grep -Eq "BASE:http://127.0.0.1:[0-9]+/v1" || fail "no local endpoint: $out"
echo "$out" | grep -q '"id":"fake"' || fail "bridge did not reach the model socket: $out"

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
echo "$out" | grep -q "ARGS:--prompt Read GAME.md" || fail "opencode first message wrong: $out"
for bad in "$work/outside" "$work/home/Cabinet" "$work/home/Cabinet/sneaky" "$work/home/Cabinet/pong/../../outside" "$work/home/Cabinet/nothing" "relative"; do
    out=$($bin --url "oculus-agent://cabinet?dir=$bad" 2>&1) && fail "accepted $bad: $out"
    echo "$out" | grep -q "ARGS:" && fail "agent ran for $bad"
done
$bin --url "http://cabinet?dir=$work/home/Cabinet/pong" >/dev/null 2>&1 && fail "accepted another scheme"
$bin --url "oculus-agent://evil?dir=$work/home/Cabinet/pong" >/dev/null 2>&1 && fail "accepted another host"

echo OK
