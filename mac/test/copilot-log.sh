#!/bin/zsh -f
# copilot-log.sh <event>: a Copilot CLI hook that only records what it is given, for spec
# mac-copilot-cli step 9. Each run writes one file, mac/run/copilot-events/<time>.<pid>.json (one per
# run, since hooks running at once would mix their lines in a shared log), readable only by this
# user: the event, the time, the zmx session and working folder it ran in, COPILOT_HOOK_DEPTH and
# COPILOT_DETACHED_SESSION, its own pid, its parent process, the nearest copilot ancestor's pid (the
# three pids for spec mac-copilot-coordinator step 3), and its stdin (as JSON when it parses, else
# as text; jq reads stdin itself, so a large payload isn't cut by the argument size limit). It
# prints nothing and exits 0, so every event falls through to Copilot's default behavior. Installed by
# mac/test/copilot-log-hooks.json, whose commands end in `|| true`: a preToolUse hook that fails
# denies the tool call. Remove that JSON from ~/.copilot/hooks/ before this script.
zmodload zsh/datetime
umask 077
dir=${0:A:h}/../run/copilot-events
mkdir -p $dir 2>/dev/null
# The nearest ancestor whose command is copilot (decision 1: the session's process).
pid=$PPID copilot_pid=
repeat 32; do
  (( pid > 1 )) || break
  if [[ $(ps -o comm= -p $pid 2>/dev/null) == (*/|)copilot ]]; then copilot_pid=$pid; break; fi
  pid=$(ps -o ppid= -p $pid 2>/dev/null | tr -d ' ')
  [[ -n $pid ]] || break
done
/opt/homebrew/bin/jq -cRs --arg event "${1-}" --arg at "$(strftime %H:%M:%S $EPOCHSECONDS)" \
  --arg zmx "${ZMX_SESSION-}" --arg pwd "$PWD" --arg hook_depth "${COPILOT_HOOK_DEPTH-}" \
  --arg detached "${COPILOT_DETACHED_SESSION-}" --arg pid "$$" --arg ppid "$PPID" \
  --arg parent "$(ps -o command= -p $PPID 2>/dev/null | cut -c1-120)" --arg copilot_pid "$copilot_pid" \
  '{event: $event, at: $at, zmx: $zmx, pwd: $pwd, hook_depth: $hook_depth, detached: $detached,
    pid: $pid, ppid: $ppid, parent: $parent, copilot_pid: $copilot_pid,
    input: (. as $raw | try fromjson catch $raw)}' > $dir/$EPOCHREALTIME.$$.json 2>/dev/null
exit 0
