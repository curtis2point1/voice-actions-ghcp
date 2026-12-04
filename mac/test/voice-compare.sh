#!/bin/zsh
# voice-compare.sh [<text>]: the same text in each voice, to choose one by ear. Renders every clip
# first, then plays them one after another with va-speak's lead for the current output, each clip
# naming its voice first. With no text, the newest summary in run/tmp/*/summary.txt.
# Voices: the system voice (say, no -v), Kokoro af_heart (one-shot mlx_audio.tts.generate, so it
# pays the model load), and ElevenLabs (VA_ELEVEN_VOICE, about 0.22 credits a character). Ava
# (Premium) and Kokoro af_bella were tried on 2026-11-12 and dropped. The players carry -window_title va-speak, so a controller press that
# stops speech skips to the next clip.
source ${0:A:h}/../config.sh
text=${1-}
if [[ -z $text ]]; then
  newest=$(ls -t $VA_RUN/tmp/*/summary.txt 2>/dev/null | head -1)
  [[ -n $newest ]] || { print -u2 "voice-compare: no text given and no summary found"; exit 64 }
  text=$(<$newest)
fi
dir=$(mktemp -d $VA_RUN/tmp/compare.XXXXXX)
print "Clips in $dir"

labels=() files=()
clip() { labels+=$1; files+=$2 }

say -o $dir/1.aiff -- "Standard Mac voice. $text" && clip "system voice" $dir/1.aiff
for n voice in 3 af_heart; do
  mlx_audio.tts.generate --model mlx-community/Kokoro-82M-bf16 --voice $voice --lang_code a \
    --text "Kokoro, ${voice#af_}. $text" --output_path $dir --file_prefix $n --join_audio >/dev/null 2>&1
  wav=($dir/$n*.wav(N))
  (( $#wav )) && clip "Kokoro $voice" $wav[1] || print -u2 "voice-compare: Kokoro $voice failed"
done
key=${$(grep '^ELEVENLABS_API_KEY=' ~/.config/voice-actions/env 2>/dev/null)#*=}
if [[ -n $key ]]; then
  jq -nc --arg text "ElevenLabs. $text" --arg model $VA_ELEVEN_MODEL '{text: $text, model_id: $model}' > $dir/body.json
  # The key goes to curl as a config line on stdin, never on a command line.
  print -r -- "header = \"xi-api-key: $key\"" |
    curl -sS --fail -K - -H 'Content-Type: application/json' --data-binary @$dir/body.json -o $dir/5.pcm \
      "https://api.elevenlabs.io/v1/text-to-speech/$VA_ELEVEN_VOICE/stream?output_format=pcm_24000" &&
    clip "ElevenLabs" $dir/5.pcm || print -u2 "voice-compare: ElevenLabs failed"
else
  print -u2 "voice-compare: no ElevenLabs key; skipped"
fi

route=$($VA_MAC/build/release/va-output 2>/dev/null) || route=call
case $route in
  call)      lead=$VA_LEAD_CALL_MS ;;
  bluetooth) lead=$VA_LEAD_BLUETOOTH_MS ;;
  *)         lead=$VA_LEAD_OTHER_MS ;;
esac
ffplay=${commands[ffplay]:-/opt/homebrew/bin/ffplay}
for i in {1..$#files}; do
  print "$i. $labels[i]"
  format=()
  [[ $files[i] == *.pcm ]] && format=(-f s16le -ar 24000 -ch_layout mono)
  $ffplay -nodisp -autoexit -loglevel error -window_title va-speak $format -af "adelay=${lead}:all=1" -i $files[i] >/dev/null 2>&1
  sleep 1
done
