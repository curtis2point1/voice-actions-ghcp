#!/bin/zsh
# Stop (synchronous, beside the async stop.sh): a coordinator hands off past 450 thousand tokens
# (specs/archive/quiet-coordinators.md, decisions 3b, 8, 9 and 13). When a coordinator's turn ends at or
# past VA_COORDINATOR_HANDOFF_AT, not in a continuation this hook started (stop_hook_active), and
# with no handoff call since the context passed that size, it blocks the stop with a reason telling
# the agent to hand off now, and logs handoff block. Otherwise it prints nothing. Like prompt.sh's
# notice it runs in a coordinator's tab whether or not it is a voice tab (coordinator_hook, decision
# 13); common.sh still exits at once for a worker and outside Supacode. The cheap checks come first,
# so a plain tab pays for the process check only past the size.
# Claude Code: the Stop hook, with ops-handoff. Copilot (specs/archive/copilot-coordinator-context.md): the
# second agentStop command, after stop.sh (bin/va-hooks), with ops-handoff. Copilot waits for it, and
# takes its block as a new turn whose prompt is the reason (References, "Copilot probe"). It never
# detaches.
coordinator_hook=1
source ${0:A:h}/common.sh
[[ $(field .stop_hook_active) != true ]] || exit 0
# Both agents' handoff skill is ops-handoff (specs/one-instruction-set.md).
skill=ops-handoff
if [[ $VA_AGENT == copilot ]]; then transcript=$(field .transcriptPath)
else transcript=$(field .transcript_path)
fi
size=$(context_size $transcript)
[[ $size == <-> ]] && (( size >= VA_COORDINATOR_HANDOFF_AT )) || exit 0
coordinator_tab || exit 0
# Claude Code: an ops-handoff call after the first main-conversation reply whose context reached the
# size: a Skill tool_use with skill ops-handoff in an assistant entry, or Curtis's typed /ops-handoff,
# a user entry whose content is a string and whose origin.kind is human (a worker's message is a
# string entry too, with origin.kind peer, and may quote the tag). Text anywhere else doesn't count:
# a tool result that reads a file quoting the tag holds it too. Without this, the old session, which
# ops-handoff leaves open and which still gets worker messages and idle notices, would be blocked at
# the end of every later turn. The whole transcript is read, only when it holds the name at all.
# It fails open: it blocks only on an explicit "due" (past the size, no call since). A failed read
# or check blocks nothing and logs handoff "check failed", since a session that has already handed
# off and is blocked again would open a new tab at every turn.
claude_state() {
  jq -Rrn --argjson at $VA_COORDINATOR_HANDOFF_AT '
    def size: [.input_tokens, .cache_creation_input_tokens, .cache_read_input_tokens, .output_tokens] | map(. // 0) | add;
    # null: not yet past the size; false: past it, no call since; true: a call since.
    reduce (inputs | fromjson? | select(.isSidechain != true)) as $e (null;
      if . == true then .
      elif $e.type == "assistant" and $e.message.model != "<synthetic>" then
        (if . == null and ($e.message.usage | if . then size >= $at else false end) then false else . end)
        | if . == false and any($e.message.content[]?; .type == "tool_use" and .name == "Skill" and .input.skill == "ops-handoff")
          then true else . end
      elif . == false and $e.type == "user" and ($e.message.content | type) == "string" and $e.origin.kind? == "human"
           and ($e.message.content | contains("<command-name>/ops-handoff</command-name>")) then true
      else . end)
    | if . == null then "below" elif . then "done" else "due" end' < $transcript 2>/dev/null
}
# Copilot (decision 4): a main-agent skill.invoked event (no top-level agentId) with data.name
# ops-handoff, typed or agent-run, or its skill.invoked_ref, the receipt Copilot 1.0.112 writes in place
# of the inline event when a skill already run in the session runs again (its schema), after the first main-agent conversation-agent usage record whose
# size (inputTokens + outputTokens, as context_size) reached the mark. A subagent's run, a prompt or a
# tool result naming it don't count. ops-handoff leaves the old tab open, and Curtis may prompt it
# again, so without this every later turn there would block again.
copilot_state() {
  jq -Rrn --argjson at $VA_COORDINATOR_HANDOFF_AT '
    reduce (inputs | fromjson? | select(type == "object" and (.agentId // "") == "")) as $e (null;
      if . == true then .
      elif $e.type == "session.usage_record" and $e.data.usage.interactionType? == "conversation-agent" then
        (if . == null and ([$e.data.usage.inputTokens, $e.data.usage.outputTokens] | map(. // 0) | add) >= $at
         then false else . end)
      elif . == false and ($e.type == "skill.invoked" or $e.type == "skill.invoked_ref")
           and $e.data.name? == "ops-handoff" then true
      else . end)
    | if . == null then "below" elif . then "done" else "due" end' < $transcript 2>/dev/null
}
handoff_state() {   # prints due, done or below (never past the size, read whole); nothing on an error
  grep -qF $skill $transcript 2>/dev/null
  case $? in
    1) print due; return 0 ;;   # no call can be there
    0) ;;
    *) return 1 ;;
  esac
  if [[ $VA_AGENT == copilot ]]; then copilot_state; else claude_state; fi
}
state=$(handoff_state) || state=
case $state in
  due) ;;
  done|below) exit 0 ;;
  *) hlog handoff "check failed" context $size; exit 0 ;;
esac
# Copilot's reason opens as Claude's, which common.sh's handoff_reason matches: prompt.sh and the
# owner-prompt readers tell it apart by that opening alone. ops-handoff moves the queue rows but not
# workers: a Copilot worker (a create_session child) runs in this tab's process and ends with it, so
# the reason's second exception waits while a worker is busy; an idle one with no answer has stopped
# without reporting and would hold the handoff for good, so it is closed and reported instead
# (specs/copilot-session-tools.md, step 6). The skill tool writes the skill.invoked event, or
# skill.invoked_ref for a repeat run, that the check above needs.
if [[ $VA_AGENT == copilot ]]; then
  reason="This session's context is past $(( VA_COORDINATOR_HANDOFF_AT / 1000 )) thousand tokens. Hand off now, at this safe point: run the ops-handoff skill through the skill tool, with no task, to continue the current work in a new tab, which moves your queue rows to it. Your spoken block repeats in one sentence what your last spoken block said, if it had one, then says in one sentence that the work moved and to which tab. Exceptions: if you have asked the user something they haven't answered yet, don't hand off yet: end this reply with a **Quiet:** paragraph saying you'll hand off after their answer. And while a worker session of yours is still busy (list_sessions shows it busy, with this session as its parentSessionId), don't hand off yet: end this reply with a **Quiet:** paragraph saying you'll hand off once your workers report. A worker it shows idle with no answer from it has stopped without reporting: close it, and report that, rather than wait for it."
else
  reason="This session's context is past $(( VA_COORDINATOR_HANDOFF_AT / 1000 )) thousand tokens. Hand off now, at this safe point: run the ops-handoff skill with no task, to continue the current work in a new tab, which moves your workers to it. Your spoken block repeats in one sentence what your last spoken block said, if it had one, then says in one sentence that the work moved and to which tab. Exception: if you have asked the user something they haven't answered yet, don't hand off yet: end this reply with a **Quiet:** paragraph saying you'll hand off after their answer."
fi
hlog handoff block context $size
jq -nc --arg reason "$reason" '{decision: "block", reason: $reason}'
exit 0
