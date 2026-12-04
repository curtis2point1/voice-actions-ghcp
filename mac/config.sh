# Paths for the Mac voice scripts. Every script and hook sources this file.
setopt extendedglob   # the scripts trim text with [[:space:]]#
VA_REPO=${${(%):-%x}:A:h:h}   # this file's own checkout, so the repo can live anywhere
VA_MAC=$VA_REPO/mac
# The spoken-reply guidance the phone shares (specs/archive/shared-speech-guidance.md): every summary and
# rewrite call reads it after its own prompt (hooks/stop.sh).
VA_SPEECH=$VA_REPO/shared/prompts/speech.md
# The plain-speech guidance for Kokoro and say (specs/archive/kokoro-speech.md): no audio tags, prosody from
# punctuation. The Stop hook appends it last when the summary engine isn't eleven.
VA_SPEECH_PLAIN=$VA_MAC/prompts/speech-plain.md
: ${VA_RUN:=$VA_MAC/run}      # one already in the environment wins, for tests
VA_WHISPER_MODEL=$HOME/models/whisper/ggml-large-v3-turbo-q8_0.bin
# The agent in the Supacode tabs: claude (Claude Code) or copilot (GitHub Copilot CLI), one per
# machine. The hooks, va-new, the summary call and the listener follow it. Set copilot in
# config.local.sh (see config.local.sh.example).
VA_AGENT=claude
# The coordinator launcher Y's new tab types (bin/va-new), with either agent: a command or an alias on
# a tab's interactive shell. coo means "this Mac's coordinator": with claude, claude-config's
# ~/.claude/bin/coo (Claude Code); with copilot, Curtis's alias for the Copilot coordinator, which this
# Mac's ~/.zshrc.local defines only while config.local.sh says VA_AGENT=copilot
# (specs/archive/mac-agent-switch.md, decision 6). Set another in config.local.sh only for a launcher of
# another name; bin/va-check checks it runs this agent.
VA_COORDINATOR=coo
# The model every installed Copilot agent names (agents/*.agent.md's model: line), set in
# config.local.sh only on a Mac whose Copilot plan lacks the tree's models (this Mac set
# gpt-6.1-terra until 2026-11-20). bin/va-agent-home copilot --model <id> writes it, and
# bin/va-check expects it. Empty: the tree's own models.
VA_COPILOT_MODEL=
# 1 on a Mac whose clone only pulls, which bin/va-update then updates (specs/archive/mac-updates.md):
# config.local.sh.example sets it, so a Mac installed from the example has it. Empty, as on the Mac
# where fixes are made and pushed, va-update refuses to apply or roll back anything.
VA_PULL_ONLY=
# With copilot, where the one-question rule and the vocabulary line go (hooks/prompt.sh): prompt
# appends them to each voice prompt (userPromptTransformed); session gives them once, as the
# session's context, when a voice tab's session starts (sessionStart), for when Copilot ignores the first.
VA_COPILOT_CONTEXT=prompt
# The spoken summary's model. Haiku dropped answers and invented questions (2026-11-11). Sonnet at
# medium until 2026-11-13; Opus at low since (Curtis: the quality matters more than the wait). In a
# blind comparison of 28 summaries each, with the prompt in the summary call, Opus at low was at
# least as complete and accurate as Sonnet at medium and followed what the prompt asked for more
# closely (one sentence when asked for one, more when asked for detail), in 5.0 s to Sonnet's 6.7 s
# and at the same cost; it went over the 120 words a detailed summary then had more often (that
# limit has gone since). Opus at medium and Fable at low were slower and no better (README, "Measured").
VA_SUMMARY_MODEL=opus
VA_SUMMARY_EFFORT=low
# The Start router (specs/start-router.md): a Start take that misses the exact phrases goes to one
# model call that picks one listener action. In Claude mode it is Opus 5.5 through Anthropic direct
# (the tab names, the repo names and the words go to api.anthropic.com), in Copilot mode a stripped
# `copilot -p` on this Mac's VA_SUMMARY_MODEL (no Anthropic call). The listener reads these at its
# start (bin/va-listen), so a change takes a restart, not a build. Written with := so config.local.sh
# can set them and, where it doesn't, the environment wins for a one-off run (va-listen --route).
# VA_ROUTER_SPEED: fast (Opus 5.5's fast mode, a median of 0.78 s against 1.72 s at standard speed in
# the probe, about 1 cent a call; one standard-speed retry on a 429 or another error) or standard (no
# speed sent, no retry). Claude mode only.
: ${VA_ROUTER_SPEED:=fast}
# VA_ROUTER_TIMEOUT_S: the whole wait, the fast call and any retry together (Curtis, 2026-11-17: after
# a Start take he waits for the action, so time to get through a poor network beats a quick failure;
# the probe's slowest call was 1.58 s fast, 6.79 s in Copilot mode). Then "Couldn't route: <words>."
: ${VA_ROUTER_TIMEOUT_S:=10}
# VA_ROUTER_MODEL is not set here, only in a config.local.sh: absent, the router uses the agent's
# default (claude-opus-5-5, or in Copilot mode VA_SUMMARY_MODEL, auto when that is empty); set, that
# model; set and empty (VA_ROUTER_MODEL=), routing is off and a miss says "Not a command" as before.
# Set here, it would remove the absent case and give Copilot mode claude-opus-5-5.
# Silence before everything va-speak says, by where the default output is now (bin/va-output, read at
# each speech): a Bluetooth headset still on its call link after a take, one on its music link, or
# anything else (the MacBook speakers, USB). On the call link: at 750 a reply right after a take
# ("No session.") faded in, dipped and came back on the Shokz (2026-11-11), so 1250; the Shokz leave
# the call link about 2.2 s after the mic closes, with 0.4 to 0.5 s of silence (2026-11-12). On the
# music link 500 stopped say's first word being cut off (2026-11-11). The speakers started the same
# after 3 s or 10 s of quiet (2026-11-12), so none at first; but in a day's use on the MacBook mic and
# speakers the first words were cut off (tab names, summaries, Select's and Start's replies; Curtis,
# 2026-11-12), so 400, a first try.
VA_LEAD_CALL_MS=1250
VA_LEAD_BLUETOOTH_MS=500
VA_LEAD_OTHER_MS=400
# The voice settings follow the agent (specs/archive/mac-agent-switch.md, decision 8): seven of them, below, have
# a form per agent, <NAME>_CLAUDE and <NAME>_COPILOT, so a Mac that switches agents keeps each mode's
# voice apart (here, Claude mode on ElevenLabs, Copilot mode on Kokoro). After
# config.local.sh is read, each plain name is set from three layers, the later winning: this file's
# default for the agent in use (the VA_DEF_CLAUDE_ and VA_DEF_COPILOT_ names below); a plain line
# (VA_VOICE_DEFAULT=say, in config.local.sh or the environment: a Mac that never switches, and the
# tests); the agent's own line (VA_VOICE_DEFAULT_COPILOT=kokoro). VA_PERSONA_VOICES is merged key by
# key, the others whole. Everything else reads the plain names. bin/va-engine, va-favorite and
# va-persona write only the agent in use's form (va_set_agent, below), so a change in one mode never
# touches the other's.
#
# VA_VOICE_DEFAULT: which engine speaks: eleven (ElevenLabs, streamed), inworld (Inworld TTS-2, streamed;
# specs/inworld-fallback.md step 13), kokoro (local, streamed from bin/va-tts-server) or say. bin/va-speak
# reads it on every run, so a change takes effect at the next speech, with no restart. bin/va-engine
# eleven|inworld|kokoro|say (or /ops-voice engine …) writes it and starts
# or stops the Kokoro server. A value of VA_VOICE_SUMMARY or VA_VOICE_SHORT already in the environment
# wins, so a test can try an engine for one command (VA_VOICE_SUMMARY=kokoro mac/bin/va-speak summary …).
VA_DEF_CLAUDE_VOICE_DEFAULT=eleven
VA_DEF_COPILOT_VOICE_DEFAULT=kokoro
# The ElevenLabs voices come from the catalog both products read, shared/voices.txt (its header has the
# kinds, the history and how to swap a voice; specs/voice-catalog.md), read here once, with no
# subprocess and no output: VA_ELEVEN_VOICES, the offered and kept names to their IDs; VA_ELEVEN_OFFERED,
# the offered names in Select's order, the first the default; VA_ELEVEN_REPLACED, a replaced name to the
# voice in its place and a retired one to the default. The Mac follows the phone's mapping by name
# (decision 6): a replaced or retired name in VA_ELEVEN_VOICE, VA_VOICE_FAVORITES or VA_PERSONA_VOICES,
# from any layer, is read as its new name once the layers are merged (below), and va-favorite and
# va-speak's VA_SPEAK_VOICE map theirs with va_eleven_name. The mapping is its own table, never more keys
# in VA_ELEVEN_VOICES, whose names are looked up by ID. A line whose name isn't letters or whose ID isn't
# letters and digits is skipped, since names are written unquoted into config.local.sh. An unreadable
# file leaves all three empty: bin/va-check says MISSING, and va-speak speaks through its fallbacks.
VA_VOICE_CATALOG=$VA_REPO/shared/voices.txt
typeset -gA VA_ELEVEN_VOICES=() VA_ELEVEN_REPLACED=()
typeset -ga VA_ELEVEN_OFFERED=()
if [[ -r $VA_VOICE_CATALOG ]]; then
  () {
    local line
    local -a f retired
    for line in "${(@f)$(<$VA_VOICE_CATALOG)}"; do
      f=(${=line})
      [[ $f[2] == [[:alpha:]]## && $f[3] == [[:alnum:]]## ]] || continue
      case $f[1] in
        offered) VA_ELEVEN_OFFERED+=($f[2]); VA_ELEVEN_VOICES[$f[2]]=$f[3] ;;
        kept) VA_ELEVEN_VOICES[$f[2]]=$f[3] ;;
        replaced) [[ $f[4] == [[:alpha:]]## ]] && VA_ELEVEN_REPLACED[$f[2]]=$f[4] ;;
        retired) retired+=($f[2]) ;;
      esac
    done
    (( $#VA_ELEVEN_OFFERED )) && for line in $retired; do VA_ELEVEN_REPLACED[$line]=$VA_ELEVEN_OFFERED[1]; done
  }
fi
# va_eleven_name <name>: print the name in its place for a replaced or retired ElevenLabs voice, or the
# name itself (bin/va-favorite, bin/va-speak).
va_eleven_name() { print -r -- ${VA_ELEVEN_REPLACED[${1:-.}]:-$1} }
# VA_ELEVEN_VOICE: the ElevenLabs voice, a name from the catalog or a voice ID; the name becomes its ID
# once resolved. Copilot mode uses it only if chosen.
VA_DEF_CLAUDE_ELEVEN_VOICE=$VA_ELEVEN_OFFERED[1]
VA_DEF_COPILOT_ELEVEN_VOICE=$VA_ELEVEN_OFFERED[1]
# VA_KOKORO_VOICE: the Kokoro voice, a name from this list or a Kokoro voice ID (af_heart chosen
# 2026-11-12; Bella in place of Michael, am_michael, since 2026-11-17, Curtis); the name becomes its ID
# once resolved. Every Kokoro voice comes with the model, so a name added here needs nothing else. No
# name may be in two of the three lists.
typeset -gA VA_KOKORO_VOICES=(Heart af_heart Bella af_bella)
VA_DEF_CLAUDE_KOKORO_VOICE=af_heart
VA_DEF_COPILOT_KOKORO_VOICE=Heart
# VA_INWORLD_VOICE: the Inworld voice (specs/inworld-fallback.md, decision 8), the inworld engine's and
# ElevenLabs' fallback's alike: a name from this list, the ones the pickers offer (step 13: Sienna alone,
# Curtis's pick by ear, 2026-11-18, 14:10; Deborah until then), or any Inworld voice ID. Inworld's IDs
# are the capitalized names, so the list maps each to itself.
typeset -gA VA_INWORLD_VOICES=(Sienna Sienna)
VA_DEF_CLAUDE_INWORLD_VOICE=Sienna
VA_DEF_COPILOT_INWORLD_VOICE=Sienna
# VA_VOICE_FAVORITES: the voices a Select double tap cycles through, in order, with bin/va-favorite:
# names from VA_ELEVEN_VOICES, VA_INWORLD_VOICES or VA_KOKORO_VOICES, say (the system voice) and kokoro
# (Kokoro in the Kokoro voice in use). Claude mode's are the phone's offered voices, in its order, from
# the catalog (Curtis, 2026-11-21, specs/chat-tune-ups.md D3; Lauren, say and kokoro until then);
# Copilot mode's use only local voices.
VA_DEF_CLAUDE_VOICE_FAVORITES=("${VA_ELEVEN_OFFERED[@]}")
VA_DEF_COPILOT_VOICE_FAVORITES=(Heart Bella say)
# VA_PERSONA: the spoken summary's persona: how it sounds, never what it says. standard is the summary
# prompt and the shared speech rules alone (prompts/summary.md, VA_SPEECH); any other name adds its file
# after them (va_persona_file, below). bin/va-persona or a Select tap writes it. Only standard ships
# (Curtis, 2026-11-17): any other persona is a machine's own, in personas/local/. The Mac's own
# personas: the Android app's are separate.
VA_DEF_CLAUDE_PERSONA=standard
VA_DEF_COPILOT_PERSONA=standard
# VA_PERSONA_VOICES: the voice each persona starts in: a name from VA_ELEVEN_VOICES, VA_INWORLD_VOICES
# or VA_KOKORO_VOICES, say or kokoro. bin/va-persona loads a persona's voice as it switches to it, and bin/va-favorite keeps a
# new voice as the current persona's, as a VA_PERSONA_VOICES_<AGENT>[<persona>]=<voice> line in
# config.local.sh. A persona with none keeps the voice in use, so a local persona's voice is a
# config.local.sh line. Claude's is Curtis's pick, 2026-11-14 (Siren until then); Copilot's is Bella
# since 2026-11-17 (Michael until then).
typeset -gA VA_DEF_CLAUDE_PERSONA_VOICES=(standard Jonathan)
typeset -gA VA_DEF_COPILOT_PERSONA_VOICES=(standard Bella)
# Declared empty, so config.local.sh's VA_PERSONA_VOICES[<persona>]= lines set keys of a table.
typeset -gA VA_PERSONA_VOICES VA_PERSONA_VOICES_CLAUDE VA_PERSONA_VOICES_COPILOT
# The context sizes, in tokens, that a voice tab's summary warns of once each, after the summary
# ("Context is past 250 thousand tokens."; hooks/stop.sh), on either agent: Copilot's size is its last
# usage record (specs/archive/copilot-voice-parity.md, decisions 3 and A). The same sizes for Copilot, which
# reaches them only with a large context and compaction off, as Curtis runs it (decision A).
VA_CONTEXT_WARN=(250000 450000)
# A coordinator's tab (a session coo started, hooks/common.sh's coordinator_tab). Claude Code: its
# claude process's second and third words are --append-system-prompt-file and a path ending in
# /$VA_COORDINATOR_PROMPT (specs/archive/quiet-coordinators.md). Copilot: its copilot process runs the
# agent VA_COPILOT_COORDINATOR_AGENT (--agent <name>, before any prompt flag;
# specs/archive/copilot-coordinator-context.md). The two marks serve both agents: past
# VA_COORDINATOR_NOTICE_AT tokens hooks/prompt.sh tells the agent once, past VA_COORDINATOR_HANDOFF_AT
# hooks/handoff.sh has it hand off, and its summaries say no "Context is past" line.
VA_COORDINATOR_PROMPT=ops-coordinator.md
VA_COPILOT_COORDINATOR_AGENT=ops-coordinator
# A talk tab (a session the talk launcher started, hooks/common.sh's talk_tab; specs/talk-mode.md,
# decision 4), found the same way: Claude Code's prompt file name, Copilot's agent. Its Stop hook
# speaks the reply itself, up to VA_TALK_SCREEN_MARK, with no summary or rewrite call.
VA_TALK_PROMPT=ops-talk.md
VA_COPILOT_TALK_AGENT=ops-talk
# The line, alone on its own, that starts a talk reply's part for the screen (decision 3): the
# talk prompt and ops-talk agent name it too. Only what comes before it is spoken.
VA_TALK_SCREEN_MARK='**On screen:**'
# va_talk_probe: what a tab's interactive shell finds as `talk`, from one `zsh -ic` whose last lines
# come after anything the startup files print, as bin/va-check reads Y's launcher: sets VA_TALK_KIND
# (alias, command, function, none), VA_TALK_ALIAS (an alias's text) and VA_TALK_PATH (a command's).
# va_talk_alias_ok, after it: the Copilot talk alias, copilot with --agent $VA_COPILOT_TALK_AGENT.
# Talk mode is optional (Curtis, 2026-11-18, 11:51; specs/talk-mode.md, decision 10): bin/va-check
# notes a launcher that isn't set up without counting it, and bin/va-new --talk opens no tab for one.
va_talk_probe() {
  local -a out
  out=("${(@f)$(zsh -ic 'print -r -- "${$(whence -w -- talk)##*: }"; print -r -- "${aliases[talk]-}"; print -r -- "$(whence -p -- talk)"; print end' </dev/null 2>/dev/null)}")
  [[ $#out -ge 4 && $out[-1] == end ]] || out=(none '' '' end)
  VA_TALK_KIND=${out[-4]:-none} VA_TALK_ALIAS=$out[-3] VA_TALK_PATH=$out[-2]
}
va_talk_alias_ok() {
  [[ $VA_TALK_KIND == alias && $VA_TALK_ALIAS == [[:space:]]#copilot[[:space:]]*--agent(=|[[:space:]]##)$VA_COPILOT_TALK_AGENT([[:space:]]*|) ]]
}
VA_COORDINATOR_NOTICE_AT=250000
VA_COORDINATOR_HANDOFF_AT=450000
# on: a summary ends with the reply Claude Code suggests in the input line ("I suggest: …"), looked
# for for up to 3 s after the turn (hooks/stop.sh), and R held accepts it. off: none of these, so no
# summary waits for one, and R held always types "Go with your recommendation." (Curtis, 2026-11-13).
# R reads it at the listener's start (bin/va-listen), so a change reaches R after a restart. Off
# since 2026-11-13 (Curtis); on from 2026-11-12.
VA_SPEAK_SUGGESTION=off
# Audio tags never spoken (hooks/stop.sh): a summary's tag is dropped when the text inside its
# brackets contains one of these, whatever its case, so purr catches [engine purr], [Purring] and any
# other variant. An exclude list, not an allowed one: the model invents new tags all the time, and
# the rest are kept. A machine's own list in config.local.sh replaces it.
VA_TAGS_EXCLUDED=(purr)
# A persona's memory of its exchanges with Curtis (hooks/stop.sh; AO-78, Curtis, 2026-11-24; both
# sides since specs/persona-remarks-split.md, 2026-11-25): each summary and rewrite call for a persona
# with a file gets that persona's last VA_PERSONA_LINES spoken lines, from every tab, each with
# Curtis's prompts of its turn, as "Earlier exchanges:", so it can keep each update fresh and let
# banter build. They are kept in run/persona-lines/<persona>.txt. 0 sends and keeps none; standard
# never has any. VA_PERSONA_PROMPT_CAP: the characters of Curtis's prompts kept with one line, so a
# long pasted brief can't crowd out the lines (a spoken take is usually well under it).
VA_PERSONA_LINES=10
VA_PERSONA_PROMPT_CAP=400
# Which engine transcribes the desk's takes (specs/archive/mac-streaming-stt.md): whisper (local whisper-cli
# after the release, the default here: local, on this Mac), scribe (ElevenLabs
# Scribe Realtime, streamed while the button is held, with the vocabulary.txt names as keyterms and
# Whisper as the fallback; it needs the ElevenLabs key) or scribe-batch (ElevenLabs Scribe v3 after the
# release, with the phone's sound tags, pause marks and part markers, the names as keyterms, and Whisper
# as the fallback, specs/scribe-stt.md step 6; the ElevenLabs key too, and the hooks then give the agent
# the tags line, hooks/context.sh). Set it in config.local.sh; the listener
# reads it at its start (bin/va-listen), so a change takes a restart. Written with := so config.local.sh
# can set it and, where it doesn't, the environment wins for a one-off run (va-listen --transcribe).
: ${VA_STT_ENGINE:=whisper}
# Scribe's model (Q2 of the spec: v3 Live; scribe_v2_realtime is the API's default).
: ${VA_SCRIBE_MODEL:=scribe_v3_live}
# The Copilot stall watchdog (bin/va-watchdog, specs/archive/copilot-stall-watchdog.md, decision 8): a model
# call with no reply for VA_WATCHDOG_STALL_S seconds is warned once, looked at every
# VA_WATCHDOG_POLL_S. A Mac raises its own in config.local.sh only if false warnings show up; the
# watchdog reads them at its start (bin/va-start passes them). Written with := so config.local.sh can
# set them and, where it doesn't, the environment wins (tests). Its recovery
# (specs/archive/copilot-stall-recovery.md): a main-agent call outstanding VA_WATCHDOG_RECOVER_S seconds whose
# screen byte counter hasn't moved for VA_WATCHDOG_FROZEN_S is interrupted and continued.
: ${VA_WATCHDOG_STALL_S:=60} ${VA_WATCHDOG_POLL_S:=5} ${VA_WATCHDOG_RECOVER_S:=120} ${VA_WATCHDOG_FROZEN_S:=60}
# A's mode (specs/multi-segment-prompts.md, decision 31): parts (every A hold a kept part, a tap sends
# them as one prompt) or hold-to-send (the original push to talk: each hold sent at its release).
# Switched by bin/va-a-mode, which writes config.local.sh's line; the listener reads that line itself
# at each A press (VoiceCore's aModeSetting), so a switch needs no restart, and the environment
# doesn't set it: a plain assignment here, so config.local.sh alone overrides it.
VA_A_MODE=parts
# The agents this Mac installs (specs/agent-names-and-home.md, decision 26): claude, copilot or both,
# chosen at setup (mac/ONBOARDING.md, the ops-voice skill's setup) and recorded in config.local.sh as
# VA_INSTALL_AGENTS=(copilot), (claude) or (claude copilot): a target Mac normally gets one, Curtis's
# own Mac both, for testing. bin/va-agent-home copilot installs only when copilot is among them, and
# bin/va-check checks only their installs and the ops-voice links, noting the others. Not set here: a
# Mac with no line has made no choice yet, and both scripts act as before the choice existed
# (va-check: the agent in use, and the other when its command is on the PATH), va-check saying how
# to record it.
# This machine's own settings, not in git: they override everything above (VA_AGENT, VA_SUMMARY_MODEL,
# the voice settings' plain and per-agent lines, ...), so they come before the engine lines.
if [[ -r $VA_MAC/config.local.sh ]]; then source $VA_MAC/config.local.sh; fi
# The voice settings' three layers (above): the agent's default, a plain line, the agent's own line.
va_agent_form=CLAUDE
[[ $VA_AGENT == copilot ]] && va_agent_form=COPILOT
() {
  local n own=_$va_agent_form def=VA_DEF_${va_agent_form}_
  for n in VOICE_DEFAULT ELEVEN_VOICE KOKORO_VOICE INWORLD_VOICE PERSONA; do
    if (( ${+parameters[VA_$n$own]} )); then typeset -g "VA_$n=${(P)${:-VA_$n$own}}"
    elif (( ! ${+parameters[VA_$n]} )); then typeset -g "VA_$n=${(P)${:-$def$n}}"
    fi
  done
  if (( ${+parameters[VA_VOICE_FAVORITES$own]} )); then set -A VA_VOICE_FAVORITES "${(@P)${:-VA_VOICE_FAVORITES$own}}"
  elif (( ! ${+parameters[VA_VOICE_FAVORITES]} )); then set -A VA_VOICE_FAVORITES "${(@P)${:-${def}VOICE_FAVORITES}}"
  fi
  local -A merged=("${(@kvP)${:-${def}PERSONA_VOICES}}")
  merged+=("${(@kv)VA_PERSONA_VOICES}")
  merged+=("${(@kvP)${:-VA_PERSONA_VOICES$own}}")
  VA_PERSONA_VOICES=("${(@kv)merged}")
  # A replaced or retired ElevenLabs name read as its new name (above, VA_ELEVEN_REPLACED), inline as
  # va_eleven_name does, with no subprocess; the favorites keep one of each, so Select's cycle can't
  # stick on a name that is there twice.
  (( $#VA_ELEVEN_REPLACED )) || return 0
  VA_ELEVEN_VOICE=${VA_ELEVEN_REPLACED[${VA_ELEVEN_VOICE:-.}]:-$VA_ELEVEN_VOICE}
  local -a favorites
  for n in $VA_VOICE_FAVORITES; do favorites+=(${VA_ELEVEN_REPLACED[$n]:-$n}); done
  set -A VA_VOICE_FAVORITES ${(u)favorites}
  for n in ${(k)VA_PERSONA_VOICES}; do
    VA_PERSONA_VOICES[$n]=${VA_ELEVEN_REPLACED[${VA_PERSONA_VOICES[$n]:-.}]:-$VA_PERSONA_VOICES[$n]}
  done
}
# va_set_local <name> <value>: set NAME=value in config.local.sh (va-engine, va-persona), replacing
# its line, or adding one at the end. The file is written whole and moved into place, so a script
# sourcing it never reads half of it. The value is written as it is, so callers pass plain words.
# Fails (and leaves the file as it was) when it can't write.
va_set_local() {
  local file=$VA_MAC/config.local.sh line found=
  local -a out
  if [[ -r $file ]]; then
    for line in "${(@f)$(<$file)}"; do
      if [[ $line == $1=* ]]; then out+=("$1=$2"); found=1; else out+=("$line"); fi
    done
  fi
  [[ -n $found ]] || out+=("$1=$2")
  if print -rl -- "${out[@]}" > $file.$$.tmp && mv -f $file.$$.tmp $file; then return 0; fi
  rm -f -- $file.$$.tmp
  return 1
}
# va_set_agent <name>[<key>] <value>: va_set_local for the agent in use's form of a voice setting
# (above): va_set_agent VA_VOICE_DEFAULT kokoro writes VA_VOICE_DEFAULT_COPILOT=kokoro in Copilot mode,
# and va_set_agent 'VA_PERSONA_VOICES[standard]' Heart writes VA_PERSONA_VOICES_COPILOT[standard]=Heart.
va_set_agent() {
  local base=${1%%\[*}
  va_set_local "${base}_$va_agent_form${1#$base}" $2
}
# va_eleven_key: succeeds when the keys file has an ElevenLabs key, as va-check tests it, printing
# nothing. va-persona: on a Mac without one, an ElevenLabs voice loads Kokoro instead.
va_eleven_key() { grep -q '^ELEVENLABS_API_KEY=.' ~/.config/voice-actions/env 2>/dev/null }
# va_inworld_key: the same for the Inworld key. va-persona: without one, an Inworld voice loads Kokoro.
va_inworld_key() { grep -q '^INWORLD_API_KEY=.' ~/.config/voice-actions/env 2>/dev/null }
# va_persona_file <name>: print the persona's file (va-persona, the Stop hook): personas/local/<name>.md,
# this machine's own and not in git, before personas/<name>.md, the ones in the repo. Fails, printing
# nothing, when neither is readable.
va_persona_file() {
  local f
  for f in $VA_MAC/personas/local/$1.md $VA_MAC/personas/$1.md; do
    if [[ -r $f ]]; then print -r -- $f; return 0; fi
  done
  return 1
}
# va_persona_name: print the persona's name (the Stop and prompt hooks), which is the name of the
# ElevenLabs voice the summaries use (specs/archive/mac-persona-remarks.md: no names table, so it follows a
# voice change), or with the inworld engine the Inworld voice's (Sienna; specs/inworld-fallback.md
# step 13). Prints nothing for standard, for the kokoro and say engines, and for a voice ID
# with no name in its list. Call it after this file is read: VA_ELEVEN_VOICE is an ID by then.
va_persona_name() {
  [[ $VA_PERSONA != standard && $VA_VOICE_SUMMARY == (eleven|inworld) ]] || return 0
  local name=${(k)VA_ELEVEN_VOICES[(r)$VA_ELEVEN_VOICE]}
  [[ $VA_VOICE_SUMMARY == inworld ]] && name=${(k)VA_INWORLD_VOICES[(r)$VA_INWORLD_VOICE]}
  [[ -n $name ]] && print -r -- $name
  return 0
}
: ${VA_VOICE_SUMMARY:=$VA_VOICE_DEFAULT}   # the Stop hook's turn summaries
: ${VA_VOICE_SHORT:=$VA_VOICE_DEFAULT}     # permission requests and the listener's replies ("Didn't catch that.")
if (( ${+VA_ELEVEN_VOICES[$VA_ELEVEN_VOICE]} )); then VA_ELEVEN_VOICE=$VA_ELEVEN_VOICES[$VA_ELEVEN_VOICE]; fi
if (( ${+VA_KOKORO_VOICES[$VA_KOKORO_VOICE]} )); then VA_KOKORO_VOICE=$VA_KOKORO_VOICES[$VA_KOKORO_VOICE]; fi
if (( ${+VA_INWORLD_VOICES[$VA_INWORLD_VOICE]} )); then VA_INWORLD_VOICE=$VA_INWORLD_VOICES[$VA_INWORLD_VOICE]; fi
VA_ELEVEN_MODEL=eleven_v4_turbo        # half the credits of eleven_v4 and quicker to start
# Seconds va-speak waits for ElevenLabs' first byte before Kokoro says it instead (AO-31). 5, as the
# stall limit waited before it (Curtis, 2026-11-18, 10:59: 2.5 for an hour, then back to 5, since a slow
# ElevenLabs start only delays speech, it doesn't clip it, and he prefers waiting to switching voice;
# the trouble window, VA_ELEVEN_TROUBLE_S, keeps the wait to one item). A stream that has started still runs on
# through pauses under 5 s. Written with := so config.local.sh can set it and, where it doesn't, the
# environment wins (tests).
: ${VA_ELEVEN_FIRST_BYTE_S:=5}
# The ElevenLabs trouble window (AO-33; Curtis, 2026-11-18): seconds after an ElevenLabs item gives no
# audio (an error, or no first byte in VA_ELEVEN_FIRST_BYTE_S) during which va-speak sends every
# ElevenLabs item straight to Inworld (Kokoro without its key; specs/inworld-fallback.md), so an
# outage costs each item no wait. The first item after it
# tries ElevenLabs again. 300, 5 minutes (Curtis, 2026-11-18, 11:06; 900 until then): switch to Kokoro
# only after a 5 s ElevenLabs miss, and stay there only a few minutes, so a recovered ElevenLabs comes
# back sooner. Set by config.local.sh, else the environment (tests), else 300.
: ${VA_ELEVEN_TROUBLE_S:=300}
# Inworld TTS-2, the fallback after ElevenLabs (specs/inworld-fallback.md): an eleven item that gives no
# audio, or one in the trouble window, goes to Inworld, then Kokoro, then say; and the inworld engine,
# chosen on purpose (step 13), Inworld, then Kokoro, then say. It needs INWORLD_API_KEY in the keys file;
# with none it is skipped, and the reason says so. The model (decision 6: TTS-2 for its quality, not
# Flash), with := so config.local.sh or one command's environment wins. Its voice is VA_INWORLD_VOICE,
# above, one of the voice settings that follow the agent.
: ${VA_INWORLD_MODEL:=inworld-tts-2}
# Seconds va-speak waits for Inworld's first audio before Kokoro says it instead (decision 4).
: ${VA_INWORLD_FIRST_BYTE_S:=2.5}
# VA_INWORLD_URL, for tests only, as VA_ELEVEN_URL is: the stream's URL in place of Inworld's.
# va_eleven_trouble: true while that window is open, with REPLY set to its end (epoch seconds), from
# run/eleven-trouble, which va-speak writes (rename into place) when an ElevenLabs item fails. va-speak
# skips ElevenLabs while it is open, and va-start and va-engine leave the Kokoro server running.
va_eleven_trouble() {
  zmodload zsh/datetime
  local end=
  [[ -r $VA_RUN/eleven-trouble ]] && read -r end < $VA_RUN/eleven-trouble
  [[ $end == <-> ]] && (( end > EPOCHSECONDS )) || return 1
  REPLY=$end
}
# The kokoro engine's server (tts/kokoro-server.py, run by bin/va-tts-server on 127.0.0.1) and its
# model (in ~/.cache/huggingface). The server loads the model at its start, so after a model change
# stop it (bin/va-tts-server stop) before the next Kokoro speech, or va-speak's short-speech cache
# saves the old model's audio under the new model's key (AO-35).
VA_KOKORO_PORT=7423
VA_KOKORO_MODEL=mlx-community/Kokoro-82M-bf16
# The visual summary's server (visual/server.py, run by bin/va-visual-server on 127.0.0.1): the port
# its start asks for. A value already in the environment wins (the bridge has 8787).
: ${VA_VISUAL_PORT:=8788}
# The port `tailscale serve --https=<port>` proxies to the visual server, for the phone's browser
# (specs/mac-visual-mobile.md): the server also answers this Mac's tailnet name with it. Empty
# leaves the server on 127.0.0.1 and localhost alone (no colon: an empty value in the environment stays).
: ${VA_VISUAL_TAILNET_PORT=8443}
# The visual server's second listener, on 127.0.0.1, for that `tailscale serve` entry alone
# (`tailscale serve --bg --https=8443 http://127.0.0.1:8789`); the desk's VA_VISUAL_PORT never
# answers the tailnet. Empty: no second listener.
: ${VA_VISUAL_TAILNET_LISTEN=8789}
# The iPad chat (specs/ipad-chat.md D5; `va-chat --serve`): the port `tailscale serve --https=<port>`
# gives the iPad's browser, which the server's guard needs in every request's Host, and the server's
# listener on 127.0.0.1, which only that entry proxies to (`tailscale serve --bg --https=8444
# http://127.0.0.1:8790`). A value already in the environment wins, as a scratch run's port does.
: ${VA_IPAD_CHAT_PORT=8444}
: ${VA_IPAD_CHAT_LISTEN=8790}
# Told to Claude on every voice prompt (hooks/prompt.sh) and when it tries a multiple-choice dialog
# (hooks/pretool.sh): several questions in one reply are hard to follow and answer by ear.
VA_ONE_QUESTION="The user is on voice: they can't see dialogs and hear only a short spoken summary of each reply. Ask at most one question per reply, in plain text, with its options and your recommendation, and say how many questions are left. Ask the others one at a time in later replies, after each answer; a reply that asks about the current question gets an answer before you move on."
# In a talk tab (specs/talk-mode.md, step 4) the reply itself is spoken, so the rule drops the
# claim that the user hears only a short summary; the rest stays.
VA_ONE_QUESTION_TALK=${VA_ONE_QUESTION/ and hear only a short spoken summary of each reply/}
# The tone when a tab in the background finishes and its summary waits for the D-pad.
VA_WAITING_SOUND=/System/Library/Sounds/Glass.aiff
# The soft tone when L has nothing waiting outside the tab in front: a short downward run, for
# "nowhere to go" (Curtis, 2026-11-13; until then Purr.aiff).
VA_EMPTY_SOUND=/System/Library/Sounds/Bottle.aiff
# The sent tone: a tap that sends A's kept parts in parts mode, a rising two-note chirp, the release
# tone then the tick 120 ms later (specs/multi-segment-prompts.md, decision 32, Curtis, 2026-11-18,
# 00:54). Hold-to-send's release tone stays sounds/done.wav.
VA_SENT_SOUND=$VA_MAC/sounds/sent.wav
# The controller lock's tones (specs/controller-lock.md, D9), played on the Mac only: the lock at
# Select and Start held 1 s (880 then 587 Hz), the unlock (the same rising) and a press ignored while
# locked (two short 220 Hz notes, at most one per 2 s). Their ffmpeg lines are in README.md.
VA_LOCK_SOUND=$VA_MAC/sounds/lock.wav
VA_UNLOCK_SOUND=$VA_MAC/sounds/unlock.wav
VA_LOCKED_SOUND=$VA_MAC/sounds/locked.wav
# The voice switch (bin/va-voice on|off): while this file exists, every Supacode tab is a voice tab,
# typed or spoken, as if it had a voice mark.
VA_VOICE_ON=$VA_RUN/voice-on
mkdir -p $VA_RUN/voice
