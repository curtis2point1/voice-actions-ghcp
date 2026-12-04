#!/bin/zsh -f
# speak-cache.sh: the short-speech cache (bin/va-speak, AO-35). A short line spoken before in the same
# engine, voice and model plays from its saved PCM with no curl call; a new one is saved only when the
# engine asked for downloaded it whole. It runs a copy of mac/ in a temporary folder with its own run/
# and a HOME whose keys file holds a made-up key (so the cache is that HOME's
# Library/Application Support/voice-actions/speech-cache), with stubs first on PATH: curl, which
# records each call and answers with made-up audio naming its request (or fails, stops part way or
# stalls, as FAKE_ELEVEN and FAKE_KOKORO say), and ffplay and say, which write what they would play to
# files. ZDOTDIR is an empty folder, so the zsh that runs va-speak skips ~/.zshenv, which would put the
# real ffplay and curl back in front. Nothing plays, no network is used, no credits are spent, and the
# live mac/run/ and the real cache are never touched.
#   mac/test/speak-cache.sh [--overlay <dir>]
# --overlay lays <dir>/bin/* over the copy, to try a new va-speak before it is saved. About 5 s.
# Prints each check; exits 1 if any failed.
emulate zsh
setopt extendedglob
zmodload zsh/datetime

mac=${0:A:h:h} overlay=
[[ ${1-} == --overlay && -d ${2-} ]] && { overlay=${2:A}; shift 2 }

T=$(mktemp -d ${TMPDIR:-/tmp}/va-speak-cache.XXXXXX) || exit 1
T=${T:A}
trap 'rm -rf $T' EXIT
M=$T/repo/mac R=$T/repo/mac/run
C="$T/home/Library/Application Support/voice-actions/speech-cache"
mkdir -p $T/stubs $T/zdot $T/home/.config/voice-actions $M
cp -R $mac/config.sh $mac/bin $M/
cp -R $mac:h/shared $M:h/   # the voice catalog config.sh reads (specs/voice-catalog.md)
[[ -n $overlay && -d $overlay/bin ]] && cp $overlay/bin/*(.N) $M/bin/
print -r -- 'ELEVENLABS_API_KEY=made-up' > $T/home/.config/voice-actions/env

stub() { print -r -- "#!/bin/zsh -f"$'\n'"$2" > $1; chmod +x $1 }
# curl: each call's URL and body text to `curls`; the audio is "<eleven voice ID|kokoro voice>:<text>".
# Modes: ok, fail (no audio, exit 22), partial (half the audio, exit 18), slow (half, then the rest 3 s
# later; its pid in curl.pid).
stub $T/stubs/curl 'head= out= body= url= k=
while (( $# )); do
  case $1 in
    -D) head=$2; shift 2 ;;
    -o) out=$2; shift 2 ;;
    -K) k=1; shift 2 ;;
    --data-binary) body=${2#@}; shift 2 ;;
    -w|-A|-H|--connect-timeout|-y|-Y) shift 2 ;;
    -*) shift ;;
    *) url=$1; shift ;;
  esac
done
[[ -n $k ]] && cat > /dev/null
text=$(jq -r .text $body)
print -r -- "$url $text" >> '$T'/curls
if [[ $url == *inworld* ]]; then
  # Inworld (specs/inworld-fallback.md step 13): its NDJSON stream, one line of base64 audio, which
  # va-inworld-pcm decodes; errafter adds an error line after it, as a stream cut short.
  mode=${FAKE_INWORLD:-ok} who=$(jq -r .voiceId $body) audio="$(jq -r .voiceId $body):$text"
  if [[ $mode == fail ]]; then print -u2 "curl: (22) The requested URL returned error: 500"; print -u2 "500 0.010 0"; exit 22; fi
  jq -nc --arg a "$(print -rn -- $audio | base64)" --argjson n $#text "{result: {audioContent: \$a, usage: {processedCharactersCount: \$n}}}"
  [[ $mode == errafter ]] && print -r -- "{\"error\":{\"code\":13,\"message\":\"cut short\"}}"
  print -u2; print -u2 "200 0.010 100"; exit 0
elif [[ $url == *elevenlabs* ]]; then
  mode=${FAKE_ELEVEN:-ok} who=${${url#*/text-to-speech/}%%/*}
else
  mode=${FAKE_KOKORO:-ok} who=$(jq -r .voice $body)
fi
audio="$who:$text" half=
half=${audio[1,$(( $#audio / 2 ))]}
[[ -n $out ]] && exec > $out
if [[ $mode == fail ]]; then print -u2 "curl: (22) The requested URL returned error: 500"; print -u2 "500 0.010 0"; exit 22; fi
print -rn -- $'"'"'HTTP/1.1 200 OK\r\ncharacter-cost: 15\r\n\r\n'"'"' > $head
case $mode in
  partial) print -rn -- $half; print -u2 "curl: (18) transfer closed"; print -u2 "200 0.010 $#half"; exit 18 ;;
  slow) print -r -- $$ > '$T'/curl.pid; print -rn -- $half; sleep 3; print -rn -- ${audio[$(( $#half + 1 )),-1]} ;;
  *) print -rn -- $audio ;;
esac
print -u2; print -u2 "200 0.010 $#audio"'
# ffplay: what reaches it, from its stdin or its file, goes to `played`; its arguments to `ffargs`.
stub $T/stubs/ffplay 'print -r -- $$ > '$T'/ffplay.pid; print -r -- "$*" >> '$T'/ffargs
file=
while (( $# )); do [[ $1 == -i ]] && { file=$2; break }; shift; done
if [[ $file == - ]]; then cat; else cat $file; fi >> '$T'/played
[[ -n ${FAKE_FFPLAY_HOLD-} ]] && sleep $FAKE_FFPLAY_HOLD   # still playing what it has'
stub $T/stubs/say 'print -rn -- "${@[-1]#\[\[slnc <->\]\] }" >> '$T'/said'
# cp: the real one, after FAKE_CP_SLEEP seconds (a save slow enough for a press to land in it).
stub $T/stubs/cp 'if [[ -n ${FAKE_CP_SLEEP-} ]]; then : > '$T'/cp.started; sleep $FAKE_CP_SLEEP; fi
exec /bin/cp "$@"'
stub $M/bin/va-tts-server ':'
# A route with no lead to work out: va-output's stand-in says "other".
mkdir -p $M/build/release
stub $M/build/release/va-output 'print other'

export ZDOTDIR=$T/zdot PATH=$T/stubs:$PATH HOME=$T/home
unset VA_RUN VA_VOICE_SUMMARY VA_VOICE_SHORT VA_VOICE_DEFAULT VA_ELEVEN_URL VA_KOKORO_URL VA_SLOW_COPY \
  VA_EXTRA_LEAD_MS VA_SPEAK_VOICE FAKE_ELEVEN FAKE_KOKORO VA_SPEAK_SPOKEN_MARK FAKE_FFPLAY_HOLD FAKE_CP_SLEEP \
  FAKE_INWORLD VA_INWORLD_VOICE VA_INWORLD_MODEL VA_INWORLD_FIRST_BYTE_S VA_SPEAK_UNCACHED
# The stub curl answers every URL; Inworld's is a made-up one too, and only the Inworld cases' HOME
# (home2, below) holds an Inworld key.
export VA_KOKORO_URL=http://kokoro.test/speak VA_INWORLD_URL=http://inworld.test/stream

# Nothing runs unless the copy's config points at the copy and curl and the players are the stubs.
where=$(/bin/zsh -fc "source $M/config.sh; print -r -- \$VA_MAC \$VA_RUN")
[[ $where == "$M $R" ]] || { print "the copy's config points elsewhere: $where"; exit 1 }
# Another ElevenLabs voice than the default, from the copy's catalog, never written here
# (specs/voice-catalog.md, decision 7): the second offered, with its ID.
voices=(${(f)"$(/bin/zsh -fc "source $M/config.sh; print -rl -- \$VA_ELEVEN_OFFERED[2] \$VA_ELEVEN_VOICES[\$VA_ELEVEN_OFFERED[2]]")"})
V2=$voices[1] V2_ID=$voices[2]
[[ -n $V2 && -n $V2_ID ]] || { print "the copy's catalog gave no voices: $voices"; exit 1 }
for w in curl say ffplay; do
  [[ $(/bin/zsh -c "whence -p $w") == $T/stubs/$w ]] || { print "unsafe: $w is not stubbed"; exit 1 }
done

pass=0 fail=0
check() {  # check <what> <value> <pattern>
  if [[ $2 == ${~3} ]]; then print -r -- "  ok   $1"; (( pass += 1 ))
  else print -r -- "  FAIL $1: got '$2'"; (( fail += 1 )); fi
}
# speak <engine> <text> [<kind>...]: runs va-speak short (or the given args after the engine); sets
# out, played, said, calls (curl calls this run), clips (files in the cache) and log (speak.log's last
# short line: engine, cache, result, and whether first_audio_s is a number).
speak() {
  local engine=$1; shift
  rm -f $T/played $T/said $T/curls $T/ffargs
  print -r -- "VA_VOICE_DEFAULT=$engine" > $M/config.local.sh
  [[ -n ${local_lines-} ]] && print -r -- $local_lines >> $M/config.local.sh
  local args=(short "$@")
  [[ ${1-} == summary ]] && args=("$@")
  out=$(/bin/zsh $M/bin/va-speak $args)
  played= said= calls=0
  [[ -f $T/played ]] && played=$(<$T/played)
  [[ -f $T/said ]] && said=$(<$T/said)
  [[ -f $T/curls ]] && calls=$(wc -l < $T/curls | tr -d ' ')
  clips=$(print -l $C/*(N) | wc -l | tr -d ' ')
  log=$(grep '"kind":"short"' $R/speak.log 2>/dev/null | tail -1 |
    jq -r '"\(.engine) \(.cache) \(.result) \(.first_audio_s | type)"')
}
LINE="Coordinator. Working, two workers."

print "a first short line: streamed, played and saved"
speak eleven $LINE
check "the caller's line" "$out" "eleven 0.01 15 -"
check "ElevenLabs' audio played" "$played" "*:$LINE"
check "one curl call" "$calls" 1
check "one clip in the cache" "$clips" 1
check "the clip is the whole audio" "$(cat $C/*.pcm)" "$played"
check "speak.log: saved, with first_audio_s" "$log" "eleven saved done number"
check "no partial file left" "$(print -l $C/*.<->(N) $R/tmp/*(N))" ""

print "the same line again: played from the cache, with no call"
speak eleven $LINE
check "the caller's line: no first byte, no characters" "$out" "eleven - 0 -"
check "the saved audio played" "$played" "*:$LINE"
check "no curl call" "$calls" 0
check "the lead goes to ffplay as on a stream" "$(<$T/ffargs)" "*adelay=*-i $C/*.pcm"
check "speak.log: a hit, with first_audio_s" "$log" "eleven hit done number"
check "still one clip" "$clips" 1

print "a different text, voice or model misses"
speak eleven "Orchestrator."
check "another text: a call" "$calls" 1
VA_SPEAK_VOICE=$V2 speak eleven $LINE
check "another voice (a button's): a call" "$calls" 1
check "it played that voice's audio" "$played" "$V2_ID:$LINE"
VA_SPEAK_VOICE=$V2 speak eleven $LINE
check "that voice again: a hit" "$calls $log" "0 eleven hit done number"
cp $M/config.sh $T/config.sh.orig
sed 's/^VA_ELEVEN_MODEL=.*/VA_ELEVEN_MODEL=other_model/' $T/config.sh.orig > $M/config.sh
speak eleven $LINE
check "another model: a call" "$calls" 1
cp $T/config.sh.orig $M/config.sh
speak kokoro $LINE
check "the same text with Kokoro: a call" "$calls $log" "1 kokoro saved done number"
speak kokoro $LINE
check "Kokoro again: a hit" "$calls $played $log" "0 af_heart:$LINE kokoro hit done number"
local_lines=VA_KOKORO_VOICE=Bella speak kokoro $LINE
check "another Kokoro voice: a call" "$calls $played" "1 af_bella:$LINE"
sed 's|^VA_KOKORO_MODEL=.*|VA_KOKORO_MODEL=other/model|' $T/config.sh.orig > $M/config.sh
speak kokoro $LINE
check "another Kokoro model: a call" "$calls" 1
cp $T/config.sh.orig $M/config.sh
clips_before=$clips

print "a fallback's audio is never saved under the voice asked for"
FAKE_ELEVEN=fail speak eleven "Voice work."
check "Kokoro spoke it" "$played $out" "af_heart:Voice work. kokoro 0.01 15 eleven: curl exit 22*"
check "nothing saved" "$clips" $clips_before
check "speak.log: a miss, with first_audio_s" "$log" "kokoro miss done number"
rm -f $R/eleven-trouble   # the window that failure opened
speak eleven "Voice work."
check "ElevenLabs next time: a call, then saved" "$calls $log" "1 eleven saved done number"
(( clips_before += 1 ))
check "only ElevenLabs' clip was added" "$clips" $clips_before
check "it holds ElevenLabs' audio" "$(cat ${(f)"$(grep -l 'Voice work' $C/*.pcm)"})" "[^a]*:Voice work."

print "in the ElevenLabs trouble window: a saved line plays from the cache, a new one isn't saved"
print -r -- $(( EPOCHSECONDS + 300 )) > $R/eleven-trouble
speak eleven $LINE
check "a saved line: no call, ElevenLabs' clip" "$calls $log" "0 eleven hit done number"
speak eleven "Spec work."
check "a new line: Kokoro, not saved" "$played $clips $log" "af_heart:Spec work. $clips_before kokoro miss done number"
rm -f $R/eleven-trouble

print "a download that stops part way plays what came and saves nothing"
FAKE_ELEVEN=partial speak eleven "Half a line."
check "part of the audio played" "$played" "?*~*line."
check "nothing saved" "$clips" $clips_before
check "speak.log: a miss" "$log" "eleven miss done number"
speak eleven "Half a line."
check "next time: a call" "$calls" 1
(( clips_before += 1 ))

print "a stream stopped mid-way (a barge-in) saves nothing"
rm -f $T/curl.pid $T/ffplay.pid $T/played
print -r -- "VA_VOICE_DEFAULT=eleven" > $M/config.local.sh
FAKE_ELEVEN=slow /bin/zsh $M/bin/va-speak short "Stopped line." > $T/out &
vpid=$!
repeat 300; do [[ -s $T/curl.pid && -s $T/ffplay.pid && -s $T/played ]] && break; sleep 0.01; done
kill -TERM $vpid $(<$T/curl.pid) $(<$T/ffplay.pid) 2>/dev/null   # as stopSpeech kills each of them
wait $vpid
check "va-speak was stopped" "$?" 143
check "speak.log: stopped" "$(grep '"kind":"short"' $R/speak.log | tail -1 | jq -r '"\(.result) \(.cache)"')" "stopped miss"
check "nothing saved" "$(print -l $C/*(N) | wc -l | tr -d ' ')" $clips_before
check "no partial file left" "$(print -l $C/*.<->(N))" ""

print "a line stopped after its download ended (the next press during it) is saved"
rm -f $T/ffplay.pid $T/played
FAKE_FFPLAY_HOLD=5 /bin/zsh $M/bin/va-speak short "Quick press." > $T/out &
vpid=$!
repeat 300; do [[ -s $T/ffplay.pid ]] && grep -qs 'Quick press' $C/*.pcm && break; sleep 0.01; done
kill -TERM $vpid $(<$T/ffplay.pid) 2>/dev/null   # ffplay still playing it
wait $vpid
check "va-speak was stopped" "$?" 143
check "speak.log: stopped, and saved" "$(grep '"kind":"short"' $R/speak.log | tail -1 | jq -r '"\(.result) \(.cache)"')" "stopped saved"
check "the clip is the whole audio" "$(cat ${(f)"$(grep -l 'Quick press' $C/*.pcm)"})" "*:Quick press."
speak eleven "Quick press."
check "next time: a hit" "$calls $log" "0 eleven hit done number"
(( clips_before += 1 ))

print "a press during the save itself: the save finishes, with no temp file left"
rm -f $T/cp.started $T/ffplay.pid
FAKE_FFPLAY_HOLD=5 FAKE_CP_SLEEP=1 /bin/zsh $M/bin/va-speak short "Press in the save." > $T/out &
vpid=$!
repeat 300; do [[ -e $T/cp.started ]] && break; sleep 0.01; done
# As stopSpeech's pattern does: va-speak and each of its processes (the tap's subshell among them).
kill -TERM $vpid $(pgrep -P $vpid) 2>/dev/null
wait $vpid
check "va-speak was stopped" "$?" 143
check "saved" "$(grep -l 'Press in the save' $C/*.pcm(N) | wc -l | tr -d ' ')" 1
check "no temp file left" "$(print -l $C/*.<->(N))" ""
(( clips_before += 1 ))

print "long lines are cached too; say never is"
speak eleven "${(l:200::x:)}"
check "200 characters: saved" "$calls $log" "1 eleven saved done number"
speak eleven "${(l:200::x:)}"
check "and then a hit" "$calls $log" "0 eleven hit done number"
(( clips_before += 1 ))
speak say $LINE
check "say: spoken, no cache field, with first_audio_s" "$said $log" "$LINE say null done number"
: > $T/waiting
speak eleven summary "The tests pass." supa-t1 --intro "Orchestrator." --waiting $T/waiting
check "a summary's intro is short speech: a hit, so only the summary's call" "$calls $(<$T/curls)" "1 *The tests pass."
check "the summary isn't cached" "$clips" $clips_before

# Desk chat mode's lines naming a conversation (specs/desk-chat-mode.md, decision 6).
print "an uncached line (VA_SPEAK_UNCACHED=1) is never saved nor played from the cache"
VA_SPEAK_UNCACHED=1 speak eleven "Lighthouse story. Yesterday."
check "a call, and played" "$calls $played" "1 *:Lighthouse story. Yesterday."
check "nothing saved" "$clips" $clips_before
check "speak.log: cache off" "$log" "eleven off done number"
check "no clip names it" "$(grep -l 'Lighthouse story' $C/*.pcm(N))" ""
VA_SPEAK_UNCACHED=1 speak eleven "Lighthouse story. Yesterday."
check "again: a call, not a hit" "$calls $log" "1 eleven off done number"
VA_SPEAK_UNCACHED=1 speak eleven $LINE
check "a saved line asked uncached: a call, its clip left alone" "$calls $clips $log" "1 $clips_before eleven off done number"
speak eleven $LINE
check "the same line cached as usual: still a hit" "$calls $log" "0 eleven hit done number"

# The inworld engine (specs/inworld-fallback.md step 13), in a HOME whose keys file holds an Inworld key
# too, with its own cache.
H2=$T/home2
mkdir -p $H2/.config/voice-actions
print -r -- 'ELEVENLABS_API_KEY=made-up'$'\n''INWORLD_API_KEY=made-up-inworld' > $H2/.config/voice-actions/env
C2="$H2/Library/Application Support/voice-actions/speech-cache"
inworld() { HOME=$H2 C=$C2 speak "$@" }

print "the inworld engine: a first line is saved under its own key, a repeat plays from the cache"
inworld inworld $LINE
check "the caller's line: Inworld, its characters" "$out" "inworld [0-9.]## $#LINE -"
check "Sienna's audio played" "$played" "Sienna:$LINE"
check "one call, to Inworld" "$calls $(<$T/curls)" "1 http://inworld.test/stream $LINE"
check "speak.log: saved" "$log" "inworld saved done number"
check "the clip is the whole audio" "$(cat $C2/*.pcm)" "Sienna:$LINE"
inworld inworld $LINE
check "again: a hit, with no call" "$calls $out $log" "0 inworld - 0 - inworld hit done number"
VA_SPEAK_VOICE=Sienna inworld eleven $LINE
check "Sienna as a button's voice: the same key, a hit" "$calls $log" "0 inworld hit done number"
inworld eleven $LINE
check "the same text in ElevenLabs: its own key, a call" "$calls $log" "1 eleven saved done number"
local_lines=VA_INWORLD_VOICE=Camille inworld inworld $LINE
check "another Inworld voice: a call" "$calls $played" "1 Camille:$LINE"
c2=$(print -l $C2/*(N) | wc -l | tr -d ' ')

print "Inworld's audio is saved only when Inworld was asked for, and only whole"
FAKE_ELEVEN=fail inworld eleven "Inworld stands in."
check "ElevenLabs' fallback spoke it" "$played $log" "Sienna:Inworld stands in. inworld miss done number"
check "not saved under ElevenLabs' key, nor Inworld's" "$clips" $c2
rm -f $R/eleven-trouble   # the window that failure opened
FAKE_INWORLD=errafter inworld inworld "Cut short."
check "an error line after the audio: played, not saved" "$played $log $clips" "Sienna:Cut short. inworld miss done number $c2"
FAKE_INWORLD=fail inworld inworld "Inworld down."
check "Inworld failing: Kokoro speaks, nothing saved" "$played $log $clips" "af_heart:Inworld down. kokoro miss done number $c2"
check "the window stays closed" "$([[ -e $R/eleven-trouble ]] && print open)" ""

print
print "$pass passed, $fail failed"
(( fail == 0 ))
