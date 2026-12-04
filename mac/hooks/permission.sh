#!/bin/zsh
# PermissionRequest (timeout 3600): in a voice tab, speak the request and wait for B (allow) or X
# (deny) from the listener. A request is never denied here (specs/mac-copilot-cli.md, decision 10).
# With no answer by VA_PERMISSION_WAIT_S (3540 s, under the 3600 s timeout), or as soon as the tab
# stops being a voice tab ("voice off", or a typed prompt removing its mark), the hook prints nothing
# and exits, so the agent's own dialog takes over: Claude Code's is already on screen, and Copilot
# draws its own then. Each request has its own file, run/pending/<zmx session>/<nonce>.json, so
# requests at once, in one tab or several, all wait. B and X answer the oldest spoken request of the
# tab in front (VoiceCore's requestToAnswer) by writing <nonce>.decision beside it. In any other
# session common.sh exits and the dialog stays. In desk chat mode (common.sh's desk_chat_mode) the
# request of the tab in front plays the waiting tone too, as a background tab's does.
source ${0:A:h}/common.sh
# A pre-approved Copilot session (--allow-all or --yolo; common.sh's
# copilot_preapproved): with no answer from this hook its own policy allows the call, so the request,
# a subagent's too, is neither said nor waited for, and no file is written.
if [[ $VA_AGENT == copilot && -n $PREAPPROVED ]]; then
  hlog decision none why "pre-approved session" after_s $(elapsed)
  exit 0
fi
answer() {  # answer allow | answer deny <message>
  if [[ $VA_AGENT == copilot ]]; then   # Copilot's permissionRequest output is the decision itself
    jq -nc --arg behavior $1 --arg message "${2-}" \
      '{behavior: $behavior} + if $message == "" then {} else {message: $message} end'
    return
  fi
  jq -nc --arg behavior $1 --arg message "${2-}" \
    '{hookSpecificOutput: {hookEventName: "PermissionRequest", decision: ({behavior: $behavior} + if $message == "" then {} else {message: $message} end)}}'
}
: ${VA_PERMISSION_WAIT_S:=3540}   # the environment wins, for tests
# The queue's cap for this hook's speech: 10 s before its wait ends (the whole wait when that is
# short, as in tests). Set here, not in va-queue.sh, whose default (40 s) is the old 50 s hook's.
: ${VA_QUEUE_PERMISSION_CAP_S:=$(( VA_PERMISSION_WAIT_S > 20 ? VA_PERMISSION_WAIT_S - 10 : VA_PERMISSION_WAIT_S ))}
dir=$VA_RUN/pending/$ZMX_SESSION
mkdir -p $dir
# What a hook that ended without its EXIT trap left in this tab: a request whose hook no longer runs
# or that is older than any hook lives (3600 s: a pid can come back in about 2 h), and an answer
# whose request has ended.
alive() {
  local pid at
  read -r pid at <<< "$(jq -r '"\(.pid // 0) \(.at // 0)"' $1 2>/dev/null)"
  [[ $pid == <-> ]] && (( pid > 1 )) && [[ $at == <->(|.<->) ]] && (( EPOCHREALTIME - at < 3600 )) &&
    kill -0 $pid 2>/dev/null
}
for f in $dir/*.json(N); do alive $f || rm -f $f; done
for f in $dir/*.decision(N); do [[ -f ${f:r}.json ]] || rm -f $f; done

nonce=$(uuidgen)
pending=$dir/$nonce.json decision=$dir/$nonce.decision
# fetch_site <url>: a web fetch said by its site, as "fetch bing.com"; nothing when the URL has no
# host. Both agents' fetch requests (Copilot's web_fetch, Claude Code's WebFetch) have no
# description, so they say this (specs/archive/copilot-voice-parity.md, decision 12).
fetch_site() {
  local host=${${${${1#*://}%%[/?#]*}##*@}%%:*}
  host=${host#www.}
  [[ -n $host ]] && print -r -- "fetch $host"
}
if [[ $VA_AGENT == copilot ]]; then
  if [[ $(field .toolName) == web_fetch ]]; then
    # The URL is in the request's toolInput, or else in the arguments pretool.sh saved.
    url=$(field .toolInput.url)
    [[ -n $url ]] || url=$(jq -r 'select(.toolName == "web_fetch") | .toolArgs.url // empty' \
      $VA_RUN/tmp/$ZMX_SESSION/tool.json 2>/dev/null)
    what=$(fetch_site "$url")
  else
    # Copilot's toolInput has only the command; its description came in preToolUse, saved by pretool.sh.
    what=$(jq -r --argjson request "$INPUT" \
      'select(.toolName == $request.toolName and .toolArgs.command == $request.toolInput.command) | .toolArgs.description // empty' \
      $VA_RUN/tmp/$ZMX_SESSION/tool.json 2>/dev/null)
  fi
  [[ -n ${what-} ]] || what=$(field '.toolInput.description // .toolName')
else
  [[ $(field .tool_name) == WebFetch ]] && what=$(fetch_site "$(field .tool_input.url)")
  [[ -n ${what-} ]] || what=$(field '.tool_input.description // .tool_name')
fi
# The request names its tab as the listener does (Curtis, 2026-11-14): the session's title, the
# last custom-title line of Claude Code's transcript (set by /rename) or else its last ai-title, or
# Copilot's workspace.yaml name (VA_COPILOT_STATE stands in for its folder, for tests); the folder
# until the session has a title. A subagent's request is worded the same on both agents, naming its
# tab, never saying a subagent asks (Curtis, 2026-11-16, specs/archive/copilot-voice-parity.md, decision E;
# Claude Code said "A subagent" from its input's agent_id until then): the title says which tab B and
# X answer in. A background agent's dialog shows only once this hook steps aside. The listener's
# reminders say this same text, and landing on the tab says its title once. A Copilot subagent's
# payload (agentId) has its own id as sessionId, so its tab's title is under parentAgentId.
if [[ $VA_AGENT == copilot ]]; then
  who=$(sed -n 's/^name:[[:space:]]*//p' \
    ${VA_COPILOT_STATE:-$HOME/.copilot/session-state}/$(field '.parentAgentId // .sessionId')/workspace.yaml 2>/dev/null | head -n 1)
  [[ $who == (\"*\"|\'*\') ]] && who=${who[2,-2]}
else
  who=$(grep -F -e '-title"' -- "$(field .transcript_path)" 2>/dev/null | jq -Rrn '[inputs | fromjson?] |
    ((map(select(.type == "custom-title") | .customTitle | strings | select(. != "")) | last) //
     (map(select(.type == "ai-title") | .aiTitle | strings | select(. != "")) | last)) // empty')
fi
[[ -n $who ]] || who=$PROJECT
spoken="$who requests approval for: ${what%.}. Hold B to allow, X to deny."
# The request is spoken through the speech queue (bin/va-queue.sh), ahead of every queued summary,
# requests oldest first. Its ticket goes when the hook exits (answered or not), which ends its wait.
source $VA_MAC/bin/va-queue.sh
vq_join 0 permission
trap 'rm -f $pending $pending.tmp $decision $VQ_TICKET' EXIT
# Claude Code ends the hook with SIGTERM (Esc, a reject, the timeout), and zsh runs no EXIT trap on a
# signal it doesn't trap: exiting from the trap runs it.
trap 'exit 143' TERM HUP
# "spoken": false until the request is said: till then B and X don't answer it (VoiceCore's
# requestToAnswer); a press in its tab says it instead (a reminder), which marks it spoken.
jq -n --arg nonce $nonce --arg session "$ZMX_SESSION" --arg text "$spoken" --argjson at $START --argjson pid $$ \
  '{nonce: $nonce, session: $session, text: $text, at: $at, pid: $pid, spoken: false}' > $pending.tmp &&
  mv -f $pending.tmp $pending
hlog say "$spoken"
# Spoken in the background, so the wait starts at once: at its turn, while the request still waits
# unsaid (a reminder, a D-pad or L landing or a press in its tab, may say it first), and before the
# queue's cap. Spoken in its tab in front, or when Supacode doesn't answer; a tab in the background
# plays the waiting tone instead, as a summary does, and the request is said when the D-pad or L
# lands there; in desk chat mode the tab in front plays the tone too (desk_chat_mode). va-speak gives
# the file "spoken": true as it plays it (VA_SPEAK_SPOKEN_MARK), so B and X answer it from then on:
# here as its speech starts, and in Mac mode (run/remote/active, specs/archive/mac-bridge.md), where
# the speech waits on the phone behind what it is playing, once the phone starts saying it. So a
# request nobody has heard, one the speaker guard holds included (specs/controller-lock.md), is never
# answerable. The tone is bin/va-cue's, the phone's in Mac mode.
# A second line logs the wait and the engine.
( trap - EXIT
  unsaid() { [[ -f $pending && $(jq -r '.spoken' $pending 2>/dev/null) == false ]] }
  if ! vq_wait ended unsaid; then
    vq_leave $VQ_RESULT
    hlog queue "$VQ_RESULT" queue_s $VQ_WAITED_S
    exit 0
  fi
  front=$(supacode tab list -f 2>/dev/null)
  played=spoke
  [[ -n $front && supa-${(L)front} != $ZMX_SESSION ]] && played=tone
  desk_chat_mode && played=tone   # in chat mode the tab in front waits too (decision 9 of specs/desk-chat-mode.md)
  vq_leave $played
  if ! vq_settle unsaid || (( EPOCHREALTIME > START + VA_QUEUE_PERMISSION_CAP_S )); then
    result=ended; unsaid && result="gave up"
    vq_leave $result
    hlog queue $result queue_s $VQ_WAITED_S settle_s $VQ_SETTLED_S
    exit 0
  fi
  if [[ $played == tone ]]; then
    $VA_MAC/bin/va-cue request
    vq_release
    hlog queue_s $VQ_WAITED_S waiting "$spoken"
    exit 0
  fi
  # va-speak marks the request spoken once it plays it: here as its speech starts, in Mac mode once
  # the phone starts it. So a request the speaker guard holds (specs/controller-lock.md, D6) is never
  # marked, and B and X can't answer what nobody heard. Until 2026-11-25 the hook marked it itself here
  # outside Mac mode.
  export VA_SPEAK_SPOKEN_MARK=$pending
  # The hook may have exited (answered, or stepped aside, its trap run) just before here: don't leave
  # the file behind, and don't say a request that has ended.
  if ! kill -0 $$ 2>/dev/null; then
    rm -f $pending
    vq_release
    vq_leave ended
    hlog queue ended queue_s $VQ_WAITED_S
    exit 0
  fi
  say_s=$(elapsed)
  read -r engine first_byte_s cost fallback <<< "$($VA_MAC/bin/va-speak short "$spoken")"
  vq_release
  hlog queue_s $VQ_WAITED_S say_s $say_s engine "${engine:-stopped}" ${${first_byte_s:#-}:+first_byte_s} ${${first_byte_s:#-}:+$first_byte_s} \
    ${${cost:#-}:+character_cost} ${${cost:#-}:+$cost} ${${fallback:#-}:+fallback} ${${fallback:#-}:+"$fallback"}
) >/dev/null 2>&1 &

# Claude Code shows its dialog during the wait, and answering it there doesn't end this hook (its
# answer is only thrown away). So the hook watches the session file of the Claude Code process it runs
# under, ~/.claude/sessions/<pid>.json (the nearest ancestor that has one, as the listener finds
# sessions; VA_CLAUDE_SESSIONS stands in for the folder, for tests): once it has shown `waiting` and
# then shows anything else, or is gone, the dialog was answered, and the hook steps aside.
claude_file=
if [[ $VA_AGENT != copilot ]]; then
  sessions=${VA_CLAUDE_SESSIONS:-$HOME/.claude/sessions} p=$PPID
  repeat 16; do
    (( p > 1 )) || break
    [[ -f $sessions/$p.json ]] && { claude_file=$sessions/$p.json; break }
    p=$(ps -o ppid= -p $p 2>/dev/null); p=${p//[[:space:]]/}
    [[ $p == <-> ]] || break
  done
fi
# The session's status covers every dialog in it. So the watch counts only a "waiting" that began
# within 2 s of this hook's start, as this request's own dialog does. A background agent's request
# has no dialog open while its hook runs; without this, it would go to the screen whenever another
# dialog in the session closed. Once seen, the dialog counts as open until the status leaves waiting.
arm_after=$(( ${START%.*} * 1000 - 2000 ))
dialog_waiting() {
  local s
  [[ -f $claude_file ]] || return 1
  s=$(<$claude_file) 2>/dev/null || return 1
  [[ $s == *'"status":"waiting"'* ]] || return 1
  [[ -n $dialog_seen ]] && return 0
  [[ $s =~ '"updatedAt":([0-9]+)' ]] && (( match[1] >= arm_after ))
}
dialog_seen=

# The wait: for B or X, while the tab is a voice tab and the dialog unanswered, up to VA_PERMISSION_WAIT_S.
choice= why=
while true; do
  [[ -f $decision ]] && choice=$(jq -r '.decision // ""' $decision 2>/dev/null)
  [[ -n $choice ]] && break
  [[ -f $MARK ]] || voice_on || { why="no longer a voice tab"; break }
  if [[ -n $claude_file ]]; then
    if dialog_waiting; then dialog_seen=1
    elif [[ -n $dialog_seen ]]; then why="answered on screen"; break
    fi
  fi
  (( EPOCHREALTIME - START < VA_PERMISSION_WAIT_S )) || { why="time limit"; break }
  zselect -t 20
done
case $choice in
  allow) hlog decision allow after_s $(elapsed); answer allow ;;
  deny)  hlog decision deny after_s $(elapsed); answer deny "Denied by voice." ;;
  *)     hlog decision none why "$why" after_s $(elapsed) ;;   # no output: the agent's dialog takes over
esac
exit 0
