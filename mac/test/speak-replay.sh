#!/bin/zsh -f
# speak-replay.sh: bin/va-speak's replay from a position, for B's resume and skip: it starts exactly
# there (no rewind since 2026-11-13), and a start at or past the end of the saved audio plays nothing
# and counts as played to the end, so the --waiting files go; the pause (SIGUSR1) that B's skip
# waits for still names its va-speak; a negative position (X from the end's -10) counts from the end
# of the saved audio, never before its start; and a summary's last.json has no length
# (specs/archive/play-rewind-buttons.md, Decision 10). It runs a copy of mac/ in a temporary folder with its own run/,
# with stubs first on PATH for ffplay, which records its arguments and what reaches it, and say, which
# writes a made-up AIFF for -o, and ZDOTDIR an empty folder, so the zsh that runs va-speak skips
# ~/.zshenv, which would put the real ffplay back in front. Both engines read a file:// URL, with a
# made-up key. The saved audio is made-up bytes, and AIFFs made with ffmpeg (writing a file, playing
# nothing). Nothing plays, no credits are spent, and the live mac/run/ is never touched.
#   mac/test/speak-replay.sh [--overlay <dir>]
# --overlay lays <dir>/bin/* over the copy, to try a new va-speak before it is saved. About 3 s.
# Prints each check; exits 1 if any failed.
emulate zsh
setopt extendedglob
zmodload zsh/datetime

mac=${0:A:h:h} overlay=
[[ ${1-} == --overlay && -d ${2-} ]] && { overlay=${2:A}; shift 2 }

T=$(mktemp -d ${TMPDIR:-/tmp}/va-speak-replay.XXXXXX) || exit 1
T=${T:A}
trap 'pkill -f "$T/" 2>/dev/null; rm -rf $T' EXIT
M=$T/repo/mac R=$T/repo/mac/run S=$T/repo/mac/run/tmp/supa-t1
mkdir -p $T/stubs $T/zdot $T/home/.config/voice-actions $M
cp -R $mac/config.sh $mac/bin $M/
cp -R $mac:h/shared $M:h/   # the voice catalog config.sh reads, for the eleven engine's voice (specs/voice-catalog.md)
[[ -n $overlay && -d $overlay/bin ]] && cp $overlay/bin/*(.N) $M/bin/
print -r -- 'ELEVENLABS_API_KEY=made-up' > $T/home/.config/voice-actions/env

stub() { print -r -- "#!/bin/zsh -f"$'\n'"$2" > $1; chmod +x $1 }
# ffplay: its arguments go to `args`, what reaches it (stdin or its file) to `played`; while `hold`
# exists it waits first, as a player still playing.
stub $T/stubs/ffplay 'print -r -- "$*" >> '$T'/args
while [[ -e '$T'/hold ]]; do sleep 0.05; done
file=
while (( $# )); do [[ $1 == -i ]] && { file=$2; break }; shift; done
if [[ $file == - ]]; then cat; else cat $file; fi >> '$T'/played'
# say: -o gets a copy of say.aiff, as say renders a file; without it, its arguments go to `said`.
stub $T/stubs/say 'all="$*" out=
while (( $# )); do [[ $1 == -o ]] && { out=$2; break }; shift; done
if [[ -n $out ]]; then cp '$T'/say.aiff $out; else print -r -- "$all" >> '$T'/said; fi'

export ZDOTDIR=$T/zdot PATH=$T/stubs:$PATH HOME=$T/home
unset VA_RUN VA_VOICE_SUMMARY VA_VOICE_SHORT VA_VOICE_DEFAULT VA_ELEVEN_URL VA_KOKORO_URL VA_SLOW_COPY VA_EXTRA_LEAD_MS

# Nothing runs unless the copy's config points at the copy and the players are the stubs.
where=$(/bin/zsh -fc "source $M/config.sh; print -r -- \$VA_MAC \$VA_RUN")
[[ $where == "$M $R" ]] || { print "the copy's config points elsewhere: $where"; exit 1 }
for w in say ffplay; do
  [[ $(/bin/zsh -c "whence -p $w") == $T/stubs/$w ]] || { print "unsafe: $w is not stubbed"; exit 1 }
done
ffmpeg=${commands[ffmpeg]:-/opt/homebrew/bin/ffmpeg}

pass=0 fail=0
check() {  # check <what> <value> <pattern>
  if [[ $2 == ${~3} ]]; then print -r -- "  ok   $1"; (( pass += 1 ))
  else print -r -- "  FAIL $1: got '$2'"; (( fail += 1 )); fi
}
# saved <seconds> <format>: a saved summary of that length, as the summary's own save leaves it.
saved() {
  rm -rf $R; mkdir -p $S
  if [[ $2 == pcm ]]; then
    head -c $(( $1 * 48000 )) /dev/zero > $S/last.pcm
  else
    head -c $(( $1 * 48000 )) /dev/zero > $T/raw.pcm
    $ffmpeg -loglevel error -y -f s16le -ar 24000 -ch_layout mono -i $T/raw.pcm $S/last.aiff || return 1
  fi
  jq -nc --arg format $2 '{engine: "eleven", format: $format, text: "The tests pass."}' > $S/last.json
}
# replay <args...>: va-speak replay supa-t1 <args> --waiting $T/waiting; sets out, args, played, gone, logged.
replay() {
  rm -f $T/args $T/played
  : > $T/waiting
  out=$(/bin/zsh $M/bin/va-speak replay supa-t1 "$@" --waiting $T/waiting)
  collect
}
collect() {
  args= played=0 gone=
  [[ -f $T/args ]] && args=$(<$T/args)
  [[ -f $T/played ]] && played=$(wc -c < $T/played | tr -d ' ')
  [[ -e $T/waiting ]] || gone=gone
  logged=$(tail -1 $R/speak.log 2>/dev/null | jq -r '"\(.kind) \(.start_s) \(.result)"')
}

print "a resume starts exactly at the paused position, with no rewind"
saved 10 pcm
replay 3.25
check "ffplay seeks to the position" "$args" "* -ss 3.250 *"
check "the caller's line" "$out" "replay - - -"
check "played to the end: the waiting summary is gone" "$gone" gone
replay 0.4
check "under 5 s in, it isn't taken back to the start" "$args" "* -ss 0.400 *"

print "a skip past the end of the saved audio: nothing plays, and the summary is over"
replay 10
check "at the end: ffplay never ran" "$args" ""
check "the caller's line" "$out" "replay - - -"
check "the waiting summary is gone" "$gone" gone
check "speak.log says it is done" "$logged" "replay 10(|.0#) done"
replay 14.5
check "past the end: ffplay never ran" "$args" ""
check "the waiting summary is gone" "$gone" gone
replay 9.9
check "just before the end it still plays" "$args" "* -ss 9.900 *"

print "the same with say's saved AIFF, by its length"
if saved 2 aiff; then
  replay 2.5
  check "past the end: ffplay never ran" "$args" ""
  check "the waiting summary is gone" "$gone" gone
  replay 1
  check "inside it, it plays" "$args" "* -ss 1.000 *"
else
  print "  FAIL couldn't make an AIFF with $ffmpeg"; (( fail += 1 ))
fi

# follow <start> <part seconds> <final seconds>: a replay following a .part that a stand-in download
# (a sleep) is still writing; the .part then becomes the complete last.pcm of <final seconds>.
follow() {
  rm -rf $R; mkdir -p $S
  rm -f $T/args $T/played
  : > $T/waiting
  head -c $(( $2 * 48000 )) /dev/zero > $S/last.pcm.part
  sleep 30 &
  local dl=$! sp i
  /bin/zsh $M/bin/va-speak replay supa-t1 $1 --download-pid $dl --waiting $T/waiting > $T/out &
  sp=$!
  sleep 0.5
  head -c $(( ($3 - $2) * 48000 )) /dev/zero >> $S/last.pcm.part
  mv $S/last.pcm.part $S/last.pcm
  jq -nc '{engine: "eleven", format: "pcm", text: "The tests pass."}' > $S/last.json
  for i in {1..100}; do kill -0 $sp 2>/dev/null || break; sleep 0.05; done
  kill $dl 2>/dev/null
  wait $sp 2>/dev/null
  out=$(<$T/out)
  collect
}

print "a skip while the download still runs: past where it ends, the summary is over"
follow 5 1 3
check "the caller's line" "$out" "replay - - -"
check "nothing reached ffplay" "$played" 0
check "the waiting summary is gone" "$gone" gone
check "speak.log says it is done" "$logged" "replay 5(|.0#) done"
follow 1 2 3
check "inside it, the rest from the position plays" "$played" $(( 2 * 48000 ))
check "the waiting summary is gone" "$gone" gone

print "a pause (SIGUSR1, X's tap and B's skip) names its va-speak in run/paused.json"
saved 10 pcm
rm -f $T/args $T/played
: > $T/waiting
: > $T/hold
/bin/zsh $M/bin/va-speak replay supa-t1 4 --waiting $T/waiting > $T/out &
sp=$!
for i in {1..100}; do [[ -f $R/playing.json ]] && break; sleep 0.05; done
sleep 0.3
kill -USR1 $sp
for i in {1..100}; do kill -0 $sp 2>/dev/null || break; sleep 0.05; done
rm -f $T/hold
check "it printed its pause" "$(<$T/out)" "paused - - -"
check "paused.json's pid is that va-speak" "$(jq -r .pid $R/paused.json 2>/dev/null)" $sp
check "its position is from where it started" "$(jq -r '.position >= 4' $R/paused.json 2>/dev/null)" true
check "the waiting summary stays" "$([[ -e $T/waiting ]] && print there)" there
check "nothing plays any more" "$([[ -e $R/playing.json ]] && print there)" ""

# summary <engine>: va-speak summary supa-t1 --waiting $T/waiting with that summary engine, reading
# the 12 s of made-up audio in eleven.pcm; sets out.
head -c $(( 12 * 48000 )) /dev/zero > $T/eleven.pcm
summary() {
  rm -rf $R $T/args $T/played
  : > $T/waiting
  out=$(VA_VOICE_SUMMARY=$1 VA_ELEVEN_URL=file://$T/eleven.pcm VA_KOKORO_URL=file://$T/eleven.pcm \
    /bin/zsh $M/bin/va-speak summary "The tests pass." supa-t1 --waiting $T/waiting)
}

print "a summary's last.json: its engine, format and text, with no length (Decision 10)"
summary eleven
check "eleven: it played" "$out" "eleven [0-9.]## - -"
check "eleven: last.json has only its engine, format and text" "$(jq -r '[keys[]] | join(" ")' $S/last.json 2>/dev/null)" "engine format text"
check "eleven: as before" "$(jq -r '"\(.engine) \(.format) \(.text)"' $S/last.json 2>/dev/null)" "eleven pcm The tests pass."

print "X's tap from the end, then B: a negative position counts from the end of the saved audio"
saved 22 pcm
replay -10.000
check "-10 of 22 s: ffplay seeks to 10 s before the end" "$args" "* -ss 12.000 *"
check "speak.log's start_s is the position worked out" "$logged" "replay 12(|.0#) done"
check "played to the end: the waiting summary is gone" "$gone" gone
replay -20.000
check "a further X tap: -20 of 22 s starts at 2" "$args" "* -ss 2.000 *"
replay -30.000
check "-30 of 22 s: from its start" "$args" "* -ss 0.000 *"
check "speak.log's start_s is 0" "$logged" "replay 0(|.0#) done"
check "played to the end: the waiting summary is gone" "$gone" gone
if saved 2 aiff; then
  replay -1.000
  check "an AIFF by its length from afinfo: -1 of 2 s starts at 1" "$args" "* -ss 1.000 *"
else
  print "  FAIL couldn't make an AIFF with $ffmpeg"; (( fail += 1 ))
fi
print "a text-only last.json (format phone) is spoken as a new summary, in its own voice when it names one (D7)"
# The Mac chat writes one for a category's reply it has only as text (specs/category-replay.md D7). The summary engine is
# say here, so the engine that speaks it tells whether the voice was taken: an ElevenLabs name speaks in eleven.
name=$(/bin/zsh -fc "source $M/config.sh; print -r -- \$VA_ELEVEN_OFFERED[1]")
phone_json() {  # phone_json [<voice>]
  rm -rf $R; mkdir -p $S
  jq -nc --arg voice "${1-}" '{engine: "phone", format: "phone", text: "The tests pass."} + (if $voice == "" then {} else {voice: $voice} end)' > $S/last.json
}
phone_replay() {
  rm -f $T/args $T/played
  : > $T/waiting
  out=$(VA_VOICE_SUMMARY=say VA_ELEVEN_URL=file://$T/eleven.pcm /bin/zsh $M/bin/va-speak replay supa-t1 --waiting $T/waiting)
  collect
}
check "the catalog has an offered voice" "$name" "?*"
# The say stub renders its -o file by copying say.aiff.
head -c 48000 /dev/zero > $T/raw.pcm
$ffmpeg -loglevel error -y -f s16le -ar 24000 -ch_layout mono -i $T/raw.pcm $T/say.aiff
phone_json $name
phone_replay
check "with a voice: spoken by eleven" "$out" "eleven [0-9.]## - -"
check "saved as eleven's audio" "$(jq -r '"\(.engine) \(.format) \(.text)"' $S/last.json 2>/dev/null)" "eleven pcm The tests pass."
check "played to the end: the waiting summary is gone" "$gone" gone
phone_json
phone_replay
check "with none: in the summary engine set, as before" "$out" "say - - -"
check "saved as say's audio" "$(jq -r '"\(.engine) \(.format)"' $S/last.json 2>/dev/null)" "say aiff"
phone_json "No Such Voice"
phone_replay
check "an unknown name: in the summary engine set" "$out" "say - - -"

rm -rf $R; mkdir -p $S
print -rn -- 'not an aiff' > $S/last.aiff
jq -nc '{engine: "say", format: "aiff", text: "The tests pass."}' > $S/last.json
replay -10.000
check "a length it can't tell: from its start" "$args" "* -ss 0.000 *"

print
print "$pass passed, $fail failed"
(( fail == 0 ))
