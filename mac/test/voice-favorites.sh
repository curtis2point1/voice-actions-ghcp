#!/bin/zsh -f
# voice-favorites.sh: bin/va-favorite, the Select double tap's voice cycle, and the voice each persona
# keeps through it and bin/va-persona (the Select tap), on a copy of mac/ in a temporary folder with
# its own run/, config.local.sh and made-up personas, and a stand-in bin/va-tts-server that writes what
# it was asked to a file. The real config.local.sh, the live mac/run/ and the real Kokoro server are
# never touched. About 1 s. Prints each check; exits 1 if any failed.
emulate zsh
setopt extendedglob

mac=${0:A:h:h}
T=$(mktemp -d ${TMPDIR:-/tmp}/va-favorites.XXXXXX) || exit 1
T=${T:A}
trap 'rm -rf $T' EXIT
M=$T/repo/mac R=$T/repo/mac/run
mkdir -p $M
cp -R $mac/config.sh $mac/bin $M/
cp -R $mac:h/shared $M:h/   # the voice catalog config.sh reads (specs/voice-catalog.md)
# The ElevenLabs names come from the copy's catalog, never written here (specs/voice-catalog.md,
# decision 7): O, the offered voices in order (O[1] the default); Katie and Lauren, a replaced and a
# retired voice, whose lines are kept for good, with what each reads as (KATIE_NOW, LAUREN_NOW) and the
# IDs they resolve to.
names=("${(@f)$(/bin/zsh -fc "source $M/config.sh
  print -r -- \$#VA_ELEVEN_OFFERED; print -rl -- \$VA_ELEVEN_OFFERED
  k=\$(va_eleven_name Katie) l=\$(va_eleven_name Lauren); print -rl -- \$k \$l \$VA_ELEVEN_VOICES[\$k] \$VA_ELEVEN_VOICES[\$l]")}")
O=(${names[2,$(( names[1] + 1 ))]})
KATIE_NOW=$names[-4] LAUREN_NOW=$names[-3] KATIE_ID=$names[-2] LAUREN_ID=$names[-1]
(( $#O >= 5 )) && [[ $KATIE_NOW != Katie && $LAUREN_NOW == $O[1] && -n $KATIE_ID && -n $LAUREN_ID ]] ||
  { print "the copy's catalog gave no voices: $names"; exit 1 }
P=$O[3]   # the persona cases' starting voice: offered, and not the default
mkdir -p $M/personas/local
print -r -- "Plum." > $M/personas/plum.md
print -r -- "Gravel." > $M/personas/local/gravel.md   # a local persona: no voice in config.sh
print -r -- "#!/bin/zsh -f"$'\n'"print -r -- \"\$*\" >> $T/server; print stopped" > $M/bin/va-tts-server
chmod +x $M/bin/va-tts-server
# The persona cases below are written for these starting voices, whatever config.sh ships (Curtis's
# picks), so pin them in the copy.
cfg=("${(@f)$(<$M/config.sh)}")
print -rl -- "${(@)cfg/#typeset -gA VA_DEF_CLAUDE_PERSONA_VOICES=*/typeset -gA VA_DEF_CLAUDE_PERSONA_VOICES=(standard $P plum $P)}" > $M/config.sh
grep -q -x -F "typeset -gA VA_DEF_CLAUDE_PERSONA_VOICES=(standard $P plum $P)" $M/config.sh ||
  { print "couldn't pin the starting voices in the copy's config.sh"; exit 1 }
unset VA_RUN VA_VOICE_SUMMARY VA_VOICE_SHORT VA_VOICE_DEFAULT VA_ELEVEN_VOICE
# A made-up keys file with an ElevenLabs key (va_eleven_key), so the cases don't depend on this Mac's;
# the no-key cases at the end point HOME at a folder with none.
mkdir -p $T/home/.config/voice-actions $T/nokey
print -r -- 'ELEVENLABS_API_KEY=made-up' > $T/home/.config/voice-actions/env
export HOME=$T/home

# Nothing runs unless the copy's config points at the copy.
where=$(/bin/zsh -fc "source $M/config.sh; print -r -- \$VA_MAC \$VA_RUN")
[[ $where == "$M $R" ]] || { print "the copy's config points elsewhere: $where"; exit 1 }

pass=0 fail=0
check() {  # check <what> <value> <expected>
  if [[ $2 == $3 ]]; then print -r -- "  ok   $1"; (( pass += 1 ))
  else print -r -- "  FAIL $1: got '$2', expected '$3'"; (( fail += 1 )); fi
}
fav() { $M/bin/va-favorite "$@" 2>/dev/null }
cfg() { /bin/zsh -fc "source $M/config.sh; print -r -- $1" }
server() { [[ -r $T/server ]] && print -r -- ${(j: :)${(f)"$(<$T/server)"}}; rm -f $T/server }
local_line() { grep "^$1=" $M/config.local.sh 2>/dev/null }

print "defaults"
check "list" "$(fav list)" "${(F)O}"
check "current is the ElevenLabs voice's name" "$(fav current)" $O[1]

print "an ElevenLabs name"
fav $O[1] >/dev/null; check "exit" $? 0
check "VA_ELEVEN_VOICE written" "$(local_line VA_ELEVEN_VOICE_CLAUDE)" VA_ELEVEN_VOICE_CLAUDE=$O[1]
check "VA_VOICE_DEFAULT written" "$(local_line VA_VOICE_DEFAULT_CLAUDE)" VA_VOICE_DEFAULT_CLAUDE=eleven
check "the Kokoro server stopped" "$(server)" stop
check "current" "$(fav current)" $O[1]

print "say, then kokoro, then back"
fav say >/dev/null; check "say: exit" $? 0
check "say: engine" "$(local_line VA_VOICE_DEFAULT_CLAUDE)" VA_VOICE_DEFAULT_CLAUDE=say
check "say: the ElevenLabs voice kept" "$(local_line VA_ELEVEN_VOICE_CLAUDE)" VA_ELEVEN_VOICE_CLAUDE=$O[1]
check "say: current" "$(fav current)" say
fav kokoro >/dev/null; check "kokoro: exit" $? 0
check "kokoro: the server started" "$(server)" "stop start"
check "kokoro: current" "$(fav current)" kokoro
fav $O[4] >/dev/null
check "leaving kokoro stops the server" "$(server)" stop
check "$O[4]: current" "$(fav current)" $O[4]

print "names it won't take"
fav nobody >/dev/null; check "an unknown name exits 64" $? 64
fav '$(touch x)' >/dev/null; check "not a name exits 64" $? 64
check "config.local.sh unchanged" "$(local_line VA_ELEVEN_VOICE_CLAUDE)" VA_ELEVEN_VOICE_CLAUDE=$O[4]

print "this machine's favorites and voice ID"
print -r -- "VA_VOICE_FAVORITES=($O[2] kokoro)" >> $M/config.local.sh
check "list from config.local.sh" "$(fav list)" "$O[2]"$'\n'"kokoro"
print -r -- 'VA_ELEVEN_VOICE_CLAUDE=abc123' >> $M/config.local.sh
check "a voice ID with no name" "$(fav current)" abc123

# config.sh's reader against the file itself (specs/voice-catalog.md, step 3): the copy's
# shared/voices.txt read here with awk, field by field, and compared with the tables config.sh built,
# so a reader that dropped a kind, reordered the offered voices or paired a name with the wrong ID fails
# here, whatever the catalog holds.
print "the reader against the file"
F=$M:h/shared/voices.txt
file_offered=$(awk '$1 == "offered" { print $2 }' $F)
file_voices=$(awk '$1 == "offered" || $1 == "kept" { print $2, $3 }' $F | sort)
file_replaced=$(awk -v first=$O[1] '$1 == "replaced" { print $2, $4 } $1 == "retired" { print $2, first }' $F | sort)
check "VA_ELEVEN_OFFERED: the offered names, in the file's order" "$(cfg '${(F)VA_ELEVEN_OFFERED}')" "$file_offered"
check "VA_ELEVEN_VOICES: every offered and kept name with its ID" \
  "$(/bin/zsh -fc "source $M/config.sh; for k in \${(k)VA_ELEVEN_VOICES}; do print -r -- \$k \$VA_ELEVEN_VOICES[\$k]; done" | sort)" "$file_voices"
check "VA_ELEVEN_REPLACED: each replaced name to its voice, each retired one to the default" \
  "$(/bin/zsh -fc "source $M/config.sh; for k in \${(k)VA_ELEVEN_REPLACED}; do print -r -- \$k \$VA_ELEVEN_REPLACED[\$k]; done" | sort)" "$file_replaced"
check "the file has offered, kept, replaced and retired lines" \
  "$(awk '$1 ~ /^(offered|kept|replaced|retired)$/ { print $1 }' $F | sort -u | tr '\n' ' ')" "kept offered replaced retired "
# A kept voice (loads when named, never offered), the file's first, by a config.local.sh line.
kept=($(awk '$1 == "kept" { print $2, $3; exit }' $F))
rm -f $M/config.local.sh
print -r -- "VA_ELEVEN_VOICE_CLAUDE=$kept[1]" > $M/config.local.sh
check "a kept voice in config.local.sh: its ID" "$(cfg '$VA_ELEVEN_VOICE')" "$kept[2]"
check "and current names it" "$(fav current)" "$kept[1]"
check "a kept voice isn't a favorite" "$(fav list | grep -c -x -F -- "$kept[1]")" 0

# The Mac follows the phone's mapping by name (specs/voice-catalog.md, decision 6): a replaced name
# speaks the voice in its place, a retired one the default, from config.local.sh or va-favorite.
print "a replaced or retired name"
rm -f $M/config.local.sh $T/server
print -r -- 'VA_ELEVEN_VOICE_CLAUDE=Katie' > $M/config.local.sh
check "a replaced name in config.local.sh: the new voice's ID" "$(cfg '$VA_ELEVEN_VOICE')" $KATIE_ID
check "current names the new voice" "$(fav current)" $KATIE_NOW
print -r -- 'VA_ELEVEN_VOICE_CLAUDE=Lauren' > $M/config.local.sh
check "a retired name: the default's ID" "$(cfg '$VA_ELEVEN_VOICE')" $LAUREN_ID
print -rl -- "VA_VOICE_FAVORITES=(Katie $KATIE_NOW Lauren say)" 'VA_PERSONA_VOICES_CLAUDE[plum]=Katie' > $M/config.local.sh
check "favorites: each read as its new name, once" "$(fav list)" "$KATIE_NOW"$'\n'"$LAUREN_NOW"$'\n'"say"
check "a persona's replaced voice" "$(cfg '$VA_PERSONA_VOICES[plum]')" $KATIE_NOW
rm -f $M/config.local.sh
fav Katie >/dev/null; check "va-favorite Katie: exit" $? 0
check "va-favorite Katie writes the new name" "$(local_line VA_ELEVEN_VOICE_CLAUDE)" VA_ELEVEN_VOICE_CLAUDE=$KATIE_NOW
check "and keeps it as the persona's" "$(grep -F 'VA_PERSONA_VOICES_CLAUDE[standard]=' $M/config.local.sh)" "VA_PERSONA_VOICES_CLAUDE[standard]=$KATIE_NOW"
check "delivery.log names the new voice" "$(grep va-favorite $R/delivery.log | tail -1 | cut -d' ' -f2-)" "va-favorite $KATIE_NOW agent=claude"
fav Lauren >/dev/null
check "va-favorite Lauren writes the default" "$(local_line VA_ELEVEN_VOICE_CLAUDE)" VA_ELEVEN_VOICE_CLAUDE=$O[1]
server >/dev/null

# Each persona's voice (VA_PERSONA_VOICES: standard and plum start in $P in the copy, pinned above; gravel has
# none), from a fresh config.local.sh: the persona standard, the voice the first offered.
pers() { $M/bin/va-persona "$@" 2>/dev/null }
# Its key has brackets, which grep's regex would read as a class: match it as plain text.
voice_line() { grep -F -- "VA_PERSONA_VOICES_CLAUDE[$1]=" $M/config.local.sh 2>/dev/null }
count() { grep -c -F -- "$1" $M/config.local.sh 2>/dev/null }
rm -f $M/config.local.sh $T/server

print "a persona's starting voice"
check "personas" "$(pers list)" $'standard\nplum\ngravel'
pers plum >/dev/null; check "plum: exit" $? 0
check "plum: its starting voice loaded" "$(fav current)" $P
check "plum: loading it writes no VA_PERSONA_VOICES line" "$(count 'VA_PERSONA_VOICES_CLAUDE[')" 0
check "plum: the Kokoro server stopped, as for any ElevenLabs voice" "$(server)" stop
check "plum: delivery.log names the voice" "$(grep va-persona $R/delivery.log | tail -1 | cut -d' ' -f2-)" "va-persona plum voice=$P"

print "a voice change is kept for the current persona"
fav $O[2] >/dev/null; check "plum: $O[2], exit" $? 0
check "plum: kept" "$(voice_line plum)" "VA_PERSONA_VOICES_CLAUDE[plum]=$O[2]"
check "standard: nothing written" "$(voice_line standard)" ""
pers standard >/dev/null
check "standard: its voice loaded" "$(fav current)" $P
server >/dev/null; pers standard >/dev/null
check "standard again: its voice in use, nothing run" "$(server)" ""
pers plum >/dev/null
check "plum again: its kept voice back" "$(fav current)" $O[2]

print "a persona with no voice"
pers gravel >/dev/null; check "gravel: exit" $? 0
check "gravel: the voice in use kept" "$(fav current)" $O[2]
check "gravel: nothing written" "$(voice_line gravel)" ""
check "gravel: delivery.log" "$(grep va-persona $R/delivery.log | tail -1 | cut -d' ' -f2-)" "va-persona gravel voice=none"
server >/dev/null

print "a kokoro persona"
fav kokoro >/dev/null
check "gravel: kokoro kept" "$(voice_line gravel)" "VA_PERSONA_VOICES_CLAUDE[gravel]=kokoro"
check "gravel: the server started" "$(server)" start
pers standard >/dev/null
check "leaving it stops the server" "$(server)" stop
check "standard: current" "$(fav current)" $P
pers gravel >/dev/null
check "switching to it starts the server" "$(server)" start
check "gravel: current" "$(fav current)" kokoro

print "one line each after repeated switches"
for p in plum standard gravel plum standard gravel standard; do pers $p >/dev/null; done
fav $O[5] >/dev/null; pers plum >/dev/null; fav $O[-1] >/dev/null; pers standard >/dev/null
check "standard: current" "$(fav current)" $O[5]
check "VA_PERSONA" "$(count 'VA_PERSONA_CLAUDE=')" 1
check "VA_ELEVEN_VOICE" "$(count 'VA_ELEVEN_VOICE_CLAUDE=')" 1
check "VA_VOICE_DEFAULT" "$(count 'VA_VOICE_DEFAULT_CLAUDE=')" 1
check "standard's voice" "$(count 'VA_PERSONA_VOICES_CLAUDE[standard]=')" 1
check "plum's voice" "$(voice_line plum)" "VA_PERSONA_VOICES_CLAUDE[plum]=$O[-1]"
check "gravel's voice" "$(count 'VA_PERSONA_VOICES_CLAUDE[gravel]=')" 1
check "six lines in all" "$(wc -l < $M/config.local.sh | tr -d ' ')" 6

print "a voice that fails to load"
print -r -- 'VA_PERSONA_VOICES_CLAUDE[gravel]=nobody' >> $M/config.local.sh
pers gravel >/dev/null; check "gravel: the persona is still switched (exit 0)" $? 0
check "gravel: current persona" "$(pers current)" gravel
check "gravel: the voice in use kept" "$(fav current)" $O[5]
check "gravel: delivery.log" "$(grep va-persona $R/delivery.log | tail -1 | cut -d' ' -f2-)" "va-persona gravel voice=nobody failed"

# A Mac with no ElevenLabs key (the Copilot Mac on Kokoro): a persona's ElevenLabs voice loads Kokoro,
# the engine alone, keeping nothing, from a fresh config.local.sh (the voice the first offered, the engine eleven).
nokey() { HOME=$T/nokey $M/bin/va-persona "$@" 2>/dev/null }
rm -f $M/config.local.sh $T/server
print "no ElevenLabs key"
nokey plum >/dev/null; check "plum: exit" $? 0
check "plum: Kokoro in place of $P" "$(fav current)" kokoro
check "plum: the Kokoro server started" "$(server)" start
check "plum: nothing kept" "$(count 'VA_PERSONA_VOICES_CLAUDE[')" 0
check "plum: delivery.log" "$(grep va-persona $R/delivery.log | tail -1 | cut -d' ' -f2-)" "va-persona plum voice=$P as kokoro"
nokey standard >/dev/null
check "standard: already Kokoro, nothing run" "$(server)" ""
check "standard: current" "$(fav current)" kokoro
print -r -- 'VA_PERSONA_VOICES[gravel]=say' >> $M/config.local.sh
nokey gravel >/dev/null
check "gravel: say needs no key" "$(fav current)" say
nokey plum >/dev/null
check "with a key added, plum's voice is back" "$(pers plum >/dev/null; fav current)" $P

# The voice follows the agent (specs/archive/mac-agent-switch.md, decision 8): each mode's writes go to its own
# lines (<NAME>_CLAUDE, <NAME>_COPILOT), and config.sh resolves three layers. Copilot's defaults are
# config.sh's own (not pinned): kokoro, Heart, favorites (Heart Bella say), standard Bella.
# resolved <agent>: what the voice settings resolve to in that agent's mode, the file's VA_AGENT line
# swapped for the read and put back.
resolved() {
  cp $M/config.local.sh $T/held.local
  print -rl -- "VA_AGENT=$1" "${(@)${(@f)$(<$T/held.local)}:#VA_AGENT=*}" > $M/config.local.sh
  cfg '$VA_VOICE_DEFAULT $VA_ELEVEN_VOICE $VA_KOKORO_VOICE $VA_PERSONA "($VA_VOICE_FAVORITES)" ${(kv)VA_PERSONA_VOICES}'
  mv $T/held.local $M/config.local.sh
}
lines_of() { grep -c -- "$1" $M/config.local.sh 2>/dev/null }
rm -f $M/config.local.sh $T/server
print -r -- 'VA_AGENT=copilot' > $M/config.local.sh

print "Copilot mode's defaults"
check "list" "$(fav list)" $'Heart\nBella\nsay'
check "current: the Kokoro name" "$(fav current)" Heart
check "the engine" "$(cfg '$VA_VOICE_DEFAULT $VA_KOKORO_VOICE')" "kokoro af_heart"
check "va-engine status names the agent" "$($M/bin/va-engine status)" "copilot: summary kokoro, short kokoro, kokoro server stopped"
server >/dev/null

print "Copilot mode writes only its own lines"
claude_before=$(resolved claude)
fav Bella >/dev/null; check "Bella: exit" $? 0
check "Bella: VA_KOKORO_VOICE_COPILOT" "$(local_line VA_KOKORO_VOICE_COPILOT)" VA_KOKORO_VOICE_COPILOT=Bella
check "Bella: the engine" "$(local_line VA_VOICE_DEFAULT_COPILOT)" VA_VOICE_DEFAULT_COPILOT=kokoro
check "Bella: standard's voice already, no line" "$(lines_of 'VA_PERSONA_VOICES')" 0
check "Bella: resolved to its ID" "$(cfg '$VA_KOKORO_VOICE')" af_bella
check "Bella: the server started" "$(server)" start
check "Bella: current" "$(fav current)" Bella
fav $O[1] >/dev/null; check "an ElevenLabs name in Copilot mode: exit" $? 0
check "$O[1]: VA_ELEVEN_VOICE_COPILOT" "$(local_line VA_ELEVEN_VOICE_COPILOT)" VA_ELEVEN_VOICE_COPILOT=$O[1]
check "$O[1]: kept for standard" "$(grep -F 'VA_PERSONA_VOICES_COPILOT[standard]=' $M/config.local.sh)" "VA_PERSONA_VOICES_COPILOT[standard]=$O[1]"
fav kokoro >/dev/null
check "bare kokoro: the Kokoro voice kept" "$(local_line VA_KOKORO_VOICE_COPILOT)" VA_KOKORO_VOICE_COPILOT=Bella
check "bare kokoro: current, Bella in the favorites" "$(fav current)" Bella
fav say >/dev/null; check "say: current" "$(fav current)" say
pers plum >/dev/null; check "va-persona: VA_PERSONA_COPILOT" "$(local_line VA_PERSONA_COPILOT)" VA_PERSONA_COPILOT=plum
check "plum has no Copilot voice: say kept" "$(fav current)" say
fav Heart >/dev/null
check "Heart kept for plum" "$(grep -F 'VA_PERSONA_VOICES_COPILOT[plum]=' $M/config.local.sh)" "VA_PERSONA_VOICES_COPILOT[plum]=Heart"
check "no Claude line written" "$(lines_of '_CLAUDE')" 0
check "no plain line written" "$(grep -v -c '_COPILOT\|^VA_AGENT=' $M/config.local.sh)" 0
check "Claude mode resolves as before" "$(resolved claude)" "$claude_before"
server >/dev/null

print "Claude mode writes only its own lines"
copilot_lines=$(grep '_COPILOT' $M/config.local.sh)
copilot_before=$(resolved copilot)
print -rl -- 'VA_AGENT=claude' $copilot_lines > $M/config.local.sh
fav $O[2] >/dev/null; pers plum >/dev/null; fav kokoro >/dev/null; pers standard >/dev/null; fav say >/dev/null
check "the Copilot lines unchanged" "$(grep '_COPILOT' $M/config.local.sh)" "$copilot_lines"
check "Copilot mode resolves as before" "$(resolved copilot)" "$copilot_before"
check "Claude's own lines: its voice, engine, persona and two personas' voices" "$(grep -c '_CLAUDE' $M/config.local.sh)" 5
check "Claude: plum's voice" "$(grep -F 'VA_PERSONA_VOICES_CLAUDE[plum]=' $M/config.local.sh)" "VA_PERSONA_VOICES_CLAUDE[plum]=kokoro"
server >/dev/null

print "the three layers"
print -rl -- 'VA_AGENT=copilot' 'VA_VOICE_DEFAULT=say' > $M/config.local.sh
check "a plain line over the default" "$(cfg '$VA_VOICE_DEFAULT')" say
print -r -- 'VA_VOICE_DEFAULT_COPILOT=kokoro' >> $M/config.local.sh
check "the agent's line over a plain one" "$(cfg '$VA_VOICE_DEFAULT')" kokoro
check "the other agent's mode keeps the plain line" "$(resolved claude | cut -d' ' -f1)" say
print -rl -- "VA_PERSONA_VOICES[gravel]=$O[2]" "VA_PERSONA_VOICES[plum]=$O[1]" 'VA_PERSONA_VOICES_COPILOT[plum]=Heart' >> $M/config.local.sh
check "persona voices key by key" "$(cfg '$VA_PERSONA_VOICES[standard] $VA_PERSONA_VOICES[gravel] $VA_PERSONA_VOICES[plum]')" "Bella $O[2] Heart"
print -r -- "VA_PERSONA_VOICES[standard]=$O[2]" >> $M/config.local.sh
check "persona voices: a plain line over the default" "$(cfg '$VA_PERSONA_VOICES[standard]')" $O[2]
print -r -- "VA_VOICE_FAVORITES=($O[2] say)" >> $M/config.local.sh
check "favorites: a plain line, whole" "$(fav list)" "$O[2]"$'\n'"say"
print -r -- 'VA_VOICE_FAVORITES_COPILOT=(Bella say)' >> $M/config.local.sh
check "favorites: the agent's line, whole" "$(fav list)" $'Bella\nsay'

print "current with a Kokoro voice"
print -rl -- 'VA_AGENT=copilot' 'VA_VOICE_FAVORITES_COPILOT=(Bella say)' > $M/config.local.sh
check "Heart, not in the favorites: kokoro" "$(fav current)" kokoro
print -r -- 'VA_KOKORO_VOICE_COPILOT=Bella' >> $M/config.local.sh
check "Bella, in the favorites: its name" "$(fav current)" Bella
print -r -- 'VA_KOKORO_VOICE_COPILOT=af_bella' >> $M/config.local.sh
check "an ID with a name in the favorites: its name" "$(fav current)" Bella

print "Select taps in Copilot mode, with the key, stay on Kokoro voices"
rm -f $M/config.local.sh $T/server
print -rl -- 'VA_AGENT=copilot' 'VA_PERSONA_VOICES_COPILOT[plum]=Bella' 'VA_PERSONA_VOICES_COPILOT[gravel]=Heart' > $M/config.local.sh
engines=()
for step in 'pers plum' 'fav say' 'fav Heart' 'pers gravel' 'pers standard' 'fav Bella' 'pers plum' 'pers standard'; do
  ${=step} >/dev/null
  engines+=($(cfg '$VA_VOICE_DEFAULT'))
done
engines=(${(uo)engines})
check "never the eleven engine" "$engines" "kokoro say"
check "never an ElevenLabs voice" "$(lines_of 'VA_ELEVEN_VOICE')" 0
check "standard: Bella" "$(fav current)" Bella

print "the no-key guard leaves a Kokoro name alone"
print -rl -- 'VA_AGENT=copilot' 'VA_VOICE_DEFAULT_COPILOT=say' 'VA_PERSONA_VOICES_COPILOT[plum]=Bella' > $M/config.local.sh
nokey plum >/dev/null; check "plum: exit" $? 0
check "plum: Bella loaded" "$(fav current)" Bella
check "plum: delivery.log" "$(grep va-persona $R/delivery.log | tail -1 | cut -d' ' -f2-)" "va-persona plum voice=Bella"
print -r -- "VA_PERSONA_VOICES_COPILOT[gravel]=$O[1]" >> $M/config.local.sh
nokey gravel >/dev/null
check "an ElevenLabs name still loads Kokoro" "$(grep va-persona $R/delivery.log | tail -1 | cut -d' ' -f2-)" "va-persona gravel voice=$O[1] as kokoro"

# Sienna, the Inworld voice to choose (specs/inworld-fallback.md step 13), as Kokoro's names are.
print "an Inworld name: Sienna"
rm -f $M/config.local.sh $T/server
mkdir -p $T/inworld/.config/voice-actions
print -r -- 'INWORLD_API_KEY=made-up-inworld' > $T/inworld/.config/voice-actions/env
HOME=$T/inworld fav Sienna >/dev/null; check "exit" $? 0
check "VA_INWORLD_VOICE written" "$(local_line VA_INWORLD_VOICE_CLAUDE)" VA_INWORLD_VOICE_CLAUDE=Sienna
check "the engine: inworld" "$(local_line VA_VOICE_DEFAULT_CLAUDE)" VA_VOICE_DEFAULT_CLAUDE=inworld
check "the Kokoro server stopped, as for eleven" "$(server)" stop
check "current" "$(fav current)" Sienna
check "the resolved voice" "$(cfg '$VA_VOICE_DEFAULT $VA_INWORLD_VOICE')" "inworld Sienna"
check "kept as the persona's voice" "$(voice_line standard)" "VA_PERSONA_VOICES_CLAUDE[standard]=Sienna"
print -r -- "VA_VOICE_FAVORITES=($O[1] Sienna say)" >> $M/config.local.sh
check "in a favorites list, the next after $O[1]" "$(fav list | sed -n 2p)" Sienna
print -r -- 'VA_PERSONA_VOICES[gravel]=Sienna' >> $M/config.local.sh
$M/bin/va-engine say >/dev/null
HOME=$T/inworld pers gravel >/dev/null
check "a persona in Sienna, with the Inworld key: loaded" "$(fav current)" Sienna
$M/bin/va-engine say >/dev/null   # not va-favorite, which would keep say as gravel's voice
nokey gravel >/dev/null
check "with no Inworld key: Kokoro in its place" "$(grep va-persona $R/delivery.log | tail -1 | cut -d' ' -f2-)" "va-persona gravel voice=Sienna as kokoro"
check "the engine: kokoro" "$(fav current)" kokoro

print "$pass passed, $fail failed"
(( fail == 0 ))
