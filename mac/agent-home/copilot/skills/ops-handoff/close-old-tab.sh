#!/bin/zsh -f
# Closes the tab a handoff came from, once nothing in it is still owed to the user.
# Run by the new session, detached, as the first step of its prompt (names.py prints the line):
#   close-old-tab.sh <old session's copilot pid> <old tab id> <worktree id> <old session name>
# The tab is closable when, at every look over at least SETTLE seconds in a row:
#   - the old Copilot process (by pid, so a /clear in that tab, which moves its lock to a new
#     session folder, is still the same session) is gone, or its voice status file,
#     run/copilot-sessions/<pid>.json, says idle, unchanged for SETTLE seconds (its statusUpdatedAt,
#     else the file's mtime): not busy (mid-turn, a subagent's tool), not waiting (a permission
#     prompt), and not missing (status unknown);
#   - the tab's run/waiting/ and run/pending/ folders are empty or absent (an unheard summary or a
#     pending request; each folder counted on its own);
#   - the voice listener's fresh count (run/tab-activity.json, at most 10 s old) shows no background
#     subagent in the tab, which the close would end;
#   - the home's QUEUE.md has no row outside Done and Canceled whose Owner is the old session's name;
#   - the tab isn't the one in front, so no take or reply lands in another tab after the close.
# The agentStop hook that writes the summary runs detached, after the status already says idle, so a
# clean look right after a turn is not enough: the settle time covers it.
# It reads no session folder; of each status file only its status and its time.
# The run folder is the voice checkout's mac/run, from the hooks file (~/.copilot/hooks/voice.json);
# without one there is no status to read, and the tab is never closable.
# Exit 0: closed, or already gone. Exit 1: a close that failed. Exit 2: bad arguments.
# Exit 3: not closable, at once without the voice's hooks file, else after LIMIT seconds; the last
# reason is printed.
# Overrides for tests: CLOSE_RUN_DIR, CLOSE_QUEUE, CLOSE_INTERVAL, CLOSE_SETTLE, CLOSE_LIMIT.

(( $# == 4 )) || { print -u2 "usage: close-old-tab.sh <session pid> <tab id> <worktree id> <name>"; exit 2 }
pid=$1 tab=$2 wt=$3 name=$4
[[ $pid == <-> && -n $tab && -n $wt && -n $name ]] || { print -u2 "close-old-tab: bad argument"; exit 2 }

copilot=${COPILOT_HOME:-$HOME/.copilot}
run=${CLOSE_RUN_DIR:-}
if [[ -z $run ]]; then
  checkout=$(jq -r '[.. | .bash? | strings | capture("^'"'"'?(?<p>/.*?)/mac/hooks/").p] | first // empty' \
    $copilot/hooks/voice.json 2>/dev/null)
  [[ -n $checkout ]] || { print "not closable: no voice hooks file, so no session status"; exit 3 }
  run=$checkout/mac/run
fi
queue=${CLOSE_QUEUE:-}
if [[ -z $queue ]]; then
  home=$(jq -r '.home // empty' ${0:A:h:h}/ops-coordinator/personal-home.json 2>/dev/null)
  [[ -n $home ]] && queue=$home/QUEUE.md
fi
interval=${CLOSE_INTERVAL:-5}
settle=${CLOSE_SETTLE:-60}
limit=${CLOSE_LIMIT:-7200}
zmx=supa-${tab:l}

# Prints open, closed or unknown (the list failed).
tab_state() {
  local list
  list=$(supacode tab list -w $wt 2>/dev/null) || { print unknown; return }
  [[ -z $list ]] && { print unknown; return }   # a worktree always has a tab
  if grep -qix -- "$tab" <<< $list; then print open; else print closed; fi
}

# Prints why the tab isn't closable yet; prints nothing when it is.
reason() {
  if kill -0 $pid 2>/dev/null; then
    local f=$run/copilot-sessions/$pid.json st at
    st=$(jq -r '.status // empty' $f 2>/dev/null)
    at=$(jq -r '.statusUpdatedAt // empty | numbers | floor' $f 2>/dev/null)
    if [[ $at == <-> ]]; then at=$(( at / 1000 )); else at=$(stat -f %m $f 2>/dev/null); fi
    [[ -z $st || $at != <-> ]] && { print "session status unknown"; return }
    [[ $st != idle ]] && { print "session $st"; return }
    (( $(date +%s) - at < settle )) && { print "session idle under ${settle}s"; return }
  fi
  local n
  n=$(jq -r --arg t $zmx --argjson now $(date +%s) \
    'if ($now - (.at // 0)) <= 10 then (.tabs[$t].background // 0) else 0 end' $run/tab-activity.json 2>/dev/null)
  [[ $n == <1-> ]] && { print "$n in background"; return }
  local d
  for d in waiting pending; do
    if [[ -d $run/$d/$zmx ]] && [[ -n $(ls -A $run/$d/$zmx 2>/dev/null) ]]; then
      print "something in run/$d"; return
    fi
  done
  if [[ -n $queue && -r $queue ]]; then
    local rows
    rows=$(awk -F'|' -v n="$name" '
      /^## / { open = ($0 !~ /^## (Done|Canceled)[[:space:]]*$/); next }
      open && /^\| [A-Z]+-[0-9]+ \|/ { o = $7; gsub(/^[[:space:]]+|[[:space:]]+$/, "", o); if (o == n) { gsub(/[[:space:]]/, "", $2); print $2 } }
    ' $queue)
    [[ -n $rows ]] && { print "owns ${rows//$'\n'/, }"; return }
  fi
  local front
  front=$(supacode tab list --focused 2>/dev/null) || { print "tab in front unknown"; return }
  [[ ${front:u} == ${tab:u} ]] && { print "tab in front"; return }
}

start=$SECONDS clean_since=-1 why=
while true; do
  case $(tab_state) in
    closed) print "tab $tab already closed"; exit 0 ;;
    unknown) why="tab list failed" ;;
    *) why=$(reason) ;;
  esac
  if [[ -z $why ]]; then
    (( clean_since < 0 )) && clean_since=$SECONDS
    (( SECONDS - clean_since >= settle )) && break
  else
    clean_since=-1
  fi
  (( SECONDS - start >= limit )) && { print "not closable after ${limit}s: $why"; exit 3 }
  sleep $interval
done

supacode tab close -w $wt -t $tab --background >/dev/null 2>&1
case $(tab_state) in
  closed) print "closed tab $tab" ;;
  *) print "tab $tab still open after the close"; exit 1 ;;
esac
