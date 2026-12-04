#!/bin/zsh
# PreToolUse on AskUserQuestion: a voice-prompted session can't show a dialog, so the first question goes in the reply.
# Copilot (VA_AGENT=copilot) has no matcher, so this runs before every tool (common.sh marks the
# session busy): it denies ask_user, and saves any other tool's name and arguments for permission.sh,
# since the description to speak is only here (toolArgs.description), not in permissionRequest.
# The denial's reason is the one-question rule (common.sh's one_question_rule: in a talk tab,
# without the short-summary claim).
source ${0:A:h}/common.sh
if [[ $VA_AGENT == copilot ]]; then
  if [[ $(field .toolName) != ask_user ]]; then
    mkdir -p $VA_RUN/tmp/$ZMX_SESSION
    print -r -- "$INPUT" | jq -c '{toolName, toolArgs}' > $VA_RUN/tmp/$ZMX_SESSION/tool.json
    exit 0
  fi
  hlog decision deny tool ask_user
  jq -nc --arg reason "$(one_question_rule)" '{permissionDecision: "deny", permissionDecisionReason: $reason}'
  exit 0
fi
hlog decision deny tool AskUserQuestion
jq -nc --arg reason "$(one_question_rule)" \
  '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: $reason}}'
exit 0
