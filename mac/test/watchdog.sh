#!/bin/zsh -f
# watchdog.sh: bin/va-watchdog, the Copilot stall watchdog (specs/archive/copilot-stall-watchdog.md, step 2),
# on a copy of mac/ in a temporary folder with its own run/, a scratch Copilot session-state whose
# lock files name live stand-in processes, stub zmx (the tabs), osascript (the notification) and, in
# the copy, va-speak and va-cue (each call recorded, nothing played). Its pure part is
# mac/watchdog/test_stall.py's. Checks, with a 2 s threshold:
#   - a typed tab (no voice mark, the voice switch off) gets the spoken line through the speech queue
#     and the notification, once, and its reply logs replied;
#   - a subagent's stall under its parent's open task tool is said with the agent's name;
#   - an agent running a tool, a dead process's session and a session with no Supacode tab say nothing;
#   - an Esc's turn_end and abort log interrupted;
#   - nothing is a tone; a second watchdog exits at once; the log holds only its fields;
#   - --durations; and a stop removes the pid file.
# Then the recovery (specs/archive/copilot-stall-recovery.md), on a second scratch run/ and session-state, at
# 4 s outstanding and 2 s frozen, with stub zmx answering history (a made-up screen per session from
# mac/watchdog/fixtures/screens/), list --short and send (recorded, never typed: on a session's second
# Esc it appends the made-up interrupt to its events.jsonl, or moves the front tab), and stub
# supacode (the front tab from a file):
#   - nothing typed during a take, nor with the front tab unreadable, nor into the front tab;
#   - two Escs, the mark, "continue" and Return; a typed tab gets no mark;
#   - a moving counter, a subagent, a waiting request (va-send's rule or the status file) get no keys;
#   - an unreadable counter, a draft, a queued prompt, no interrupt, the tab coming to the front:
#     their outcomes; every outcome notified and spoken;
#   - a second stall within 10 minutes is "stalled again", with no keys; the near misses;
#   - the log's fields, no screen text, and --recoveries.
# Every process here is stopped by pid; the live mac/run/ and ~/.copilot are never touched, and the
# real zmx is never run (the stubs come first on PATH, and the watchdog types from Python). About 40 s.
# Prints each check; exits 1 if any failed.
emulate zsh
setopt extendedglob
zmodload zsh/datetime

mac=${0:A:h:h}
T=$(mktemp -d ${TMPDIR:-/tmp}/va-watchdog.XXXXXX) || exit 1
T=${T:A}
M=$T/repo/mac R=$T/repo/mac/run S=$T/state
typeset -a started
cleanup() {
  local pid
  [[ -r $R/watchdog.pid ]] && pid=$(<$R/watchdog.pid) && started+=($pid)
  kill $started 2>/dev/null
  rm -rf $T
}
trap cleanup EXIT
mkdir -p $M/visual $M/watchdog $R $S $T/stubs
cp -R $mac/config.sh $mac/bin $M/
cp $mac/visual/server.py $mac/visual/status.py $M/visual/
cp $mac/watchdog/stall.py $mac/watchdog/recover.py $M/watchdog/
unset VA_RUN VA_AGENT ZMX_SESSION CLAUDE_JOB_DIR VA_WATCHDOG_STALL_S VA_WATCHDOG_POLL_S VA_QUEUE_PERMISSION_CAP_S \
  VA_WATCHDOG_RECOVER_S VA_WATCHDOG_FROZEN_S SUPACODE_TAB_ID SUPACODE_WORKTREE_ID
# The first part is version 1's: recovery is kept out of it by an outstanding time it never reaches.
export VA_RUN=$R VA_COPILOT_STATE=$S VA_WATCHDOG_STALL_S=2 VA_WATCHDOG_POLL_S=0.3 VA_WATCHDOG_RECOVER_S=9999
export PATH=$T/stubs:${commands[jq]:h}:/usr/bin:/bin:/usr/sbin:/sbin

where=$(/bin/zsh -fc "source $M/config.sh; print -r -- \$VA_MAC \$VA_RUN")
[[ $where == "$M $R" ]] || { print "the copy's config points elsewhere: $where"; exit 1 }

# The stubs: zmx lists $T/zmx-list (names alone with --short), serves $T/screens/<session> as its
# history, and records each send in $T/sent (an Esc as ESC, a Return as CR, with the voice mark's
# text at the Return in $T/marks); on a session's second Esc it appends $T/react/<session>.lines to
# the file $T/react/<session>.file names, and copies $T/react/<session>.front to $T/front. Every
# call is logged in $T/zmx-calls. supacode answers tab list -f from $T/front. osascript records its
# last two arguments (the text, the title); the copy's va-speak records what it would say; va-cue
# records any tone.
print -r -- "#!/bin/zsh -f
print -r -- \"\$*\" >> $T/zmx-calls
case \$1 in
  list) if [[ \${2-} == --short ]]; then sed -n 's/.*name=\\([^ ]*\\).*/\\1/p' $T/zmx-list 2>/dev/null
        else cat $T/zmx-list 2>/dev/null; fi ;;
  history)
    if [[ -r $T/moving/\$2 ]]; then   # a counter that has grown at every read
      n=\$(( \$(<$T/moving/\$2) + 1 )); print \$n > $T/moving/\$2
      sed \"s/1\\.1 KiB/\$n B/\" $mac/watchdog/fixtures/screens/working-kib.vt
    else cat $T/screens/\$2 2>/dev/null; fi ;;
  send)
    s=\$2
    case \$3 in \$'\\e') word=ESC ;; \$'\\r') word=CR ;; *) word=\$3 ;; esac
    print -r -- \"\$s \$word\" >> $T/sent
    [[ \$word == CR ]] && print -r -- \"\$s \$(cat \$VA_RUN/voice/\$s 2>/dev/null)\" >> $T/marks
    if [[ \$word == ESC ]] && (( \$(grep -c \"^\$s ESC\\\$\" $T/sent) == 2 )); then
      [[ -r $T/react/\$s.lines ]] && cat $T/react/\$s.lines >> \$(<$T/react/\$s.file)
      [[ -r $T/react/\$s.front ]] && cp $T/react/\$s.front $T/front
    fi ;;
esac
exit 0" > $T/stubs/zmx
print -r -- "#!/bin/zsh -f
[[ \"\$*\" == 'tab list -f' ]] && cat $T/front 2>/dev/null
exit 0" > $T/stubs/supacode
print -r -- "#!/bin/zsh -f
print -r -- \"\${@[-2]} | \${@[-1]}\" >> $T/notified" > $T/stubs/osascript
print -r -- "#!/bin/zsh -f
print -r -- \"\$1: \$2\" >> $T/spoken" > $M/bin/va-speak
print -r -- "#!/bin/zsh -f
print -r -- \"\$*\" >> $T/toned" > $M/bin/va-cue
chmod +x $T/stubs/* $M/bin/va-speak $M/bin/va-cue
# The real zmx (it types into live tabs), supacode and osascript must never be reached.
for tool in zmx supacode osascript; do
  [[ $(whence -p $tool) == $T/stubs/$tool ]] || { print "unsafe: $tool is $(whence -p $tool), not the stub"; exit 1 }
done

pass=0 fail=0
check() {  # check <what> <value> <expected>
  if [[ $2 == "$3" ]]; then print -r -- "  ok   $1"; (( pass += 1 ))
  else print -r -- "  FAIL $1: got '$2', expected '$3'"; (( fail += 1 )); fi
}
wait_for() {  # wait_for <tenths> <command...>
  local i
  for i in {1..$1}; do "$@[2,-1]" && return 0; sleep 0.1; done
  return 1
}
now() {  # this moment in Copilot's form, to the millisecond
  local t=$EPOCHREALTIME
  print -r -- "$(TZ=UTC strftime '%Y-%m-%dT%H:%M:%S' ${t%.*}).${${t#*.}[1,3]}Z"
}
n=0
ev() {  # ev <session> <type> [<agentId>] [<data json>]: append one event, stamped now
  (( n += 1 ))
  jq -nc --arg type $2 --arg id e$n --arg at "$(now)" --arg agent "${3-}" --argjson data "${4:-{\}}" \
    '{type: $type, id: $id, timestamp: $at, data: ($data + {content: "placeholder"})} + (if $agent == "" then {} else {agentId: $agent} end)' \
    >> $S/$1/events.jsonl
}
session() {  # session <id> <name> <tab or ""> [dead]: a session folder, its stand-in process and lock
  local pid
  mkdir -p $S/$1
  perl -e 'sleep 120' & pid=$!; started+=($pid)
  if [[ ${4-} == dead ]]; then kill $pid; wait $pid 2>/dev/null; fi
  : > $S/$1/inuse.$pid.lock
  print -r -- "name: $2" > $S/$1/workspace.yaml
  [[ -n $3 ]] && print -r -- "  name=$3 pid=$pid clients=1" >> $T/zmx-list
}

# The sessions.
session alpha Alpha supa-aaa       # the main agent stalls; then its reply comes
ev alpha assistant.turn_start
session bravo Bravo supa-bbb       # a subagent stalls under its parent's task tool
ev bravo assistant.turn_start; ev bravo session.usage_record
ev bravo tool.execution_start "" '{"toolCallId":"task1","toolName":"task"}'
ev bravo subagent.started sub1 '{"toolCallId":"task1","agentName":"ops-generalist","executionMode":"sync"}'
ev bravo assistant.turn_start sub1
session charlie Charlie supa-ccc   # a long tool, never a stall
ev charlie assistant.turn_start; ev charlie session.usage_record
ev charlie tool.execution_start "" '{"toolCallId":"bash1","toolName":"bash"}'
session delta Delta supa-ddd dead  # its process has gone
ev delta assistant.turn_start
session echo Echo ""               # no Supacode tab
ev echo assistant.turn_start
session foxtrot Foxtrot supa-fff   # stalls; then Esc
ev foxtrot assistant.turn_start
session golf Golf supa-ggg         # a subagent whose subagent.started isn't in the log read: no name
ev golf assistant.turn_start; ev golf session.usage_record
ev golf tool.execution_start "" '{"toolCallId":"task9","toolName":"task"}'
ev golf assistant.turn_start sub9

print "the watchdog warns the stalled tabs"
perl -MPOSIX -e 'setsid(); exec @ARGV' /usr/bin/python3 -I $M/bin/va-watchdog >> $R/watchdog.out 2>&1 < /dev/null &
started+=($!)
wait_for 30 test -s $R/watchdog.pid; check "it wrote its pid" $? 0
said() { [[ -r $T/spoken ]] && (( $(wc -l < $T/spoken) >= 4 )) }
wait_for 80 said; check "four lines said" $? 0
check "the main agent's stall" "$(grep -c '^short: Alpha looks stuck: no reply from Copilot for 2 seconds\.$' $T/spoken)" 1
check "the subagent's, by name" "$(grep -c "^short: Bravo's ops-generalist looks stuck: no reply from Copilot for 2 seconds\.\$" $T/spoken)" 1
check "a nameless subagent's, as a worker" "$(grep -c '^short: A worker in Golf looks stuck: no reply from Copilot for 2 seconds\.$' $T/spoken)" 1
check "Esc's tab" "$(grep -c '^short: Foxtrot looks stuck' $T/spoken)" 1
check "the notifications" "$(sort $T/notified 2>/dev/null)" "A worker in Golf looks stuck: no reply from Copilot for 2 seconds. | Copilot
Alpha looks stuck: no reply from Copilot for 2 seconds. | Copilot
Bravo's ops-generalist looks stuck: no reply from Copilot for 2 seconds. | Copilot
Foxtrot looks stuck: no reply from Copilot for 2 seconds. | Copilot"
check "through the queue, item stall" "$(jq -r 'select(.kind == "queue" and .item == "stall" and .result == "spoke") | .session' $R/speak.log | sort | tr '\n' ' ')" "supa-aaa supa-bbb supa-fff supa-ggg "
check "no tone" "$(cat $T/toned 2>/dev/null)" ""
check "the warned lines" "$(jq -r 'select(.action == "warned") | "\(.tab) \(.agent) \(.session)"' $R/watchdog.log | sort | tr '\n' ' ')" \
  "Alpha main alpha Bravo ops-generalist bravo Foxtrot main foxtrot Golf subagent golf "

print "once per stall"
sleep 1.5
check "nothing more said" "$(wc -l < $T/spoken | tr -d ' ')" 4
check "nothing more shown" "$(wc -l < $T/notified | tr -d ' ')" 4
# A session left out of one listing (its tab gone a moment), a listing that failed (zmx gave
# nothing), and its events.jsonl replaced (a new inode): each read again from scratch, never a
# second warning for the same stall.
grep -v supa-aaa $T/zmx-list > $T/zmx-list.some; mv $T/zmx-list $T/zmx-list.all; mv $T/zmx-list.some $T/zmx-list
sleep 1; cp $T/zmx-list.all $T/zmx-list
sleep 1; mv $T/zmx-list $T/zmx-list.all
sleep 1; mv $T/zmx-list.all $T/zmx-list
cp $S/bravo/events.jsonl $S/bravo/events.new; mv $S/bravo/events.new $S/bravo/events.jsonl
sleep 1.5
check "after a gap, a failed listing and a new inode: nothing more said" "$(wc -l < $T/spoken | tr -d ' ')" 4
check "nor shown" "$(wc -l < $T/notified | tr -d ' ')" 4
check "nor logged" "$(jq -r 'select(.action == "warned") | .action' $R/watchdog.log | wc -l | tr -d ' ')" 4

print "the reply, and Esc"
ev alpha session.usage_record; ev alpha assistant.message; ev alpha assistant.turn_end
ev foxtrot assistant.turn_end; ev foxtrot abort
ended() { (( $(jq -r 'select(.action == "replied" or .action == "interrupted") | .action' $R/watchdog.log | wc -l) >= 2 )) }
wait_for 30 ended; check "both ends logged" $? 0
check "Alpha replied" "$(jq -r 'select(.tab == "Alpha" and .action != "warned") | .action' $R/watchdog.log)" replied
check "Foxtrot interrupted" "$(jq -r 'select(.tab == "Foxtrot" and .action != "warned") | .action' $R/watchdog.log)" interrupted
check "its outstanding time" "$(jq -r 'select(.tab == "Alpha" and .action == "replied") | .outstanding_s >= 2' $R/watchdog.log)" true

print "a second watchdog"
t0=$EPOCHREALTIME
/usr/bin/python3 -I $M/bin/va-watchdog; check "exits 0" $? 0
check "at once" "$(( EPOCHREALTIME - t0 < 2 ))" 1
check "one start logged" "$(jq -r 'select(.action == "start") | .action' $R/watchdog.log | wc -l | tr -d ' ')" 1

print "the log holds only its fields"
check "no other field" "$(jq -c 'keys - ["day", "at", "action", "session", "tab", "agent", "outstanding_s"] | length' $R/watchdog.log | sort -u)" 0
check "no recovery in version 1's part" "$(cat $T/sent 2>/dev/null)" ""
check "no placeholder text" "$(grep -c placeholder $R/watchdog.log)" 0
check "no error line" "$(jq -r 'select(.action | startswith("error")) | .action' $R/watchdog.log)" ""

print -- "--durations"
check "Alpha's, Bravo's, Charlie's and Golf's calls" "$(/usr/bin/python3 -I $M/bin/va-watchdog --durations | cut -d' ' -f1-2)" "calls 4"

print "a stop"
pid=$(<$R/watchdog.pid)
kill $pid
wait_for 30 test ! -e $R/watchdog.pid; check "the pid file removed" $? 0
check "a stop logged" "$(jq -r 'select(.action == "stop") | .action' $R/watchdog.log)" stop

# The recovery: a second scratch run/ and session-state, with nothing said or shown yet.
R=$T/run2 S=$T/state2
mkdir -p $R/voice $R/copilot-sessions $S $T/screens $T/react
: > $T/zmx-list; rm -f $T/spoken $T/notified $T/sent $T/marks
export VA_RUN=$R VA_COPILOT_STATE=$S VA_WATCHDOG_STALL_S=3 VA_WATCHDOG_RECOVER_S=4 VA_WATCHDOG_FROZEN_S=2
screens=$mac/watchdog/fixtures/screens
show() { cp $screens/$2.vt $T/screens/$1 }   # show <zmx session> <fixture>: that tab's screen now
react() {  # react <session id> <zmx session> <event type>...: appended at the zmx session's second Esc
  local kind
  print -r -- $S/$1/events.jsonl > $T/react/$2.file
  for kind in $@[3,-1]; do
    (( n += 1 ))
    jq -nc --arg type $kind --arg id e$n --arg at "$(now)" \
      '{type: $type, id: $id, timestamp: $at, data: {content: "placeholder"}}' >> $T/react/$2.lines
  done
}
INTERRUPT=(assistant.turn_end abort session.usage_checkpoint)
sent() { grep "^$1 " $T/sent 2>/dev/null | cut -d' ' -f2- | tr '\n' ' ' }
logged() {  # logged <tab> <action>: "reason keys continued" of each such line
  jq -r --arg tab $1 --arg action $2 'select(.tab == $tab and .action == $action) |
    "\(.reason) \(.keys) \(.continued)"' $R/watchdog.log 2>/dev/null
}

session r01 Rec supa-r01; show supa-r01 working-zero; react r01 supa-r01 $INTERRUPT
: > $R/voice/supa-r01                                   # a voice tab
session r02 Typed supa-r02; show supa-r02 working-kib; react r02 supa-r02 $INTERRUPT
session r03 Moving supa-r03; show supa-r03 working-kib  # its counter keeps moving
session r04 Blind supa-r04; show supa-r04 unfamiliar     # its counter can't be read
session r05 Front supa-r05; show supa-r05 working-zero; react r05 supa-r05 $INTERRUPT
session r07 Draft supa-r07; show supa-r07 working-draft; react r07 supa-r07 $INTERRUPT
session r08 Queued supa-r08; show supa-r08 working-zero; react r08 supa-r08 $INTERRUPT user.message assistant.turn_start
session r09 Deaf supa-r09; show supa-r09 working-zero    # the interrupt never shows
session r10 Asking supa-r10; show supa-r10 working-zero; react r10 supa-r10 $INTERRUPT
session r11 Status supa-r11; show supa-r11 working-zero; react r11 supa-r11 $INTERRUPT
session r12 Worker supa-r12; show supa-r12 working-zero  # a subagent's stall
for s in r01 r02 r03 r04 r05 r07 r08 r09 r10 r11; do ev $s assistant.turn_start; done
ev r12 assistant.turn_start; ev r12 session.usage_record
ev r12 tool.execution_start "" '{"toolCallId":"task1","toolName":"task"}'
ev r12 subagent.started sub1 '{"toolCallId":"task1","agentName":"ops-generalist","executionMode":"sync"}'
ev r12 assistant.turn_start sub1
# A permission request waiting in Asking (va-send's rule: a live hook's pid, under an hour old), and
# Status's own status file saying waiting.
perl -e 'sleep 120' & started+=($!)
mkdir -p $R/pending/supa-r10
print -r -- "{\"pid\": $!, \"at\": $EPOCHREALTIME}" > $R/pending/supa-r10/x.json
locks=($S/r11/inuse.*.lock(N)); lockpid=${${locks[1]:t}//[^0-9]/}
print -r -- "{\"pid\": $lockpid, \"sessionId\": \"r11\", \"cwd\": \"/tmp\", \"status\": \"waiting\"}" > $R/copilot-sessions/$lockpid.json
mkdir -p $T/moving; print 0 > $T/moving/supa-r03          # Moving's counter grows, as a streaming reply's does
# A take: run/recording naming a running listener, as the speech queue counts it (a stand-in whose
# command line names build/release/va-listen); and another tab in front.
mkdir -p $T/fake/build/release
print -r -- '#!/bin/zsh -f
while :; do sleep 1; done' > $T/fake/build/release/va-listen; chmod +x $T/fake/build/release/va-listen
$T/fake/build/release/va-listen & listener=$!; started+=($listener)
print -r -- "{\"pid\": $listener, \"button\": \"A\", \"at\": $EPOCHREALTIME}" > $R/recording
print ZZZ > $T/front

print "recovery: nothing during a take"
perl -MPOSIX -e 'setsid(); exec @ARGV' /usr/bin/python3 -I $M/bin/va-watchdog >> $R/watchdog.out 2>&1 < /dev/null &
started+=($!)
blind() { [[ -n $(logged Blind recover-failed) ]] }
wait_for 80 blind; check "an unreadable counter, in its time" $? 0
sleep 1.5
check "nothing typed during a take" "$(cat $T/sent 2>/dev/null)" ""
check "Blind: warning only" "$(logged Blind recover-failed)" "counter-unreadable false false"
check "Blind: notified" "$(grep -c '^Blind looks stuck, but nothing was typed: its screen couldn'"'"'t be read\. | Copilot$' $T/notified)" 1

print "recovery: nor with the front tab unreadable"
# The take ends, its listener gone and its marker left behind (a crash): a stale marker blocks nothing.
: > $T/front; kill $listener; wait $listener 2>/dev/null
sleep 1.5
check "nothing typed" "$(cat $T/sent 2>/dev/null)" ""

print "recovery: the tabs not in front"
print R05 > $T/front
done_all() { (( $(jq -r 'select(.action == "recovered" or .action == "recover-failed") | .tab' $R/watchdog.log | wc -l) >= 8 )) }
wait_for 300 done_all; check "eight outcomes" $? 0
check "Rec: two Escs as two sends, the mark, continue, Return" "$(sent supa-r01)" "ESC ESC continue CR "
check "Rec: the mark said continue at the Return" "$(grep '^supa-r01 ' $T/marks)" "supa-r01 continue"
check "Rec: logged" "$(logged Rec recovered)" "null true true"
check "Rec: its fields" "$(jq -r 'select(.tab == "Rec" and .action == "recovered") | "\(.rung) \(.bytes) \(.frozen_s >= 2) \(.outstanding_s >= 4) \(.agent)"' $R/watchdog.log)" "b 0 true true main"
check "Typed: recovered with no mark" "$(sent supa-r02) $(logged Typed recovered)" "ESC ESC continue CR  null true true"
check "Typed: no mark made" "$(ls $R/voice)" "supa-r01"
check "Typed: its bytes" "$(jq -r 'select(.tab == "Typed" and .action == "recovered") | .bytes' $R/watchdog.log)" 1126
check "Draft: interrupted, not continued" "$(sent supa-r07) $(logged Draft recovered)" "ESC ESC  draft true false"
check "Queued: interrupted, nothing more" "$(sent supa-r08) $(logged Queued recovered)" "ESC ESC  queued true false"
check "Deaf: no interrupt, nothing more" "$(sent supa-r09) $(logged Deaf recover-failed)" "ESC ESC  no-interrupt true false"
check "Asking: no keys" "$(sent supa-r10) $(logged Asking recover-failed)" " permission-waiting false false"
check "Status: no keys" "$(sent supa-r11) $(logged Status recover-failed)" " permission-waiting false false"
check "Moving: no keys" "$(sent supa-r03)$(logged Moving recovered)$(logged Moving recover-failed)" ""
check "Worker: warned, no keys" "$(sent supa-r12) $(jq -r 'select(.tab == "Worker") | .action' $R/watchdog.log | tr '\n' ' ')" " warned "
check "Front: no keys while in front" "$(sent supa-r05)" ""
check "every outcome notified" "$(grep -c 'was stuck\|is still stuck\|nothing was typed' $T/notified)" 8
check "Rec's line" "$(grep -c '^Rec was stuck: interrupted, and continue sent\. | Copilot$' $T/notified)" 1
check "Draft's line" "$(grep -c '^Draft was stuck: interrupted, and its draft kept\. | Copilot$' $T/notified)" 1
told() { (( $(grep -c 'was stuck\|is still stuck\|nothing was typed' $T/spoken 2>/dev/null) >= 8 )) }
wait_for 150 told; check "every outcome spoken" $? 0

print "recovery: the front tab, once it isn't"
print ZZZ > $T/front
front_done() { [[ -n $(logged Front recovered) ]] }
wait_for 80 front_done; check "Front recovered" "$(sent supa-r05) $(logged Front recovered)" "ESC ESC continue CR  null true true"
sleep 1
check "once per stall" "$(sent supa-r05)" "ESC ESC continue CR "

print "recovery: stalled again, the front moving mid-recovery, near misses"
ev r01 user.message; ev r01 assistant.turn_start         # continue's turn, which stalls too
session r13 Hop supa-r13; show supa-r13 working-zero; react r13 supa-r13 $INTERRUPT
print R13 > $T/react/supa-r13.front                      # comes to the front at the second Esc
session r14 Pause supa-r14; show supa-r14 working-kib     # freezes, then moves, then replies
session r15 Late supa-r15; show supa-r15 working-kib      # freezes, then replies
ev r13 assistant.turn_start; ev r14 assistant.turn_start; ev r15 assistant.turn_start
sleep 1.8; show supa-r14 working-more
sleep 0.4; ev r15 session.usage_record; ev r15 assistant.turn_end
sleep 0.4; ev r14 session.usage_record; ev r14 assistant.turn_end
again() { [[ -n $(jq -r 'select(.tab == "Rec" and .action == "stalled-again") | .rung' $R/watchdog.log) ]] }
wait_for 80 again; check "Rec: stalled again, logged rung d" "$(jq -r 'select(.tab == "Rec" and .action == "stalled-again") | .rung' $R/watchdog.log)" d
check "its line" "$(grep -c '^Rec stalled again\. | Copilot$' $T/notified)" 1
hop() { [[ -n $(logged Hop recover-failed) ]] }
wait_for 80 hop; check "Hop: interrupted, not continued" "$(sent supa-r13) $(logged Hop recover-failed)" "ESC ESC  front true false"
sleep 2
check "Rec: no more keys" "$(sent supa-r01)" "ESC ESC continue CR "
check "Pause: a near miss, moved" "$(jq -r 'select(.tab == "Pause" and .action == "near-miss") | "\(.reason) \(.frozen_s >= 1) \(.bytes)"' $R/watchdog.log)" "moved true 1126"
check "Late: a near miss, replied" "$(jq -r 'select(.tab == "Late" and .action == "near-miss") | "\(.reason) \(.frozen_s >= 1)"' $R/watchdog.log)" "replied true"
check "Pause and Late: no keys" "$(sent supa-r14)$(sent supa-r15)" ""
check "an unwarned call's reply logs no end, as in version 1" \
  "$(jq -r 'select(.tab == "Pause" or .tab == "Late") | .action' $R/watchdog.log | sort -u)" near-miss

print "recovery: the log and the summary"
check "no other field" "$(jq -c 'keys - ["day", "at", "action", "session", "tab", "agent", "outstanding_s", "frozen_s", "bytes", "rung", "reason", "keys", "continued"] | length' $R/watchdog.log | sort -u)" 0
check "no screen or event text" "$(grep -c 'placeholder\|draft text\|something else\|Working' $R/watchdog.log)" 0
check "no error line" "$(jq -r 'select(.action | startswith("error")) | .action' $R/watchdog.log)" ""
check "sends only to the stalled tabs" "$(grep '^send ' $T/zmx-calls | cut -d' ' -f2 | sort -u | tr '\n' ' ')" \
  "supa-r01 supa-r02 supa-r05 supa-r07 supa-r08 supa-r09 supa-r13 "
summary=$(/usr/bin/python3 -I $M/bin/va-watchdog --recoveries)
check "--recoveries counts" "$(print -r -- $summary | grep -c '^  recovered       continued            3$')" 1
check "--recoveries near misses" "$(print -r -- $summary | sed -n '/^near misses/,$p' | grep -c ' s  ')" 2
pid=$(<$R/watchdog.pid)
kill $pid
wait_for 30 test ! -e $R/watchdog.pid; check "stopped" $? 0

print "$pass passed, $fail failed"
(( fail == 0 ))
