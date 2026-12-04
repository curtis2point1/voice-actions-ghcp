#!/bin/zsh -f
# Checks agent-home/copilot/skills/ops-orchestrator/spoken.jq, the orchestrator's one read of a Copilot
# transcript (specs/archive/fd-orchestrator.md, decision 7), on small made-up events.jsonl files.
# mac/test/ops-orchestrator-spoken.sh; prints each check and exits 1 if any failed. About 1 s.
jqf=${0:A:h}/../agent-home/copilot/skills/ops-orchestrator/spoken.jq
T=$(mktemp -d ${TMPDIR:-/tmp}/ops-orchestrator-spoken.XXXXXX) || exit 1
trap 'rm -rf $T' EXIT
pass=0 fail=0
same() {  # same <name> <want> <got>
  if [[ $3 == "$2" ]]; then (( pass++ )); print "  ok   $1"
  else (( fail++ )); print "  FAIL $1"; print -r -- "    want: ${(q+)2}"; print -r -- "    got:  ${(q+)3}"; fi
}
check() {  # check <name> <want> <event lines...>
  local name=$1 want=$2
  shift 2
  print -rl -- "$@" > $T/events.jsonl
  same $name $want "$(jq -Rrn -f $jqf $T/events.jsonl)"
}
# Events as Copilot 1.0.112 writes them: {type, data, ...}, a subagent's with a top-level agentId.
prompt() { jq -nc --arg c $1 '{type: "user.message", data: {content: $c, transformedContent: ("<x>" + $c)}}' }
said() { jq -nc --arg c $1 '{type: "assistant.message", data: {content: $c, phase: "final_answer"}}' }
tools() { jq -nc '{type: "assistant.message", data: {content: "", toolRequests: [{name: "bash"}]}}' }
sub_prompt() { jq -nc --arg c $1 '{type: "user.message", agentId: "a1", data: {content: $c}}' }
sub_said() { jq -nc --arg c $1 '{type: "assistant.message", agentId: "a1", data: {content: $c}}' }
sourced() { jq -nc --arg c $1 --arg s $2 '{type: "user.message", data: {content: $c, source: $s}}' }
autopilot() { jq -nc --arg c $1 '{type: "user.message", data: {content: $c, isAutopilotContinuation: true}}' }

check "the spec's case: the main prompt and its two blocks only" \
  $'Prompt: what is open?\n\n**Spoken:** Two rows are open.\n\n**Spoken:** Should I take the top one, or wait?' \
  "$(prompt 'earlier prompt')" "$(said $'Done.\n\n**Spoken:** The earlier block.')" \
  "$(prompt 'what is open?')" \
  "$(sub_prompt 'subagent brief')" "$(sub_said $'Subagent result.\n\n**Spoken:** A subagent block.')" \
  "$(sourced 'skill text' skill-ops-coordinator)" "$(autopilot 'continue')" \
  "$(tools)" "$(said $'Rows:\n\n| a | b |\n\n**Spoken:** Two rows are open.')" \
  "$(said 'A reply with no block.')" \
  "$(said $'Waiting on you.\n\n**Spoken:** Should I take the top one, or wait?  \n')" \
  '{"type":"assistant.message","data":{"content":"half writ'
check "source user counts as the owner's" $'Prompt: second' \
  "$(prompt first)" "$(said $'x\n\n**Spoken:** Old.')" "$(sourced second user)"
check "an inter-agent prompt doesn't reset the window" $'Prompt: first\n\n**Spoken:** Kept.' \
  "$(prompt first)" "$(said $'x\n\n**Spoken:** Kept.')" "$(sourced 'from another agent' agent-123)"
check "a label in an earlier paragraph, or with nothing after it, is no block" $'Prompt: go' \
  "$(prompt go)" "$(said $'**Spoken:** not last.\n\nThe end.')" "$(said $'Text.\n\n**Spoken:**   ')"
check "a blank line of spaces splits paragraphs; a multi-line block stays whole" \
  $'Prompt: go\n\n**Spoken:** One line,\nand the next.' \
  "$(prompt go)" "$(said $'Text.\n  \n**Spoken:** One line,\nand the next.')"
check "a prompt with no reply yet" $'Prompt: just sent' "$(said $'x\n\n**Spoken:** Before.')" "$(prompt 'just sent')"
check "no owner prompt yet: nothing" '' "$(sub_prompt brief)" "$(said $'x\n\n**Spoken:** Startup.')"
# The voice's handoff reason, which Copilot writes as a queued user.message with nothing else marking
# it (specs/archive/copilot-coordinator-context.md, References, "Copilot probe"), isn't the owner's prompt.
reason="This session's context is past 450 thousand tokens. Hand off now, at this safe point."
check "the handoff hook's reason doesn't reset the window; its continuation's block counts" \
  $'Prompt: what is open?\n\n**Spoken:** Two rows.\n\n**Spoken:** Work moved to Orchestrator 2.' \
  "$(prompt 'what is open?')" "$(said $'x\n\n**Spoken:** Two rows.')" \
  "$(jq -nc --arg c $reason '{type: "user.message", data: {content: $c, transformedContent: $c, delivery: "queued"}}')" \
  "$(said $'Done.\n\n**Spoken:** Work moved to Orchestrator 2.')"
check "... but a prompt that only quotes it further in is the owner's" $'Prompt: Why did I get: '"$reason" \
  "$(prompt first)" "$(prompt "Why did I get: $reason")"
check "an empty file: nothing" '' ''
out=$(jq -Rrn -f $jqf $T/missing.jsonl 2>/dev/null); st=$?
same "a missing file: nothing on stdout" '' "$out"
same "a missing file: jq fails (the skill reads it as no prompt yet)" yes "$( (( st != 0 )) && print yes || print no)"

print "$pass passed, $fail failed"
(( fail == 0 ))
