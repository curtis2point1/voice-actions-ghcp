#!/bin/zsh -f
# front-check.sh: bin/va-front-check, the turn-time check of desk chat mode's switch-back item
# (specs/desk-chat-mode.md, decision 9), on a copy of mac/ in a temporary folder with its own run/,
# a stub supacode first on PATH (the tab in front from a file) and a stand-in for va-speak that only
# records that it ran. Each case: the item plays while still wanted, and is dropped, with its line in
# speak.log, once Curtis moved on, its summary was played or replaced, or its request was answered or
# said since. Two cases run it through bin/va-play, as the listener does, so the check runs at the
# item's turn in the copy's speech queue. Nothing plays and the live mac/run/ is never touched.
# About 2 s. Prints each check; exits 1 if any failed.
emulate zsh
setopt extendedglob

mac=${0:A:h:h}
T=$(mktemp -d ${TMPDIR:-/tmp}/front-check.XXXXXX) || exit 1
T=${T:A}
trap 'rm -rf $T' EXIT
M=$T/repo/mac R=$T/repo/mac/run
mkdir -p $T/stubs $T/zdot $M
cp -R $mac/config.sh $mac/bin $M/
print -r -- "#!/bin/zsh -f
[[ \"\$*\" == 'tab list -f' && -f $T/front ]] && cat $T/front; exit 0" > $T/stubs/supacode
print -r -- "#!/bin/zsh -f
print -r -- \"\$*\" >> $T/ran" > $T/speak
chmod +x $T/stubs/supacode $T/speak
export ZDOTDIR=$T/zdot PATH=$T/stubs:$PATH
unset VA_RUN

where=$(/bin/zsh -fc "source $M/config.sh; print -r -- \$VA_RUN")
[[ $where == $R ]] || { print "the copy's config points elsewhere: $where"; exit 1 }
[[ $(/bin/zsh -c "whence -p supacode") == $T/stubs/supacode ]] || { print "unsafe: supacode is not stubbed"; exit 1 }

pass=0 fail=0
check() {  # check <what> <value> <expected>
  if [[ $2 == "$3" ]]; then print -r -- "  ok   $1"; (( pass += 1 ))
  else print -r -- "  FAIL $1: got '$2', expected '$3'"; (( fail += 1 )); fi
}
S=supa-0a1b2c3d   # the tab ID in front, lower-cased, as the listener's zmx session
P=$R/pending/$S/n1.json W=$R/waiting/$S/1.txt
reset() {
  rm -rf $R $T/ran; mkdir -p $R/pending/$S $R/waiting/$S
  print -r -- 0A1B2C3D > $T/front
  print -r -- '{"session":"'$S'","nonce":"n1","spoken":false}' > $P
  print -r -- "The tests pass." > $W
}
fc() { /bin/zsh $M/bin/va-front-check $S --pending $P --unsaid --waiting $W -- $T/speak summary "The tests pass." }
ran() { [[ -f $T/ran ]] && print ran || print dropped }
why() { jq -r 'select(.kind == "switch back") | .why' $R/speak.log 2>/dev/null | tail -1 }

print "still wanted: it plays"
reset; fc; check "status" $? 0
check "the speech ran" "$(ran)" ran
check "its arguments" "$(<$T/ran)" "summary The tests pass."
check "no drop line" "$(why)" ""

print "Curtis moved on to another tab: dropped"
reset; print -r -- FFFF0000 > $T/front; fc
check "not run" "$(ran)" dropped
check "why" "$(why)" "moved on"
reset; rm -f $T/front; fc
check "no tab in front: not run" "$(ran)" dropped

print "the summary played by its own Stop-hook item, or replaced: dropped"
reset; rm -f $W; fc
check "not run" "$(ran)" dropped
check "why" "$(why)" "played or replaced"

print "the request answered or said since: dropped"
reset; : > $R/pending/$S/n1.decision; fc
check "answered (its decision file): not run" "$(ran)" dropped
check "why" "$(why)" answered
reset; rm -f $P; fc
check "its hook gone: not run" "$(ran)" dropped
reset; print -r -- '{"spoken":true}' > $P; fc
check "said since: not run" "$(ran)" dropped
check "why" "$(why)" said
reset; print -r -- '{"spoken":true}' > $P
/bin/zsh $M/bin/va-front-check $S --pending $P --waiting $W -- $T/speak summary x
check "already said when queued (no --unsaid): it plays" "$(ran)" ran

print "a request alone, and a summary alone"
reset; /bin/zsh $M/bin/va-front-check $S --pending $P --unsaid -- $T/speak short "Claude asks."
check "the request plays" "$(ran)" ran
reset; /bin/zsh $M/bin/va-front-check $S --waiting $W -- $T/speak summary x
check "the summary plays" "$(ran)" ran

print "through va-play, as the listener queues it"
reset; /bin/zsh $M/bin/va-play $M/bin/va-front-check $S --pending $P --unsaid --waiting $W -- $T/speak summary x
check "played at its turn" "$(ran)" ran
check "va-play's queue line" "$(jq -r 'select(.kind == "queue") | "\(.item) \(.result)"' $R/speak.log | tail -1)" "play played"
reset; print -r -- FFFF0000 > $T/front
/bin/zsh $M/bin/va-play $M/bin/va-front-check $S --waiting $W -- $T/speak summary x
check "moved on before its turn: dropped" "$(ran) $(why)" "dropped moved on"

print "usage"
/bin/zsh $M/bin/va-front-check 2>/dev/null; check "no arguments: exit 64" $? 64
/bin/zsh $M/bin/va-front-check $S --waiting $W 2>/dev/null; check "no command: exit 64" $? 64

print
print "$pass passed, $fail failed"
(( fail == 0 ))
