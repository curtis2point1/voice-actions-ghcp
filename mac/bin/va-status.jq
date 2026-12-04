# The latest turn of a Claude Code session, for bin/va-status (A's double tap):
#   jq -Rrn -f va-status.jq < <transcript>
# Run with -R, so a line still being written (the turn may be running) is skipped. The turn starts as
# hooks/claude-turn.jq finds it: at the last prompt typed or sent (a user entry with text, not a tool
# result or a skill's text), with each prompt from a person queued during it added. A slash command's
# own entries (/model, /rename and their output) start no turn here, so a command typed after a turn
# leaves that turn in place. It prints each prompt ("Prompt:", cut short), the assistant's latest text
# ("Latest text:", its start and its end when long), and the last few tool calls ("Last tool calls:")
# with a short descriptor each (a Bash call's description, a file tool's file name, a subagent's
# description), the last one marked when its result hasn't come back yet. Nothing when the transcript
# has no turn.
def prompt_entry:
  .type == "user" and .isMeta != true and
  (.message.content | (type == "string") or
     (type == "array" and any(.[]; .type == "text") and all(.[]; .type != "tool_result")));
def words: if type == "string" then . else [.[]? | select(.type == "text") | .text] | join("\n") end;
def command_entry:
  .message.content | words | test("^\\s*<(command-name|command-message|command-args|local-command-stdout|local-command-caveat)>");
def cut($n): if length > $n then .[:$n] + "..." else . end;
def ends: if length > 3000 then .[:1000] + " ... " + .[-2000:] else . end;
def descriptor:
  if .name == "Bash" then (.input.description // (.input.command | tostring | cut(80)))
  elif (.input.file_path | type) == "string" then (.input.file_path | split("/") | last)
  elif (.input.notebook_path | type) == "string" then (.input.notebook_path | split("/") | last)
  elif .name == "Agent" or .name == "Task" then .input.description
  else null end;
def fresh: {prompts: [], text: "", calls: []};
reduce (inputs | fromjson? | select(type == "object" and .isSidechain != true)) as $e (fresh;
  if ($e | prompt_entry) then
    if ($e | command_entry) then . else fresh | .prompts = [$e.message.content | words] end
  elif $e.type == "attachment" and $e.attachment.type? == "queued_command" and $e.attachment.origin.kind? == "human" then
    .prompts += [$e.attachment.prompt | words]
  elif $e.type == "assistant" then
    reduce ($e.message.content[]? | select(type == "object")) as $c (.;
      if $c.type == "text" and ($c.text | test("\\S")) then .text = $c.text
      elif $c.type == "tool_use" then .calls = (.calls + [{id: $c.id, name: $c.name, what: ($c | descriptor), done: false}])[-5:]
      else . end)
  elif $e.type == "user" then
    reduce ($e.message.content[]? | select(type == "object" and .type == "tool_result") | .tool_use_id) as $id (.;
      .calls |= map(if .id == $id then .done = true else . end))
  else . end)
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
