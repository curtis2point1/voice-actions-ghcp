# The Copilot CLI turn that just ended, for hooks/stop.sh (specs/archive/copilot-voice-parity.md, step 4), as
# claude-turn.jq and claude-prompts.jq give Claude Code's:
#   jq -Rrn --arg last <reply> --arg mode turn -f copilot-turn.jq < <events.jsonl>     # the summary's input
#   jq -Rrn --arg last "" --arg mode prompts -f copilot-turn.jq < <events.jsonl>       # the rewrite's prompts
# Run with -R, so a line still being written is skipped. Only the main agent's records count: a
# subagent's carry a top-level agentId. The turn, by decision 7's rule for the Stop hook: each hook
# run writes hook.start with data.hookType before the hook runs, so the detached stop.sh already sees
# this turn's own agentStop hook.start, the last one. The turn is the records after the one before
# it, up to it (from the file's start with no earlier one); what follows it is the next turn's. With
# none at all (hooks not installed, a trimmed fixture), the whole file.
# An owner prompt is a user.message that mac/agent-home/copilot/skills/ops-orchestrator/spoken.jq
# would count (decision 6; keep the copies in step, bin/copilot-status.jq too): text in data.content
# (not transformedContent), data.source absent or "user", no data.isAutopilotContinuation, and not
# the coordinator handoff hook's reason, which Copilot writes as a prompt with nothing else marking
# it ("This session's context is past <N> thousand tokens. Hand off now", VA-98's handoff.sh). A
# prompt sent mid-turn (delivery "steering") sits inside the turn, before its agentStop (step 1).
# mode turn: each owner prompt starts a part, whose reply is its last assistant.message text; the
# last part's reply is $last (copilot-reply.jq's text). It prints each prompt as "Prompt: ...", cut at
# 2000 characters, with "Reply: ..." after it when its part had a reply, in claude-turn.jq's layout;
# $last alone when the turn has no owner prompt (a worker's report, a continuation).
# mode prompts: the turn's owner prompts alone, as "Prompt: ..." with a blank line between, for the
# persona's rewrite of a spoken block; nothing when the turn has none.
def text: type == "string" and test("\\S");
def owner_prompt:
  .type == "user.message" and (.data.content | text)
  and ((.data.source // "user") == "user") and (.data.isAutopilotContinuation != true)
  and (.data.content | test("^This session's context is past [0-9]+ thousand tokens\\. Hand off now") | not);
def turn_end: .type == "hook.start" and .data.hookType == "agentStop";
def short: if length > 2000 then .[:2000] + "..." else . end;

[inputs | fromjson? | select(type == "object" and (.agentId // "") == "")]
| . as $all
| [range(length) as $i | select($all[$i] | turn_end) | $i] as $stops
| (if $stops == [] then $all
   else $all[(if ($stops | length) > 1 then $stops[-2] + 1 else 0 end):$stops[-1]] end) as $turn
| if $mode == "prompts" then
    [$turn[] | select(owner_prompt) | "Prompt: \(.data.content | short)"] | join("\n\n")
  else
    reduce $turn[] as $e ({parts: []};
      if ($e | owner_prompt) then .parts += [{prompt: $e.data.content, reply: ""}]
      elif $e.type == "assistant.message" and ($e.data.content | text) and (.parts | length) > 0 then
        .parts[-1].reply = $e.data.content
      else . end)
    | .parts
    | if length == 0 then $last
      else
        .[-1].reply = $last
        # A prompt sent after the turn's final text: $last repeats the part before it.
        | if length > 1 and .[-2].reply == $last then .[-1].reply = "" else . end
        | map("Prompt: \(.prompt | short)" + (if .reply == "" then "" else "\nReply: \(.reply)" end)) | join("\n\n")
      end
  end
