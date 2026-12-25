#!/bin/bash
# `oculus-agent --ask` against fake agents: the sandbox, the trimmed sign-in, renewal and the exit statuses.
# usage: run-ask-test.sh OCULUS_AGENT_BINARY
bin=$1
for tool in bwrap dbus-daemon gdbus bash; do command -v $tool >/dev/null || { echo "$tool not installed"; exit 77; }; done
bwrap --unshare-all --ro-bind / / --proc /proc --dev /dev --tmpfs /tmp true 2>/dev/null || { echo "user namespaces not available"; exit 77; }
work=$(mktemp -d); trap 'rm -rf $work' EXIT
export HOME=$work/home XDG_RUNTIME_DIR=$work/run GSETTINGS_BACKEND=memory OCULUS_AI_POLICY_DIR=$work/policy
mkdir -p $HOME/.claude $XDG_RUNTIME_DIR $OCULUS_AI_POLICY_DIR; chmod 700 $XDG_RUNTIME_DIR
echo private > $HOME/notes.txt
fail() { echo "FAIL: $1"; exit 1; }
export OCULUS_AGENT_CATALOG=$(dirname "$(readlink -f "$0")")/../data/agents.json

now=$(date +%s)
claude_signin() {  # expiry in seconds from now, access token
    echo "{\"claudeAiOauth\":{\"accessToken\":\"$2\",\"refreshToken\":\"REFRESH-SECRET\",\"expiresAt\":$(( (now + $1) * 1000 ))}}" > $HOME/.claude/.credentials.json
}

cat > $work/claude <<AGENT
#!/bin/bash
# Outside the sandbox this is the run that renews the sign-in
if [ "\$HOME" != /home/agent ]; then
    cat >/dev/null
    [ -e $work/renews ] && echo '{"claudeAiOauth":{"accessToken":"NEW","refreshToken":"REFRESH-SECRET","expiresAt":$(( (now + 3600) * 1000 ))}}' > \$HOME/.claude/.credentials.json
    exit 0
fi
echo "ARGS:\$*"
echo "INPUT:\$(cat)"
echo "SIGNIN:\$(cat \$HOME/.claude/.credentials.json)"
[ -e $work/home/notes.txt ] && echo VISIBLE-HOME
(exec 3<>/dev/tcp/127.0.0.1/1) 2>/dev/null && echo DIRECT-NETWORK
echo "PROXY:\$HTTPS_PROXY"
exit \${FAKE_EXIT:-0}
AGENT
chmod +x $work/claude
export OCULUS_AGENT_CLAUDE_BINARY=$work/claude

ask() { printf '{"system":"SYS","prompt":"the question"}' | $bin --ask --agent ${1:-claude} 2>&1; }

claude_signin 3600 ACCESS
out=$(ask) || fail "ask: $out"
grep -q "INPUT:the question" <<<"$out" || fail "prompt not on standard input: $out"
grep -q -- "--tools  --strict-mcp-config" <<<"$out" || fail "tools not turned off: $out"
grep -q "ACCESS" <<<"$out" || fail "no sign-in: $out"
grep -q "REFRESH-SECRET" <<<"$out" && fail "the refresh token reached the sandbox: $out"
grep -q "VISIBLE-HOME" <<<"$out" && fail "the person's home is visible: $out"
grep -q "PROXY:http://127.0.0.1:" <<<"$out" || fail "no proxy: $out"
[ -z "$(ls $XDG_RUNTIME_DIR)" ] || fail "left behind: $(ls $XDG_RUNTIME_DIR)"

claude_signin -10 STALE; touch $work/renews
out=$(ask) || fail "renewal: $out"
grep -q '"accessToken":"NEW"' <<<"$out" || fail "the renewed sign-in was not used: $out"
rm $work/renews; claude_signin -10 STALE
out=$(ask); [ $? = 3 ] || fail "ran with a sign-in that has run out: $out"

claude_signin 3600 ACCESS
touch $OCULUS_AI_POLICY_DIR/$(id -u)
out=$(ask); [ $? = 3 ] || fail "ran on a supervised account: $out"
rm $OCULUS_AI_POLICY_DIR/$(id -u)
out=$(ask opencode); [ $? = 3 ] || fail "an agent with no way to ask it was run: $out"
out=$(OCULUS_AGENT_AI_ENABLED=0 ask); [ $? = 1 ] || fail "ran with AI off: $out"
$bin --ask-info --agent claude | grep -q '"available":true' || fail "ask-info"

sed -i 's/^exit .*/exit 1/' $work/claude
out=$(ask); [ $? = 4 ] || fail "a failing agent: $out"

# Antigravity: its sign-in comes from a stand-in keyring that holds nothing else
export OCULUS_AGENT_KEYRING_FILE=$work/keyring
echo '{"token":{"access_token":"ACCESS","refresh_token":"REFRESH-SECRET","expiry":"2999-01-01T00:00:00Z"}}' > $work/keyring
cat > $work/agy <<'AGENT'
#!/bin/bash
read -r line
s() { gdbus call --session --dest org.freedesktop.secrets --object-path "$@"; }
found=$(s /org/freedesktop/secrets --method org.freedesktop.Secret.Service.SearchItems "{'service':'gemini','username':'antigravity-unified'}")
other=$(s /org/freedesktop/secrets --method org.freedesktop.Secret.Service.SearchItems "{'service':'other'}")
s /org/freedesktop/secrets --method org.freedesktop.Secret.Service.OpenSession plain "<''>" >/dev/null
secret=$(s /org/freedesktop/secrets/collection/login/1 --method org.freedesktop.Secret.Item.GetSecret /org/freedesktop/secrets/session/1 |
    grep -o '\[byte[^]]*\]' | tail -1 | grep -o '0x..' | while read b; do printf "\\x${b#0x}"; done)
report=$(printf 'found=%s other=%s secret=%s input=%s' "$found" "$other" "$secret" "$line" | tr -d '"\\\n')
echo "{\"event\":\"result\",\"result\":{\"status\":\"SUCCESS\",\"response\":\"$report\"}}"
AGENT
chmod +x $work/agy
export OCULUS_AGENT_AGY_BINARY=$work/agy
out=$(ask agy) || fail "agy: $out"
grep -q "collection/login/1" <<<"$out" || fail "stand-in entry not found: $out"
grep -q "other=(@ao \[\], @ao \[\])" <<<"$out" || fail "another entry was offered: $out"
grep -q "access_token:ACCESS" <<<"$out" || fail "no sign-in from the stand-in: $out"
grep -q "REFRESH-SECRET" <<<"$out" && fail "the refresh token reached the sandbox: $out"
grep -q "the question" <<<"$out" || fail "prompt not passed: $out"
echo PASS
