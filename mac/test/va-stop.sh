#!/bin/zsh -f
# va-stop.sh: bin/va-stop on a copy of mac/ in a temporary folder with its own run/, a compiled
# stand-in for build/release/va-listen (it waits until killed) and a silent va-speak. The copy's real
# va-keep runs the stand-in. va-stop must stop exactly the copy's loop and listener, by pid, and leave
# running a process whose command line only mentions them (a session whose prompt names them, VA-84)
# and a `va-listen --suggestion`. It also stops the real stall watchdog (bin/va-watchdog, on an empty
# session-state), found by run/watchdog.pid and its command line's end, and leaves running a process
# that pid file names when its command line doesn't end that way. Every process here is stopped by
# pid; the live listener and mac/run/ are never touched. About 5 s. Prints each check; exits 1 if any
# failed.
emulate zsh
setopt extendedglob

mac=${0:A:h:h}
T=$(mktemp -d ${TMPDIR:-/tmp}/va-stop.XXXXXX) || exit 1
T=${T:A}
M=$T/repo/mac R=$T/repo/mac/run
typeset -a started   # every pid this test started, for the cleanup
cleanup() {
  local pid
  for pid in $started $(exact "/bin/zsh $M/bin/va-keep") $(exact $M/build/release/va-listen); do
    kill $pid 2>/dev/null
  done
  rm -rf $T
}
trap cleanup EXIT
mkdir -p $M/build/release
cp -R $mac/config.sh $mac/bin $M/
unset VA_RUN

where=$(/bin/zsh -fc "source $M/config.sh; print -r -- \$VA_MAC \$VA_RUN")
[[ $where == "$M $R" ]] || { print "the copy's config points elsewhere: $where"; exit 1 }

# The stand-in listener: a binary, as the real one is, so its command line is just its path. On
# SIGTERM it writes its parent's pid to $VA_STOP_TEST_PPID: 1 when its loop had already gone, so the
# loop was stopped first; the loop's pid when the listener was stopped first.
print -r -- '#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
static void term(int s) {
  const char *f = getenv("VA_STOP_TEST_PPID"); FILE *o = f ? fopen(f, "w") : NULL;
  if (o) { fprintf(o, "%d\n", (int)getppid()); fclose(o); }
  _exit(0);
}
int main(void) { signal(SIGTERM, term); for (;;) pause(); }' > $T/wait.c
cc -o $M/build/release/va-listen $T/wait.c || { print "cc failed"; exit 1 }
# va-keep says "Listener restarted." after a crash: silent here.
print -r -- '#!/bin/zsh -f' > $M/bin/va-speak

exact() {  # exact <command line>: the pids whose command line is exactly that
  local pid args
  ps -axww -o pid=,args= | while read -r pid args; do [[ $args == "$1" ]] && print -r -- $pid; done
}
alive() { kill -0 $1 2>/dev/null }
wait_for() {  # wait_for <tenths> <command...>
  local i
  for i in {1..$1}; do "$@[2,-1]" && return 0; sleep 0.1; done
  return 1
}
listening() { [[ -n $(exact $M/build/release/va-listen) ]] }

pass=0 fail=0
check() {  # check <what> <value> <expected>
  if [[ $2 == "$3" ]]; then print -r -- "  ok   $1"; (( pass += 1 ))
  else print -r -- "  FAIL $1: got '$2', expected '$3'"; (( fail += 1 )); fi
}

print "nothing running"
print chat > $R/desk-mode   # desk chat mode's run file (specs/desk-chat-mode.md, decision 4)
out=$(zsh -f $M/bin/va-stop 2>&1); check "exit" $? 0
check "says so" "$out" "not running"
check "desk chat mode's run file removed" "$([[ -e $R/desk-mode ]] && print there)" ""

# Decoys: a process whose command line holds the old stop command and both full paths, and a
# Stop hook's `va-listen --suggestion`.
perl -e 'sleep 60' -- "prompt: pkill -f bin/va-keep; pkill -f 'build/release/va-listen\$' ($M/bin/va-keep, $M/build/release/va-listen)" &
decoy=$!; started+=($decoy)
$M/build/release/va-listen --suggestion supa-test &
suggestion=$!; started+=($suggestion)

print "the loop and its listener: the loop first"
VA_STOP_TEST_PPID=$T/ppid perl -MPOSIX -e 'setsid(); exec @ARGV' $M/bin/va-keep >> $R/listener.out 2>&1 < /dev/null &
keep=$!; started+=($keep)
wait_for 30 listening; check "the listener started" $? 0
check "the loop's command line" "$(exact "/bin/zsh $M/bin/va-keep")" $keep
check "the listener is the loop's child" "$(ps -o ppid= -p $(exact $M/build/release/va-listen) | tr -d ' ')" $keep
print chat > $R/desk-mode
out=$(zsh -f $M/bin/va-stop 2>&1); check "exit" $? 0
check "says so" "$out" stopped
check "desk chat mode's run file removed" "$([[ -e $R/desk-mode ]] && print there)" ""
alive $keep; check "the loop is gone" $? 1
check "the listener is gone" "$(exact $M/build/release/va-listen)" ""
check "the loop was gone when the listener was stopped" "$(<$T/ppid)" 1
alive $decoy; check "the process that only mentions them still runs" $? 0
alive $suggestion; check "va-listen --suggestion still runs" $? 0

print "between a crash and its restart (no listener to find): the loop is stopped, so nothing restarts"
perl -MPOSIX -e 'setsid(); exec @ARGV' $M/bin/va-keep >> $R/listener.out 2>&1 < /dev/null &
keep=$!; started+=($keep)
wait_for 30 listening; check "the listener started" $? 0
kill -SEGV $(exact $M/build/release/va-listen)
wait_for 10 grep -q '"event":"restarted"' $R/listener.log; check "the loop saw the crash" $? 0
out=$(zsh -f $M/bin/va-stop 2>&1); check "exit" $? 0
check "says so" "$out" stopped
sleep 1.5
alive $keep; check "the loop is gone" $? 1
check "no listener started again" "$(exact $M/build/release/va-listen)" ""

print "the stall watchdog: the real script, found by its pid file and command line"
mkdir -p $M/visual $M/watchdog $T/state
cp $mac/visual/server.py $mac/visual/status.py $M/visual/
cp $mac/watchdog/stall.py $mac/watchdog/recover.py $M/watchdog/
start_watchdog() {
  VA_RUN=$R VA_COPILOT_STATE=$T/state VA_WATCHDOG_POLL_S=0.2 \
    perl -MPOSIX -e 'setsid(); exec @ARGV' /usr/bin/python3 -I $M/bin/va-watchdog >> $R/watchdog.out 2>&1 < /dev/null &
  started+=($!)
  wait_for 30 test -s $R/watchdog.pid
}
start_watchdog; check "it started" $? 0
wd=$(<$R/watchdog.pid); started+=($wd)
check "its command line ends with -I and its path" "${$(ps -o args= -p $wd)##* -I }" $M/bin/va-watchdog
out=$(zsh -f $M/bin/va-stop 2>&1); check "exit" $? 0
check "says so" "$out" stopped
alive $wd; check "it is gone" $? 1
check "its pid file removed" "$([[ -e $R/watchdog.pid ]] && print yes || print no)" no

print "with the loop and its listener: all three stopped"
start_watchdog; wd=$(<$R/watchdog.pid); started+=($wd)
perl -MPOSIX -e 'setsid(); exec @ARGV' $M/bin/va-keep >> $R/listener.out 2>&1 < /dev/null &
keep=$!; started+=($keep)
wait_for 30 listening; check "the listener started" $? 0
out=$(zsh -f $M/bin/va-stop 2>&1); check "exit" $? 0
check "says so" "$out" stopped
alive $wd; check "the watchdog is gone" $? 1
alive $keep; check "the loop is gone" $? 1
check "the listener is gone" "$(exact $M/build/release/va-listen)" ""

print "a pid file naming another process: left running"
perl -e 'sleep 60' -- " -I $M/bin/va-watchdog-not" &
other=$!; started+=($other)
print $other > $R/watchdog.pid
out=$(zsh -f $M/bin/va-stop 2>&1); check "says so" "$out" "not running"
alive $other; check "the other process still runs" $? 0
rm -f $R/watchdog.pid

print "$pass passed, $fail failed"
(( fail == 0 ))
