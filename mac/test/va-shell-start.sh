#!/bin/zsh -f
# va-shell-start.sh: bin/va-shell-start (specs/archive/copilot-voice-parity.md, decision D, step 8) on a copy
# of mac/ in a temporary folder, with a stub va-start that records each run and then sleeps 2 s. It
# runs once in a Copilot Supacode tab's shell, and never with VA_AGENT=claude, without ZMX_SESSION,
# with stdin from /dev/null (as va-check's `zsh -ic` gives it), with stdout not a terminal, or in a
# background or detached session; it returns in under 0.2 s while the stub sleeps. The terminal cases
# run under macOS's `script -q /dev/null`, so the script has one. The live listener is never touched.
# About 4 s. Prints each check; exits 1 if any failed.
emulate zsh
setopt extendedglob
zmodload zsh/datetime

mac=${0:A:h:h}
T=$(mktemp -d ${TMPDIR:-/tmp}/va-shell-start.XXXXXX) || exit 1
T=${T:A}
trap 'rm -rf $T' EXIT
M=$T/repo/mac
mkdir -p $M
cp -R $mac/config.sh $mac/bin $M/
unset VA_RUN VA_AGENT CLAUDE_JOB_DIR COPILOT_DETACHED_SESSION VA_SUMMARY

where=$(/bin/zsh -fc "source $M/config.sh; print -r -- \$VA_MAC")
[[ $where == $M ]] || { print "the copy's config points elsewhere: $where"; exit 1 }
print -r -- "#!/bin/zsh -f
print -r -- \"\$\$ \$(ps -o pgid= -p \$\$)\" >> $T/ran; sleep 2" > $M/bin/va-start
chmod +x $M/bin/va-start

pass=0 fail=0
check() {  # check <what> <value> <expected>
  if [[ $2 == "$3" ]]; then print -r -- "  ok   $1"; (( pass += 1 ))
  else print -r -- "  FAIL $1: got '$2', expected '$3'"; (( fail += 1 )); fi
}
runs() { local n=0; [[ -f $T/ran ]] && n=$(wc -l < $T/ran | tr -d ' '); print $n }
agent() { print -r -- "VA_AGENT=$1" > $M/config.local.sh }
# in_tab <command>: <command> run by zsh in a terminal (script's pty), as the tab's shell runs the
# line; prints what it printed and how long va-shell-start took, in ms. script echoes the EOF of its
# own stdin (/dev/null) as "^D" and two backspaces first, and ends lines with \r: both are dropped.
in_tab() {
  script -q /dev/null /bin/zsh -fc "zmodload zsh/datetime; t=\$EPOCHREALTIME; $1; print -r -- ms=\$(( (EPOCHREALTIME - t) * 1000 ))" \
    < /dev/null 2>&1 | tr -d '\r\b' | sed 's/^\^D//'
}
settle() { sleep 0.5 }   # the detached stub has written its line
# ran_once: wait up to 3 s for the detached stub's line, so a slow start under load (a full test run)
# isn't counted as no run here, nor lands in the next case's count.
ran_once() { local until=$(( EPOCHREALTIME + 3 )); while [[ $(runs) != 1 ]] && (( EPOCHREALTIME < until )); do sleep 0.1; done }
S=$M/bin/va-shell-start

print "a Copilot Supacode tab's own shell"
agent copilot
in_tab "ZMX_SESSION= $S" > /dev/null   # a first, cold zsh and script start (over 0.1 s here) isn't timed
rm -f $T/ran
out=$(ZMX_SESSION=supa-test in_tab $S)
ran_once; settle
check "va-start ran once" "$(runs)" 1
check "it printed nothing" "${out%%ms=*}" ""
ms=${${out##*ms=}%%.*}
check "it returned in under 0.2 s while va-start sleeps (took ${ms} ms)" "$(( ms < 200 ))" 1
check "va-start leads its own process group (setsid), off the tab's terminal" \
  "$(read -r pid pgid < $T/ran; [[ $pid == $pgid ]] && print own)" own

print "never"
for name env_set in "VA_AGENT=claude (a Claude Code Mac)" "" \
                    "no ZMX_SESSION (outside Supacode)" "ZMX_SESSION=" \
                    "CLAUDE_JOB_DIR set (a background session)" "CLAUDE_JOB_DIR=/tmp/job" \
                    "COPILOT_DETACHED_SESSION=1 (Copilot's detached run)" "COPILOT_DETACHED_SESSION=1" \
                    "VA_SUMMARY set (the summary call)" "VA_SUMMARY=1"; do
  [[ $name == VA_AGENT=claude* ]] && agent claude || agent copilot
  rm -f $T/ran
  out=$(env ZMX_SESSION=supa-test ${env_set:+$env_set} zsh -fc "$(typeset -f in_tab); in_tab $S")
  settle
  check "$name: no run, nothing printed" "$(runs) ${out%%ms=*}" "0 "
done
agent copilot
rm -f $T/ran
out=$(ZMX_SESSION=supa-test in_tab "$S < /dev/null")
settle
check "stdin from /dev/null (va-check's zsh -ic): no run" "$(runs) ${out%%ms=*}" "0 "
rm -f $T/ran
out=$(ZMX_SESSION=supa-test in_tab "$S > $T/out.txt")
settle
check "stdout not a terminal: no run" "$(runs) $(cat $T/out.txt)" "0 "
rm -f $T/ran
ZMX_SESSION=supa-test $S < /dev/null > /dev/null
settle
check "no terminal at all: no run" "$(runs)" 0
rm -f $M/config.local.sh $T/ran
out=$(ZMX_SESSION=supa-test in_tab $S)
settle
check "no config.local.sh (config.sh's default, claude): no run" "$(runs) ${out%%ms=*}" "0 "

sleep 2   # the stub's sleep, before its folder goes
print "$pass passed, $fail failed"
(( fail == 0 ))
