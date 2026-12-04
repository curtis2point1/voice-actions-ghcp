#!/bin/zsh -f
# va-a-mode.sh: bin/va-a-mode, A's mode switch (specs/multi-segment-prompts.md, decision 31), on a copy
# of mac/ in a temporary folder with its own run/ and config.local.sh. The real config.local.sh and
# the live mac/run/ are never touched. Under 1 s. Prints each check; exits 1 if any failed.
emulate zsh

mac=${0:A:h:h}
T=$(mktemp -d ${TMPDIR:-/tmp}/va-a-mode.XXXXXX) || exit 1
T=${T:A}
trap 'rm -rf $T' EXIT
M=$T/repo/mac R=$T/repo/mac/run
mkdir -p $M $R
cp -R $mac/config.sh $mac/bin $M/
unset VA_RUN VA_A_MODE

# Nothing runs unless the copy's config points at the copy.
where=$(/bin/zsh -fc "source $M/config.sh; print -r -- \$VA_MAC \$VA_RUN")
[[ $where == "$M $R" ]] || { print "the copy's config points elsewhere: $where"; exit 1 }

pass=0 fail=0
check() {  # check <what> <value> <expected>
  if [[ $2 == $3 ]]; then (( pass++ )); print "ok   $1"
  else (( fail++ )); print "FAIL $1: got [$2], expected [$3]"; fi
}

check "default with no config.local.sh" "$($M/bin/va-a-mode)" "A mode parts"
check "status says the same" "$($M/bin/va-a-mode status)" "A mode parts"
print -rl -- 'VA_AGENT=copilot' '  VA_SUMMARY_EFFORT=medium' > $M/config.local.sh
check "a switch" "$($M/bin/va-a-mode hold-to-send)" "A mode hold-to-send"
check "written as one line, others kept" "$(<$M/config.local.sh)" $'VA_AGENT=copilot\n  VA_SUMMARY_EFFORT=medium\nVA_A_MODE=hold-to-send'
check "read back" "$($M/bin/va-a-mode status)" "A mode hold-to-send"
check "switched back, the line replaced" "$($M/bin/va-a-mode parts; grep -c '^VA_A_MODE=' $M/config.local.sh; grep '^VA_A_MODE=' $M/config.local.sh)" $'A mode parts\n1\nVA_A_MODE=parts'
check "logged" "$(grep -c 'va-a-mode ' $R/delivery.log)" 2
check "the environment doesn't set it, as the listener reads only the file" "$(VA_A_MODE=hold-to-send $M/bin/va-a-mode)" "A mode parts"
# Lines written by hand read as the listener reads them (VoiceCore's aModeSetting has the same cases).
print -rl -- 'VA_A_MODE=hold-to-send # kept for this Mac' > $M/config.local.sh
check "a comment after the value" "$($M/bin/va-a-mode)" "A mode hold-to-send"
print -rl -- 'export VA_A_MODE=hold-to-send' > $M/config.local.sh
check "an export line" "$($M/bin/va-a-mode)" "A mode hold-to-send"
print -rl -- 'VA_A_MODE=hold' > $M/config.local.sh
check "a value that isn't a mode is parts" "$($M/bin/va-a-mode)" "A mode parts"
print -rl -- 'VA_A_MODE=parts' > $M/config.local.sh
$M/bin/va-a-mode push >/dev/null 2>&1
check "an unknown mode is refused" "$? $(grep '^VA_A_MODE=' $M/config.local.sh)" "64 VA_A_MODE=parts"

print "$pass passed, $fail failed"
(( fail == 0 ))
