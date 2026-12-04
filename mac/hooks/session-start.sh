#!/bin/zsh
# SessionStart: make sure the listener is running whenever a Claude Code session opens in a Supacode tab.
# Prints nothing: this hook's output would be added to the session's context.
# Not in a background session (CLAUDE_JOB_DIR, as in common.sh), Copilot's detached run
# (COPILOT_DETACHED_SESSION=1, as in common.sh) or a Copilot child session (create_session's, which
# runs inside its parent's tab; child.sh): it would start a listener Curtis had stopped.
[[ -n ${ZMX_SESSION-} && -z ${VA_SUMMARY-} && -z ${CLAUDE_JOB_DIR-} && ${COPILOT_DETACHED_SESSION-} != 1 ]] || exit 0
# Copilot's hooks pass the event name as the first argument (bin/va-hooks) and Claude Code's pass none
# (common.sh). A Copilot input is read here, so the child check comes before va-start, and common.sh
# reuses it (VA_HOOK_PREREAD).
child=
if [[ -n ${1-} ]]; then
  INPUT=$(cat) VA_HOOK_PREREAD=$$
  source ${0:A:h}/child.sh
  [[ -z $(print -r -- "$INPUT" | jq -r '.agentId // empty' 2>/dev/null) &&
     $(copilot_child "$(print -r -- "$INPUT" | jq -r '.sessionId // empty' 2>/dev/null)" sessionStart) == child ]] && child=1
fi
[[ -n $child ]] || ${0:A:h}/../bin/va-start >/dev/null 2>&1
source ${0:A:h}/../config.sh
[[ $VA_AGENT == copilot ]] || exit 0
# Copilot (sessionStart, which comes with the session's first prompt, not at launch): common.sh
# marks the session idle, or for a child logs it in a voice tab and exits. With
# VA_COPILOT_CONTEXT=session, a voice tab's session gets the
# one-question rule, the vocabulary line and with a persona its note (Curtis, 2026-11-16,
# specs/archive/copilot-voice-parity.md, decision C) as its context, instead of each prompt (prompt.sh): the
# persona at the session's start, so a Select tap reaches it only in a new session.
source ${0:A:h}/common.sh
[[ $VA_COPILOT_CONTEXT == session ]] || exit 0
source ${0:A:h}/context.sh
hlog note "context given"
jq -nc --arg context "$(voice_context)$(persona_note)" '{additionalContext: $context}'
exit 0
