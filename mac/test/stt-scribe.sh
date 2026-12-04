#!/bin/zsh -f
# stt-scribe.sh: the listener's Scribe streaming and its Whisper fallback (specs/archive/mac-streaming-stt.md),
# through `va-listen --transcribe --burst` against a local stub WebSocket server
# (fixtures/scribe-stub.mjs), and Scribe v3 batch and its fallback (specs/scribe-stt.md step 6) against
# a stub HTTP server (fixtures/scribe-batch-stub.mjs), on a copy of mac/ in a temporary folder with its own run/ and the
# checkout's built va-listen (run mac/bin/build first). No network and no spend: the copy's HOME is a
# scratch folder with a fake keys file, so the real key is never read; whisper-cli and supacode are
# stubs, and a stub pkill fails the test if anything calls it. Plays and types nothing.
# About 10 s. Prints each check; exits 1 if any failed.
emulate zsh
setopt extendedglob

mac=${0:A:h:h}
bin=$mac/build/release/va-listen
[[ -x $bin ]] || { print "not built: run mac/bin/build"; exit 1 }
node=$(whence -p node) || { print "node not found"; exit 1 }
jq=$(whence -p jq) || { print "jq not found"; exit 1 }
T=$(mktemp -d ${TMPDIR:-/tmp}/stt-scribe.XXXXXX) || exit 1
T=${T:A}
stub_pid=
trap '[[ -n $stub_pid ]] && kill $stub_pid 2>/dev/null; rm -rf $T' EXIT
M=$T/repo/mac R=$T/run
mkdir -p $M/build/release $T/stubs $T/home/.config/voice-actions $R
cp -R $mac/config.sh $mac/bin $mac/vocabulary.txt $M/
cp $bin $M/build/release/
unset VA_RUN VA_STT_ENGINE VA_SCRIBE_MODEL VA_SCRIBE_URL
export HOME=$T/home VA_RUN=$R LANG=en_US.UTF-8

# Nothing runs unless the copy's config points at the copy.
where=$(/bin/zsh -fc "source $M/config.sh; print -r -- \$VA_MAC \$VA_RUN \$VA_STT_ENGINE \$VA_WHISPER_MODEL")
[[ $where == "$M $R whisper $T/home/models/whisper/ggml-large-v3-turbo-q8_0.bin" ]] || { print "the copy's config points elsewhere: $where"; exit 1 }

key=stub-key-$$
keys=$HOME/.config/voice-actions/env
print -r -- "ELEVENLABS_API_KEY=$key" > $keys
print -r -- "#!/bin/zsh -f
print; print -r -- ' Whisper heard this, ask claude.'" > $T/stubs/whisper-cli
print -r -- "#!/bin/zsh -f
exit 0" > $T/stubs/supacode
print -r -- "#!/bin/zsh -f
print -r -- \"\$*\" >> $T/pkill-called
exit 1" > $T/stubs/pkill
chmod +x $T/stubs/*
export PATH=$T/stubs:$PATH

short=$mac/test/fixtures/stt/short.wav long=$mac/test/fixtures/stt/long.wav
pass=0 fail=0
check() {  # check <what> <value> <expected>
  if [[ $2 == "$3" ]]; then print -r -- "  ok   $1"; (( pass += 1 ))
  else print -r -- "  FAIL $1: got '$2', expected '$3'"; (( fail += 1 )); fi
}
stub() {  # stub <case>: a fresh stub server; sets port
  [[ -n $stub_pid ]] && { kill $stub_pid 2>/dev/null; wait $stub_pid 2>/dev/null }
  rm -f $T/port $T/record $T/record.connections
  STUB_CASE=$1 STUB_KEY=$key $node $mac/test/fixtures/scribe-stub.mjs $T/port $T/record &
  stub_pid=$!
  local i; for i in {1..100}; do [[ -s $T/port ]] && break; sleep 0.05; done
  port=$(<$T/port)
}
out=
transcribe() {  # transcribe <engine> <url> [--burst] <wav>: the printed text in $out
  local engine=$1 url=$2; shift 2
  out=$(VA_STT_ENGINE=$engine VA_SCRIBE_URL=$url zsh -f $M/bin/va-listen --transcribe "$@")
}
field() { tail -1 $R/listener.log | $jq -r ".$1 // \"-\"" }   # field <name>: the last line's, or -
recorded() { [[ -r $T/record ]] && $jq -r ".$1" $T/record || print -- - }
connections() { [[ -r $T/record.connections ]] && wc -l < $T/record.connections | tr -d ' ' || print 0 }
whisper_text="Whisper heard this, ask Claude."

print "a normal take: Scribe's text, cleaned and cased"
stub normal
transcribe scribe ws://127.0.0.1:$port --burst $short
check "text" "$out" "Part 1, ask Claude."
check "event" "$(field event)" transcribe
check "stt" "$(field stt)" scribe
check "stt_engine" "$(field stt_engine)" scribe
check "date" "$(field date)" "$(date +%Y-%m-%d)"
check "stt_ms is a number" "$(field 'stt_ms | type')" number
check "no fallback" "$(field stt_fallback)" -
check "no Whisper" "$(field whisper_ms)" -
check "scribe_session" "$(field scribe_session)" stub-session
check "scribe_commits" "$(field scribe_commits)" 1
check "keyterms" "$(field keyterms)" 4
check "scribe_final_ms is a number" "$(field 'scribe_final_ms | type')" number
check "the key's header matched" "$(recorded key_ok)" true
check "the path" "$(recorded path)" /v1/speech-to-text/realtime
check "the model" "$(recorded model_id)" scribe_v3_live
check "pcm_16000, en, manual" "$(recorded audio_format) $(recorded language_code) $(recorded commit_strategy)" "pcm_16000 en manual"
check "the keyterms from the copy's vocabulary.txt" "$(recorded 'keyterms | join(",")')" "Claude,Supacode,Shokz,ElevenLabs"
check "one final commit" "$(recorded final_commits)" 1
check "sample_rate 16000" "$(recorded 'sample_rates | join(",")')" 16000
# The file's PCM from its first sound, all sent: say's WAV starts with sound at once.
check "all the audio sent" "$(recorded audio_bytes)" ${${(M)${(f)"$(afinfo $short)"}:#audio bytes:*}##* }

print "a take over 30 s: a commit at the pause after 20 s, then the final one"
stub normal
transcribe scribe ws://127.0.0.1:$port --burst $long
check "text: both segments" "$out" "Part 1, ask Claude. Part 2, ask Claude."
check "scribe_commits" "$(field scribe_commits)" 2
check "the stub saw 2 commits, 1 final" "$(recorded commits) $(recorded final_commits)" "2 1"
check "stt" "$(field stt)" scribe

print "the server's error mid-take: Whisper"
stub error
transcribe scribe ws://127.0.0.1:$port --burst $short
check "text" "$out" $whisper_text
check "stt" "$(field stt)" whisper
check "stt_fallback" "$(field stt_fallback)" "server: quota_exceeded: stub quota"
check "whisper_ms is a number" "$(field 'whisper_ms | type')" number

print "the socket closed mid-take: Whisper"
stub close
transcribe scribe ws://127.0.0.1:$port --burst $short
check "text" "$out" $whisper_text
check "stt_fallback" "$(field stt_fallback)" "closed: 1011"

print "no final text in the budget: Whisper after 1.5 s"
stub nofinal
transcribe scribe ws://127.0.0.1:$port --burst $short
check "text" "$out" $whisper_text
check "stt_fallback" "$(field stt_fallback)" "final timeout"
check "stt_ms at least the budget" "$(field 'stt_ms >= 1500')" true

print "no session_started in 3 s, at real pace: Whisper"
stub nosession
transcribe scribe ws://127.0.0.1:$port $short
check "text" "$out" $whisper_text
check "stt_fallback" "$(field stt_fallback)" "no session in 3 s"
check "nothing sent before the session" "$(recorded chunks)" 0

print "the connection refused: Whisper"
stub normal
transcribe scribe ws://127.0.0.1:1 --burst $short
check "text" "$out" $whisper_text
check "stt_fallback is a connect error" "$(field stt_fallback | cut -d: -f1)" connect

print "no key: Whisper, and no connection"
stub normal
rm -f $keys
transcribe scribe ws://127.0.0.1:$port --burst $short
check "text" "$out" $whisper_text
check "stt_fallback" "$(field stt_fallback)" "no key"
check "no connection" "$(connections)" 0
print -r -- "ELEVENLABS_API_KEY=$key" > $keys

print "whisper, the default: no connection, and the log as before plus the STT fields"
stub normal
transcribe "" ws://127.0.0.1:$port $short
check "text" "$out" $whisper_text
check "stt" "$(field stt)" whisper
check "stt_engine" "$(field stt_engine)" whisper
check "date" "$(field date)" "$(date +%Y-%m-%d)"
check "stt_ms is a number" "$(field 'stt_ms | type')" number
check "whisper_ms is a number" "$(field 'whisper_ms | type')" number
check "no fallback" "$(field stt_fallback)" -
check "no scribe fields" "$(field scribe_commits)" -
check "no connection" "$(connections)" 0

# Scribe v3 batch (specs/scribe-stt.md step 6): the WAV's PCM in one request after the release, against a
# stub HTTP server (fixtures/scribe-batch-stub.mjs) answering with a real Scribe v3 response.
batch_stub() {  # batch_stub <case>: a fresh stub server; sets port
  [[ -n $stub_pid ]] && { kill $stub_pid 2>/dev/null; wait $stub_pid 2>/dev/null }
  rm -f $T/port $T/record $T/record.connections
  STUB_CASE=$1 STUB_KEY=$key $node $mac/test/fixtures/scribe-batch-stub.mjs $T/port $T/record \
    $mac/listener/Tests/VoiceCoreTests/Fixtures/stt/scribe_pauses.json &
  stub_pid=$!
  local i; for i in {1..100}; do [[ -s $T/port ]] && break; sleep 0.05; done
  port=$(<$T/port)
}

print "batch: a normal take, its tags and marks kept"
batch_stub normal
transcribe scribe-batch http://127.0.0.1:$port $short
check "text: the response's, with both pause marks" "$out" "I asked Claude [short pause] about the supercode tabs. [long pause] And then it answered."
check "stt" "$(field stt)" scribe-batch
check "stt_engine" "$(field stt_engine)" scribe-batch
check "no fallback" "$(field stt_fallback)" -
check "no Whisper" "$(field whisper_ms)" -
check "stt_pauses and stt_events" "$(field stt_pauses) $(field stt_events)" "2 0"
check "keyterms" "$(field keyterms)" 4
check "no keyterms_dropped" "$(field keyterms_dropped)" -
check "scribe_request_id" "$(field scribe_request_id)" LpiUSXzfkecHssKIP9Ro
check "scribe_ms and audio_s are numbers" "$(field 'scribe_ms | type') $(field 'audio_s | type')" "number number"
check "the key's header matched" "$(recorded key_ok)" true
check "POST to the path" "$(recorded method) $(recorded path)" "POST /v1/speech-to-text"
check "the fields" "$(recorded 'fields | [.model_id, .tag_audio_events, .timestamps_granularity, .no_verbatim, .file_format, .language_code] | join(" ")')" \
  "scribe_v3 true word false pcm_s16le_16 en"
check "one keyterms field per name" "$(recorded 'keyterms | join(",")')" "Claude,Supacode,Shokz,ElevenLabs"
check "the file part" "$(recorded file_name)" take.pcm
# The WAV's PCM from its first sound: say's WAV starts with sound at once, so all of it.
check "all the audio sent, as PCM" "$(recorded file_bytes)" ${${(M)${(f)"$(afinfo $short)"}:#audio bytes:*}##* }
check "one request" "$(connections)" 1

print "batch: a 200 with no words is silence, never Whisper"
batch_stub silent
transcribe scribe-batch http://127.0.0.1:$port $short
check "text empty" "$out" ""
check "stt" "$(field stt)" scribe-batch
check "no Whisper" "$(field whisper_ms)" -

print "batch: a 401: Whisper, with the status word"
batch_stub http401
transcribe scribe-batch http://127.0.0.1:$port $short
check "text" "$out" $whisper_text
check "stt" "$(field stt)" whisper
check "stt_engine" "$(field stt_engine)" scribe-batch
check "stt_fallback" "$(field stt_fallback)" "http 401: invalid_api_key"
check "whisper_ms is a number" "$(field 'whisper_ms | type')" number

print "batch: a 200 that isn't Scribe's JSON: Whisper"
batch_stub garbage
transcribe scribe-batch http://127.0.0.1:$port $short
check "text" "$out" $whisper_text
check "stt_fallback" "$(field stt_fallback)" "bad response"

print "batch: no answer by the deadline: Whisper"
batch_stub hang
transcribe scribe-batch http://127.0.0.1:$port $short
check "text" "$out" $whisper_text
check "stt_fallback" "$(field stt_fallback)" timeout
check "scribe_ms at least the 4 s base" "$(field 'scribe_ms >= 4000')" true

print "batch: the connection refused: Whisper"
transcribe scribe-batch http://127.0.0.1:1 $short
check "text" "$out" $whisper_text
check "stt_fallback is a connect error" "$(field stt_fallback | cut -d: -f1)" connect

print "batch: no key: Whisper, and no request"
batch_stub normal
rm -f $keys
transcribe scribe-batch http://127.0.0.1:$port $short
check "text" "$out" $whisper_text
check "stt_fallback" "$(field stt_fallback)" "no key"
check "no request" "$(connections)" 0
print -r -- "ELEVENLABS_API_KEY=$key" > $keys

print "the rest"
check "pkill never called" "$([[ -e $T/pkill-called ]] && cat $T/pkill-called || print none)" none
check "no run/hold or run/recording" "$(ls $R | grep -cE '^(hold|recording)$')" 0
grep -q "$key" $R/listener.log && check "the key is not in the log" found absent || check "the key is not in the log" absent absent

print "$pass passed, $fail failed"
(( fail == 0 ))
