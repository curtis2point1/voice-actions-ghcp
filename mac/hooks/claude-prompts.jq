# This turn's own prompts from Curtis, for the persona rewrite of a coordinator's spoken block
# (hooks/stop.sh, specs/archive/mac-persona-remarks.md), so the persona can answer his thanks and remarks.
#   jq -Rrn --arg last <last_assistant_message> -f claude-prompts.jq < <transcript>
# Read line by line (-R, fromjson?): the transcript is still being written, and a half-written last
# line is skipped instead of failing the whole read. A turn opens with a batch: the user entries
# queued when the last turn ended, with no assistant entry between them. Only an entry with a
# turnOrigin or a promptSource opens or joins one (Curtis's prompts, worker messages, idle notices,
# task notifications); skill text, system reminders and tool results have neither. Of a batch, only
# Curtis's prompts count (origin kind "human"), and the prompts he sent during the turn are added
# (queued_command attachments of origin kind "human"; claude-turn.jq takes them the same way). A turn
# opened by a worker message, a notice or a task notification has none of its own: it gives nothing,
# never the prompt of the turn before. The turn is found by its last text, last_assistant_message, so
# a next turn's opening already in the transcript doesn't count. That text is often not written yet
# when the Stop hook runs (it lands about 0.1 s later, in one write with the next turn's opening):
# then the transcript's last opening is this turn's. Prints each prompt as "Prompt: ...", cut at 2000
# characters, with a blank line between; nothing when the turn has none.
def words: if type == "string" then . else [.[]? | select(.type == "text") | .text] | join("\n") end;
def trim: sub("\\s+$"; "");
def short: if length > 2000 then .[:2000] + "..." else . end;
($last | trim) as $l
| reduce (inputs | fromjson? | select(.isSidechain != true)) as $e ({batch: [], joined: [], open: false, found: null};
    if $e.type == "user" and ($e | has("turnOrigin") or has("promptSource")) then
      (if .open then . else .batch = [] | .joined = [] | .open = true end)
      | if $e.origin.kind? == "human" then .batch += [$e.message.content | words] else . end
    elif $e.type == "attachment" and $e.attachment.type? == "queued_command" and $e.attachment.origin.kind? == "human" then
      .joined += [$e.attachment.prompt | words]
    elif $e.type == "assistant" then
      .open = false
      | if $l != "" and ([$e.message.content[]? | select(.type == "text") | .text] | join("\n") | trim) == $l
        then .found = (.batch + .joined) else . end
    else . end)
| (.found // (.batch + .joined)) | map(select(. != "") | "Prompt: \(short)") | join("\n\n")
