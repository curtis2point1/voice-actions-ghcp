# The reply a Copilot CLI turn ended with, from its transcript (agentStop's transcriptPath,
# ~/.copilot/session-state/<id>/events.jsonl), for hooks/stop.sh. Run as jq -Rrn -f, so a line that
# isn't JSON (one still being written) is skipped. Each line is one event, {type, data, ...}. The
# reply is the last assistant.message with text in data.content since the last user.message: a
# message that only calls tools has empty content, and the final one has phase "final_answer"
# (Copilot CLI 1.0.109, 2026-11-12). Prints nothing when the turn has no text.
# A subagent's records are in the same file, each with a top-level agentId (1.0.112, 2026-11-16),
# its own user.message included: they are skipped, so only the main agent's reply counts, even when
# a subagent writes after it.
# The turn ends at the last main-agent hook.start agentStop, written before the hook runs
# (specs/archive/copilot-voice-parity.md, decision 7): what follows it is the next turn's. So when
# handoff.sh's block makes Copilot write the reason's user.message about 30 ms after the stop's
# hook.end, before the detached stop.sh reads the file, the blocked turn's reply still stands
# (specs/archive/copilot-coordinator-context.md, References, "Copilot probe"). With no such hook.start in the
# file (hooks not installed, or a trimmed fixture), the whole file.
reduce (inputs | fromjson? | select(type == "object" and (.agentId // "") == "")) as $event ({reply: "", bound: null};
  if $event.type == "hook.start" and $event.data.hookType? == "agentStop" then .bound = .reply
  elif $event.type == "user.message" then .reply = ""
  elif $event.type == "assistant.message" and ($event.data.content | type) == "string"
       and ($event.data.content | test("\\S")) then .reply = $event.data.content
  else . end)
| .bound // .reply
