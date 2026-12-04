#!/bin/zsh -f
# Checks bin/va-check-hooks.jq, va-check's comparison of ~/.claude/settings.json's voice hooks with
# hooks/settings.json, on settings files made from the template. mac/test/va-check-hooks.sh; prints each
# check and exits 1 if any failed.
mac=${0:A:h:h}
jqf=$mac/bin/va-check-hooks.jq
template=$mac/hooks/settings.json
hooks=/checkout/mac/hooks/
pass=0 fail=0
# installed <jq edit>: the template with this made-up checkout's paths, then the edit.
installed() { jq --arg hooks $hooks "(.hooks[][].hooks[].command) |= \$hooks + (split(\"/\") | last) | $1" $template }
check() {  # check <name> <expected lines> <settings.json text>
  local got
  got=$(print -r -- $3 | jq -r -f $jqf --arg hooks $hooks --slurpfile want $template)
  if [[ $got == $2 ]]; then (( pass++ )); print "  ok   $1"
  else (( fail++ )); print "  FAIL $1"; print -r -- "    want: ${(q+)2}"; print -r -- "    got:  ${(q+)got}"; fi
}

check "the template's hooks: nothing" "" "$(installed .)"
check "other hooks around them are left alone" "" "$(installed '.hooks.PreToolUse += [{matcher: "WebFetch", hooks: [{type: "command", command: "echo allow", timeout: 5}]}] | .hooks.Notification = [{hooks: [{type: "command", command: "date"}]}] | .model = "opus"')"
check "a stale timeout" "PermissionRequest permission.sh" "$(installed '.hooks.PermissionRequest[0].hooks[0].timeout = 50')"
check "Stop's async missing" "Stop stop.sh" "$(installed 'del(.hooks.Stop[0].hooks[0].async)')"
check "AskUserQuestion's matcher missing" "PreToolUse pretool.sh" "$(installed 'del(.hooks.PreToolUse[0].matcher)')"
check "a hook missing" "SessionEnd session-end.sh" "$(installed 'del(.hooks.SessionEnd)')"
check "a stale second copy" "UserPromptSubmit prompt.sh" "$(installed '.hooks.UserPromptSubmit += [{hooks: [{type: "command", command: "/checkout/mac/hooks/prompt.sh", timeout: 10}]}]')"
check "another checkout's paths: all of them" $'PermissionRequest permission.sh\nPreToolUse pretool.sh\nSessionEnd session-end.sh\nSessionStart session-start.sh\nStop handoff.sh\nStop stop.sh\nUserPromptSubmit prompt.sh' \
  "$(jq . $template)"
check "no hooks at all: all of them" $'PermissionRequest permission.sh\nPreToolUse pretool.sh\nSessionEnd session-end.sh\nSessionStart session-start.sh\nStop handoff.sh\nStop stop.sh\nUserPromptSubmit prompt.sh' \
  '{"model": "opus"}'
check "the groups' order doesn't matter" "" "$(installed '.hooks.Stop |= reverse')"
print "passed $pass, failed $fail"
(( fail == 0 ))
