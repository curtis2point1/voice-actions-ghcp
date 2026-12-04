#!/bin/zsh -f
# va-send.sh: what bin/va-send hands zmx, on a copy of mac/ in a temporary folder with its own run/
# and a stub zmx that records each send. zmx 0.8.1 drops a send of more than about 4 KB and still
# exits 0 (2026-11-14: 4088 bytes always arrived, 4090 mostly not), so no send may pass 4088 bytes,
# and the sends together must be the text exactly. The live mac/run/ and zmx are never touched.
# About 2 s. Prints each check; exits 1 if any failed.
emulate zsh
setopt extendedglob

mac=${0:A:h:h}
T=$(mktemp -d ${TMPDIR:-/tmp}/va-send.XXXXXX) || exit 1
T=${T:A}
trap 'rm -rf $T' EXIT
M=$T/repo/mac R=$T/repo/mac/run
mkdir -p $M $T/stubs
cp -R $mac/config.sh $mac/bin $M/
unset VA_RUN

# Nothing runs unless the copy's config points at the copy.
where=$(/bin/zsh -fc "source $M/config.sh; print -r -- \$VA_MAC \$VA_RUN")
[[ $where == "$M $R" ]] || { print "the copy's config points elsewhere: $where"; exit 1 }

# The stub zmx: `list --short` shows the one session; each `send` appends its text to sent.bin and
# its size in bytes to sizes.
print -r -- "#!/bin/zsh -f
case \$1 in
  list) print supa-test ;;
  send) print -rn -- \"\$3\" >> $T/sent.bin; print -rn -- \"\$3\" | wc -c | tr -d ' ' >> $T/sizes ;;
esac" > $T/stubs/zmx
chmod +x $T/stubs/zmx
export PATH=$T/stubs:$PATH LANG=en_US.UTF-8
mkdir -p $R/voice && : > $R/voice/supa-test

pass=0 fail=0
check() {  # check <what> <value> <expected>, compared as text: the paste's markers hold ~ and [
  if [[ $2 == "$3" ]]; then print -r -- "  ok   $1"; (( pass += 1 ))
  else print -r -- "  FAIL $1: got '$2', expected '$3'"; (( fail += 1 )); fi
}
send() {  # send [--paste] <text>: va-send it, from a file, after clearing the stub's record
  local paste=(); [[ $1 == --paste ]] && { paste=(--paste); shift }
  print -rn -- "$1" > $T/text.txt
  rm -f $T/sent.bin $T/sizes
  zsh -f $M/bin/va-send $paste supa-test $T/text.txt
}
sent() { cat $T/sent.bin }
under_limit() {  # under_limit <what>: the largest send was 4088 bytes or less
  local largest=${${(On)${(f)"$(<$T/sizes)"}}[1]}
  check "$1 (largest $largest bytes)" $(( largest <= 4088 )) 1
}

# A long prompt: 200 lines, accents, dashes and emoji, about 13 KB.
long=""
for i in {1..200}; do long+="Line $i: the café's note — step $i 😀 of the work"$'\n'; done
long=${long%$'\n'}

print "a long paste (Start's paste)"
send --paste $long; check "exit" $? 0
check "the sends are the bracketed paste, then Return" "$(sent)" $'\e[200~'"$long"$'\e[201~\r'
under_limit "no send over 4088 bytes"
check "logged" "$(tail -1 $R/delivery.log | cut -d' ' -f3-)" "supa-test pasted ${#long} characters"

print "a short paste"
send --paste $'Two lines\nof text.'; check "exit" $? 0
check "one bracketed paste, then Return" "$(sent)" $'\e[200~Two lines\nof text.\e[201~\r'

print "a long typed prompt"
send $long; check "exit" $? 0
check "the sends are the text on one line, then Return" "$(sent)" "${long//$'\n'/ }"$'\r'
under_limit "no send over 4088 bytes"

print "$pass passed, $fail failed"
(( fail == 0 ))
