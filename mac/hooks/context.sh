# Sourced by prompt.sh and session-start.sh: the context a voice session gets, the one-question rule,
# the vocabulary line and, with Scribe v3 batch, the tags line, and with a persona the note that leaves
# Curtis's remarks to it.

# The names speech-to-text mishears (vocabulary.txt, read each time), as one line for Claude:
# "…: Claude (heard as Cloud, Clod), Supacode. …". Nothing when the file has no names.
# A name given twice keeps its first spelling and gets every entry's mishearings, as on Android.
vocabulary_line() {
  local line entry name h key
  local -a order names ns hs
  local -A spell heard
  [[ -r $VA_MAC/vocabulary.txt ]] || return 0
  for line in ${(f)"$(<$VA_MAC/vocabulary.txt)"}; do
    [[ $line == [[:space:]]#\#* ]] && continue
    for entry in ${(s:;:)line}; do
      hs=()
      if [[ $entry == *:* ]]; then ns=("${entry%%:*}"); hs=(${(s:,:)entry#*:}); else ns=(${(s:,:)entry}); fi
      for name in $ns; do
        name=${${name##[[:space:]]#}%%[[:space:]]#}
        [[ -n $name ]] || continue
        key=${(L)name}
        (( ${+spell[$key]} )) || { spell[$key]=$name; heard[$key]=; order+=$key }
        for h in $hs; do
          h=${${h##[[:space:]]#}%%[[:space:]]#}
          [[ -n $h ]] || continue
          (( ${${(@L)${(f)heard[$key]}}[(Ie)${(L)h}]} )) || heard[$key]+=$h$'\n'
        done
      done
    done
  done
  for key in $order; do hs=(${(f)heard[$key]}); names+=("$spell[$key]${hs:+ (heard as ${(j:, :)hs})}"); done
  (( $#names )) && print -rn -- "Speech-to-text can mishear these names in spoken prompts: ${(j:, :)names}. Read a close match as the name when the context fits."
}
# The line on the sound tags and marks in a spoken prompt (specs/scribe-stt.md D5, D17 and D22): only
# with VA_STT_ENGINE=scribe-batch, the one engine that writes them (the listener's ScribeBatch.swift), so
# with Whisper, Copilot mode's default engine, the context is as it was. The phone's chat prompt has the same
# line (android's prompts/harness.md), worded here for an agent that writes files and messages.
speech_tags_line() {
  [[ $VA_STT_ENGINE == scribe-batch ]] || return 0
  print -rn -- "In the user's spoken prompts, sounds such as (laughter) or (sigh), and the marks [short pause], [long pause] and [next part], come from how they spoke, not from their words: react to a laugh or a sigh naturally, read a pause as thinking or searching for words, and don't comment on the tags themselves or copy them into anything you write, such as files, code, commits or messages."
}
# The context for a voice prompt: the one-question rule (common.sh's one_question_rule: in a talk tab
# without the short-summary claim), then the vocabulary line, then the tags line.
voice_context() {
  local vocabulary=$(vocabulary_line) tags=$(speech_tags_line)
  print -rn -- "$(one_question_rule)${vocabulary:+ $vocabulary}${tags:+ $tags}"
}
# fold_note: in a coordinator's or a talk tab, the tab's newest waiting reply that isn't playing, as a
# note telling the agent it wasn't heard in full and to carry forward what still matters in this
# reply's spoken text (specs/reply-folding.md, decision 3). There the agent writes what is spoken, so
# the fold happens here; a plain tab's happens in stop.sh's summary call, and gets nothing here. The
# waiting file stays: the new Stop replaces it, as before, and one heard meanwhile loses nothing.
# Sets FOLD_NOTE to the note, starting with a space to follow persona_note, and FOLD to the characters
# folded, for the log; both empty when there is nothing to fold. Not run in $(…), so both stay set.
FOLD_NOTE= FOLD=
fold_note() {
  local f text
  f=($VA_RUN/waiting/$ZMX_SESSION/*.txt(Nn))
  (( $#f )) || return 0
  f=$f[-1]
  playing_now $f && return 0
  text=$(cat -- $f 2>/dev/null)
  text=${${text##[[:space:]]#}%%[[:space:]]#}
  [[ -n $text ]] || return 0
  text=${text[1,$VA_FOLD_CAP]}
  if talk_tab; then
    FOLD_NOTE=" The user didn't hear your last spoken reply in this tab in full before this prompt came. It said: \"$text\" In the spoken part of this reply, carry forward briefly whatever from it still matters, within that part's usual length, and leave out what this reply replaces."
  elif coordinator_tab; then
    FOLD_NOTE=" The user didn't hear your last spoken block in this tab in full before this prompt came. It said: \"$text\" In this reply's spoken block, carry forward briefly whatever from it still matters, within the block's usual length, and leave out what this reply replaces."
  else
    return 0
  fi
  FOLD=${#text}
}
# persona_note: with a persona that has a file, the persona answers Curtis's remarks (its summary or
# its rewrite of the spoken block sees his prompt), so the agent is told to leave them to it. Since
# 2026-11-25 (specs/persona-remarks-split.md, decision 1) that is everything in the take that isn't
# about the work, named or not, so the user can talk to the persona without naming it;
# prompts/summary-persona.md and rewrite.md name the same categories, so the two models draw the same
# line. Anything that changes
# what the agent should do stays the agent's, a personal remark with a work effect included, and so
# does a request or question about the work said to the voice: Curtis names voices in work requests
# ("switch to Siren"). When in doubt, the agent's. With a name (the ElevenLabs voice's,
# va_persona_name), a remark said to that name is hers too, one case of the rule
# (specs/archive/mac-persona-remarks.md). The first sentence is the tests' probe for the note. Standard, or a
# persona with no file: nothing. After voice_context, on both agents: Copilot's summary and rewrite
# see the turn's prompts too since 2026-11-16 (specs/archive/copilot-voice-parity.md, step 4). Starts with a
# space, to follow voice_context. A talk tab: nothing, since no persona speaks there
# (specs/talk-mode.md, decision 8).
persona_note() {
  [[ $VA_PERSONA != standard ]] && va_persona_file $VA_PERSONA > /dev/null || return 0
  talk_tab && return 0
  local name=$(va_persona_name)
  print -rn -- " The user's spoken updates come in a persona's voice, which answers the user's personal remarks itself. Everything in the user's prompt that isn't about the work is the voice's, not yours, whether or not the user names it: thanks, pleasantries and banter; what the user says about their own life, day or mood; remarks to the voice or questions about it. Leave all of that out of your reply and your spoken block, and don't act on it. Anything that changes what you should do is yours, including a personal remark with an effect on the work (being tired and wanting it short, having only ten minutes), and so is any request or question about the work, even when it names the voice or is addressed to it. When in doubt, it's yours: the voice may still react to it."
  [[ -n $name ]] && print -rn -- " The voice's name is $name: a remark the user says to $name is the voice's too."
  return 0
}
