# ops-orchestrator's one read of a live Copilot session's transcript (~/.copilot/session-state/<id>/events.jsonl):
# the user's last prompt and every **Spoken:** block since it, and nothing else. Run as
#   jq -Rrn -f <this folder>/spoken.jq <events.jsonl>
# so a line that isn't JSON (one still being written) is skipped. Prints nothing when the session has no
# user prompt yet, or when the file is missing (jq's error goes to stderr).
#
# The user's prompt: a user.message with no top-level agentId (a subagent's records carry one), no
# data.source other than "user" (Copilot marks a skill's injected text skill-<name>, an inter-agent prompt
# agent-<id>, and memory records with it), no data.isAutopilotContinuation, and text in data.content (not
# transformedContent). Nor the voice's handoff hook's reason, which Copilot writes as a prompt with
# nothing else marking it: it opens "This session's context is past <N> thousand tokens. Hand off now"
# (the voice's mac/hooks/handoff.sh; the same test is common.sh's handoff_reason, kept in step). A
# skipped record doesn't reset the window. A spoken block: for each assistant.message
# after that prompt, with no agentId and text in data.content, its last paragraph (split on a blank line,
# trailing whitespace ignored, as mac/hooks/stop.sh reads it) when it starts with **Spoken:** and has text
# after the label. Output: "Prompt: <text>", then each block as written, one per paragraph, in order.
def text: type == "string" and test("\\S");
def owner_prompt:
  .type == "user.message" and (.data.content | text)
  and ((.data.source // "user") == "user") and (.data.isAutopilotContinuation != true)
  and (.data.content | test("^This session's context is past [0-9]+ thousand tokens\\. Hand off now") | not);
def spoken_block:
  if .type == "assistant.message" and (.data.content | text) then
    (.data.content | sub("\\s+$"; "") | [splits("\n[ \t]*\n")] | last | sub("^\\s+"; ""))
    | select(startswith("**Spoken:**") and (.[11:] | text))
  else empty end;

reduce (inputs | fromjson? | select(type == "object" and (.agentId // "") == "")) as $e (null;
  if ($e | owner_prompt) then {prompt: $e.data.content, blocks: []}
  elif . == null then .
  else .blocks += [$e | spoken_block] end)
| select(. != null)
| "Prompt: \(.prompt)", (.blocks[] | "", .)
