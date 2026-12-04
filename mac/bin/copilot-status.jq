# The latest turn of a Copilot CLI session, for bin/va-status (A's double tap), the counterpart of
# va-status.jq (specs/archive/copilot-voice-parity.md, step 3):
#   jq -Rrn -f copilot-status.jq < ~/.copilot/session-state/<id>/events.jsonl
# Run with -R, so a line still being written (the turn may be running) is skipped. Only the main
# agent's records count: a subagent's carry a top-level agentId. The turn, by decision 7's rule for A:
# each hook run writes hook.start with data.hookType, so the main agent's agentStop hook.start ends a
# turn. When an owner prompt comes after the last one, a turn is running: the records after it.
# Otherwise the turn that ended there: the records after the one before it, up to it. With none at
# all (hooks not installed), the whole file. An owner prompt is a user.message that
# mac/agent-home/copilot/skills/ops-orchestrator/spoken.jq would count (decision 6; keep the two in
# step, with hooks/copilot-turn.jq's): text in data.content (not transformedContent), data.source
# absent or "user" (not a skill's text, another agent's prompt or a memory record), no
# data.isAutopilotContinuation, and not the coordinator handoff hook's reason, which Copilot writes
# as a prompt with nothing else marking it ("This session's context is past <N> thousand tokens. Hand
# off now", VA-98's handoff.sh). A prompt sent mid-turn (data.delivery "steering", step 1's probe) is
# one too, inside the running turn.
# The output has va-status.jq's labels, so prompts/status.md serves both: each prompt ("Prompt:", the
# last three, cut at 500 characters), the latest text ("Latest text:", its start and end when long),
# and the last five tool calls ("Last tool calls:"), each with a short descriptor (bash's description
# or its command cut at 80, a file tool's file name, a task's description, web_fetch's host), the last
# one marked "(no result yet)" when no tool.execution_complete has its toolCallId. Nothing when the
# session has no turn.
def text: type == "string" and test("\\S");
def owner_prompt:
  .type == "user.message" and (.data.content | text)
  and ((.data.source // "user") == "user") and (.data.isAutopilotContinuation != true)
  and (.data.content | test("^This session's context is past [0-9]+ thousand tokens\\. Hand off now") | not);
def turn_end: .type == "hook.start" and .data.hookType == "agentStop";
def cut($n): if length > $n then .[:$n] + "..." else . end;
def ends: if length > 3000 then .[:1000] + " ... " + .[-2000:] else . end;
def host:
  sub("^[A-Za-z][A-Za-z0-9+.-]*://"; "") | split("/")[0] | split("?")[0] | split("#")[0]
  | sub("^.*@"; "") | sub(":[0-9]*$"; "") | sub("^www\\."; "");
def descriptor:
  .data.arguments as $a
  | if ($a | type) != "object" then null
    elif .data.toolName == "bash" then ($a.description // ($a.command | tostring | cut(80)))
    elif .data.toolName == "task" then $a.description
    elif .data.toolName == "web_fetch" and ($a.url | type) == "string" then ($a.url | host | if . == "" then null else . end)
    elif ($a.path | type) == "string" then ($a.path | split("/") | last)
    else null end;

[inputs | fromjson? | select(type == "object" and (.agentId // "") == "")]
| . as $all
| [range(length) as $i | select($all[$i] | turn_end) | $i] as $stops
| (if $stops == [] then $all
   else $stops[-1] as $last
   | if any($all[$last + 1:][]; owner_prompt) then $all[$last + 1:]
     else $all[(if ($stops | length) > 1 then $stops[-2] + 1 else 0 end):$last] end
   end) as $turn
| [$turn[] | select(.type == "tool.execution_complete") | .data.toolCallId] as $done
| {prompts: [$turn[] | select(owner_prompt) | .data.content],
   text: ([$turn[] | select(.type == "assistant.message" and (.data.content | text)) | .data.content] | last // ""),
   calls: ([$turn[] | select(.type == "tool.execution_start")
            | {name: .data.toolName, what: descriptor, done: (.data.toolCallId as $id | any($done[]; . == $id))}] | .[-5:])}
| select(.prompts != [] or .text != "" or .calls != [])
| [(.prompts[-3:][] | "Prompt: \(cut(500))"),
   (if .text != "" then "Latest text: \(.text | ends)" else empty end),
   (if .calls != [] then
      (.calls | length) as $n |
      "Last tool calls:\n" + (.calls | to_entries | map(
        "- \(.value.name)" + (if .value.what then ": \(.value.what)" else "" end)
        + (if .key == $n - 1 and (.value.done | not) then " (no result yet)" else "" end)) | join("\n"))
    else empty end)]
| join("\n\n")
