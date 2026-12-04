#!/bin/zsh -f
# va-update.sh: mac/bin/va-update (specs/archive/mac-updates.md, steps 1 and 2) on scratch repos only. Each case
# builds its own bare "origin" from a small source tree (this checkout's va-update, va-hooks,
# va-agent-home and config.sh, a made-up agent home, and stubs for build, va-stop, va-start,
# va-tts-server, va-visual-server and va-check that log their calls), a clone of it and, for Copilot, a
# scratch COPILOT_HOME given a first install with the real va-agent-home and va-hooks. HOME, COPILOT_HOME
# and git's identity are scratch ones, exported before the first case, so nothing reaches the real
# ~/.copilot or ~/.claude; their state is read first and must be the same at the end. Nothing plays.
#   mac/test/va-update.sh
# About 15 s. Prints each check; exits 1 if any failed.
emulate zsh
setopt extendedglob

repo=${0:A:h:h:h}
REAL=$HOME/.copilot REAL_CLAUDE=$HOME/.claude/settings.json
typeset -A orig=(HOME $HOME XDG_CONFIG_HOME ${XDG_CONFIG_HOME-} LC_ALL ${LC_ALL-})
real_git() {
  ( export HOME=$orig[HOME]; unset GIT_CONFIG_NOSYSTEM XDG_CONFIG_HOME LC_ALL
    [[ -n $orig[XDG_CONFIG_HOME] ]] && export XDG_CONFIG_HOME=$orig[XDG_CONFIG_HOME]
    [[ -n $orig[LC_ALL] ]] && export LC_ALL=$orig[LC_ALL]
    git --no-optional-locks -C $REAL "$@" 2>&1 )
}
real_head= real_status= real_claude=
if [[ -e $REAL/.git ]]; then
  real_head=$(real_git rev-parse HEAD)
  real_status=$(real_git status --porcelain)
fi
[[ -r $REAL_CLAUDE ]] && real_claude=$(shasum $REAL_CLAUDE)

T=$(mktemp -d ${TMPDIR:-/tmp}/va-update.XXXXXX) || exit 1
T=${T:A}
trap 'rm -rf $T' EXIT
mkdir -p $T/home
export HOME=$T/home COPILOT_HOME=$T/none GIT_CONFIG_NOSYSTEM=1 LC_ALL=C \
  GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.invalid GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.invalid
unset XDG_CONFIG_HOME GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_CONFIG_GLOBAL VA_RUN VA_COPILOT_MODEL VA_INSTALLING

pass=0 fail=0
ok()  { print -r -- "  ok   $*"; (( pass += 1 )) }
bad() { print -r -- "  FAIL $*"; (( fail += 1 )) }
check() { [[ $2 == "$3" ]] && ok $1 || bad "$1: got [$2], want [$3]" }
has() { [[ $2 == *"$3"* ]] && ok $1 || bad "$1: [$3] not in [$2]" }
lacks() { [[ $2 != *"$3"* ]] && ok $1 || bad "$1: [$3] found in [$2]" }

TREE=mac/agent-home/copilot
STUBS=(build va-stop va-start va-tts-server va-visual-server va-check)

# new_case <name>: a fresh source, origin and clone in $C, and the stubs' switches in $C/flags.
new_case() {
  C=$T/$1
  mkdir -p $C/src/mac/bin $C/src/$TREE/agents $C/src/$TREE/skills/fd-orchestrator \
    $C/src/$TREE/skills/fd-coordinator $C/src/mac/listener/Sources $C/src/mac/hooks $C/flags
  cp $repo/mac/bin/va-update $repo/mac/bin/va-hooks $repo/mac/bin/va-agent-home $C/src/mac/bin/
  cp $repo/mac/config.sh $C/src/mac/
  cp $repo/$TREE/.gitignore $C/src/$TREE/
  print -r -- "model: gpt-6.1-sol" > $C/src/$TREE/agents/fd-coordinator.agent.md
  print -r -- "orchestrator v1" > $C/src/$TREE/skills/fd-orchestrator/SKILL.md
  print -r -- '{"home":"/work/home"}' > $C/src/$TREE/skills/fd-coordinator/personal-home.json
  print -r -- "// v1" > $C/src/mac/listener/Sources/main.swift
  print -r -- '{"hooks":{}}' > $C/src/mac/hooks/settings.json
  print -r -- "# checks" > $C/src/mac/ACCEPTANCE.md
  print -rl -- "# Settings to review" "" "- **Old entry.** Already installed." > $C/src/mac/SETTINGS.md
  print -r -- "VA_AGENT=copilot" > $C/src/mac/config.local.sh.example
  print -rl -- mac/run/ mac/config.local.sh mac/build/ > $C/src/.gitignore
  local s
  for s in $STUBS; do
    cat > $C/src/mac/bin/$s <<EOF
#!/bin/zsh -f
name=\${0:t}
print -r -- "\$name \$* installing=\${VA_INSTALLING-} tree=\$(git -C \${0:A:h:h:h} rev-parse HEAD)" >> $C/calls.log
[[ -e $C/flags/sleep-\$name ]] && { rm -f $C/flags/sleep-\$name; print started > $C/flags/sleeping; sleep 2 }
[[ -e $C/flags/fail-\$name ]] && { rm -f $C/flags/fail-\$name; exit 1 }
[[ -e $C/flags/always-\$name ]] && exit 1
if [[ \$name == va-check ]]; then
  [[ -n \${VA_INSTALLING-} && \$VA_INSTALLING == \$(git -C \${0:A:h:h:h} rev-parse HEAD) ]] || { print -r -- "STUB-ERROR VA_INSTALLING isn't HEAD" >> $C/calls.log; exit 1 }
fi
exit 0
EOF
    chmod +x $C/src/mac/bin/$s
  done
  git -C $C/src init -q -b main && git -C $C/src add -A && git -C $C/src commit -q -m "base" || exit 1
  git init -q --bare -b main $C/origin.git && git -C $C/src remote add origin $C/origin.git &&
    git -C $C/src push -q -u origin main 2>/dev/null || exit 1
  git clone -q $C/origin.git $C/clone || exit 1
  print -r -- "VA_PULL_ONLY=1" > $C/clone/mac/config.local.sh   # as the example has it
  A=$(git -C $C/clone rev-parse HEAD)
  : > $C/calls.log
}
# copilot_home: a scratch Copilot home with the first install from the clone, as VA-12's install leaves it.
copilot_home() {
  export COPILOT_HOME=$C/ch
  git init -q $C/ch
  $C/clone/mac/bin/va-agent-home copilot --target $C/ch > /dev/null || bad "first install failed"
  INSTALL0=$(git -C $C/ch rev-parse HEAD)   # the install commit, which the first apply records
  mkdir -p $C/ch/hooks && $C/clone/mac/bin/va-hooks copilot > $C/ch/hooks/voice.json
  git -C $C/ch add hooks/voice.json && git -C $C/ch commit -q -m "voice hooks" -- hooks/voice.json
  CH0=$(git -C $C/ch rev-parse HEAD)
}
# push_change: a newer commit on origin: an agent-home file changed and one added, the listener's
# source, the hooks file's maker (a timeout) and a new check.
push_change() {
  print -r -- "orchestrator v2" > $C/src/$TREE/skills/fd-orchestrator/SKILL.md
  mkdir -p $C/src/$TREE/skills/fd-new && print -r -- "new skill" > $C/src/$TREE/skills/fd-new/SKILL.md
  print -r -- "// v2" > $C/src/mac/listener/Sources/main.swift
  sed -i '' 's/print 3600 || print 10/print 3600 || print 11/' $C/src/mac/bin/va-hooks
  print -r -- '- [ ] **C99. A new check.** Do the thing.' >> $C/src/mac/ACCEPTANCE.md
  git -C $C/src add -A && git -C $C/src commit -q -m "${1:-the change}" && git -C $C/src push -q 2>/dev/null
  B=$(git -C $C/src rev-parse HEAD)
}
vu() { (cd /; $C/clone/mac/bin/va-update "$@" > $C/out 2>&1); rc=$? }
ref() { git -C $1 rev-parse -q --verify refs/va/$2 }
head_of() { git -C $1 rev-parse HEAD }
calls() { print -r -- "$(cut -d' ' -f1 $C/calls.log | tr '\n' ' ')" }

print "the lists kept in step with va-agent-home"
# list_of <name> <script>: the array's lines, from its name to its closing paren.
list_of() { awk -v start="^$1=[(]" '$0 ~ start { f = 1 } f { print } f && /[)]/ { exit }' $2 }
check "retired" "$(list_of retired $repo/mac/bin/va-update)" "$(list_of retired $repo/mac/bin/va-agent-home)"
check "kept" "$(list_of kept $repo/mac/bin/va-update)" "$(list_of kept $repo/mac/bin/va-agent-home)"
check "moved" "$(list_of moved $repo/mac/bin/va-update)" "$(list_of moved $repo/mac/bin/va-agent-home)"
check "copied" "$(list_of copied $repo/mac/bin/va-update)" "$(list_of copied $repo/mac/bin/va-agent-home)"
check "leftovers" "$(list_of leftovers $repo/mac/bin/va-update)" "$(list_of leftovers $repo/mac/bin/va-agent-home)"

print "usage"
new_case usage
vu bogus; check "a bad argument: exit 64" $rc 64
vu apply extra; check "two arguments: exit 64" $rc 64

print "no argument: shows, changes nothing"
new_case show; copilot_home; push_change
status_before=$(git -C $C/clone status --porcelain; git -C $C/ch status --porcelain)
vu; out=$(<$C/out)
check "exit" $rc 0
has "names the clone and the home" "$out" "clone $C/clone; Copilot home $C/ch"
has "names the parts" "$out" "the Copilot hooks file, the Copilot agent home"
has "the installed commit from the install commit" "$out" "installed: ${A[1,7]} (the Copilot home's install commit"
has "lists the commit" "$out" "the change"
has "the agent home's files" "$out" "skills/fd-new/SKILL.md"
has "the hooks file" "$out" "rewritten (mac/bin/va-hooks changed)"
has "the new check" "$out" "C99. A new check."
lacks "no settings heading without a new entry" "$out" "Settings to review"
check "HEAD unchanged" "$(head_of $C/clone)" $A
check "no refs written" "$(ref $C/clone installed; ref $C/ch installed)" ""
check "status unchanged" "$(git -C $C/clone status --porcelain; git -C $C/ch status --porcelain)" "$status_before"
check "nothing stopped or built" "$(calls)" ""

print "a new mac/SETTINGS.md entry is listed, the old one isn't"
new_case settings; copilot_home
print -rl -- "# Settings to review" "" "- **New entry.** VA_KOKORO_VOICE: Michael to Bella." \
  "- **Old entry.** Already installed." > $C/src/mac/SETTINGS.md
git -C $C/src commit -q -am "a settings note" && git -C $C/src push -q 2>/dev/null
vu; out=$(<$C/out)
check "exit" $rc 0
has "the heading" "$out" "Settings to review (mac/SETTINGS.md):"$'\n'"  - **New entry.** VA_KOKORO_VOICE: Michael to Bella."
lacks "not the old entry" "$out" "Old entry"
lacks "not the file's heading" "$out" "# Settings to review"
vu apply; out=$(<$C/out)
check "apply: exit" $rc 0
has "apply's report lists it too" "$out" "  - **New entry.** VA_KOKORO_VOICE: Michael to Bella."
vu; lacks "once installed, not listed again" "$(<$C/out)" "Settings to review"

print "the fallback skips a Revert \"Install …\" commit"
new_case revert; copilot_home
git -C $C/ch commit -q --allow-empty -m "Revert \"Install voice-actions agent home (copilot) at 0000000\""
vu; has "still the install commit's rev" "$(<$C/out)" "installed: ${A[1,7]} (the Copilot home's install commit"

print "apply on a Copilot Mac"
new_case apply; copilot_home; push_change
vu apply; out=$(<$C/out)
check "exit" $rc 0
check "the clone is on origin/main" "$(head_of $C/clone)" $B
check "the order" "$(calls)" "va-stop va-tts-server va-visual-server build va-start va-check "
has "va-check had VA_INSTALLING" "$(grep va-check $C/calls.log)" "installing=$B"
check "the changed file installed" "$(<$C/ch/skills/fd-orchestrator/SKILL.md)" "orchestrator v2"
check "the added file installed" "$(<$C/ch/skills/fd-new/SKILL.md)" "new skill"
has "voice.json rewritten" "$(<$C/ch/hooks/voice.json)" '"timeoutSec": 11'
has "voice.json committed" "$(git -C $C/ch log --format=%s -- hooks/voice.json)" "Install voice-actions hooks (copilot) at ${B[1,7]}"
check "the Copilot home is clean" "$(git -C $C/ch status --porcelain)" ""
check "clone installed" "$(ref $C/clone installed)" $B
check "clone previous" "$(ref $C/clone previous)" $A
check "home installed" "$(ref $C/ch installed)" "$(head_of $C/ch)"
check "home previous" "$(ref $C/ch previous)" $INSTALL0
has "says to restart the Copilot sessions" "$out" "restart, by hand: the Copilot sessions"

print "apply again with nothing new"
ch_head=$(head_of $C/ch); : > $C/calls.log
vu apply; check "exit" $rc 0
check "no commit in the Copilot home" "$(head_of $C/ch)" $ch_head
check "previous kept" "$(ref $C/clone previous)" $A
check "home previous kept" "$(ref $C/ch previous)" $INSTALL0
has "no restart" "$(<$C/out)" "no session needs a restart"
vu; has "nothing to update" "$(<$C/out)" "Nothing to update."

print "rollback after a good apply, then again"
: > $C/calls.log
vu rollback; check "exit" $rc 0
check "the clone is back" "$(head_of $C/clone)" $A
check "the changed file is back" "$(<$C/ch/skills/fd-orchestrator/SKILL.md)" "orchestrator v1"
[[ ! -e $C/ch/skills/fd-new ]] && ok "the added file is gone" || bad "skills/fd-new still there"
has "voice.json is back" "$(<$C/ch/hooks/voice.json)" '"timeoutSec": 10'
check "installed moved back" "$(ref $C/clone installed)" $A
check "previous deleted" "$(ref $C/clone previous)" ""
check "home previous deleted" "$(ref $C/ch previous)" ""
check "the Copilot home is clean" "$(git -C $C/ch status --porcelain)" ""
has "rebuilt and started" "$(calls)" "va-stop va-tts-server va-visual-server build va-start va-check"
has "rebuilt from the first commit's tree" "$(grep '^build' $C/calls.log | tail -1)" "tree=$A"
lacks "va-check had VA_INSTALLING set to it" "$(<$C/calls.log)" "STUB-ERROR"
has "va-check got the first commit" "$(grep '^va-check' $C/calls.log | tail -1)" "installing=$A"
vu rollback; check "second rollback: exit" $rc 0
has "nothing more to roll back" "$(<$C/out)" "nothing to roll back"
check "still on the first commit" "$(head_of $C/clone)" $A

print "apply after a rollback"
vu apply; check "exit" $rc 0
check "on origin/main again" "$(head_of $C/clone)" $B
check "installed" "$(ref $C/clone installed)" $B
check "the added file again" "$(cat $C/ch/skills/fd-new/SKILL.md 2>/dev/null)" "new skill"

print "a failing build goes back"
new_case build; copilot_home; push_change
touch $C/flags/fail-build
vu apply; out=$(<$C/out)
check "exit" $rc 1
has "says why" "$out" "the build failed; going back to the last good install"
check "the clone is back" "$(head_of $C/clone)" $A
check "the agent home untouched" "$(<$C/ch/skills/fd-orchestrator/SKILL.md)" "orchestrator v1"
check "the Copilot home's HEAD" "$(head_of $C/ch)" $CH0
check "installed is the recorded last install" "$(ref $C/clone installed)" $A
check "no previous" "$(ref $C/clone previous)" ""
check "rebuilt and started the old tree" "$(calls)" "va-stop va-tts-server va-visual-server build build va-start va-check "

print "a failing agent-home install goes back"
new_case home; copilot_home; push_change
# A later skill whose folder is a file in the way: va-agent-home copies fd-new and fd-orchestrator
# (git ls-files order) before it fails on fd-zz.
mkdir -p $C/src/$TREE/skills/fd-zz && print -r -- "zz" > $C/src/$TREE/skills/fd-zz/SKILL.md
git -C $C/src add -A && git -C $C/src commit -q -m "fd-zz" && git -C $C/src push -q 2>/dev/null
print -r -- "in the way" > $C/ch/skills/fd-zz
vu apply; out=$(<$C/out)
check "exit" $rc 1
has "says why" "$out" "the agent home's install failed"
check "the clone is back" "$(head_of $C/clone)" $A
check "the copied file is back" "$(<$C/ch/skills/fd-orchestrator/SKILL.md)" "orchestrator v1"
[[ ! -e $C/ch/skills/fd-new/SKILL.md ]] && ok "the copied new file is gone" || bad "skills/fd-new/SKILL.md left behind"
has "voice.json is back" "$(<$C/ch/hooks/voice.json)" '"timeoutSec": 10'
check "no change left on the agent home's paths" "$(git -C $C/ch status --porcelain -- agents skills hooks | grep -v '^?? skills/fd-zz$')" ""
check "installed unchanged" "$(ref $C/clone installed)" $A

print "TERM during the build goes back"
new_case term; copilot_home; push_change
touch $C/flags/sleep-build
(cd /; exec $C/clone/mac/bin/va-update apply > $C/out 2>&1) &
pid=$!
repeat 100; do [[ -e $C/flags/sleeping ]] && break; sleep 0.05; done
kill -TERM $pid; wait $pid; rc=$?
check "exit" $rc 1
has "says interrupted" "$(<$C/out)" "interrupted; going back"
check "the clone is back" "$(head_of $C/clone)" $A
check "the agent home untouched" "$(<$C/ch/skills/fd-orchestrator/SKILL.md)" "orchestrator v1"
check "installed unchanged" "$(ref $C/clone installed)" $A
has "started again" "$(calls)" "va-start"

print "a failing va-check leaves the install, then rollback"
new_case check; copilot_home; push_change
touch $C/flags/fail-va-check
vu apply; out=$(<$C/out)
check "exit" $rc 1
has "says so" "$out" "but va-check lists something missing"
check "the new install in place" "$(head_of $C/clone)" $B
check "installed is still the old one" "$(ref $C/clone installed)" $A
check "no previous" "$(ref $C/clone previous)" ""
vu rollback; check "rollback: exit" $rc 0
has "an unfinished apply" "$(<$C/out)" "didn't finish: back to the last good install"
check "back on the old commit" "$(head_of $C/clone)" $A
check "the agent home back" "$(<$C/ch/skills/fd-orchestrator/SKILL.md)" "orchestrator v1"
check "installed unchanged" "$(ref $C/clone installed)" $A
has "the roll-back commit" "$(git -C $C/ch log -3 --format=%s)" "Roll back voice-actions agent home (copilot) to ${A[1,7]}"
vu apply; check "apply after it: exit" $rc 0
check "installed" "$(ref $C/clone installed)" $B

print "a good apply, a no-op apply, then a rollback goes back to the first"
new_case noop; copilot_home; push_change
vu apply; vu apply; vu rollback
check "exit" $rc 0
check "back on the first commit" "$(head_of $C/clone)" $A

print "rollback after a good apply whose va-check then fails still moves the refs"
new_case rbcheck; copilot_home; push_change
vu apply
touch $C/flags/fail-va-check
vu rollback
check "back on the first commit" "$(head_of $C/clone)" $A
check "installed moved back" "$(ref $C/clone installed)" $A
check "previous deleted" "$(ref $C/clone previous)" ""

print "refusals change nothing"
refused() {  # refused <label> <text>: apply exits 1 with the text, nothing stopped, HEAD unchanged
  local h=$(head_of $C/clone)
  vu apply
  check "$1: exit" $rc 1
  has "$1: says why" "$(<$C/out)" "$2"
  check "$1: nothing stopped" "$(calls)" ""
  check "$1: HEAD unchanged" "$(head_of $C/clone)" $h
}
new_case r1; copilot_home; push_change
git -C $C/clone commit -q --allow-empty -m "local"
refused "a local commit" "commits that origin/main doesn't"
new_case r2; copilot_home; push_change
print -r -- "edit" >> $C/clone/mac/ACCEPTANCE.md
refused "a tracked change" "changes to tracked files"
new_case r3; copilot_home; push_change
git -C $C/clone checkout -q -b other
refused "another branch" "not main"
new_case r4; copilot_home; push_change
print -r -- "VA_COPILOT_MODEL=gpt-6.1-terra" >> $C/clone/mac/config.local.sh
refused "VA_COPILOT_MODEL" "VA_COPILOT_MODEL is set"
new_case r5; copilot_home; push_change
print -r -- "hand edit" >> $C/ch/skills/fd-orchestrator/SKILL.md
refused "an uncommitted hand edit" "uncommitted changes in $C/ch"
new_case r6; copilot_home; push_change
print -r -- "hand edit" >> $C/ch/agents/fd-coordinator.agent.md
git -C $C/ch commit -q -m "my fix" -- agents/fd-coordinator.agent.md
refused "a committed hand edit" "my fix"
new_case r7; copilot_home
mkdir -p $C/ch/skills/fd-new && print -r -- "this Mac's own copy" > $C/ch/skills/fd-new/SKILL.md
git -C $C/ch add skills/fd-new/SKILL.md && git -C $C/ch commit -q -m "own skill" -- skills/fd-new/SKILL.md
CH0=$(head_of $C/ch)
push_change
refused "an added path over a different copy" "the update adds skills/fd-new/SKILL.md"
vu; check "the no-argument report exits 1 too" $rc 1

print "this Mac, where fixes are made: refused"
new_case nopull; copilot_home; push_change
: > $C/clone/mac/config.local.sh
refused "apply without VA_PULL_ONLY" "VA_PULL_ONLY isn't 1"
vu rollback; check "rollback without VA_PULL_ONLY: exit" $rc 1
has "rollback says why" "$(<$C/out)" "VA_PULL_ONLY isn't 1"
check "nothing stopped" "$(calls)" ""
check "no refs written" "$(ref $C/clone installed; ref $C/ch installed)" ""
vu; check "the report exits 1 too" $rc 1
# This Mac's state: VA_PULL_ONLY set by mistake, no refs, and main ahead of origin/main.
new_case ahead; copilot_home
for n in 1 2 3; do git -C $C/clone commit -q --allow-empty -m "local $n"; done
h=$(head_of $C/clone)
vu rollback
check "rollback with local commits: exit" $rc 1
has "says why" "$(<$C/out)" "commits that origin/main doesn't"
check "HEAD unchanged" "$(head_of $C/clone)" $h
check "nothing stopped" "$(calls)" ""
check "no refs written" "$(ref $C/clone installed; ref $C/ch installed)" ""
check "the Copilot home untouched" "$(head_of $C/ch)" $CH0

print "a go-back whose rebuild fails prints what's left, not rollback"
new_case gbfail; copilot_home; push_change
vu apply; B1=$B
print -r -- "orchestrator v3" > $C/src/$TREE/skills/fd-orchestrator/SKILL.md
git -C $C/src commit -q -am "third" && git -C $C/src push -q 2>/dev/null
touch $C/flags/always-build
vu apply; out=$(<$C/out)
check "exit" $rc 1
has "the files are back" "$out" "the files are back on ${B1[1,7]}"
has "the commands left" "$out" "$C/clone/mac/bin/va-hooks copilot > $C/ch/hooks/voice.json"
lacks "no rollback advice" "$out" "run mac/bin/va-update rollback"
check "the clone on the good update" "$(head_of $C/clone)" $B1
check "the agent home on it" "$(<$C/ch/skills/fd-orchestrator/SKILL.md)" "orchestrator v2"
check "installed unchanged" "$(ref $C/clone installed)" $B1
check "previous unchanged" "$(ref $C/clone previous)" $A

print "a rollback whose rebuild fails prints what's left"
new_case rbfail; copilot_home; push_change
vu apply
touch $C/flags/always-build
vu rollback; out=$(<$C/out)
check "exit" $rc 1
has "the files are back" "$out" "the files are back on ${A[1,7]}"
lacks "no rollback advice" "$out" "run mac/bin/va-update rollback"
check "the clone on the first commit" "$(head_of $C/clone)" $A
check "installed moved back" "$(ref $C/clone installed)" $A
rm -f $C/flags/always-build
vu rollback; has "then nothing more to roll back" "$(<$C/out)" "nothing to roll back"

print "a rollback whose file step fails is finished by running it again"
new_case rbfiles; copilot_home; push_change
vu apply
chmod a-w $C/ch/skills/fd-orchestrator
vu rollback; out=$(<$C/out)
chmod u+w $C/ch/skills/fd-orchestrator
check "exit" $rc 1
has "says to run it again" "$out" "run mac/bin/va-update rollback again, which goes back to ${A[1,7]}"
check "installed already moved" "$(ref $C/clone installed)" $A
vu rollback; out=$(<$C/out)
check "again: exit" $rc 0
has "finishes going back" "$out" "didn't finish: back to the last good install, ${A[1,7]}"
check "the clone on the first commit" "$(head_of $C/clone)" $A
check "the agent home back" "$(<$C/ch/skills/fd-orchestrator/SKILL.md)" "orchestrator v1"
check "the Copilot home is clean" "$(git -C $C/ch status --porcelain)" ""

print "a rollback keeps the user's own files at paths only a fetched, uninstalled origin/main adds"
new_case keepmine; copilot_home; push_change
vu apply
mkdir -p $C/ch/skills/fd-mine
print -r -- "my own agent" > $C/ch/agents/fd-myagent.agent.md
git -C $C/ch add agents/fd-myagent.agent.md && git -C $C/ch commit -q -m "my agent" -- agents/fd-myagent.agent.md
print -r -- "my own skill" > $C/ch/skills/fd-mine/SKILL.md      # untracked
mkdir -p $C/src/$TREE/skills/fd-mine
print -r -- "the tree's agent" > $C/src/$TREE/agents/fd-myagent.agent.md
print -r -- "the tree's skill" > $C/src/$TREE/skills/fd-mine/SKILL.md
git -C $C/src add -A && git -C $C/src commit -q -m "the tree takes them" && git -C $C/src push -q 2>/dev/null
vu; check "the report fetches and would refuse" $rc 1
vu rollback; out=$(<$C/out)
check "rollback: exit" $rc 0
check "back on the first commit" "$(head_of $C/clone)" $A
check "the committed own file kept" "$(cat $C/ch/agents/fd-myagent.agent.md 2>/dev/null)" "my own agent"
check "the untracked own file kept" "$(cat $C/ch/skills/fd-mine/SKILL.md 2>/dev/null)" "my own skill"
rolled=$(git -C $C/ch log -1 --name-only --format= --grep='^Roll back')
has "the roll-back commit restored the tree's file" "$rolled" "skills/fd-orchestrator/SKILL.md"
lacks "and didn't touch the own files" "$rolled" "fd-my"

print "a go-back whose restore commit fails, then the advised rollback, ends on the good install"
new_case gbcommit; copilot_home; push_change
vu apply; B1=$B
print -r -- "orchestrator v3" > $C/src/$TREE/skills/fd-orchestrator/SKILL.md
git -C $C/src commit -q -am "third" && git -C $C/src push -q 2>/dev/null
# The install commit goes through, the start fails once, and the go-back's own restore commit fails:
# the files are back in the worktree, with no difference to see.
print -rl -- '#!/bin/sh' 'grep -q "^Roll back" "$1" && exit 1' 'exit 0' > $C/ch/.git/hooks/commit-msg; chmod +x $C/ch/.git/hooks/commit-msg
touch $C/flags/fail-va-start
vu apply; out=$(<$C/out)
check "exit" $rc 1
has "says to run rollback" "$out" "run mac/bin/va-update rollback, which goes back to ${B1[1,7]}"
rm -f $C/ch/.git/hooks/commit-msg
vu apply; check "apply refused while a restore is unfinished" $rc 1
has "and says to run rollback" "$(<$C/out)" "run mac/bin/va-update rollback first"
: > $C/calls.log
vu rollback; out=$(<$C/out)
check "rollback: exit" $rc 0
has "finishes the restore" "$out" "finishing a restore to ${B1[1,7]}"
check "on the good install" "$(head_of $C/clone)" $B1
check "installed kept" "$(ref $C/clone installed)" $B1
check "previous kept" "$(ref $C/clone previous)" $A
check "its agent home" "$(<$C/ch/skills/fd-orchestrator/SKILL.md)" "orchestrator v2"
check "the Copilot home is clean" "$(git -C $C/ch status --porcelain)" ""
[[ ! -e $C/clone/mac/run/update-restoring ]] && ok "the marker is gone" || bad "the marker is still there"
has "the voice started" "$(calls)" "va-start"

print "a rollback whose restore commit fails, then rerun, finishes going back"
new_case rbcommit; copilot_home; push_change
vu apply
print -rl -- '#!/bin/sh' 'grep -q "^Roll back" "$1" && exit 1' 'exit 0' > $C/ch/.git/hooks/commit-msg; chmod +x $C/ch/.git/hooks/commit-msg
vu rollback; out=$(<$C/out)
check "exit" $rc 1
has "says to run it again" "$out" "run mac/bin/va-update rollback again, which goes back to ${A[1,7]}"
rm -f $C/ch/.git/hooks/commit-msg
: > $C/calls.log
vu rollback; out=$(<$C/out)
check "again: exit" $rc 0
has "finishes the restore" "$out" "finishing a restore to ${A[1,7]}"
lacks "not nothing to roll back" "$out" "nothing to roll back"
check "on the first commit" "$(head_of $C/clone)" $A
check "the agent home back" "$(<$C/ch/skills/fd-orchestrator/SKILL.md)" "orchestrator v1"
[[ ! -e $C/ch/skills/fd-new/SKILL.md ]] && ok "the newer file gone" || bad "skills/fd-new/SKILL.md still there"
check "the Copilot home is clean" "$(git -C $C/ch status --porcelain)" ""
has "the roll-back commit" "$(git -C $C/ch log -3 --format=%s)" "Roll back voice-actions agent home (copilot) to ${A[1,7]}"
[[ ! -e $C/clone/mac/run/update-restoring ]] && ok "the marker is gone" || bad "the marker is still there"
has "the voice started" "$(calls)" "va-start"

print "the restart advice survives a failing va-check"
new_case advice; copilot_home; push_change
touch $C/flags/fail-va-check
vu apply; check "exit" $rc 1
has "restart advice on the failure" "$(<$C/out)" "now restart, by hand: the Copilot sessions"
vu apply; check "the re-apply: exit" $rc 0
has "restart advice on the re-apply" "$(<$C/out)" "now restart, by hand: the Copilot sessions"

print "a Claude Code Mac"
new_case claude
mkdir -p $HOME/.claude
print -r -- "{\"hooks\":{\"Stop\":[{\"hooks\":[{\"command\":\"$C/clone/mac/hooks/stop.sh\"}]}]}}" > $HOME/.claude/settings.json
export COPILOT_HOME=$C/ch
print -r -- '{"hooks":{"Stop":[]}}' > $C/src/mac/hooks/settings.json
git -C $C/src commit -q -am "claude hooks" && git -C $C/src push -q 2>/dev/null
B=$(head_of $C/src)
vu; out=$(<$C/out)
has "names the Claude hooks" "$out" "installed here: the Claude Code hooks"
has "the clone's commit as the last install" "$out" "no record of the last install; taking the clone's commit"
has "shows the hooks diff" "$out" "The Claude Code hooks changed: update them with /ops-voice setup hooks"
vu apply; out=$(<$C/out)
check "exit" $rc 0
[[ ! -e $C/ch ]] && ok "no Copilot home made" || bad "$C/ch was created"
check "the order" "$(calls)" "va-stop va-tts-server va-visual-server build va-start va-check "
check "installed" "$(ref $C/clone installed)" $B
check "previous" "$(ref $C/clone previous)" $A
has "says to update the Claude hooks with /ops-voice setup hooks" "$out" "the Claude Code sessions, after updating their hooks with /ops-voice setup hooks"
vu rollback; check "rollback: exit" $rc 0
check "back on the first commit" "$(head_of $C/clone)" $A
[[ ! -e $C/ch ]] && ok "still no Copilot home" || bad "$C/ch was created"
rm -f $HOME/.claude/settings.json

print "a rollback refused on an uncommitted change in the Copilot home"
new_case rbdirty; copilot_home; push_change
vu apply
print -r -- "hand edit" >> $C/ch/skills/fd-orchestrator/SKILL.md
: > $C/calls.log
vu rollback
check "exit" $rc 1
has "says why" "$(<$C/out)" "uncommitted changes in $C/ch"
check "nothing stopped" "$(calls)" ""
check "the edit kept" "$(tail -1 $C/ch/skills/fd-orchestrator/SKILL.md)" "hand edit"

print "an update from an install made before the renames, with the Mac's own personal-home.json"
new_case prerename
# The origin's tree before the renames (specs/shared-claude-catalog.md, decision 1b), installed as the
# va-agent-home of the time left it, then the Mac's own routing committed at the old path.
git -C $C/src mv $TREE/skills/fd-coordinator $TREE/skills/fd-coordinate
print -r -- "old qa" > $C/src/$TREE/agents/fd-qa-runner.agent.md
git -C $C/src add -A && git -C $C/src commit -q -m "before the renames" && git -C $C/src push -q 2>/dev/null
git -C $C/clone pull -q 2>/dev/null; A=$(head_of $C/clone)
export COPILOT_HOME=$C/ch
git init -q $C/ch
for f in ${(f)"$(git -C $C/clone ls-files -- $TREE)"}; do
  mkdir -p $C/ch/${${f#$TREE/}:h} && cp $C/clone/$f $C/ch/${f#$TREE/}
done
git -C $C/ch add -A && git -C $C/ch commit -q -m "Install voice-actions agent home (copilot) at ${A[1,7]}"
print -r -- '{"home":"/Users/someone/dev/personal/ai-ops"}' > $C/ch/skills/fd-coordinate/personal-home.json
git -C $C/ch commit -q -am "this Mac's home"
git -C $C/src mv $TREE/skills/fd-coordinate $TREE/skills/fd-coordinator
git -C $C/src mv $TREE/agents/fd-qa-runner.agent.md $TREE/agents/fd-qa.agent.md
git -C $C/src commit -q -m "the renames" && git -C $C/src push -q 2>/dev/null
B=$(head_of $C/src)
vu; out=$(<$C/out)
check "the report: exit" $rc 0
lacks "the own personal-home.json isn't a hand edit" "$out" "this Mac's home"
vu apply; out=$(<$C/out)
check "apply: exit" $rc 0
check "on origin/main" "$(head_of $C/clone)" $B
check "the own personal-home.json moved" "$(cat $C/ch/skills/ops-coordinator/personal-home.json 2>/dev/null)" '{"home":"/Users/someone/dev/personal/ai-ops"}'
[[ ! -e $C/ch/skills/fd-coordinate ]] && ok "the old skill folder gone" || bad "skills/fd-coordinate still there"
[[ ! -e $C/ch/agents/fd-qa-runner.agent.md ]] && ok "the old agent gone" || bad "agents/fd-qa-runner.agent.md still there"
check "the renamed agent installed" "$(cat $C/ch/agents/fd-qa.agent.md 2>/dev/null)" "old qa"
check "the Copilot home is clean" "$(git -C $C/ch status --porcelain)" ""
check "installed" "$(ref $C/clone installed)" $B
# The Mac's own file edited and not committed: it never blocks, and the move-back carries the edit.
EDITED='{"home":"/Users/someone/dev/personal/ai-ops-edited"}'
print -r -- $EDITED > $C/ch/skills/ops-coordinator/personal-home.json
vu rollback; check "rollback, with the own file edited: exit" $rc 0
check "the own personal-home.json back at the old path, with its edit" "$(cat $C/ch/skills/fd-coordinate/personal-home.json 2>/dev/null)" $EDITED
check "the new path no longer tracked" "$(git -C $C/ch ls-files -- skills/ops-coordinator)" ""
[[ ! -e $C/ch/skills/ops-coordinator ]] && ok "the new skill folder gone" || bad "skills/ops-coordinator still there"
check "the rollback commit deletes the new path" "$(git -C $C/ch show --no-renames --name-status --format= HEAD -- skills/ops-coordinator)" \
  $'D\tskills/ops-coordinator/personal-home.json'
check "the Copilot home is clean after it" "$(git -C $C/ch status --porcelain)" ""
vu apply; check "apply again: exit" $rc 0
check "the own personal-home.json at the new path again" "$(cat $C/ch/skills/ops-coordinator/personal-home.json 2>/dev/null)" $EDITED
[[ ! -e $C/ch/skills/fd-coordinate ]] && ok "and the old folder gone again" || bad "skills/fd-coordinate back"

print "the real ~/.copilot and ~/.claude"
if [[ -n $real_head ]]; then
  check "HEAD unchanged" "$(real_git rev-parse HEAD)" "$real_head"
  check "status unchanged" "$(real_git status --porcelain)" "$real_status"
else
  ok "no ~/.copilot git repo here; nothing to compare"
fi
if [[ -n $real_claude ]]; then check "settings.json unchanged" "$(shasum $REAL_CLAUDE)" "$real_claude"
else ok "no ~/.claude/settings.json here"; fi

print "$pass passed, $fail failed"
(( fail == 0 ))
