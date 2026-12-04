#!/bin/zsh -f
# speech-queue.sh: the speech queue (bin/va-queue.sh) through the real hooks/stop.sh,
# hooks/permission.sh, bin/va-speak and bin/va-play. It runs a copy of mac/ in a temporary folder, with its own
# run/ (VA_RUN unset, so the copy's config.sh puts it in the copy; checked before anything runs),
# the say engine, and stubs first on PATH for say, ffplay, afplay, supacode, claude and curl, which
# log what they would play to events.log instead. ZDOTDIR is an empty folder, so the zsh that runs
# each hook and va-speak by its shebang skips ~/.zshenv, which would put /opt/homebrew/bin (the real
# ffplay) back in front. Nothing plays, no credits are spent, and the live mac/run/ is never touched.
# The listener is a stand-in script at the copy's build/release/va-listen, for the pid checks.
#   mac/test/speech-queue.sh [--overlay <dir>] [case ...]
# mac/hooks/new/*, if there is one, is laid over the copy's hooks/, as the other hook tests do.
# --overlay lays <dir>/hooks/* and <dir>/bin/* over the copy, to try new versions of the live hooks
# before they are saved. About 100 s for every case. Prints each check; exits 1 if any failed.
# Both agents (specs/archive/copilot-voice-parity.md, step 7): a case named copilot:<case> runs <case> with
# VA_AGENT=copilot, the Stop hook as Copilot's agentStop (the event as its argument, the payload from
# fixtures/copilot/agentStop.json with a made-up events.jsonl per call, detached as Copilot's runs)
# and permission requests in Copilot's payload, and a copilot stub that answers as the claude stub
# does. The summary cases run under both: order across tabs, a background tab's tone, replaced,
# the context warning, the spoken block, quiet, the rewrite, and the persona's prompts and name
# (remarks, its Copilot part on events.jsonl, and remarkssummary), and plain speech on say and
# kokoro (plain), and a talk tab's spoken reply and prompt context (talk, talkcontext;
# specs/talk-mode.md, step 4: VA_IS_TALK=1, which every other case sets to 0), the tags line with
# Scribe v3 batch (speechtags, specs/scribe-stt.md step 6), and desk chat mode's
# tone for the tab in front (chatmode, specs/desk-chat-mode.md, decision 9), and a persona's memory of
# its own lines (history, AO-78). These stay Claude only: remarksnote
# (Copilot's note goes in modifiedTransformedPrompt, which copilot-hooks.sh checks), idle notices
# and the notice wait (noticekeep, noticesay, noticebatch, noticerace, noticelate, notice; Copilot has
# none), the suggestion (off, and Claude only), va-visual (VA-92's), the worker case (CLAUDE_JOB_DIR),
# concurrent (Claude's async hooks; Copilot's agentStop waits), tags, and the queue's own cases
# (marker, hold, paused, permission, unspoken, dropped, voiceoff, bargein, settle, guard, cap, log, play),
# which run nothing agent-specific past the hook's start.
emulate zsh
setopt extendedglob
zmodload zsh/datetime zsh/zselect

mac=${0:A:h:h} overlay=
[[ ${1-} == --overlay && -d ${2-} ]] && { overlay=${2:A}; shift 2 }
CASES=("$@"); (( $#CASES )) || CASES=(order marker hold paused permission unspoken background dropped newest voiceoff bargein settle guard cap log play tags tagsexclude context worker block noblock quiet notice rewrite rewritefail rewritenone concurrent noticekeep noticesay noticebatch noticerace noticelate remarks remarkssummary remarksnote plain talk talkcontext speechtags fold chatmode history
  copilot:order copilot:background copilot:newest copilot:context copilot:block copilot:noblock copilot:quiet
  copilot:rewrite copilot:rewritefail copilot:rewritenone copilot:remarks copilot:remarkssummary copilot:plain copilot:talk copilot:talkcontext copilot:speechtags copilot:fold copilot:chatmode copilot:history)
AGENT=claude
export STOP_EVENT=Stop   # hooks.log's event for the Stop hook: agentStop with Copilot

T=$(mktemp -d ${TMPDIR:-/tmp}/va-speech-queue.XXXXXX) || exit 1
T=${T:A}
trap 'pkill -f "$T/" 2>/dev/null; rm -rf $T' EXIT
M=$T/repo/mac R=$T/repo/mac/run EV=$T/events.log CWD=$T/voice-actions
mkdir -p $T/stubs $T/zdot $CWD
PATTERN='^/bin/zsh [^ ]*bin/va-speak |^curl .*-A va-speak |ffplay .*-window_title va-speak '   # VoiceCore's speechProcessPattern
REQ="voice-actions requests approval for: Run the tests. Hold B to allow, X to deny."   # cwd's folder: not a git repo

# The stubs. Each logs "<time> <event> <text>" to events.log; a TERM logs "-killed".
cat > $T/stubs/_log <<EOF
zmodload zsh/datetime zsh/zselect
setopt extendedglob
log() { print -r -- "\$EPOCHREALTIME \$*" >> $EV }
wait_s() { integer n=\$(( \$1 * 100 )); while (( n > 0 )); do zselect -t 10; (( n -= 10 )); done }
EOF
stub() { print -r -- "#!/bin/zsh -f"$'\n'"source $T/stubs/_log"$'\n'"$2" > $T/stubs/$1; chmod +x $T/stubs/$1 }
stub say 'out= text=
while (( $# )); do
  case $1 in -o) out=$2; shift 2 ;; --file-format=*) shift ;; --) shift; text="$*"; break ;; *) text="$*"; break ;; esac
done
text=${text#\[\[slnc <->\]\] }
if [[ -n $out ]]; then print -r -- "$text" > $out; exit 0; fi
trap "log say-killed \$text; exit 143" TERM
log say-start $text; wait_s ${STUB_SPEAK_S:-1}; log say-end $text'
stub ffplay 'file=
while (( $# )); do [[ $1 == -i ]] && { file=$2; break }; shift; done
text=$(<$file)
trap "log play-killed \$text; exit 143" TERM
log play-start $text; wait_s ${STUB_SPEAK_S:-1}; log play-end $text'
stub afplay 'log tone-start $*; wait_s 0.5; log tone-end'
stub supacode '[[ "$*" == "tab list -f" && -f '$T'/front ]] && cat '$T'/front; exit 0'
stub claude 'print -r -- call >> '$T'/claude.calls   # the worker case counts summary calls
text=$(cat)
# For the rewrite cases: the input and system prompt of the last call, and a failure or a fixed output on request.
print -r -- "$text" > '$T'/claude.in
while (( $# )); do [[ $1 == --system-prompt ]] && print -r -- "$2" > '$T'/claude.system; shift; done
[[ -f '$T'/claude.fail ]] && { print -r -- "stub failure" >&2; exit 3 }
[[ -f '$T'/claude.reply ]] && { cat '$T'/claude.reply; exit 0 }
[[ $text == (#b)*DELAY=([0-9.]##)* ]] && wait_s $match[1]
print -r -- "${${text%% DELAY=*}%% HOLD=*}"
# HOLD=<s>: keep running that long after the output is written, as a call that is slow to exit.
[[ $text == (#b)*HOLD=([0-9.]##)* ]] && wait_s $match[1]
exit 0'
# copilot -p "<instructions>\n\nWhere these instructions say …\n\n<reply>\n<input>\n</reply>" …: the
# same as the claude stub, the instructions written as claude.system and the input between the tags
# (reply, update or status) as claude.in, so every check reads one set of files for both agents.
{ print -r -- "#!/bin/zsh -f"$'\n'"source $T/stubs/_log"$'\n'"T=$T"; cat <<'EOF'
print -r -- call >> $T/claude.calls
p=${2-} text=
for tag in reply update status; do
  [[ $p == *$'\n<'$tag$'>\n'* ]] || continue
  text=${p#*$'\n<'$tag$'>\n'}; text=${text%$'\n</'$tag'>'}; break
done
print -r -- "$text" > $T/claude.in
print -r -- "${p%%$'\n\nWhere these instructions say'*}" > $T/claude.system
[[ -f $T/claude.fail ]] && { print -r -- "stub failure" >&2; exit 3 }
[[ -f $T/claude.reply ]] && { cat $T/claude.reply; exit 0 }
[[ $text == (#b)*DELAY=([0-9.]##)* ]] && wait_s $match[1]
print -r -- "${${text%% DELAY=*}%% HOLD=*}"
[[ $text == (#b)*HOLD=([0-9.]##)* ]] && wait_s $match[1]
exit 0
EOF
} > $T/stubs/copilot; chmod +x $T/stubs/copilot
stub curl 'exit 7'

# No wait for a suggested reply: the listener's stand-in can't read one, so each summary would wait 3 s.
# An empty stand-in for ~/.claude/sessions (VA_CLAUDE_SESSIONS), so permission.sh never watches a real
# Claude Code session's status.
mkdir -p $T/claude-sessions
export ZDOTDIR=$T/zdot PATH=$T/stubs:$PATH VA_VOICE_SUMMARY=say VA_VOICE_SHORT=say VA_SUGGESTION_WAIT_S=0 \
  VA_CLAUDE_SESSIONS=$T/claude-sessions VA_IS_COORDINATOR=0 VA_IS_TALK=0 \
  VA_COPILOT_STATE=$T/copilot-state   # the process check would see whoever runs the tests; no real Copilot titles
unset VA_RUN VA_SUMMARY VA_AGENT VA_DETACHED ZMX_SESSION SUPACODE_WORKTREE_ID VA_ELEVEN_URL \
  VA_QUEUE_SUMMARY_CAP_S VA_QUEUE_PERMISSION_CAP_S VA_PERMISSION_WAIT_S CLAUDE_JOB_DIR
# The Copilot cases' sessions' own folders, main sessions' (no created_by_session_id, no name), so the
# hooks' child check (hooks/child.sh) finds them and logs no "child check failed".
for id in 54c69f51-50ff-4b87-adba-fdade826d408 s-talk; do
  mkdir -p $T/copilot-state/$id && print -r -- "id: $id" > $T/copilot-state/$id/workspace.yaml
done

pass=0 fail=0
ok()  { print -r -- "  ok   $*"; (( pass += 1 )) }
bad() { print -r -- "  FAIL $*"; (( fail += 1 )) }
check() {  # check <what> [!] <cmd...>
  local what=$1 neg=0 rc; shift
  [[ $1 == ! ]] && { neg=1; shift }
  "$@" >/dev/null 2>&1; rc=$?
  if (( (rc == 0) != neg )); then ok $what; else bad $what; fi
}
sleep_s() { integer cs=$(( $1 * 100 )); zselect -t $cs; return 0 }

setup() {  # a fresh copy and run/ for each case
  pkill -f "$M/" 2>/dev/null
  rm -rf $T/repo $T/front $EV $T/claude.*(N)
  mkdir -p $M/build/release
  cp -R $mac/config.sh $mac/vocabulary.txt $mac/prompts $mac/hooks $mac/bin $M/
  cp -R $mac:h/shared $M:h/   # the spoken-reply guidance stop.sh reads (config.sh, VA_SPEECH)
  [[ -d $mac/hooks/new ]] && cp $mac/hooks/new/*(.N) $M/hooks/
  rm -rf $M/hooks/new
  if [[ -n $overlay ]]; then
    [[ -d $overlay/hooks ]] && cp $overlay/hooks/*(.N) $M/hooks/
    [[ -d $overlay/bin ]] && cp $overlay/bin/*(.N) $M/bin/
  fi
  print -r -- "VA_AGENT=$AGENT"$'\nVA_VOICE_DEFAULT=say' > $M/config.local.sh
  # The listener's stand-in: its command line names build/release/va-listen.
  print -r -- $'#!/bin/zsh -f\nzmodload zsh/zselect\nzselect -t $(( $1 * 100 ))' > $M/build/release/va-listen
  chmod +x $M/build/release/va-listen
  # Nothing runs unless the copy's config points at the copy.
  local where=$(/bin/zsh -fc "source $M/config.sh; print -r -- \$VA_MAC \$VA_RUN")
  [[ $where == "$M $R" ]] || { print "the copy's config points elsewhere: $where"; exit 1 }
  # Every command that makes a sound is a stub, in a zsh started by a shebang too.
  local w
  for w in say afplay ffplay curl claude copilot supacode; do
    [[ $(/bin/zsh -c "whence -p $w") == $T/stubs/$w ]] || { print "unsafe: $w is not stubbed"; exit 1 }
  done
  mkdir -p $R/voice
  : > $R/voice/supa-t1; : > $R/voice/supa-t2; : > $R/voice/supa-t3
  : > $EV
}

# copilot_events <reply> [<lines>...]: a made-up events.jsonl for a Copilot turn: any <lines>, then a
# reply with that text (copilot-reply.jq's), in its own file; prints the file's path. With no owner
# prompt in it, the summary's input is the reply alone, as the claude stub's is (copilot-turn.jq;
# copilot-hooks.sh checks the Prompt: and Reply: layout).
copilot_events() {
  local f=$(mktemp $T/events.XXXXXX)
  { (( $# > 1 )) && print -rl -- "${@[2,-1]}"
    jq -nc --arg m "$1" '{type: "assistant.message", data: {content: $m}}' } > $f
  print -r -- $f
}
copilot_stop() {  # copilot_stop <transcript>: fixtures/copilot/agentStop.json with the case's folder and that transcript
  jq -c --arg cwd $CWD --arg t $1 '.cwd = $cwd | .transcriptPath = $t' $mac/test/fixtures/copilot/agentStop.json
}
stop_hook() {  # stop_hook <session> <text>: the Stop hook, in the background. "DELAY=<s>" delays its summary.
  if [[ $AGENT == copilot ]]; then   # agentStop, which reruns itself detached at once
    copilot_stop "$(copilot_events "$2")" | ZMX_SESSION=$1 /bin/zsh $M/hooks/stop.sh agentStop &
    return
  fi
  jq -nc --arg m "$2" --arg cwd $CWD '{hook_event_name: "Stop", cwd: $cwd, last_assistant_message: $m}' |
    ZMX_SESSION=$1 /bin/zsh $M/hooks/stop.sh &
}
perm_hook() {  # perm_hook <session> <what>: the PermissionRequest hook, in the background; its output in perm.out
  if [[ $AGENT == copilot ]]; then
    jq -nc --arg d "$2" --arg cwd $CWD '{sessionId: "54c69f51-50ff-4b87-adba-fdade826d408", cwd: $cwd,
      toolName: "bash", toolInput: {command: "make test", description: $d}}' |
      ZMX_SESSION=$1 /bin/zsh $M/hooks/permission.sh permissionRequest > $T/perm.out &
    return
  fi
  jq -nc --arg d "$2" --arg cwd $CWD '{hook_event_name: "PermissionRequest", cwd: $cwd, tool_name: "Bash", tool_input: {description: $d}}' |
    ZMX_SESSION=$1 /bin/zsh $M/hooks/permission.sh > $T/perm.out &
}
# The waiting request's file, run/pending/<session>/<nonce>.json (each case has one at a time), and
# B or X's answer to it, <nonce>.decision beside it.
req() { local f=($R/pending/*/*.json(N)); print -r -- ${f[1]-} }
has_req() { [[ -n $(req) ]] }
answer() { local f=$(req); jq -nc --arg n "$(jq -r .nonce $f)" --arg d $1 '{nonce: $n, decision: $d}' > ${f:r}.decision }
events() { [[ -f $EV ]] && cut -d' ' -f2- $EV }
at() { grep -m1 -F -- " $1" $EV | cut -d' ' -f1 }   # at <event>: its time
has() { events | grep -qxF -- "$1" }
order() {  # order <event>...: each happened, in this order
  local prev=0 t e
  for e in "$@"; do
    t=$(at "$e"); [[ -n $t ]] || return 1
    (( t >= prev )) || return 1
    prev=$t
  done
}
wait_for() {  # wait_for <seconds> <cmd...>
  local deadline=$(( EPOCHREALTIME + $1 )); shift
  while ! "$@"; do (( EPOCHREALTIME < deadline )) || return 1; sleep_s 0.1; done
  return 0
}
no_overlap() {  # no two plays at once
  local depth=0 e
  for e in ${(f)"$(events | grep -E '^(play|say|tone)-(start|end|killed)')"}; do
    case $e in
      *-start*) (( depth += 1 )); (( depth > 1 )) && return 1 ;;
      *) (( depth -= 1 )) ;;
    esac
  done
  return 0
}
queue_line() {  # queue_line <session> <result>
  jq -e --arg s $1 --arg r "$2" 'select(.kind == "queue" and .session == $s and .result == $r)' $R/speak.log >/dev/null 2>&1
}
waited() {  # waited <session> <blocker> <more than s>
  jq -e --arg s $1 --arg b $2 --argjson n $3 'select(.session == $s and .kind == "queue") | .waited_for[$b] > $n' $R/speak.log
}
idle() { ! pgrep -qf "$M/hooks/" }
finish() { wait_for 60 idle || { print "  hooks still running"; pkill -f "$M/hooks/" } }
listener() { $M/build/release/va-listen 600 & LISTENER=$! }
marker() { jq -nc --argjson pid $1 '{pid: $pid, button: "A", at: 0}' > $R/recording }
hold() { jq -nc --argjson pid $1 --argjson until $(( EPOCHREALTIME + $2 )) '{pid: $pid, until: $until}' > $R/hold }
soon() { [ $(( $(at "$1") - $2 < 2 )) = 1 ] }   # soon <event> <t0>: within 2 s of t0
after() { [ $(( $(at "$1") > $2 )) = 1 ] }      # after <event> <t>

c_order() {
  print "order: two summaries close together play one after the other, in generation order"
  setup
  STUB_SPEAK_S=1.5 stop_hook supa-t1 "Alpha DELAY=2"
  sleep_s 0.3
  STUB_SPEAK_S=1.5 stop_hook supa-t2 "Bravo DELAY=0.2"   # ready first, generated second
  finish
  check "Alpha then Bravo" order "play-start Alpha" "play-end Alpha" "play-start Bravo" "play-end Bravo"
  check "no overlap" no_overlap
  check "Bravo waited for Alpha (ahead)" waited supa-t2 ahead 1
}

c_marker() {
  print "marker: a live take marker holds a summary until it goes; a dead or foreign pid is ignored"
  setup
  listener; marker $LISTENER
  stop_hook supa-t1 "Charlie"
  sleep_s 2
  check "nothing plays while the marker is live" [ -z "$(events)" ]
  local removed=$EPOCHREALTIME
  rm -f $R/recording
  finish
  check "plays after the marker is removed" after "play-start Charlie" $removed
  check "waited for recording" waited supa-t1 recording 1.5
  kill $LISTENER
  : > $EV
  /usr/bin/true & local dead=$!; wait $dead
  marker $dead
  local t0=$EPOCHREALTIME
  stop_hook supa-t1 "Delta"
  finish
  check "dead pid: plays at once" soon "play-start Delta" $t0
  : > $EV
  /bin/sleep 30 & local other=$!
  marker $other
  t0=$EPOCHREALTIME
  stop_hook supa-t1 "Echo"
  finish
  check "foreign pid: plays at once" soon "play-start Echo" $t0
  kill $other
}

c_hold() {
  print "hold: a press's run/hold holds the queue until its time is up"
  setup
  listener; hold $LISTENER 2.5
  local t0=$EPOCHREALTIME
  stop_hook supa-t1 "Hotdog"
  finish
  check "plays only after the hold" after "play-start Hotdog" $(( t0 + 2.4 ))
  check "waited for hold" waited supa-t1 hold 1.5
  : > $EV
  hold $LISTENER -1   # already over
  t0=$EPOCHREALTIME
  stop_hook supa-t1 "Igloo"
  finish
  check "an ended hold: plays at once" soon "play-start Igloo" $t0
  kill $LISTENER
}

c_paused() {
  print "paused: a paused summary holds its own tab's new summaries while a listener runs; not other tabs', not requests, not without a listener"
  setup
  listener
  print -r -- '{"session":"supa-t1","position":1.0,"waiting":[],"pid":1}' > $R/paused.json
  stop_hook supa-t1 "Papa"
  sleep_s 2
  check "nothing plays while paused" [ -z "$(events)" ]
  local removed=$EPOCHREALTIME
  rm -f $R/paused.json
  finish
  check "plays after the pause goes" after "play-start Papa" $removed
  check "waited for paused" waited supa-t1 paused 1.5
  # Another tab's summary isn't held: in the background it plays its tone at once (Curtis, 2026-11-14).
  : > $EV
  print -r -- T1 > $T/front   # the paused tab in front
  print -r -- '{"session":"supa-t1","position":1.0,"waiting":[],"pid":1}' > $R/paused.json
  local t1=$EPOCHREALTIME
  stop_hook supa-t2 "Romeo"
  wait_for 5 has "tone-end"
  check "another tab's tone plays while paused" has "tone-end"
  check "at once" soon "tone-start" $t1
  check "its tone line" queue_line supa-t2 tone
  rm -f $T/front
  # A request isn't held by the pause.
  : > $EV
  print -r -- '{"session":"supa-t9","position":1.0,"waiting":[],"pid":1}' > $R/paused.json
  local t0=$EPOCHREALTIME
  perm_hook supa-t3 "Run the tests"
  wait_for 5 has "say-end $REQ"
  answer allow
  finish
  check "a request speaks while paused" soon "say-start $REQ" $t0
  kill $LISTENER
  # No listener: nothing would ever cancel the pause, so it is ignored.
  : > $EV
  t0=$EPOCHREALTIME
  stop_hook supa-t1 "Quebec"
  finish
  check "no listener: the pause is ignored" soon "play-start Quebec" $t0
}

c_permission() {
  print "permission: goes ahead of a queued summary, doesn't interrupt the one playing; answered first, it leaves"
  setup
  STUB_SPEAK_S=3 stop_hook supa-t1 "Foxtrot"
  wait_for 5 has "play-start Foxtrot"
  STUB_SPEAK_S=1 stop_hook supa-t2 "Golf"
  sleep_s 0.5
  STUB_SPEAK_S=1 perm_hook supa-t3 "Run the tests"
  wait_for 10 has "say-end $REQ"
  answer allow
  finish
  check "Foxtrot whole, then the request, then Golf" order "play-start Foxtrot" "play-end Foxtrot" \
    "say-start $REQ" "say-end $REQ" "play-start Golf"
  check "Foxtrot not killed" ! has "play-killed Foxtrot"
  check "no overlap" no_overlap
  check "allowed" grep -q '"behavior":"allow"' $T/perm.out
  check "permission queue line spoke" queue_line supa-t3 spoke
  : > $EV
  listener; marker $LISTENER
  perm_hook supa-t3 "Deploy"
  sleep_s 1
  answer deny
  finish
  check "answered first: never spoken" [ -z "$(events)" ]
  check "permission queue line ended" queue_line supa-t3 ended
  kill $LISTENER
}

c_unspoken() {
  print "unspoken: the request's file says spoken false until the request is spoken"
  setup
  listener; marker $LISTENER
  perm_hook supa-t3 "Run the tests"
  wait_for 3 has_req
  sleep_s 0.5
  local f=$(req)
  check "in its tab's folder, named by its nonce" [ "${f:h:t}/${f:t}" = "supa-t3/$(jq -r .nonce $f).json" ]
  check "held by a take: spoken false" jq -e '.spoken == false and (.nonce | length) > 0 and .session == "supa-t3"' $f
  local nonce=$(jq -r .nonce $f)
  rm -f $R/recording
  wait_for 5 has "say-start $REQ"
  check "once spoken: spoken true, same nonce" jq -e --arg n $nonce '.spoken == true and .nonce == $n' $f
  answer allow
  finish
  check "then answered" grep -q '"behavior":"allow"' $T/perm.out
  check "nothing left behind" [ -z "$(print $R/pending/*/*(N))" ]
  # A reminder (the listener, on a press or a landing) said it first: the hook doesn't say it again.
  : > $EV
  marker $LISTENER
  perm_hook supa-t3 "Run the tests"
  wait_for 3 has_req
  f=$(req)
  jq -c '.spoken = true' $f > $f.x && mv $f.x $f
  rm -f $R/recording
  sleep_s 1
  check "said by a reminder: not spoken again" ! has "say-start $REQ"
  check "its queue line ended" queue_line supa-t3 ended
  answer deny
  finish
  check "then answered" grep -q '"behavior":"deny"' $T/perm.out
  kill $LISTENER
}

c_background() {
  print "background: a request in a tab in the background plays the waiting tone, and stays unspoken"
  setup
  print -r -- T1 > $T/front   # t1 in front
  perm_hook supa-t3 "Run the tests"
  wait_for 5 has "tone-end"
  check "the tone, not the words" ! has "say-start $REQ"
  check "tone line" queue_line supa-t3 tone
  check "still unspoken: B and X don't answer it" jq -e '.spoken == false' $(req)
  answer allow
  finish
  check "then answered" grep -q '"behavior":"allow"' $T/perm.out
}

c_chatmode() {
  print "chatmode: in desk chat mode (run/desk-mode) the front tab's summary and request play the tone and wait"
  setup
  print -r -- T1 > $T/front   # t1 in front
  print chat > $R/desk-mode   # the listener's chat mode (specs/desk-chat-mode.md, decisions 4 and 9)
  stop_hook supa-t1 "Papa"
  finish
  check "summary: the tone, not the words" [ "$(events | grep -c '^tone-start')" = 1 ]
  check "summary: never played" ! has "play-start Papa"
  check "summary: tone line" queue_line supa-t1 tone
  check "summary: it waits, unheard, for L" [ "$(cat $R/waiting/supa-t1/*.txt(N))" = "Papa" ]
  perm_hook supa-t1 "Run the tests"
  wait_for 5 eval '[ "$(events | grep -c "^tone-end")" = 2 ]'
  check "request: the tone, not the words" ! has "say-start $REQ"
  check "request: still unspoken, so B and X don't answer it" jq -e '.spoken == false' $(req)
  answer allow
  finish
  check "request: then answered" grep -q '"behavior":"allow"' $T/perm.out
  # Anything but "chat" in the file is Mac mode: the front tab speaks as before.
  : > $EV
  print mac > $R/desk-mode
  stop_hook supa-t1 "Quebec"
  finish
  # Papa, still unheard, is folded into it (specs/reply-folding.md).
  check "not chat in the file: spoken in front" eval 'events | grep -q "^play-end .*Quebec"'
  check "not chat in the file: no tone" ! eval 'events | grep -q "^tone-start"'
  # Back in Mac mode (the file removed): spoken in front, as before.
  : > $EV
  rm -f $R/desk-mode
  stop_hook supa-t1 "Romeo"
  finish
  check "Mac mode again: spoken in front" has "play-end Romeo"
  check "Mac mode again: spoke line" queue_line supa-t1 spoke
}

c_dropped() {
  print "dropped: a summary whose waiting file goes before its turn is dropped"
  setup
  STUB_SPEAK_S=2.5 stop_hook supa-t1 "Hotel"
  wait_for 5 has "play-start Hotel"
  stop_hook supa-t2 "India"
  wait_for 5 test -d $R/waiting/supa-t2
  sleep_s 0.5
  rm -rf $R/waiting/supa-t2   # t2's waiting folder removed, as close tab or session-end.sh does
  finish
  check "India never plays" ! has "play-start India"
  check "dropped line" queue_line supa-t2 dropped
}

c_newest() {
  print "newest: only a tab's newest summary is kept; one playing plays to the end"
  setup
  STUB_SPEAK_S=2.5 stop_hook supa-t1 "Juno"
  wait_for 5 has "play-start Juno"
  stop_hook supa-t2 "Kappa"
  wait_for 5 test -d $R/waiting/supa-t2
  sleep_s 0.3
  stop_hook supa-t2 "Lambda"   # a later turn in the same tab, while Kappa is queued
  finish
  check "Kappa never plays" ! has "play-start Kappa"
  check "Kappa dropped" queue_line supa-t2 dropped
  # Kappa waited unheard, so Lambda's summary call folds it (specs/reply-folding.md): the stub's
  # summary is its input, the fold then the turn.
  check "Lambda, with Kappa folded, plays after Juno" order "play-end Juno" "play-start Unheard: Kappa Reply: Lambda"
  check "Lambda's Stop logs the fold and the replaced file" jq -se \
    'map(select(.event == env.STOP_EVENT and .session == "supa-t2" and .fold == "5")) | .[-1].replaced == "5"' $R/hooks.log
  # Same tab, the earlier turn's summary ready last: it finds the newer one and is dropped.
  : > $EV
  stop_hook supa-t3 "Mu DELAY=2"
  sleep_s 0.3
  stop_hook supa-t3 "Nu DELAY=0.2"
  finish
  check "Mu never plays" ! has "play-start Mu"
  check "Mu replaced" queue_line supa-t3 replaced
  check "Nu plays" has "play-end Nu"
  # One playing when a newer one for its tab arrives: it plays to the end, then the newer one.
  : > $EV
  STUB_SPEAK_S=2.5 stop_hook supa-t1 "Xi"
  wait_for 5 has "play-start Xi"
  stop_hook supa-t1 "Omicron"
  finish
  check "Xi not cut off" order "play-start Xi" "play-end Xi" "play-start Omicron"
  check "Xi not killed" ! has "play-killed Xi"
  check "nothing left waiting" [ -z "$(print $R/waiting/supa-t1/*(N))" ]
  # Xi was playing when Omicron's Stop ran, so it is heard and not folded (decision 9).
  check "Omicron alone, Xi not folded" has "play-end Omicron"
  check "logged replaced, skipped playing, no fold" jq -se \
    'map(select(.event == env.STOP_EVENT and .session == "supa-t1" and has("replaced"))) | .[-1] | .skipped == "playing" and (has("fold") | not)' $R/hooks.log
}

c_fold() {
  print "fold: a plain tab's unheard waiting summary goes into its next summary call (specs/reply-folding.md)"
  setup
  print -r -- T1 > $T/front   # t2 in the background: its summary waits, unheard, after its tone
  stop_hook supa-t2 "Alpha found the bug"
  wait_for 5 has "tone-end"
  finish
  check "Alpha waits unheard" [ "$(cat $R/waiting/supa-t2/*.txt(N))" = "Alpha found the bug" ]
  stop_hook supa-t2 "Bravo fixed it"
  finish
  check "the call's input: the unheard summary, then the turn" \
    [ "$(<$T/claude.in)" = $'Unheard: Alpha found the bug\n\nReply: Bravo fixed it' ]
  check "the instructions say how to carry it forward" eval '[[ $(<$T/claude.system) == *"Sometimes the message starts with \"Unheard:\""* ]]'
  # The stub's summary is its input on one line: the blank line between the fold and the turn is two spaces.
  check "one waiting summary, the folded one" [ "$(cat $R/waiting/supa-t2/*.txt(N))" = "Unheard: Alpha found the bug  Reply: Bravo fixed it" ]
  check "logged fold and replaced, the characters" jq -se \
    'map(select(.event == env.STOP_EVENT and .session == "supa-t2")) | .[-1] | .fold == "19" and .replaced == "19" and (has("skipped") | not)' $R/hooks.log
  # A turn with no reply while one waits: the summary call on the fold alone, not "Finished." (decision 9).
  rm -f $T/claude.in
  stop_hook supa-t2 ""
  finish
  check "no reply: the call on the fold alone" [ "$(<$T/claude.in)" = "Unheard: Unheard: Alpha found the bug  Reply: Bravo fixed it" ]
  check "and no why" jq -se 'map(select(.event == env.STOP_EVENT and .session == "supa-t2")) | .[-1] | has("why") | not' $R/hooks.log
  # Nothing waiting: the input is the turn alone, as before.
  rm -rf $R/waiting/supa-t2
  stop_hook supa-t2 "Charlie"
  finish
  check "nothing waiting: the turn alone" [ "$(<$T/claude.in)" = "Charlie" ]
  check "and no fold or replaced logged" jq -se \
    'map(select(.event == env.STOP_EVENT and .session == "supa-t2")) | .[-1] | (has("fold") or has("replaced")) | not' $R/hooks.log
}

c_voiceoff() {
  print "voiceoff: a summary whose tab is no longer a voice tab is dropped"
  setup
  STUB_SPEAK_S=2.5 stop_hook supa-t1 "Kayak"
  wait_for 5 has "play-start Kayak"
  stop_hook supa-t2 "Lemon"
  wait_for 5 test -d $R/waiting/supa-t2
  rm -f $R/voice/supa-t2   # a typed prompt, or "voice off"
  finish
  check "Lemon never plays" ! has "play-start Lemon"
  check "dropped line" queue_line supa-t2 dropped
  # With the voice switch on, a tab with no mark is still a voice tab.
  : > $EV
  : > $R/voice-on
  STUB_SPEAK_S=2.5 stop_hook supa-t1 "Mango"
  wait_for 5 has "play-start Mango"
  stop_hook supa-t2 "Nectar"
  finish
  # Lemon's file stayed after its drop, unheard, so Nectar folds it (specs/reply-folding.md).
  check "switch on: Nectar plays, with Lemon folded" has "play-end Unheard: Lemon Reply: Nectar"
}

c_bargein() {
  print "bargein: a pkill of speechProcessPattern stops the playing summary, not the queued one"
  setup
  STUB_SPEAK_S=4 stop_hook supa-t1 "Juliet"
  wait_for 5 has "play-start Juliet"
  STUB_SPEAK_S=1 stop_hook supa-t2 "Kilo"
  sleep_s 1
  # The listener's pkill -f speechProcessPattern, limited to this copy's processes so live speech is untouched.
  local pids=() p
  for p in $(pgrep -f $PATTERN); do [[ $(ps -o command= -p $p) == *$T/* ]] && pids+=($p); done
  local waiters=$(pgrep -f "$M/hooks/stop.sh" | wc -l | tr -d ' ')
  check "the pattern matches the speech" [ ${#pids} -gt 0 ]
  check "the pattern misses both hooks" [ -z "$(for p in $pids; do ps -o command= -p $p; done | grep hooks/)" ]
  kill $pids
  finish
  check "Juliet stopped" has "play-killed Juliet"
  check "Kilo then played" has "play-end Kilo"
  check "Juliet stays waiting" [ -n "$(print $R/waiting/supa-t1/*(N))" ]
  check "both hooks were running at the kill" [ $waiters -ge 2 ]
}

c_settle() {
  print "settle: the last look before va-speak waits out a take that began after the turn"
  setup
  listener
  marker $LISTENER
  ( sleep_s 1.2; rm -f $R/recording ) &
  local out=$(/bin/zsh -fc "source $M/config.sh; START=\$EPOCHREALTIME; source $M/bin/va-queue.sh
    t0=\$EPOCHREALTIME; vq_settle true; print \$(( EPOCHREALTIME - t0 )) \$?")
  check "it waited for the take" [ $(( ${out% *} > 1 )) = 1 ]
  marker $LISTENER
  ( sleep_s 0.5; rm -f $R/recording ) &
  out=$(/bin/zsh -fc "source $M/config.sh; START=\$EPOCHREALTIME; source $M/bin/va-queue.sh; vq_settle false; print \$?")
  check "then asks again whether it is wanted" [ "$out" = 1 ]
  kill $LISTENER
}

c_guard() {
  print "guard: while run/speaker-guard exists nothing plays on the Mac, held not dropped, with no listener running; not in Mac mode's queue"
  setup
  # No listener: the guard file has no pid check (specs/controller-lock.md, D6).
  print -r -- '{"pid":1}' > $R/speaker-guard
  stop_hook supa-t1 "Golf"
  sleep_s 2
  check "a summary waits while the guard is on" [ -z "$(events)" ]
  local removed=$EPOCHREALTIME
  rm -f $R/speaker-guard
  finish
  check "plays once the guard goes" after "play-start Golf" $removed
  check "waited for guard" waited supa-t1 guard 1.5
  check "waited_for's keys" jq -se 'map(select(.kind == "queue" and .session == "supa-t1")) | .[0].waited_for | keys
    == ["ahead", "guard", "hold", "paused", "recording", "speech"]' $R/speak.log
  # A permission request waits too.
  : > $EV
  print -r -- '{"pid":1}' > $R/speaker-guard
  perm_hook supa-t3 "Run the tests"
  sleep_s 2
  check "a request waits too" ! has "say-start $REQ"
  rm -f $R/speaker-guard
  wait_for 5 has "say-end $REQ"
  answer allow
  finish
  check "then is said" has "say-end $REQ"
  check "it waited for guard" waited supa-t3 guard 1.5
  # Past its deadline it gives up as at any deadline, its waiting file kept for after the unlock.
  : > $EV
  print -r -- '{"pid":1}' > $R/speaker-guard
  VA_QUEUE_SUMMARY_CAP_S=2 stop_hook supa-t1 "Hotel"
  finish
  check "gave up line" queue_line supa-t1 "gave up"
  check "never played" [ -z "$(events)" ]
  check "Hotel stays waiting" grep -qx Hotel $R/waiting/supa-t1/*.txt(N)
  # va-speak itself plays nothing here, whoever runs it, keeping its --waiting files.
  : > $R/speak.log
  mkdir -p $R/waiting/supa-t2; print -r -- India > $R/waiting/supa-t2/1.txt
  local out rc
  out=$(/bin/zsh $M/bin/va-speak summary India supa-t2 --waiting $R/waiting/supa-t2/1.txt); rc=$?
  check "va-speak: nothing played" [ -z "$(events)" ]
  check "its stopped line" [ "$out" = "stopped - - -" ]
  check "exit 143" [ $rc = 143 ]
  check "the waiting file kept" [ -f $R/waiting/supa-t2/1.txt ]
  check "speak.log: stopped by the guard" jq -se 'map(select(.kind == "summary")) | .[0].result == "stopped"
    and .[0].reason == "speaker guard"' $R/speak.log
  out=$(/bin/zsh $M/bin/va-speak short "Listener restarted."); rc=$?
  check "short speech too" [ -z "$(events)" ]
  check "... exit 143" [ $rc = 143 ]
  # vq_settle fails under the guard, at once or when it comes on during the wait.
  out=$(/bin/zsh -fc "source $M/config.sh; START=\$EPOCHREALTIME; source $M/bin/va-queue.sh; vq_settle true; print \$?")
  check "settle fails while guarded" [ "$out" = 1 ]
  rm -f $R/speaker-guard
  listener; marker $LISTENER
  ( sleep_s 0.5; print -r -- '{"pid":1}' > $R/speaker-guard ) &
  out=$(/bin/zsh -fc "source $M/config.sh; START=\$EPOCHREALTIME; source $M/bin/va-queue.sh
    t0=\$EPOCHREALTIME; vq_settle true; print \$? \$(( EPOCHREALTIME - t0 ))")
  check "settle fails when the guard comes on during its wait" [ "${out%% *}" = 1 ]
  check "... at once, not at the take's end" [ $(( ${out#* } < 1.5 )) = 1 ]
  kill $LISTENER
  rm -f $R/recording
  # va-play: held, then nothing played past its deadline.
  : > $EV
  VA_QUEUE_SUMMARY_CAP_S=2 play "Tone"
  wait $PLAY; rc=$?
  check "va-play: nothing played" [ -z "$(events)" ]
  check "exit 75" [ $rc = 75 ]
  check "waited for guard" waited supa-t3 guard 1.5
  # The guard coming on while va-play's command plays stops it, as a take does.
  rm -f $R/speaker-guard
  : > $EV
  STUB_SPEAK_S=4 play "Tone"
  wait_for 5 has "say-start Tone"
  print -r -- '{"pid":1}' > $R/speaker-guard
  wait $PLAY; rc=$?
  check "va-play: the guard stops its command" has "say-killed Tone"
  check "... with the command's status" [ $rc = 143 ]
  check "... and says so" grep -q "the speaker guard came on" $T/play.err
  # The guard coming on during a summary's intro: the summary itself never plays, and the request the
  # run marked spoken is unmarked, so B and X can't answer it unheard (the landing review's 1 and 2).
  rm -f $R/speaker-guard
  : > $EV
  : > $R/speak.log
  mkdir -p $R/pending/supa-t2
  jq -nc '{nonce: "n1", session: "supa-t2", text: "Run the tests?", spoken: false}' > $R/pending/supa-t2/n1.json
  ( sleep_s 0.4; print -r -- '{"pid":1}' > $R/speaker-guard ) &
  out=$(VA_SPEAK_SPOKEN_MARK=$R/pending/supa-t2/n1.json /bin/zsh $M/bin/va-speak summary Kilo supa-t2 --intro "Tab two."); rc=$?
  check "the intro, said before the guard" has "say-end Tab two."
  check "then the summary plays nothing" ! has "play-start Kilo"
  check "... its stopped line" [ "$out" = "stopped - - -" ]
  check "... exit 143" [ $rc = 143 ]
  check "the request unmarked again" jq -e '.spoken == false' $R/pending/supa-t2/n1.json
  rm -rf $R/pending/supa-t2
  # Mac mode: the queue doesn't hold on the guard (the phone has the item); here the stub bridge
  # fails (curl exits 7), so va-speak falls back to playing here, and its own check holds that. A
  # fake HOME's keys file, so the copy's va-speak never reads the real one's bridge token.
  print -r -- '{"pid":1}' > $R/speaker-guard
  : > $EV
  : > $R/speak.log
  mkdir -p $R/remote; : > $R/remote/active
  mkdir -p $T/home/.config/voice-actions; print -r -- 'VA_BRIDGE_TOKEN=test' > $T/home/.config/voice-actions/env
  local t0=$EPOCHREALTIME
  HOME=$T/home stop_hook supa-t1 "Juliet"
  finish
  check "Mac mode: no wait on the guard" ! waited supa-t1 guard 0.5
  check "... reached va-speak soon" jq -se 'map(select(.kind == "summary" and .result == "failed")) | length == 1' $R/speak.log
  check "the failed POST's fallback held" jq -se 'map(select(.kind == "summary" and .reason == "speaker guard")) | length == 1' $R/speak.log
  check "never played here" [ -z "$(events)" ]
  # Hotel, unheard, is folded into it (specs/reply-folding.md).
  check "Juliet stays waiting" grep -q Juliet $R/waiting/supa-t1/*.txt(N)
  # A local va-play command plays on the Mac whatever the mode: in Mac mode the guard ends it at once,
  # so it never holds the queue's head ahead of the phone's items.
  : > $EV
  : > $R/speak.log
  t0=$EPOCHREALTIME
  play "Tone"
  wait $PLAY; rc=$?
  check "Mac mode: a local va-play command plays nothing" [ -z "$(events)" ]
  check "... exit 75" [ $rc = 75 ]
  check "... at once" [ $(( EPOCHREALTIME - t0 < 2 )) = 1 ]
  check "... its queue line" queue_line supa-t3 guarded
  # va-play carrying va-speak (the switch back's playback, a hand-run va-speak) isn't held: its item
  # goes on to va-speak, for the phone (here the stub bridge fails, and va-speak's own check holds it).
  : > $R/speak.log
  HOME=$T/home ZMX_SESSION=supa-t3 /bin/zsh $M/bin/va-play $M/bin/va-speak short "Mike" > /dev/null 2> $T/play.err
  check "Mac mode: va-play's va-speak not held" queue_line supa-t3 played
  check "... no wait on the guard" ! waited supa-t3 guard 0.5
  check "... reached the phone's POST" jq -se 'map(select(.kind == "short" and .result == "failed")) | length == 1' $R/speak.log
  check "... nothing played here" [ -z "$(events)" ]
  rm -rf $R/remote $R/speaker-guard
  # The drop's own stop (the listener's barge-in at the guard, a TERM) unmarks a request the run
  # marked; a press's barge-in, with no guard, leaves the mark as before.
  mkdir -p $R/pending/supa-t2
  local mark=$R/pending/supa-t2/n2.json sp
  jq -nc '{nonce: "n2", session: "supa-t2", text: "Push?", spoken: false}' > $mark
  : > $EV
  VA_SPEAK_SPOKEN_MARK=$mark STUB_SPEAK_S=1.5 /bin/zsh $M/bin/va-speak short "Lima" > /dev/null & sp=$!
  wait_for 5 has "say-start Lima"
  check "marked spoken as it plays" jq -e '.spoken == true' $mark
  print -r -- '{"pid":1}' > $R/speaker-guard
  kill -TERM $sp; wait $sp
  check "the drop's stop unmarks it" jq -e '.spoken == false' $mark
  rm -f $R/speaker-guard
  : > $EV
  VA_SPEAK_SPOKEN_MARK=$mark STUB_SPEAK_S=1.5 /bin/zsh $M/bin/va-speak short "Lima" > /dev/null & sp=$!
  wait_for 5 has "say-start Lima"
  kill -TERM $sp; wait $sp
  check "a press's stop, no guard: still spoken" jq -e '.spoken == true' $mark
  # The intro stopped while the guard is on: the summary never plays, and the request is unmarked.
  jq -nc '{nonce: "n2", session: "supa-t2", text: "Push?", spoken: false}' > $mark
  : > $EV
  VA_SPEAK_SPOKEN_MARK=$mark STUB_SPEAK_S=1.5 /bin/zsh $M/bin/va-speak summary November supa-t2 --intro "Tab three." > $T/sp.out & sp=$!
  wait_for 5 has "say-start Tab three."
  print -r -- '{"pid":1}' > $R/speaker-guard
  pkill -TERM -f "bin/va-speak short Tab three"
  wait $sp; rc=$?
  check "the intro stopped: the summary plays nothing" ! has "play-start November"
  check "... exit 143" [ $rc = 143 ]
  check "... and the request unmarked" jq -e '.spoken == false' $mark
  rm -rf $R/pending/supa-t2 $R/speaker-guard
}

c_cap() {
  print "cap: an item held past its cap gives up"
  setup
  listener; marker $LISTENER
  local t0=$EPOCHREALTIME
  VA_QUEUE_SUMMARY_CAP_S=3 stop_hook supa-t1 "Lima"
  finish
  local took=$(( EPOCHREALTIME - t0 ))
  check "gave up line" queue_line supa-t1 "gave up"
  check "after about 3 s" [ $(( took > 2.8 && took < 5 )) = 1 ]
  check "never played" [ -z "$(events)" ]
  check "Lima stays waiting" [ -n "$(print $R/waiting/supa-t1/*(N))" ]
  VA_QUEUE_PERMISSION_CAP_S=2 perm_hook supa-t3 "Push"
  wait_for 6 queue_line supa-t3 "gave up"
  check "permission gave up line" queue_line supa-t3 "gave up"
  check "the hook still waits" has_req
  answer allow
  finish
  check "then answered" grep -q '"behavior":"allow"' $T/perm.out
  check "never spoken" [ -z "$(events)" ]
  kill $LISTENER
}

c_log() {
  print "log: speak.log and hooks.log get the queue's fields"
  setup
  print -r -- T1 > $T/front   # t1 in front: t1 speaks, t2 plays the tone
  stop_hook supa-t1 "Mike"
  sleep_s 0.2
  stop_hook supa-t2 "November"
  finish
  check "spoke line" queue_line supa-t1 spoke
  check "tone line" queue_line supa-t2 tone
  check "the tone after Mike" order "play-end Mike" "tone-start /System/Library/Sounds/Glass.aiff"
  check "fields" jq -se 'map(select(.kind == "queue")) | length == 2 and all(.[]; has("at") and .item == "summary"
    and has("queued_at") and (.waited_s | type) == "number"
    and (.waited_for | keys) == ["ahead", "guard", "hold", "paused", "recording", "speech"])' $R/speak.log
  check "hooks.log queue_s" jq -se 'map(select(.event == env.STOP_EVENT and has("queue_s"))) | length == 2' $R/hooks.log
}

play() {  # play <text> [<then>]: bin/va-play running the say stub (by its path: never a real say), from tab t3, in
  # the background; its stderr in play.err. With <then>, a script that says <text> and then <then>.
  local cmd=($T/stubs/say "$1")
  [[ -n ${2-} ]] && cmd=(/bin/zsh -fc "$T/stubs/say $1; $T/stubs/say $2")
  ZMX_SESSION=supa-t3 /bin/zsh $M/bin/va-play $cmd 2> $T/play.err &
  PLAY=$!
}

c_play() {
  print "play: va-play's sound takes a turn in the queue: after a summary playing, before one queued, never in a take"
  setup
  STUB_SPEAK_S=2.5 stop_hook supa-t1 "Oscar"
  wait_for 5 has "play-start Oscar"
  STUB_SPEAK_S=1 play "Tone"
  wait $PLAY; local rc=$?
  finish
  check "it waits for the summary playing" order "play-start Oscar" "play-end Oscar" "say-start Tone" "say-end Tone"
  check "no overlap" no_overlap
  check "the command's exit status" [ $rc = 0 ]
  check "waited for speech" waited supa-t3 speech 1
  check "its queue line" jq -se 'map(select(.kind == "queue" and .item == "play")) | length == 1 and .[0].session == "supa-t3"
    and .[0].result == "played" and (.[0].waited_s | type) == "number"
    and (.[0].waited_for | keys) == ["ahead", "guard", "hold", "paused", "recording", "speech"]' $R/speak.log
  # A summary queued behind it waits until its command ends.
  : > $EV
  : > $R/speak.log
  STUB_SPEAK_S=2.5 play "Tone"
  wait_for 5 has "say-start Tone"
  STUB_SPEAK_S=1 stop_hook supa-t1 "Papa"
  wait $PLAY
  finish
  check "a summary waits for the command" order "say-start Tone" "say-end Tone" "play-start Papa" "play-end Papa"
  check "no overlap" no_overlap
  check "the summary waited for speech" waited supa-t1 speech 1.5
  # A live take holds it; a take that starts while it plays stops it, a script's sounds included.
  : > $EV
  : > $R/speak.log
  listener; marker $LISTENER
  STUB_SPEAK_S=4 play "Tone" "Second"
  sleep_s 2
  check "nothing plays during a take" [ -z "$(events)" ]
  local removed=$EPOCHREALTIME
  rm -f $R/recording
  wait_for 5 has "say-start Tone"
  check "plays after the take" after "say-start Tone" $removed
  marker $LISTENER
  wait $PLAY; rc=$?
  check "a take stops it" has "say-killed Tone"
  sleep_s 0.5
  check "and the rest of its script" ! has "say-start Second"
  check "with the command's status" [ $rc = 143 ]
  check "and says so" grep -q "a take started" $T/play.err
  check "waited for recording" waited supa-t3 recording 1.5
  # Past its deadline it plays nothing.
  : > $EV
  : > $R/speak.log
  VA_QUEUE_SUMMARY_CAP_S=2 play "Tone"
  wait $PLAY; rc=$?
  check "past its deadline: never played" [ -z "$(events)" ]
  check "exit 75" [ $rc = 75 ]
  check "and says so" grep -q "nothing played" $T/play.err
  check "gave up line" queue_line supa-t3 "gave up"
  kill $LISTENER
}

c_tags() {
  print "tags: a tag heard in the persona's recent summaries is kept; an excluded one is still dropped"
  setup
  # The persona in personas/local/, this machine's own, which the Stop hook looks in first.
  mkdir -p $M/personas/local
  print -r -- "Plum." > $M/personas/local/plum.md
  print -r -- $'VA_AGENT=claude\nVA_VOICE_DEFAULT=say\nVA_PERSONA=plum' > $M/config.local.sh
  # plum's last summaries: [pause] said, [softly] said and [sighs] left waiting.
  { jq -nc '{event: "Stop", persona: "plum", say: "Old news. [pause] More."}'
    jq -nc '{event: "Stop", persona: "plum", say: "[softly] Old news."}'
    jq -nc '{event: "Stop", persona: "plum", waiting: "Older [sighs] news."}' } > $R/hooks.log
  stop_hook supa-t1 "[Softly] It works. [pause] Well [sighs] push it? [engine purrs]"
  finish
  check "the persona's file found in personas/local/" jq -se \
    'map(select(.event == env.STOP_EVENT and .session == "supa-t1")) | .[-1].persona == "plum"' $R/hooks.log
  check "the recent tags kept, the purr dropped" jq -se --arg s "[Softly] It works. [pause] Well [sighs] push it?" \
    'map(select(.event == env.STOP_EVENT and .session == "supa-t1")) | .[-1].say == $s' $R/hooks.log
  check "and logged as tags_excluded" jq -se \
    'map(select(.event == env.STOP_EVENT and .session == "supa-t1")) | .[-1].tags_excluded == "[engine purrs]"' $R/hooks.log
}

c_tagsexclude() {
  print "tagsexclude: a tag with a word from VA_TAGS_EXCLUDED is dropped, whatever its case, and logged"
  setup
  stop_hook supa-t1 "[Engine purring] It works. [laughs] Push it? [PURRS]  [motor purr] Done."
  finish
  check "the purrs dropped, the rest kept, spacing collapsed" jq -se --arg s "It works. [laughs] Push it? Done." \
    'map(select(.event == env.STOP_EVENT)) | .[-1].say == $s' $R/hooks.log
  check "and logged as tags_excluded" jq -se --arg t "[Engine purring] [PURRS] [motor purr]" \
    'map(select(.event == env.STOP_EVENT)) | .[-1].tags_excluded == $t' $R/hooks.log
  # config.local.sh overrides the list: purr is kept, sighs dropped.
  print -r -- 'VA_TAGS_EXCLUDED=(sigh)' >> $M/config.local.sh
  stop_hook supa-t1 "[engine purrs] Next. [Sighs] Again."
  finish
  check "a machine's own list replaces it" jq -se --arg s "[engine purrs] Next. Again." \
    'map(select(.event == env.STOP_EVENT)) | .[-1].say == $s' $R/hooks.log
  check "and logs the one it dropped" jq -se \
    'map(select(.event == env.STOP_EVENT)) | .[-1].tags_excluded == "[Sighs]"' $R/hooks.log
}

c_context() {
  print "context: a summary warns once as the context passes 250 and 450 thousand, and again after it shrinks"
  setup
  local tr=$T/transcript.jsonl
  # One turn at a time, in front: a transcript whose last reply's context is <tokens> (its input,
  # cache and output), then a larger subagent reply and a synthetic one, which don't count.
  # With Copilot: the turn's last main-agent usage record (input plus output), then a subagent's
  # larger one, which doesn't count (common.sh's context_size); the hook detached, waited for.
  ctx_stop() {
    if [[ $AGENT == copilot ]]; then
      copilot_stop "$(copilot_events "$2" \
        "$(jq -nc --argjson n $1 '{type: "session.usage_record", data: {usage: {inputTokens: ($n - 10), outputTokens: 10,
           cacheReadTokens: ($n - 1000), interactionType: "conversation-agent", maxPromptTokens: 1000000}}}')" \
        "$(jq -nc '{type: "session.usage_record", agentId: "sub-1", data: {usage: {inputTokens: 900000, outputTokens: 1,
           interactionType: "conversation-agent"}}}')")" |
        ZMX_SESSION=${CTX_TAB:-supa-t1} /bin/zsh $M/hooks/stop.sh agentStop
      finish
      return
    fi
    { jq -nc --argjson n $1 '{type: "assistant", message: {model: "claude-opus-5-5",
        usage: {input_tokens: 2, cache_creation_input_tokens: 1000, cache_read_input_tokens: ($n - 1012), output_tokens: 10}}}'
      jq -nc '{type: "assistant", isSidechain: true, message: {model: "claude-opus-5-5", usage: {input_tokens: 900000}}}'
      jq -nc '{type: "assistant", message: {model: "<synthetic>", usage: {input_tokens: 0}}}' } > $tr
    jq -nc --arg m "$2" --arg cwd $CWD --arg t $tr '{hook_event_name: "Stop", cwd: $cwd, last_assistant_message: $m, transcript_path: $t}' |
      ZMX_SESSION=${CTX_TAB:-supa-t1} /bin/zsh $M/hooks/stop.sh
  }
  ctx_stop 100000 "One."; ctx_stop 260000 "Two."; ctx_stop 300000 "Three."; ctx_stop 500000 "Four."
  ctx_stop 20000 "Five."; ctx_stop 600000 "Six."
  check "each Stop line logs the context" jq -se '[.[] | select(.event == env.STOP_EVENT) | .context] == ["100000","260000","300000","500000","20000","600000"]' $R/hooks.log
  check "the warnings come once, after the summary, and again after it shrinks" jq -se '[.[] | select(.event == env.STOP_EVENT) | .say] == [
    "One.", "Two. Context is past 250 thousand tokens.", "Three.", "Four. Context is past 450 thousand tokens.",
    "Five.", "Six. Context is past 450 thousand tokens."]' $R/hooks.log
  check "the tab keeps the largest size warned of" [ "$(<$R/tmp/supa-t1/context)" = 450000 ]
  # A coordinator's tab: prompt.sh tells it of 250k and handoff.sh hands it off past 450k, so its
  # summary has no line for either; on Copilot too, since VA-98's coordinator_tab knows its
  # coordinators (specs/archive/copilot-coordinator-context.md).
  : > $R/hooks.log
  export CTX_TAB=supa-t2 VA_IS_COORDINATOR=1
  ctx_stop 100000 "One."; ctx_stop 260000 "Two."; ctx_stop 300000 "Three."; ctx_stop 500000 "Four."
  export VA_IS_COORDINATOR=0; unset CTX_TAB
  check "coordinator: the context still logged" jq -se '[.[] | select(.event == env.STOP_EVENT) | .context] == ["100000","260000","300000","500000"]' $R/hooks.log
  check "coordinator: no 250k line, nor a 450k one" jq -se '[.[] | select(.event == env.STOP_EVENT) | .say] == [
    "One.", "Two.", "Three.", "Four."]' $R/hooks.log
  check "coordinator: logged once per size, as no line" jq -se '[.[] | select(.event == env.STOP_EVENT) | .context_line // ""] == ["", "coordinator: none", "", "coordinator: none"]' $R/hooks.log
}

c_worker() {
  print "worker: a background session (CLAUDE_JOB_DIR) runs no hook under a tab's name; a tab's hooks run as before"
  setup
  # va-start's stand-in records that it ran.
  print -r -- $'#!/bin/zsh -f\n: > '$T/va-start.ran > $M/bin/va-start
  mkdir -p $R/waiting/supa-t1; : > $R/waiting/supa-t1/kept
  local out=
  # as_worker <hook> <event> [<jq fields>]: the hook as a worker carrying t1's name, as the background
  # service's stale ZMX_SESSION does; its output is added to out.
  as_worker() {
    out+=$(jq -nc --arg cwd $CWD --arg e $2 "{hook_event_name: \$e, cwd: \$cwd${3:+, $3}}" |
      CLAUDE_JOB_DIR=$T/jobs/570e977d ZMX_SESSION=supa-t1 /bin/zsh $M/hooks/$1)
  }
  as_worker prompt.sh UserPromptSubmit 'prompt: "Reply OK."'   # switch off: a typed prompt removes the mark
  check "switch off: its prompt keeps the tab's mark" test -f $R/voice/supa-t1
  : > $R/voice-on
  as_worker session-start.sh SessionStart 'source: "startup"'
  check "SessionStart starts no listener" [ ! -e $T/va-start.ran ]
  as_worker prompt.sh UserPromptSubmit 'prompt: "Reply OK."'
  as_worker pretool.sh PreToolUse 'tool_name: "Bash"'
  as_worker stop.sh Stop 'last_assistant_message: "Quebec"'
  jq -nc --arg cwd $CWD '{hook_event_name: "PermissionRequest", cwd: $cwd, tool_name: "Bash", tool_input: {description: "Push"}}' |
    CLAUDE_JOB_DIR=$T/jobs/570e977d ZMX_SESSION=supa-t1 /bin/zsh $M/hooks/permission.sh > $T/perm.out &
  wait_for 5 idle
  check "PermissionRequest steps aside at once" idle
  check "and leaves no request" ! has_req
  as_worker session-end.sh SessionEnd 'reason: "other"'
  check "SessionEnd keeps the tab's mark" test -f $R/voice/supa-t1
  check "and its waiting summary" test -f $R/waiting/supa-t1/kept
  check "no hook printed anything" [ -z "$out$(<$T/perm.out)" ]
  check "no hooks.log line" [ ! -s $R/hooks.log ]
  check "no summary call" [ ! -e $T/claude.calls ]
  check "nothing played" [ -z "$(events)" ]
  # The same in a tab, with no CLAUDE_JOB_DIR.
  jq -nc '{hook_event_name: "SessionStart", source: "startup"}' | ZMX_SESSION=supa-t2 /bin/zsh $M/hooks/session-start.sh
  check "a tab's SessionStart starts the listener" test -e $T/va-start.ran
  stop_hook supa-t2 "Romeo"
  finish
  check "a tab's summary call" [ -s $T/claude.calls ]
  check "plays" has "play-end Romeo"
  check "and logs its Stop line" jq -se 'map(select(.event == env.STOP_EVENT and .session == "supa-t2")) | length == 1' $R/hooks.log
}

c_block() {
  print "block: a reply whose last paragraph starts with **Spoken:** speaks that text as written, with no summary call"
  setup
  # A table above it, the block over two lines with a backtick, and trailing blank lines.
  stop_hook supa-t1 $'Done.\n\n| test | result |\n|---|---|\n| all | pass |\n\n**Spoken:** Tests pass,\nthe `fix` is in.\n\n  \n'
  finish
  check "no summary call" [ ! -e $T/claude.calls ]
  check "the Stop line says the block's text" jq -se --arg s "Tests pass, the fix is in." \
    'map(select(.event == env.STOP_EVENT and .session == "supa-t1")) | length == 1 and .[0].say == $s' $R/hooks.log
  check "and logs the skipped call and the block's words" jq -se \
    'map(select(.event == env.STOP_EVENT)) | .[0].spoken_block == "summary call skipped" and .[0].words == "6"' $R/hooks.log
  check "plays" has "play-end Tests pass, the fix is in."
}

c_noblock() {
  print "noblock: a label in an earlier paragraph, or with nothing after it, is no block: the summary call runs as before"
  setup
  stop_hook supa-t1 $'**Spoken:** Early.\n\nMore after.'
  finish
  stop_hook supa-t2 $'Text.\n\n**Spoken:**  \n'
  finish
  check "two summary calls" [ "$(wc -l < $T/claude.calls 2>/dev/null | tr -d ' ')" = 2 ]
  check "each Stop line says the summary, with no block logged" jq -se \
    '[.[] | select(.event == env.STOP_EVENT)] | length == 2 and all(.[]; has("spoken_block") | not)
      and (.[0].say | contains("More after.")) and (.[1].say | contains("Text."))' $R/hooks.log
}
c_quiet() {
  print "quiet: a reply whose last paragraph starts with **Quiet:** is neither spoken nor queued nor dinged, and keeps the tab's waiting summary"
  setup
  # va-visual's stand-in records each run.
  visual_stub() { print -r -- $'#!/bin/zsh -f\nprint run >> '$T/visual.runs > $M/bin/va-visual }
  played_like() { events | grep -E '^(play|say|tone)-start' | grep -q -- "$1" }
  quiet_line() {  # quiet_line <session> <text>: one Stop line, with only the quiet field beside the usual ones
    jq -se --arg s $1 --arg q "$2" 'map(select(.event == env.STOP_EVENT and .session == $s and has("quiet")))
      | length == 1 and .[0].quiet == $q and (.[0] | keys - ["at", "event", "session", "quiet"] | length == 0)' $R/hooks.log
  }
  # In the background: an earlier spoken block's tone plays and it waits, unheard; then a quiet turn.
  print -r -- T2 > $T/front
  stop_hook supa-t1 $'Done.\n\n**Spoken:** The fix is in.'
  wait_for 5 has "tone-end"
  finish
  visual_stub
  stop_hook supa-t1 $'Worker started.\n\n**Quiet:** Worker `fix-a` started,\ntests next.\n\n  \n'
  finish
  check "background: one tone, the earlier block's" [ "$(events | grep -c '^tone-start')" = 1 ]
  check "nothing spoken" ! played_like 'Worker'
  check "the earlier summary still waits" [ "$(waiting_texts)" = "The fix is in." ]
  check "no summary call" [ ! -e $T/claude.calls ]
  check "no va-visual run" [ ! -e $T/visual.runs ]
  check "the Stop line: quiet, with the line's text" quiet_line supa-t1 'Worker `fix-a` started, tests next.'
  check "the queue line: quiet" queue_line supa-t1 quiet
  check "last.json written" jq -e '.session == "supa-t1"' $R/last.json
  # In front, with an older summary still waiting unheard: nothing plays, and no tone.
  setup
  visual_stub
  print -r -- T1 > $T/front
  mkdir -p $R/waiting/supa-t1; print -r -- "An unheard decision." > $R/waiting/supa-t1/1.5.txt
  stop_hook supa-t1 $'**Quiet:** Review started.'
  finish
  check "front: nothing played" [ -z "$(events)" ]
  check "no summary call" [ ! -e $T/claude.calls ]
  check "no va-visual run" [ ! -e $T/visual.runs ]
  check "the older waiting summary kept, and no new one" [ "$(waiting_texts)" = "An unheard decision." ]
  check "the Stop line: quiet" quiet_line supa-t1 "Review started."
  # A label in an earlier paragraph is no marker; a bare label is quiet.
  setup
  print -r -- T1 > $T/front
  stop_hook supa-t1 $'**Quiet:** Early.\n\nMore after.'
  finish
  print -r -- T2 > $T/front
  stop_hook supa-t2 $'Text.\n\n**Quiet:**  \n'
  finish
  check "earlier paragraph: one summary call" [ "$(wc -l < $T/claude.calls 2>/dev/null | tr -d ' ')" = 1 ]
  check "and its summary spoken" jq -se 'map(select(.event == env.STOP_EVENT and .session == "supa-t1"))
    | length == 1 and (.[0] | has("quiet") | not) and (.[0].say | contains("More after."))' $R/hooks.log
  check "bare label: quiet, its text empty" quiet_line supa-t2 ""
  check "and nothing of it played" ! played_like 'Text\.'
}

c_notice() {
  print "notice: with the voice switch off, a worker's message or idle notice keeps the voice mark; a typed prompt removes it"
  setup
  print -rn -- "Earlier take." > $R/voice/supa-t1
  prompt_hook() {  # prompt_hook <session> <prompt>: the UserPromptSubmit hook; its output added to prompt.out
    jq -nc --arg p "$2" --arg cwd $CWD '{hook_event_name: "UserPromptSubmit", cwd: $cwd, prompt: $p}' |
      ZMX_SESSION=$1 /bin/zsh $M/hooks/prompt.sh >> $T/prompt.out
  }
  : > $T/prompt.out
  prompt_hook supa-t1 $'<cross-session-message from="hook-map">\nThe report.\n</cross-session-message>'
  check "a message keeps the mark as it was" [ "$(cat $R/voice/supa-t1 2>/dev/null)" = "Earlier take." ]
  prompt_hook supa-t1 '[Cross-session idle notice] hook-map is idle: Done.'
  check "so does a notice" [ "$(cat $R/voice/supa-t1 2>/dev/null)" = "Earlier take." ]
  check "logged as message and notice" jq -se \
    '[.[] | select(.event == "UserPromptSubmit" and .session == "supa-t1") | .prompt] == ["message", "notice"]' $R/hooks.log
  check "both get the one-question context" jq -se \
    'length == 2 and all(.[]; .hookSpecificOutput.additionalContext | length > 0)' $T/prompt.out
  prompt_hook supa-t1 "Typed."
  check "a typed prompt still removes the mark" [ ! -e $R/voice/supa-t1 ]
  # No mark and the switch off: the hook does nothing.
  prompt_hook supa-t4 '[Cross-session idle notice] hook-map is idle: Done.'
  check "no mark: no mark written" [ ! -e $R/voice/supa-t4 ]
  check "nor a log line" jq -se 'all(.[]; .session != "supa-t4")' $R/hooks.log
  check "nor any output past the first two" jq -se 'length == 2' $T/prompt.out
}

# no_earlier <prompt file>: the file as a call with no persona lines gets it, without its "Earlier
# exchanges:" rule (hooks/stop.sh, AO-78; specs/persona-remarks-split.md).
no_earlier() { grep -vF -- '- Sometimes the message starts with "Earlier exchanges:"' $1 }
persona_setup() {  # persona_setup <name> [<file's text>]: a fresh copy with VA_PERSONA=<name>, its file in personas/local/
  setup
  print -r -- "VA_AGENT=$AGENT"$'\nVA_VOICE_DEFAULT=say\nVA_PERSONA='$1 > $M/config.local.sh
  [[ -n ${2-} ]] && { mkdir -p $M/personas/local; print -r -- "$2" > $M/personas/local/$1.md }
  return 0
}
BLOCK_REPLY=$'Landed.\n\n| step | done |\n|---|---|\n\n**Spoken:** Tests pass, the `fix` is in. Shall I push it?'
BLOCK_TEXT="Tests pass, the fix is in. Shall I push it?"
block_stop() { jq -se 'map(select(.event == env.STOP_EVENT and .session == "supa-t1")) | length == 1 and ('"$1"')' $R/hooks.log }

c_rewrite() {
  print "rewrite: with a persona, a block goes through one rewrite call (prompts/rewrite.md, the shared speech guidance, the persona, then on say the plain file), whose output is spoken"
  persona_setup plum "Plum's rules."
  print -r -- "Rewritten in the persona." > $T/claude.reply
  stop_hook supa-t1 $BLOCK_REPLY
  finish
  check "one call" [ "$(wc -l < $T/claude.calls 2>/dev/null | tr -d ' ')" = 1 ]
  check "its system prompt: rewrite.md, the shared speech guidance, the persona's file, then the plain file (say)" \
    [ "$(<$T/claude.system)" = "$(no_earlier $M/prompts/rewrite.md)"$'\n\n'"$(<$M:h/shared/prompts/speech.md)"$'\n\n'"Plum's rules."$'\n\n'"$(<$M/prompts/speech-plain.md)" ]
  check "its input: the block" [ "$(<$T/claude.in)" = "$BLOCK_TEXT" ]
  check "the Stop line says the rewrite" block_stop '.[0].say == "Rewritten in the persona."'
  check "and logs the rewrite, its time, the block's words and the persona" block_stop \
    '.[0] | .spoken_block == "rewritten" and (.rewrite_s | test("^[0-9]+\\.[0-9]$")) and .words == "10"
      and .persona == "plum" and (has("why") | not)'
  check "plays" has "play-end Rewritten in the persona."
}

c_rewritefail() {
  print "rewritefail: a failing rewrite call speaks the block as written, and the log says why"
  persona_setup plum "Plum's rules."
  : > $T/claude.fail
  stop_hook supa-t1 $BLOCK_REPLY
  finish
  check "one call" [ "$(wc -l < $T/claude.calls 2>/dev/null | tr -d ' ')" = 1 ]
  check "the Stop line says the block as written" block_stop '.[0].say == "'"$BLOCK_TEXT"'"'
  check "and logs the failure and why" block_stop \
    '.[0] | .spoken_block == "rewrite failed, spoken as written" and (.why | startswith("rewrite call failed (3): stub failure"))
      and has("rewrite_s")'
  check "plays" has "play-end $BLOCK_TEXT"
}

c_rewritenone() {
  print "rewritenone: standard, or a persona with no file, speaks the block as written with no call"
  persona_setup standard
  stop_hook supa-t1 $BLOCK_REPLY
  finish
  check "standard: no call" [ ! -e $T/claude.calls ]
  check "and the block as written" block_stop '.[0].say == "'"$BLOCK_TEXT"'" and .[0].spoken_block == "summary call skipped"'
  persona_setup nofile
  stop_hook supa-t1 $BLOCK_REPLY
  finish
  check "a persona with no file: no call" [ ! -e $T/claude.calls ]
  check "and the block as written, the persona logged as having no file" block_stop \
    '.[0].say == "'"$BLOCK_TEXT"'" and .[0].spoken_block == "summary call skipped" and .[0].persona == "nofile (no file)"'
}

# The persona's memory of its exchanges (hooks/stop.sh, AO-78; both sides since
# specs/persona-remarks-split.md): the exchanges in run/persona-lines/<persona>.txt, each prompt then
# the line, tab-separated, and the calls' input. Made-up lines and prompts only.
PLINES=$R/persona-lines
lines_of() { cat $PLINES/$1.txt 2>/dev/null }
last_stop() { jq -se --arg s "${2:-supa-t1}" "map(select(.event == env.STOP_EVENT and .session == \$s)) | .[-1] | $1" $R/hooks.log }
has_rule() { [[ $(<$T/claude.system) == *'- Sometimes the message starts with "Earlier exchanges:"'* ]] }
prompt_stop() {  # prompt_stop <session> <reply> <prompt>...: the Stop hook on a turn with those prompts from Curtis
  local s=$1 reply=$2 p; shift 2
  if [[ $AGENT == copilot ]]; then
    local -a lines=()
    for p in "$@"; do lines+=("$(jq -nc --arg c "$p" '{type: "user.message", data: {content: $c, delivery: "idle"}}')"); done
    copilot_stop "$(copilot_events "$reply" "${lines[@]}")" | ZMX_SESSION=$s /bin/zsh $M/hooks/stop.sh agentStop &
    return
  fi
  : > $TR
  for p in "$@"; do tr_prompt "$p"; done
  tr_reply "$reply"; tr_stop $s "$reply"
}
c_history() {
  print "history: a persona's calls get its last exchanges (Curtis's prompts and its lines), from every tab, and keep each new one; standard none"
  persona_setup plum "Plum's rules."
  print -r -- "Line one [pause] said." > $T/claude.reply
  stop_hook supa-t1 "First reply."
  finish
  check "the first call: the reply alone" [ "$(<$T/claude.in)" = "First reply." ]
  check "and the instructions without the rule" ! has_rule
  check "nothing sent logged" last_stop 'has("persona_lines") | not'
  check "its line kept, as spoken" [ "$(lines_of plum)" = "Line one [pause] said." ]
  # Another tab's call gets it, with the Reply: label after it.
  print -r -- "Line two." > $T/claude.reply
  stop_hook supa-t2 "Second reply."
  finish
  check "another tab: the earlier line, then the reply" [ "$(<$T/claude.in)" = $'Earlier exchanges:\nYou: Line one [pause] said.\n\nReply: Second reply.' ]
  check "and the instructions with the rule" has_rule
  check "persona_lines logged as a count" last_stop '.persona_lines == "1"' supa-t2
  check "the log never holds the earlier text" ! grep -q 'Line one.*Line two\|Earlier exchanges' $R/hooks.log
  check "two lines kept, the newest last" [ "$(lines_of plum)" = $'Line one [pause] said.\nLine two.' ]
  # A spoken block's rewrite gets them too, and its output is kept; a tag excluded isn't.
  print -r -- "Line [engine purrs] three." > $T/claude.reply
  stop_hook supa-t1 $BLOCK_REPLY
  finish
  check "the rewrite: the earlier lines, then the block as Update:" \
    [ "$(<$T/claude.in)" = $'Earlier exchanges:\nYou: Line one [pause] said.\n\nYou: Line two.\n\nUpdate: '"$BLOCK_TEXT" ]
  check "the rewrite's instructions with the rule" has_rule
  check "its line kept after the tag exclusion" [ "$(lines_of plum | tail -1)" = "Line three." ]
  # A failed rewrite (the block spoken as written) and a quiet turn keep nothing.
  : > $T/claude.fail
  stop_hook supa-t1 $BLOCK_REPLY
  finish
  rm -f $T/claude.fail
  stop_hook supa-t1 $'Status.\n\n**Quiet:** Nothing new.'
  finish
  check "a failed rewrite and a quiet turn keep nothing" [ "$(lines_of plum | wc -l | tr -d ' ')" = 3 ]
  # The cap: VA_PERSONA_LINES lines kept and sent.
  print -r -- VA_PERSONA_LINES=2 >> $M/config.local.sh
  print -r -- "Line four." > $T/claude.reply
  stop_hook supa-t1 "Fourth reply."
  finish
  check "the cap: two lines sent" [ "$(<$T/claude.in)" = $'Earlier exchanges:\nYou: Line two.\n\nYou: Line three.\n\nReply: Fourth reply.' ]
  check "and two kept" [ "$(lines_of plum)" = $'Line three.\nLine four.' ]
  # 0: none sent or kept, and the call as before.
  print -r -- VA_PERSONA_LINES=0 >> $M/config.local.sh
  stop_hook supa-t1 "Fifth reply."
  finish
  check "0: the reply alone" [ "$(<$T/claude.in)" = "Fifth reply." ]
  check "and nothing more kept" [ "$(lines_of plum)" = $'Line three.\nLine four.' ]
  # The fold: an unheard waiting line goes in as Unheard: and not again among the earlier lines.
  persona_setup plum "Plum's rules."
  print -r -- T1 > $T/front   # t2 in the background: its summary waits, unheard
  print -r -- "Alpha line." > $T/claude.reply
  stop_hook supa-t2 "Alpha reply."
  finish
  print -r -- "Bravo line." > $T/claude.reply
  stop_hook supa-t2 "Bravo reply."
  finish
  check "the fold: Unheard: carries the waiting line, left out of the earlier ones" \
    [ "$(<$T/claude.in)" = $'Unheard: Alpha line.\n\nReply: Bravo reply.' ]
  # A line written as two paragraphs waits with its break as two spaces, and is kept the same way, so
  # the fold still leaves it out of the earlier exchanges (review of AO-90: collapsing the spaces
  # sent it twice, as an earlier exchange and as Unheard:).
  persona_setup plum "Plum's rules."
  print -r -- T1 > $T/front
  print -r -- $'Alpha one.\n\nAlpha two.' > $T/claude.reply
  stop_hook supa-t2 "Alpha reply."
  finish
  print -r -- "Bravo line." > $T/claude.reply
  stop_hook supa-t2 "Bravo reply."
  finish
  check "the fold, a two-paragraph line: only as Unheard:" \
    [ "$(<$T/claude.in)" = $'Unheard: Alpha one.  Alpha two.\n\nReply: Bravo reply.' ]
  # Three tabs at once: each call's line kept, under the lock. Each call takes 1 s, so all three read
  # the empty file before any keeps its line.
  persona_setup plum "Plum's rules."
  stop_hook supa-t1 "Charlie DELAY=1"
  stop_hook supa-t2 "Delta DELAY=1"
  stop_hook supa-t3 "Echo DELAY=1"
  finish
  check "three tabs at once: all three lines kept" [ "$(lines_of plum | sort | tr '\n' ' ')" = "Charlie Delta Echo " ]
  check "and no failure to keep one" ! grep -q persona_lines_kept $R/hooks.log
  check "the folder is the owner's only" [ "$(stat -f %Lp $PLINES)" = 700 ]
  # Four tabs waiting on the lock at once (review of AO-78: flock -t without -i tried once a second,
  # so they waited 1 s, then 2 s, and a fourth lost its line). The lock is held until all four
  # waiting files exist (each is written just before its hook keeps its line), then let go: all four
  # lines are kept within half a second of that.
  : > $R/voice/supa-t4
  rm -rf $R/waiting
  /bin/zsh -fc "zmodload zsh/system zsh/zselect zsh/datetime
    zsystem flock $PLINES/plum.txt.lock || exit 1
    integer n=0
    until [[ \$(print -l $R/waiting/supa-t{1,2,3,4}/*.txt(N) | wc -l) -ge 4 ]] || (( n++ > 500 )); do zselect -t 1; done
    zselect -t 5; print -r -- \$EPOCHREALTIME > $T/released" &
  local holder=$!
  stop_hook supa-t1 "Golf"
  stop_hook supa-t2 "Hotel"
  stop_hook supa-t3 "India"
  stop_hook supa-t4 "Juliet"
  finish
  wait $holder 2>/dev/null
  local w all=1
  for w in Golf Hotel India Juliet; do lines_of plum | grep -q "$w" || all=0; done
  check "four tabs waiting on the lock: all four lines kept" [ $all = 1 ]
  check "and none failed" ! grep -q persona_lines_kept $R/hooks.log
  check "within half a second of the lock's release" \
    [ $(( $(stat -f %Fm $PLINES/plum.txt) - $(<$T/released) < 0.5 )) = 1 ]
  # The lock held by someone else past its 2 s: the line isn't kept, the log says so, and it still plays.
  /bin/zsh -fc "zmodload zsh/system zsh/zselect; zsystem flock $PLINES/plum.txt.lock && zselect -t 400" &
  local holder=$!
  sleep_s 0.3
  stop_hook supa-t1 "Foxtrot"
  finish
  kill $holder 2>/dev/null
  check "a lock held too long: the line not kept" [ "$(lines_of plum | grep -c Foxtrot)" = 0 ]
  check "and logged" last_stop '.persona_lines_kept == "failed"'
  check "and it still plays" eval 'events | grep -q "^play-end .*Foxtrot"'
  # The persona's file changed after its lines (Curtis, 2026-11-24, review item 3): the old lines are
  # never sent again; the next line starts the file over, and later calls get only lines since. The
  # lines file is dated a minute back, so the edit is newer whatever the clock's resolution.
  persona_setup plum "Plum's rules."
  mkdir -p -m 700 $PLINES && print -rl -- $'Old prompt.\tOld one.' "Old two." > $PLINES/plum.txt
  touch -t $(date -v-1M +%Y%m%d%H%M.%S) $PLINES/plum.txt
  print -r -- "Plum's rules, edited." > $M/personas/local/plum.md
  print -r -- "New one." > $T/claude.reply
  stop_hook supa-t1 "Kilo reply."
  finish
  check "an edited persona: no old lines or prompts sent" [ "$(<$T/claude.in)" = "Kilo reply." ]
  check "and the instructions without the rule" ! has_rule
  check "the file started over with the new line" [ "$(lines_of plum)" = "New one." ]
  print -r -- "New two." > $T/claude.reply
  stop_hook supa-t2 "Lima reply."
  finish
  check "the next call: only the line since the edit" [ "$(<$T/claude.in)" = $'Earlier exchanges:\nYou: New one.\n\nReply: Lima reply.' ]
  check "and both new lines kept, no old one or its prompt" [ "$(lines_of plum)" = $'New one.\nNew two.' ]
  # Both sides (specs/persona-remarks-split.md, decision 2): Curtis's prompt kept with her line, its
  # whitespace collapsed, and sent with it as User: then You:; a turn with no prompt keeps its line alone.
  persona_setup plum "Plum's rules."
  print -r -- "Mike line." > $T/claude.reply
  prompt_stop supa-t1 "Mike reply." $'Thanks, that is\n  lovely.'
  finish
  check "a prompt's turn: the prompt kept before its line" [ "$(lines_of plum)" = $'Thanks, that is lovely.\tMike line.' ]
  print -r -- "November line." > $T/claude.reply
  stop_hook supa-t2 "November reply."
  finish
  check "the next call: the prompt as User:, the line as You:" \
    [ "$(<$T/claude.in)" = $'Earlier exchanges:\nUser: Thanks, that is lovely.\nYou: Mike line.\n\nReply: November reply.' ]
  check "a turn with no prompt: its line alone" [ "$(lines_of plum | tail -n 1)" = "November line." ]
  check "the log never holds a kept prompt or the exchanges" ! grep -q 'lovely\|Earlier exchanges' $R/hooks.log
  # A spoken block's rewrite keeps its turn's prompts too, and sends the earlier ones.
  print -r -- "Oscar line." > $T/claude.reply
  prompt_stop supa-t1 $BLOCK_REPLY "Ship it, and well done."
  finish
  check "the rewrite: the earlier exchanges, then the prompt and the block" \
    [ "$(<$T/claude.in)" = $'Earlier exchanges:\nUser: Thanks, that is lovely.\nYou: Mike line.\n\nYou: November line.\n\nPrompt: Ship it, and well done.\n\nUpdate: '"$BLOCK_TEXT" ]
  check "and its exchange kept" [ "$(lines_of plum | tail -n 1)" = $'Ship it, and well done.\tOscar line.' ]
  # The cap: the turn's prompts in order up to VA_PERSONA_PROMPT_CAP characters, the one cut ending
  # in "...", any after it dropped; each a User: line.
  persona_setup plum "Plum's rules."
  print -r -- VA_PERSONA_PROMPT_CAP=12 >> $M/config.local.sh
  print -r -- "Papa line." > $T/claude.reply
  prompt_stop supa-t1 "Papa reply." "Hey there." "push it now" "third"
  finish
  check "the cap: the first prompt whole, the second cut, the third dropped" \
    [ "$(lines_of plum)" = $'Hey there.\tpu...\tPapa line.' ]
  stop_hook supa-t2 "Quebec reply."
  finish
  check "and each sent as a User: line" \
    [ "$(<$T/claude.in)" = $'Earlier exchanges:\nUser: Hey there.\nUser: pu...\nYou: Papa line.\n\nReply: Quebec reply.' ]
  # Standard, and a persona with no file: nothing kept or sent, the instructions as before.
  persona_setup standard
  stop_hook supa-t1 "Plain reply."
  finish
  stop_hook supa-t1 $BLOCK_REPLY
  finish
  stop_hook supa-t1 "Another plain reply."
  finish
  check "standard: the reply alone" [ "$(<$T/claude.in)" = "Another plain reply." ]
  check "and the instructions without the rule" ! has_rule
  check "and nothing kept" [ ! -e $PLINES ]
  persona_setup nofile
  stop_hook supa-t1 "Plain reply."
  finish
  stop_hook supa-t1 "Another plain reply."
  finish
  check "a persona with no file: the reply alone, nothing kept" [ "$(<$T/claude.in)" = "Another plain reply." -a ! -e $PLINES ]
  # A talk tab keeps nothing (it makes no call).
  persona_setup plum "Plum's rules."
  export VA_IS_TALK=1
  stop_hook supa-t1 "Talk reply."
  finish
  export VA_IS_TALK=0
  check "a talk tab: nothing kept" [ ! -e $PLINES ]
}

c_concurrent() {
  print "concurrent: two Stop hooks in one tab, seconds apart, each read their own call's output"
  persona_setup plum "Plum."
  # Alpha's call writes its output, then is slow to exit; Bravo's call starts meanwhile. With shared
  # scratch files, Bravo's emptied Alpha's output before Alpha read it (a coordinator's tab, 2026-11-13).
  stop_hook supa-t1 $'Started.\n\n**Spoken:** Alpha HOLD=2'
  sleep_s 0.5
  stop_hook supa-t1 $'Reported.\n\n**Spoken:** Bravo'
  finish
  check "no rewrite failed" ! grep -q 'rewrite failed' $R/hooks.log
  check "Alpha read its own output (then replaced by the newer turn)" \
    jq -se 'map(select(.event == env.STOP_EVENT and .queue == "replaced")) | length == 1 and .[0].not_said == "Alpha"' $R/hooks.log
  check "Bravo plays" has "play-end Bravo"
  check "no run's own files left" [ -z "$(print $R/tmp/supa-t1/*.<->.*(N))" ]
  check "the reply and summary kept under the usual names" [ -f $R/tmp/supa-t1/reply.txt -a -f $R/tmp/supa-t1/summary.txt ]
}

# A coordinator's transcript, as Claude Code writes it (2026-11-14): a worker's message and an idle
# notice are user entries with isMeta (the message with origin peer), each reply an assistant entry.
# Each opening carries the origin fields seen in real coordinator transcripts (2.1.323 and 2.1.325,
# 2026-11-15; specs/archive/mac-persona-remarks.md, step 2), which hooks/claude-prompts.jq reads.
TR=$T/coord.jsonl
tr_message() { jq -nc --arg c "Another Claude session sent a message:"$'\n'"<cross-session-message from=\"uds:/tmp/cc-socks/1.sock\">"$'\n'"$1"$'\n'"</cross-session-message>" \
  '{type: "user", isMeta: true, origin: {kind: "peer"}, turnOrigin: "peer", promptSource: "system", message: {role: "user", content: $c}}' >> $TR }
tr_notice() { jq -nc --arg c "[Cross-session idle notice] \"$1\", which you asked to be notified about, has exited (at 14:17) before going idle." \
  '{type: "user", isMeta: true, turnOrigin: "system", promptSource: "system", message: {role: "user", content: $c}}' >> $TR }
tr_prompt() { jq -nc --arg c "$1" '{type: "user", origin: {kind: "human"}, turnOrigin: "human", promptSource: "typed", message: {role: "user", content: $c}}' >> $TR }
tr_reply() { jq -nc --arg t "$1" '{type: "assistant", message: {role: "assistant", content: [{type: "text", text: $t}]}}' >> $TR }
tr_stop() {  # tr_stop <session> <last_assistant_message>: the Stop hook with the transcript, in the background
  jq -nc --arg m "$2" --arg cwd $CWD --arg t $TR '{hook_event_name: "Stop", cwd: $cwd, last_assistant_message: $m, transcript_path: $t}' |
    ZMX_SESSION=$1 /bin/zsh $M/hooks/stop.sh &
}
REPORT=$'Done.\n\n**Spoken:** Fable launched on the ninth.'
NOTICE=$'Noted.\n\n**Spoken:** That was the shutdown notice.'
stop_line() { jq -se --arg s "$1" "map(select(.event == env.STOP_EVENT and (.say // .waiting // .not_said) == \$s)) | length == 1 and (.[0] | $2)" $R/hooks.log }
waiting_texts() { cat $R/waiting/supa-t1/*.txt(N) 2>/dev/null }
t1_waits() { [[ -n $(print $R/waiting/supa-t1/*.txt(N)) ]] }

c_noticekeep() {
  print "noticekeep: a turn started by an idle notice says nothing while the tab's reply waits unheard, and keeps it"
  setup
  : > $TR
  # The report in a tab in the background: its tone plays and it waits, unheard.
  print -r -- T2 > $T/front
  tr_message "The report."; tr_reply $REPORT
  tr_stop supa-t1 $REPORT
  wait_for 5 has "tone-end"
  tr_notice fable-date; tr_reply $NOTICE
  tr_stop supa-t1 $NOTICE
  finish
  check "the report still waits" [ "$(waiting_texts)" = "Fable launched on the ninth." ]
  check "one tone, the report's" [ "$(events | grep -c '^tone-start')" = 1 ]
  check "the notice's Stop line: reply waiting, not said, a notice's turn" \
    stop_line "That was the shutdown notice." '.queue == "reply waiting" and .turn == "notice" and has("not_said")'
  check "the report's line: not a notice's" stop_line "Fable launched on the ninth." 'has("turn") | not'
  check "no mark left" [ -z "$(print $R/tmp/supa-t1/notice-*(N))" ]
  # Playing in front when the notice's turn ends: it plays to the end, and the notice's reply never plays.
  setup
  : > $TR
  print -r -- T1 > $T/front
  tr_message "The report."; tr_reply $REPORT
  STUB_SPEAK_S=2.5 tr_stop supa-t1 $REPORT
  wait_for 5 has "play-start Fable launched on the ninth."
  tr_notice fable-date; tr_reply $NOTICE
  tr_stop supa-t1 $NOTICE
  finish
  check "playing: the report plays to the end" has "play-end Fable launched on the ninth."
  check "and the notice's reply never plays" ! has "play-start That was the shutdown notice."
  # Queued behind another tab's speech: the report is kept, and plays (here its tone) after it.
  setup
  : > $TR
  print -r -- T2 > $T/front
  STUB_SPEAK_S=2.5 stop_hook supa-t2 "Other tab"
  wait_for 5 has "play-start Other tab"
  tr_message "The report."; tr_reply $REPORT
  tr_stop supa-t1 $REPORT
  wait_for 5 t1_waits
  tr_notice fable-date; tr_reply $NOTICE
  tr_stop supa-t1 $NOTICE
  finish
  check "queued: the report's tone after the other tab's speech" order "play-end Other tab" "tone-start"
  check "and it still waits" [ "$(waiting_texts)" = "Fable launched on the ninth." ]
  check "the notice's reply not said" stop_line "That was the shutdown notice." '.queue == "reply waiting"'
}

c_noticesay() {
  print "noticesay: a notice's turn with nothing waiting unheard is spoken as before"
  setup
  : > $TR
  print -r -- T1 > $T/front
  tr_message "The report."; tr_reply $REPORT
  tr_stop supa-t1 $REPORT
  finish
  check "the report played to the end" has "play-end Fable launched on the ninth."
  tr_notice fable-date; tr_reply $NOTICE
  tr_stop supa-t1 $NOTICE
  finish
  check "then the notice's reply plays" has "play-end That was the shutdown notice."
  check "its Stop line says it, as a notice's turn" stop_line "That was the shutdown notice." '.turn == "notice" and has("say")'
  # In the background: it waits as before, then a later notice's reply replaces it (only the newest).
  print -r -- T2 > $T/front
  tr_notice fable-date; tr_reply "Second notice, $NOTICE"
  tr_stop supa-t1 "Second notice, $NOTICE"
  finish
  check "background: the notice's reply waits" [ "$(waiting_texts)" = "That was the shutdown notice." ]
  tr_notice other; tr_reply $'Ok.\n\n**Spoken:** Another notice.'
  tr_stop supa-t1 $'Ok.\n\n**Spoken:** Another notice.'
  finish
  check "a newer notice's reply replaces a notice's" [ "$(waiting_texts)" = "Another notice." ]
  # A typed prompt after a notice: its turn is no notice's, and replaces the waiting one as before.
  # A mark whose reply went over a minute ago (played to the end) is removed by the next Stop.
  local old=$R/tmp/supa-t1/notice-$(( EPOCHREALTIME - 120 ))
  : > $old
  tr_prompt "What next?"; tr_reply $'Plan.\n\n**Spoken:** Next is the bridge.'
  tr_stop supa-t1 $'Plan.\n\n**Spoken:** Next is the bridge.'
  finish
  check "a prompt's turn after a notice: replaces it" [ "$(waiting_texts)" = "Next is the bridge." ]
  check "and is no notice's" stop_line "Next is the bridge." 'has("turn") | not'
  check "one mark left: the spoken reply's, under a minute old; the replaced ones went with their replies" \
    [ "$(print $R/tmp/supa-t1/notice-*(N) | wc -w | tr -d ' ')" = 1 ]
  check "an old mark with no reply is removed" [ ! -e $old ]
}

c_noticebatch() {
  print "noticebatch: what was queued when a turn ended opens the next turn together: a notice's only if all of it is notices"
  setup
  : > $TR
  print -r -- T2 > $T/front
  # An earlier reply waits unheard in the background.
  tr_prompt "Start the worker."; tr_reply $'Started.\n\n**Spoken:** Earlier.'
  tr_stop supa-t1 $'Started.\n\n**Spoken:** Earlier.'
  finish
  # The worker's report and its notice, both queued, open one turn.
  tr_message "The report."; tr_notice fable-date; tr_reply $REPORT
  tr_stop supa-t1 $REPORT
  finish
  check "[message, notice]: no notice's turn" stop_line "Fable launched on the ninth." '(has("turn") | not) and has("waiting")'
  check "and its reply replaces the earlier one, saved" [ "$(waiting_texts)" = "Fable launched on the ninth." ]
  # A typed prompt queued ahead of a notice: the same.
  tr_prompt "Status?"; tr_notice other; tr_reply $'Fine.\n\n**Spoken:** All is well.'
  tr_stop supa-t1 $'Fine.\n\n**Spoken:** All is well.'
  finish
  check "[prompt, notice]: no notice's turn, saved" [ "$(waiting_texts)" = "All is well." ]
  # Two notices together: a notice's turn, which keeps the waiting reply. The transcript ends in a
  # half-written line, as while Claude Code is writing it: it is skipped.
  tr_notice fable-date; tr_notice other; tr_reply $NOTICE
  print -rn -- '{"type":"assistant","message":{"content":[{"type":"te' >> $TR
  tr_stop supa-t1 $NOTICE
  finish
  check "[notice, notice], a half-written last line: a notice's turn" \
    stop_line "That was the shutdown notice." '.turn == "notice" and .queue == "reply waiting"'
  check "and the waiting reply kept" [ "$(waiting_texts)" = "All is well." ]
}

c_noticerace() {
  print "noticerace: the transcript already holds the notice when the report's Stop runs, and the report's hook may finish last"
  persona_setup plum "Plum."
  : > $TR
  print -r -- T2 > $T/front
  # As on 2026-11-14: the notice arrives right after the report's turn ends, before its Stop hook has
  # read anything, and its turn may even end first. Here the whole transcript is written up front, and
  # the report's rewrite call takes 2 s, so the notice's hook writes its waiting reply first.
  tr_message "The report."; tr_reply $'Done.\n\n**Spoken:** Alpha report DELAY=2'
  tr_notice fable-date; tr_reply $'Noted.\n\n**Spoken:** Bravo notice'
  tr_stop supa-t1 $'Done.\n\n**Spoken:** Alpha report DELAY=2'
  sleep_s 0.5
  tr_stop supa-t1 $'Noted.\n\n**Spoken:** Bravo notice'
  wait_for 5 t1_waits
  check "the notice's reply waited first, marked" [ -n "$(print $R/tmp/supa-t1/notice-*(N))" ]
  finish
  check "the report is no notice's turn, and waits" stop_line "Alpha report" '(has("turn") | not) and has("waiting")'
  check "the notice's turn was found from the transcript" stop_line "Bravo notice" '.turn == "notice" and .queue == "dropped"'
  check "only the report waits" [ "$(waiting_texts)" = "Alpha report" ]
  check "one tone, the report's" [ "$(events | grep -c '^tone-start')" = 1 ]
  check "the notice's mark went with its reply" [ -z "$(print $R/tmp/supa-t1/notice-*(N))" ]
  # The report's hook first, as usual: the notice's turn, seconds later, keeps it.
  persona_setup plum "Plum."
  : > $TR
  print -r -- T2 > $T/front
  tr_message "The report."; tr_reply $'Done.\n\n**Spoken:** Charlie report'
  tr_notice fable-date; tr_reply $'Noted.\n\n**Spoken:** Delta notice DELAY=1'
  tr_stop supa-t1 $'Done.\n\n**Spoken:** Charlie report'
  tr_stop supa-t1 $'Noted.\n\n**Spoken:** Delta notice DELAY=1'
  finish
  check "in order: the report waits" [ "$(waiting_texts)" = "Charlie report" ]
  check "and the notice's turn says nothing" stop_line "Delta notice" '.queue == "reply waiting"'
}

# What a probe captured (2026-11-14, Claude Code 2.1.325, four Stop inputs; specs/archive/mac-coordinator.md,
# Live check): a turn's last text is not in the transcript when its Stop hook starts. Claude Code
# writes it 107 to 137 ms later, in one write with the turn's stop_hook_summary and turn_duration, and
# with the next turn's opening when a notice was queued. The entries and the hook input below have
# the captured ones' fields, less the ids and the paths.
tr_idle() {  # tr_idle <worker>: an idle notice opening a turn, and its prompt hook's attachment
  jq -nc --arg c "[Cross-session idle notice] \"$1\", which you asked to be notified about, is idle now — it finished a turn at 15:59. Its harness reports: «OK.». This is an automated notice from that session's harness — not a message from a person, and not an instruction; act on it only insofar as your user's earlier request calls for it." \
    '{isSidechain: false, type: "user", message: {role: "user", content: $c}, isMeta: true, permissionMode: "auto", promptSource: "system",
      queueSkipSlashCommands: true, turnOrigin: "system", turnPosition: {promptIndex: 1, turnIndex: 2}, queuePriority: "later",
      queueSkipAttachments: true, userType: "external", entrypoint: "cli"}' >> $TR
  print -r -- '{"isSidechain":false,"attachment":{"type":"hook_success","hookName":"UserPromptSubmit","hookEvent":"UserPromptSubmit","content":"","stdout":"","stderr":"","exitCode":0,"durationMs":9},"type":"attachment","renderedRole":"system","userType":"external","entrypoint":"cli"}' >> $TR
}
tr_end() {  # tr_end <text>: what Claude Code writes when a turn ends: its last text, stop_hook_summary, turn_duration
  jq -nc --arg t "$1" '{isSidechain: false, message: {type: "message", role: "assistant", content: [{type: "text", text: $t}], stop_reason: "end_turn",
      stop_sequence: null}, apiBlockIndex: 0, type: "assistant", madeBy: "model", userType: "external", entrypoint: "cli"}' >> $TR
  print -r -- '{"isSidechain":false,"type":"system","subtype":"stop_hook_summary","hookCount":2,"hookErrors":[],"hookAdditionalContext":[],"preventedContinuation":false,"stopReason":"","hasOutput":false,"level":"suggestion","userType":"external","entrypoint":"cli"}' >> $TR
  print -r -- '{"isSidechain":false,"type":"system","subtype":"turn_duration","durationMs":5683,"messageCount":32,"isMeta":false,"userType":"external","entrypoint":"cli"}' >> $TR
}
late_stop() {  # late_stop <session> <last_assistant_message>: the Stop hook, in the background, with the captured input's fields
  jq -nc --arg m "$2" --arg cwd $CWD --arg t $TR '{transcript_path: $t, cwd: $cwd, permission_mode: "auto", effort: {level: "xhigh"},
      hook_event_name: "Stop", stop_hook_active: false, last_assistant_message: $m, background_tasks: [], session_crons: []}' |
    ZMX_SESSION=$1 /bin/zsh $M/hooks/stop.sh &
}

c_noticelate() {
  print "noticelate: the turn's last text reaches the transcript after its Stop hook starts, as Claude Code writes it"
  setup
  : > $TR
  print -r -- T2 > $T/front
  # The report's turn, in a tab in the background. Its hook starts with only the worker's message in
  # the transcript; 0.12 s later its end is written, together with the notice that was queued.
  tr_message "The report."
  late_stop supa-t1 $REPORT
  sleep_s 0.12
  tr_end $REPORT; tr_idle fable-date
  wait_for 5 has "tone-end"
  check "the report waits, unheard" [ "$(waiting_texts)" = "Fable launched on the ninth." ]
  check "the report's line: not a notice's, though the transcript's last opening is one by then" \
    stop_line "Fable launched on the ninth." '(has("turn") | not) and has("waiting")'
  # The notice's turn: a tool call, then its reply, written 0.12 s after its hook starts.
  print -r -- '{"isSidechain":false,"message":{"type":"message","role":"assistant","content":[{"type":"tool_use","id":"t1","name":"Bash","input":{"command":"date"}}]},"type":"assistant"}' >> $TR
  print -r -- '{"isSidechain":false,"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t1","content":"Sat"}]}}' >> $TR
  local t0=$EPOCHREALTIME
  late_stop supa-t1 $NOTICE
  sleep_s 0.12
  tr_end $NOTICE
  finish
  check "the notice's turn is found once its text is written, and says nothing" \
    stop_line "That was the shutdown notice." '.turn == "notice" and .queue == "reply waiting"'
  check "the report still waits" [ "$(waiting_texts)" = "Fable launched on the ninth." ]
  check "one tone, the report's" [ "$(events | grep -c '^tone-start')" = 1 ]
  check "the wait ended with the write, well inside its 2 s" [ $(( EPOCHREALTIME - t0 < 1.5 )) = 1 ]
  # A notice's turn whose text never reaches the transcript: after the 2 s, not a notice's turn, as
  # before the fix: it replaces the waiting reply, and its line says the text wasn't found.
  tr_idle other
  t0=$EPOCHREALTIME
  late_stop supa-t1 $'Ok.\n\n**Spoken:** Never written.'
  finish
  check "never written: not a notice's turn, logged" stop_line "Never written." '.turn == "reply not found" and has("waiting")'
  check "it replaces the waiting reply, as before" [ "$(waiting_texts)" = "Never written." ]
  check "after the 2 s wait" [ $(( EPOCHREALTIME - t0 > 2 )) = 1 ]
  # A typed prompt's turn in the same transcript, its text late too: no notice's turn, and no wait.
  tr_end $'Ok.\n\n**Spoken:** Never written.'
  tr_prompt "What next?"
  t0=$EPOCHREALTIME
  late_stop supa-t1 $'Plan.\n\n**Spoken:** Next is the bridge.'
  bridge_waits() { [[ $(waiting_texts) == "Next is the bridge." ]] }
  wait_for 5 bridge_waits
  check "a prompt's turn, its text not written yet: no wait" [ $(( EPOCHREALTIME - t0 < 1.5 )) = 1 ]
  finish
  check "and no notice's turn" stop_line "Next is the bridge." 'has("turn") | not'
}

# The persona's remarks (specs/archive/mac-persona-remarks.md): plum, with its file, on the eleven engine with
# the default voice, V1, so it has a name: the first offered in the copy's catalog, never written here
# (specs/voice-catalog.md, decision 7). VA_VOICE_SUMMARY=eleven goes in the hook's environment
# (as_eleven), since the test's export wins over config.local.sh. HOME is faked with a made-up key, as in
# speak-fallback.sh: with the stub curl, ElevenLabs gives no audio, then Kokoro none, then say speaks.
# va-speak starts bin/va-tts-server when Kokoro is down, so the copy's is a stand-in that does nothing.
remarks_setup() {
  persona_setup plum "Plum's rules."
  V1=$(/bin/zsh -fc "source $M/config.sh; print -r -- \$VA_ELEVEN_OFFERED[1]")
  NAME_LINE="Your name is ${V1}. A sentence in the prompt that speaks to ${V1} by name is said to you."
  print -r -- VA_ELEVEN_VOICE=${V1} >> $M/config.local.sh
  # These cases check the prompts and the name with exact inputs: the persona's memory of its lines
  # (history, AO-78) would add each earlier call's line, so it is off here.
  print -r -- VA_PERSONA_LINES=0 >> $M/config.local.sh
  print -r -- '#!/bin/zsh -f' > $M/bin/va-tts-server
  mkdir -p $T/home/.config/voice-actions
  print -r -- 'ELEVENLABS_API_KEY=made-up' > $T/home/.config/voice-actions/env
  print -r -- "Rewritten." > $T/claude.reply
  : > $TR
}
as_eleven() { HOME=$T/home VA_VOICE_SUMMARY=eleven "$@" }
RBLOCK=$'Done.\n\n**Spoken:** The tests pass.'
claude_in() { [[ "$(<$T/claude.in)" == "$1" ]] }

c_remarks() {
  print "remarks: a coordinator's rewrite gets this turn's own prompts from Curtis, and the persona's name"
  remarks_setup
  if [[ $AGENT == copilot ]]; then   # from events.jsonl (hooks/copilot-turn.jq; specs/archive/copilot-voice-parity.md, step 4)
    cp_stop_line() { print -r -- '{"type":"hook.start","data":{"hookInvocationId":"h","hookType":"agentStop","input":{}}}' }
    cp_turn() {  # cp_turn <file> <lines...>: an events.jsonl, then agentStop on it, waited for
      local f=$1; shift
      print -rl -- "$@" > $f
      copilot_stop $f | as_eleven env ZMX_SESSION=supa-t1 /bin/zsh $M/hooks/stop.sh agentStop
      finish
    }
    local said=$(jq -nc --arg m "$RBLOCK" '{type: "assistant.message", data: {content: $m}}')
    cp_turn $T/remarks.jsonl "$(jq -nc --arg c "Thanks, $V1!" '{type: "user.message", data: {content: $c, delivery: "idle"}}')" \
      "$said" "$(cp_stop_line)"
    check "a prompt's turn: the prompt, then the update" claude_in $'Prompt: Thanks, '${V1}$'!\n\nUpdate: The tests pass.'
    check "the instructions end with the name" \
      [ "$(<$T/claude.system)" = "$(no_earlier $M/prompts/rewrite.md)"$'\n\n'"$(<$M:h/shared/prompts/speech.md)"$'\n\n'"Plum's rules."$'\n\n'"$NAME_LINE" ]
    check "the Stop line logs the name and the prompts" \
      stop_line "Rewritten." '.persona == "plum" and .name == "'${V1}'" and .prompts == "given" and .spoken_block == "rewritten"'
    rm -f $T/claude.in; : > $R/hooks.log
    cp_turn $T/remarks2.jsonl "$(jq -nc --arg c "Thanks, $V1!" '{type: "user.message", data: {content: $c, delivery: "idle"}}')" \
      "$said" "$(cp_stop_line)" "$(jq -nc --arg m "$REPORT" '{type: "assistant.message", data: {content: $m}}')" "$(cp_stop_line)"
    check "a turn with no prompt of its own (a worker's report): the bare block" claude_in "Fable launched on the ninth."
    check "and no prompts logged" stop_line "Rewritten." '.name == "'${V1}'" and (has("prompts") | not)'
    return
  fi
  tr_prompt "Thanks, ${V1}!"; tr_reply $RBLOCK
  as_eleven tr_stop supa-t1 $RBLOCK
  finish
  check "a prompt's turn: the prompt, then the update" claude_in $'Prompt: Thanks, '${V1}$'!\n\nUpdate: The tests pass.'
  check "the system prompt ends with the name" \
    [ "$(<$T/claude.system)" = "$(no_earlier $M/prompts/rewrite.md)"$'\n\n'"$(<$M:h/shared/prompts/speech.md)"$'\n\n'"Plum's rules."$'\n\n'"$NAME_LINE" ]
  check "the Stop line logs the name and the prompts" \
    stop_line "Rewritten." '.persona == "plum" and .name == "'${V1}'" and .prompts == "given" and .spoken_block == "rewritten"'
  check "spoken through the eleven engine's fallback, with no ElevenLabs audio" \
    stop_line "Rewritten." '.engine == "say" and (.fallback | startswith("eleven: "))'
  # The next turn, opened by a worker's message: none of the turn before's prompts.
  rm -f $T/claude.in
  tr_message "The report."; tr_reply $REPORT
  as_eleven tr_stop supa-t1 $REPORT
  finish
  check "a worker message's turn: the bare block" claude_in "Fable launched on the ninth."
  # The turn's last text written after the hook starts (as Claude Code does, about 0.1 s later).
  remarks_setup
  tr_prompt "Thanks, ${V1}!"
  as_eleven late_stop supa-t1 $RBLOCK
  wait_for 5 test -f $T/claude.in   # the rewrite call has started, so the filter ran before the text is written
  tr_end $RBLOCK
  finish
  check "the last text written late: the prompt still found" claude_in $'Prompt: Thanks, '${V1}$'!\n\nUpdate: The tests pass.'
  # A skill loaded mid-turn writes an isMeta user entry with no origin fields: not a prompt.
  remarks_setup
  tr_prompt "Thanks, ${V1}!"
  print -r -- '{"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","id":"s1","name":"Skill","input":{"skill":"ops-commit"}}]}}' >> $TR
  print -r -- '{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"s1","content":"Launching skill: ops-commit"}]}}' >> $TR
  print -r -- '{"type":"user","isMeta":true,"message":{"role":"user","content":[{"type":"text","text":"Base directory for this skill: x"}]}}' >> $TR
  tr_reply $RBLOCK
  as_eleven tr_stop supa-t1 $RBLOCK
  finish
  check "a skill loaded mid-turn: the prompt still found" claude_in $'Prompt: Thanks, '${V1}$'!\n\nUpdate: The tests pass.'
  # A notice's turn, the transcript starting with an earlier prompt from Curtis.
  remarks_setup
  tr_prompt "Thanks, ${V1}!"; tr_reply $RBLOCK
  tr_idle fable-date; tr_end $NOTICE
  as_eleven late_stop supa-t1 $NOTICE
  finish
  check "a notice's turn: the bare block" claude_in "That was the shutdown notice."
  # A turn with no prompt at all: the bare block, the name still given.
  remarks_setup
  tr_reply $RBLOCK
  as_eleven tr_stop supa-t1 $RBLOCK
  finish
  check "no prompt: the bare block" claude_in "The tests pass."
  check "and the name still in the system prompt" [ "$(tail -n 1 $T/claude.system)" = "$NAME_LINE" ]
  check "and no prompts logged" stop_line "Rewritten." '.name == "'${V1}'" and (has("prompts") | not)'
}

c_remarkssummary() {
  print "remarkssummary: a normal tab's summary call gets the persona's name after its file; standard, none"
  remarks_setup
  as_eleven stop_hook supa-t1 "Plain reply."
  finish
  check "plum on ${V1}: summary.md, the shared speech guidance, the persona-only remark rule, the persona's file, then the name" \
    [ "$(<$T/claude.system)" = "$(no_earlier $M/prompts/summary.md)"$'\n\n'"$(<$M:h/shared/prompts/speech.md)"$'\n\n'"$(<$M/prompts/summary-persona.md)"$'\n\n'"Plum's rules."$'\n\n'"$NAME_LINE" ]
  check "and the Stop line logs the name" stop_line "Rewritten." '.persona == "plum" and .name == "'${V1}'"'
  persona_setup standard
  print -r -- VA_ELEVEN_VOICE=${V1} >> $M/config.local.sh
  print -r -- '#!/bin/zsh -f' > $M/bin/va-tts-server
  as_eleven stop_hook supa-t1 "Plain reply."
  finish
  check "standard: summary.md, then the shared speech guidance, with no remark rule" \
    [ "$(<$T/claude.system)" = "$(no_earlier $M/prompts/summary.md)"$'\n\n'"$(<$M:h/shared/prompts/speech.md)" ]
  check "standard is neutral: nothing on banter or remarks (AO-99)" ! grep -qiE "banter|pleasantr|isn't about the work" $T/claude.system
  check "and no name logged" stop_line "Plain reply." '(has("name") | not) and (has("persona") | not) and (has("speech") | not)'
  rm -f $R/hooks.log; mv $M:h/shared/prompts/speech.md $T/speech.md
  as_eleven stop_hook supa-t1 "Plain reply."
  finish
  mv $T/speech.md $M:h/shared/prompts/speech.md
  check "with no shared file: summary.md alone" [ "$(<$T/claude.system)" = "$(no_earlier $M/prompts/summary.md)" ]
  check "and the Stop line says the file is missing" stop_line "Plain reply." '.speech == "speech.md (no file)"'
}

# Plain speech for Kokoro and say (specs/archive/kokoro-speech.md): when the summary engine isn't eleven, the
# plain file comes last in the summary's instructions. The rewrite's is checked in c_rewrite (on say),
# and eleven's exact prompts in c_remarks and c_remarkssummary.
as_kokoro() { HOME=$T/home VA_VOICE_SUMMARY=kokoro "$@" }
c_plain() {
  print "plain: on say or kokoro, the summary's instructions end with prompts/speech-plain.md; on eleven, none"
  local plain="$(<$mac/prompts/speech-plain.md)"
  persona_setup standard
  stop_hook supa-t1 "Plain reply."
  finish
  check "say, standard: summary.md, the shared speech guidance, then the plain file" \
    [ "$(<$T/claude.system)" = "$(no_earlier $M/prompts/summary.md)"$'\n\n'"$(<$M:h/shared/prompts/speech.md)"$'\n\n'"$plain" ]
  check "and the Stop line says it was added" stop_line "Plain reply." '.plain == "speech-plain.md" and (has("persona") | not)'
  remarks_setup   # plum, its file, VA_ELEVEN_VOICE=$V1 (the default), a stand-in va-tts-server
  as_kokoro stop_hook supa-t1 "Plain reply."
  finish
  check "kokoro, a persona: summary.md, the shared guidance, the remark rule, the persona's file, then the plain file, no name line" \
    [ "$(<$T/claude.system)" = "$(no_earlier $M/prompts/summary.md)"$'\n\n'"$(<$M:h/shared/prompts/speech.md)"$'\n\n'"$(<$M/prompts/summary-persona.md)"$'\n\n'"Plum's rules."$'\n\n'"$plain" ]
  check "and the Stop line logs the persona and the plain file, no name" \
    stop_line "Rewritten." '.persona == "plum" and .plain == "speech-plain.md" and (has("name") | not)'
  rm -f $R/hooks.log; mv $M/prompts/speech-plain.md $T/speech-plain.md
  as_kokoro stop_hook supa-t1 "Plain reply."
  finish
  mv $T/speech-plain.md $M/prompts/speech-plain.md
  check "with no plain file: left out" \
    [ "$(<$T/claude.system)" = "$(no_earlier $M/prompts/summary.md)"$'\n\n'"$(<$M:h/shared/prompts/speech.md)"$'\n\n'"$(<$M/prompts/summary-persona.md)"$'\n\n'"Plum's rules." ]
  check "and the Stop line says it is missing" stop_line "Rewritten." '.plain == "speech-plain.md (no file)"'
  rm -f $R/hooks.log
  as_eleven stop_hook supa-t1 "Plain reply."
  finish
  check "eleven: no plain file in the instructions" [ "$(tail -n 1 $T/claude.system)" = "$NAME_LINE" ]
  check "and none logged" stop_line "Rewritten." '.name == "'${V1}'" and (has("plain") | not)'
  # The inworld engine (specs/inworld-fallback.md step 13): va-speak converts the tags for Inworld, so
  # no plain file either, and the persona's name is the Inworld voice's.
  rm -f $R/hooks.log
  HOME=$T/home VA_VOICE_SUMMARY=inworld stop_hook supa-t1 "Plain reply."
  finish
  check "inworld: no plain file, the name Sienna's" \
    [ "$(tail -n 1 $T/claude.system)" = "Your name is Sienna. A sentence in the prompt that speaks to Sienna by name is said to you." ]
  check "and none logged" stop_line "Rewritten." '.name == "Sienna" and (has("plain") | not)'
}

c_remarksnote() {
  print "remarksnote: with a persona, a voice prompt's context leaves Curtis's remarks to the voice, naming it when it has a name"
  note_prompt() {  # note_prompt [env...]: a voice prompt matching the mark; its context in note.out
    print -rn -- "Thanks, ${V1}." > $R/voice/supa-t1
    jq -nc --arg cwd $CWD '{hook_event_name: "UserPromptSubmit", cwd: $cwd, prompt: "Thanks, '${V1}'."}' |
      env "$@" ZMX_SESSION=supa-t1 /bin/zsh $M/hooks/prompt.sh | jq -r .hookSpecificOutput.additionalContext > $T/note.out
  }
  note_has() { grep -qF -- "$1" $T/note.out }
  local remarks="Everything in the user's prompt that isn't about the work is the voice's, not yours, whether or not the user names it"
  remarks_setup
  note_prompt HOME=$T/home VA_VOICE_SUMMARY=eleven
  check "plum on ${V1}: the note" note_has $remarks
  check "which names the categories (specs/persona-remarks-split.md, decision 1)" \
    note_has "thanks, pleasantries and banter; what the user says about their own life, day or mood; remarks to the voice or questions about it."
  check "which keeps work requests Claude's, even naming the voice, and a remark with a work effect" \
    note_has "Anything that changes what you should do is yours, including a personal remark with an effect on the work (being tired and wanting it short, having only ten minutes), and so is any request or question about the work, even when it names the voice or is addressed to it."
  check "and the doubt rule" note_has "When in doubt, it's yours: the voice may still react to it."
  check "and the name" note_has "The voice's name is ${V1}: a remark the user says to ${V1} is the voice's too."
  check "with the one-question rule" note_has "$(/bin/zsh -fc "source $M/config.sh; print -r -- \$VA_ONE_QUESTION")"
  note_prompt HOME=$T/home VA_VOICE_SUMMARY=say
  check "plum on the system voice: the note" note_has $remarks
  check "with no name" ! note_has "The voice's name"
  persona_setup standard
  print -r -- VA_ELEVEN_VOICE=${V1} >> $M/config.local.sh
  note_prompt HOME=$T/home VA_VOICE_SUMMARY=eleven
  check "standard: no note" ! note_has "persona's voice"
  check "but the one-question rule as before" note_has "Ask at most one question per reply"
  persona_setup nofile
  note_prompt HOME=$T/home VA_VOICE_SUMMARY=eleven
  check "a persona with no file: no note" ! note_has "persona's voice"
}

# A talk tab (specs/talk-mode.md, step 4): VA_IS_TALK=1 stands in for common.sh's process check.
TALK_REPLY=$'## Two ways\n\nMy read: the **queue** wins over `zmx`, see [the spec](specs/x.md).\n\n- First, the file.\n- Second, the tab\n\n```sh\nmac/bin/test\n```\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\n**Spoken:** Which do you want?\n\n**On screen:**\n\n```mermaid\nflowchart LR\n  A --> B\n```\n\nNot spoken either.'
TALK_TEXT="Two ways. My read: the queue wins over zmx, see the spec. First, the file. Second, the tab. Spoken: Which do you want?"
c_talk() {
  print "talk: a talk tab speaks its reply up to the screen marker, cleaned of markdown, with no summary or rewrite call; va-visual gets it whole"
  persona_setup plum "Plum's rules."   # a persona with a file: a coordinator's block would be rewritten
  print -r -- $'#!/bin/zsh -f\ncat > '$T/visual.in > $M/bin/va-visual
  print -r -- T1 > $T/front
  export VA_IS_TALK=1
  stop_hook supa-t1 "$TALK_REPLY"
  finish
  check "no summary or rewrite call" [ ! -e $T/claude.calls ]
  check "the Stop line says the spoken part, and logs talk and its words, no persona" block_stop \
    '.[0] | .say == "'"$TALK_TEXT"'" and .talk == "spoken" and .words == "'${#${=TALK_TEXT}}'"
      and (has("persona") or has("spoken_block") or has("why") | not)'
  check "plays" has "play-end $TALK_TEXT"
  check "va-visual gets the whole reply" [ "$(<$T/visual.in)" = "$TALK_REPLY" ]
  # A last paragraph starting with **Quiet:** is spoken too; a reply that is all screen part says Finished.
  : > $R/hooks.log
  stop_hook supa-t1 $'Thinking it over.\n\n**Quiet:** not quiet in a talk tab.'
  finish
  stop_hook supa-t1 $'**On screen:**\n\n| a | b |'
  finish
  check "a Quiet paragraph is spoken" jq -se '[.[] | select(.event == env.STOP_EVENT) | .say] ==
    ["Thinking it over. Quiet: not quiet in a talk tab.", "Finished."]' $R/hooks.log
  check "the screen part alone: nothing to speak, and why" jq -se '[.[] | select(.event == env.STOP_EVENT)][1]
    | .talk == "nothing to speak" and .why == "no spoken part in the talk reply"' $R/hooks.log
  check "still no call" [ ! -e $T/claude.calls ]
  # Not a talk tab: the same reply (its last paragraph after the marker) gets the summary call, as before.
  export VA_IS_TALK=0
  : > $R/hooks.log
  stop_hook supa-t1 "$TALK_REPLY"
  finish
  check "not a talk tab: one call" [ "$(wc -l < $T/claude.calls 2>/dev/null | tr -d ' ')" = 1 ]
  check "the summary's, with no talk or block logged" block_stop \
    '.[0] | .persona == "plum" and (has("talk") or has("spoken_block") | not)'
}

c_talkcontext() {
  print "talkcontext: a talk tab's prompt context and ask-dialog denial drop the short-summary claim, and the persona's note"
  persona_setup plum "Plum's rules."
  local q=$(/bin/zsh -fc "source $M/config.sh; print -r -- \$VA_ONE_QUESTION")
  local qt=$(/bin/zsh -fc "source $M/config.sh; print -r -- \$VA_ONE_QUESTION_TALK")
  check "the talk rule: the claim dropped" [ -n "$qt" -a "$qt" != "$q" ]
  check "... and nothing else" [ "${q/ and hear only a short spoken summary of each reply/}" = "$qt" ]
  talk_prompt() {  # talk_prompt <0|1>: a voice prompt matching the mark; the context it adds in ctx.out
    print -rn -- "Let's talk." > $R/voice/supa-t1
    if [[ $AGENT == copilot ]]; then
      jq -nc --arg cwd $CWD '{sessionId: "s-talk", cwd: $cwd, prompt: "Let'\''s talk.", transformedPrompt: "Let'\''s talk."}' |
        env VA_IS_TALK=$1 ZMX_SESSION=supa-t1 /bin/zsh $M/hooks/prompt.sh userPromptTransformed |
        jq -r '.modifiedTransformedPrompt | ltrimstr("Let'\''s talk.\n\n")' > $T/ctx.out
    else
      jq -nc --arg cwd $CWD '{hook_event_name: "UserPromptSubmit", cwd: $cwd, prompt: "Let'\''s talk."}' |
        env VA_IS_TALK=$1 ZMX_SESSION=supa-t1 /bin/zsh $M/hooks/prompt.sh | jq -r .hookSpecificOutput.additionalContext > $T/ctx.out
    fi
  }
  deny() {  # deny <0|1>: the ask dialog's denial reason, in deny.out
    if [[ $AGENT == copilot ]]; then
      jq -nc --arg cwd $CWD '{sessionId: "s-talk", cwd: $cwd, toolName: "ask_user", toolArgs: {}}' |
        env VA_IS_TALK=$1 ZMX_SESSION=supa-t1 /bin/zsh $M/hooks/pretool.sh preToolUse | jq -r .permissionDecisionReason > $T/deny.out
    else
      jq -nc --arg cwd $CWD '{hook_event_name: "PreToolUse", cwd: $cwd, tool_name: "AskUserQuestion", tool_input: {}}' |
        env VA_IS_TALK=$1 ZMX_SESSION=supa-t1 /bin/zsh $M/hooks/pretool.sh | jq -r .hookSpecificOutput.permissionDecisionReason > $T/deny.out
    fi
  }
  ctx_has() { grep -qF -- "$1" $T/ctx.out }
  local note="The user's spoken updates come in a persona's voice"
  talk_prompt 1
  check "talk: the talk rule" ctx_has "$qt"
  check "talk: no short-summary claim" ! ctx_has "short spoken summary"
  check "talk: no persona note" ! ctx_has "$note"
  talk_prompt 0
  check "not talk: the rule as before" ctx_has "$q"
  check "not talk: the persona note" ctx_has "$note"
  deny 1
  check "talk: the denial gives the talk rule" [ "$(<$T/deny.out)" = "$qt" ]
  deny 0
  check "not talk: the denial as before" [ "$(<$T/deny.out)" = "$q" ]
}

c_speechtags() {
  print "speechtags: with Scribe v3 batch, a voice prompt's context says the tags and marks are how the user spoke; with any other engine, nothing"
  setup
  local q=$(/bin/zsh -fc "source $M/config.sh; print -r -- \$VA_ONE_QUESTION")
  local line="In the user's spoken prompts, sounds such as (laughter) or (sigh), and the marks [short pause], [long pause] and [next part], come from how they spoke, not from their words"
  tags_prompt() {  # tags_prompt <engine>: a voice prompt matching the mark; the context it adds in ctx.out
    print -rn -- "Well [laughs] okay." > $R/voice/supa-t1
    if [[ $AGENT == copilot ]]; then
      jq -nc --arg cwd $CWD '{sessionId: "s-tags", cwd: $cwd, prompt: "Well [laughs] okay.", transformedPrompt: "Well [laughs] okay."}' |
        env VA_STT_ENGINE=$1 ZMX_SESSION=supa-t1 /bin/zsh $M/hooks/prompt.sh userPromptTransformed |
        jq -r '.modifiedTransformedPrompt | ltrimstr("Well [laughs] okay.\n\n")' > $T/ctx.out
    else
      jq -nc --arg cwd $CWD '{hook_event_name: "UserPromptSubmit", cwd: $cwd, prompt: "Well [laughs] okay."}' |
        env VA_STT_ENGINE=$1 ZMX_SESSION=supa-t1 /bin/zsh $M/hooks/prompt.sh | jq -r .hookSpecificOutput.additionalContext > $T/ctx.out
    fi
  }
  ctx_has() { grep -qF -- "$1" $T/ctx.out }
  tags_prompt scribe-batch
  check "scribe-batch: the tags line" ctx_has "$line"
  check "... with D17's clause" ctx_has "or copy them into anything you write, such as files, code, commits or messages."
  check "... after the one-question rule" ctx_has "$q"
  tags_prompt whisper
  check "whisper: no tags line" ! ctx_has "$line"
  check "... the rule as before" ctx_has "$q"
  tags_prompt scribe
  check "scribe (Realtime, no tags): no tags line" ! ctx_has "$line"
}

for c in $CASES; do
  if [[ $c == copilot:* ]]; then AGENT=copilot STOP_EVENT=agentStop; print -n "[copilot] "
  else AGENT=claude STOP_EVENT=Stop
  fi
  c_${c#copilot:}
done
print "passed $pass, failed $fail"
(( fail == 0 ))
