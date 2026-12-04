#!/bin/zsh -f
# remote-speech.sh: phone mode in bin/va-speak, bin/va-cue and the hooks (specs/archive/mac-bridge.md, step 7,
# Decision 21): while run/remote/active exists, each item goes to the bridge for the phone instead of
# playing. It runs a copy of mac/ in a temporary folder, with its own run/ (VA_RUN unset, so the copy's
# config.sh puts it in the copy; checked before anything runs), the say engine, and stubs first on
# PATH: curl stands in for the bridge (it records each item's JSON body, never its config on stdin,
# and answers with the NDJSON lines the case writes to `phone`), and say, ffplay, afplay, supacode
# and claude log what they would play to events.log instead. HOME is a fake whose keys file holds
# VA_BRIDGE_TOKEN=test, so no real key is read, and ZDOTDIR is an empty folder, so the zsh that runs
# va-speak and va-cue by their shebangs skips ~/.zshenv, which would put the real ffplay back in
# front. The flag is only ever written in the copy's run/. Nothing plays, nothing reaches the bridge
# on 8787, and the live mac/run/ is never touched.
#   mac/test/remote-speech.sh [case ...]
# About 30 s for every case. Prints each check; exits 1 if any failed.
# Both agents (specs/archive/copilot-voice-parity.md, step 7): copilot:<case> runs <case> with VA_AGENT=copilot,
# the Stop hook as Copilot's detached agentStop (a made-up events.jsonl per call) and requests in
# Copilot's payload, with a copilot stub that answers as the claude stub does. The hooks' cases run
# under both: order (Mac mode's POSTs to the bridge in the order the turns ended) and hooks (a
# request spoken once the phone starts it, the background tones as cues) and chatmode (desk chat
# mode's run/desk-mode ignored while the phone's Mac mode is on) and guard (the speaker guard
# skipped in Mac mode, through the queue to the phone; specs/controller-lock.md). The rest are va-speak's
# and va-cue's own, with no hook, so they run once.
emulate zsh
setopt extendedglob
zmodload zsh/datetime zsh/zselect

mac=${0:A:h:h}
CASES=("$@"); (( $#CASES )) || CASES=(items voice ends paused usr1 mark fail cue kill lastjson fromend noflag order hooks chatmode guard
  copilot:order copilot:hooks copilot:chatmode copilot:guard)
AGENT=claude
export STOP_EVENT=Stop   # hooks.log's event for the Stop hook: agentStop with Copilot

T=$(mktemp -d ${TMPDIR:-/tmp}/va-remote-speech.XXXXXX) || exit 1
T=${T:A}
trap 'pkill -f "$T/" 2>/dev/null; rm -rf $T' EXIT
M=$T/repo/mac R=$T/repo/mac/run EV=$T/events.log CWD=$T/voice-actions
mkdir -p $T/stubs $T/zdot $T/home/.config/voice-actions $CWD
print -r -- 'VA_BRIDGE_TOKEN=test' > $T/home/.config/voice-actions/env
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
if [[ -n $out ]]; then print -rn -- "$text" > $out; exit 0; fi
log say-start $text; wait_s 0.1; log say-end $text'
stub ffplay 'file=
while (( $# )); do [[ $1 == -i ]] && { file=$2; break }; shift; done
text=$(<$file)
log play-start $text; wait_s 0.1; log play-end $text'
stub afplay 'log tone-start $*'
stub supacode '[[ "$*" == "tab list -f" && -f '$T'/front ]] && cat '$T'/front; exit 0'
stub claude 'text=$(cat)
[[ $text == (#b)*DELAY=([0-9.]##)* ]] && wait_s $match[1]
print -r -- "${text%% DELAY=*}"'
# copilot -p "<instructions> … <reply>\n<input>\n</reply>" …: the same, from the input between the tags.
{ print -r -- "#!/bin/zsh -f"$'\n'"source $T/stubs/_log"; cat <<'EOF'
p=${2-} text=
for tag in reply update; do
  [[ $p == *$'\n<'$tag$'>\n'* ]] || continue
  text=${p#*$'\n<'$tag$'>\n'}; text=${text%$'\n</'$tag'>'}; break
done
[[ $text == (#b)*DELAY=([0-9.]##)* ]] && wait_s $match[1]
print -r -- "${text%% DELAY=*}"
EOF
} > $T/stubs/copilot; chmod +x $T/stubs/copilot
# curl: the bridge. Its config on stdin (-K -) is only checked for the token's line, never written
# down. /remote/cue records its body and answers 202, or 409 (exit 22) while cue.fail exists.
# /remote/speak records its body, then runs `phone`, one step a line: "wait <s>", "hang" (60 s),
# "fail <exit> <http code>" (stderr as curl --fail writes it, then that exit), "started <from>",
# "paused <at>", or "done" or "stopped"; with no `phone`, started 0 and done.
stub curl 'url=${@[-1]} body=
while (( $# )); do [[ $1 == --data-binary ]] && { body=$2; shift }; shift; done
[[ "$(cat)" == "header = \"Authorization: Bearer test\"" ]] && : > '$T'/token.ok
case $url in
  http://127.0.0.1:8787/remote/cue)
    print -r -- "$body" >> '$T'/cues
    [[ -f '$T'/cue.fail ]] && { print -u2 "curl: (22) The requested URL returned error: 409"; exit 22 }
    exit 0 ;;
  http://127.0.0.1:8787/remote/speak) ;;
  *) exit 7 ;;
esac
json=$(jq -c . ${body#@})
print -r -- "$json" >> '$T'/bodies
what=$(jq -r "\"\(.kind) \(.text)\"" <<< $json)
log curl-start $what
trap "log curl-killed \$what; exit 143" TERM
steps=("started 0" done)
[[ -f '$T'/phone ]] && steps=(${(f)"$(<'$T'/phone)"})
for step in $steps; do
  case $step in
    wait\ *) wait_s ${step#wait } ;;
    hang) wait_s 60 ;;
    fail\ *) read -r rc code <<< ${step#fail }
             print -u2 "curl: ($rc) The requested URL returned error: $code"; print -u2; print -u2 "$code 0.001 0"
             log curl-end $what; exit $rc ;;
    started\ *) print -r -- "{\"event\":\"started\",\"from\":${step#started }}" ;;
    paused\ *) print -r -- "{\"event\":\"paused\",\"at\":${step#paused }}" ;;
    *) print -r -- "{\"event\":\"$step\"}" ;;
  esac
done
log curl-end $what'

mkdir -p $T/claude-sessions
export ZDOTDIR=$T/zdot PATH=$T/stubs:$PATH HOME=$T/home VA_VOICE_SUMMARY=say VA_VOICE_SHORT=say \
  VA_SUGGESTION_WAIT_S=0 VA_CLAUDE_SESSIONS=$T/claude-sessions VA_IS_COORDINATOR=0 VA_IS_TALK=0 VA_COPILOT_STATE=$T/copilot-state
unset VA_RUN VA_SUMMARY VA_AGENT VA_DETACHED ZMX_SESSION SUPACODE_WORKTREE_ID VA_ELEVEN_URL VA_KOKORO_URL \
  VA_QUEUE_SUMMARY_CAP_S VA_QUEUE_PERMISSION_CAP_S VA_PERMISSION_WAIT_S CLAUDE_JOB_DIR VA_SPEAK_SPOKEN_MARK \
  VA_SPEAK_VOICE VA_EXTRA_LEAD_MS VA_SLOW_COPY VA_VOICE_DEFAULT
# The Copilot cases' session's own folder, a main session's (no created_by_session_id, no name), so
# the hooks' child check (hooks/child.sh) finds it and logs no "child check failed".
mkdir -p $T/copilot-state/54c69f51-50ff-4b87-adba-fdade826d408 &&
  print -r -- "id: 54c69f51-50ff-4b87-adba-fdade826d408" > $T/copilot-state/54c69f51-50ff-4b87-adba-fdade826d408/workspace.yaml

pass=0 fail=0
ok()  { print -r -- "  ok   $*"; (( pass += 1 )) }
bad() { print -r -- "  FAIL $*"; (( fail += 1 )) }
check() {  # check <what> [!] <cmd...>
  local what=$1 neg=0 rc; shift
  [[ $1 == ! ]] && { neg=1; shift }
  "$@" >/dev/null 2>&1; rc=$?
  if (( (rc == 0) != neg )); then ok $what; else bad $what; fi
}
is() {  # is <what> <value> <pattern>
  if [[ $2 == ${~3} ]]; then ok $1; else bad "$1: got '$2'"; fi
}
sleep_s() { integer cs=$(( $1 * 100 )); zselect -t $cs; return 0 }

setup() {  # a fresh copy and run/ for each case
  pkill -f "$M/" 2>/dev/null
  rm -rf $T/repo $T/front $T/phone $T/cue.fail $T/bodies $T/cues $T/token.ok $T/waiting $EV
  mkdir -p $M
  cp -R $mac/config.sh $mac/vocabulary.txt $mac/prompts $mac/hooks $mac/bin $M/
  cp -R $mac:h/shared $M:h/   # the spoken-reply guidance stop.sh reads (config.sh, VA_SPEECH)
  print -r -- "VA_AGENT=$AGENT"$'\nVA_VOICE_DEFAULT=say' > $M/config.local.sh
  # Nothing runs unless the copy's config points at the copy.
  local where=$(/bin/zsh -fc "source $M/config.sh; print -r -- \$VA_MAC \$VA_RUN")
  [[ $where == "$M $R" ]] || { print "the copy's config points elsewhere: $where"; exit 1 }
  # Every command that makes a sound or reaches the bridge is a stub, in a zsh started by a shebang too.
  local w
  for w in say afplay ffplay curl claude copilot supacode; do
    [[ $(/bin/zsh -c "whence -p $w") == $T/stubs/$w ]] || { print "unsafe: $w is not stubbed"; exit 1 }
  done
  mkdir -p $R/voice
  : > $R/voice/supa-t1; : > $R/voice/supa-t2; : > $R/voice/supa-t3
  : > $EV
}
phone_on() { [[ $R == $T/* ]] && mkdir -p $R/remote && : > $R/remote/active }   # Mac mode, in the copy only

speak() { out=$(/bin/zsh $M/bin/va-speak "$@"); rc=$? }   # va-speak in the copy: its line in out, its exit in rc
bg_speak() { /bin/zsh $M/bin/va-speak "$@" > $T/out & SP=$! }   # in the background: its pid in SP
body_is() { jq -e "${@:2}" <<< "$(sed -n ${1}p $T/bodies 2>/dev/null)" }   # body_is <n> [<jq args>] <jq>: the nth item sent
last_log() { jq -e "$1" <<< "$(tail -1 $R/speak.log 2>/dev/null)" }   # last_log <jq>: speak.log's last line
events() { [[ -f $EV ]] && cut -d' ' -f2- $EV }
has() { events | grep -qxF -- "$1" }
at() { grep -m1 -F -- " $1" $EV | cut -d' ' -f1 }
order() {  # order <event>...: each happened, in this order
  local prev=0 t e
  for e in "$@"; do
    t=$(at "$e"); [[ -n $t ]] || return 1
    (( t >= prev )) || return 1
    prev=$t
  done
}
played_nothing() { ! events | grep -qE '^(play|say|tone)-' }
wait_for() {  # wait_for <seconds> <cmd...>
  local deadline=$(( EPOCHREALTIME + $1 )); shift
  while ! "$@"; do (( EPOCHREALTIME < deadline )) || return 1; sleep_s 0.05; done
  return 0
}
pending() {  # pending <file>: a permission request's file, not yet spoken
  mkdir -p ${1:h}
  jq -nc '{nonce: "n1", session: "supa-t3", text: "Run the tests?", spoken: false}' > $1
}
stop_hook() {  # stop_hook <session> <text>: the Stop hook, in the background. "DELAY=<s>" delays its summary.
  if [[ $AGENT == copilot ]]; then   # agentStop on a made-up events.jsonl, rerun detached at once
    # The reply alone, with no owner prompt, so the summary's input is the reply as the claude stub's is.
    local f=$(mktemp $T/events.XXXXXX)
    jq -nc --arg m "$2" '{type: "assistant.message", data: {content: $m}}' > $f
    jq -c --arg cwd $CWD --arg t $f '.cwd = $cwd | .transcriptPath = $t' $mac/test/fixtures/copilot/agentStop.json |
      ZMX_SESSION=$1 /bin/zsh $M/hooks/stop.sh agentStop &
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
req() { local f=($R/pending/*/*.json(N)); print -r -- ${f[1]-} }
answer() { local f=$(req); jq -nc --arg n "$(jq -r .nonce $f)" --arg d $1 '{nonce: $n, decision: $d}' > ${f:r}.decision }
idle() { ! pgrep -qf "$M/hooks/" }
finish() { wait_for 30 idle || { print "  hooks still running"; pkill -f "$M/hooks/" } }

c_items() {
  print "items: short, summary and replay each go to the phone as the right item, and nothing plays here"
  setup; phone_on
  speak short "Hello."
  check "short: its item" body_is 1 '.kind == "short" and .text == "Hello." and .session == null and .intro == null and .from_s == 0
    and .voice == "say"'
  is "short: the caller's line" "$out" "phone [0-9].[0-9][0-9] 0 -"
  check "short: its speak.log line" last_log '.kind == "short" and .engine == "phone" and .result == "done"
    and .start_s == 0 and (.first_audio_s | type) == "number"'
  : > $T/waiting
  speak summary "Alpha news." supa-t1 --intro "Voice work." --waiting $T/waiting
  check "summary: its item, the intro only as its intro" body_is 2 '.kind == "summary" and .text == "Alpha news."
    and .session == "supa-t1" and .intro == "Voice work." and (.from_s | type) == "number" and .from_s == 0 and .voice == "say"'
  is "summary: the caller's line" "$out" "phone [0-9].[0-9][0-9] 0 -"
  check "summary: its speak.log line" last_log '.kind == "summary" and .session == "supa-t1" and .engine == "phone" and .result == "done"'
  speak replay supa-t1
  check "replay: its item, the text from last.json" body_is 3 '.kind == "replay" and .text == "Alpha news."
    and .session == "supa-t1" and .intro == null and .from_s == 0 and .voice == "say"'
  is "replay: the caller's line" "$out" "phone [0-9].[0-9][0-9] 0 -"
  check "replay: its speak.log line" last_log '.kind == "replay" and .engine == "phone" and .result == "done"'
  check "nothing played here, the intro neither" played_nothing
  check "only three items sent" [ "$(wc -l < $T/bodies | tr -d ' ')" = 3 ]
  check "the token went on curl's stdin" test -f $T/token.ok
  check "nothing left playing" [ ! -e $R/playing.json ]
}

c_voice() {
  print "voice: each item names the voice it would play in here, for the phone"
  setup; phone_on
  # Two ElevenLabs names from the copy's catalog, never written here (specs/voice-catalog.md, decision 7).
  local v=(${(f)"$(/bin/zsh -fc "source $M/config.sh; print -rl -- \$VA_ELEVEN_OFFERED[1,2]")"})
  print -r -- "VA_ELEVEN_VOICE=$v[1]" >> $M/config.local.sh
  VA_VOICE_SUMMARY=eleven speak summary "Alpha." supa-t1
  check "eleven: the ElevenLabs voice's name" body_is 1 --arg v "$v[1]" '.kind == "summary" and .voice == $v'
  VA_VOICE_SUMMARY=kokoro speak summary "Bravo." supa-t1
  check "kokoro: the engine" body_is 2 '.kind == "summary" and .voice == "kokoro"'
  VA_VOICE_SUMMARY=kokoro speak replay supa-t1
  check "a replay: the summary engine's" body_is 3 '.kind == "replay" and .voice == "kokoro"'
  VA_SPEAK_VOICE=$v[2] speak short "Going ahead."
  check "VA_SPEAK_VOICE: its name, whatever the engine" body_is 4 --arg v "$v[2]" '.kind == "short" and .voice == $v'
  print -r -- 'VA_ELEVEN_VOICE=abc123' >> $M/config.local.sh
  VA_VOICE_SHORT=eleven speak short "Hello."
  check "a voice ID with no name: the ID" body_is 5 '.kind == "short" and .voice == "abc123"'
  # The inworld engine (specs/inworld-fallback.md step 13): the Inworld voice's name, which the phone
  # speaks in Inworld; VA_SPEAK_VOICE=Sienna the same.
  VA_VOICE_SUMMARY=inworld speak summary "Charlie." supa-t1
  check "inworld: the Inworld voice's name" body_is 6 '.kind == "summary" and .voice == "Sienna"'
  VA_SPEAK_VOICE=Sienna speak short "Sienna by name."
  check "VA_SPEAK_VOICE=Sienna: her name" body_is 7 '.kind == "short" and .voice == "Sienna"'
  check "nothing played here" played_nothing
}

c_ends() {
  print "ends: done deletes the waiting file, stopped keeps it"
  setup; phone_on
  : > $T/waiting
  speak summary "Bravo." supa-t1 --waiting $T/waiting
  check "done: the waiting file is gone" [ ! -e $T/waiting ]
  is "done: exit 0" $rc 0
  : > $T/waiting
  print -l "started 0" stopped > $T/phone
  speak summary "Charlie." supa-t1 --waiting $T/waiting
  check "stopped: the waiting file stays" [ -e $T/waiting ]
  is "stopped: the caller's line" "$out" "stopped - - -"
  is "stopped: exit 143" $rc 143
  check "stopped: its speak.log line" last_log '.engine == "phone" and .result == "stopped"'
  print -l "wait 0.2" stopped > $T/phone
  speak summary "Charlie." supa-t1 --waiting $T/waiting
  check "stopped before it started (the mode's end): the waiting file stays" [ -e $T/waiting ]
  is "stopped before it started: the caller's line" "$out" "stopped - - -"
  check "nothing played here" played_nothing
  check "nothing left playing" [ ! -e $R/playing.json ]
}

c_paused() {
  print "paused: the phone's X tap writes run/paused.json with its at; a resume sends from_s; a short item doesn't pause"
  setup; phone_on
  : > $T/waiting
  print -l "started 0" "wait 0.2" "paused 2.5" > $T/phone
  speak summary "Delta." supa-t1 --waiting $T/waiting
  check "paused.json: the session, its at, the waiting file, no download" jq -e --arg w $T/waiting \
    '.session == "supa-t1" and .position == 2.5 and .waiting == [$w] and .download_pid == null and (.pid | type) == "number"' $R/paused.json
  check "the waiting file stays" [ -e $T/waiting ]
  is "the caller's line" "$out" "paused - - -"
  is "exit 0" $rc 0
  check "its speak.log line" last_log '.engine == "phone" and .result == "paused"'
  check "nothing left playing" [ ! -e $R/playing.json ]
  # B's resume, as the listener runs it: va-speak replay <session> <position> --waiting <files>.
  rm -f $R/paused.json
  print -l "started 3.25" "wait 0.2" "paused 6.5" > $T/phone
  speak replay supa-t1 3.25 --waiting $T/waiting
  check "a resume sends from_s above 0, as a number" body_is 2 '.kind == "replay" and .text == "Delta." and .from_s == 3.25'
  check "its pause writes the at it was given" jq -e '.position == 6.5 and .session == "supa-t1"' $R/paused.json
  check "playing.json had start_s from the phone's from" last_log '.kind == "replay" and .start_s == 3.25 and .result == "paused"'
  rm -f $R/paused.json
  print -l "started 0" "paused 1" > $T/phone
  speak short "Echo."
  check "short: no paused.json" [ ! -e $R/paused.json ]
  is "short: handled as stopped" "$out" "stopped - - -"
  check "short: its speak.log line" last_log '.kind == "short" and .result == "stopped"'
}

c_usr1() {
  print "usr1: a desk X tap (SIGUSR1) mid-item ends the POST and pauses at from plus the time since started"
  setup; phone_on
  : > $T/waiting
  print -l "started 1.5" hang > $T/phone
  bg_speak summary "Foxtrot." supa-t1 --waiting $T/waiting
  wait_for 5 test -f $R/playing.json
  check "playing.json: this va-speak, start_s from the phone, no lead, the POST as its player" jq -e --argjson pid $SP --arg w $T/waiting \
    '.pid == $pid and .session == "supa-t1" and .start_s == 1.5 and .lead_ms == 0 and (.started | type) == "number"
      and (.players | length) == 1 and .waiting == [$w]' $R/playing.json
  local curl_pid=$(jq '.players[0]' $R/playing.json 2>/dev/null)
  check "the player is the curl stub" eval '[[ $(ps -o command= -p $curl_pid) == *stubs/curl* ]]'
  sleep_s 0.6
  kill -USR1 $SP
  wait $SP; rc=$?
  check "the curl stub was killed" wait_for 2 has "curl-killed summary Foxtrot."
  check "paused.json: from plus the time since started, named by its va-speak" jq -e --argjson pid $SP \
    '.pid == $pid and .session == "supa-t1" and .position > 1.95 and .position < 2.9 and .download_pid == null' $R/paused.json
  is "the caller's line" "$(<$T/out)" "paused - - -"
  is "exit 0" $rc 0
  check "the waiting file stays" [ -e $T/waiting ]
  check "nothing left playing" [ ! -e $R/playing.json ]
  # Before the phone starts, nothing plays yet: a SIGUSR1 changes nothing.
  rm -f $R/paused.json
  print -l "wait 0.8" "started 0" "wait 0.2" done > $T/phone
  bg_speak summary "Golf." supa-t1 --waiting $T/waiting
  sleep_s 0.4
  kill -USR1 $SP
  wait $SP; rc=$?
  check "before started: no pause" [ ! -e $R/paused.json ]
  is "before started: it plays on, to done" "$(<$T/out)" "phone [0-9].[0-9][0-9] 0 -"
}

c_mark() {
  print "mark: the request named in VA_SPEAK_SPOKEN_MARK is marked spoken only once started arrives"
  setup; phone_on
  local f=$R/pending/supa-t3/n1.json
  pending $f
  print -l "wait 0.8" "started 0" "wait 0.2" done > $T/phone
  export VA_SPEAK_SPOKEN_MARK=$f
  bg_speak short "Run the tests?"
  unset VA_SPEAK_SPOKEN_MARK
  sleep_s 0.4
  check "short: unspoken before started" jq -e '.spoken == false' $f
  wait $SP
  check "short: spoken once started, the rest kept" jq -e '.spoken == true and .nonce == "n1" and .session == "supa-t3"' $f
  pending $f
  export VA_SPEAK_SPOKEN_MARK=$f
  bg_speak summary "Hotel." supa-t1
  unset VA_SPEAK_SPOKEN_MARK
  sleep_s 0.4
  check "summary: unspoken before started" jq -e '.spoken == false' $f
  wait $SP
  check "summary: spoken once started" jq -e '.spoken == true' $f
  pending $f
  print -l "wait 0.2" stopped > $T/phone
  VA_SPEAK_SPOKEN_MARK=$f speak short "Run the tests?"
  check "stopped before it started: never marked" jq -e '.spoken == false' $f
  rm -f $f
  rm -f $T/phone
  VA_SPEAK_SPOKEN_MARK=$f speak short "Run the tests?"
  check "a request that has ended isn't written back" [ ! -e $f ]
}

c_fail() {
  print "fail: a POST that fails before started (a 409, the bridge down) plays on the Mac, and is logged"
  setup; phone_on
  print -r -- "fail 22 409" > $T/phone
  speak short "India."
  check "it played here" has "say-start India."
  is "the caller's line is the Mac's" "$out" "say - - -"
  check "speak.log: the failure and why, then the Mac's line" jq -se '.[-2].engine == "phone" and .[-2].result == "failed"
    and (.[-2].reason | startswith("curl exit 22, HTTP 409: curl: (22)")) and .[-1].engine == "say" and .[-1].result == "done"' $R/speak.log
  : > $EV; : > $T/waiting
  speak summary "Juliet." supa-t1 --intro "Voice work." --waiting $T/waiting
  check "a summary: its intro said here, then the summary" order "say-start Voice work." "say-end Voice work." "play-start Juliet."
  check "played to the end: the waiting file is gone" [ ! -e $T/waiting ]
  check "saved here, as the Mac's" jq -e '.format == "aiff" and .text == "Juliet."' $R/tmp/supa-t1/last.json
  local f=$R/pending/supa-t3/n1.json
  pending $f
  : > $EV
  print -r -- "fail 7 000" > $T/phone
  VA_SPEAK_SPOKEN_MARK=$f speak short "Run the tests?"
  check "the bridge down: it played here" has "say-start Run the tests?"
  check "and the request is marked spoken as it plays here" jq -e '.spoken == true' $f
  check "no curl stub was killed" ! grep -q curl-killed $EV
}

c_cue() {
  print "cue: va-cue plays the tone at the desk, sends {cue} in Mac mode, and plays it when that POST fails"
  setup
  /bin/zsh $M/bin/va-cue waiting
  check "no flag: the tone" has "tone-start /System/Library/Sounds/Glass.aiff"
  check "no flag: nothing sent" [ ! -e $T/cues ]
  phone_on
  : > $EV
  /bin/zsh $M/bin/va-cue waiting; local rc=$?
  check "Mac mode: {cue} sent" [ "$(<$T/cues)" = '{"cue":"waiting"}' ]
  check "Mac mode: no tone here" played_nothing
  is "Mac mode: exit 0" $rc 0
  : > $T/cue.fail
  /bin/zsh $M/bin/va-cue request
  check "the POST failed: sent, then the tone here" eval '[[ $(tail -1 $T/cues) == "{\"cue\":\"request\"}" ]] && has "tone-start /System/Library/Sounds/Glass.aiff"'
  /bin/zsh $M/bin/va-cue 2>/dev/null; rc=$?
  is "no name: exit 64" $rc 64
}

c_kill() {
  print "kill: a barge-in mid-item ends the POST and leaves the waiting file"
  setup; phone_on
  : > $T/waiting
  print -l "started 0" hang > $T/phone
  bg_speak summary "Kilo." supa-t1 --waiting $T/waiting
  wait_for 5 test -f $R/playing.json
  # The listener's pkill of speechProcessPattern, which here also names the curl stub (its command line
  # starts /bin/zsh, not curl); this copy's processes only.
  local pids=() p
  for p in $(pgrep -f "^/bin/zsh [^ ]*bin/va-speak |stubs/curl .*-A va-speak "); do
    [[ $(ps -o command= -p $p) == *$T/* ]] && pids+=($p)
  done
  check "the pattern finds va-speak and the POST" [ ${#pids} -ge 2 ]
  kill $pids
  wait $SP
  check "the POST ended" wait_for 2 has "curl-killed summary Kilo."
  check "the waiting file stays" [ -e $T/waiting ]
  check "its speak.log line" last_log '.engine == "phone" and .result == "stopped"'
  check "no paused.json" [ ! -e $R/paused.json ]
  check "nothing left playing" [ ! -e $R/playing.json ]
  check "nothing played here" played_nothing
}

c_lastjson() {
  print "lastjson: a summary sent to the phone keeps its text as last.json's format phone at started, and no older audio"
  setup; phone_on
  local S=$R/tmp/supa-t1
  mkdir -p $S
  print -rn -- "older audio" > $S/last.pcm; : > $S/last.aiff
  jq -nc '{engine: "eleven", format: "pcm", text: "Older."}' > $S/last.json
  print -l "wait 0.2" stopped > $T/phone
  speak summary "Lima." supa-t1
  check "stopped before it started: last.json and its audio as they were" eval \
    '[[ $(jq -r .text $S/last.json) == Older. && -f $S/last.pcm && -f $S/last.aiff ]]'
  rm -f $T/phone
  speak summary "Mike." supa-t1
  check "started: last.json is the phone's" jq -e '. == {engine: "phone", format: "phone", text: "Mike."}' $S/last.json
  check "and the older audio is gone" [ ! -e $S/last.pcm -a ! -e $S/last.aiff ]
  speak replay supa-t1
  check "a replay on the phone sends this summary's text" body_is 3 '.kind == "replay" and .text == "Mike."'
  speak short "November."
  speak summary "Oscar."
  check "short speech and a summary with no session keep nothing" [ "$(print -l $R/tmp/*/last.json(N))" = $S/last.json ]
  check "no work folders left" [ -z "$(print $R/tmp/speak.*(N))" ]
}

c_fromend() {
  print "fromend: X from the end's -10 goes to the phone as from_s -10, for the phone to work out (Decision 10), and a POST that fails works it out here"
  setup; phone_on
  local S=$R/tmp/supa-t1
  : > $T/waiting
  speak summary "Mike." supa-t1 --waiting $T/waiting
  check "done: last.json is the text, with no length" jq -e '. == {engine: "phone", format: "phone", text: "Mike."}' $S/last.json
  check "done: the waiting file is gone" [ ! -e $T/waiting ]
  # X from the end writes run/paused.json at -10 (VoiceCore's endPaused); B resumes it as the listener runs it.
  : > $T/waiting
  print -l "started 12" done > $T/phone
  speak replay supa-t1 -10.000 --waiting $T/waiting
  check "B's resume goes to the phone as a replay from -10, as it is" body_is 2 \
    '.kind == "replay" and .text == "Mike." and .session == "supa-t1" and .from_s == -10'
  check "speak.log's start_s is where the phone started" last_log '.engine == "phone" and .start_s == 12 and .result == "done"'
  check "played to the end: the waiting file is gone" [ ! -e $T/waiting ]
  check "nothing played here" played_nothing
  # The bridge down: played here from the saved audio, -10 worked out from its 22 s.
  head -c $(( 22 * 48000 )) /dev/zero | tr '\0' a > $S/last.pcm
  jq -nc '{engine: "eleven", format: "pcm", text: "Oscar."}' > $S/last.json
  print -r -- "fail 7 000" > $T/phone
  speak replay supa-t1 -10.000
  check "the POST had from_s -10" body_is 3 '.kind == "replay" and .text == "Oscar." and .from_s == -10'
  check "then it played here, from 10 s before the end" last_log '.engine == "eleven" and .start_s == 12 and .result == "done"'
}

c_noflag() {
  print "noflag: without the flag nothing changes, but a replay of a phone last.json speaks its text as a summary"
  setup
  speak short "Papa."
  check "short: said here" has "say-start Papa."
  is "short: the caller's line" "$out" "say - - -"
  local f=$R/pending/supa-t3/n1.json
  pending $f
  VA_SPEAK_SPOKEN_MARK=$f speak short "Run the tests?"
  check "a mark given anyway: marked as it plays" jq -e '.spoken == true' $f
  local S=$R/tmp/supa-t1
  : > $T/waiting
  speak summary "Quebec." supa-t1 --waiting $T/waiting
  check "summary: played here and saved" eval '[[ $(jq -r .format $S/last.json) == aiff ]] && has "play-start Quebec."'
  check "summary: the waiting file is gone" [ ! -e $T/waiting ]
  check "nothing went to the bridge" [ ! -e $T/bodies ]
  # A desk B replay or resume after Mac mode (Decision 29), with a position: from the start.
  jq -nc '{engine: "phone", format: "phone", text: "Romeo news."}' > $S/last.json
  : > $T/waiting; : > $EV
  speak replay supa-t1 4.5 --waiting $T/waiting
  check "the text played here, as a summary" has "play-start Romeo news."
  check "saved as a summary is: last.json and its audio replace the phone's" eval \
    '[[ $(jq -c . $S/last.json) == "{\"engine\":\"say\",\"format\":\"aiff\",\"text\":\"Romeo news.\"}" && $(<$S/last.aiff) == "Romeo news." ]]'
  check "played to the end: the waiting file is gone" [ ! -e $T/waiting ]
  is "a summary's caller line" "$out" "say - - -"
  is "its exit status" $rc 0
  check "speak.log: a summary from its start" last_log '.kind == "summary" and .session == "supa-t1" and .start_s == 0 and .result == "done"'
  check "still nothing went to the bridge" [ ! -e $T/bodies ]
  check "no work folders left" [ -z "$(print $R/tmp/speak.*(N))" ]
  speak replay supa-t1
  check "the replay after it plays the new audio" has "play-start Romeo news."
  check "speak.log: a replay of the saved audio" last_log '.kind == "replay" and .engine == "say" and .result == "done"'
}

c_order() {
  print "order: two summaries in Mac mode go to the phone one after the other, in the order their turns ended"
  setup; phone_on
  print -l "started 0" "wait 1" done > $T/phone
  stop_hook supa-t1 "Sierra DELAY=1"
  sleep_s 0.3
  stop_hook supa-t2 "Tango DELAY=0.2"   # ready first, its turn ended second
  finish
  check "Sierra, then Tango once Sierra is done" order "curl-start summary Sierra" "curl-end summary Sierra" \
    "curl-start summary Tango" "curl-end summary Tango"
  check "nothing played here" played_nothing
  check "hooks.log: both said by the phone" jq -se 'map(select(.event == env.STOP_EVENT)) | length == 2 and all(.[]; .engine == "phone")' $R/hooks.log
}

c_hooks() {
  print "hooks: in Mac mode a request is spoken only once the phone starts it, and the background tones go as cues"
  setup; phone_on
  print -l "wait 1" "started 0" "wait 0.3" done > $T/phone
  perm_hook supa-t3 "Run the tests"
  wait_for 5 has "curl-start short $REQ"
  check "the request sent to the phone" body_is 1 --arg r "$REQ" '.kind == "short" and .text == $r'
  check "unspoken while the phone hasn't started it" jq -e '.spoken == false' $(req)
  wait_for 5 has "curl-end short $REQ"
  check "spoken once the phone started it" jq -e '.spoken == true' $(req)
  answer allow
  finish
  check "then answered" grep -q '"behavior":"allow"' $T/perm.out
  rm -f $T/phone
  print -r -- T1 > $T/front   # t1 in front: the others are in the background
  stop_hook supa-t2 "Uniform"
  finish
  perm_hook supa-t3 "Run the tests"
  two_cues() { [[ -s $T/cues && $(wc -l < $T/cues | tr -d ' ') == 2 ]] }
  wait_for 5 two_cues
  answer allow
  finish
  check "a background summary's tone and a request's, sent as cues" [ "$(<$T/cues)" = $'{"cue":"waiting"}\n{"cue":"request"}' ]
  check "and no tone here" played_nothing
  check "nothing else went to the phone" [ "$(wc -l < $T/bodies | tr -d ' ')" = 1 ]
}

c_chatmode() {
  print "chatmode: with the desk in chat mode and the phone's Mac mode on, the front tab's speech goes to the phone as before"
  setup; phone_on
  print chat > $R/desk-mode   # the listener's chat mode (specs/desk-chat-mode.md, decision 4): ignored in Mac mode
  print -r -- T1 > $T/front   # t1 in front
  stop_hook supa-t1 "Victor"
  finish
  check "the front tab's summary sent to the phone" has "curl-end summary Victor"
  perm_hook supa-t1 "Run the tests"
  wait_for 5 has "curl-end short $REQ"
  check "the front tab's request sent to the phone" body_is 2 --arg r "$REQ" '.kind == "short" and .text == $r'
  # va-speak marks it on reading the phone's started line, which can come just after the stub's curl-end.
  check "spoken once the phone started it" wait_for 5 eval 'jq -e ".spoken == true" $(req)'
  answer allow
  finish
  check "then answered" grep -q '"behavior":"allow"' $T/perm.out
  check "no waiting cue" [ ! -e $T/cues ]
  check "and nothing played here" played_nothing
}

c_guard() {
  print "guard: with the speaker guard on and the phone's Mac mode on, a summary and a request still go through the queue to the phone; a failed POST plays nothing here"
  setup; phone_on
  print -r -- '{"pid":1}' > $R/speaker-guard   # the listener's (specs/controller-lock.md, D6)
  print -r -- T1 > $T/front   # t1 in front, so its summary is spoken, by the phone
  local t0=$EPOCHREALTIME
  stop_hook supa-t1 "Whiskey"
  finish
  check "the summary went to the phone through the queue" body_is 1 '.kind == "summary" and .text == "Whiskey"'
  check "with no wait on the guard" jq -se 'map(select(.kind == "queue" and .session == "supa-t1")) | .[0].result == "spoke"
    and .[0].waited_for.guard == 0' $R/speak.log
  check "hooks.log: said by the phone" jq -se 'map(select(.event == env.STOP_EVENT)) | .[-1].engine == "phone"' $R/hooks.log
  perm_hook supa-t1 "Run the tests"
  wait_for 5 has "curl-end short $REQ"
  check "a request too" body_is 2 --arg r "$REQ" '.kind == "short" and .text == $r'
  answer allow
  finish
  check "nothing played here" played_nothing
  # The bridge refuses (its mode off): va-speak would fall back to playing here, and the guard holds it.
  print -l "fail 22 409" > $T/phone
  mkdir -p $R/waiting/supa-t2; print -r -- "X-ray" > $R/waiting/supa-t2/1.txt
  speak summary "X-ray" supa-t2 --waiting $R/waiting/supa-t2/1.txt
  check "the POST failed" jq -se 'map(select(.kind == "summary" and .result == "failed")) | length == 1' $R/speak.log
  check "then nothing played here" played_nothing
  check "its stopped line" [ "$out" = "stopped - - -" ]
  check "the waiting file kept" [ -f $R/waiting/supa-t2/1.txt ]
  check "logged as the guard's" last_log '.result == "stopped" and .reason == "speaker guard"'
  # A request the phone started saying stays spoken when the listener stops the item (a phone press's
  # stop, the switch back's A), the guard file there as it normally is in Mac mode: only a local run
  # is unmarked at the guard's stop.
  local f=$R/pending/supa-t3/n1.json
  pending $f
  print -l "started 0" hang > $T/phone
  export VA_SPEAK_SPOKEN_MARK=$f
  bg_speak short "Run the tests?"
  unset VA_SPEAK_SPOKEN_MARK
  wait_for 5 eval 'jq -e ".spoken == true" $f >/dev/null'
  check "the phone started it: spoken" jq -e '.spoken == true' $f
  kill -TERM $SP; wait $SP
  check "stopped by the listener under the guard: still spoken" jq -e '.spoken == true' $f
  rm -f $f $R/speaker-guard
}

for c in $CASES; do
  if [[ $c == copilot:* ]]; then AGENT=copilot STOP_EVENT=agentStop; print -n "[copilot] "
  else AGENT=claude STOP_EVENT=Stop
  fi
  c_${c#copilot:}
done
print "passed $pass, failed $fail"
(( fail == 0 ))
