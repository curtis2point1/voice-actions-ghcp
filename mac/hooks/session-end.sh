#!/bin/zsh
# SessionEnd: remove the voice mark, so va-send never types into the shell left after Claude exits.
source ${0:A:h}/common.sh
# /clear ends this session and starts another in the same tab: the tab is still voice's.
if [[ $(field .reason) == clear ]]; then hlog note "clear: voice mark kept"; exit 0; fi
# Copilot's /clear sends the same reason as an exit (user_exit), and its copilot process lives on.
# So the check runs detached (Copilot waits for this hook before it exits): 2 s later, a process
# still running keeps the mark and its status file; one gone has both removed below.
if [[ $VA_AGENT == copilot && -n $COPILOT_PID ]]; then
  [[ -n ${VA_DETACHED-} ]] || { detach; exit 0 }
  sleep 2
  if kill -0 $COPILOT_PID 2>/dev/null; then hlog note "copilot still running: voice mark kept"; exit 0; fi
  rm -f $VA_RUN/copilot-sessions/$COPILOT_PID.json
fi
rm -f $MARK
rm -rf $VA_RUN/waiting/$ZMX_SESSION   # its saved summaries: no tab is left to play them in
hlog note "voice mark removed"
exit 0
