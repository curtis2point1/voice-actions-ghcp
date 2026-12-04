#!/bin/zsh -f
# coordinator-context.sh: a coordinator's context notice in hooks/prompt.sh (specs/archive/quiet-coordinators.md,
# step 5), on a copy of mac/ in a temporary folder with its own run/ (VA_RUN unset, so the copy's
# config.sh puts it in the copy; checked before anything runs) and made-up transcripts. Nothing
# here speaks or plays: prompt.sh makes no sound. ZDOTDIR is an empty folder, so the zsh that runs
# each hook skips ~/.zshenv.
# Most cases set VA_IS_COORDINATOR. The process-check cases leave it unset and run the hook under a
# stand-in process named claude: for a coordinator a two-line C program, compiled here with
# /usr/bin/cc, started as `<dir>/claude --append-system-prompt-file <dir>/ops-coordinator.md` (a
# zsh link can't be: zsh takes that first argument as its own option); for the others a link to zsh
# named claude, as copilot-hooks.sh's copilot link.
#   mac/test/coordinator-context.sh [--overlay <dir>] [case ...]
# --overlay lays <dir>/hooks/* over the copy, as speech-queue.sh's does. Prints each check; exits 1
# if any failed.
emulate zsh
setopt extendedglob
zmodload zsh/datetime

mac=${0:A:h:h} overlay=
[[ ${1-} == --overlay && -d ${2-} ]] && { overlay=${2:A}; shift 2 }
CASES=("$@"); (( $#CASES )) || CASES=(notice plain worker typed copilot process fold block handofftabs handoffprocess)

T=$(mktemp -d ${TMPDIR:-/tmp}/va-coordinator.XXXXXX) || exit 1
T=${T:A}
trap 'rm -rf $T' EXIT
M=$T/repo/mac R=$T/repo/mac/run CWD=$T/voice-actions TR=$T/transcript.jsonl
mkdir -p $T/zdot $T/bin $CWD
export ZDOTDIR=$T/zdot VA_CLAUDE_SESSIONS=$T/claude-sessions VA_IS_TALK=0
unset VA_RUN VA_SUMMARY VA_AGENT VA_DETACHED ZMX_SESSION SUPACODE_WORKTREE_ID CLAUDE_JOB_DIR VA_IS_COORDINATOR

# The stand-ins named claude. The C one runs $CMD and waits, so it stays the hook's ancestor.
print -r -- '#include <stdlib.h>
int main(void) { return system(getenv("CMD")) != 0; }' > $T/claude.c
/usr/bin/cc -o $T/bin/claude $T/claude.c || { print "can't compile the stand-in"; exit 1 }
: > $T/bin/ops-coordinator.md
mkdir -p $T/link && ln -s /bin/zsh $T/link/claude

pass=0 fail=0
ok()  { print -r -- "  ok   $*"; (( pass += 1 )) }
bad() { print -r -- "  FAIL $*"; (( fail += 1 )) }
check() {  # check <what> [!] <cmd...>
  local what=$1 neg=0 rc; shift
  [[ $1 == ! ]] && { neg=1; shift }
  "$@" >/dev/null 2>&1; rc=$?
  if (( (rc == 0) != neg )); then ok $what; else bad $what; fi
}

setup() {  # a fresh copy and run/ for each case
  rm -rf $T/repo $T/out
  mkdir -p $M
  cp -R $mac/config.sh $mac/vocabulary.txt $mac/prompts $mac/hooks $mac/bin $M/
  rm -rf $M/hooks/new
  [[ -n $overlay && -d $overlay/hooks ]] && cp $overlay/hooks/*(.N) $M/hooks/
  print -r -- $'VA_AGENT=claude\nVA_VOICE_DEFAULT=say' > $M/config.local.sh
  local where=$(/bin/zsh -fc "source $M/config.sh; print -r -- \$VA_MAC \$VA_RUN")
  [[ $where == "$M $R" ]] || { print "the copy's config points elsewhere: $where"; exit 1 }
  mkdir -p $R/voice
}
# transcript <tokens>: a transcript whose last main-chain reply's context is <tokens>, then a larger
# subagent reply, which doesn't count.
transcript() {
  { jq -nc --argjson n $1 '{type: "assistant", message: {model: "claude-opus-5-5", content: [{type: "text", text: "Done."}],
      usage: {input_tokens: 2, cache_creation_input_tokens: 1000, cache_read_input_tokens: ($n - 1012), output_tokens: 10}}}'
    jq -nc '{type: "assistant", isSidechain: true, message: {model: "claude-opus-5-5", usage: {input_tokens: 900000}}}' } > $TR
}
# prompt <session> <prompt> [env...]: prompt.sh on the transcript, its output in out (empty when none).
prompt() {
  local s=$1 p=$2; shift 2
  jq -nc --arg p "$p" --arg cwd $CWD --arg t $TR '{hook_event_name: "UserPromptSubmit", cwd: $cwd, prompt: $p, transcript_path: $t}' > $T/in.json
  env "$@" ZMX_SESSION=$s /bin/zsh $M/hooks/prompt.sh < $T/in.json > $T/out
}
context() { jq -r '.hookSpecificOutput.additionalContext // ""' $T/out 2>/dev/null }
LINE="This session's context is past 250 thousand tokens. Say so once, in a few words, in the spoken block of your next reply that has one."
told() { [[ -e $R/tmp/$1/context-told ]] }
has_notice() { [[ $(context) == *"$LINE" ]] }
logged() {  # logged <session> <jq on its last UserPromptSubmit line>
  jq -se --arg s $1 "[.[] | select(.event == \"UserPromptSubmit\" and .session == \$s)] | last | $2" $R/hooks.log
}

c_notice() {
  print "notice: a coordinator voice tab is told once past 250k, not again, and again after the size drops"
  setup
  print -rn -- "Go on." > $R/voice/supa-t1
  transcript 100000; prompt supa-t1 "Go on." VA_IS_COORDINATOR=1
  check "under 250k: the voice context alone" [ "$(context)" = "$(/bin/zsh -fc "source $M/config.sh; source $M/hooks/context.sh
    one_question_rule() { print -rn -- \$VA_ONE_QUESTION }   # common.sh's, outside a talk tab
    voice_context")" ]
  check "and no told file" ! told supa-t1
  transcript 260000; prompt supa-t1 $'<cross-session-message from="w1">\nThe report.\n</cross-session-message>' VA_IS_COORDINATOR=1
  check "past 250k, on a worker's message: the line, after the voice context" has_notice
  check "with the one-question rule still first" eval '[[ $(context) == "The user is on voice"* ]]'
  check "logged as context_notice with the size" logged supa-t1 '.prompt == "message" and .context_notice == "260000"'
  check "the tab's told file holds the size told" [ "$(<$R/tmp/supa-t1/context-told)" = 250000 ]
  transcript 300000; prompt supa-t1 "Go on." VA_IS_COORDINATOR=1
  check "the next prompt: no line" ! has_notice
  check "and no context_notice" logged supa-t1 '.prompt == "voice" and (has("context_notice") | not)'
  transcript 20000; prompt supa-t1 '[Cross-session idle notice] w1 is idle: Done.' VA_IS_COORDINATOR=1
  check "after /clear: no line" ! has_notice
  check "and the told file is gone" ! told supa-t1
  transcript 270000; prompt supa-t1 '[Cross-session idle notice] w1 is idle: Done.' VA_IS_COORDINATOR=1
  check "past 250k again, on an idle notice: the line again" has_notice
  check "logged" logged supa-t1 '.prompt == "notice" and .context_notice == "270000"'
}

c_plain() {
  print "plain: a voice tab that isn't a coordinator's is never told"
  setup
  print -rn -- "Go on." > $R/voice/supa-t1
  transcript 300000; prompt supa-t1 "Go on." VA_IS_COORDINATOR=0
  check "no line" ! has_notice
  check "but the voice context as before" eval '[[ $(context) == "The user is on voice"* ]]'
  check "no told file" ! told supa-t1
  check "no context_notice" logged supa-t1 'has("context_notice") | not'
}

c_worker() {
  print "worker: a background session (CLAUDE_JOB_DIR) is never told, even with the override"
  setup
  : > $R/voice-on
  transcript 300000; prompt supa-t1 "Go on." VA_IS_COORDINATOR=1 CLAUDE_JOB_DIR=$T/jobs/1
  check "no output" [ ! -s $T/out ]
  check "no told file" ! told supa-t1
  check "no hooks.log line" [ ! -s $R/hooks.log ]
}

c_typed() {
  print "typed: a coordinator tab that isn't voice's (no mark, switch off) gets the line alone; a plain one nothing"
  setup
  transcript 300000; prompt supa-t1 "Typed." VA_IS_COORDINATOR=1
  check "the line alone as its context" [ "$(context)" = "$LINE" ]
  check "logged as a typed prompt's notice" logged supa-t1 '.prompt == "typed" and .note == "coordinator notice" and .context_notice == "300000"'
  check "no mark written" [ ! -e $R/voice/supa-t1 ]
  check "the told file" told supa-t1
  prompt supa-t1 "Typed again." VA_IS_COORDINATOR=1
  check "the next prompt: no output" [ ! -s $T/out ]
  check "and no second log line" jq -se 'map(select(.session == "supa-t1")) | length == 1' $R/hooks.log
  transcript 100000; prompt supa-t1 "Typed." VA_IS_COORDINATOR=1
  check "under 250k: nothing, and the told file gone" eval '[[ ! -s $T/out ]] && ! told supa-t1'
  transcript 300000; prompt supa-t2 "Typed." VA_IS_COORDINATOR=0
  check "a plain typed tab: no output" [ ! -s $T/out ]
  check "and no log line" jq -se 'all(.[]; .session != "supa-t2")' $R/hooks.log
  prompt "" "Typed." VA_IS_COORDINATOR=1
  check "outside Supacode: no output" [ ! -s $T/out ]
  # A marked voice tab, switch off: the typed prompt removes the mark, and the coordinator is told at once.
  print -rn -- "Earlier take." > $R/voice/supa-t3
  prompt supa-t3 "Typed." VA_IS_COORDINATOR=1
  check "a marked tab's typed prompt: the mark removed" [ ! -e $R/voice/supa-t3 ]
  check "and the line alone at once" [ "$(context)" = "$LINE" ]
  check "logged on the mark's removal" logged supa-t3 '.note == "voice mark removed" and .context_notice == "300000"'
  check "and the told file" told supa-t3
}

c_copilot() {
  print "copilot: VA_AGENT=copilot is never told"
  setup
  print -r -- $'VA_AGENT=copilot\nVA_VOICE_DEFAULT=say' > $M/config.local.sh
  transcript 300000
  jq -nc --arg cwd $CWD --arg t $TR '{cwd: $cwd, prompt: "Typed.", transcript_path: $t, transcriptPath: $t}' > $T/in.json
  VA_IS_COORDINATOR=1 ZMX_SESSION=supa-t1 /bin/zsh $M/hooks/prompt.sh userPromptSubmitted < $T/in.json > $T/out
  check "typed: no output" [ ! -s $T/out ]
  check "no told file" ! told supa-t1
  : > $R/voice-on
  VA_IS_COORDINATOR=1 ZMX_SESSION=supa-t1 /bin/zsh $M/hooks/prompt.sh userPromptSubmitted < $T/in.json > $T/out
  check "voice on: no output" [ ! -s $T/out ]
  check "no told file" ! told supa-t1
}

# under <how> <hook> <in> [args...]: the hook run under a stand-in named claude, VA_IS_COORDINATOR unset,
# its output in out. how: coordinator (the C stand-in with coo's flag), bare (the zsh link, no
# flag) or quoted (the zsh link, the flag inside a later argument, as a first prompt quoting it), or
# talk (the C stand-in with the talk launcher's flag, specs/talk-mode.md). VA_IS_TALK is unset too.
under() {
  local how=$1 hook=$2 in=$3; shift 3
  local cmd="env -u VA_IS_TALK ZMX_SESSION=supa-t1 /bin/zsh $M/hooks/$hook $* < $in > $T/out; true"
  case $how in
    coordinator) CMD=$cmd $T/bin/claude --append-system-prompt-file $T/bin/ops-coordinator.md --model opus -n Coordinator ;;
    talk) CMD=$cmd $T/bin/claude --append-system-prompt-file $T/bin/ops-talk.md --model claude-opus-5-5 --effort high -n Talk ;;
    bare) $T/link/claude -fc $cmd ;;
    quoted) $T/link/claude -fc $cmd x "a prompt that says --append-system-prompt-file $T/bin/ops-coordinator.md" ;;
  esac
}

c_process() {
  print "process: the real process check (no override) finds coo's flag where coo puts it, and only there"
  setup
  transcript 300000
  jq -nc --arg cwd $CWD --arg t $TR '{hook_event_name: "UserPromptSubmit", cwd: $cwd, prompt: "Typed.", transcript_path: $t}' > $T/in.json
  under coordinator prompt.sh $T/in.json
  check "under coo's command line: the line" [ "$(context)" = "$LINE" ]
  rm -rf $R/tmp
  # A voice tab, so the hook's output shows it ran: the voice context, without the line.
  print -rn -- "Typed." > $R/voice/supa-t1
  under bare prompt.sh $T/in.json
  check "under a claude with no flag: the voice context, no line" eval '[[ $(context) == "The user is on voice"* ]] && ! has_notice'
  under quoted prompt.sh $T/in.json
  check "under a claude whose later argument quotes the flag: the same" eval '[[ $(context) == "The user is on voice"* ]] && ! has_notice'
  check "no told file after either" ! told supa-t1
  check "and the rule's short-summary claim in both" eval '[[ $(context) == *"hear only a short spoken summary"* ]]'
  under talk prompt.sh $T/in.json
  check "under talk's command line: the talk rule, without the claim, and no line" \
    eval '[[ $(context) == "The user is on voice: they can'"'"'t see dialogs. Ask at most one question"* ]] && ! has_notice'
}

# The fold note (specs/reply-folding.md, step 1): a coordinator's or talk tab's prompt, with an unheard
# waiting reply, gets that reply's text in its context, to carry forward in the spoken block.
FOLDED="The user didn't hear your last spoken block in this tab in full before this prompt came. It said: \"Fixed the hooks; one question waits.\""
waiting() { mkdir -p $R/waiting/$1 && print -r -- "$3" > $R/waiting/$1/$2.txt }
has_fold() { [[ $(context) == *" $FOLDED In this reply's spoken block, carry forward briefly whatever from it still matters, within the block's usual length, and leave out what this reply replaces." ]] }
no_fold() { [[ $(context) != *"didn't hear your last spoken"* ]] }
c_fold() {
  print "fold: an unheard waiting reply goes into a coordinator's or talk tab's prompt context, never a plain tab's or a notice's"
  setup
  print -rn -- "Go on." > $R/voice/supa-t1
  transcript 100000
  prompt supa-t1 "Go on." VA_IS_COORDINATOR=1
  check "no waiting reply: no fold note" no_fold
  check "and no fold logged" logged supa-t1 'has("fold") | not'
  waiting supa-t1 1700000000.1 "Older, already replaced."
  waiting supa-t1 1700000100.2 "Fixed the hooks; one question waits."
  prompt supa-t1 "Go on." VA_IS_COORDINATOR=1
  check "a voice prompt: the newest waiting reply, after the voice context" has_fold
  check "with the one-question rule still first" eval '[[ $(context) == "The user is on voice"* ]]'
  check "logged as fold with its characters" logged supa-t1 '.prompt == "voice" and .fold == "36"'
  check "the waiting file stays" test -f $R/waiting/supa-t1/1700000100.2.txt
  prompt supa-t1 $'<cross-session-message from="w1">\nThe report.\n</cross-session-message>' VA_IS_COORDINATOR=1
  check "a worker's message: the fold note" has_fold
  check "logged on the message line" logged supa-t1 '.prompt == "message" and .fold == "36"'
  prompt supa-t1 '[Cross-session idle notice] w1 is idle: Done.' VA_IS_COORDINATOR=1
  check "an idle notice: no fold note" no_fold
  check "and no fold logged" logged supa-t1 '.prompt == "notice" and (has("fold") | not)'
  transcript 260000; prompt supa-t1 "Go on." VA_IS_COORDINATOR=1
  check "past 250k: the fold note, then the context notice last" eval '[[ $(context) == *"$FOLDED"*" $LINE" ]]'
  transcript 100000
  prompt supa-t1 "Go on." VA_IS_COORDINATOR=0
  check "a plain tab: no fold note (its Stop folds)" no_fold
  prompt supa-t1 "Go on." VA_IS_COORDINATOR=0 VA_IS_TALK=1
  check "a talk tab: the talk wording" eval '[[ $(context) == *" The user didn'"'"'t hear your last spoken reply in this tab in full before this prompt came. It said: \"Fixed the hooks; one question waits.\" In the spoken part of this reply, carry forward briefly"* ]]'
  # A reply va-speak plays now plays to its end, so it is heard (decision 9): run/playing.json names it
  # with a live pid (this script's).
  jq -nc --argjson pid $$ --arg f $R/waiting/supa-t1/1700000100.2.txt '{pid: $pid, waiting: [$f]}' > $R/playing.json
  prompt supa-t1 "Go on." VA_IS_COORDINATOR=1
  check "the reply playing now: no fold note" no_fold
  jq -nc --arg f $R/waiting/supa-t1/1700000100.2.txt '{pid: 999999, waiting: [$f]}' > $R/playing.json
  prompt supa-t1 "Go on." VA_IS_COORDINATOR=1
  check "a playing.json whose va-speak is gone: folded" has_fold
  rm -f $R/playing.json
  waiting supa-t1 1700000200.3 "${(l:3000::x:)}"
  prompt supa-t1 "Go on." VA_IS_COORDINATOR=1
  check "a long reply: capped at 2000 characters" logged supa-t1 '.fold == "2000"'
  check "the note holds the first 2000" eval '[[ $(context) == *"It said: \"${(l:2000::x:)}\" In this"* ]]'
  # Typed prompts: with the switch on, folded; with it off, the mark goes and nothing is folded.
  : > $R/voice-on
  waiting supa-t1 1700000300.4 "Fixed the hooks; one question waits."
  prompt supa-t1 "Typed." VA_IS_COORDINATOR=1
  check "typed with the switch on: the fold note" has_fold
  check "logged" logged supa-t1 '.note == "voice on: mark kept" and .fold == "36"'
  rm -f $R/voice-on
  prompt supa-t1 "Typed." VA_IS_COORDINATOR=1
  check "typed with the switch off: the mark removed, no output" eval '[[ ! -e $R/voice/supa-t1 && ! -s $T/out ]]'
  check "and no fold logged" logged supa-t1 '.note == "voice mark removed" and (has("fold") | not)'
}

# The handoff hook (step 6). Transcript entries, one JSON line each, appended to TR by the h_* helpers.
h_reply() {  # h_reply <tokens> [skill]: a main-chain reply at that context, with a Skill call when given
  jq -nc --argjson n $1 --arg skill "${2-}" '{type: "assistant", message: {model: "claude-opus-5-5",
    content: (if $skill == "" then [{type: "text", text: "Done."}] else [{type: "tool_use", name: "Skill", input: {skill: $skill}}] end),
    usage: {input_tokens: 2, cache_creation_input_tokens: 1000, cache_read_input_tokens: ($n - 1012), output_tokens: 10}}}' >> $TR
}
TAG='<command-message>ops-handoff</command-message>\n<command-name>/ops-handoff</command-name>'
h_typed() { jq -nc --arg c "${(e)TAG}" '{type: "user", origin: {kind: "human"}, promptSource: "typed", message: {role: "user", content: $c}}' >> $TR }
h_peer() { jq -nc --arg c "<cross-session-message from=\"w1\">It said ${(e)TAG}</cross-session-message>" '{type: "user", origin: {kind: "peer"}, message: {role: "user", content: $c}}' >> $TR }
h_read() { jq -nc --arg c "${(e)TAG}" '{type: "user", message: {role: "user", content: [{type: "tool_result", tool_use_id: "t1", content: $c}]}}' >> $TR }
h_side() { jq -nc '{type: "assistant", isSidechain: true, message: {model: "claude-opus-5-5", content: [{type: "tool_use", name: "Skill", input: {skill: "ops-handoff"}}], usage: {input_tokens: 900000}}}' >> $TR }
# stop <session> [active] [env...]: handoff.sh on TR, its output in out. active: stop_hook_active true.
stop() {
  local s=$1 active=false; shift
  [[ ${1-} == active ]] && { active=true; shift }
  jq -nc --arg cwd $CWD --arg t $TR --argjson a $active \
    '{hook_event_name: "Stop", cwd: $cwd, transcript_path: $t, stop_hook_active: $a, last_assistant_message: "Done."}' > $T/in.json
  env "$@" ZMX_SESSION=$s /bin/zsh $M/hooks/handoff.sh < $T/in.json > $T/out
}
blocked() { jq -e '.decision == "block" and (.reason | startswith("This session'"'"'s context is past 450 thousand tokens. Hand off now"))' $T/out }
quiet() { [[ ! -s $T/out ]] }
fresh() { : > $TR; h_reply 100000; h_reply 300000 }   # a session on its way up

c_block() {
  print "block: a coordinator's turn that ends past 450k is blocked once, with the reason, until it hands off"
  setup
  print -rn -- "Go on." > $R/voice/supa-t1
  fresh; h_reply 440000; stop supa-t1 VA_IS_COORDINATOR=1
  check "under 450k: nothing" quiet
  h_reply 460000; stop supa-t1 VA_IS_COORDINATOR=1
  check "past 450k: the block and its reason" blocked
  check "which has the exception" eval '[[ $(jq -r .reason $T/out) == *"Exception: if you have asked the user something they haven'"'"'t answered yet"*"**Quiet:** paragraph"* ]]'
  check "logged as handoff block with the size" jq -se '[.[] | select(.event == "Stop")] | last | .handoff == "block" and .context == "460000"' $R/hooks.log
  stop supa-t1 active VA_IS_COORDINATOR=1
  check "the continuation (stop_hook_active): nothing" quiet
  h_side; stop supa-t1 VA_IS_COORDINATOR=1
  check "a subagent's Skill call isn't the handoff: still blocked" blocked
  h_read; h_reply 470000; stop supa-t1 VA_IS_COORDINATOR=1
  check "the typed tag inside a tool result: still blocked" blocked
  h_peer; h_reply 475000; stop supa-t1 VA_IS_COORDINATOR=1
  check "the typed tag in a worker's message: still blocked" blocked
  # After a handoff, "nothing" must come from the check finding it, not from a failed check.
  no_failure() { ! grep -qF '"check failed"' $R/hooks.log }
  h_reply 480000 ops-handoff; h_reply 481000; stop supa-t1 VA_IS_COORDINATOR=1
  check "after its Skill call: nothing" quiet
  h_reply 490000; stop supa-t1 VA_IS_COORDINATOR=1
  check "nor at any later turn" quiet
  fresh; h_reply 460000; h_typed; h_reply 465000; stop supa-t1 VA_IS_COORDINATOR=1
  check "after Curtis's typed /ops-handoff: nothing" quiet
  check "and no check failed in hooks.log" no_failure
  : > $TR; h_reply 100000 ops-handoff; h_typed; h_reply 300000; h_reply 460000; stop supa-t1 VA_IS_COORDINATOR=1
  check "a handoff before 450k: still blocked" blocked
  # The check fails open: a jq that fails on the whole-transcript read (and only there) blocks nothing.
  mkdir -p $T/jqfail
  print -r -- '#!/bin/zsh -f
[[ " $* " == *" --argjson at "* ]] && exit 5
exec '$(whence -p jq)' "$@"' > $T/jqfail/jq
  chmod +x $T/jqfail/jq
  : > $R/hooks.log
  fresh; h_reply 460000; h_read; h_reply 465000; stop supa-t1 VA_IS_COORDINATOR=1 PATH=$T/jqfail:$PATH
  check "the check failing: nothing" quiet
  check "and logged as check failed" jq -se '[.[] | select(.event == "Stop")] | length == 1 and .[0].handoff == "check failed" and .[0].context == "465000"' $R/hooks.log
  stop supa-t1 VA_IS_COORDINATOR=1
  check "the same transcript, the check working: blocked" blocked
}

c_handofftabs() {
  print "handofftabs: only a coordinator's Supacode tab is blocked, voice's or not; not a plain tab, a worker or Copilot"
  setup
  fresh; h_reply 460000
  stop supa-t1 VA_IS_COORDINATOR=1
  check "a typed coordinator tab, switch off: blocked" blocked
  check "and no mark written" [ ! -e $R/voice/supa-t1 ]
  print -rn -- "Go on." > $R/voice/supa-t2
  stop supa-t2 VA_IS_COORDINATOR=0
  check "a plain voice tab: nothing" quiet
  stop supa-t3 VA_IS_COORDINATOR=0
  check "a plain typed tab: nothing" quiet
  : > $R/hooks.log
  stop supa-t1 VA_IS_COORDINATOR=1 CLAUDE_JOB_DIR=$T/jobs/1
  check "a worker: nothing" quiet
  check "and no log line" [ ! -s $R/hooks.log ]
  stop "" VA_IS_COORDINATOR=1
  check "outside Supacode: nothing" quiet
  print -r -- $'VA_AGENT=copilot\nVA_VOICE_DEFAULT=say' > $M/config.local.sh
  : > $R/voice-on
  stop supa-t1 VA_IS_COORDINATOR=1
  check "VA_AGENT=copilot: nothing" quiet
  check "and still no log line" [ ! -s $R/hooks.log ]
}

c_handoffprocess() {
  print "handoffprocess: the real process check blocks under coo's command line, and a plain tab's run is quick"
  setup
  fresh; h_reply 460000
  jq -nc --arg cwd $CWD --arg t $TR '{hook_event_name: "Stop", cwd: $cwd, transcript_path: $t, stop_hook_active: false}' > $T/in.json
  under coordinator handoff.sh $T/in.json
  check "under coo's command line: blocked" blocked
  under quoted handoff.sh $T/in.json
  check "under a claude whose later argument quotes the flag: nothing" quiet
  # A plain tab past 450k, so the process check runs, timed from the stand-in's start.
  local t0=$EPOCHREALTIME
  under bare handoff.sh $T/in.json
  local took=$(( EPOCHREALTIME - t0 ))
  check "under a claude with no flag: nothing" quiet
  check "in $(printf '%.2f' $took) s, under 0.3 s" [ $(( took < 0.3 )) = 1 ]
}

for c in $CASES; do c_$c; done
print "passed $pass, failed $fail"
(( fail == 0 ))
