#!/bin/zsh -f
# Checks agent-home/copilot/skills/ops-handoff/close-old-tab.sh, the handoff's close of the old tab, with
# a stub supacode (it records each call and closes nothing real), a live stand-in pid and a dead one,
# a scratch run folder with made-up status files, a scratch COPILOT_HOME for the hooks file and a
# scratch queue. It never reads the real ~/.copilot or the voice's run/, and opens, closes or types
# into no tab.
#   mac/test/ops-handoff-close.sh
# About 80 s. Prints each check; exits 1 if any failed.
emulate zsh
src=${0:A:h}/../agent-home/copilot/skills/ops-handoff/close-old-tab.sh
T=$(mktemp -d ${TMPDIR:-/tmp}/ops-handoff-close.XXXXXX) || exit 1
T=${T:A}
trap 'kill $PID 2>/dev/null; rm -rf $T' EXIT
export HOME=$T/home COPILOT_HOME=$T/copilot T
export PATH=$T/bin:/usr/bin:/bin
mkdir -p $HOME $COPILOT_HOME $T/bin $T/run

# The installed layout: the script beside ops-coordinator and its personal-home.json.
S=$T/tree/skills/ops-handoff/close-old-tab.sh MAP=$T/tree/skills/ops-coordinator/personal-home.json
mkdir -p ${S:h} ${MAP:h} $T/ai-ops
cp $src $S && chmod +x $S
print -r -- "{\"home\": \"$T/ai-ops\"}" > $MAP

cat > $T/bin/supacode <<'EOF'
#!/bin/zsh -f
print -r -- "$*" >> $T/supacode.log
case $2 in
  list) if [[ $3 == --focused ]]; then [[ -f $T/front-fails ]] && exit 1; cat $T/front
        else [[ -f $T/list-fails ]] && exit 1; cat $T/tabs; fi ;;
  close) [[ -f $T/close-fails ]] || { grep -vix "$6" $T/tabs > $T/tabs.new; mv $T/tabs.new $T/tabs } ;;
esac
EOF
chmod +x $T/bin/supacode

sleep 600 & PID=$!
true & DEAD=$!; wait $DEAD
TAB=AAAA-BBBB WT=wt1 NAME="coo old"
zmx=supa-aaaa-bbbb

pass=0 fail=0
ok() { (( pass++ )); print -r -- "  ok   $1" }
bad() { (( fail++ )); print -r -- "  FAIL $1" }
queue() { print -rl -- '# Work queue' '' '## In Progress' '' \
  '| ID | Title | Repo | Spec | Blocked by | Owner | Added | Note |' \
  '|---|---|---|---|---|---|---|---|' \
  "| PO-1 | x | r | | | $1 | 2026-11-17 | n |" '' '## Done' '' \
  '| ID | Title | Repo | Spec | Blocked by | Owner | Added | Note |' \
  '|---|---|---|---|---|---|---|---|' \
  '| PO-2 | y | r | | | coo old | 2026-11-17 | n |' > $T/QUEUE.md }
# status <status> <seconds ago> [dir]: the hooks' status file for PID, as common.sh writes it.
status() {
  local d=${3:-$T/run}/copilot-sessions; mkdir -p $d
  print -r -- "{\"pid\":$PID,\"sessionId\":\"s\",\"cwd\":\"/x\",\"status\":\"$1\",\"statusUpdatedAt\":$(( ($(date +%s) - $2) * 1000 ))}" > $d/$PID.json
}
activity() { print -r -- "{\"at\":$(( $(date +%s) - ${2:-0} )),\"tabs\":{\"$zmx\":{\"background\":$1}}}" > $T/run/tab-activity.json }
reset() {
  print -l OTHER $TAB > $T/tabs; print OTHER > $T/front
  rm -rf $T/run/*(N) $T/list-fails $T/front-fails $T/close-fails $T/supacode.log
  status idle 100; queue "coo new"
}
export CLOSE_RUN_DIR=$T/run CLOSE_QUEUE=$T/QUEUE.md CLOSE_INTERVAL=1 CLOSE_SETTLE=1 CLOSE_LIMIT=3
check() { # name, expected exit, expected output pattern[, pid]
  local out rc; out=$($S ${4:-$PID} $TAB $WT $NAME 2>&1); rc=$?
  if [[ $rc == $2 && $out == *$3* ]]; then ok $1; else bad "$1: rc=$rc out=$out"; fi
}

print "closing"
reset; check "idle long enough: closed" 0 "closed tab"
grep -q -- "tab close -w wt1 -t $TAB --background" $T/supacode.log && ok "the close uses --background and the tab id" || bad "the close command"
grep -qx OTHER $T/tabs && ok "the other tab left open" || bad "the other tab"
reset; rm $T/run/copilot-sessions/$PID.json; check "the process gone: closed" 0 "closed tab" $DEAD
reset; status busy 100; check "the process gone, a busy file left: closed" 0 "closed tab" $DEAD
reset; print OTHER > $T/tabs; check "the tab already gone" 0 "already closed"
reset; touch $T/close-fails; check "a failed close reported" 1 "still open"

print "waiting on the session"
reset; status busy 100; check "busy waits" 3 "session busy"
reset; status waiting 100; check "at a permission prompt waits" 3 "session waiting"
reset; rm $T/run/copilot-sessions/$PID.json; check "no status file: unknown, waits" 3 "session status unknown"
reset; status idle 0; CLOSE_SETTLE=30 check "idle under the settle time waits" 3 "session idle under 30s"
reset; print -r -- '{"status":"idle"}' > $T/run/copilot-sessions/$PID.json; touch -t 202601010000 $T/run/copilot-sessions/$PID.json
check "no statusUpdatedAt, an old mtime: closed" 0 "closed tab"
reset; print -r -- '{"status":"idle"}' > $T/run/copilot-sessions/$PID.json
CLOSE_SETTLE=30 check "no statusUpdatedAt, a fresh mtime: waits" 3 "session idle under 30s"
reset; print -r -- "{\"pid\":$DEAD,\"status\":\"busy\"}" > $T/run/copilot-sessions/$DEAD.json; check "another pid's busy file ignored" 0 "closed tab"

print "the tab"
reset; print $TAB > $T/front; check "the tab in front waits" 3 "tab in front"
reset; print ${TAB:l} > $T/front; check "in front in lower case waits" 3 "tab in front"
reset; touch $T/front-fails; check "the front unknown waits" 3 "tab in front unknown"
reset; touch $T/list-fails; check "a failed tab list waits, never already closed" 3 "tab list failed"
reset; : > $T/tabs; check "an empty tab list waits, never already closed" 3 "tab list failed"

print "background subagents"
reset; activity 2; check "a fresh count above zero waits" 3 "2 in background"
reset; activity 0; check "a fresh zero is fine" 0 "closed tab"
reset; activity 2 30; check "a stale count ignored" 0 "closed tab"
reset; print -r -- "{\"at\":$(date +%s),\"tabs\":{\"supa-other\":{\"background\":3}}}" > $T/run/tab-activity.json
check "another tab's count ignored" 0 "closed tab"

print "the run folder and the queue"
reset; mkdir -p $T/run/waiting/$zmx; touch $T/run/waiting/$zmx/1.txt; check "an unheard summary waits" 3 "run/waiting"
reset; mkdir -p $T/run/waiting/$zmx; touch $T/run/waiting/$zmx/1.txt; check "the process gone, its summary unheard: waits" 3 "run/waiting" $DEAD
reset; mkdir -p $T/run/pending/$zmx; touch $T/run/pending/$zmx/n.json; check "a pending request waits" 3 "run/pending"
reset; mkdir -p $T/run/waiting/$zmx $T/run/pending/$zmx; check "empty folders are fine" 0 "closed tab"
reset; mkdir -p $T/run/waiting/supa-other; touch $T/run/waiting/supa-other/1.txt; check "another tab's summary ignored" 0 "closed tab"
reset; queue "coo old"; check "an open row owned waits" 3 "owns PO-1"
reset; queue "coo older"; check "a similar Owner ignored" 0 "closed tab"
reset; queue "coo old"; mv $T/QUEUE.md $T/ai-ops/QUEUE.md
CLOSE_QUEUE= check "the queue found from personal-home.json" 3 "owns PO-1"
rm -f $T/ai-ops/QUEUE.md

print "the voice's hooks file"
reset
CLOSE_RUN_DIR= check "no hooks file: not closable, at once" 3 "no voice hooks file"
[[ -z $(grep close $T/supacode.log 2>/dev/null) ]] && ok "and nothing closed" || bad "closed without a hooks file"
mkdir -p $COPILOT_HOME/hooks
print -r -- "{\"version\":1,\"hooks\":{\"sessionStart\":[{\"type\":\"command\",\"bash\":\"'$T/clone/mac/hooks/session-start.sh' sessionStart || true\"}]}}" > $COPILOT_HOME/hooks/voice.json
status busy 100 $T/clone/mac/run
CLOSE_RUN_DIR= check "the run folder read from the hooks file's checkout" 3 "session busy"
status idle 100 $T/clone/mac/run
CLOSE_RUN_DIR= check "and closed once idle there" 0 "closed tab"
rm -rf $COPILOT_HOME/hooks

print "the settle time"
# A short turn between two looks: every look sees idle, but its new statusUpdatedAt restarts the wait.
reset; ( sleep 1; status idle 0 ) &
s=$SECONDS; CLOSE_SETTLE=3 CLOSE_LIMIT=20 CLOSE_INTERVAL=2 check "a short turn between looks restarts the wait" 0 "closed tab"
# Without the restart it closes at about 4 s (looks at 0, 2 and 4); with it, at 6 s or later.
(( SECONDS - s >= 6 )) && ok "closed only after the new idle settled" || bad "closed too early ($(( SECONDS - s )) s)"
wait $!
# The summary appears a second after the status says idle (the detached agentStop hook) and is heard 3 s later.
reset; ( sleep 1; mkdir -p $T/run/waiting/$zmx; touch $T/run/waiting/$zmx/1.txt; sleep 3; rm $T/run/waiting/$zmx/1.txt ) &
s=$SECONDS; CLOSE_SETTLE=2 CLOSE_LIMIT=20 check "a late summary is waited for" 0 "closed tab"
(( SECONDS - s >= 5 )) && ok "closed only after the summary was heard" || bad "closed too early ($(( SECONDS - s )) s)"
wait $!

print "usage"
$S $PID $TAB $WT > /dev/null 2>&1; [[ $? == 2 ]] && ok "three arguments: exit 2" || bad "three arguments"
$S $PID $TAB $WT '' > /dev/null 2>&1; [[ $? == 2 ]] && ok "an empty argument: exit 2" || bad "an empty argument"
$S notapid $TAB $WT $NAME > /dev/null 2>&1; [[ $? == 2 ]] && ok "a pid that isn't a number: exit 2" || bad "a pid that isn't a number"

print "$pass passed, $fail failed"
(( fail == 0 ))
