#!/bin/zsh -f
# copilot-hooks.sh: the hooks with VA_AGENT=copilot, fed the Copilot CLI payloads in
# fixtures/copilot/ (trimmed from real ones, Copilot CLI 1.0.109, 2026-11-12, and a coordinator's
# delegating turn, 1.0.112, 2026-11-16: the -subagent, -task and -coordinator ones; and the child-
# and peer ones, 1.0.114, 2026-11-20, from the session-tools probe's hook.start inputs in its
# events.jsonl, message text replaced by the probe's own fixed words, VA-79). It runs a copy of
# mac/ in a temporary folder (with hooks/new/, if there is one, laid over hooks/, to try copies
# before they are moved into place), with config.local.sh setting VA_AGENT=copilot, and stubs for everything that would
# speak, play, start the listener or call a model: va-speak writes its text to a file, and copilot,
# claude, supacode and afplay are stubs first on PATH. Every zsh here runs with -f, so ~/.zshenv
# doesn't put /opt/homebrew/bin (the real copilot) back in front. The test runs as a process named
# copilot (a link to zsh), so the hooks find it as their copilot process. Its last part, the
# permission requests that wait per tab (decision 10), also runs with Claude Code's payload
# (fixtures/claude/permission.json, VA_AGENT=claude). About 25 s. Prints each check; exits 1 if any failed.
emulate zsh
setopt extendedglob
zmodload zsh/datetime

if [[ ${1-} != --inner ]]; then
  T=$(mktemp -d ${TMPDIR:-/tmp}/va-copilot-hooks.XXXXXX) || exit 1
  mkdir -p $T/fake && ln -s /bin/zsh $T/fake/copilot
  exec $T/fake/copilot -f ${0:A} --inner $T
fi
T=$2
here=${0:A:h} mac=${0:A:h:h}
trap 'rm -rf $T' EXIT

# The copy of mac/, and the stubs.
M=$T/repo/mac H=$M/hooks RUN=$M/run
mkdir -p $M $RUN $T/stubs $T/voice-actions
cp -R $mac/config.sh $mac/vocabulary.txt $mac/prompts $mac/hooks $mac/bin $M/
cp -R $mac:h/shared $M:h/   # the spoken-reply guidance stop.sh reads (config.sh, VA_SPEECH)
[[ -d $mac/hooks/new ]] && cp $mac/hooks/new/*(.N) $H/
rm -rf $H/new
stub() { print -r -- "#!/bin/zsh -f"$'\n'"$2" > $1; chmod +x $1 }
# Marking a request spoken as the real one does when it plays (VA_SPEAK_SPOKEN_MARK, which
# hooks/permission.sh passes in every mode since specs/controller-lock.md's landing review).
stub $M/bin/va-speak 'f=${VA_SPEAK_SPOKEN_MARK-}
[[ -n $f && -f $f ]] && jq -c ".spoken = true" $f > $f.$$ && mv -f $f.$$ $f
print -r -- "$1|$2" >> '$T'/spoken.txt; print "test - - -"'
stub $M/bin/va-start ': >> '$T'/va-start.ran'
stub $M/bin/va-tts-server 'print stopped'
stub $T/stubs/copilot 'print -r -- "${VA_SUMMARY-}" > '$T'/copilot.env
for a in "$@"; do print -r -- "${(q+)a}"; done > '$T'/copilot.args
print "Fixed summary."'
stub $T/stubs/claude 'print -r -- "claude ran" > '$T'/claude.ran; print "Claude summary."'
stub $T/stubs/supacode 'print TEST'   # the tab in front is supa-test
stub $T/stubs/afplay 'print -r -- "$*" >> '$T'/afplay.ran'
stub $T/stubs/zmx '[[ "$*" == "list --short" ]] && print supa-test; exit 0'   # for va-send; send does nothing
mkdir -p $T/claude-sessions   # stands in for ~/.claude/sessions (VA_CLAUDE_SESSIONS)
mkdir -p $T/copilot-state     # stands in for ~/.copilot/session-state (VA_COPILOT_STATE), for the tab's title
local_config() { print -r -- "VA_AGENT=copilot"$'\n'"VA_SUMMARY_MODEL="$'\n'"VA_SUMMARY_EFFORT="$'\n'"$*" > $M/config.local.sh }
local_config

export PATH=$T/stubs:$PATH ZMX_SESSION=supa-test VA_VOICE_SUMMARY=say VA_VOICE_SHORT=say \
  VA_CLAUDE_SESSIONS=$T/claude-sessions VA_COPILOT_STATE=$T/copilot-state VA_IS_COORDINATOR=0 VA_IS_TALK=0
unset VA_RUN VA_SUMMARY VA_AGENT VA_DETACHED VA_COPILOT_PID SUPACODE_WORKTREE_ID VA_PERMISSION_WAIT_S \
  VA_QUEUE_PERMISSION_CAP_S CLAUDE_JOB_DIR
if [[ $(whence -p copilot) != $T/stubs/copilot ]]; then print "copilot isn't the stub: $(whence -p copilot)"; exit 1; fi
# Nothing runs unless the copy's config points at the copy, not at the real run folder.
where=$(zsh -fc "source $M/config.sh; print -r -- \$VA_MAC \$VA_RUN \$VA_AGENT")
if [[ $where != "${M:A} ${M:A}/run copilot" ]]; then print "the copy's config points elsewhere: $where"; exit 1; fi

# The fixtures, with cwd a folder named voice-actions (the spoken project) and the transcript's path here.
mkdir -p $T/fx
for f in $here/fixtures/copilot/*.json; do
  jq -c --arg cwd $T/voice-actions --arg transcript $T/fx/events.jsonl \
    '.cwd = $cwd | if has("transcriptPath") then .transcriptPath = $transcript else . end' $f > $T/fx/${f:t}
done
cp $here/fixtures/copilot/events.jsonl $T/fx/
jq -c --arg cwd $T/voice-actions '.cwd = $cwd' $here/fixtures/claude/permission.json > $T/fx/claude-permission.json
# Stand-ins for the main sessions' own folders, so the child check (hooks/child.sh) finds each one's
# workspace.yaml with no created_by_session_id. They have no name: line, so no tab's title changes.
# The child sessions' folders are made in "Child sessions" below. Called again after a folder goes.
CHILD_IDS=(a08d48a0-619c-4a9e-a23e-a52b9b1d54e9 e1b806ae-8564-4113-85e1-c1d5e24880df)
standins() {
  local f id
  for f in $T/fx/*.json(N); do
    id=$(jq -r 'select((.agentId // "") == "") | .sessionId // empty' $f 2>/dev/null)
    [[ -n $id && ${CHILD_IDS[(Ie)$id]} == 0 ]] || continue
    mkdir -p $T/copilot-state/$id
    [[ -e $T/copilot-state/$id/workspace.yaml ]] || print -r -- "id: $id" > $T/copilot-state/$id/workspace.yaml
  done
}
standins

failed=0
check() {  # check <name> <command...>: passes when the command succeeds
  local name=$1; shift
  if "$@"; then print -r -- "ok   $name"; else print -r -- "FAIL $name"; failed=1; fi
}
same() { [[ $1 == $2 ]] || { print -r -- "     got:      ${(q+)1}"$'\n'"     expected: ${(q+)2}"; return 1 } }
# hook <script> <event> [<fixture>]. A script, not a function: a subshell of this test would be named
# copilot too, and be the hook's nearest copilot. Copilot itself runs each hook under bash.
stub $T/hook 'exec zsh -f '$H'/$1 $2 < '$T'/fx/${3:-$2}.json'
alias hook=$T/hook
mine=$RUN/copilot-sessions/$$.json
state() { jq -r .status $mine 2>/dev/null }
is_waiting() { [[ $(state) == waiting ]] }
wait_for() {  # wait_for <seconds> <command...>
  local until=$((EPOCHREALTIME + $1)); shift
  until "$@"; do (( EPOCHREALTIME < until )) || return 1; sleep 0.1; done
}
logged() { grep -qF -- "$1" $RUN/hooks.log 2>/dev/null }
# no_earlier <prompt file>: the file as a call with no persona lines gets it, without its "Earlier
# exchanges:" rule (hooks/stop.sh, AO-78; specs/persona-remarks-split.md).
no_earlier() { grep -vF -- '- Sometimes the message starts with "Earlier exchanges:"' $1 }
ONE_QUESTION=$(zsh -fc "source $M/config.sh; print -rn -- \$VA_ONE_QUESTION")
VOCABULARY=$(zsh -fc "source $M/config.sh; source $H/context.sh; vocabulary_line")
MARK=$RUN/voice/supa-test
prompt_text=$(jq -r .prompt $T/fx/userPromptSubmitted.json)
# A tab's waiting requests, run/pending/<session>/<nonce>.json, oldest first; and B or X's answer to
# one, <nonce>.decision beside it.
reqs() { print -rl -- ${(f)"$(for f in $RUN/pending/$1/*.json(N); do print -r -- "$(jq -r .at $f) $f"; done | sort -n | cut -d' ' -f2-)"} }
count() { local f=($RUN/pending/$1/*.json(N)); print ${#f} }
has_count() { [[ $(count $1) == $2 ]] }
spoken() { [[ $(jq -r .spoken $1 2>/dev/null) == true ]] }
decide() { jq -nc --arg n "$(jq -r .nonce $1)" --arg d $2 '{nonce: $n, decision: $d}' > ${1:r}.decision }

print "Status files"
mkdir -p $RUN/copilot-sessions && print -r -- '{"pid":999999}' > $RUN/copilot-sessions/999999.json
out=$(hook session-start.sh sessionStart)
check "sessionStart, no voice mark: idle, no output" same "$(state) [$out]" "idle []"
check "sessionStart: the file has this copilot's pid, session and folder" \
  same "$(jq -c '[.pid, .sessionId, .cwd]' $mine)" "[$$,\"54c69f51-50ff-4b87-adba-fdade826d408\",\"$T/voice-actions\"]"
check "sessionStart: va-start ran" test -f $T/va-start.ran
check "a status file whose process has gone is removed" test ! -f $RUN/copilot-sessions/999999.json
print -rn -- "$prompt_text" > $MARK
out=$(hook prompt.sh userPromptSubmitted)
check "userPromptSubmitted: busy, no output" same "$(state) [$out]" "busy []"
check "userPromptSubmitted: the matching voice mark is kept" test -f $MARK

print "Per-prompt context"
out=$(hook prompt.sh userPromptTransformed)
expected=$(jq -r .transformedPrompt $T/fx/userPromptTransformed.json)$'\n\n'"$ONE_QUESTION${VOCABULARY:+ $VOCABULARY}"
check "userPromptTransformed: the prompt with the rule and the vocabulary line appended" \
  same "$(print -r -- "$out" | jq -r .modifiedTransformedPrompt)" "$expected"
check "the vocabulary line isn't empty" test -n "$VOCABULARY"
check "userPromptTransformed: busy" same "$(state)" busy

print "Tools and the permission answer"
out=$(hook pretool.sh preToolUse preToolUse-bash)
check "preToolUse bash: busy, no output" same "$(state) [$out]" "busy []"
# statusUpdatedAt changes only with the status (specs/archive/copilot-voice-parity.md, decision 8).
at() { jq -r '.statusUpdatedAt' $mine 2>/dev/null }
busy_at=$(at)
check "the status file has statusUpdatedAt, in milliseconds" eval '[[ $busy_at == <-> ]] && (( busy_at > 1700000000000 ))'
sleep 0.05; hook pretool.sh preToolUse preToolUse-bash > /dev/null
sleep 0.05; hook status.sh postToolUse postToolUse-bash > /dev/null
check "two more busy events keep it" same "$(at)" "$busy_at"
sleep 0.05; hook stop.sh agentStop > /dev/null
idle_at=$(at)
check "agentStop (idle) changes it" eval '[[ $(state) == idle ]] && (( idle_at > busy_at ))'
sleep 0.05; hook prompt.sh userPromptSubmitted > /dev/null; hook pretool.sh preToolUse preToolUse-bash > /dev/null
check "... and the next prompt (busy) changes it again" eval '(( $(at) > idle_at ))'
wait_for 10 test -f $T/spoken.txt; wait_for 10 eval '! pgrep -qf "$H/stop.sh"'; rm -f $T/spoken.txt   # that agentStop's summary
permission() {  # permission allow|deny: answer the next request as B or X would, print the hook's output
  : > $T/perm.out
  hook permission.sh permissionRequest permissionRequest-bash > $T/perm.out &
  local job=$!
  wait_for 5 has_count supa-test 1 || { print "no request file"; return 1 }
  wait_for 5 is_waiting; print -r -- "$(state)" > $T/perm.state
  local f=$(reqs supa-test)
  jq -r .text $f > $T/perm.text
  wait_for 5 spoken $f   # B and X answer only a request that has been said
  decide $f $1
  wait $job
}
permission deny
check "permissionRequest: waiting while it waits for B or X" same "$(<$T/perm.state)" waiting
check "permissionRequest: speaks preToolUse's description" \
  same "$(<$T/perm.text)" "voice-actions requests approval for: Create requested temporary file. Hold B to allow, X to deny."
check "X: deny, in Copilot's format" same "$(<$T/perm.out)" '{"behavior":"deny","message":"Denied by voice."}'
check "the request's files are gone" same "$(print $RUN/pending/supa-test/*(N))" ""

print "The reply and the summary call"
# The hook speaks in the background and exits without waiting for it, so the stub's line can come a
# moment after the hook: wait for it, or a late write lands after the rm below and breaks the next checks.
check "the request was spoken" wait_for 5 grep -qxF \
  "short|voice-actions requests approval for: Create requested temporary file. Hold B to allow, X to deny." $T/spoken.txt
rm -f $T/spoken.txt
# The stub va-speak removes no waiting file, so the agentStops above left a summary waiting, which
# this one would fold (specs/reply-folding.md): cleared, so the input is the turn alone. The fold is
# checked below, with the turn that has no text.
rm -rf $RUN/waiting/supa-test
out=$(hook stop.sh agentStop)
check "agentStop after a denial: idle, no output, at once" same "$(state) [$out]" "idle []"
check "the summary is spoken" wait_for 10 test -f $T/spoken.txt
# The summary's input is the turn's prompts with their replies (hooks/copilot-turn.jq,
# specs/archive/copilot-voice-parity.md, step 4). The fixture has no agentStop hook.start (its session had no
# hooks), so the turn is the whole file: three prompts, each with its part's last text.
turn_input=$(jq -rs '[.[] | select(.type == "user.message") | .data.content] as $p
  | [.[] | select(.type == "assistant.message" and (.data.content | test("\\S"))) | .data.content] as $r
  | [range(3) as $i | "Prompt: \($p[$i])\nReply: \($r[$i])"] | join("\n\n")' $T/fx/events.jsonl)
check "the summary's input: each prompt and its reply, ending with the transcript's last text" \
  same "$(<$RUN/tmp/supa-test/reply.txt)" "$turn_input"
check "... which is the reply copilot-reply.jq gives" same "${turn_input##*$'\nReply: '}" "Your favorite color is green."
check "va-speak got the stub's summary" same "$(<$T/spoken.txt)" "summary|Fixed summary."
check "hooks.log has the summary line" wait_for 5 logged '"say":"Fixed summary."'
check "... and no spoken_block: the reply has none, so the summary call ran" eval '! logged spoken_block'
args=("${(@f)$(<$T/copilot.args)}")
check "copilot -p ... -s --no-color --no-ask-user --no-custom-instructions '--available-tools=__none__'" \
  same "${args[1]} ${(j: :)args[3,-1]}" "-p -s --no-color --no-ask-user --no-custom-instructions '--available-tools=__none__'"
has_reply() {
  local p=${(Q)args[2]}
  [[ $p == "$(no_earlier $M/prompts/summary.md)"* && $p == *$'<reply>\n'"$turn_input"$'\n</reply>' ]]
}
check "the prompt has the instructions, then the turn" has_reply
check "the summary call runs with VA_SUMMARY=1" same "$(<$T/copilot.env)" 1
check "claude was never called" test ! -f $T/claude.ran
local_config VA_SUMMARY_MODEL=gpt-test VA_SUMMARY_EFFORT=medium
rm -f $T/spoken.txt
hook stop.sh agentStop > /dev/null
wait_for 10 test -f $T/spoken.txt
args=("${(@f)$(<$T/copilot.args)}")
check "with a model and effort: --model gpt-test --reasoning-effort medium" \
  same "${(j: :)args[3,-1]}" "-s --no-color --no-ask-user --no-custom-instructions --model gpt-test --reasoning-effort medium '--available-tools=__none__'"
local_config
: > $T/fx/empty.jsonl
jq -c --arg t $T/fx/empty.jsonl '.transcriptPath = $t' $T/fx/agentStop.json > $T/fx/agentStop-empty.json
rm -f $T/spoken.txt
check "a summary waits, unheard (the stub removes none)" test -n "$(print $RUN/waiting/supa-test/*.txt(N))"
hook stop.sh agentStop agentStop-empty > /dev/null
wait_for 10 test -f $T/spoken.txt
args=("${(@f)$(<$T/copilot.args)}")
check "a turn with no text while one waits: the call on the fold alone (decision 9)" \
  eval '[[ ${(Q)args[2]} == *$'"'"'<reply>\nUnheard: Fixed summary.\n</reply>'"'"' ]]'
check "... logged with fold and replaced, no why" wait_for 5 eval \
  'jq -se '"'"'map(select(.event == "agentStop" and has("replaced"))) | .[-1] | .fold == "14" and .replaced == "14" and (has("why") | not)'"'"' $RUN/hooks.log >/dev/null'
rm -f $T/spoken.txt
rm -rf $RUN/waiting/supa-test
hook stop.sh agentStop agentStop-empty > /dev/null
wait_for 10 test -f $T/spoken.txt
check "a turn with no text, nothing waiting, says Finished." same "$(<$T/spoken.txt)" "summary|Finished."
check "... and logs why" wait_for 5 logged '"why":"no reply in the transcript"'

hook prompt.sh userPromptSubmitted > /dev/null
hook pretool.sh preToolUse preToolUse-bash > /dev/null
permission allow
check "R: allow, in Copilot's format" same "$(<$T/perm.out)" '{"behavior":"allow"}'
out=$(hook status.sh postToolUse postToolUse-bash)
check "postToolUse after an allow: busy, no output" same "$(state) [$out]" "busy []"

print "ask_user"
out=$(hook pretool.sh preToolUse preToolUse-ask_user)
check "ask_user in a voice tab: denied with the one-question rule" \
  same "$out" "$(jq -nc --arg r "$ONE_QUESTION" '{permissionDecision: "deny", permissionDecisionReason: $r}')"
out=$(ZMX_SESSION=supa-other hook pretool.sh preToolUse preToolUse-ask_user)
check "ask_user in a typed tab: no output, so the form shows" same "[$out]" "[]"
out=$(ZMX_SESSION= hook pretool.sh preToolUse preToolUse-ask_user)
check "ask_user outside Supacode: no output" same "[$out]" "[]"

print "Voice mark"
print -rn -- "Something else entirely." > $MARK
out=$(hook prompt.sh userPromptSubmitted)
check "a typed prompt (not the mark's text) removes the mark" same "$(test -f $MARK && print kept || print removed) [$out]" "removed []"
out=$(hook prompt.sh userPromptTransformed)
check "... and its userPromptTransformed has no output" same "[$out]" "[]"
: > $RUN/voice-on
out=$(hook prompt.sh userPromptSubmitted)
check "voice on: a typed prompt gets an empty mark" same "$(test -f $MARK && wc -c < $MARK | tr -d ' ') [$out]" "0 []"
out=$(hook prompt.sh userPromptTransformed)
check "voice on: a typed prompt gets the context" same "$(print -r -- "$out" | jq -r .modifiedTransformedPrompt)" "$expected"
rm -f $RUN/voice-on

print "Subagents (agentId; Copilot CLI 1.0.112, specs/archive/mac-copilot-coordinator.md, step 5)"
# A coordinator's delegating turn, from the probe: the subagent's own hooks, in the tab's process and
# environment, don't act as the tab's turn. They mark it busy under the tab's session (the payload's
# parentAgentId), never the subagent's own id, and its agentStop leaves the status as it was.
sub=$(jq -r .agentId $T/fx/agentStop-subagent.json) parent=$(jq -r .parentAgentId $T/fx/agentStop-subagent.json)
sublines() { jq -c --arg id $sub 'select(.agentId == $id and .note == "subagent hook")' $RUN/hooks.log | wc -l | tr -d ' ' }
status_of() { jq -c '[.status, .sessionId]' $mine 2>/dev/null }
print -rn -- "$prompt_text" > $MARK
hook prompt.sh userPromptSubmitted > /dev/null   # the coordinator's own prompt: the mark is kept
logged0=$(sublines)
rm -f $T/spoken.txt
for run in "prompt.sh userPromptSubmitted userPromptSubmitted-subagent" \
           "prompt.sh userPromptTransformed userPromptTransformed-subagent" \
           "pretool.sh preToolUse preToolUse-subagent-view" \
           "status.sh postToolUse postToolUse-subagent-view" \
           "stop.sh agentStop agentStop-subagent"; do
  a=(${=run})
  out=$(hook $a)
  check "${a[3]}: no output, the voice mark as it was, busy under the tab's session" \
    same "[$out] $(cat $MARK 2>/dev/null) $(status_of)" "[] $prompt_text [\"busy\",\"$parent\"]"
done
check "... and hooks.log has a line with the agentId for each" same $(( $(sublines) - logged0 )) 5
check "... and the subagent's agentStop speaks nothing" eval '! wait_for 3 test -f $T/spoken.txt'
: > $RUN/voice-on
out=$(hook prompt.sh userPromptTransformed userPromptTransformed-subagent)
check "voice on: the subagent's prompt gets no context" same "[$out]" "[]"
rm -f $RUN/voice-on
logged0=$(sublines)
out=$(ZMX_SESSION=supa-other hook pretool.sh preToolUse preToolUse-subagent-view)
check "a typed tab's subagent: no output, nothing logged" same "[$out] $(( $(sublines) - logged0 ))" "[] 0"
# A subagent's permission request (Copilot's agentId; none fired in the probe; decision 2): its
# preToolUse saves the description (tool.json is removed first, since the coordinator's own bash
# call above left the same one there), the request names the tab by its title, B answers it, and
# the subagent's next tool event takes the tab out of waiting.
for f in preToolUse-bash permissionRequest-bash postToolUse-bash; do
  jq -c --arg id sub-bash '. + {agentId: $id, agentType: "ops-generalist", parentAgentId: .sessionId, sessionId: $id}' \
    $T/fx/$f.json > $T/fx/$f-subagent.json
done
bparent=$(jq -r .parentAgentId $T/fx/permissionRequest-bash-subagent.json)
mkdir -p $T/copilot-state/$bparent
print -r -- "name: 'Coordinator tab'" > $T/copilot-state/$bparent/workspace.yaml
rm -f $RUN/tmp/supa-test/tool.json
hook pretool.sh preToolUse preToolUse-bash-subagent > /dev/null
hook permission.sh permissionRequest permissionRequest-bash-subagent > $T/perm.out &
job=$!
wait_for 5 has_count supa-test 1
wait_for 5 is_waiting
st=$(status_of) f=$(reqs supa-test)
check "a subagent's request: spoken with its description, naming the tab by its title" \
  same "$(jq -r .text $f)" "Coordinator tab requests approval for: Create requested temporary file. Hold B to allow, X to deny."
check "... waiting while it waits, under the tab's session" same "$st" "[\"waiting\",\"$bparent\"]"
wait_for 5 spoken $f; decide $f allow; wait $job
check "... B allows it" same "$(<$T/perm.out)" '{"behavior":"allow"}'
wait_for 5 grep -qF "short|Coordinator tab requests" $T/spoken.txt   # before the rm below
hook status.sh postToolUse postToolUse-bash-subagent > /dev/null
check "... and the subagent's next tool event leaves waiting" same "$(status_of)" "[\"busy\",\"$bparent\"]"
rm -rf $T/copilot-state/$bparent $T/spoken.txt; standins
# The coordinator's agentStop after the delegating turn: one summary, of its own reply only.
cp $here/fixtures/copilot/events-subagent.jsonl $T/fx/
jq -c --arg t $T/fx/events-subagent.jsonl '.transcriptPath = $t' $T/fx/agentStop-coordinator.json > $T/fx/agentStop-delegated.json
coordinator_reply=$(jq -rs '[.[] | select(.agentId == null and .type == "assistant.message" and (.data.content | test("\\S")))] | last | .data.content' $T/fx/events-subagent.jsonl)
check "copilot-reply.jq skips the subagent's reply written mid-turn" \
  same "$(head -n 21 $T/fx/events-subagent.jsonl | jq -Rrn -f $H/copilot-reply.jq)" ""
{ cat $T/fx/events-subagent.jsonl
  print -r -- '{"type":"user.message","agentId":"bg-1","data":{"content":"Read the bridge docs."}}'
  print -r -- '{"type":"assistant.message","agentId":"bg-1","data":{"content":"The bridge result."}}' } > $T/fx/events-background.jsonl
check "... and a background subagent's records written after the coordinator's reply (decision 8)" \
  same "$(jq -Rrn -f $H/copilot-reply.jq < $T/fx/events-background.jsonl)" "$coordinator_reply"
rm -f $T/copilot.args
out=$(hook stop.sh agentStop agentStop-delegated)
check "the coordinator's agentStop: idle, no output" same "$(state) [$out]" "idle []"
check "... one summary" wait_for 10 test -f $T/spoken.txt
coordinator_prompt=$(jq -rs '[.[] | select(.agentId == null and .type == "user.message" and (.data.content | test("\\S")))] | last | .data.content' $T/fx/events-subagent.jsonl)
check "... from the coordinator's prompt and reply alone, not the subagent's" \
  same "$(<$RUN/tmp/supa-test/reply.txt)" "Prompt: $coordinator_prompt"$'\n'"Reply: $coordinator_reply"
# Its reply ends with a spoken block (step 6, decision 3): spoken as written, with no summary call.
check "... its spoken block, spoken once" same "$(<$T/spoken.txt)" "summary|I found the made-up word “quillbramble.”"
check "... with no summary call" test ! -f $T/copilot.args
check "... and hooks.log has spoken_block" wait_for 5 logged '"spoken_block":"summary call skipped","words":"6"'
# With a persona that has a file, one copilot -p call rewrites the block in it, with the turn's
# prompt as Prompt: context before the block as Update: (step 4).
mkdir -p $M/personas && print -r -- "Speak like a test persona." > $M/personas/testy.md
local_config VA_PERSONA=testy
rm -f $T/spoken.txt $T/copilot.args
hook stop.sh agentStop agentStop-delegated > /dev/null
check "a persona: the rewrite is spoken" wait_for 10 grep -sqxF "summary|Fixed summary." $T/spoken.txt
check "... and hooks.log has spoken_block rewritten" wait_for 5 logged '"spoken_block":"rewritten"'
args=("${(@f)$(<$T/copilot.args)}")
has_rewrite() {
  local p=${(Q)args[2]}
  same "$p" "$(no_earlier $M/prompts/rewrite.md)"$'\n\n'"$(<$M:h/shared/prompts/speech.md)"$'\n\nSpeak like a test persona.\n\n'"$(<$M/prompts/speech-plain.md)"$'\n\n'"Where these instructions say the user's message, they mean the update between the <update> tags below."$'\n\n<update>\n'"Prompt: $coordinator_prompt"$'\n\nUpdate: I found the made-up word “quillbramble.”\n</update>'
}
check "... copilot -p got rewrite.md, the shared speech guidance, the persona, the plain file (say), then the turn's prompt and the block" has_rewrite
check "... and hooks.log has prompts given" logged '"prompts":"given"'
check "... with the summary call's flags" same "${args[1]} ${(j: :)args[3,-1]}" \
  "-p -s --no-color --no-ask-user --no-custom-instructions '--available-tools=__none__'"
# The persona's memory (AO-78): the rewrite's line is kept with the turn's prompt (both sides,
# specs/persona-remarks-split.md), and the next call for the persona gets them first in its input, as
# "Earlier exchanges:", with the rule that describes them in the instructions.
check "... the rewrite kept as the persona's line, after the turn's prompt" \
  same "$(<$RUN/persona-lines/testy.txt)" "$coordinator_prompt"$'\tFixed summary.'
rm -f $T/spoken.txt $T/copilot.args
hook stop.sh agentStop agentStop-delegated > /dev/null
check "a second rewrite is spoken" wait_for 10 grep -sqxF "summary|Fixed summary." $T/spoken.txt
check "... and hooks.log has persona_lines 1" wait_for 5 logged '"persona_lines":"1"'
args=("${(@f)$(<$T/copilot.args)}")
has_earlier() {
  local p=${(Q)args[2]}
  same "$p" "$(<$M/prompts/rewrite.md)"$'\n\n'"$(<$M:h/shared/prompts/speech.md)"$'\n\nSpeak like a test persona.\n\n'"$(<$M/prompts/speech-plain.md)"$'\n\n'"Where these instructions say the user's message, they mean the update between the <update> tags below."$'\n\n<update>\nEarlier exchanges:\nUser: '"$coordinator_prompt"$'\nYou: Fixed summary.\n\n'"Prompt: $coordinator_prompt"$'\n\nUpdate: I found the made-up word “quillbramble.”\n</update>'
}
check "... copilot -p got the rule, then the earlier exchange before the turn's prompt and the block" has_earlier
check "... and both exchanges kept" same "$(<$RUN/persona-lines/testy.txt)" \
  "$coordinator_prompt"$'\tFixed summary.\n'"$coordinator_prompt"$'\tFixed summary.'

print "The turn's prompts (hooks/copilot-turn.jq; specs/archive/copilot-voice-parity.md, step 4, decisions 6 and 7)"
# Made-up events.jsonl lines in Copilot 1.0.112's shapes: cp_prompt <text> [<source>] [<delivery>],
# cp_said <text>, cp_stop (the main agent's agentStop hook.start), sub <line> (as a subagent's).
cp_prompt() {
  jq -nc --arg c $1 --arg s "${2-}" --arg d "${3:-idle}" \
    '{type: "user.message", data: ({content: $c, delivery: $d} + if $s == "" then {} else {source: $s} end)}'
}
cp_said() { jq -nc --arg c $1 '{type: "assistant.message", data: {content: $c}}' }
cp_stop() { print -r -- '{"type":"hook.start","data":{"hookInvocationId":"h","hookType":"agentStop","input":{}}}' }
sub() { print -r -- $1 | jq -c '. + {agentId: "sub-1"}' }
turn() {  # turn <mode> <last> <lines...>: copilot-turn.jq on those lines
  local mode=$1 last=$2; shift 2
  print -rl -- "$@" | jq -Rrn --arg last "$last" --arg mode $mode -f $H/copilot-turn.jq
}
check "one prompt: Prompt and Reply" same "$(turn turn 'Done.' "$(cp_prompt 'fix it')" "$(cp_said 'Done.')" "$(cp_stop)")" \
  $'Prompt: fix it\nReply: Done.'
check "a prompt sent mid-turn (steering, as step 1 found it) joins the turn as its own part" \
  same "$(turn turn 'Read them. Done.' "$(cp_prompt 'read the files')" "$(cp_said '')" \
    "$(cp_prompt 'also say done' '' steering)" "$(cp_said 'Read them. Done.')" "$(cp_stop)")" \
  $'Prompt: read the files\n\nPrompt: also say done\nReply: Read them. Done.'
check "two prompts, each with its own reply" \
  same "$(turn turn 'Second.' "$(cp_prompt one)" "$(cp_said 'First.')" "$(cp_prompt two '' steering)" "$(cp_said 'Second.')" "$(cp_stop)")" \
  $'Prompt: one\nReply: First.\n\nPrompt: two\nReply: Second.'
check "an earlier turn is left out by the agentStop before this one" \
  same "$(turn turn 'Now.' "$(cp_prompt old)" "$(cp_said 'Old.')" "$(cp_stop)" "$(cp_prompt new)" "$(cp_said 'Now.')" "$(cp_stop)")" \
  $'Prompt: new\nReply: Now.'
check "what follows this turn's own agentStop (the next turn's prompt) is left out" \
  same "$(turn turn 'Now.' "$(cp_prompt new)" "$(cp_said 'Now.')" "$(cp_stop)" "$(cp_prompt 'next one' '' queued)")" \
  $'Prompt: new\nReply: Now.'
check "a subagent's user.message, a skill's text and a memory record are no prompts" \
  same "$(turn turn 'Done.' "$(cp_prompt go)" "$(sub "$(cp_prompt 'sub task')")" "$(sub "$(cp_said 'Sub reply.')")" \
    "$(cp_prompt 'skill body' skill-ops-commit)" "$(cp_prompt 'remembered' memory)" "$(cp_said 'Done.')" "$(cp_stop)")" \
  $'Prompt: go\nReply: Done.'
check "a turn with no owner prompt (a worker's report): the reply alone" \
  same "$(turn turn 'The report.' "$(cp_prompt go)" "$(cp_said 'Go.')" "$(cp_stop)" "$(cp_said 'The report.')" "$(cp_stop)")" \
  "The report."
check "VA-98's handoff reason is no prompt: its continuation's reply alone" \
  same "$(turn turn 'Handing off.' "$(cp_prompt go)" "$(cp_said 'Go.')" "$(cp_stop)" \
    "$(cp_prompt "This session's context is past 450 thousand tokens. Hand off now with ops-handoff." '' queued)" \
    "$(cp_said 'Handing off.')" "$(cp_stop)")" "Handing off."
check "no agentStop at all: the whole file" same "$(turn turn 'B.' "$(cp_prompt a)" "$(cp_said 'A.')" "$(cp_prompt b)" "$(cp_said 'B.')")" \
  $'Prompt: a\nReply: A.\n\nPrompt: b\nReply: B.'
check "a long prompt is cut at 2000 characters" \
  same "$(turn turn 'Ok.' "$(cp_prompt ${(l:2500::a:)})" "$(cp_stop)")" "Prompt: ${(l:2000::a:)}..."$'\nReply: Ok.'
check "prompts mode: the turn's prompts alone" \
  same "$(turn prompts '' "$(cp_prompt old)" "$(cp_stop)" "$(cp_prompt 'Thanks, Siren!')" "$(cp_prompt 'and push' '' steering)" "$(cp_said 'Done.')" "$(cp_stop)")" \
  $'Prompt: Thanks, Siren!\n\nPrompt: and push'
check "prompts mode, no owner prompt: nothing" same "$(turn prompts '' "$(cp_prompt old)" "$(cp_stop)" "$(cp_said 'Report.')" "$(cp_stop)")" ""
# A coordinator's turn opened by no prompt of Curtis's, ending in a spoken block: with the persona,
# the rewrite gets the bare block, and logs no prompts.
{ cp_prompt 'earlier'; cp_said 'Earlier.'; cp_stop; cp_said $'Worker done.\n\n**Spoken:** The worker finished.'; cp_stop } > $T/fx/events-report.jsonl
jq -c --arg t $T/fx/events-report.jsonl '.transcriptPath = $t' $T/fx/agentStop.json > $T/fx/agentStop-report.json
rm -f $T/spoken.txt $T/copilot.args; : > $RUN/hooks.log
rm -rf $RUN/persona-lines   # the persona's kept exchanges (above) would come first, with the Update: label
hook stop.sh agentStop agentStop-report > /dev/null
check "a turn with no prompt of its own: the rewrite is spoken" wait_for 10 grep -sqxF "summary|Fixed summary." $T/spoken.txt
args=("${(@f)$(<$T/copilot.args)}")
bare_block() { [[ ${(Q)args[2]} == *$'\n<update>\nThe worker finished.\n</update>' ]] }
check "... from the bare block" bare_block
no_prompts() {
  jq -se 'map(select(.event == "agentStop" and .spoken_block == "rewritten")) | length == 1 and (.[0] | has("prompts") | not)' \
    $RUN/hooks.log > /dev/null 2>&1
}
check "... with no prompts logged" wait_for 5 no_prompts
# The persona note reaches Copilot's prompt (decision C): the one-question rule, the vocabulary line,
# then the note, in modifiedTransformedPrompt; none with standard.
NOTE_START=" The user's spoken updates come in a persona's voice"
print -rn -- "$prompt_text" > $MARK
out=$(hook prompt.sh userPromptTransformed | jq -r .modifiedTransformedPrompt)
check "a persona: modifiedTransformedPrompt has the rule, the vocabulary line, then the note" \
  eval '[[ $out == "$expected$NOTE_START"* ]]'
local_config
out=$(hook prompt.sh userPromptTransformed | jq -r .modifiedTransformedPrompt)
check "standard: no note" same "$out" "$expected"
local_config

print "The context warning (specs/archive/copilot-voice-parity.md, step 5; VA_CONTEXT_WARN, 250000 450000)"
# usage <input> [<agentId>]: a made-up session.usage_record line, as Copilot 1.0.112 writes them.
usage() {
  jq -nc --argjson i $1 --arg a "${2-}" '{type: "session.usage_record", data: {usage: {inputTokens: $i,
    outputTokens: 100, cacheReadTokens: ($i - 1000), cacheWriteTokens: 1000, initiator: "user",
    interactionType: "conversation-agent", maxPromptTokens: 1000000}}} + if $a == "" then {} else {agentId: $a} end'
}
# ctx_stop <name> <lines...>: agentStop whose transcript is the fixture's turn with those lines
# before its end; waits for the summary, and leaves its spoken text in $said and its Stop line in $line.
ctx_stop() {
  local name=$1; shift
  { sed '$d' $T/fx/events.jsonl; print -rl -- "$@"; tail -n 1 $T/fx/events.jsonl } > $T/fx/events-$name.jsonl
  jq -c --arg t $T/fx/events-$name.jsonl '.transcriptPath = $t' $T/fx/agentStop.json > $T/fx/agentStop-$name.json
  rm -f $T/spoken.txt
  hook stop.sh agentStop agentStop-$name > /dev/null
  wait_for 10 test -f $T/spoken.txt; said=$(<$T/spoken.txt)
  wait_for 10 eval '! pgrep -qf "$H/stop.sh"'
  line=$(jq -c 'select(.event == "agentStop" and .say)' $RUN/hooks.log | tail -n 1)
}
rm -f $RUN/tmp/supa-test/context
ctx_stop below "$(usage 120000)"
check "under the first mark: the summary alone" same "$said" "summary|Fixed summary."
check "... the Stop line logs context (input + output)" same "$(jq -r .context <<< $line)" 120100
ctx_stop past "$(usage 249000)" "$(usage 260000)" "$(usage 900000 sub-1)"
check "past 250 thousand: the line once, after the summary (the subagent's larger record ignored)" \
  same "$said" "summary|Fixed summary. Context is past 250 thousand tokens."
check "... context from the last main-agent record" same "$(jq -r .context <<< $line)" 260100
check "... kept for the tab" same "$(<$RUN/tmp/supa-test/context)" 250000
ctx_stop again "$(usage 270000)"
check "the next turn, still past it: no line" same "$said" "summary|Fixed summary."
ctx_stop dropped "$(usage 40000)"
check "after a drop below it (/compact): no line, and the mark lowered" same "$said $(<$RUN/tmp/supa-test/context)" "summary|Fixed summary. 0"
ctx_stop back "$(usage 300000)"
check "... then past it again: the line again" same "$said" "summary|Fixed summary. Context is past 250 thousand tokens."
ctx_stop far "$(usage 460000)"
check "past 450 thousand: its own line" same "$said" "summary|Fixed summary. Context is past 450 thousand tokens."
ctx_stop none "$(jq -nc '{type: "session.usage_record", data: {usage: {inputTokens: 900000, outputTokens: 1, interactionType: "summarize"}}}')"
check "no conversation-agent record (only another kind): no line" same "$said" "summary|Fixed summary."
check "... and no context field" same "$(jq -r '.context // "none"' <<< $line)" none
rm -f $RUN/tmp/supa-test/context

print "The quiet marker"
# quiet_stop <name> <reply>: agentStop with a transcript whose turn ends with <reply>; its output in out.
quiet_stop() {
  { cat $T/fx/events.jsonl; jq -nc --arg c "$2" '{type: "assistant.message", data: {content: $c}}' } > $T/fx/events-$1.jsonl
  jq -c --arg t $T/fx/events-$1.jsonl '.transcriptPath = $t' $T/fx/agentStop.json > $T/fx/agentStop-$1.json
  out=$(hook stop.sh agentStop agentStop-$1)
}
quiet_logged() {  # quiet_logged <text>: one agentStop line with that quiet field, and none of a spoken turn's fields
  jq -se --arg q "$1" 'map(select(.event == "agentStop" and .quiet == $q)) | length == 1
    and (.[0] | keys - ["at", "event", "session", "quiet"] | length == 0)' $RUN/hooks.log > /dev/null 2>&1
}
rm -rf $RUN/waiting/supa-test; mkdir -p $RUN/waiting/supa-test   # the parts above leave theirs
print -r -- "An unheard decision." > $RUN/waiting/supa-test/1.5.txt
rm -f $T/spoken.txt $T/copilot.args
quiet_stop quiet $'Worker started.\n\n**Quiet:** Worker started,\ntests next.\n'
check "a quiet reply in front: idle, no output" same "$(state) [$out]" "idle []"
check "... hooks.log has its agentStop line with quiet" wait_for 5 quiet_logged "Worker started, tests next."
check "... nothing spoken" eval '! wait_for 2 test -f $T/spoken.txt'
check "... no summary call" test ! -f $T/copilot.args
check "... the tab's older waiting summary is kept" same "$(cat $RUN/waiting/supa-test/*.txt(N))" "An unheard decision."
stub $T/stubs/supacode 'print OTHER'   # the tab in the background
quiet_stop quietbare $'Text.\n\n**Quiet:**'
check "a bare label in the background: quiet, its text empty" wait_for 5 quiet_logged ""
check "... nothing spoken, no tone" eval '! wait_for 2 test -f $T/spoken.txt -o -f $T/afplay.ran'
check "... no summary call" test ! -f $T/copilot.args
check "... the older waiting summary still kept" same "$(cat $RUN/waiting/supa-test/*.txt(N))" "An unheard decision."
stub $T/stubs/supacode 'print TEST'
quiet_stop quietearly $'**Quiet:** Early.\n\nMore after.'
check "a label in an earlier paragraph: the summary call runs and is spoken" wait_for 10 grep -sqxF "summary|Fixed summary." $T/spoken.txt
check "... and the older waiting summary is replaced" test ! -f $RUN/waiting/supa-test/1.5.txt
wait_for 10 eval '! pgrep -qf "$H/stop.sh"'   # its Stop line is written before the next part counts the log
rm -rf $RUN/waiting/supa-test
# A detached run (COPILOT_DETACHED_SESSION=1) is never the tab. Not seen in the probe.
before=$(<$mine) lines=$(wc -l < $RUN/hooks.log)
rm -f $T/spoken.txt
out=$(COPILOT_DETACHED_SESSION=1 hook stop.sh agentStop)
check "COPILOT_DETACHED_SESSION=1: no output, the status file as it was, nothing logged" \
  same "[$out] $(<$mine) $(wc -l < $RUN/hooks.log)" "[] $before $lines"
check "... and nothing spoken" eval '! wait_for 3 test -f $T/spoken.txt'
rm -f $T/va-start.ran
before=$(<$mine)
out=$(COPILOT_DETACHED_SESSION=1 hook session-start.sh sessionStart)
check "COPILOT_DETACHED_SESSION=1 sessionStart: va-start doesn't run, no output, the status file as it was" \
  same "[$out] $(test -f $T/va-start.ran && print ran) $(<$mine)" "[]  $before"

print "Pre-approved sessions (--allow-all or --yolo; decision 2)"
# Copilot calls permissionRequest before its own rules even under --allow-all, and a hook that prints
# nothing falls through to them, which allow the call (step 8's live check, 2026-11-16, 1.0.112). So
# in such a session the hook steps aside at once: nothing said, no request file, the tab busy.
# under_copilot <fixture> <args...>: the hook's output, run under a stand-in copilot started with
# those arguments (its pid in $T/pre.pid). VA_PERMISSION_WAIT_S=4 keeps a hook that waits from hanging.
under_copilot() {
  local fx=$1; shift
  VA_PERMISSION_WAIT_S=4 $T/fake/copilot -fc "print \$\$ > $T/pre.pid; $T/hook permission.sh permissionRequest $fx; true" "$@"
}
pre_status() { jq -c '[.status, .sessionId]' $RUN/copilot-sessions/$(<$T/pre.pid).json 2>/dev/null }
stepped() { grep -cF '"why":"pre-approved session"' $RUN/hooks.log }
print -rn -- "$prompt_text" > $MARK
rm -f $T/spoken.txt
session=$(jq -r .sessionId $T/fx/permissionRequest-bash.json)
n0=$(stepped) t0=$EPOCHREALTIME
out=$(under_copilot permissionRequest-bash --disable-builtin-mcps --allow-all --agent ops-coordinator --no-ask-user)
took=$(( EPOCHREALTIME - t0 ))
check "--allow-all: no output, no request file, the tab busy" \
  same "[$out] $(count supa-test) $(pre_status)" "[] 0 [\"busy\",\"$session\"]"
check "... at once" eval '(( took < 2 ))'
check "... and hooks.log has one step-aside line" same $(( $(stepped) - n0 )) 1
check "... with decision none" logged '"decision":"none","why":"pre-approved session"'
n0=$(stepped)
out=$(under_copilot permissionRequest-web_fetch --yolo)
check "--yolo, a web_fetch: no output, no request file" same "[$out] $(count supa-test) $(( $(stepped) - n0 ))" "[] 0 1"
n0=$(stepped)
out=$(under_copilot permissionRequest-bash --allow-all-tools --allow-all-paths --allow-all-urls)
check "the three --allow-all-* flags together: no output" same "[$out] $(count supa-test) $(( $(stepped) - n0 ))" "[] 0 1"
n0=$(stepped)
out=$(under_copilot permissionRequest-bash-subagent --allow-all)
check "a subagent's request under --allow-all: no output, no request file, busy under the tab's session" \
  same "[$out] $(count supa-test) $(pre_status) $(( $(stepped) - n0 ))" "[] 0 [\"busy\",\"$bparent\"] 1"
check "... nothing spoken in any of them" eval '! wait_for 2 test -f $T/spoken.txt'
# --allow-all-tools alone leaves paths and URLs to ask about, so its requests are still spoken. So is
# a session with no flag (the cases above, under this test's own stand-in copilot).
n0=$(stepped)
under_copilot permissionRequest-bash --allow-all-tools > $T/pre.out &
job=$!
wait_for 5 has_count supa-test 1
f=$(reqs supa-test)
check "--allow-all-tools alone: the request is spoken and waits" \
  same "$(jq -r .text $f 2>/dev/null | sed 's/.* requests approval for: /…: /') $(pre_status | jq -r '.[0]')" \
  "…: Create requested temporary file. Hold B to allow, X to deny. waiting"
wait_for 5 spoken $f; decide $f allow; wait $job
check "... B allows it, and nothing stepped aside" same "$(<$T/pre.out) $(( $(stepped) - n0 ))" '{"behavior":"allow"} 0'
wait_for 5 grep -qF "requests approval for: Create requested" $T/spoken.txt
rm -f $T/spoken.txt $T/pre.out $RUN/copilot-sessions/$(<$T/pre.pid).json

print "Context once per session (VA_COPILOT_CONTEXT=session)"
local_config VA_COPILOT_CONTEXT=session
print -rn -- "$prompt_text" > $MARK
out=$(hook prompt.sh userPromptTransformed)
check "userPromptTransformed: no output" same "[$out]" "[]"
out=$(hook session-start.sh sessionStart)
check "sessionStart in a voice tab: the context" \
  same "$out" "$(jq -nc --arg c "$ONE_QUESTION${VOCABULARY:+ $VOCABULARY}" '{additionalContext: $c}')"
out=$(ZMX_SESSION=supa-other hook session-start.sh sessionStart)
check "sessionStart in a typed tab: no output" same "[$out]" "[]"
local_config VA_COPILOT_CONTEXT=session VA_PERSONA=testy
out=$(hook session-start.sh sessionStart | jq -r .additionalContext)
check "with a persona (decision C): the context, then the persona note" \
  eval '[[ $out == "$ONE_QUESTION${VOCABULARY:+ $VOCABULARY}$NOTE_START"* ]]'
# Scribe v3 batch (specs/scribe-stt.md step 6): the tags line after the vocabulary line, in the session's context too.
local_config VA_COPILOT_CONTEXT=session VA_STT_ENGINE=scribe-batch
out=$(hook session-start.sh sessionStart | jq -r .additionalContext)
check "with scribe-batch: the context ends with the tags line" \
  eval '[[ $out == "$ONE_QUESTION${VOCABULARY:+ $VOCABULARY} In the user'\''s spoken prompts, sounds such as (laughter)"*"commits or messages." ]]'
local_config

print "Coordinator context (specs/archive/copilot-coordinator-context.md)"
# The size and the coordinator check (step 2), through a probe in the copy's hooks folder that
# sources common.sh as a coordinator hook does and prints both. Every events file here is made up;
# the agentStop payloads are step 1's probe fixtures, with transcriptPath pointed at each file.
stub $H/probe.sh 'coordinator_hook=1
source ${0:A:h}/common.sh
print -r -- "$(context_size "$(field .transcriptPath)") $(coordinator_tab && print coordinator || print plain)"'
# rec <input tokens> [<agentId>]: a usage record, as 1.0.112 writes it, with 5 output tokens.
rec() {
  jq -nc --argjson i $1 --arg a "${2-}" '{type: "session.usage_record", data: {usage: {inputTokens: $i,
    outputTokens: 5, cacheReadTokens: ($i - 1000), cacheWriteTokens: 1000, initiator: "user",
    interactionType: "conversation-agent", maxPromptTokens: 1000000}}} | if $a != "" then .agentId = $a else . end'
}
# stopfx <name> <events lines...>: $T/fx/ctx-<name>.jsonl, and agentStop-<name>.json pointing at it.
stopfx() {
  local name=$1; shift
  print -rl -- "$@" > $T/fx/ctx-$name.jsonl
  jq -c --arg t $T/fx/ctx-$name.jsonl '.transcriptPath = $t' $T/fx/agentStop-blocked.json > $T/fx/agentStop-$name.json
}
stopfx size "$(rec 300000)" "$(rec 460000)" "$(rec 900000 sub-1)" \
  '{"type":"session.usage_record","data":{"usage":{"inputTokens":990000,"outputTokens":5,"interactionType":"conversation-'
out=$(hook probe.sh agentStop agentStop-size)
check "the size: the last main-agent record's input plus output, not a later subagent's or a half-written line" \
  same "$out" "460005 plain"
stopfx size-other "$(rec 460000)" \
  '{"type":"session.usage_record","data":{"usage":{"inputTokens":100,"outputTokens":5,"interactionType":"conversation-title"}}}'
check "... nor a record of another interactionType" same "$(hook probe.sh agentStop agentStop-size-other)" "460005 plain"
check "... and nothing from a file with no record, or none at all" \
  same "[$(hook probe.sh agentStop agentStop)] [$(hook probe.sh agentStop sessionStart)]" "[ plain] [ plain]"
check "VA_IS_COORDINATOR=1 overrides the check" same "$(VA_IS_COORDINATOR=1 hook probe.sh agentStop agentStop-size)" "460005 coordinator"
# The real process check, VA_IS_COORDINATOR unset: the probe under a stand-in copilot with these
# words after its -fc command, as coo's copilot has them.
coord() { env -u VA_IS_COORDINATOR $T/fake/copilot -fc "$T/hook probe.sh agentStop agentStop-size; true" "$@" | cut -d' ' -f2 }
check "--agent ops-coordinator: a coordinator" same "$(coord --disable-builtin-mcps --allow-all --agent ops-coordinator)" coordinator
check "--agent=ops-coordinator: a coordinator" same "$(coord --allow-all --agent=ops-coordinator)" coordinator
check "another agent, or none: plain" same "$(coord --agent ops-other) $(coord --agent=ops-coordinatorx) $(coord --allow-all)" "plain plain plain"
check "the words only after -i, -p or --prompt=: plain" \
  same "$(coord --no-ask-user -n handoff -i 'Read --agent ops-coordinator') $(coord -p --agent ops-coordinator) $(coord '--prompt=x' --agent=ops-coordinator)" \
  "plain plain plain"
check "the test's own copilot (no --agent): plain" same "$(env -u VA_IS_COORDINATOR $T/hook probe.sh agentStop agentStop-size)" "460005 plain"
# The detached run checks the process it is handed (VA_COPILOT_PID), not its own ancestors.
$T/fake/copilot -fc "sleep 10; true" --allow-all --agent ops-coordinator &
cpid=$!
check "detached, VA_COPILOT_PID a coordinator's copilot: a coordinator" \
  same "$(env -u VA_IS_COORDINATOR VA_DETACHED=1 VA_COPILOT_PID=$cpid $T/hook probe.sh agentStop agentStop-size)" "460005 coordinator"
check "detached, VA_COPILOT_PID a plain copilot: plain" \
  same "$(env -u VA_IS_COORDINATOR VA_DETACHED=1 VA_COPILOT_PID=$$ $T/hook probe.sh agentStop agentStop-size)" "460005 plain"
check "detached, no VA_COPILOT_PID: plain" \
  same "$(env -u VA_IS_COORDINATOR VA_DETACHED=1 VA_COPILOT_PID= $T/hook probe.sh agentStop agentStop-size)" "460005 plain"
kill $cpid 2>/dev/null; wait $cpid 2>/dev/null
# A talk tab (specs/talk-mode.md, decision 4): common.sh's talk_tab, the same check on ops-talk,
# VA_IS_TALK unset, beside coordinator_tab's answer.
stub $H/talkprobe.sh 'coordinator_hook=1
source ${0:A:h}/common.sh
print -r -- "$(talk_tab && print talk || print plain) $(coordinator_tab && print coordinator || print plain)"'
talkp() { env -u VA_IS_TALK -u VA_IS_COORDINATOR $T/fake/copilot -fc "$T/hook talkprobe.sh agentStop agentStop-size; true" "$@" }
check "--agent ops-talk: a talk tab, not a coordinator" same "$(talkp --disable-builtin-mcps --allow-all --agent ops-talk)" "talk plain"
check "--agent=ops-talk: a talk tab" same "$(talkp --allow-all --agent=ops-talk)" "talk plain"
check "a coordinator, another agent, or ops-talk only after -i: no talk tab" \
  same "$(talkp --agent ops-coordinator) / $(talkp --agent ops-talkx) / $(talkp -i 'Read --agent ops-talk')" \
  "plain coordinator / plain plain / plain plain"
check "VA_IS_TALK=1 overrides the check" same "$(VA_IS_TALK=1 hook talkprobe.sh agentStop agentStop-size)" "talk plain"
rm -f $H/talkprobe.sh
# A coordinator hook goes on in a tab that isn't voice's; a subagent's exits there with no log line.
rm -f $MARK; : > $RUN/hooks.log
check "a tab that isn't voice's: a coordinator hook goes on" same "$(hook probe.sh agentStop agentStop-size)" "460005 plain"
check "... a subagent's exits silently" same "[$(hook probe.sh agentStop agentStop-subagent)] [$(<$RUN/hooks.log)]" "[] []"
rm -f $H/probe.sh

# The notice (step 3), on userPromptTransformed, from the session's events.jsonl in VA_COPILOT_STATE.
sid=$(jq -r .sessionId $T/fx/userPromptTransformed.json)
EV=$T/copilot-state/$sid/events.jsonl TOLD=$RUN/tmp/supa-test/context-told
mkdir -p ${EV:h}
NOTICE="This session's context is past 250 thousand tokens. Say so once, in a few words, in the spoken block of your next reply that has one."
TRANSFORMED=$(jq -r .transformedPrompt $T/fx/userPromptTransformed.json)
VOICE="$ONE_QUESTION${VOCABULARY:+ $VOCABULARY}"
appended() { print -r -- "$1" | jq -r '.modifiedTransformedPrompt // empty' }
transformed() { appended "$(env "$@" $T/hook prompt.sh userPromptTransformed)" }
print -rn -- "$prompt_text" > $MARK; : > $RUN/hooks.log
print -rl -- "$(rec 200000)" "$(rec 300000)" "$(rec 900000 sub-1)" > $EV
check "a coordinator's voice prompt past the mark: the voice context, then the notice" \
  same "$(transformed VA_IS_COORDINATOR=1)" "$TRANSFORMED"$'\n\n'"$VOICE $NOTICE"
check "... context-told holds the mark" same "$(<$TOLD)" 250000
check "... logged with the size" same "$(jq -s 'map(select(.event == "userPromptTransformed" and
  .note == "context appended" and .context_notice == "300005")) | length' $RUN/hooks.log)" 1
check "the next prompt: the voice context alone" same "$(transformed VA_IS_COORDINATOR=1)" "$TRANSFORMED"$'\n\n'"$VOICE"
print -rl -- "$(rec 100000)" > $EV
check "below the mark (after a /clear): no notice, and context-told gone" \
  same "$(transformed VA_IS_COORDINATOR=1) $(test -e $TOLD && print told)" "$TRANSFORMED"$'\n\n'"$VOICE "
print -rl -- "$(rec 310000)" > $EV
check "past it again: told again" same "$(transformed VA_IS_COORDINATOR=1)" "$TRANSFORMED"$'\n\n'"$VOICE $NOTICE"
rm -f $TOLD $MARK
check "a tab that isn't voice's: the notice alone" same "$(transformed VA_IS_COORDINATOR=1)" "$TRANSFORMED"$'\n\n'"$NOTICE"
check "... logged as the coordinator notice, and the mark not written" \
  same "$(jq -sr 'map(select(.note == "coordinator notice")) | last | .context_notice' $RUN/hooks.log) $(test -e $MARK && print mark)" "310005 "
rm -f $TOLD; print -rn -- "$prompt_text" > $MARK
local_config VA_COPILOT_CONTEXT=session
check "VA_COPILOT_CONTEXT=session, a voice tab: the notice alone" same "$(transformed VA_IS_COORDINATOR=1)" "$TRANSFORMED"$'\n\n'"$NOTICE"
local_config
rm -f $TOLD
check "a plain voice tab past the mark: the voice context alone, no context-told" \
  same "$(transformed VA_IS_COORDINATOR=0) $(test -e $TOLD && print told)" "$TRANSFORMED"$'\n\n'"$VOICE "
rm -f $MARK
check "a plain tab that isn't voice's: nothing" same "[$($T/hook prompt.sh userPromptTransformed)] $(test -e $TOLD && print told)" "[] "
print -rn -- "$prompt_text" > $MARK
check "a subagent's prompt in a coordinator's tab: nothing" \
  same "[$(VA_IS_COORDINATOR=1 $T/hook prompt.sh userPromptTransformed userPromptTransformed-subagent)] $(test -e $TOLD && print told)" "[] "
rm -f $MARK
check "... nor in a tab that isn't voice's" \
  same "[$(VA_IS_COORDINATOR=1 $T/hook prompt.sh userPromptTransformed userPromptTransformed-subagent)] $(test -e $TOLD && print told)" "[] "
print -rn -- "$prompt_text" > $MARK
check "userPromptSubmitted: no output and no context-told, in a voice tab or not" \
  same "[$(VA_IS_COORDINATOR=1 $T/hook prompt.sh userPromptSubmitted)] [$(rm -f $MARK; VA_IS_COORDINATOR=1 $T/hook prompt.sh userPromptSubmitted)] $(test -e $TOLD && print told)" "[] [] "
# handoff.sh's reason, as Copilot hands it over: both prompt hooks with prompt the reason (step 1).
REASON=$(VA_AGENT=copilot zsh -fc "source $M/config.sh; print -rn -- \$VA_COORDINATOR_HANDOFF_AT")
REASON="This session's context is past $(( REASON / 1000 )) thousand tokens. Hand off now, at this safe point."
jq -c --arg r "$REASON" '.prompt = $r' $T/fx/userPromptSubmitted.json > $T/fx/userPromptSubmitted-reason.json
jq -c --arg r "$REASON" '.prompt = $r | .transformedPrompt = "<current_datetime>x</current_datetime>\n\n" + $r' \
  $T/fx/userPromptTransformed.json > $T/fx/userPromptTransformed-reason.json
print -rn -- "$prompt_text" > $MARK
out=$(hook prompt.sh userPromptSubmitted userPromptSubmitted-reason)
check "the reason on userPromptSubmitted: the voice mark kept as it was, no output" same "[$out] $(<$MARK)" "[] $prompt_text"
check "... logged as prompt handoff" logged '"prompt":"handoff","note":"mark kept"'
check "... on userPromptTransformed: no notice past the mark" \
  same "[$(VA_IS_COORDINATOR=1 $T/hook prompt.sh userPromptTransformed userPromptTransformed-reason)] $(test -e $TOLD && print told)" "[] "
check "... and a typed prompt quoting it further in still removes the mark" eval '
  jq -c --arg r "Note: $REASON" ".prompt = \$r" $T/fx/userPromptSubmitted.json > $T/fx/userPromptSubmitted-quote.json
  $T/hook prompt.sh userPromptSubmitted userPromptSubmitted-quote > /dev/null; test ! -e $MARK'
rm -f $EV $TOLD

# The fold note (specs/reply-folding.md, step 1): a coordinator's or talk tab's voice prompt, with an
# unheard waiting reply, gets it on userPromptTransformed, in either VA_COPILOT_CONTEXT mode; a plain
# tab, the handoff reason and a tab that isn't voice's get none.
FOLDW=$RUN/waiting/supa-test/1700000100.2.txt
FOLDNOTE="The user didn't hear your last spoken block in this tab in full before this prompt came. It said: \"Fixed the hooks; one question waits.\" In this reply's spoken block, carry forward briefly whatever from it still matters, within the block's usual length, and leave out what this reply replaces."
rm -rf $RUN/waiting/supa-test; mkdir -p ${FOLDW:h}; : > $RUN/hooks.log
print -rn -- "$prompt_text" > $MARK
check "a coordinator's voice prompt, nothing waiting: no fold note" same "$(transformed VA_IS_COORDINATOR=1)" "$TRANSFORMED"$'\n\n'"$VOICE"
print -r -- "Fixed the hooks; one question waits." > $FOLDW
check "with a reply waiting: the voice context, then the fold note" \
  same "$(transformed VA_IS_COORDINATOR=1)" "$TRANSFORMED"$'\n\n'"$VOICE $FOLDNOTE"
check "... logged as fold, on the context line" same "$(jq -sr 'map(select(.event == "userPromptTransformed")) | last | "\(.note) \(.fold)"' $RUN/hooks.log)" "context appended 36"
check "... and the waiting file stays" test -f $FOLDW
check "a talk tab: the talk wording" eval '[[ $(transformed VA_IS_COORDINATOR=0 VA_IS_TALK=1) == *" The user didn'"'"'t hear your last spoken reply in this tab in full"*"In the spoken part of this reply"* ]]'
check "a plain tab: no fold note (its Stop folds)" same "$(transformed VA_IS_COORDINATOR=0)" "$TRANSFORMED"$'\n\n'"$VOICE"
local_config VA_COPILOT_CONTEXT=session
check "VA_COPILOT_CONTEXT=session: the fold note alone" same "$(transformed VA_IS_COORDINATOR=1)" "$TRANSFORMED"$'\n\n'"$FOLDNOTE"
check "... logged as fold appended" same "$(jq -sr 'map(select(.event == "userPromptTransformed")) | last | "\(.note) \(.fold)"' $RUN/hooks.log)" "fold appended 36"
local_config
check "the handoff reason: nothing" same "[$(VA_IS_COORDINATOR=1 $T/hook prompt.sh userPromptTransformed userPromptTransformed-reason)]" "[]"
rm -f $MARK
check "a coordinator tab that isn't voice's: nothing" same "[$(VA_IS_COORDINATOR=1 $T/hook prompt.sh userPromptTransformed)]" "[]"
rm -rf $RUN/waiting/supa-test

# The handoff (step 4): handoff.sh agentStop, on step 1's payloads and made-up events files.
handoff() { local fx=$1; shift; env "$@" $T/hook handoff.sh agentStop agentStop-$fx }
blocks() {  # blocks <output>: a block whose reason opens as handoff_reason matches and names ops-handoff
  print -r -- "$1" | jq -e '.decision == "block" and (.reason | test("^This session.s context is past 450 thousand tokens\\. Hand off now"))
    and (.reason | contains("run the ops-handoff skill through the skill tool, with no task")) and (.reason | contains("**Quiet:**"))' > /dev/null
}
skill() { jq -nc --arg t $1 --arg a "${2-}" '{type: "skill.invoked", data: {name: "ops-handoff", trigger: $t, source: "user"}}
  | if $a != "" then .agentId = $a else . end' }
print -rn -- "$prompt_text" > $MARK; : > $RUN/hooks.log
cp $here/fixtures/copilot/events-coordinator-context.jsonl $T/fx/
jq -c --arg t $T/fx/events-coordinator-context.jsonl '.transcriptPath = $t' $T/fx/agentStop-blocked.json > $T/fx/agentStop-probe.json
out=$(handoff probe VA_IS_COORDINATOR=1)
check "a coordinator's turn past the mark (step 1's events): blocked" blocks "$out"
W1="while a worker session of yours is still busy (list_sessions shows it busy, with this session as its parentSessionId), don't hand off yet"
W2="end this reply with a **Quiet:** paragraph saying you'll hand off once your workers report. A worker it shows idle with no answer from it has stopped without reporting: close it, and report that, rather than wait for it."
check "... and its reason waits for live workers (specs/copilot-session-tools.md, step 6)" eval '
  print -r -- "$out" | jq -e --arg a "$W1" --arg b "$W2" ".reason | contains(\$a) and contains(\$b)" > /dev/null'
check "... logged as handoff block with the size (the file's last main record)" logged '"handoff":"block","context":"455055"'
check "... and its reason is the prompt hooks' handoff reason" eval '
  jq -c --arg r "$(print -r -- "$out" | jq -r .reason)" ".prompt = \$r" $T/fx/userPromptSubmitted.json > $T/fx/userPromptSubmitted-real.json
  $T/hook prompt.sh userPromptSubmitted userPromptSubmitted-real > /dev/null
  [[ -f $MARK ]] && grep -q "\"prompt\":\"handoff\"" $RUN/hooks.log'
check "... and ops-orchestrator's spoken.jq skips it" same "$(print -rl -- "$(jq -nc '{type: "user.message", data: {content: "Typed."}}')" \
  "$(jq -nc --arg c "$(print -r -- "$out" | jq -r .reason)" '{type: "user.message", data: {content: $c, delivery: "queued"}}')" \
  | jq -Rrn -f $mac/agent-home/copilot/skills/ops-orchestrator/spoken.jq)" "Prompt: Typed."
jq -c --arg t $T/fx/events-coordinator-context.jsonl '.transcriptPath = $t' $T/fx/agentStop-continuation.json > $T/fx/agentStop-cont.json
check "the continuation's stop (stop_hook_active true): nothing" same "[$(handoff cont VA_IS_COORDINATOR=1)]" "[]"
stopfx under "$(rec 300000)"
check "under the mark: nothing" same "[$(handoff under VA_IS_COORDINATOR=1)]" "[]"
stopfx typed "$(rec 460000)" "$(skill user-invoked)" "$(rec 470000)"
stopfx ran "$(rec 460000)" "$(skill agent-invoked)" "$(rec 470000)"
check "after a main-agent ops-handoff past the mark, typed or agent-run: nothing" \
  same "[$(handoff typed VA_IS_COORDINATOR=1)] [$(handoff ran VA_IS_COORDINATOR=1)]" "[] []"
# A repeat run: Copilot 1.0.112 writes skill.invoked_ref for a skill already run inline in the session.
stopfx repeat "$(rec 100000)" "$(skill user-invoked)" "$(rec 460000)" \
  "$(skill agent-invoked | jq -c '.type = "skill.invoked_ref"')" "$(rec 470000)"
check "an inline ops-handoff before the mark, then its skill.invoked_ref past it: nothing" same "[$(handoff repeat VA_IS_COORDINATOR=1)]" "[]"
stopfx subref "$(rec 460000)" "$(skill agent-invoked sub-1 | jq -c '.type = "skill.invoked_ref"')" "$(rec 470000)"
check "... but a subagent's skill.invoked_ref still blocks" blocks "$(handoff subref VA_IS_COORDINATOR=1)"
stopfx before "$(rec 100000)" "$(skill user-invoked)" "$(rec 460000)"
stopfx subrun "$(rec 460000)" "$(skill agent-invoked sub-1)" "$(rec 470000)"
stopfx toolresult "$(rec 460000)" '{"type":"tool.execution_complete","data":{"result":{"content":"run the ops-handoff skill"}}}' \
  '{"type":"user.message","data":{"content":"What does ops-handoff do?"}}' "$(rec 470000)"
check "an ops-handoff before the mark, a subagent's, or the name in a tool result or a prompt: still blocked" \
  eval 'blocks "$(handoff before VA_IS_COORDINATOR=1)" && blocks "$(handoff subrun VA_IS_COORDINATOR=1)" && blocks "$(handoff toolresult VA_IS_COORDINATOR=1)"'
check "a plain tab past the mark: nothing" same "[$(handoff probe VA_IS_COORDINATOR=0)]" "[]"
rm -f $MARK
check "a coordinator's tab that isn't voice's: blocked" blocks "$(handoff probe VA_IS_COORDINATOR=1)"
check "... and no mark written" test ! -e $MARK
print -rn -- "$prompt_text" > $MARK
jq -c --arg t $T/fx/events-coordinator-context.jsonl '.transcriptPath = $t' $T/fx/agentStop-subagent.json > $T/fx/agentStop-substop.json
check "a subagent's agentStop: nothing" same "[$(handoff substop VA_IS_COORDINATOR=1)]" "[]"
jq -c --arg t $T/fx/missing.jsonl '.transcriptPath = $t' $T/fx/agentStop-blocked.json > $T/fx/agentStop-missing.json
: > $RUN/hooks.log
check "a missing events file: nothing, and no check failed" \
  same "[$(handoff missing VA_IS_COORDINATOR=1)] [$(<$RUN/hooks.log)]" "[] []"
# The check fails open: a jq that fails on the whole-file read (and only there) blocks nothing.
mkdir -p $T/jqfail
print -r -- '#!/bin/zsh -f
[[ " $* " == *" -Rrn --argjson at "* ]] && exit 5   # the handoff reads only, not the status file write
exec '$(whence -p jq)' "$@"' > $T/jqfail/jq
chmod +x $T/jqfail/jq
check "the check failing: nothing" same "[$(handoff subrun VA_IS_COORDINATOR=1 PATH=$T/jqfail:$PATH)]" "[]"
check "... logged as check failed with the size" logged '"handoff":"check failed","context":"470005"'
check "... and blocked with the check working" blocks "$(handoff subrun VA_IS_COORDINATOR=1)"
print -r -- "VA_SUMMARY_MODEL=" > $M/config.local.sh   # VA_AGENT unset: config.sh's default
check "VA_AGENT unset: nothing" same "[$(handoff probe VA_IS_COORDINATOR=1)]" "[]"
local_config
# The real process check: blocked under coo's command line; a plain tab's run past the mark is quick.
under_coo() { env -u VA_IS_COORDINATOR $T/fake/copilot -fc "$T/hook handoff.sh agentStop agentStop-probe; true" "$@" }
check "under copilot --agent ops-coordinator: blocked" blocks "$(under_coo --disable-builtin-mcps --allow-all --agent ops-coordinator)"
t0=$EPOCHREALTIME
out=$(under_coo --allow-all)
took=$(( EPOCHREALTIME - t0 ))
check "under a plain copilot: nothing" same "[$out]" "[]"
check "... in $(printf '%.2f' $took) s, under 0.3 s" eval '(( took < 0.3 ))'
for f in $RUN/copilot-sessions/*.json(N); do [[ $f == $mine ]] || rm -f $f; done
# va-hooks: agentStop runs stop.sh, then handoff.sh, each with 10 s.
check "va-hooks copilot: two agentStop commands, stop.sh then handoff.sh, 10 s each" \
  same "$($M/bin/va-hooks copilot | jq -c '[.hooks.agentStop[] | [(.bash | sub("^.*/hooks/"; "")), .timeoutSec]]')" \
  '[["stop.sh'"'"' agentStop || true",10],["handoff.sh'"'"' agentStop || true",10]]'
# The reply bound: the reason's user.message, written before the detached stop.sh reads the file,
# leaves the blocked turn's reply standing; the continuation's ends at its own agentStop.
check "copilot-reply.jq: the blocked turn's reply, with the reason's user.message after its agentStop" \
  same "$(head -n 17 $T/fx/events-coordinator-context.jsonl | jq -Rrn -f $H/copilot-reply.jq)" "OK"
check "... the continuation's reply once its own agentStop is there" \
  same "$(jq -Rrn -f $H/copilot-reply.jq < $T/fx/events-coordinator-context.jsonl)" "again"
check "... the whole file with no agentStop hook.start" \
  same "$(grep -v '"hook\.' $T/fx/events-coordinator-context.jsonl | head -n 6 | jq -Rrn -f $H/copilot-reply.jq)" "OK"
# The exception: the blocked turn asked something, so its reply is a question, spoken or kept for
# the tab as that question, not "Finished." (which an emptied reply would give).
question=$'Waiting on you.\n\n**Spoken:** Should I land the branch now?'
head -n 17 $T/fx/events-coordinator-context.jsonl | jq -c --arg q "$question" \
  'if .type == "assistant.message" and .data.content == "OK" then .data.content = $q else . end' > $T/fx/events-question.jsonl
jq -c --arg t $T/fx/events-question.jsonl '.transcriptPath = $t' $T/fx/agentStop-blocked.json > $T/fx/agentStop-question.json
rm -f $T/spoken.txt
# A coordinator's turn, as only a coordinator's stop is blocked: so no "Context is past" line after
# it (stop.sh's coordinator skip), and the summary's input is the turn's prompt with the reply
# (copilot-turn.jq, specs/archive/copilot-voice-parity.md, step 4).
VA_IS_COORDINATOR=1 hook stop.sh agentStop agentStop-question > /dev/null
check "the blocked turn's question is spoken, not Finished." wait_for 10 grep -sqxF "summary|Should I land the branch now?" $T/spoken.txt
check "... from that turn's prompt and reply" same "$(<$RUN/tmp/supa-test/reply.txt)" "Prompt: Reply OK."$'\n'"Reply: $question"
rm -f $T/spoken.txt
# Back as the parts below expect: the voice mark, and no stand-in's status file.
print -rn -- "$prompt_text" > $MARK
for f in $RUN/copilot-sessions/*.json(N); do [[ $f == $mine ]] || rm -f $f; done

print "Child sessions (create_session's; hooks/child.sh; specs/copilot-session-tools.md, step 3)"
# The children's own folders, marked as Copilot marks them (probes, 2026-11-20).
for id in $CHILD_IDS; do
  mkdir -p $T/copilot-state/$id
  print -rl -- "id: $id" 'created_at: 2026-11-20T14:39:07.759Z' \
    'created_by_session_id: 7e4e4cc4-f0b2-44a7-b68e-78ec4e435644' > $T/copilot-state/$id/workspace.yaml
done
# Each of a child's hooks: script:event:fixture. The coordinator case's agentStop has a transcript
# past the handoff mark (as "Coordinator context" above), so a child taken for the coordinator would
# be blocked there.
children=(session-start.sh:sessionStart:child-sessionStart prompt.sh:userPromptSubmitted:child-userPromptSubmitted
  pretool.sh:preToolUse:child-preToolUse-bash permission.sh:permissionRequest:child-permissionRequest-bash
  status.sh:postToolUse:child-postToolUse-bash stop.sh:agentStop:child-agentStop handoff.sh:agentStop:child-agentStop
  session-end.sh:sessionEnd:child-sessionEnd)
jq -c --arg t $T/fx/events-coordinator-context.jsonl '.transcriptPath = $t' $T/fx/child-agentStop.json > $T/fx/child-agentStop-past.json
coord_children=(${children:s/child-agentStop/child-agentStop-past})
# The tab's state a child must leave alone: its status file ($mine, this test's pid's, since the hooks
# run from this shell: run_children isn't called in a subshell, which would be their copilot), the
# mark, waiting and pending files, speech, tones (the stub afplay's record) and the listener's start
# (the stub va-start's record).
tabstate() { print -r -- "$(cat $mine 2>/dev/null)|$(cat $MARK 2>/dev/null)|$(ls $RUN/waiting/supa-test $RUN/pending/supa-test 2>/dev/null)|$(cat $T/spoken.txt 2>/dev/null)|$(cat $T/afplay.ran 2>/dev/null)|$(test -e $T/va-start.ran && print started)" }
childlines() { grep -c '"note":"child session hook"' $RUN/hooks.log 2>/dev/null }
failedlines() { grep -c '"note":"child check failed"' $RUN/hooks.log 2>/dev/null }
# Status files naming a child: none, whichever copilot a hook took for the tab's.
childstatus() {   # one -e per id; no files, no grep (it would read stdin)
  local files=($RUN/copilot-sessions/*.json(N))
  (( $#files )) || { print 0; return }
  grep -l ${CHILD_IDS/#/-e} $files | wc -l | tr -d ' '
}
# childstatus itself catches a status file naming either child, and nothing else.
for id in $CHILD_IDS; do
  print -r -- "{\"pid\":999998,\"sessionId\":\"$id\"}" > $RUN/copilot-sessions/999998.json
  check "childstatus sees a status file naming $id" same "$(childstatus)" 1
done
rm -f $RUN/copilot-sessions/999998.json
check "... and none with the tab's own" same "$(childstatus)" 0
run_children() {  # run_children <list> [VAR=value...]: each hook in the named list once, with a 10 s cap, its output to $T/children.out
  local c pid list=$1; shift
  : > $T/children.out
  for c in ${(P)list}; do
    env "$@" $T/hook ${c%%:*} ${${c#*:}%%:*} ${c##*:} >> $T/children.out 2>&1 &
    pid=$!
    wait_for 10 eval '! kill -0 $pid 2>/dev/null' || { kill $pid 2>/dev/null; print -r -- "$c hung" >> $T/children.out }
  done
  sleep 1   # anything a hook detached would have written by now
}
rm -f $T/va-start.ran $T/spoken.txt
before=$(tabstate) lines0=$(childlines) failed0=$(failedlines)
run_children children; out=$(<$T/children.out)
check "in a voice tab, a child's hooks print nothing" same "[$out]" "[]"
check "... and leave the tab's status, mark, waiting and pending files, speech and tones, and start no listener" \
  same "$(tabstate)" "$before"
check "... and no status file names a child" same "$(childstatus)" 0
check "... with one child session hook line each, naming the child (5 of the 8 fixtures are a08d48a0's)" \
  same "$(( $(childlines) - lines0 )) $(grep -c '"child":"a08d48a0-619c-4a9e-a23e-a52b9b1d54e9"' $RUN/hooks.log)" "8 5"
check "... and no child check failed line" same $(( $(failedlines) - failed0 )) 0
saved=$(<$MARK); rm -f $MARK
before=$(tabstate) lines0=$(childlines)
run_children coord_children VA_IS_COORDINATOR=1; out=$(<$T/children.out)
check "in a coordinator's tab that isn't voice's, past the handoff mark: nothing printed (no handoff block)" same "[$out]" "[]"
check "... the tab's state unchanged, no mark written, no status file naming a child" same "$(tabstate) $(childstatus)" "$before 0"
check "... and nothing logged" same $(( $(childlines) - lines0 )) 0
print -rn -- "$saved" > $MARK
before=$(tabstate) lines0=$(childlines)
: > $RUN/voice-on; run_children children; out=$(<$T/children.out); rm -f $RUN/voice-on
check "with the voice switch on: still nothing" same "[$out] $(tabstate) $(childstatus)" "[] $before 0"
check "... logged as a voice tab" same $(( $(childlines) - lines0 )) 8
# The tab's own session after /new: a new folder with no mark, which behaves as any main session.
rm -f $T/va-start.ran; failed0=$(failedlines)
out=$(hook session-start.sh sessionStart new-sessionStart)
check "a fresh session after /new: sessionStart starts the listener and marks the tab idle under it" \
  same "[$out] $(test -e $T/va-start.ran && print started) $(jq -r '[.status, .sessionId] | join(" ")' $mine)" \
  "[] started idle 5b6e3427-8349-4fda-8eb9-62b1439c3955"
hook prompt.sh userPromptSubmitted new-userPromptSubmitted > /dev/null
check "... and its typed prompt removes the mark, as any typed prompt" test ! -f $MARK
check "... with no child check failed line" same $(( $(failedlines) - failed0 )) 0
# Peer messages (decision 6): another session's, and a child's answer at its parent.
for fx from in userPromptSubmitted-peer 7e4e4cc4-f0b2-44a7-b68e-78ec4e435644 userPromptSubmitted-child-answer a08d48a0-619c-4a9e-a23e-a52b9b1d54e9; do
  print -rn -- "$prompt_text" > $MARK; : > $RUN/hooks.log
  out=$(hook prompt.sh userPromptSubmitted $fx)
  check "a peer message ($fx): no output, the mark kept as it was" same "[$out] $(<$MARK)" "[] $prompt_text"
  check "... logged as a message, with its sender" \
    same "$(jq -r 'select(.prompt == "message") | "\(.note) \(.from)"' $RUN/hooks.log)" "mark kept $from"
done
# The child check failing (decision 7): no folder for the session, so it goes on as today.
jq -c '.sessionId = "0f0f0f0f-0000-4000-8000-000000000000"' $T/fx/userPromptSubmitted.json > $T/fx/userPromptSubmitted-unknown.json
print -rn -- "$prompt_text" > $MARK; : > $RUN/hooks.log
hook prompt.sh userPromptSubmitted userPromptSubmitted-unknown > /dev/null
check "an unreadable child check: logged child check failed" same "$(failedlines)" 1
check "... and the run is the tab's own: the matching mark kept, logged as voice's" \
  eval '[[ -f $MARK ]] && grep -q "\"prompt\":\"voice\"" $RUN/hooks.log'
# A path that leads to a child's folder: read as it is, it would silence the tab's own prompt.
jq -c --arg id "../copilot-state/$CHILD_IDS[1]" '.sessionId = $id' $T/fx/userPromptSubmitted.json > $T/fx/userPromptSubmitted-badid.json
print -rn -- "$prompt_text" > $MARK; : > $RUN/hooks.log; hook prompt.sh userPromptSubmitted userPromptSubmitted-badid > /dev/null
check "a session id that can't be a folder name (a path to a child's): unknown, not read, the tab's own" \
  same "$(failedlines) $(grep -c '"note":"child session hook"' $RUN/hooks.log) $(grep -c '"prompt":"voice"' $RUN/hooks.log)" "1 0 1"
# Only a session id marks a child (review d): a null or empty value is a main session's, anything else
# is unknown. a08d48a0's folder stands in, with its peer-message prompt.
cfold=$T/copilot-state/$CHILD_IDS[1]
for value want in null main '~' main "''" main x unknown '7e4e4cc4 then text' unknown; do
  print -rl -- "id: $CHILD_IDS[1]" "created_by_session_id: $value" > $cfold/workspace.yaml
  print -rn -- "$prompt_text" > $MARK; : > $RUN/hooks.log
  hook prompt.sh userPromptSubmitted child-userPromptSubmitted > /dev/null
  got=$(grep -c '"note":"child session hook"' $RUN/hooks.log)/$(failedlines)/$(grep -c '"prompt":"message"' $RUN/hooks.log)
  case $want in main) exp=0/0/1 ;; unknown) exp=0/1/1 ;; esac
  check "created_by_session_id $value: $want (child line/failed line/handled as the tab's own)" same "$got" "$exp"
done
print -rl -- "id: $CHILD_IDS[1]" 'created_by_session_id: 7e4e4cc4-f0b2-44a7-b68e-78ec4e435644' > $cfold/workspace.yaml
# The sender logged as its id's letters, digits and hyphens alone (review e), even with no space after it.
jq -c '.prompt = "<peer_message>\nFrom Copilot session 7e4e4cc4-f0b2-44a7-b68e-78ec4e435644:private words here\n> text\n</peer_message>"' \
  $T/fx/userPromptSubmitted-peer.json > $T/fx/userPromptSubmitted-peer-nospace.json
: > $RUN/hooks.log
hook prompt.sh userPromptSubmitted userPromptSubmitted-peer-nospace > /dev/null
check "a sender id with no space after it: only the id is logged" \
  same "$(jq -r 'select(.prompt == "message") | .from' $RUN/hooks.log) $(grep -c 'private' $RUN/hooks.log)" "7e4e4cc4-f0b2-44a7-b68e-78ec4e435644 0"
# A subagent's hooks take the subagent path as before, with no child check.
: > $RUN/hooks.log
hook pretool.sh preToolUse preToolUse-subagent-view > /dev/null
check "a subagent's hook: logged as before, no child check failed line" \
  same "$(grep -c '"note":"subagent hook"' $RUN/hooks.log) $(failedlines)" "1 0"
hook pretool.sh preToolUse preToolUse-bash > /dev/null   # the saved tool the later requests name
print -rn -- "$prompt_text" > $MARK
rm -rf $T/copilot-state/${^CHILD_IDS}

print "sessionEnd"
mkdir -p $RUN/waiting/supa-test && : > $RUN/waiting/supa-test/1.txt
out=$(hook session-end.sh sessionEnd)
check "sessionEnd: idle, no output, at once" same "$(state) [$out]" "idle []"
check "copilot still running 2 s later (/clear): mark and status kept" wait_for 5 logged "copilot still running: voice mark kept"
check "... the mark is there" test -f $MARK -a -f $mine -a -d $RUN/waiting/supa-test
$T/fake/copilot -fc "zsh -f $H/session-end.sh sessionEnd < $T/fx/sessionEnd.json; true"
check "copilot gone 2 s later (exit): the mark is removed" wait_for 5 test ! -f $MARK
wait_for 2 test ! -d $RUN/waiting/supa-test   # removed just after the mark (session-end.sh)
files=($RUN/copilot-sessions/*.json(N:t))
check "... with its saved summaries and its own status file" \
  same "$(test -d $RUN/waiting/supa-test && print waiting kept) ${files[*]}" " $$.json"

check "nothing called afplay or claude" test ! -f $T/afplay.ran -a ! -f $T/claude.ran

# Permission requests wait per tab (decision 10): the hook never denies one, each is answered on its
# own, and with no answer it steps aside (no output) so the agent's own dialog takes over. Run with
# each agent's payload. ask <name> <tab> [VAR=value...]: a request in that tab, in the background,
# its output in $T/<name>.out and its pid in asked[<name>].
typeset -A asked
per_tab() {
  local agent=$1 allow deny oldest answered left took t0
  if [[ $agent == copilot ]]; then
    local_config
    allow='{"behavior":"allow"}' deny='{"behavior":"deny","message":"Denied by voice."}'
  else
    print -r -- "VA_AGENT=claude" > $M/config.local.sh
    allow='{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}'
    deny='{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"deny","message":"Denied by voice."}}}'
  fi
  ask() {
    local name=$1 tab=$2; shift 2
    if [[ $agent == copilot ]]; then
      env ZMX_SESSION=$tab "$@" $T/hook permission.sh permissionRequest permissionRequest-bash > $T/$name.out &
    else
      env ZMX_SESSION=$tab "$@" zsh -f $H/permission.sh < $T/fx/claude-permission.json > $T/$name.out &
    fi
    local pid=$!   # not asked[$name]=$!, which zsh stores as the text "$!"
    asked[$name]=$pid
  }
  running() { kill -0 $asked[$1] 2>/dev/null }
  out() { print -r -- "$(<$T/$1.out)" }
  print "Requests wait per tab ($agent's payload)"
  rm -rf $RUN/pending $T/afplay.ran
  : > $RUN/hooks.log
  : > $MARK; : > $RUN/voice/supa-other

  ask one supa-test; ask two supa-test
  wait_for 5 has_count supa-test 2; sleep 0.5
  check "two requests at once in one tab: both wait" eval 'has_count supa-test 2 && running one && running two'
  check "... and neither is denied" same "$(out one)$(out two)" ""
  ask three supa-other
  wait_for 5 has_count supa-other 1
  check "two tabs: each has its own request waiting" eval 'has_count supa-other 1 && has_count supa-test 2'
  check "a request in a tab in the background plays the waiting tone" wait_for 5 test -f $T/afplay.ran
  decide $(reqs supa-other) deny
  wait $asked[three]
  check "an answer goes only to its own request: X in the other tab denies it" same "$(out three)" "$deny"
  check "... and both in this tab still wait" eval 'running one && running two'
  oldest=$(reqs supa-test | head -1)
  answered=one left=two
  [[ $(jq -r .pid $oldest) == $asked[two] ]] && answered=two left=one
  decide $oldest allow
  wait $asked[$answered]
  check "R on this tab's oldest request: allow" same "$(out $answered)" "$allow"
  check "... and the newer one still waits" running $left
  decide $(reqs supa-test) allow
  wait $asked[$left]
  check "... then B on it: allow" same "$(out $left)" "$allow"
  check "every answered request's files are gone" same "$(print $RUN/pending/*/*(N))" ""

  ask four supa-test
  wait_for 5 has_count supa-test 1
  t0=$EPOCHREALTIME
  zsh -f $M/bin/va-voice off > /dev/null
  wait $asked[four]
  took=$(( EPOCHREALTIME - t0 ))
  check "voice off: the waiting hook prints nothing and exits" same "[$(out four)]" "[]"
  check "... at once" [ $(( took < 2 )) = 1 ]
  check "... and logs why" logged '"why":"no longer a voice tab"'
  check "... and its files are gone" same "$(print $RUN/pending/*/*(N))" ""

  : > $MARK
  t0=$EPOCHREALTIME
  ask five supa-test VA_PERMISSION_WAIT_S=2
  wait $asked[five]
  took=$(( EPOCHREALTIME - t0 ))
  check "no answer by the time limit (VA_PERMISSION_WAIT_S, 2 s here): no output" same "[$(out five)]" "[]"
  check "... after about 2 s" [ $(( took >= 1.9 && took < 4 )) = 1 ]
  check "... and logs why" logged '"why":"time limit"'
  check "the time limit is 3540 s by default" grep -q 'VA_PERMISSION_WAIT_S:=3540' $H/permission.sh

  ask six supa-test
  wait_for 5 has_count supa-test 1
  f=$(reqs supa-test)
  kill -TERM $asked[six]
  wait $asked[six]
  check "ended by SIGTERM (Esc, a reject, the timeout): its files are gone" eval '[[ ! -e $f ]]'

  # A leftover whose pid runs again (here this test's own) but is over 3600 s old is stale: the
  # next request in the tab removes it, and va-send doesn't count it.
  mkdir -p $RUN/pending/supa-test
  jq -nc --argjson pid $$ --argjson at $(( EPOCHSECONDS - 4000 )) \
    '{nonce: "OLD", session: "supa-test", text: "old", at: $at, pid: $pid, spoken: true}' > $RUN/pending/supa-test/OLD.json
  print -r -- "Some text." > $T/send.txt
  zsh -f $M/bin/va-send supa-test $T/send.txt; local rc=$?
  check "va-send: an old leftover isn't a waiting request" same $rc 0
  ask seven supa-test
  wait_for 5 test ! -e $RUN/pending/supa-test/OLD.json
  check "... and the next request removes it" test ! -e $RUN/pending/supa-test/OLD.json
  # Its own file is written a moment after the leftover's removal (permission.sh): wait for it, or
  # under load va-send looks in between.
  wait_for 5 has_count supa-test 1
  zsh -f $M/bin/va-send supa-test $T/send.txt; rc=$?
  check "va-send: a live request is waiting (exit 3)" same $rc 3
  decide $(reqs supa-test) allow; wait $asked[seven]

  # A subagent's request (agent_id in Claude's input) names the tab as any request does, on both
  # agents (specs/archive/copilot-voice-parity.md, decision E); Copilot's own subagent case is above.
  if [[ $agent == claude ]]; then
    jq -c '. + {agent_id: "a1b2c3"}' $T/fx/claude-permission.json > $T/fx/claude-permission-agent.json
    env ZMX_SESSION=supa-test zsh -f $H/permission.sh < $T/fx/claude-permission-agent.json > $T/nine.out &
  else
    jq -c '. + {agent_id: "a1b2c3"}' $T/fx/permissionRequest-bash.json > $T/fx/permissionRequest-agent.json
    $T/hook permission.sh permissionRequest permissionRequest-agent > $T/nine.out &
  fi
  local pid=$!
  wait_for 5 has_count supa-test 1
  local what="Create the test file"
  [[ $agent == copilot ]] && what="Create requested temporary file"
  check "a request with an agent_id field: the folder, as any request (decision E)" \
    same "$(jq -r .text $(reqs supa-test))" "voice-actions requests approval for: $what. Hold B to allow, X to deny."
  decide $(reqs supa-test) allow; wait $pid

  # With a title, the request names the tab by it, as the listener does: Claude Code's last
  # custom-title (from /rename) over its ai-title, Copilot's workspace.yaml name.
  if [[ $agent == claude ]]; then
    { print -r -- '{"type":"ai-title","aiTitle":"Old title"}'
      print -r -- '{"type":"custom-title","customTitle":"Coordinator spec"}'
      print -r -- '{"type":"ai-title","aiTitle":"Newer AI title"}' } > $T/fx/titled.jsonl
    jq -c --arg t $T/fx/titled.jsonl '. + {transcript_path: $t}' $T/fx/claude-permission.json > $T/fx/claude-permission-titled.json
    env ZMX_SESSION=supa-test zsh -f $H/permission.sh < $T/fx/claude-permission-titled.json > $T/ten.out &
  else
    mkdir -p $T/copilot-state/$(jq -r .sessionId $T/fx/permissionRequest-bash.json)
    print -r -- $'summary: x\nname: \'Coordinator spec\'\nuser_named: true' \
      > $T/copilot-state/$(jq -r .sessionId $T/fx/permissionRequest-bash.json)/workspace.yaml
    $T/hook permission.sh permissionRequest permissionRequest-bash > $T/ten.out &
  fi
  pid=$!
  wait_for 5 has_count supa-test 1
  check "a titled session's request names the tab by its title" \
    same "$(jq -r '.text | split(" requests approval for:")[0]' $(reqs supa-test))" "Coordinator spec"
  decide $(reqs supa-test) allow; wait $pid
  rm -rf $T/copilot-state/*(N); standins

  if [[ $agent == claude ]]; then
    # Claude Code's dialog answered from the keyboard: its session file (the hook's parent here, this
    # test) goes from waiting to something else, and the hook steps aside.
    jq -nc --argjson pid $$ '{pid: $pid, status: "busy"}' > $VA_CLAUDE_SESSIONS/$$.json
    ask eight supa-test
    wait_for 5 has_count supa-test 1; sleep 0.6
    check "Claude's session busy, never waiting: the hook still waits" running eight
    # A waiting that began well before this request (another dialog, as for a background agent's
    # request): not this request's dialog, so the watch doesn't arm and its end changes nothing.
    jq -nc --argjson pid $$ --argjson at $(( ${EPOCHREALTIME%.*} * 1000 - 60000 )) \
      '{pid: $pid, status: "waiting", updatedAt: $at}' > $VA_CLAUDE_SESSIONS/$$.json
    sleep 0.6
    jq -nc --argjson pid $$ '{pid: $pid, status: "busy"}' > $VA_CLAUDE_SESSIONS/$$.json
    sleep 0.6
    check "... an older dialog's waiting ending: it still waits" running eight
    jq -nc --argjson pid $$ --argjson at $(( ${EPOCHREALTIME%.*} * 1000 )) \
      '{pid: $pid, status: "waiting", updatedAt: $at}' > $VA_CLAUDE_SESSIONS/$$.json
    sleep 0.6
    check "... waiting: it still waits" running eight
    t0=$EPOCHREALTIME
    jq -nc --argjson pid $$ '{pid: $pid, status: "busy"}' > $VA_CLAUDE_SESSIONS/$$.json
    wait $asked[eight]
    took=$(( EPOCHREALTIME - t0 ))
    check "... then busy (answered on screen): it prints nothing and exits" same "[$(out eight)]" "[]"
    check "... at once" [ $(( took < 2 )) = 1 ]
    check "... and logs why" logged '"why":"answered on screen"'
    check "... and its files are gone" same "$(print $RUN/pending/*/*.json(N))" ""
    rm -f $VA_CLAUDE_SESSIONS/$$.json

    # Claude Code's WebFetch has no description either: said by its site, as Copilot's web_fetch
    # (decision 12); with no host in its URL, by its tool name.
    jq -c '.tool_name = "WebFetch" | .tool_input = {url: "https://www.example.org:8080/docs?q=1", prompt: "Summarize it."}' \
      $T/fx/claude-permission.json > $T/fx/claude-permission-webfetch.json
    jq -c '.tool_input = {url: "", prompt: "Summarize it."}' $T/fx/claude-permission-webfetch.json \
      > $T/fx/claude-permission-webfetch-nourl.json
    for fixture said in claude-permission-webfetch "fetch example.org" claude-permission-webfetch-nourl WebFetch; do
      env ZMX_SESSION=supa-test zsh -f $H/permission.sh < $T/fx/$fixture.json > $T/eleven.out &
      pid=$!
      wait_for 5 has_count supa-test 1
      check "Claude Code's WebFetch is spoken as \"$said\" ($fixture)" \
        same "$(jq -r .text $(reqs supa-test))" "voice-actions requests approval for: $said. Hold B to allow, X to deny."
      decide $(reqs supa-test) allow; wait $pid
    done
    return 0
  fi
  $T/hook pretool.sh preToolUse preToolUse-web_fetch > /dev/null
  jq -c 'del(.toolInput.url)' $T/fx/permissionRequest-web_fetch.json > $T/fx/permissionRequest-web_fetch-nourl.json
  for fixture in permissionRequest-web_fetch permissionRequest-web_fetch-nourl; do
    $T/hook permission.sh permissionRequest $fixture > $T/six.out &
    local pid=$!
    asked[six]=$pid
    wait_for 5 has_count supa-test 1
    check "web_fetch is spoken as fetch <host> ($fixture)" \
      same "$(jq -r .text $(reqs supa-test))" "voice-actions requests approval for: fetch bing.com. Hold B to allow, X to deny."
    decide $(reqs supa-test) allow
    wait $asked[six]
  done
}
print "Desk chat mode (specs/desk-chat-mode.md, decision 9): the tab in front waits too"
# run/desk-mode holding "chat" is the listener's chat mode: the summary and the request of the tab in
# front (supa-test, the supacode stub's) play the waiting tone, as a background tab's, and wait.
local_config
rm -rf $RUN/pending $RUN/waiting/supa-test $T/afplay.ran $T/spoken.txt
: > $MARK
print chat > $RUN/desk-mode
out=$(hook stop.sh agentStop)
check "chat mode: agentStop idle, no output" same "$(state) [$out]" "idle []"
check "chat mode: the front tab's summary plays the waiting tone" wait_for 10 test -f $T/afplay.ran
check "... and is not spoken" eval '! wait_for 1 test -f $T/spoken.txt'
check "... and waits, unheard" same "$(cat $RUN/waiting/supa-test/*.txt(N))" "Fixed summary."
$T/hook permission.sh permissionRequest permissionRequest-bash > $T/chatmode.out &
cm_pid=$!
wait_for 5 has_count supa-test 1
check "chat mode: the front tab's request plays the waiting tone" wait_for 5 eval '[[ $(wc -l < $T/afplay.ran) -eq 2 ]]'
check "... and is not spoken, so B and X don't answer it" eval '! test -f $T/spoken.txt && ! spoken $(reqs supa-test)'
decide $(reqs supa-test) allow; wait $cm_pid
check "... and is still answered when decided" same "$(<$T/chatmode.out)" '{"behavior":"allow"}'
rm -f $RUN/desk-mode $T/afplay.ran
rm -rf $RUN/waiting/supa-test
hook stop.sh agentStop > /dev/null
check "Mac mode again (no run/desk-mode): the front tab's summary is spoken" wait_for 10 test -f $T/spoken.txt
check "... with no tone" test ! -f $T/afplay.ran
rm -f $T/spoken.txt
rm -rf $RUN/waiting/supa-test

per_tab copilot
per_tab claude
local_config

(( failed )) && { print "FAILED (files kept in $T)"; trap - EXIT; exit 1 }
print "All passed."
