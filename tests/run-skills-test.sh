#!/bin/bash
# The skills an account is given. usage: run-skills-test.sh OCULUS_AGENT_BINARY
bin=$1
work=$(mktemp -d); trap 'rm -rf $work' EXIT
export HOME=$work/home XDG_DATA_HOME=$work/home/.local/share GSETTINGS_BACKEND=memory
export OCULUS_AGENT_SKILLS_DIR=$work/system OCULUS_AI_POLICY_DIR=$work/policy OCULUS_AGENT_AI_ENABLED=1
mkdir -p $HOME $work/system/oculus $work/system/oculus-report $work/system/not-a-skill $work/policy
echo one > $work/system/oculus/SKILL.md
echo topic > $work/system/oculus/apps.md
echo two > $work/system/oculus-report/SKILL.md
printf '#!/bin/sh\n' > $work/system/oculus-report/run; chmod +x $work/system/oculus-report/run
fail() { echo "FAIL: $1"; exit 1; }
sync() { $bin --sync-skills || fail "sync exited $?"; }

# A skill the person made under one of our names stays theirs
mkdir -p $HOME/.claude/skills/oculus-report; echo mine > $HOME/.claude/skills/oculus-report/SKILL.md
sync
for d in .claude .agents; do [ "$(cat $HOME/$d/skills/oculus/SKILL.md)" = one ] || fail "$d has no skill"; done
[ -f $HOME/.claude/skills/oculus/apps.md ] || fail "topic file missing"
[ "$(cat $HOME/.claude/skills/oculus-report/SKILL.md)" = mine ] || fail "replaced the person's skill"
[ -x $HOME/.agents/skills/oculus-report/run ] || fail "lost the executable bit"
[ ! -e $HOME/.agents/skills/not-a-skill ] || fail "linked a folder with no SKILL.md"
case $(readlink $HOME/.claude/skills/oculus) in /*) fail "absolute link" ;; esac
[ ! -e $HOME/.qwen ] || fail "made a folder for an agent that is not there"

# An agent's own folder once it has one, and an updated skill
mkdir $HOME/.qwen; echo newer > $work/system/oculus/SKILL.md
sync; sync
[ "$(cat $HOME/.qwen/skills/oculus/SKILL.md)" = newer ] || fail "not updated"

# The person's links are left alone, ours to a skill that went away are removed
ln -s /nonexistent $HOME/.agents/skills/theirs
rm -r $work/system/oculus-report
sync
[ ! -L $HOME/.agents/skills/oculus-report ] || fail "stale link kept"
[ ! -e $XDG_DATA_HOME/oculus/skills/oculus-report ] || fail "stale copy kept"
[ -L $HOME/.agents/skills/theirs ] || fail "removed the person's link"

gone() {
    [ ! -L $HOME/.claude/skills/oculus ] || fail "$1: link kept"
    [ ! -e $XDG_DATA_HOME/oculus/skills ] || fail "$1: copy kept"
}
OCULUS_AGENT_AI_ENABLED=0 sync; gone "AI off"
sync; [ -L $HOME/.claude/skills/oculus ] || fail "did not come back"
echo ask > $work/policy/$(id -u); sync; gone "family"
echo agents > $work/policy/$(id -u); sync; [ -L $HOME/.claude/skills/oculus ] || fail "parent allowed agents"

# A skills folder that is a link to somewhere else
rm -rf $HOME/.claude/skills; mkdir -p $work/dotfiles; ln -s $work/dotfiles $HOME/.claude/skills
sync; [ "$(cat $HOME/.claude/skills/oculus/SKILL.md)" = newer ] || fail "linked skills folder"

# Every shipped skill has what an agent needs to list it
for f in $(dirname "$(readlink -f "$0")")/../skills/*/SKILL.md; do
    name=$(basename $(dirname $f))
    [ "$(head -1 $f)" = "---" ] || fail "$name: no frontmatter"
    grep -qx "name: $name" $f || fail "$name: name does not match its folder"
    grep -q '^description: ' $f || fail "$name: no description"
done
echo ok
