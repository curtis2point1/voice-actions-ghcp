# The turn to summarize for a Claude Code session: each prompt and the reply to it.
#   jq -rn --arg last <last_assistant_message> -f claude-turn.jq < <transcript>
# A prompt sent during a turn joins it (a queued_command attachment in the transcript) instead of
# starting a new one, so one Stop can answer several prompts (Curtis steers a turn by voice while it
# runs). The turn starts at the last prompt typed or sent: a user entry with text, not a tool result
# or a skill's text. Each queued prompt from a person (origin kind "human") starts a new part. A part's reply is its last assistant text;
# the last part's is last_assistant_message, since the transcript may not hold the final message
# yet. It prints each prompt as "Prompt: ..." and, when that part had a reply of its own,
# "Reply: ..." after it, in order (prompts/summary.md says how to summarize that). The prompt is
# there with one prompt too (Curtis, 2026-11-13), so the summary can follow what it asks for (more
# detail, a form for the answer) and, with a persona, answer a remark the reply passed over. A prompt is cut at 2000
# characters: a spoken one is shorter, a pasted one can be much longer. No transcript, or no prompt in
# it: last_assistant_message alone, with no labels.
def prompt_entry:
  .type == "user" and .isMeta != true and
  (.message.content | (type == "string") or
     (type == "array" and any(.[]; .type == "text") and all(.[]; .type != "tool_result")));
def words: if type == "string" then . else [.[]? | select(.type == "text") | .text] | join("\n") end;
def text: [.message.content[]? | select(.type == "text") | .text] | join("\n");
def short: if length > 2000 then .[:2000] + "..." else . end;
reduce (inputs | select(.isSidechain != true)) as $e ({parts: [{prompt: "", reply: ""}]};
  if ($e | prompt_entry) then {parts: [{prompt: ($e.message.content | words), reply: ""}]}
  # Only Curtis's prompts: a subagent's report or another session's message arrives the same way,
  # with another origin.
  elif $e.type == "attachment" and $e.attachment.type? == "queued_command" and $e.attachment.origin.kind? == "human" then
    .parts += [{prompt: ($e.attachment.prompt | words), reply: ""}]
  elif $e.type == "assistant" then
    ($e | text) as $t | if $t == "" then . else .parts[-1].reply = $t end
  else . end)
| .parts
| .[-1].reply = $last
# A prompt queued after the final text: $last repeats the part before it.
| if length > 1 and .[-2].reply == $last then .[-1].reply = "" else . end
| if length == 1 and .[0].prompt == "" then .[0].reply
  else map("Prompt: \(.prompt | short)" + (if .reply == "" then "" else "\nReply: \(.reply)" end)) | join("\n\n")
  end
