# Sourced first by every hook. Reads the hook input, and exits at once with no output
# unless this is a Supacode tab (ZMX_SESSION) whose session has a voice mark, or the voice switch is on.
source ${0:A:h}/../config.sh
zmodload zsh/datetime
START=$EPOCHREALTIME
# session-start.sh reads a Copilot input itself, for its child check before va-start, and marks that
# with this process's pid (so a variable of the same name from outside never counts).
[[ ${VA_HOOK_PREREAD-} == $$ ]] || INPUT=$(cat)
# A background session (claude --bg, a coordinator's worker) never speaks, plays a tone or touches a
# tab's voice state. Claude Code sets CLAUDE_JOB_DIR only there; its environment is the background
# service's, not the starting tab's, so its ZMX_SESSION is a stale tab name (specs/archive/mac-coordinator.md).
[[ -z ${CLAUDE_JOB_DIR-} ]] || exit 0
# Copilot's detached run (an experiment that may start `copilot --agent rem-agent -p` with the tab's
# environment after a session of three or more turns) is marked by COPILOT_DETACHED_SESSION=1, and
# is never the tab: it never speaks or writes the tab's status. Not seen in use (2026-11-16).
[[ $VA_AGENT != copilot || ${COPILOT_DETACHED_SESSION-} != 1 ]] || exit 0
[[ -n ${ZMX_SESSION-} ]] || exit 0
# Each machine answers only its own agent's hooks: Copilot's pass the event name as an argument
# (bin/va-hooks) and Claude Code's pass none. So a Claude session on a Copilot machine never speaks or
# writes Copilot's status files, and a Copilot session on a Claude machine is ignored.
[[ $VA_AGENT != copilot || -n ${1-} ]] || exit 0
[[ $VA_AGENT == copilot || -z ${1-} ]] || exit 0
MARK=$VA_RUN/voice/$ZMX_SESSION
# Copilot's input has no event name: bin/va-hooks gives it as the hook's first argument.
if [[ $VA_AGENT == copilot ]]; then EVENT=${1-}
else EVENT=$(print -r -- "$INPUT" | jq -r '.hook_event_name // ""')
fi

field() { print -r -- "$INPUT" | jq -r "$1 // \"\"" }
elapsed() { printf '%.1f' $((EPOCHREALTIME - START)) }
# hlog key value ...: one JSON line in run/hooks.log
hlog() {
  local args=() k
  for k v in "$@"; do args+=(--arg $k "$v"); done
  jq -nc --arg at "$(date +%H:%M:%S)" --arg event "$EVENT" --arg session "$ZMX_SESSION" "${args[@]}" \
    '$ARGS.named' >> $VA_RUN/hooks.log
}

# The summary call runs claude from inside a hook. It has hooks off; if one runs anyway, never speak.
if [[ -n ${VA_SUMMARY-} ]]; then hlog note "hook ran inside the summary call"; exit 0; fi
# ancestor_pid <name>: the pid of the nearest ancestor process whose command name is <name> (or a
# path ending in /<name>); nothing when there is none within 32 steps.
ancestor_pid() {
  local pid=$PPID line
  local -A parent comm
  for line in ${(f)"$(ps -axo pid=,ppid=,comm= 2>/dev/null)"}; do
    line=${line##[[:space:]]#}
    parent[${line%% *}]=${${${line#* }##[[:space:]]#}%% *}
    comm[${line%% *}]=${${${line#* }##[[:space:]]#}#* }
  done
  repeat 32; do
    (( pid > 1 )) || return 0
    if [[ ${comm[$pid]-} == (*/|)$1 ]]; then print -r -- $pid; return 0; fi
    pid=${parent[$pid]:-0}
  done
}
# context_size <transcript>: the session's context after its last reply, in tokens, from the
# transcript's last 400 lines. Claude Code: the last main-chain reply's input, cache and output tokens
# (a subagent's reply and a synthetic one don't count). Copilot (its events.jsonl): the last
# session.usage_record with no top-level agentId and interactionType conversation-agent, its
# inputTokens (which already hold the cache) plus outputTokens. The one Copilot reader, for VA-99's
# spoken warning (specs/archive/copilot-voice-parity.md, step 5) and VA-98's notice and handoff
# (specs/archive/copilot-coordinator-context.md, decision 8). Nothing without a readable transcript or a record.
context_size() {
  [[ -r $1 ]] || return 0
  if [[ $VA_AGENT == copilot ]]; then
    tail -n 400 -- $1 | jq -Rrn '[inputs | fromjson? | select(type == "object" and (.agentId // "") == ""
        and .type == "session.usage_record" and .data.usage.interactionType? == "conversation-agent") | .data.usage]
      | last // empty | [.inputTokens, .outputTokens] | map(. // 0) | add' 2>/dev/null
    return 0
  fi
  tail -n 400 -- $1 | jq -Rrn '[inputs | fromjson? | select(.type == "assistant" and
      .isSidechain != true and .message.model != "<synthetic>") | .message.usage | select(.)] | last // empty |
      [.input_tokens, .cache_creation_input_tokens, .cache_read_input_tokens, .output_tokens] | map(. // 0) | add' 2>/dev/null
}
# coordinator_tab: succeeds in a coordinator's session (specs/archive/quiet-coordinators.md, decision 5;
# Copilot's, specs/archive/copilot-coordinator-context.md, decision 6). coo sets no variable.
# VA_IS_COORDINATOR (1 or 0) overrides the check, for tests.
# launched_as <prompt file name> <Copilot agent>: succeeds when the tab's agent was started in that
# role, as coo starts a coordinator and talk a talk tab.
# Claude Code: coo runs `claude --append-system-prompt-file <…>/ops-coordinator.md …`, so the nearest
# ancestor named claude has that flag as its second word and a path ending in /<prompt file name>
# as its third. Only there: a coordinator's command line also holds its first prompt, which can quote
# the flag.
# Copilot: coo runs `copilot … --agent ops-coordinator`, so the tab's copilot process (COPILOT_PID, the
# detached run's VA_COPILOT_PID) has `--agent <agent>` or `--agent=<agent>` among its words before
# the first prompt flag (-i, --interactive, -p, --prompt): ops-handoff's new tab runs
# `coo … -i "Read <file> …"`, whose prompt can't count. An ops-orchestrator session runs in such a
# tab, so it counts as a coordinator too (decision A).
launched_as() {
  if [[ $VA_AGENT == copilot ]]; then
    [[ -n ${COPILOT_PID-} ]] || return 1
    local word prev= agent=$2
    for word in ${${=$(ps -o args= -p $COPILOT_PID 2>/dev/null)}[2,-1]}; do
      [[ $word == (-i|--interactive|-p|--prompt)(|=*) ]] && return 1
      [[ $prev == --agent && $word == $agent || $word == --agent=$agent ]] && return 0
      prev=$word
    done
    return 1
  fi
  local pid=$(ancestor_pid claude)
  [[ -n $pid ]] || return 1
  local args=(${=$(ps -o args= -p $pid 2>/dev/null)})
  [[ ${args[2]-} == --append-system-prompt-file && ${args[3]-} == */$1 ]]
}
coordinator_tab() {
  case ${VA_IS_COORDINATOR-} in 1) return 0 ;; 0) return 1 ;; esac
  launched_as $VA_COORDINATOR_PROMPT $VA_COPILOT_COORDINATOR_AGENT
}
# talk_tab: succeeds in a talk tab (specs/talk-mode.md, decision 4), one the talk launcher started:
# `claude --append-system-prompt-file <…>/ops-talk.md …` (VA_TALK_PROMPT), or on Copilot
# `copilot … --agent ops-talk` (VA_COPILOT_TALK_AGENT), found as coordinator_tab finds a coordinator.
# Its Stop hook speaks the reply itself (stop.sh), and its prompts' context drops the short-summary
# claim and the persona's note (context.sh). Looked up once per hook run, in TALK_TAB.
# VA_IS_TALK (1 or 0) overrides the check, for tests: every hook test sets it to 0.
TALK_TAB=
talk_tab() {
  case ${VA_IS_TALK-} in 1) return 0 ;; 0) return 1 ;; esac
  [[ -n $TALK_TAB ]] || { launched_as $VA_TALK_PROMPT $VA_COPILOT_TALK_AGENT && TALK_TAB=1 || TALK_TAB=0 }
  [[ $TALK_TAB == 1 ]]
}
# one_question_rule: the one-question rule the agent is told (context.sh's voice_context, pretool.sh's
# denial): VA_ONE_QUESTION, or in a talk tab VA_ONE_QUESTION_TALK, since its user hears the reply
# itself, not a short summary of it (specs/talk-mode.md, step 4).
one_question_rule() { if talk_tab; then print -rn -- $VA_ONE_QUESTION_TALK; else print -rn -- $VA_ONE_QUESTION; fi }
# playing_now <waiting file>: succeeds while a va-speak plays that file now (run/playing.json names it
# among its waiting files, and its pid is alive). Such a reply plays to its end, so it is heard: the
# fold (specs/reply-folding.md, decision 9) leaves it out.
playing_now() {
  local pid=$(jq -r --arg f $1 'select(any(.waiting[]?; . == $f)) | .pid // empty' $VA_RUN/playing.json 2>/dev/null)
  [[ $pid == <-> ]] && kill -0 $pid 2>/dev/null
}
# VA_FOLD_CAP: the most characters of earlier, unheard speech folded into a prompt's context or a
# summary call's input (decision 4), as claude-turn.jq caps a turn's texts.
VA_FOLD_CAP=2000
# handoff_reason <text>: succeeds when the text opens as handoff.sh's reason does. Copilot hands that
# reason to the agent as a prompt: both prompt hooks fire for it, and its user.message passes as an
# owner prompt, with nothing in either marking it as a hook's (specs/archive/copilot-coordinator-context.md,
# References, "Copilot probe"; its delivery "queued" can be a typed prompt's too). So this opening
# alone tells it apart. Keep in step with handoff.sh's reason and with the jq copies of the test in
# every reader of a Copilot owner prompt: agent-home's ops-orchestrator/spoken.jq, bin/copilot-status.jq
# and hooks/copilot-turn.jq (specs/archive/copilot-voice-parity.md, steps 3 and 4).
handoff_reason() { [[ $1 == "This session's context is past "<->" thousand tokens. Hand off now"* ]] }
# desk_chat_mode: succeeds while the desk is in chat mode (specs/desk-chat-mode.md, decisions 4 and 9):
# run/desk-mode holds the line "chat", which the listener writes at a switch into chat mode and
# removes at a switch back, its start, a reconnect and the chat's close (va-stop removes it too), and
# the phone's Mac mode is off (no run/remote/active: the phone's Mac mode is Mac mode, decision 5).
# No file, or anything else in it, is Mac mode. The hooks then tone a front tab's summary and request
# too, as a background tab's, so they wait for L once the desk is back in Mac mode.
desk_chat_mode() {
  local f=$VA_RUN/desk-mode mode=
  [[ -r $f && ! -e $VA_RUN/remote/active ]] || return 1
  { mode=$(<$f) } 2>/dev/null   # removed since the test: Mac mode, with nothing on stderr
  [[ $mode == chat ]]
}
if [[ $VA_AGENT == copilot ]]; then
  # Copilot writes no per-process status file like Claude Code's ~/.claude/sessions/<pid>.json, so
  # the hooks keep one in the same shape, run/copilot-sessions/<pid>.json, for the listener: its pid
  # is the copilot process the hook runs under (the nearest ancestor named copilot), and its status
  # idle, busy or waiting (a permission dialog). Written in every Supacode tab, before the voice check,
  # since A also targets typed sessions. Files whose process has gone are removed here.
  copilot_pid() { ancestor_pid copilot }
  # A session with every permission allowed: its copilot process started with --allow-all or --yolo
  # (or all three of --allow-all-tools, --allow-all-paths and --allow-all-urls). Copilot still calls
  # permissionRequest there, before its own rules ("Hooks that run before the permission rules
  # engine", 1.0.112), and a hook that prints nothing falls through to them, which allow the call
  # (specs/mac-copilot-coordinator.md, decision 2). A /allow-all typed
  # mid-session isn't seen. The partial flags alone don't count: Copilot may still ask for what
  # they leave out (a path, a URL), so their requests are spoken as before. Nor does
  # COPILOT_ALLOW_ALL, which allows only tools, as --allow-all-tools does (copilot help environment).
  copilot_preapproved() {
    [[ -n $COPILOT_PID ]] || return 1
    local args=(${=$(ps -o args= -p $COPILOT_PID 2>/dev/null)})
    (( ${args[(Ie)--allow-all]} || ${args[(Ie)--yolo]} )) && return 0
    (( ${args[(Ie)--allow-all-tools]} && ${args[(Ie)--allow-all-paths]} && ${args[(Ie)--allow-all-urls]} ))
  }
  copilot_status() {
    local state dir=$VA_RUN/copilot-sessions f
    case $EVENT in
      sessionStart|agentStop|sessionEnd) state=idle ;;
      permissionRequest) [[ -n $PREAPPROVED ]] && state=busy || state=waiting ;;
      userPromptSubmitted|userPromptTransformed|preToolUse|postToolUse|postToolUseFailure) state=busy ;;
      *) return 0 ;;
    esac
    [[ -n $COPILOT_PID ]] || return 0
    mkdir -p $dir
    for f in $dir/<->.json(N); do kill -0 ${f:t:r} 2>/dev/null || rm -f $f; done
    # statusUpdatedAt (epoch milliseconds, as Claude Code's session files have it) is when the status
    # last changed: kept while the file already says the same status of the same session, so a working
    # tab isn't "Working, for under a minute." at every tool hook (specs/archive/copilot-voice-parity.md, decision 8).
    # A subagent's payload carries its own id as sessionId and the tab's session as parentAgentId.
    local session=$(field '.parentAgentId // .sessionId') at=${$(( EPOCHREALTIME * 1000 ))%.*} old
    old=$(jq -r --arg status $state --arg session "$session" \
      'select(.status == $status and .sessionId == $session) | .statusUpdatedAt | numbers' $dir/$COPILOT_PID.json 2>/dev/null)
    [[ $old == <-> ]] && at=$old
    jq -nc --argjson pid $COPILOT_PID --arg sessionId "$session" --arg cwd "$(field .cwd)" --arg status $state \
      --argjson at $at '{pid: $pid, sessionId: $sessionId, cwd: $cwd, status: $status, statusUpdatedAt: $at}' \
      > $dir/$COPILOT_PID.json.$$ && mv -f $dir/$COPILOT_PID.json.$$ $dir/$COPILOT_PID.json
  }
  # detach: run this hook again with the same input in its own session (as va-start does), with
  # VA_DETACHED set, and return to Copilot at once. Copilot waits for each hook, so the work that
  # takes long (the summary and its speech) or must outlive the hook (session-end's check) goes on there.
  detach() {
    print -r -- "$INPUT" | VA_DETACHED=1 VA_COPILOT_PID=$COPILOT_PID \
      perl -MPOSIX -e 'setsid(); exec @ARGV' /bin/zsh -f ${ZSH_ARGZERO:A} $EVENT >/dev/null 2>&1 &!
  }
  # A subagent (a coordinator's task call) runs inside the tab's copilot process, with its whole
  # environment (COPILOT_HOOK_DEPTH is 1 on every hook), and fires its own userPromptSubmitted,
  # userPromptTransformed, tool hooks and agentStop: only the payload's agentId marks it (probe,
  # 2026-11-16, specs/mac-copilot-coordinator.md). Its hooks don't act as the tab's turn: no mark
  # compare, no context and no summary, so the coordinator's agentStop speaks the turn's one summary.
  # Its events mark the tab busy, under the tab's session (copilot_status), except its agentStop,
  # which would say idle mid-turn. Its preToolUse still saves the tool's arguments (pretool.sh), and
  # its permissionRequest is spoken in the tab with them, as any request is (decision 2).
  SUBAGENT=$(field .agentId) PREAPPROVED= CHILD_CHECK=
  # A child session (create_session's, child.sh) is never the tab: its hooks change nothing of the
  # tab's (status file, voice mark, waiting files, speech, tones, the listener) and its
  # permissionRequest prints nothing, so it falls to Copilot's own rules. Checked here, before
  # copilot_status, the voice check and coordinator_hook's exception (coordinator_tab would count a
  # child in a coordinator's tab as the coordinator), and only for a payload with no agentId: a
  # subagent's goes on to the subagent path. A voice tab logs one line per hook. An unknown answer
  # goes on as the tab's own, logged below (decision 7).
  if [[ -z $SUBAGENT ]]; then
    source ${0:A:h}/child.sh
    CHILD_CHECK=$(copilot_child "$(field .sessionId)" $EVENT)
    if [[ $CHILD_CHECK == child ]]; then
      [[ -f $MARK || ( -f $VA_VOICE_ON && $ZMX_SESSION == supa-* ) ]] &&
        hlog note "child session hook" child "$(field .sessionId)"
      exit 0
    fi
  fi
  if [[ -n ${VA_DETACHED-} ]]; then COPILOT_PID=${VA_COPILOT_PID-}
  else
    COPILOT_PID=$(copilot_pid)
    # A pre-approved request: the tool runs at once, so the tab is busy, not waiting (permission.sh).
    [[ $EVENT == permissionRequest ]] && copilot_preapproved && PREAPPROVED=1
    [[ -n $SUBAGENT && $EVENT == agentStop ]] || copilot_status
  fi
fi
# A voice tab: one with a voice mark, or any Supacode tab (supa-<tab id>) while the voice switch is on.
voice_on() { [[ -f $VA_VOICE_ON && $ZMX_SESSION == supa-* ]] }
# The one exception (Curtis, 2026-11-16, specs/archive/quiet-coordinators.md, decision 13): a coordinator's
# context notice and handoff are no voice feature, so prompt.sh and handoff.sh set coordinator_hook=1
# before sourcing this file, and they go on in a tab that isn't voice's, with VOICE_TAB empty; they
# then do nothing but the coordinator's part (with Copilot too, specs/archive/copilot-coordinator-context.md,
# decision 7).
VOICE_TAB=1
if ! [[ -f $MARK ]] && ! voice_on; then
  [[ -n ${coordinator_hook-} ]] || exit 0
  VOICE_TAB=
fi
# Logged after the voice check, so typed tabs don't fill hooks.log with their subagents' hooks; in a
# tab that isn't voice's (a coordinator hook only), a subagent's hook exits silently.
if [[ $VA_AGENT == copilot && $CHILD_CHECK == unknown && -n $VOICE_TAB ]]; then
  hlog note "child check failed" child "$(field .sessionId)"
fi
if [[ $VA_AGENT == copilot && -n $SUBAGENT ]]; then
  [[ -n $VOICE_TAB ]] || exit 0
  hlog note "subagent hook" agentId $SUBAGENT agentType "$(field .agentType)"
  [[ $EVENT == (preToolUse|permissionRequest) ]] || exit 0
fi
# The spoken name: the git work tree's folder, so it doesn't change when Claude moves into a
# subfolder. (Not SUPACODE_WORKTREE_ID: Supacode is removing it.) Outside git, the session's folder.
PROJECT=$(git -C "$(field .cwd)" rev-parse --show-toplevel 2>/dev/null) || PROJECT=$(field .cwd)
PROJECT=${PROJECT:t}
