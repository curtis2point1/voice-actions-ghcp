# Copilot's child sessions (VA-79, specs/copilot-session-tools.md: decision 7, and References, "Child
# and peer-message markers"). Sourced by common.sh, and by session-start.sh before va-start.
#
# A session that create_session made runs inside its parent's copilot process: its hooks run with
# the parent tab's environment (ZMX_SESSION, the voice mark) and the same copilot ancestor, so without
# this check they would speak, tone and write status as the parent's tab. Its payloads carry only its
# own sessionId, with no agentId and no parent field (copilot-sdk's BaseHookInput, 1.0.114). Its own
# session folder marks it: workspace.yaml's created_by_session_id is the creating session's id,
# written once when the child is made, 20 to 40 ms before its first hook (probes, 2026-11-20). A main
# session's never has it, a fresh one after /new included (probe P2). A subagent (a task call) carries
# agentId instead and is no child, so the caller checks only payloads with no agentId.
#
# copilot_child <session id> [<event>]: prints child, main or unknown. Unknown is an id that can't be a
# folder name, a created_by_session_id that is neither a session id nor empty or null, or no readable workspace.yaml (for sessionStart, the child's first hook, after waiting up
# to 0.25 s for the file); the caller treats it as the tab's own (decision 7).
copilot_child() {
  local dir=${VA_COPILOT_STATE:-$HOME/.copilot/session-state}/$1 n=0 line
  [[ -n $1 && $1 != *[^A-Za-z0-9-]* ]] || { print unknown; return 0 }
  if [[ $2 == sessionStart ]]; then
    while [[ ! -r $dir/workspace.yaml ]] && (( n++ < 5 )); do sleep 0.05; done
  fi
  [[ -r $dir/workspace.yaml ]] || { print unknown; return 0 }
  line=$(grep -m1 '^created_by_session_id:' $dir/workspace.yaml 2>/dev/null)
  # Only a session id (Copilot's are UUIDs) marks a child; an empty or null value doesn't, and any
  # other value can't be told, so it is unknown (decision 7).
  case $? in
    0) line=${${line#created_by_session_id:}//[[:space:]\'\"]/}
       if [[ $line =~ '^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$' ]]; then print child
       elif [[ -z $line || $line == (null|Null|NULL|\~) ]]; then print main
       else print unknown; fi ;;
    1) print main ;;
    *) print unknown ;;
  esac
}
