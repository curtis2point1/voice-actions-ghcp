# The speech queue for automatic speech: sourced by hooks/stop.sh (the summary or its tone),
# hooks/permission.sh (the request), bin/va-play (a session's own sound) and bin/va-alert (the
# Copilot stall watchdog's warning, priority 0, item "stall"), after config.sh. One item plays at a time, never during a take
# (the listener's run/recording) or just after a press (its run/hold), never over other speech (a
# va-speak running), no summary while one is paused (run/paused.json), and nothing at all while the
# speaker guard is on (run/speaker-guard, below), in ticket order: permission requests first, then
# summaries by when their Stop hook started.
#
#   vq_join <priority> <item>     take a ticket: run/queue/<priority>-<generated>-<owner pid>, holding
#                                 its deadline. priority 0 is a permission request (each its own, so
#                                 requests play oldest first), 1 a summary;
#                                 <generated> is START (common.sh), zero-padded, so a plain sort is
#                                 the play order. Sets VQ_TICKET.
#   vq_wait <result> <cmd...>     wait for the turn, polling. <cmd> says whether the item is still
#                                 wanted; when it fails, the wait ends with <result>. Returns 0 at the
#                                 turn, holding run/queue.lock, with the ticket gone; 1 otherwise, with
#                                 VQ_RESULT set (<result>, "gave up" past the deadline, or "ended"
#                                 when the ticket was removed, as the hook's EXIT trap does).
#   vq_leave <result>             remove the ticket and log the item's line in run/speak.log:
#                                 waited_s, the time in vq_wait (sets VQ_WAITED_S), and waited_for,
#                                 that time split by what held it: ahead, recording, hold, speech,
#                                 paused or guard.
#   vq_settle <cmd...>            the last look, right before va-speak or afplay, holding the lock:
#                                 waits while a take or a press's hold is live, or speech plays, then
#                                 runs <cmd> again.
#                                 Fails when the item is no longer wanted, or the speaker guard came on
#                                 (the caller logs a second line with vq_leave). Sets VQ_SETTLED_S, the
#                                 time it waited.
#   vq_release                    release run/queue.lock once the item has played.
#
# The lock is held from the turn until the item has played (speech or tone), so the next item waits
# for the whole of it, the tone included, which no process pattern matches.
# Speech the listener asks for (names, replays, replies) doesn't queue: it plays at once, and the
# queue waits while it plays, and for 1.5 s after any press that stops speech (run/hold), until
# that press's own speech has started.
# The race left: the listener writes run/recording or run/hold before its pkill of speech, so a
# va-speak started after vq_settle's last look is still stopped by that press's pkill, unless it
# starts after the pkill. That needs the time from the last look to va-speak's start (a fork) to be
# longer than the press's time from writing the file to its pkill (for A, Y and Start, va-record's
# launch).
zmodload zsh/datetime zsh/system zsh/zselect
VQ_DIR=$VA_RUN/queue VQ_LOCK=$VA_RUN/queue.lock VQ_MARKER=$VA_RUN/recording VQ_HOLD=$VA_RUN/hold
VQ_PAUSED=$VA_RUN/paused.json VQ_GUARD=$VA_RUN/speaker-guard VQ_REMOTE=$VA_RUN/remote/active
# How long an item may wait: a summary from its Stop hook's start; a permission request from its
# hook's start, leaving 10 s of its wait for R or X. The default here, 40 s, is for the hook that
# waits 50 s; the hook that waits up to 3540 s (step 12, specs/mac-copilot-cli.md) sets its own
# before sourcing this, 3530 s. The environment wins, for tests.
: ${VA_QUEUE_SUMMARY_CAP_S:=120} ${VA_QUEUE_PERMISSION_CAP_S:=40}
VQ_POLL_CS=15   # hundredths of a second between looks
# Speech now playing: va-speak, as the listener's speechProcessPattern starts, for this checkout's
# va-speak only (the hooks and the listener both run $VA_MAC/bin/va-speak). And this checkout's
# listener, for the pause.
VQ_SPEECH="^/bin/zsh ${VA_MAC//./\\.}/bin/va-speak "
VQ_LISTENER="${VA_MAC//./\\.}/build/release/va-listen( [^-]|\$)"   # not its one-shot --suggestion or --accept runs
VQ_TICKET= VQ_ITEM= VQ_RESULT= VQ_LOCKFD= VQ_WAIT_START= VQ_WAITED_S=0 VQ_SETTLED_S=0
typeset -gA VQ_WAITED=(ahead 0 recording 0 hold 0 speech 0 paused 0 guard 0)

vq_join() {  # vq_join <priority> <item>
  local cap=$VA_QUEUE_SUMMARY_CAP_S
  [[ $1 == 0 ]] && cap=$VA_QUEUE_PERMISSION_CAP_S
  VQ_ITEM=$2
  mkdir -p $VQ_DIR
  VQ_TICKET=$VQ_DIR/$1-$(printf '%017.6f' $START)-$$
  print -r -- $(( START + cap )) > $VQ_TICKET
}

# A ticket is live while its owner runs and it is under its deadline; others are removed.
vq_live() {  # vq_live <ticket>
  local deadline
  [[ -f $1 ]] && kill -0 ${1##*-} 2>/dev/null || return 1
  deadline=$(<$1) 2>/dev/null
  [[ $deadline == <->(|.<->) ]] && (( EPOCHREALTIME <= deadline ))
}
# The first live ticket, pruning the others ahead of it.
vq_first() {
  local t
  for t in $VQ_DIR/*(Non); do
    vq_live $t && { print -r -- $t; return }
    rm -f -- $t
  done
}
# The listener's files count only while their pid is a running va-listen (VoiceCore's
# RecordingMarker.isLive and QueueHold.isLive), so a crashed listener's file never blocks speech.
vq_listener_pid() {  # vq_listener_pid <pid>
  [[ $1 == <-> ]] && [[ $(ps -o command= -p $1 2>/dev/null) == *build/release/va-listen* ]]
}
vq_recording() {
  [[ -f $VQ_MARKER ]] || return 1
  vq_listener_pid "$(jq -r '.pid // empty' $VQ_MARKER 2>/dev/null)"
}
# run/hold: written by the listener's stopSpeech() (and by Select before it says the persona), live
# until its `until`.
vq_hold() {
  local pid until
  [[ -f $VQ_HOLD ]] || return 1
  read -r pid until <<< "$(jq -r '"\(.pid // "") \(.until // "")"' $VQ_HOLD 2>/dev/null)"
  [[ $until == <->(|.<->) ]] && (( EPOCHREALTIME < until )) && vq_listener_pid $pid
}
# A summary paused by an X tap holds new summaries of its own tab until it is resumed or a press
# cancels the pause (Curtis, 2026-11-12); past its cap a summary gives up and stays in run/waiting/.
# Other tabs' summaries play as usual, a background tab's as its tone, since nothing plays during a
# pause (Curtis, 2026-11-14); only the paused tab's own would replace the audio its pause resumes. A
# pause that names no session holds every summary. Not a permission request, and only while this
# checkout's listener runs: with none, nothing would ever cancel it.
vq_paused() {
  [[ $VQ_ITEM == summary && -f $VQ_PAUSED ]] && pgrep -qf $VQ_LISTENER || return 1
  local session=$(jq -r '.session // empty' $VQ_PAUSED 2>/dev/null)
  [[ -z $session || $session == ${ZMX_SESSION-} ]]
}
# The speaker guard (specs/controller-lock.md, D6): the listener writes run/speaker-guard when the
# Mac's output moves off a headset, and removes it at the unlock or when a headset connects. While it
# exists every item waits, permission requests too, held rather than dropped: one whose deadline
# passes ends as at any deadline, its waiting file kept for L, B and the D-pad after the unlock. The
# file counts with no pid check, unlike run/recording and run/hold, so a crashed or stopped listener
# can't let held speech out on the speakers. Not in the phone's Mac mode (run/remote/active): the
# items go to the phone, and va-speak's own check holds one that falls back to playing here. A caller
# whose sound plays on the Mac in any mode sets VQ_PLAYS_HERE=1, so the guard covers it in Mac mode
# too: bin/va-play for a local command (not va-speak or va-front-check), which in Mac mode then ends
# its wait at once rather than holding the queue's head.
vq_guard() { [[ -e $VQ_GUARD ]] && [[ -n ${VQ_PLAYS_HERE-} || ! -e $VQ_REMOTE ]] }
# What holds the item back now: ahead, guard, recording, hold, speech or paused; nothing at its turn.
vq_blocker() {
  [[ $(vq_first) == $VQ_TICKET ]] || { print ahead; return }
  vq_guard && { print guard; return }
  vq_recording && { print recording; return }
  vq_hold && { print hold; return }
  pgrep -qf $VQ_SPEECH && { print speech; return }
  vq_paused && { print paused; return }
}

vq_wait() {  # vq_wait <result> <cmd...>
  local unwanted=$1 deadline why= last=$EPOCHREALTIME
  shift
  VQ_WAIT_START=$EPOCHREALTIME
  deadline=$(<$VQ_TICKET) 2>/dev/null
  while true; do
    [[ -n $why ]] && (( VQ_WAITED[$why] += EPOCHREALTIME - last ))
    last=$EPOCHREALTIME why=
    [[ -f $VQ_TICKET ]] || { VQ_RESULT=ended; return 1 }
    "$@" || { VQ_RESULT=$unwanted; return 1 }
    (( EPOCHREALTIME <= deadline )) || { VQ_RESULT="gave up"; return 1 }
    why=$(vq_blocker)
    if [[ -z $why ]]; then
      # Another item's turn holds the lock until it has played: that counts as speech.
      if zsystem flock -t 0 -f VQ_LOCKFD $VQ_LOCK 2>/dev/null; then
        why=$(vq_blocker)   # again under the lock: nothing may have started since
        if [[ -z $why ]]; then
          # And whether it is still wanted, after that last look.
          "$@" || { vq_release; VQ_RESULT=$unwanted; return 1 }
          rm -f -- $VQ_TICKET
          return 0
        fi
        vq_release
      else
        why=speech
      fi
    fi
    zselect -t $VQ_POLL_CS
  done
}

vq_settle() {  # vq_settle <cmd...>
  local t0=$EPOCHREALTIME
  # Speech too: a take or press it waited for may end with the listener's own speech playing (a
  # reply, a tab's name), which must finish first.
  # The guard fails it, since it has no deadline of its own: an item that passed vq_wait just before
  # the drop ends as at its deadline.
  while vq_recording || vq_hold || pgrep -qf $VQ_SPEECH; do vq_guard && break; zselect -t $VQ_POLL_CS; done
  VQ_SETTLED_S=$(printf %.1f $(( EPOCHREALTIME - t0 )))
  vq_guard && return 1
  "$@"
}

vq_release() {
  [[ -n $VQ_LOCKFD ]] && zsystem flock -u $VQ_LOCKFD 2>/dev/null
  VQ_LOCKFD=
}

vq_leave() {  # vq_leave <result>
  local k
  rm -f -- $VQ_TICKET
  VQ_WAITED_S=$(printf %.1f $(( EPOCHREALTIME - ${VQ_WAIT_START:-$EPOCHREALTIME} )))
  for k in ${(k)VQ_WAITED}; do VQ_WAITED[$k]=$(printf %.1f ${VQ_WAITED[$k]}); done
  jq -nc --arg at "$(date +%H:%M:%S)" --arg item $VQ_ITEM --arg session "${ZMX_SESSION-}" \
    --arg queued_at "$(strftime %H:%M:%S ${START%.*})" --argjson waited_s $VQ_WAITED_S \
    --argjson ahead ${VQ_WAITED[ahead]} --argjson recording ${VQ_WAITED[recording]} \
    --argjson hold ${VQ_WAITED[hold]} --argjson speech ${VQ_WAITED[speech]} \
    --argjson paused ${VQ_WAITED[paused]} --argjson guard ${VQ_WAITED[guard]} --arg result "$1" \
    '{at: $at, kind: "queue", item: $item, session: $session, queued_at: $queued_at, waited_s: $waited_s,
      waited_for: {ahead: $ahead, recording: $recording, hold: $hold, speech: $speech, paused: $paused, guard: $guard},
      result: $result}' >> $VA_RUN/speak.log
}

# The lock file must exist for zsystem flock.
[[ -e $VQ_LOCK ]] || : >> $VQ_LOCK
