#!/bin/zsh -f
# Checks bin/va-status.jq, the latest turn for A's status sentence, on small made-up transcripts, then
# its Copilot counterpart, bin/copilot-status.jq, on made-up events.jsonl lines, and bin/va-status's
# Copilot call with a stub copilot (specs/archive/copilot-voice-parity.md, step 3). Claude's call has no stub
# test. mac/test/va-status.sh; prints each check and exits 1 if any failed.
jqf=${0:A:h}/../bin/va-status.jq
pass=0 fail=0
check() {  # check <name> <expected> <transcript lines...>
  local name=$1 want=$2 got
  shift 2
  got=$(print -rl -- "$@" | jq -Rrn -f $jqf)
  if [[ $got == $want ]]; then (( pass++ )); print "  ok   $name"
  else (( fail++ )); print "  FAIL $name"; print -r -- "    want: ${(q+)want}"; print -r -- "    got:  ${(q+)got}"; fi
}
prompt() { jq -nc --arg p $1 '{type: "user", message: {content: $p}}' }
queued() { jq -nc --arg p $1 --arg k ${2:-human} '{type: "attachment", attachment: {type: "queued_command", prompt: $p, origin: {kind: $k}}}' }
said() { jq -nc --arg t $1 '{type: "assistant", message: {content: [{type: "text", text: $t}]}}' }
call() {  # call <id> <name> <input json>
  jq -nc --arg id $1 --arg name $2 --argjson input $3 '{type: "assistant", message: {content: [{type: "tool_use", id: $id, name: $name, input: $input}]}}'
}
result() { jq -nc --arg id $1 '{type: "user", message: {content: [{type: "tool_result", tool_use_id: $id, content: "done"}]}}' }
bash() { call $1 Bash "$(jq -nc --arg d $2 '{command: "make test", description: $d}')" }

check "working: the last call has no result yet" \
  $'Prompt: fix it\n\nLatest text: Running the tests now.\n\nLast tool calls:\n- Edit: Controller.swift\n- Bash: Run the unit tests (no result yet)' \
  "$(prompt 'old')" "$(said 'Old.')" "$(prompt 'fix it')" \
  "$(call t1 Edit '{"file_path":"/r/mac/Controller.swift","old_string":"a","new_string":"b"}')" "$(result t1)" \
  "$(said 'Running the tests now.')" "$(bash t2 'Run the unit tests')"
check "done: every call has its result" \
  $'Prompt: fix it\n\nLatest text: Fixed, and the tests pass.\n\nLast tool calls:\n- Bash: Run the unit tests' \
  "$(prompt 'fix it')" "$(bash t1 'Run the unit tests')" "$(result t1)" "$(said 'Fixed, and the tests pass.')"
check "a subagent's description, a file tool's name, a Bash call with none" \
  $'Prompt: go\n\nLast tool calls:\n- Agent: Build step 11\n- Read: notes.md\n- ToolSearch\n- Bash: ls -la' \
  "$(prompt go)" "$(call a1 Agent '{"description":"Build step 11","prompt":"..."}')" "$(result a1)" \
  "$(call r1 Read '{"file_path":"/x/notes.md"}')" "$(result r1)" "$(call s1 ToolSearch '{"query":"x"}')" "$(result s1)" \
  "$(call b1 Bash '{"command":"ls -la"}')" "$(result b1)"
check "only the last five calls" \
  $'Prompt: go\n\nLast tool calls:\n- Bash: 2\n- Bash: 3\n- Bash: 4\n- Bash: 5\n- Bash: 6' \
  "$(prompt go)" "$(bash c1 1)" "$(result c1)" "$(bash c2 2)" "$(result c2)" "$(bash c3 3)" "$(result c3)" \
  "$(bash c4 4)" "$(result c4)" "$(bash c5 5)" "$(result c5)" "$(bash c6 6)" "$(result c6)"
check "a slash command after the turn leaves the turn in place" \
  $'Prompt: what now?\n\nLatest text: Should I push?' \
  "$(prompt 'what now?')" "$(said 'Should I push?')" \
  "$(prompt '<command-name>/model</command-name>')" "$(prompt '<local-command-stdout>Set model to Opus</local-command-stdout>')"
check "a prompt queued during the turn joins it; a subagent's report doesn't" \
  $'Prompt: first\n\nPrompt: second\n\nLatest text: Both done.' \
  "$(prompt first)" "$(queued second)" "$(queued '<agent-message>report' peer)" "$(said 'Both done.')"
check "a line still being written is skipped" \
  $'Prompt: go\n\nLatest text: Halfway.' \
  "$(prompt go)" "$(said Halfway.)" '{"type":"assistant","message":{"content":[{"type":"te'
check "a long prompt is cut at 500 characters" "Prompt: ${(l:500::a:)}..." "$(prompt ${(l:800::a:)})"
check "a long text keeps its start and its end" "Prompt: go"$'\n\n'"Latest text: ${(l:1000::a:)} ... ${(l:2000::b:)}" \
  "$(prompt go)" "$(said ${(l:1500::a:)}${(l:2500::b:)})"
check "no turn: nothing" "" "$(jq -nc '{type: "custom-title", customTitle: "x"}')"
check "no transcript: nothing" ""

# bin/copilot-status.jq, the Copilot counterpart (specs/archive/copilot-voice-parity.md, step 3), on made-up
# events.jsonl lines in the shapes of Copilot CLI 1.0.112's (types and field names only).
print "Copilot (bin/copilot-status.jq)"
jqf=${0:A:h}/../bin/copilot-status.jq
# cp_prompt <text> [<source>] [<delivery>], cp_said <text>, cp_call <id> <tool> <arguments json>,
# cp_done <id>, cp_stop: the main agent's agentStop hook.start; sub <line>: the line as a subagent's.
cp_prompt() {
  jq -nc --arg c $1 --arg s "${2-}" --arg d "${3:-idle}" \
    '{type: "user.message", data: ({content: $c, transformedContent: ($c + " (rule)"), delivery: $d}
      + if $s == "" then {} else {source: $s} end)}'
}
cp_said() { jq -nc --arg c $1 '{type: "assistant.message", data: {content: $c}}' }
cp_call() { jq -nc --arg id $1 --arg t $2 --argjson a $3 '{type: "tool.execution_start", data: {toolCallId: $id, toolName: $t, arguments: $a}}' }
cp_done() { jq -nc --arg id $1 '{type: "tool.execution_complete", data: {toolCallId: $id, success: true}}' }
cp_stop() { print -r -- '{"type":"hook.start","data":{"hookInvocationId":"h","hookType":"agentStop","input":{}}}' }
cp_bash() { cp_call $1 bash "$(jq -nc --arg d $2 '{command: "make test", description: $d}')" }
sub() { print -r -- $1 | jq -c '. + {agentId: "sub-1"} | .data.parentToolCallId = "t9"' }

check "a plain turn, ended: its prompt, text and calls" \
  $'Prompt: fix it\n\nLatest text: Fixed, and the tests pass.\n\nLast tool calls:\n- edit: Controller.swift\n- bash: Run the unit tests' \
  "$(cp_prompt 'fix it')" "$(cp_call t1 edit '{"path":"/r/mac/Controller.swift"}')" "$(cp_done t1)" \
  "$(cp_bash t2 'Run the unit tests')" "$(cp_done t2)" "$(cp_said '')" "$(cp_said 'Fixed, and the tests pass.')" "$(cp_stop)"
check "a running turn (an owner prompt after the last agentStop) is described, not the turn before" \
  $'Prompt: now this\n\nLatest text: Looking.\n\nLast tool calls:\n- view: notes.md (no result yet)' \
  "$(cp_prompt old)" "$(cp_said 'Old answer.')" "$(cp_stop)" \
  "$(cp_prompt 'now this')" "$(cp_said 'Looking.')" "$(cp_call v1 view '{"path":"/x/notes.md"}')"
check "an earlier turn's records are left out by the agentStop bound" \
  $'Prompt: second\n\nLatest text: Second done.' \
  "$(cp_prompt first)" "$(cp_bash t1 'First call')" "$(cp_done t1)" "$(cp_said 'First done.')" "$(cp_stop)" \
  "$(cp_prompt second)" "$(cp_said 'Second done.')" "$(cp_stop)"
check "the ended turn after a later non-prompt record (a skill's text after the stop)" \
  $'Prompt: second\n\nLatest text: Second done.' \
  "$(cp_prompt first)" "$(cp_stop)" "$(cp_prompt second)" "$(cp_said 'Second done.')" "$(cp_stop)" \
  "$(cp_prompt 'skill body' skill-ops-handoff)"
check "no agentStop at all (no hooks installed): the whole file" \
  $'Prompt: one\n\nPrompt: two\n\nLatest text: Both.' \
  "$(cp_prompt one)" "$(cp_said 'One.')" "$(cp_prompt two)" "$(cp_said 'Both.')"
check "a prompt sent mid-turn (steering, step 1) joins the turn" \
  $'Prompt: read the files\n\nPrompt: also say done\n\nLatest text: Read them. Done.\n\nLast tool calls:\n- view: a.txt' \
  "$(cp_prompt prior)" "$(cp_stop)" "$(cp_prompt 'read the files')" "$(cp_call v1 view '{"path":"/x/a.txt"}')" \
  "$(cp_prompt 'also say done' '' steering)" "$(cp_done v1)" "$(cp_said 'Read them. Done.')"
check "a subagent's records are skipped, its agentStop included" \
  $'Prompt: delegate it\n\nLatest text: Started a worker.\n\nLast tool calls:\n- task: Build step 11 (no result yet)' \
  "$(cp_prompt 'delegate it')" "$(cp_call k1 task '{"description":"Build step 11","prompt":"..."}')" \
  "$(sub "$(cp_prompt 'sub prompt')")" "$(sub "$(cp_bash s1 'Sub call')")" "$(sub "$(cp_said 'Sub reply.')")" "$(sub "$(cp_stop)")" \
  "$(cp_said 'Started a worker.')"
check "a skill's, another agent's and a memory user.message, and an autopilot continuation, aren't prompts" \
  $'Prompt: go\n\nLatest text: Going.' \
  "$(cp_prompt go user)" "$(cp_prompt 'skill text' skill-ops-spec)" "$(cp_prompt 'agent text' agent-1)" \
  "$(cp_prompt 'memory' memory)" \
  "$(jq -nc '{type: "user.message", data: {content: "continue", isAutopilotContinuation: true}}')" "$(cp_said 'Going.')"
check "the handoff hook's reason (VA-98) after a stop is no owner prompt: the turn that ended is described" \
  $'Prompt: go\n\nLatest text: Done.' \
  "$(cp_prompt go)" "$(cp_said 'Done.')" "$(cp_stop)" \
  "$(cp_prompt "This session's context is past 450 thousand tokens. Hand off now with ops-handoff." '' queued)"
check "descriptors: a bash call with none, web_fetch's host, a tool with neither" \
  $'Prompt: go\n\nLast tool calls:\n- bash: ls -la\n- web_fetch: example.org\n- grep (no result yet)' \
  "$(cp_prompt go)" "$(cp_call b1 bash '{"command":"ls -la"}')" "$(cp_done b1)" \
  "$(cp_call w1 web_fetch '{"url":"https://www.example.org:8080/a?b=c","max_length":100}')" "$(cp_done w1)" \
  "$(cp_call g1 grep '{"pattern":"x","paths":["a"]}')"
check "only the last five calls" \
  $'Prompt: go\n\nLast tool calls:\n- bash: 2\n- bash: 3\n- bash: 4\n- bash: 5\n- bash: 6' \
  "$(cp_prompt go)" "$(cp_bash c1 1)" "$(cp_done c1)" "$(cp_bash c2 2)" "$(cp_done c2)" "$(cp_bash c3 3)" "$(cp_done c3)" \
  "$(cp_bash c4 4)" "$(cp_done c4)" "$(cp_bash c5 5)" "$(cp_done c5)" "$(cp_bash c6 6)" "$(cp_done c6)"
check "a half-written last line is skipped" \
  $'Prompt: go\n\nLatest text: Halfway.' \
  "$(cp_prompt go)" "$(cp_said Halfway.)" '{"type":"assistant.message","data":{"cont'
check "a long prompt is cut at 500 characters" "Prompt: ${(l:500::a:)}..." "$(cp_prompt ${(l:800::a:)})"
check "no turn: nothing" "" "$(jq -nc '{type: "session.start", data: {}}')"
check "no transcript: nothing" ""

# bin/va-status's Copilot call, on a copy of mac/ with VA_AGENT=copilot and a stub copilot first on
# PATH (zsh -f, so ~/.zshenv doesn't put the real one back in front) that records its folder and
# arguments: the call's flags, the prompt's tags, and the session's folder from workspace.yaml.
print "Copilot's call (bin/va-status, stub copilot)"
T=$(mktemp -d ${TMPDIR:-/tmp}/va-status.XXXXXX) || exit 1
T=${T:A}
trap 'rm -rf $T' EXIT
M=$T/repo/mac
mkdir -p $M $T/stubs $T/session $T/work\ folder
cp -R ${0:A:h:h}/config.sh ${0:A:h:h}/bin ${0:A:h:h}/prompts $M/
print -r -- "VA_AGENT=copilot"$'\n'"VA_SUMMARY_MODEL="$'\n'"VA_SUMMARY_EFFORT=" > $M/config.local.sh
print -r -- "#!/bin/zsh -f
pwd > $T/copilot.pwd; for a in \"\$@\"; do print -r -- \"\${(q+)a}\"; done > $T/copilot.args
print -r -- \"\${VA_SUMMARY-}\" > $T/copilot.env; print 'Still working, reading the notes.'" > $T/stubs/copilot
print -r -- "#!/bin/zsh -f
print claude ran > $T/claude.ran" > $T/stubs/claude
chmod +x $T/stubs/*
{ cp_prompt 'read the notes'; cp_call v1 view '{"path":"/x/notes.md"}' } > $T/session/events.jsonl
print -r -- $'id: x\ncwd: '"'$T/work folder'"$'\nname: Notes' > $T/session/workspace.yaml
got=$(cd $T && PATH=$T/stubs:$PATH zsh -f $M/bin/va-status $T/session/events.jsonl "Working, for 2 minutes.")
rc=$?
args=("${(@f)$(<$T/copilot.args 2>/dev/null)}")
same() { if [[ $2 == "$3" ]]; then (( pass++ )); print "  ok   $1"; else (( fail++ )); print "  FAIL $1"; print -r -- "    want: ${(q+)3}"; print -r -- "    got:  ${(q+)2}"; fi }
same "prints the sentence, exit 0" "$rc $got" "0 Still working, reading the notes."
same "runs from the session's folder (workspace.yaml's quoted cwd:)" "$(<$T/copilot.pwd)" "$T/work folder"
same "copilot -p ... -s --no-color --no-ask-user --no-custom-instructions --available-tools=__none__ (no model flags when empty)" \
  "${args[1]} ${(j: :)args[3,-1]}" "-p -s --no-color --no-ask-user --no-custom-instructions '--available-tools=__none__'"
p=${(Q)args[2]}
same "the prompt: status.md, then the state and the turn between <status> tags" \
  "$([[ $p == "$(<$M/prompts/status.md)"* && $p == *$'<status>\nState: Working, for 2 minutes.\n\nPrompt: read the notes\n\nLast tool calls:\n- view: notes.md (no result yet)\n</status>' ]] && print yes)" yes
same "VA_SUMMARY=1 inside the call, and claude never ran" "$(<$T/copilot.env) $([[ -f $T/claude.ran ]] && print ran)" "1 "
: > $T/session/events.jsonl
(cd $T && PATH=$T/stubs:$PATH zsh -f $M/bin/va-status $T/session/events.jsonl "Idle."); rc=$?
same "no turn: exit 1" $rc 1
print "passed $pass, failed $fail"
(( fail == 0 ))
