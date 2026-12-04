#!/bin/zsh -f
# speak-fallback.sh: which engine speaks when one gives no audio (bin/va-speak): eleven, then inworld
# (specs/inworld-fallback.md), then kokoro, then say. It runs a copy of mac/ in a temporary folder with its own run/, stubs first on PATH for
# say and ffplay that write what they would play to files, a stand-in bin/va-tts-server, and a HOME
# whose keys file holds a made-up key. Both engines read file:// URLs (VA_ELEVEN_URL, VA_KOKORO_URL),
# or a closed local port for a server that isn't running, and for ElevenLabs' timing (the first-byte
# limit, AO-31, and a pause mid-stream) a stand-in server on 127.0.0.1. ZDOTDIR is an empty folder, so
# the zsh that runs va-speak skips ~/.zshenv, which would put the real ffplay back in front. Nothing
# plays, no credits are spent, and the live mac/run/ and the real Kokoro server are never touched.
#   mac/test/speak-fallback.sh [--overlay <dir>]
# --overlay lays <dir>/bin/* over the copy, to try a new va-speak before it is saved. About 22 s.
# Prints each check; exits 1 if any failed.
emulate zsh
setopt extendedglob
zmodload zsh/datetime   # EPOCHREALTIME, for the first-byte limit's timing

mac=${0:A:h:h} overlay=
[[ ${1-} == --overlay && -d ${2-} ]] && { overlay=${2:A}; shift 2 }

T=$(mktemp -d ${TMPDIR:-/tmp}/va-speak-fallback.XXXXXX) || exit 1
T=${T:A}
trap 'pkill -f "$T/" 2>/dev/null; rm -rf $T' EXIT
M=$T/repo/mac R=$T/repo/mac/run
mkdir -p $T/stubs $T/zdot $T/home/.config/voice-actions $T/nokey/.config/voice-actions $M
cp -R $mac/config.sh $mac/bin $M/
cp -R $mac:h/shared $M:h/   # the voice catalog config.sh reads (specs/voice-catalog.md)
[[ -n $overlay && -d $overlay/bin ]] && cp $overlay/bin/*(.N) $M/bin/
print -r -- 'ELEVENLABS_API_KEY=made-up'$'\n''INWORLD_API_KEY=made-up-inworld' > $T/home/.config/voice-actions/env
: > $T/nokey/.config/voice-actions/env
mkdir -p $T/noinworld/.config/voice-actions
print -r -- 'ELEVENLABS_API_KEY=made-up' > $T/noinworld/.config/voice-actions/env

stub() { print -r -- "#!/bin/zsh -f"$'\n'"$2" > $1; chmod +x $1 }
# ffplay: what reaches it, from its stdin or its file, goes to `played`.
stub $T/stubs/ffplay 'file=
while (( $# )); do [[ $1 == -i ]] && { file=$2; break }; shift; done
if [[ $file == - ]]; then cat; else cat $file; fi >> '$T'/played'
# say: -o writes the text to the file (which ffplay then plays); without it, the text goes to `said`.
stub $T/stubs/say 'out= text=
while (( $# )); do
  case $1 in -o) out=$2; shift 2 ;; --file-format=*) shift ;; --) shift; text="$*"; break ;; *) text="$*"; break ;; esac
done
text=${text#\[\[slnc <->\]\] }
if [[ -n $out ]]; then print -rn -- "$text" > $out; else print -rn -- "$text" >> '$T'/said; fi'
stub $M/bin/va-tts-server 'print -r -- "$*" >> '$T'/server'

export ZDOTDIR=$T/zdot PATH=$T/stubs:$PATH HOME=$T/home
unset VA_RUN VA_VOICE_SUMMARY VA_VOICE_SHORT VA_VOICE_DEFAULT VA_ELEVEN_URL VA_KOKORO_URL VA_SLOW_COPY VA_EXTRA_LEAD_MS \
  VA_INWORLD_URL VA_INWORLD_VOICE VA_INWORLD_MODEL VA_INWORLD_FIRST_BYTE_S VA_ELEVEN_FIRST_BYTE_S VA_ELEVEN_TROUBLE_S
# The keys file holds a made-up Inworld key, so no run may reach api.inworld.ai: every one goes to a
# closed local port unless its case points VA_INWORLD_URL at the stand-in server.
IDOWN=http://127.0.0.1:1/inworld
export VA_INWORLD_URL=$IDOWN

# Nothing runs unless the copy's config points at the copy and the players are the stubs.
where=$(/bin/zsh -fc "source $M/config.sh; print -r -- \$VA_MAC \$VA_RUN")
[[ $where == "$M $R" ]] || { print "the copy's config points elsewhere: $where"; exit 1 }
for w in say ffplay; do
  [[ $(/bin/zsh -c "whence -p $w") == $T/stubs/$w ]] || { print "unsafe: $w is not stubbed"; exit 1 }
done
# An ElevenLabs voice from the copy's catalog, never written here (specs/voice-catalog.md, decision 7):
# the second offered, a button's voice, with its ID; and the default's ID.
voices=(${(f)"$(/bin/zsh -fc "source $M/config.sh; print -rl -- \$VA_ELEVEN_OFFERED[2] \$VA_ELEVEN_VOICES[\$VA_ELEVEN_OFFERED[2]] \$VA_ELEVEN_VOICES[\$VA_ELEVEN_OFFERED[1]]")"})
V2=$voices[1] V2_ID=$voices[2] DEFAULT_ID=$voices[3]
[[ -n $V2 && -n $V2_ID && -n $DEFAULT_ID ]] || { print "the copy's catalog gave no voices: $voices"; exit 1 }

print -rn -- 'eleven audio' > $T/eleven.pcm
print -rn -- 'kokoro audio' > $T/kokoro.pcm
OK_E=file://$T/eleven.pcm OK_K=file://$T/kokoro.pcm GONE=file://$T/none.pcm DOWN=http://127.0.0.1:1/speak
TEXT="The tests pass."

# A stand-in ElevenLabs on 127.0.0.1, for timing: /slow sends nothing for 8 s, then the audio;
# /pause sends its headers and "eleven " at once, then "audio" 4 s later.
# Its /inworld/* paths stand in for Inworld's NDJSON stream (specs/inworld-fallback.md): each request's
# body and Authorization header kept in <port file>.inworld-body and .inworld-auth, and each call
# counted in .inworld-hits. /inworld/ok: a first line with the usage and "inworld ", a timestamp line
# with empty audio, then "audio" split across two writes as a last line with no newline. /inworld/slow:
# its headers and a timestamp line at once, then no audio for 4 s. /inworld/error-first: HTTP 200 and an
# error line before any audio. /inworld/error-after: "inworld " then an error line, then audio that
# mustn't play. /inworld/429: the plain-text refusal.
cat > $T/eleven-server.py <<'EOF'
import base64, http.server, json, sys, time
def audio(text, chars=None):
    result = {"audioContent": base64.b64encode(text).decode()}
    if chars is not None:
        result["usage"] = {"processedCharactersCount": chars, "modelId": "inworld-tts-2"}
    return json.dumps({"result": result}).encode()
STAMP = json.dumps({"result": {"audioContent": "", "timestampInfo": {}}}).encode()
ERROR = json.dumps({"error": {"code": 13, "message": "Internal error mid-stream"}}).encode()
class Handler(http.server.BaseHTTPRequestHandler):
    def inworld(self, body):
        open(sys.argv[1] + '.inworld-hits', 'a').write(self.path + '\n')
        open(sys.argv[1] + '.inworld-body', 'wb').write(body)
        open(sys.argv[1] + '.inworld-auth', 'w').write(self.headers.get('Authorization', ''))
        refusals = {'/inworld/429': (429, b'Rate limit exceeded.'),
                    '/inworld/401': (401, b'Unauthorized: Basic FAKE-ECHOED-KEY-123 is not valid'),
                    '/inworld/400': (400, json.dumps({"error": {"code": 5, "message": "Unknown voice"}}).encode()),
                    '/inworld/403': (403, json.dumps({"error": {"code": 7, "message": "Key FAKE-ECHOED-KEY-123 denied"}}).encode())}
        if self.path == '/inworld/403-cut':   # the JSON body whole, the transfer cut short: curl exit 18, not 22
            self.send_response(403)
            self.send_header('Content-Length', '999')
            self.end_headers()
            self.wfile.write(json.dumps({"error": {"code": 7, "message": "Key FAKE-ECHOED-KEY-123 denied"}}).encode())
            return
        if self.path in refusals:
            status, text = refusals[self.path]
            self.send_response(status)
            self.end_headers()
            self.wfile.write(text)
            return
        self.send_response(200)
        self.end_headers()
        w = self.wfile
        if self.path == '/inworld/ok':
            w.write(audio(b'inworld ', len(json.loads(body)['text'])) + b'\n' + STAMP + b'\n'); w.flush()
            line = audio(b'audio')
            w.write(line[:10]); w.flush(); time.sleep(0.2); w.write(line[10:])
        elif self.path == '/inworld/slow':
            w.write(STAMP + b'\n'); w.flush(); time.sleep(4); w.write(audio(b'late audio') + b'\n')
        elif self.path == '/inworld/error-first':
            w.write(STAMP + b'\n' + ERROR + b'\n')
        elif self.path == '/inworld/bad-base64':
            w.write(json.dumps({"result": {"audioContent": "abc"}}).encode() + b'\n')
        elif self.path == '/inworld/bad-result':
            w.write(json.dumps({"result": ["not", "an", "object"]}).encode() + b'\n')
        elif self.path == '/inworld/bad-after':
            w.write(audio(b'inworld ', 15) + b'\n'); w.flush(); time.sleep(0.2)
            w.write(json.dumps({"result": {"audioContent": "abc"}}).encode() + b'\n' + audio(b'more audio') + b'\n')
        elif self.path == '/inworld/error-after':
            w.write(audio(b'inworld ', 15) + b'\n'); w.flush(); time.sleep(0.2)
            w.write(ERROR + b'\n' + audio(b'more audio') + b'\n')
    def do_POST(self):
        body = self.rfile.read(int(self.headers.get('Content-Length', 0)))
        if self.path.startswith('/inworld/'):
            try:
                self.inworld(body)
            except OSError:
                pass   # va-speak hung up
            return
        open(sys.argv[1] + '.hits', 'a').write(self.path + '\n')   # every ElevenLabs call, counted
        try:
            if self.path == '/slow':
                time.sleep(8)
            self.send_response(200)
            self.send_header('Content-Length', '12')
            self.end_headers()
            self.wfile.write(b'eleven ')
            if self.path == '/pause':
                time.sleep(4)
            self.wfile.write(b'audio')
        except OSError:
            pass   # va-speak hung up
    def log_message(self, *args):
        pass
server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), Handler)
open(sys.argv[1] + '.part', 'w').write(str(server.server_address[1]))
import os; os.rename(sys.argv[1] + '.part', sys.argv[1])
server.serve_forever()
EOF
/usr/bin/python3 -I $T/eleven-server.py $T/eleven-port &!
repeat 200; do [[ -s $T/eleven-port ]] && break; sleep 0.01; done
[[ -s $T/eleven-port ]] || { print "the stand-in ElevenLabs server didn't start"; exit 1 }
SLOW=http://127.0.0.1:$(<$T/eleven-port)/slow PAUSE=http://127.0.0.1:$(<$T/eleven-port)/pause
IW=http://127.0.0.1:$(<$T/eleven-port)/inworld
# The live API never: a case's Inworld URL is the stand-in or the closed port.
[[ $VA_INWORLD_URL == http://127.0.0.1:* && $IW == http://127.0.0.1:* ]] || { print "unsafe: Inworld URL $VA_INWORLD_URL"; exit 1 }

pass=0 fail=0
check() {  # check <what> <value> <pattern>
  if [[ $2 == ${~3} ]]; then print -r -- "  ok   $1"; (( pass += 1 ))
  else print -r -- "  FAIL $1: got '$2'"; (( fail += 1 )); fi
}
# speak <engine> <eleven url> <kokoro url> <kind>: runs va-speak; sets out, played, said, server, saved.
# With keep set, the run/ of the run before stays (the trouble window's file among it).
speak() {
  rm -rf $T/played $T/said $T/server
  [[ -n ${keep-} ]] || rm -rf $R
  print -r -- "VA_VOICE_DEFAULT=$1" > $M/config.local.sh
  : > $T/waiting
  local args=($4 $TEXT)
  [[ $4 == summary ]] && args+=(supa-t1 --waiting $T/waiting)
  local began=$EPOCHREALTIME
  out=$(VA_ELEVEN_URL=$2 VA_KOKORO_URL=$3 /bin/zsh $M/bin/va-speak $args)
  took=$(( EPOCHREALTIME - began ))
  played= said= server= saved=
  [[ -f $T/played ]] && played=$(<$T/played)
  [[ -f $T/said ]] && said=$(<$T/said)
  [[ -f $T/server ]] && server=$(<$T/server)
  [[ -f $R/tmp/supa-t1/last.json ]] && saved=$(jq -r .engine $R/tmp/supa-t1/last.json)
  logged=$(tail -1 $R/speak.log 2>/dev/null | jq -r '"\(.engine) \(.result)"')
}

print "eleven: it speaks, and nothing else is tried"
speak eleven $OK_E $OK_K summary
check "the caller's line" "$out" "eleven [0-9.]## - -"
check "ElevenLabs' audio played" "$played" "eleven audio"
check "saved as eleven's" "$saved" eleven

print "eleven gives no audio: kokoro speaks the summary"
speak eleven $GONE $OK_K summary
check "the caller's line" "$out" "kokoro [0-9.]## - eleven: curl exit 37,*"
check "Kokoro's audio played, and only that" "$played" "kokoro audio"
check "saved as kokoro's, for a replay" "$saved $(<$R/tmp/supa-t1/last.pcm)" "kokoro kokoro audio"
check "speak.log" "$logged" "kokoro done"
check "the waiting summary is gone" "$([[ -e $T/waiting ]] && print there)" ""
check "say never ran" "$said" ""
check "a quick failure falls back at once, not at the first-byte limit" "$(( took < 1 ))" 1

# Inworld at the closed port, in the cases before the Inworld ones: its reason in the chain.
INO="inworld: curl exit 7, HTTP 000: *"

print "eleven sends no first byte for 8 s: kokoro speaks after the first-byte limit, 5 s by default (AO-31)"
speak eleven $SLOW $OK_K summary
check "the caller's line" "$out" "kokoro [0-9.]## - eleven: no first byte in 5 s; $INO"
check "Kokoro's audio played, and only that" "$played" "kokoro audio"
check "saved as kokoro's" "$saved" kokoro
check "it gave up at 5 s ($(printf %.2f $took) s in all)" "$(( took >= 5 && took < 6.5 ))" 1
# The limit from the environment (or config.local.sh): the same, sooner.
VA_ELEVEN_FIRST_BYTE_S=2.5 speak eleven $SLOW $OK_K short
check "short speech, 2.5 s set: the caller's line" "$out" "kokoro [0-9.]## - eleven: no first byte in 2.5 s; $INO"
check "short speech, 2.5 s set: Kokoro's audio played" "$played" "kokoro audio"
check "short speech, 2.5 s set: it gave up at 2.5 s ($(printf %.2f $took) s in all)" "$(( took >= 2.5 && took < 4 ))" 1

print "eleven's stream starts, then pauses for 4 s: it plays out, with no fallback"
speak eleven $PAUSE $OK_K summary
check "the caller's line" "$out" "eleven [0-9.]## - -"
check "ElevenLabs' audio played, all of it" "$played" "eleven audio"
check "saved as eleven's" "$saved" eleven
speak eleven $PAUSE $OK_K short
check "short speech: the caller's line" "$out" "eleven [0-9.]## - -"
check "short speech: ElevenLabs' audio played, all of it" "$played" "eleven audio"

print "eleven gives no audio: kokoro speaks short speech"
speak eleven $GONE $OK_K short
check "the caller's line" "$out" "kokoro [0-9.]## - eleven: curl exit 37,*"
check "Kokoro's audio played" "$played" "kokoro audio"

print "no ElevenLabs key and no Inworld key: kokoro speaks"
HOME=$T/nokey speak eleven $OK_E $OK_K summary
check "the caller's line" "$out" "kokoro [0-9.]## - no ElevenLabs key; no Inworld key"
check "Kokoro's audio played" "$played" "kokoro audio"

print "neither gives audio, the Kokoro server not running: say speaks, and the server is started"
speak eleven $GONE $DOWN summary
check "the caller's line" "$out" "say - - eleven: curl exit 37,*; kokoro server not running, starting it; curl exit 7,*"
check "say's file played" "$played" "$TEXT"
check "saved as say's" "$saved" say
check "the server was started" "$server" start
speak eleven $GONE $DOWN short
check "short speech: the caller's line" "$out" "say - - eleven: curl exit 37,*; kokoro server not running,*"
check "short speech: say spoke" "$said" "$TEXT"

print "kokoro: it speaks; with no audio say does, and ElevenLabs is never tried"
speak kokoro $OK_E $OK_K summary
check "the caller's line" "$out" "kokoro [0-9.]## - -"
speak kokoro $OK_E $GONE summary
check "no audio: the caller's line" "$out" "say - - curl exit 37,*"
check "no audio: say's file played" "$played" "$TEXT"
check "no audio: the server wasn't started (it answered)" "$server" ""

# The ElevenLabs trouble window (AO-33). hits: the stand-in ElevenLabs' calls so far.
hits() { [[ -f $T/eleven-port.hits ]] && wc -l < $T/eleven-port.hits | tr -d ' ' || print 0 }
# The stand-in server's record, once its detached start has written it (up to 2 s).
server_log() { repeat 200; do [[ -s $T/server ]] && break; sleep 0.01; done; [[ -f $T/server ]] && print -r -- "$(<$T/server)" }
trouble_end() { [[ -f $R/eleven-trouble ]] && print -r -- "$(<$R/eleven-trouble)" }
zmodload zsh/datetime
WINDOW="ElevenLabs trouble window until <->:<->:<->"

print "the trouble window: ElevenLabs gives no audio, so it opens for 5 minutes"
began=$EPOCHSECONDS
VA_ELEVEN_FIRST_BYTE_S=2.5 speak eleven $SLOW $OK_K summary   # 2.5: the same window, sooner
end=$(trouble_end)
check "the caller's line is the usual fallback" "$out" "kokoro [0-9.]## - eleven: no first byte in 2.5 s; $INO"
check "run/eleven-trouble holds its end, 300 s on" "$(( end >= began + 300 && end <= EPOCHSECONDS + 300 ))" 1
check "the server wasn't started (Kokoro answered)" "$([[ -f $T/server ]] && cat $T/server)" ""
check "speak.log names the fallback and the window's end" \
  "$(tail -1 $R/speak.log | jq -r '"\(.engine) \(.fallback) until \(.trouble_until)"')" \
  "kokoro eleven: no first byte in 2.5 s; $INO until $(strftime %H:%M:%S $end)"
check "no leftover temporary file" "$(print -l $R/eleven-trouble.*(N))" ""

print "in the window, Inworld down: the next items go to Kokoro, with no ElevenLabs call"
before=$(hits)
keep=1 speak eleven $SLOW $OK_K summary
check "the caller's line" "$out" "kokoro [0-9.]## - $WINDOW; $INO"
check "the reason names the window's end" "$out" "* $(strftime %H:%M:%S $end); *"
check "Kokoro's audio played" "$played" "kokoro audio"
check "saved as kokoro's" "$saved" kokoro
check "no wait for ElevenLabs ($(printf %.2f $took) s)" "$(( took < 1 ))" 1
check "speak.log's fallback" "$(tail -1 $R/speak.log | jq -r '"\(.engine) \(.result) \(.trouble_until) \(.fallback)"')" "kokoro done null $WINDOW; $INO"
check "the window's end is unchanged" "$(trouble_end)" $end
keep=1 speak eleven $SLOW $OK_K short
check "short speech: the caller's line" "$out" "kokoro [0-9.]## - $WINDOW; $INO"
check "short speech: no wait ($(printf %.2f $took) s)" "$(( took < 1 ))" 1
check "ElevenLabs was never called" "$(hits)" $before
keep=1 VA_SPEAK_VOICE=$V2 speak say $SLOW $OK_K short
check "a button's ElevenLabs voice skips ElevenLabs too" "$(hits) $out" "$before kokoro [0-9.]## - $WINDOW; $INO"

print "in the window with Inworld and the Kokoro server down: say speaks, and the server is started"
keep=1 speak eleven $OK_E $DOWN summary
check "the caller's line" "$out" "say - - $WINDOW; $INO; kokoro server not running, starting it; curl exit 7,*"
check "say's file played" "$played" "$TEXT"
check "the server was started" "$(server_log)" start
check "speak.log's fallback is the whole reason" "$(tail -1 $R/speak.log | jq -r .fallback)" "$WINDOW; $INO; kokoro server not running,*"

print "a replay in the window plays the saved ElevenLabs audio"
speak eleven $OK_E $OK_K summary
check "saved as eleven's" "$saved" eleven
print -r -- $(( EPOCHSECONDS + 300 )) > $R/eleven-trouble
rm -f $T/played
out=$(/bin/zsh $M/bin/va-speak replay supa-t1)
check "the caller's line" "$out" "replay - - -"
check "ElevenLabs' saved audio played" "$(<$T/played)" "eleven audio"

print "after the window: ElevenLabs is tried again"
past=$(( EPOCHSECONDS - 1 ))
print -r -- $past > $R/eleven-trouble
keep=1 speak eleven $OK_E $OK_K summary
check "the caller's line" "$out" "eleven [0-9.]## - -"
check "ElevenLabs' audio played" "$played" "eleven audio"
check "a success changes nothing" "$(trouble_end)" $past
check "speak.log has no fallback" "$(tail -1 $R/speak.log | jq -r '"\(.engine) \(.fallback) \(.trouble_until)"')" "eleven null null"
began=$EPOCHSECONDS
keep=1 speak eleven $GONE $OK_K summary
end=$(trouble_end)
check "a failure opens a new window" "$(( end >= began + 300 ))" 1
check "its item fell back as usual" "$out" "kokoro [0-9.]## - eleven: curl exit 37,*"

print "a success with no window writes none; VA_ELEVEN_TROUBLE_S sets its length"
speak eleven $OK_E $OK_K short
check "no window" "$(trouble_end)" ""
began=$EPOCHSECONDS
VA_ELEVEN_TROUBLE_S=60 speak eleven $GONE $OK_K short
end=$(trouble_end)
server_log >/dev/null   # its detached start has written, before the va-engine cases look
check "60 s from the environment" "$(( end >= began + 60 && end <= EPOCHSECONDS + 60 ))" 1
print -r -- "VA_VOICE_DEFAULT=eleven"$'\n'"VA_ELEVEN_TROUBLE_S=120" > $M/config.local.sh
check "120 s from config.local.sh" "$(/bin/zsh -fc "source $M/config.sh; print -r -- \$VA_ELEVEN_TROUBLE_S")" 120

print "va-engine leaves the Kokoro server running while the window is open"
print -r -- $(( EPOCHSECONDS + 300 )) > $R/eleven-trouble
rm -f $T/server
check "eleven: kept" "$(/bin/zsh $M/bin/va-engine eleven)" "engine eleven, kokoro server kept for the ElevenLabs trouble window"
check "say: kept" "$(/bin/zsh $M/bin/va-engine say)" "engine say, kokoro server kept for the ElevenLabs trouble window"
check "the server wasn't stopped" "$([[ -f $T/server ]] && cat $T/server)" ""
print -r -- $(( EPOCHSECONDS - 1 )) > $R/eleven-trouble
/bin/zsh $M/bin/va-engine eleven >/dev/null
check "after the window: stopped" "$(<$T/server)" stop

# Inworld TTS-2 (specs/inworld-fallback.md), against the stand-in's /inworld/* paths.
iw_hits() { [[ -f $T/eleven-port.inworld-hits ]] && wc -l < $T/eleven-port.inworld-hits | tr -d ' ' || print 0 }
iw_body() { jq -r "$1" $T/eleven-port.inworld-body }

print "Inworld: ElevenLabs gives no audio, and Inworld speaks the summary"
VA_INWORLD_URL=$IW/ok speak eleven $GONE $OK_K summary
check "the caller's line: its characters, and ElevenLabs' reason" "$out" "inworld [0-9.]## 15 eleven: curl exit 37,*"
check "Inworld's audio played: each line decoded, a timestamp line skipped, a last line with no newline" "$played" "inworld audio"
check "saved as inworld's, for a replay" "$saved $(<$R/tmp/supa-t1/last.pcm)" "inworld inworld audio"
check "speak.log" "$(tail -1 $R/speak.log | jq -r '"\(.engine) \(.result) \(.first_byte_s > 0) \(.fallback)"')" "inworld done true eleven: curl exit 37,*"
check "the trouble window opened" "$([[ -n $(trouble_end) ]] && print open)" open
check "a resume that follows the download names Inworld" "$(<$R/tmp/supa-t1/last.pcm.engine)" inworld
check "the key sent as it is, after one Basic" "$(<$T/eleven-port.inworld-auth)" "Basic made-up-inworld"
check "the body: TTS-2, Sienna, PCM at 24,000 Hz" "$(jq -c . $T/eleven-port.inworld-body)" \
  '{"text":"The tests pass.","voiceId":"Sienna","modelId":"inworld-tts-2","audioConfig":{"audioEncoding":"PCM","sampleRateHertz":24000}}'
rm -f $T/played
check "a replay plays Inworld's saved audio" "$(/bin/zsh $M/bin/va-speak replay supa-t1) $(<$T/played)" "replay - - - inworld audio"
VA_INWORLD_URL=$IW/ok speak eleven $GONE $OK_K short
check "short speech: the caller's line" "$out" "inworld [0-9.]## 15 eleven: curl exit 37,*"
check "short speech: Inworld's audio played" "$played" "inworld audio"

print "Inworld: in the trouble window an item goes straight to it, with no ElevenLabs call"
before=$(hits)
keep=1 VA_INWORLD_URL=$IW/ok speak eleven $SLOW $OK_K summary
check "the caller's line" "$out" "inworld [0-9.]## 15 $WINDOW"
check "Inworld's audio played" "$played" "inworld audio"
check "no wait ($(printf %.2f $took) s)" "$(( took < 1.5 ))" 1
check "ElevenLabs was never called" "$(hits)" $before

print "Inworld: no Inworld key, so it is skipped, with the reason"
iw_before=$(iw_hits)
HOME=$T/noinworld VA_INWORLD_URL=$IW/ok speak eleven $GONE $OK_K summary
check "the caller's line" "$out" "kokoro [0-9.]## - eleven: curl exit 37,*; no Inworld key"
check "speak.log's fallback" "$(tail -1 $R/speak.log | jq -r .fallback)" "eleven: curl exit 37,*; no Inworld key"
check "Inworld was never called" "$(iw_hits)" $iw_before

# shared/voices.txt missing (specs/voice-catalog.md, Expected outcome 6): config.sh sets no ElevenLabs
# voice, so the eleven engine goes on to Inworld at once, as with no key: no ElevenLabs call and no
# trouble window, since ElevenLabs isn't in trouble. A voice ID still plays.
print "the voice catalog missing: no ElevenLabs voice, so Inworld at once, then Kokoro"
mv $M:h/shared/voices.txt $T/voices.held
before=$(hits)
VA_INWORLD_URL=$IW/ok speak eleven $SLOW $OK_K summary
check "the caller's line" "$out" "inworld [0-9.]## 15 no ElevenLabs voice"
check "Inworld's audio played" "$played" "inworld audio"
check "no wait ($(printf %.2f $took) s)" "$(( took < 1.5 ))" 1
check "ElevenLabs was never called" "$(hits)" $before
check "no trouble window" "$(trouble_end)" ""
speak eleven $SLOW $OK_K short
check "Inworld down too: Kokoro, with both reasons" "$out" "kokoro [0-9.]## - no ElevenLabs voice; $INO"
check "still no ElevenLabs call" "$(hits)" $before
check "a name, unresolved with no catalog, is no voice either" \
  "$(VA_ELEVEN_VOICE=Somebody speak eleven $SLOW $OK_K short; print -r -- $out)" "kokoro [0-9.]## - no ElevenLabs voice; $INO"
VA_ELEVEN_VOICE=$DEFAULT_ID speak eleven $OK_E $OK_K summary
check "a voice ID still plays" "$out $played" "eleven [0-9.]## - - eleven audio"
mv -f $T/voices.held $M:h/shared/voices.txt

print "Inworld: no first audio in 2.5 s (headers and a timestamp line come at once): Kokoro speaks"
VA_INWORLD_URL=$IW/slow speak eleven $GONE $OK_K summary
check "the caller's line" "$out" "kokoro [0-9.]## - eleven: curl exit 37,*; inworld: no first byte in 2.5 s"
check "Kokoro's audio played, and only that" "$played" "kokoro audio"
check "it gave up at 2.5 s ($(printf %.2f $took) s in all)" "$(( took >= 2.5 && took < 4 ))" 1
VA_INWORLD_FIRST_BYTE_S=1 VA_INWORLD_URL=$IW/slow speak eleven $GONE $OK_K short
check "short speech, 1 s set: the caller's line" "$out" "kokoro [0-9.]## - eleven: curl exit 37,*; inworld: no first byte in 1 s"
check "short speech, 1 s set: it gave up at 1 s ($(printf %.2f $took) s in all)" "$(( took >= 1 && took < 2.5 ))" 1

print "Inworld: HTTP 200, then an error line before any audio: Kokoro speaks"
VA_INWORLD_URL=$IW/error-first speak eleven $GONE $OK_K summary
check "the caller's line" "$out" "kokoro [0-9.]## - eleven: curl exit 37,*; inworld: HTTP 200: Internal error mid-stream"
check "Kokoro's audio played, and only that" "$played" "kokoro audio"
check "saved as kokoro's" "$saved" kokoro

print "Inworld: the error line after some audio: the audio heard is kept, with no fallback"
VA_INWORLD_URL=$IW/error-after speak eleven $GONE $OK_K summary
check "the caller's line" "$out" "inworld [0-9.]## 15 eleven: curl exit 37,*"
check "the audio before the error played, and nothing after it" "$played" "inworld "
check "saved as inworld's" "$saved" inworld
check "speak.log's reason names the error" "$(tail -1 $R/speak.log | jq -r '"\(.engine) \(.result) \(.reason)"')" \
  "inworld done inworld: error after audio: Internal error mid-stream"
VA_INWORLD_URL=$IW/error-after speak eleven $GONE $OK_K short
check "short speech: the audio before the error played" "$out / $played" "inworld [0-9.]## 15 eleven:* / inworld "

print "Inworld: a refusal falls back with its status, and only Inworld's JSON message, never the raw body"
VA_INWORLD_URL=$IW/429 speak eleven $GONE $OK_K short
check "429, plain text: the status alone" "$out" "kokoro [0-9.]## - eleven: curl exit 37,*; inworld: HTTP 429"
check "Kokoro's audio played" "$played" "kokoro audio"
VA_INWORLD_URL=$IW/401 speak eleven $GONE $OK_K summary
check "401, a body echoing a key: the status alone" "$out" "kokoro [0-9.]## - eleven: curl exit 37,*; inworld: HTTP 401"
check "Kokoro's audio played" "$played" "kokoro audio"
check "the echoed key is in no log or file under run/" "$(grep -rl FAKE-ECHOED-KEY $R 2>/dev/null)" ""
check "nor in the caller's line" "$(grep -c FAKE-ECHOED-KEY <<< $out)" 0
VA_INWORLD_URL=$IW/400 speak eleven $GONE $OK_K short
check "400, Inworld's JSON error: the status and its message" "$out" "kokoro [0-9.]## - eleven: curl exit 37,*; inworld: HTTP 400: Unknown voice"
VA_INWORLD_URL=$IW/403 speak eleven $GONE $OK_K summary
check "403, even a JSON message: the status alone" "$out" "kokoro [0-9.]## - eleven: curl exit 37,*; inworld: HTTP 403"
check "its echoed key is in no log or file under run/" "$(grep -rl FAKE-ECHOED-KEY $R 2>/dev/null)" ""
VA_INWORLD_URL=$IW/403-cut speak eleven $GONE $OK_K summary
check "403 cut short (curl exit 18): the status alone" "$out" "kokoro [0-9.]## - eleven: curl exit 37,*; inworld: HTTP 403"
check "its echoed key is in no file under run/ either" "$(grep -rl FAKE-ECHOED-KEY $R 2>/dev/null)" ""

print "Inworld: malformed lines end as a clean failure with a reason, not a traceback"
VA_INWORLD_URL=$IW/bad-base64 speak eleven $GONE $OK_K summary
check "bad base64 before any audio: Kokoro speaks" "$out" "kokoro [0-9.]## - eleven: curl exit 37,*; inworld: HTTP 200: audio that is not base64"
check "Kokoro's audio played" "$played" "kokoro audio"
VA_INWORLD_URL=$IW/bad-result speak eleven $GONE $OK_K short
check "a result that isn't an object" "$out" "kokoro [0-9.]## - eleven: curl exit 37,*; inworld: HTTP 200: a result that is not an object"
VA_INWORLD_URL=$IW/bad-after speak eleven $GONE $OK_K summary
check "bad base64 after audio: the audio heard is kept" "$out / $played" "inworld [0-9.]## 15 eleven:* / inworld "
check "speak.log's reason" "$(tail -1 $R/speak.log | jq -r .reason)" "inworld: error after audio: audio that is not base64"
# No traceback reached a caller: va-speak's stderr went to the terminal, so run one case again with it kept.
VA_INWORLD_URL=$IW/bad-base64 VA_ELEVEN_URL=$GONE VA_KOKORO_URL=$OK_K /bin/zsh $M/bin/va-speak short "The tests pass." >/dev/null 2> $T/stderr
check "no traceback" "$(grep -c Traceback $T/stderr)" 0
TEXT="The tests pass."

print "Inworld: the tags converted (decision 8)"
TEXT="[pause] One [short pause] two [LONG PAUSE] three [laughing] [Laughs] [breathes] [whispers] four"
VA_INWORLD_URL=$IW/ok speak eleven $GONE $OK_K short
WANT='<break time="0.5s"/> One <break time="0.25s"/> two <break time="1s"/> three [laugh] [laugh] [breathe] [whispers] four'
check "pauses to breaks, sounds renamed, other tags kept" "$(iw_body .text)" "${(b)WANT}"
TEXT=; repeat 22 TEXT+="Go [pause] "
VA_INWORLD_URL=$IW/ok speak eleven $GONE $OK_K short
check "past 20 breaks the rest are removed" "$(iw_body .text | grep -o '<break' | wc -l | tr -d ' ') $(iw_body .text | grep -c '\[pause\]')" "20 0"

print "Inworld: a steering tag ends at its sentence's end with [reset], and the sounds take Inworld's names (2026-11-18)"
# The same cases as InworldFallbackTest's steeringEndsAtItsSentenceEnd and soundsTakeInworldsNames: <what> <text> <wanted>.
cases=(
  "a reset after the full stop, before the pause after it"
  '[whispers] Quiet now. [pause] Yes. Done.' '[whispers] Quiet now. [reset] <break time="0.5s"/> Yes. Done.'
  "a pause right after the full stop"
  '[whispers] Quiet now.[pause] Yes.' '[whispers] Quiet now. [reset]<break time="0.5s"/> Yes.'
  "a second steering tag in the sentence: one reset"
  '[whispers] Quiet [excited] now. Next one.' '[whispers] Quiet [excited] now. [reset] Next one.'
  "a tag in the last sentence: none at the end"
  'Hello there. [excited] Great news!' 'Hello there. [excited] Great news!'
  "a question mark ends a sentence, a decimal point doesn't"
  '[sad] Is it 3.2 percent? Yes.' '[sad] Is it 3.2 percent? [reset] Yes.'
  "each steering tag's own sentence"
  '[whispers] One. Two. [excited] Three. Four.' '[whispers] One. [reset] Two. [excited] Three. [reset] Four.'
  "a sound after the last full stop still gets one"
  '[whispers] Bye. [laughs]' '[whispers] Bye. [reset] [laugh]'
  "an unlisted form stays steering"
  '[sighs heavily] Long day. [shout] Stop. Okay.' '[sighs heavily] Long day. [reset] [shout] Stop. [reset] Okay.'
  "a steering tag right before a pause"
  '[whispers][pause] Quiet now. Next.' '[whispers]<break time="0.5s"/> Quiet now. [reset] Next.'
  "two tags together mid-sentence"
  '[excited] It worked [pause][laughs] finally. Next.' '[excited] It worked <break time="0.5s"/>[laugh] finally. [reset] Next.'
  "no sentence end after the tag: none"
  '[whispers] no full stop here' '[whispers] no full stop here'
  "an exclamation mark ends a sentence"
  '[excited] We won! Now what.' '[excited] We won! [reset] Now what.'
  "a line break after the full stop"
  $'[whispers] Quiet now.\nNext.' $'[whispers] Quiet now. [reset]\nNext.'
  "a no-break space after the full stop isn't a sentence end"
  $'[whispers] Quiet now. Next. Done.' $'[whispers] Quiet now. Next. [reset] Done.'
  "sounds take Inworld's names and need no reset"
  'Fine [chuckles] really. [Clears Throat] Next. [gasps] Oh.' 'Fine [chuckle] really. [clear throat] Next. [gasp] Oh.'
  "more of Inworld's names"
  '[giggles] [coughing] [sniffles] [yawns] [groans] [whistle] [Lip Smacks] [throat clearing] [cries] Hi.'
  '[giggle] [cough] [sniffle] [yawn] [groan] [whistle] [lip smack] [clear throat] [cry] Hi.'
)
for what TEXT WANT in $cases; do
  VA_INWORLD_URL=$IW/ok speak eleven $GONE $OK_K short
  check $what "$(iw_body .text)" "${(b)WANT}"
done
# Empty text never reaches Inworld (va-speak has nothing to say), so the function alone: the copy's
# sound table and inworld_tags, from the table's first line to the function's closing brace.
iw_tags() {  # iw_tags <text>: prints inworld_tags' result in brackets
  /bin/zsh -fc 'setopt extendedglob
    eval "$(awk '\''/^inworld_sound_list=\(/{p=1} p{print} p&&/^}$/&&f{exit} /^inworld_tags\(\)/{f=1}'\'' $1)"
    inworld_tags $2; print -rn -- "[$REPLY]"' iw_tags $M/bin/va-speak "$1"
}
check "empty text stays empty" "$(iw_tags '')" '\[\]'
TEXT="[whispers] "; for i in {1..22}; do TEXT+="w$i. [pause] "; done; TEXT+="end."
VA_INWORLD_URL=$IW/ok speak eleven $GONE $OK_K short
check "past 20 pauses: 20 breaks, one reset after the first sentence" \
  "$(iw_body .text | grep -o '<break' | wc -l | tr -d ' ') $(iw_body .text | grep -o '\[reset\]' | wc -l | tr -d ' ') $(iw_body .text | grep -c '\[pause\]')" "20 1 0"
WANT='[whispers] w1. [reset] <break time="0.5s"/> w2. <break time="0.5s"/> w3.'
check "past 20 pauses: the start" "$(iw_body .text)" "${(b)WANT}*"

print "Inworld: text over 4,000 UTF-16 units isn't sent"
iw_before=$(iw_hits)
x=; TEXT=${(l:4001::x:)x}
VA_INWORLD_URL=$IW/ok speak eleven $GONE $OK_K short
check "4,001 characters: the caller's line" "$out" "kokoro [0-9.]## - eleven: curl exit 37,*; inworld: text over 4000"
TEXT=; repeat 2001 TEXT+=$'\U1F600'   # 2,001 characters, each two UTF-16 units
VA_INWORLD_URL=$IW/ok speak eleven $GONE $OK_K short
check "2,001 emoji, 4,002 units: the caller's line" "$out" "kokoro [0-9.]## - eleven: curl exit 37,*; inworld: text over 4000"
check "Inworld was never called" "$(iw_hits)" $iw_before
TEXT=${(l:4000::x:)x}
VA_INWORLD_URL=$IW/ok speak eleven $GONE $OK_K short
check "4,000 characters are sent, whole" "$out ${#$(iw_body .text)}" "inworld [0-9.]## 4000 eleven:* 4000"

print "Inworld: VA_INWORLD_VOICE takes any voice ID"
TEXT="The tests pass."
VA_INWORLD_VOICE=Camille VA_INWORLD_URL=$IW/ok speak eleven $GONE $OK_K short
check "the body's voice" "$(iw_body .voiceId)" Camille
print -r -- "VA_VOICE_DEFAULT=eleven"$'\n'"VA_INWORLD_VOICE=Celeste" > $M/config.local.sh
check "config.local.sh's voice" "$(/bin/zsh -fc "source $M/config.sh; print -r -- \$VA_INWORLD_VOICE \$VA_INWORLD_MODEL \$VA_INWORLD_FIRST_BYTE_S")" "Celeste inworld-tts-2 2.5"

# The inworld engine, chosen on purpose (specs/inworld-fallback.md step 13): Inworld, then Kokoro, then
# say; ElevenLabs never, so the trouble window is neither read nor opened.
print "the inworld engine: Inworld speaks, with no ElevenLabs call"
before=$(hits)
VA_INWORLD_URL=$IW/ok speak inworld $SLOW $OK_K summary
check "the caller's line: no fallback" "$out" "inworld [0-9.]## 15 -"
check "Inworld's audio played" "$played" "inworld audio"
check "saved as inworld's" "$saved" inworld
check "the voice sent: Sienna" "$(iw_body .voiceId)" Sienna
check "ElevenLabs was never called" "$(hits)" $before
VA_INWORLD_URL=$IW/ok speak inworld $SLOW $OK_K short
check "short speech: the caller's line" "$out" "inworld [0-9.]## 15 -"
# A short Inworld line is saved in the short-speech cache (AO-35), so the cases that need a stream clear it.
nocache() { rm -rf "$HOME/Library/Application Support/voice-actions/speech-cache" }
check "and saved in the short-speech cache: the same line again is a hit" \
  "$(VA_INWORLD_URL=$IW/ok speak inworld $SLOW $OK_K short; print -r -- $out)" "inworld - 0 -"
nocache
print -r -- $(( EPOCHSECONDS + 300 )) > $R/eleven-trouble
keep=1 VA_INWORLD_URL=$IW/ok speak inworld $SLOW $OK_K short
check "in the trouble window: the same, with no window in the reason" "$out" "inworld [0-9.]## 15 -"
rm -f $R/eleven-trouble

print "the inworld engine with no audio from Inworld: Kokoro, then say, and no window opens"
speak inworld $SLOW $OK_K summary
check "Inworld down: Kokoro speaks" "$out" "kokoro [0-9.]## - inworld: curl exit 7,*"
check "Kokoro's audio played" "$played" "kokoro audio"
check "no trouble window" "$(trouble_end)" ""
VA_INWORLD_URL=$IW/slow speak inworld $SLOW $OK_K short
check "no first audio in 2.5 s: Kokoro speaks" "$out" "kokoro [0-9.]## - inworld: no first byte in 2.5 s"
speak inworld $SLOW $DOWN short
check "Kokoro down too: say speaks" "$out" "say - - inworld: curl exit 7,*; kokoro server not running,*"
check "say spoke it" "$said" "$TEXT"
HOME=$T/noinworld VA_INWORLD_URL=$IW/ok speak inworld $SLOW $OK_K short
check "no Inworld key: Kokoro, with the reason" "$out" "kokoro [0-9.]## - no Inworld key"
check "ElevenLabs was still never called" "$(hits)" $before

print "Sienna by name: a button's VA_SPEAK_VOICE, whatever engine is set"
nocache
VA_SPEAK_VOICE=Sienna VA_INWORLD_URL=$IW/ok speak say $SLOW $OK_K short
check "say set, Sienna asked for: Inworld speaks" "$out / $played" "inworld [0-9.]## 15 - / inworld audio"
nocache
VA_SPEAK_VOICE=Sienna VA_INWORLD_URL=$IW/ok speak eleven $SLOW $OK_K short
check "eleven set: Inworld, with no ElevenLabs call" "$out $(hits)" "inworld [0-9.]## 15 - $before"

print "an intro (a landing's tab name): said first, as short speech, and only the summary is saved"
rm -rf $T/played $T/said $R
print -r -- "VA_VOICE_DEFAULT=say" > $M/config.local.sh
: > $T/waiting
out=$(/bin/zsh $M/bin/va-speak summary $TEXT supa-t1 --intro "Voice work." --waiting $T/waiting)
check "the caller's line" "$out" "say - - -"
check "say spoke the intro" "$(<$T/said)" "Voice work."
check "the summary's file played, without the intro" "$(<$T/played)" "$TEXT"
check "saved for a replay without the intro" "$(jq -r .text $R/tmp/supa-t1/last.json) $(<$R/tmp/supa-t1/last.aiff)" "$TEXT $TEXT"
check "the waiting summary is gone" "$([[ -e $T/waiting ]] && print there)" ""
check "the summary after it keeps the route's lead" "$(tail -1 $R/speak.log | jq -r '"\(.kind) \(.lead_ms > 0)"')" "summary true"

print "VA_SPEAK_VOICE (a prompt a button sent): that ElevenLabs voice for the one run, whatever engine is set"
speak say $OK_E $OK_K short
check "without it, say speaks" "$said" "$TEXT"
VA_SPEAK_VOICE=$V2 speak say $OK_E $OK_K short
check "with it, ElevenLabs' audio played" "$played" "eleven audio"
check "say never ran" "$said" ""
# The voice in the request: a curl that only records its URL and gives no audio, so say speaks.
mkdir -p $T/nocurl
stub $T/nocurl/curl 'print -r -- "${@[-1]}" >> '$T'/urls; exit 7'
PATH=$T/nocurl:$PATH VA_SPEAK_VOICE=$V2 speak say "" $DOWN short
check "the request names $V2's voice" "$(head -1 $T/urls)" "https://api.elevenlabs.io/*/$V2_ID/stream*"
check "an unknown name changes nothing" "$(VA_SPEAK_VOICE=Nobody speak say $OK_E $OK_K short; print -r -- $said)" "$TEXT"

print "audio tags: ElevenLabs gets them, Inworld gets them converted, Kokoro and say get the text without them"
# A curl that records each request's text and gives no audio, so every engine is tried in turn.
mkdir -p $T/bodycurl
stub $T/bodycurl/curl 'while (( $# )); do [[ $1 == --data-binary ]] && { jq -r .text ${2#@} >> '$T'/bodies; break }; shift; done; exit 7'
TEXT="[laughs] The tests pass.  Well [whispers] shall I push it? [sighs]"
PLAIN="The tests pass. Well shall I push it?"
rm -f $T/bodies
PATH=$T/bodycurl:$PATH speak eleven "" $DOWN short
check "ElevenLabs' request has the tags" "$(sed -n 1p $T/bodies)" "${(b)TEXT}"   # (b): brackets literal
CONVERTED="[laugh] The tests pass.  Well [whispers] shall I push it? [reset] [sigh]"
check "Inworld's request has them converted" "$(sed -n 2p $T/bodies)" "${(b)CONVERTED}"
check "Kokoro's request has none" "$(sed -n 3p $T/bodies)" "$PLAIN"
check "say spoke it without them" "$said" "$PLAIN"
speak say $OK_E $OK_K summary
check "a summary in say's file has none" "$played" "$PLAIN"
check "the saved text keeps them" "$(jq -r .text $R/tmp/supa-t1/last.json)" "${(b)TEXT}"
TEXT="The tests pass."

print
print "$pass passed, $fail failed"
(( fail == 0 ))
