#!/bin/zsh -f
# tts-server.sh: bin/va-tts-server's stop on a copy of mac/ in a temporary folder, with a compiled
# stand-in for the Kokoro server's Python (it waits until killed), run with the command line start
# gives the real one (<python> -I <copy's tts/kokoro-server.py> <port> <model> <voice>). stop must kill
# exactly that process, by pid, and leave running a process whose command line only mentions the
# script's path (a summary call carrying a turn's text) and another checkout's server. status follows
# the same match; it also asks 127.0.0.1:$VA_KOKORO_PORT/health (read-only), so its cases are skipped
# when the live server answers there. Every process here is started and stopped by pid; the live
# Kokoro server and mac/run/ are never touched (stop asks no port). About 2 s. Prints each check;
# exits 1 if any failed.
emulate zsh
setopt extendedglob

mac=${0:A:h:h}
T=$(mktemp -d ${TMPDIR:-/tmp}/va-tts-server.XXXXXX) || exit 1
T=${T:A}
M=$T/repo/mac
typeset -a started   # every pid this test started, for the cleanup
cleanup() { local pid; for pid in $started; do kill $pid 2>/dev/null; done; rm -rf $T }
trap cleanup EXIT
mkdir -p $M/tts $T/py $T/other/tts
cp -R $mac/config.sh $mac/bin $M/
unset VA_RUN

where=$(/bin/zsh -fc "source $M/config.sh; print -r -- \$VA_MAC")
[[ $where == $M ]] || { print "the copy's config points elsewhere: $where"; exit 1 }

# The stand-in Python: a binary, so its command line is exactly what it was given.
print -r -- '#include <unistd.h>
int main(void) { for (;;) pause(); }' > $T/wait.c
cc -o $T/py/python $T/wait.c || { print "cc failed"; exit 1 }
SERVER=$M/tts/kokoro-server.py

pass=0 fail=0
check() {  # check <what> <value> <expected>
  if [[ $2 == "$3" ]]; then print -r -- "  ok   $1"; (( pass += 1 ))
  else print -r -- "  FAIL $1: got '$2', expected '$3'"; (( fail += 1 )); fi
}
alive() { kill -0 $1 2>/dev/null && print yes || print no }
gone_within() {  # gone_within <tenths> <pid>
  local i
  for i in {1..$1}; do kill -0 $2 2>/dev/null || return 0; sleep 0.1; done
  return 1
}

print "nothing running"
check "stop" "$(zsh -f $M/bin/va-tts-server stop 2>&1)" stopped

# Decoys: a summary call whose prompt holds the server's command line, and another checkout's server.
perl -e 'sleep 60' -- "copilot -p summarize: $T/py/python -I $SERVER 7423 model af_heart" &
decoy=$!; started+=($decoy)
$T/py/python -I $T/other/tts/kokoro-server.py 7423 model af_heart &
other=$!; started+=($other)

print "the copy's server"
$T/py/python -I $SERVER 7423 mlx-community/Kokoro-82M-bf16 af_heart &
server=$!; started+=($server)
sleep 0.2
port=$(/bin/zsh -fc "source $M/config.sh; print -r -- \$VA_KOKORO_PORT")
live=; curl -s -m 1 -o /dev/null --fail http://127.0.0.1:$port/health && live=1
if [[ -z $live ]]; then
  zsh -f $M/bin/va-tts-server status > /dev/null 2>&1; check "status sees its process (starting: nothing answers)" $? 3
else print -r -- "  skip status: the live Kokoro server answers on $port"
fi
check "stop" "$(zsh -f $M/bin/va-tts-server stop 2>&1)" stopped
gone_within 20 $server; check "the server is gone" $? 0
check "the summary call that mentions its path still runs" "$(alive $decoy)" yes
check "another checkout's server still runs" "$(alive $other)" yes
if [[ -z $live ]]; then
  zsh -f $M/bin/va-tts-server status > /dev/null 2>&1; check "status: stopped" $? 1
fi
check "the stop is logged" "$(grep -c 'stopped by va-tts-server' $M/run/kokoro.log)" 1

print "$pass passed, $fail failed"
(( fail == 0 ))
