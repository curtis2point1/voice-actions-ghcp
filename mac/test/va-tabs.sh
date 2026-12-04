#!/bin/zsh -f
# va-tabs.sh: bin/va-tabs (specs/archive/mac-tab-by-voice.md) on a copy of its files in a temporary folder
# with its own run/, stub supacode (its layout from files; each focus recorded, never run), claude,
# zmx and ps, and a scratch COPILOT_HOME whose lock files name live stand-in processes. Checks the
# list (both agents, Supacode's order, this tab, the name's fallback, a Copilot nested in a Claude
# tab), the matching, --dry's commands, the background refusal, and the waiter on run/speak.log:
# no focus before this turn's reply has been spoken, an older turn's lines and a later turn's
# quiet, reply waiting, replaced or dropped ignored, no move after a press stopped or paused it, a
# take, or the cap,
# the front moved on, the target closed, a typed tab, another agent's tab or no tab at once, and
# Copilot's Mac. Every waiter is waited out before the next case. The live mac/run/ and Supacode
# are never touched. About 15 s. Prints each check; exits 1 if any failed.
emulate zsh
setopt extendedglob

mac=${0:A:h:h}
T=$(mktemp -d ${TMPDIR:-/tmp}/va-tabs.XXXXXX) || exit 1
T=${T:A}
sleepers=()
trap 'kill $sleepers 2>/dev/null; rm -rf $T' EXIT
M=$T/repo/mac R=$T/repo/mac/run S=$T/sc
mkdir -p $M/bin $M/visual $R/voice $S/tabs $T/stubs $T/copilot/session-state
cp $mac/bin/va-tabs $M/bin/
cp $mac/visual/status.py $M/visual/
cp $mac/config.sh $M/
unset VA_RUN CLAUDE_JOB_DIR ZMX_SESSION VA_AGENT VA_TABS_POLL_S VA_TABS_SPEECH_WAIT_S
export COPILOT_HOME=$T/copilot VA_TABS_POLL_S=0.1 LANG=en_US.UTF-8

# The stub supacode: the layout from $S's files, `tab list -w <id>` from $S/tabs/<id>; each focus
# appended to $T/focus.
print -r -- "#!/bin/zsh -f
case \"\$1 \$2\" in
  'repo list') cat $S/repos ;;
  'worktree list') if [[ \$3 == -f ]]; then cat $S/front-wt; else cat $S/worktrees; fi ;;
  'tab list') if [[ \$3 == -f ]]; then cat $S/front-tab; else cat \"$S/tabs/\$4\" 2>/dev/null; fi ;;
  'tab focus'|'worktree focus') print -r -- \"\$*\" >> $T/focus ;;
  *) exit 1 ;;
esac" > $T/stubs/supacode
print -r -- "#!/bin/zsh -f
[[ \$* == 'agents --json' ]] && cat $T/agents.json" > $T/stubs/claude
print -r -- "#!/bin/zsh -f
cat $T/zmx.txt" > $T/stubs/zmx
print -r -- "#!/bin/zsh -f
cat $T/ps.txt" > $T/stubs/ps
chmod +x $T/stubs/*
export PATH=$T/stubs:$PATH

# Two repos, alpha (with a worktree, feat) and beta. Tabs: alpha's main has T1 Coordinator (Claude,
# busy), T2 Coordinator spec (Claude), T3 a shell; feat has T4 (Claude, no name); beta has T5 Data
# work (Copilot, from its lock) and T6 Review (Claude, with a copilot below it, which loses).
encode() { print -r -- ${1//\//%2F} }
RA=$(encode /x/alpha/) RB=$(encode /x/beta/) WA=$(encode /x/alpha/) WF=$(encode /x/alpha/.claude/worktrees/feat/) WB=$(encode /x/beta/)
T1=11111111-0000-4000-8000-000000000001 T2=11111111-0000-4000-8000-000000000002 T3=11111111-0000-4000-8000-000000000003
T4=11111111-0000-4000-8000-000000000004 T5=11111111-0000-4000-8000-000000000005 T6=11111111-0000-4000-8000-000000000006
print -l $RA $RB > $S/repos
print -l $WA $WF $WB > $S/worktrees
print -l $T4 > $S/tabs/$WF
print -l $T5 $T6 > $S/tabs/$WB
for t in $T1 $T2 $T3 $T4 $T5 $T6; do print -r -- "  name=supa-${t:l}	pid=10${t[-1]}	clients=1"; done > $T/zmx.txt
sleep 600 & sleepers+=($!); P5=$!   # Data work's copilot
sleep 600 & sleepers+=($!); P6=$!   # the copilot under Review's claude
sleep 600 & sleepers+=($!); PL=$!   # a stand-in listener, for a live take marker
# ps: each tab's shell under its zmx pid, then the agent: claude 20<n> (or copilot $P5) under 30<n>.
print -l "301 101" "201 301" "302 102" "202 302" "304 104" "204 304" "305 105" "$P5 305" \
  "306 106" "206 306" "$P6 206" > $T/ps.txt
print -r -- '[{"kind":"interactive","pid":201,"name":"Coordinator","status":"busy","cwd":"/x/alpha"},
 {"kind":"interactive","pid":202,"name":"Coordinator spec","status":"idle","cwd":"/x/alpha"},
 {"kind":"interactive","pid":204,"name":null,"status":"waiting","cwd":"/x/alpha/.claude/worktrees/feat"},
 {"kind":"interactive","pid":206,"name":"Review","status":"idle","cwd":"/x/beta"},
 {"kind":"background","pid":209,"name":"worker","status":"busy","cwd":"/x/alpha"}]' > $T/agents.json
mkdir -p $T/copilot/session-state/s5 $T/copilot/session-state/s6 $R/copilot-sessions
: > $T/copilot/session-state/s5/inuse.$P5.lock
print -l 'cwd: /x/beta' 'name: "Data work"' > $T/copilot/session-state/s5/workspace.yaml
print -r -- "{\"pid\":$P5,\"status\":\"busy\",\"cwd\":\"/x/beta\"}" > $R/copilot-sessions/$P5.json
: > $T/copilot/session-state/s6/inuse.$P6.lock
print -l 'name: Nested' > $T/copilot/session-state/s6/workspace.yaml
: > $T/copilot/session-state/s6/inuse.999999.lock   # a dead pid's lock: ignored

pass=0 fail=0
check() {  # check <what> <value> <expected>
  if [[ $2 == "$3" ]]; then print -r -- "  ok   $1"; (( pass += 1 ))
  else print -r -- "  FAIL $1: got '$2', expected '$3'"; (( fail += 1 )); fi
}
tabs() { $M/bin/va-tabs "$@" > $T/out 2> $T/err; code=$? }
out() { cat $T/out }
focus() { cat $T/focus 2>/dev/null }
reset() { rm -f $T/focus $R/speak.log $R/tabs.log $R/recording $R/voice-on $M/config.local.sh $R/voice/*(N)
          print -r -- $T1 > $S/front-tab; print -r -- $WA > $S/front-wt; print -l $T1 $T2 $T3 > $S/tabs/$WA }
waitfocus() {  # waitfocus <seconds>: until a focus is recorded
  local n=$(( $1 * 10 )); while (( n-- > 0 )) && [[ ! -s $T/focus ]]; do sleep 0.1; done
}
waitlog() {  # waitlog <seconds>: until the waiter has logged its line, so it has exited
  local n=$(( $1 * 10 )); while (( n-- > 0 )) && [[ ! -s $R/tabs.log ]]; do sleep 0.1; done
}
logged() { jq -r "$1" $R/tabs.log 2>/dev/null | tail -1 }
# queued <session> <queued_at> <result>: a Stop hook's queue line (bin/va-queue.sh's vq_leave);
# said <session> <result>: va-speak's summary line.
queued() { print -r -- '{"kind":"queue","item":"summary","session":"'$1'","queued_at":"'$2'","result":"'$3'"}' >> $R/speak.log }
said() { print -r -- '{"kind":"summary","session":"'$1'","engine":"eleven","result":"'$2'"}' >> $R/speak.log }
now() { date +%H:%M:%S }
before() { date -v-30S +%H:%M:%S }
TAB=$'\t' A1=supa-${T1:l}
reset

print "list"
tabs list
check "exit" $code 0
check "rows" "$(out)" "Coordinator${TAB}working${TAB}alpha${TAB}$T1
Coordinator spec${TAB}idle${TAB}alpha${TAB}$T2
alpha${TAB}waiting${TAB}alpha / feat${TAB}$T4
Data work${TAB}working${TAB}beta${TAB}$T5
Review${TAB}idle${TAB}beta${TAB}$T6"
ZMX_SESSION=supa-${T2:l} tabs list
check "this tab" "$(out | sed -n 2p)" "Coordinator spec${TAB}idle${TAB}alpha${TAB}$T2${TAB}this tab"
CLAUDE_JOB_DIR=/x ZMX_SESSION=supa-${T2:l} tabs list
check "no this tab in a background session" "$(out | grep -c 'this tab')" 0
tabs list --json
check "json" "$(jq -r '.[] | "\(.agent) \(.worktree_id == "'$WB'") \(.this)"' $T/out | sed -n 4,5p)" "copilot true false
claude true false"

print "matching (dry)"
tabs go coordinator --dry
check "an exact name wins over one holding it" "$(out | head -1)" "Tab: Coordinator${TAB}working${TAB}alpha${TAB}$T1"
tabs go coord --dry
check "several: exit" $code 4
check "several: candidates" "$(out | sed 1d | cut -f4)" "$T1
$T2"
tabs go SPEC --dry
check "a word, any case" "$(out | head -1 | cut -f4)" $T2
tabs go data-work --dry
check "punctuation ignored" "$(out | head -1 | cut -f4)" $T5
tabs go dat awo --dry
check "spaces in the name ignored" "$(out | head -1 | cut -f4)" $T5
tabs go ${T6:l} --dry
check "a tab ID" "$(out | head -1 | cut -f4)" $T6
tabs go the data work tab --dry
check "the, tab and tabs left out" "$(out | head -1 | cut -f4)" $T5
tabs go the coord tab --dry
check "several, with filler words: still the question (exit 4)" $code 4
cp $T/agents.json $T/agents.kept   # a handoff's pair: feat's tab named "Coordinator 2"
sed 's/"pid":204,"name":null/"pid":204,"name":"Coordinator 2"/' $T/agents.kept > $T/agents.json
tabs go coordinator --dry
check "X and X 2: several (exit 4)" "$code $(out | sed 1d | cut -f4 | tr '\n' ' ')" "4 $T1 $T4 "
tabs go coordinator 2 --dry
check "X 2 itself: that one" "$code $(out | head -1 | cut -f4)" "0 $T4"
tabs go the coordinator tab --dry
check "the X tab, with X 2 open: several" $code 4
mv $T/agents.kept $T/agents.json
tabs go zebra --dry
check "none: exit" $code 3
check "none: the list" "$(out | sed 1d | wc -l | tr -d ' ')" 5
tabs go --dry
check "no words: usage" $code 2
tabs go spec --now
check "--now is gone: usage" $code 2
ZMX_SESSION=supa-${T2:l} tabs go spec
check "this tab: nothing moves" "$code $(out) $(focus)" "0 Coordinator spec is this tab. "

print "dry commands"
ZMX_SESSION=$A1 tabs go spec --dry
check "same worktree, typed tab: the tab only, no wait" "$(out | sed 1d)" "Wait: none
Then: supacode tab focus -w $WA -t $T2"
: > $R/voice/$A1
ZMX_SESSION=$A1 tabs go review --dry
check "other worktree, voice tab" "$(out | sed 1d)" "Wait: this tab's reply spoken (run/speak.log, up to 180 s)
Then: supacode worktree focus -w $WB
Then: supacode tab focus -w $WB -t $T6"
check "dry focuses nothing" "$(focus)" ""
reset

print "refusal"
CLAUDE_JOB_DIR=/x ZMX_SESSION=$A1 tabs go review
check "background session: exit 5" "$code $(focus)" "5 "

print "waiter"
reset; : > $R/voice/$A1
ZMX_SESSION=$A1 tabs go review
check "returns at once" "$code $(out)" "0 Going to Review once this reply has been said."
queued $A1 $(before) spoke   # an older turn's hook, queued behind the take, speaks after go: its lines don't count
said $A1 done                # the older turn's speech ends
queued $A1 $(before) dropped # another older one, dropped by this turn's newer summary
queued supa-${T2:l} $(now) spoke; said supa-${T2:l} done   # another tab's
sleep 0.5
check "older turns' and another tab's lines: no focus" "$(focus)" ""
queued $A1 $(now) spoke
sleep 0.4
check "this turn's speech started: still none" "$(focus)" ""
said $A1 done
waitlog 3
check "focus once it has been said" "$(focus)" "worktree focus -w $WB
tab focus -w $WB -t $T6"
check "logged" "$(logged '"\(.wait) \(.result) \(.to) \(.name)"')" "heard focused supa-${T6:l} Review"

reset; : > $R/voice-on
ZMX_SESSION=$A1 tabs go spec
queued $A1 $(now) quiet; queued $A1 $(now) "reply waiting"; queued $A1 $(now) replaced; queued $A1 $(now) dropped
sleep 0.5
check "voice switch on, a later turn's lines logged first: no focus" "$(focus)" ""
queued $A1 $(now) spoke; said $A1 done
waitfocus 3; waitlog 2
check "then this turn's speech: focus" "$(focus) $(logged .wait)" "tab focus -w $WA -t $T2 heard"

reset; : > $R/voice/$A1
ZMX_SESSION=$A1 tabs go spec
queued $A1 $(now) spoke; said $A1 stopped
waitlog 3
check "a press stopped the reply: not moved" "$(focus) $(logged '"\(.wait) \(.result)"')" " speech stopped not moved"

reset; : > $R/voice/$A1
ZMX_SESSION=$A1 tabs go spec
queued $A1 $(now) spoke; said $A1 paused
waitlog 3
check "an X tap paused it: not moved" "$(focus) $(logged .wait)" " speech paused"

reset; : > $R/voice/$A1
print -r -- '{"at":1,"button":"A","pid":999999}' > $R/recording   # a dead listener's marker: ignored
ZMX_SESSION=$A1 tabs go spec
queued $A1 $(now) spoke; said $A1 done
waitlog 3
check "a stale take marker: focus" "$(focus)" "tab focus -w $WA -t $T2"

reset; : > $R/voice/$A1
ZMX_SESSION=$A1 tabs go spec
sleep 0.3
print -r -- '{"at":1,"button":"A","pid":'$PL'}' > $R/recording
waitlog 3
check "a take began: not moved" "$(focus) $(logged '"\(.wait) \(.result)"')" " take not moved"

reset; : > $R/voice/$A1
ZMX_SESSION=$A1 tabs go spec
queued $A1 $(now) spoke; said $A1 done; print -r -- '{"at":1,"button":"A","pid":'$PL'}' > $R/recording
waitlog 3
check "a take pressed just after the reply ended: still goes" "$(focus) $(logged .wait)" "tab focus -w $WA -t $T2 heard"

reset; : > $R/voice/$A1
VA_TABS_SPEECH_WAIT_S=1 ZMX_SESSION=$A1 tabs go spec
waitlog 4
check "the cap: not moved" "$(focus) $(logged '"\(.wait) \(.result)"')" " timeout not moved"

reset; : > $R/voice/$A1
ZMX_SESSION=$A1 tabs go spec
print -r -- $T5 > $S/front-tab
queued $A1 $(now) tone
waitlog 3
check "a tone, the front moved on: no focus" "$(focus) $(logged '"\(.wait) \(.result)"')" " queue tone moved on"

reset; : > $R/voice/$A1
ZMX_SESSION=$A1 tabs go spec
print -l $T1 $T3 > $S/tabs/$WA
queued $A1 $(now) spoke; said $A1 done
waitlog 3
check "the target closed: no focus" "$(focus) $(logged .result)" " tab gone"

print "at once"
reset
ZMX_SESSION=$A1 tabs go spec
check "a typed tab" "$code $(out) $(focus)" "0 Went to Coordinator spec. tab focus -w $WA -t $T2"
reset
tabs go review
check "no asking tab" "$code $(focus | tail -1)" "0 tab focus -w $WB -t $T6"
reset; : > $R/voice-on; print -r -- $T5 > $S/front-tab; print -r -- $WB > $S/front-wt
ZMX_SESSION=supa-${T5:l} tabs go review
check "a Copilot tab on a Claude Code Mac: its hooks don't speak, so at once" "$code $(focus)" "0 tab focus -w $WB -t $T6"

print "Copilot's Mac"
reset; print -r -- 'VA_AGENT=copilot' > $M/config.local.sh; : > $R/voice/supa-${T5:l}
print -r -- $T5 > $S/front-tab; print -r -- $WB > $S/front-wt
ZMX_SESSION=supa-${T5:l} tabs go review
check "a Copilot voice tab waits" "$code $(out)" "0 Going to Review once this reply has been said."
queued supa-${T5:l} $(now) spoke; said supa-${T5:l} done
waitfocus 3; waitlog 2
check "and goes once said" "$(focus)" "tab focus -w $WB -t $T6"

print "Supacode not answering"
reset; mv $S/worktrees $S/worktrees.kept; : > $S/worktrees
tabs list
check "exit 6" "$code $(out)" "6 Supacode didn't answer."
mv $S/worktrees.kept $S/worktrees

print "\n$pass passed, $fail failed"
(( fail == 0 ))
