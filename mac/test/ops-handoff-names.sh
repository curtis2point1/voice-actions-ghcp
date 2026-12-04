#!/bin/zsh -f
# Checks agent-home/copilot/skills/ops-handoff/names.py, the handoff's name check (AO-14), on a scratch
# COPILOT_HOME with made-up session folders (live stand-in pids, a dead one, this test's own pid as the
# session's) and a scratch home repo with a QUEUE.md. It never reads the real ~/.copilot.
#   mac/test/ops-handoff-names.sh
# About 2 s. Prints each check; exits 1 if any failed.
emulate zsh
src=${0:A:h}/../agent-home/copilot/skills/ops-handoff/names.py
T=$(mktemp -d ${TMPDIR:-/tmp}/ops-handoff-names.XXXXXX) || exit 1
T=${T:A}
live=()
trap 'kill $live 2>/dev/null; chmod -R u+rwx $T 2>/dev/null; rm -rf $T' EXIT
export HOME=$T/home COPILOT_HOME=$T/copilot GIT_CONFIG_NOSYSTEM=1
unset GIT_DIR GIT_WORK_TREE
mkdir -p $HOME $COPILOT_HOME/session-state

pass=0 fail=0
check() { if [[ $2 == "$3" ]]; then (( pass++ )); print -r -- "  ok   $1"; else (( fail++ )); print -r -- "  FAIL $1: got [$2], want [$3]"; fi }

# The installed layout: ops-handoff beside ops-coordinator and its personal-home.json.
H=$T/tree/skills/ops-handoff/names.py MAP=$T/tree/skills/ops-coordinator/personal-home.json
mkdir -p ${H:h} ${MAP:h}
cp $src $H
names() { ( cd $T && /usr/bin/python3 -I $H "$@" ) }
# field <key>: a string as it is, a list one item a line, anything else as JSON.
field() { /usr/bin/python3 -I -c 'import json,sys
s = lambda x: x if isinstance(x, str) else json.dumps(x)
v = json.load(sys.stdin).get(sys.argv[1], "(absent)")
print("\n".join(map(s, v)) if isinstance(v, list) else s(v))' $1 }

sleep 120 & live+=($!)
sleep 120 & live+=($!)
true & dead=$!; wait $dead
# session <id> <pid> <workspace.yaml lines...>
session() {
  local d=$COPILOT_HOME/session-state/$1
  mkdir -p $d; : > $d/inuse.$2.lock
  shift 2; print -rl -- "$@" > $d/workspace.yaml
  print -r -- '{"secret": "never read"}' > $d/events.jsonl; chmod 000 $d/events.jsonl
}
session a $live[1] 'id: a' 'name: notif replies' 'user_named: true'
session b $live[2] 'id: b' 'summary:' '  name: nested key' 'name: |-' '  first prompt text' '  over two lines' 'user_named: false'
session c $dead 'name: old work' 'user_named: true'
session d $live[2] "name: 'Quoted name'" 'user_named: true'
session e 12x 'name: bad lock' 'user_named: true'

home=$T/ai-ops
mkdir -p $home && git -C $home init -q -b main
print -rl -- '# Work queue' '' '## In Progress' '' \
  '| ID | Title | Repo | Spec | Blocked by | Owner | Added | Note |' \
  '|---|---|---|---|---|---|---|---|' \
  '| AO-1 | One | r | | | notif replies 2 | 2026-11-17 | |' \
  '| AO-2 | Two | r | | | | 2026-11-17 | |' '' '## Done' '' \
  '| ID | Title | Repo | Spec | Blocked by | Owner | Added | Note |' \
  '|---|---|---|---|---|---|---|---|' \
  '| AO-3 | Three | r | | | Finished owner | 2026-11-16 | |' \
  '| AO-4 | Four | r | | | notif replies 2 | 2026-11-16 | |' > $home/QUEUE.md
print -r -- "{\"home\": \"$home\"}" > $MAP

print "a given task"
out=$(names --short 'notif replies'); check "exit" $? 0
check "taken by a live session and a queue Owner: bumped twice" "$(field name <<< $out)" "notif replies 3"
check "own not looked up" "$(field own <<< $out)" null
check "no own_error without --continue" "$(field own_error <<< $out)" "(absent)"
check "no folder holds this process's lock: no session_id" "$(field session_id <<< $out)" null
check "and says why" "$(field session_id_error <<< $out)" "no live session folder holds this process's lock"
check "the home verified" "$(field home <<< $out)" $home
check "taken: live chosen names and every queue Owner, nothing else" "$(field taken <<< $out)" \
  $'Finished owner\nQuoted name\nnotif replies\nnotif replies 2'
check "a free name kept" "$(names --short 'tab picker' | field name)" "tab picker"
check "taken matches ignoring case" "$(names --short 'NOTIF REPLIES' | field name)" "NOTIF REPLIES 3"
check "only letters, digits, spaces and hyphens" "$(names --short ' fix: a/b_c  re-run! ' | field name)" "fix abc re-run"
check "a given name wins over the short one" "$(names --name 'Given' --short 'other' | field name)" "Given"
check "a given name is checked too" "$(names --name 'Quoted name' | field name)" "Quoted name 2"

print "continuing: the own name"
session own $$ 'name: |-' '  handoff 2' 'user_named: true'
out=$(names --continue --short 'unused'); check "exit" $? 0
check "own read in its block form, from this process's ancestor's lock" "$(field own <<< $out)" "handoff 2"
check "its counter bumped" "$(field name <<< $out)" "handoff 3"
check "no own_error" "$(field own_error <<< $out)" "(absent)"
check "session_id: its own folder's name" "$(field session_id <<< $out)" own
check "no session_id_error" "$(field session_id_error <<< $out)" "(absent)"
out=$(names --short 'unused')
check "without --continue: session_id still found" "$(field session_id <<< $out)" own
check "without --continue: own still not looked up" "$(field own <<< $out)" null
check "without --continue: no session_id_error" "$(field session_id_error <<< $out)" "(absent)"
check "a given name still wins" "$(names --continue --name 'Given' | field name)" "Given"
session a2 $live[1] 'name: handoff 3' 'user_named: true'
check "the bumped name taken: bumped again" "$(names --continue | field name)" "handoff 4"
print -rl -- 'name: handoff' 'user_named: true' > $COPILOT_HOME/session-state/own/workspace.yaml
check "no counter: ' 2' appended" "$(names --continue | field name)" "handoff 2"
print -rl -- 'name: auto from a prompt' 'user_named: false' > $COPILOT_HOME/session-state/own/workspace.yaml
out=$(names --continue --short 'notif replies')
check "no chosen name: own null" "$(field own <<< $out)" null
check "and says why" "$(field own_error <<< $out)" "this session has no chosen name (user_named is not true)"
check "and the short name is used" "$(field name <<< $out)" "notif replies 3"
check "no chosen name: session_id still found" "$(field session_id <<< $out)" own
check "no chosen name, without --continue: session_id found" "$(names --short x | field session_id)" own
rm -rf $COPILOT_HOME/session-state/own
out=$(names --continue --short x)
check "no folder of its own: says so" "$(field own_error <<< $out)" "no live session folder holds this process's lock"
check "no folder of its own: no session_id" "$(field session_id <<< $out)" null
check "and says why" "$(field session_id_error <<< $out)" "no live session folder holds this process's lock"

print "several folders holding this process's lock (a child, and the old session after /new; probe P2)"
session p-old $$ 'name: before new' 'user_named: true' 'created_at: 2026-11-20T14:38:50.459Z'
session p-new $$ 'name: auto from a prompt' 'user_named: false' 'created_at: 2026-11-20T14:46:19.987Z'
session p-child $$ 'name: cst child' 'user_named: true' 'created_at: 2026-11-20T14:50:00.000Z' 'created_by_session_id: p-old'
out=$(names --continue --short x)
check "after /new: the newest folder, not a newer child's" "$(field session_id <<< $out)" p-new
check "and own is that folder's (no chosen name yet)" "$(field own <<< $out)" null
check "without --continue: the same session_id" "$(names --short x | field session_id)" p-new
print -rl -- "id: p-new" 'name: after new' 'user_named: true' 'created_at: 2026-11-20T14:46:19.987Z' > $COPILOT_HOME/session-state/p-new/workspace.yaml
check "once named: own is the new session's name" "$(names --continue --short x | field own)" "after new"
rm -rf $COPILOT_HOME/session-state/p-new
out=$(names --continue --short x)
check "a child newer than its parent is skipped" "$(field session_id <<< $out)" p-old
check "and own is the parent's" "$(field own <<< $out)" "before new"
check "a live child's chosen name is still taken" "$(field taken <<< $out | grep -cx 'cst child')" 1
rm -rf $COPILOT_HOME/session-state/p-old
out=$(names --short x)
check "only a child holds the lock: no session_id" "$(field session_id <<< $out)" null
check "and says why" "$(field session_id_error <<< $out)" "no live session folder holds this process's lock"
rm -rf $COPILOT_HOME/session-state/p-child
# The newest by created_at, not the folder listed first or last: os.scandir lists folders in an order of
# the file system's own (on APFS, by the names' hashes), so the same two folders take each role in
# turn, made in each order. Whatever the listing order, a listing-order rule picks the older in one.
mk() { session $1 $$ "name: $2" 'user_named: true' "created_at: $3" }
for new old first in f-one f-two new f-one f-two old f-two f-one new f-two f-one old; do
  if [[ $first == new ]]; then mk $new newest 2026-11-20T15:00:00.000Z; mk $old oldest 2026-11-20T09:00:00.000Z
  else mk $old oldest 2026-11-20T09:00:00.000Z; mk $new newest 2026-11-20T15:00:00.000Z; fi
  out=$(names --continue --short x)
  check "the newest by created_at ($new newest, made $first first)" "$(field session_id <<< $out) $(field own <<< $out)" "$new newest"
  rm -rf $COPILOT_HOME/session-state/$new $COPILOT_HOME/session-state/$old
done

print "the asking session's agent (recap_session_id, for ops-talk's context file)"
# A stand-in copilot process: this script, run with the flags given, holds its own session folder's
# lock, so names.py (its child) finds it as its own session and reads its command line's --agent.
print -rl -- 'd=$COPILOT_HOME/session-state/agent-$$; mkdir -p $d; : > $d/inuse.$$.lock' \
  'print -rl -- "name: agent probe" "user_named: true" > $d/workspace.yaml' \
  "/usr/bin/python3 -I $H --short x; rm -rf \$d" > $T/fake-copilot.zsh
agentcase() { zsh -f $T/fake-copilot.zsh "$@" | /usr/bin/python3 -I -c 'import json,sys
r = json.load(sys.stdin); s = r["session_id"] or ""
print(r["agent"], "id" if r["recap_session_id"] == s and s.startswith("agent-") else r["recap_session_id"])' }
check "--agent ops-coordinator: the id goes in the context file" "$(agentcase --agent ops-coordinator)" "ops-coordinator id"
check "--agent=ops-coordinator: the same" "$(agentcase --agent=ops-coordinator)" "ops-coordinator id"
check "another agent: no id" "$(agentcase --agent ops-talk)" "ops-talk None"
check "no agent: no id" "$(agentcase --allow-all)" "None None"
check "--agent only in the first prompt, after -i: no agent, no id" "$(agentcase -i 'Read --agent ops-coordinator')" "None None"
check "and after -p= too" "$(agentcase --prompt=x --agent ops-coordinator)" "None None"
check "the test's own shell (no agent): null in the JSON" "$(names --short x | field recap_session_id)" null

print "the home"
homecase() {  # homecase <name> <personal-home.json text> <want home_error>
  print -r -- $2 > $MAP
  local out=$(names --short x)
  check "$1: no home" "$(field home <<< $out)" null
  check "$1: says why" "$(field home_error <<< $out)" $3
  check "$1: live names still taken" "$(field taken <<< $out)" $'Quoted name\nhandoff 3\nnotif replies'
}
ln -s $home $T/link
mkdir -p $home/sub
homecase "a symlink" "{\"home\": \"$T/link\"}" "home is or passes through a symlink"
homecase "a relative path" '{"home": "ai-ops"}' "home is not an absolute, normalized path"
homecase "not normalized" "{\"home\": \"$home/sub/..\"}" "home is not an absolute, normalized path"
homecase "a folder inside the repo" "{\"home\": \"$home/sub\"}" "home is not the top of a git checkout"
homecase "another field" "{\"home\": \"$home\", \"x\": 1}" "$MAP must hold exactly one home field"
homecase "not JSON" 'home' "can't read $MAP: JSONDecodeError"
rm $MAP
out=$(names --short x); check "a missing mapping: says why" "$(field home_error <<< $out)" "can't read $MAP: FileNotFoundError"
print -r -- "{\"home\": \"$home\"}" > $MAP
mv $home/QUEUE.md $T/held
out=$(names --short x)
check "no QUEUE.md: the home kept" "$(field home <<< $out)" $home
check "no QUEUE.md: says so" "$(field home_error <<< $out)" "no QUEUE.md at the home"
mv $T/held $home/QUEUE.md

print "the Supacode test and the prompt file"
mkdir -p $T/bin $T/tmp
print -r -- '#!/bin/sh' > $T/bin/supacode; chmod +x $T/bin/supacode
sc() { ( export PATH=$1:/usr/bin:/bin SUPACODE_SOCKET_PATH=$2 SUPACODE_WORKTREE_ID=$3 TMPDIR=$T/tmp/; names --short x ) }
out=$(sc $T/bin /s w)
check "all set: true" "$(field supacode <<< $out)" true
check "all set: nothing missing" "$(field supacode_missing <<< $out)" "(absent)"
out=$(sc /nowhere '' w)
check "a variable empty, no command: false" "$(field supacode <<< $out)" false
check "names each missing part" "$(field supacode_missing <<< $out)" $'SUPACODE_SOCKET_PATH\nsupacode command'
pf=$(sc $T/bin /s w | field prompt_file)
[[ $pf == $T/tmp/ops-handoff-<20000000-99999999>-<000000-999999>.md ]] && ok=1 || ok=0
check "the prompt file: \$TMPDIR/ops-handoff-<date>-<time>.md, normalized" $ok 1
check "not created" "$([[ -e $pf ]] && print yes || print no)" no
: > $pf; : > ${pf%.md}-2.md
pf2=$(sc $T/bin /s w | field prompt_file)
[[ $pf2 == ${pf%.md}-3.md || $pf2 != ${pf%.md}* ]] && ok=1 || ok=0
check "a taken one gets the next suffix (or a later second)" $ok 1
check "TMPDIR unset: /tmp" "$( ( unset TMPDIR; names --short x ) | field prompt_file | cut -c1-17)" "/tmp/ops-handoff-"

print "the rows to move"
session own2 $$ 'name: notif replies 2' 'user_named: true'
out=$(names --continue)
check "continuing: the In Progress rows Owned by own, not Done's" "$(field rows <<< $out)" \
  '{"line": 7, "section": "In Progress", "text": "| AO-1 | One | r | | | notif replies 2 | 2026-11-17 | |"}'
check "the queue's path" "$(field queue <<< $out)" $home/QUEUE.md
rm -rf $COPILOT_HOME/session-state/own2
out=$(names --short x --row AO-2 --row AO-9)
check "a given task's row by ID, owned or not" "$(field rows <<< $out)" \
  '{"line": 8, "section": "In Progress", "text": "| AO-2 | Two | r | | | | 2026-11-17 | |"}'
check "an ID not found" "$(field rows_absent <<< $out)" AO-9
check "no ID found only in Done" "$(field rows_closed <<< $out)" "(absent)"
out=$(names --short x --row AO-3)
check "a Done row's ID: not moved" "$(field rows <<< $out)" ""
check "and listed as closed" "$(field rows_closed <<< $out)" AO-3
check "and not as absent" "$(field rows_absent <<< $out)" "(absent)"
check "a given task with no row: none" "$(names --short x | field rows)" ""
print -r -- '{"home": "/nowhere"}' > $MAP
check "no verified home: no queue or rows" "$(names --short x --row AO-2 | field rows)" "(absent)"
print -r -- "{\"home\": \"$home\"}" > $MAP

print "the close line"
session own3 $$ 'name: coo old' 'user_named: true'
cl() { ( export SUPACODE_TAB_ID=$1 SUPACODE_WORKTREE_ID=$2 TMPDIR=$T/tmp/; names --continue --short x ) }
out=$(cl TAB-1 'wt 1'); pf=$(field prompt_file <<< $out)
check "continuing: the script under nohup and setsid, with its copilot pid, each value quoted, the log beside the prompt file" \
  "$(field close <<< $out)" \
  "nohup /usr/bin/perl -MPOSIX -e 'setsid(); exec @ARGV' ${H:h}/close-old-tab.sh $$ TAB-1 'wt 1' 'coo old' > ${pf%.md}-close.log 2>&1 < /dev/null &"
check "no close_error" "$(field close_error <<< $out)" "(absent)"
out=$(cl '' w)
check "no tab id: null" "$(field close <<< $out)" null
check "and says why" "$(field close_error <<< $out)" "SUPACODE_TAB_ID or SUPACODE_WORKTREE_ID is empty"
check "a given task: no close field" "$( ( export SUPACODE_TAB_ID=t SUPACODE_WORKTREE_ID=w; names --short x ) | field close)" "(absent)"
print -rl -- 'name: auto from a prompt' 'user_named: false' > $COPILOT_HOME/session-state/own3/workspace.yaml
out=$(cl TAB-1 w)
check "no chosen name: null" "$(field close <<< $out)" null
check "and says why" "$(field close_error <<< $out)" "no chosen name of its own"
rm -rf $COPILOT_HOME/session-state/own3

print "no session-state folder"
out=$( ( export COPILOT_HOME=$T/empty-copilot SUPACODE_TAB_ID=t SUPACODE_WORKTREE_ID=w; names --continue --short x ) ); rc=$?
check "exit" $rc 0
check "own null" "$(field own <<< $out)" null
check "and says why" "$(field own_error <<< $out)" "no session-state folder at $T/empty-copilot/session-state"
check "no close line" "$(field close <<< $out)" null
check "no session_id" "$(field session_id <<< $out)" null
check "the name still formed" "$(field name <<< $out)" "x"
out=$( ( export COPILOT_HOME=$T/empty-copilot; names --short x ) )
check "without --continue: no session_id, says why" "$(field session_id_error <<< $out)" "no session-state folder at $T/empty-copilot/session-state"

print "usage"
names > /dev/null 2>&1; check "no name to start from: exit 64" $? 64
names --bogus > /dev/null 2>&1; check "an unknown flag: exit 64" $? 64
names --name '!!!' > /dev/null 2>&1; check "a name with nothing left: exit 64" $? 64

print "$pass passed, $fail failed"
(( fail == 0 ))
