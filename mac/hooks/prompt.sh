#!/bin/zsh
# UserPromptSubmit: a prompt that matches the voice mark keeps the session voice-prompted; a typed one removes the mark,
# unless the voice switch is on: then the tab keeps (or gets) a mark, so it stays voice's.
# A voice prompt, or any prompt with the switch on, gets context: the one-question rule and the vocabulary line, then with a
# persona the note that leaves Curtis's remarks to it (persona_note), then in a coordinator's or talk
# tab the fold note with the tab's unheard waiting reply (fold_note, specs/reply-folding.md); a typed one nothing. In a coordinator's
# tab past 250 thousand tokens of context, voice's or not, every prompt's context also says so, once (below).
# Copilot (VA_AGENT=copilot): userPromptSubmitted keeps or removes the mark as above, with no output;
# userPromptTransformed, which comes next, gives the context by returning the prompt with it appended,
# and the coordinator's notice with it. handoff.sh's reason, which Copilot hands over as a prompt,
# keeps the mark and gets no notice; so does a peer message (another session's, or a child's answer).
coordinator_hook=1   # common.sh goes on in a tab that isn't voice's, for the notice alone
source ${0:A:h}/common.sh
source ${0:A:h}/context.sh
prompt=$(field .prompt)
prompt=${${prompt##[[:space:]]#}%%[[:space:]]#}
# Claude Code hands a pasted prompt (Start's "paste") over wrapped in <pasted_content id="…"> tags,
# with tabs as spaces (checked 2026-11-11), so both are compared without the tags or any whitespace.
bare() { local s=${1//[<](|\/)pasted_content id=\"[^\"]#\"[>]/}; print -rn -- ${s//[[:space:]]/} }
# persona_note (context.sh): with a persona, the note that leaves Curtis's remarks to it, read at
# each prompt, so a Select tap applies to the next one; on both agents (Copilot's since 2026-11-16,
# specs/archive/copilot-voice-parity.md, step 4).
one_question() {
  [[ $VA_AGENT == copilot ]] && return 0   # Copilot gets it on userPromptTransformed
  jq -nc --arg context "$(voice_context)$(persona_note)$FOLD_NOTE$notice" \
    '{hookSpecificOutput: {hookEventName: "UserPromptSubmit", additionalContext: $context}}'
  [[ -n $notice ]] && print $VA_COORDINATOR_NOTICE_AT > $told
  return 0
}
# A coordinator's tab past VA_COORDINATOR_NOTICE_AT tokens (specs/archive/quiet-coordinators.md, decisions 7
# and 13; Copilot's, specs/archive/copilot-coordinator-context.md, decision 9): its next prompt (Curtis's, a
# worker's message, an idle notice) tells the agent, once, after the voice context in a voice tab and
# alone in a tab that isn't voice's, and logs context_notice with the size. Not the Stop hook: its
# additionalContext would continue the conversation, a turn spent on nothing. The tab's
# run/tmp/<zmx session>/context-told holds the size told, and goes once the context is below it again
# (/clear, /compact), so it tells again. The coordinator check runs only past the size, so a typed
# tab's prompt pays only the transcript read. coordinator_notice <transcript> sets notice and nlog.
told=$VA_RUN/tmp/$ZMX_SESSION/context-told notice= nlog=()
coordinator_notice() {
  local size=$(context_size $1)
  [[ $size == <-> ]] || return 0
  if (( size < VA_COORDINATOR_NOTICE_AT )); then rm -f -- $told
  elif [[ ! -r $told || $(<$told) != $VA_COORDINATOR_NOTICE_AT ]] && coordinator_tab; then
    notice=" This session's context is past $(( VA_COORDINATOR_NOTICE_AT / 1000 )) thousand tokens. Say so once, in a few words, in the spoken block of your next reply that has one."
    nlog=(context_notice $size)
    mkdir -p ${told:h}
  fi
}
if [[ $VA_AGENT == copilot && $EVENT == userPromptTransformed ]]; then
  # The voice context: userPromptSubmitted has already removed the mark of a typed prompt, unless the
  # voice switch is on. With VA_COPILOT_CONTEXT=session, session-start.sh gives it instead.
  context= voice=
  if [[ -f $MARK && $(bare $prompt) == "$(bare "$(<$MARK)")" ]] || voice_on; then voice=1; fi
  if [[ $VA_COPILOT_CONTEXT == prompt && -n $voice ]]; then
    context=$(voice_context)$(persona_note)   # the persona's note too (specs/archive/copilot-voice-parity.md, step 4)
  fi
  # The coordinator's notice comes here, the one per-prompt channel a command hook has on Copilot,
  # after any voice context and whatever VA_COPILOT_CONTEXT says, and alone in a tab that isn't
  # voice's. Its events.jsonl, since this payload has no path (as permission.sh finds workspace.yaml).
  # handoff.sh's reason, which Copilot hands over as a prompt, gets none.
  # The fold note (context.sh's fold_note, specs/reply-folding.md, decision 9) comes here too, in a
  # voice prompt's context whatever VA_COPILOT_CONTEXT says, before the notice; never for the
  # handoff reason. A peer message fires no userPromptTransformed, so it gets none (decision 7).
  if ! handoff_reason $prompt; then
    coordinator_notice "${VA_COPILOT_STATE:-$HOME/.copilot/session-state}/$(field .sessionId)/events.jsonl"
    [[ -n $voice ]] && fold_note
  fi
  [[ -n $context$notice$FOLD_NOTE ]] || exit 0
  flog=(${FOLD:+fold} $FOLD)
  if [[ -n $context ]]; then hlog note "context appended" "${flog[@]}" "${nlog[@]}"
  elif [[ -n $notice ]]; then hlog note "coordinator notice" "${flog[@]}" "${nlog[@]}"
  else hlog note "fold appended" "${flog[@]}"
  fi
  context+=$FOLD_NOTE$notice
  jq -nc --arg prompt "$(field '.transformedPrompt // .prompt')" --arg context "${context# }" \
    '{modifiedTransformedPrompt: ($prompt + "\n\n" + $context)}'
  [[ -n $notice ]] && print $VA_COORDINATOR_NOTICE_AT > $told
  exit 0
fi
# Copilot's userPromptSubmitted, whose output Copilot drops, computes no notice.
[[ $VA_AGENT == copilot ]] || coordinator_notice "$(field .transcript_path)"
# notice_alone: the notice as the whole context, for a prompt that gets no voice context.
notice_alone() {
  [[ -n $notice ]] || return 0
  jq -nc --arg context "${notice# }" '{hookSpecificOutput: {hookEventName: "UserPromptSubmit", additionalContext: $context}}'
  print $VA_COORDINATOR_NOTICE_AT > $told
}
if [[ -z $VOICE_TAB ]]; then   # not voice's (common.sh): the notice alone, and the mark untouched
  [[ -n $notice ]] && hlog prompt typed note "coordinator notice" "${nlog[@]}"
  notice_alone
  exit 0
fi
# The fold note (context.sh's fold_note, specs/reply-folding.md, decision 3) for Claude Code's voice
# tab: a voice, typed (switch on) or cross-session prompt's context gets it after the persona's note,
# logged as fold on the prompt line; an idle notice's never, since a notice's turn never replaces a
# waiting reply. A typed prompt that removes the mark (the last branch) gets none: its turn speaks
# nothing and replaces nothing. Copilot's comes on userPromptTransformed (above).
flog=()
if [[ $VA_AGENT != copilot && $prompt != '[Cross-session idle notice] '* ]] && { [[ -f $MARK ]] || voice_on }; then
  fold_note
  [[ -n $FOLD ]] && flog=(fold $FOLD)
fi
if [[ $VA_AGENT == copilot ]] && handoff_reason $prompt; then
  # handoff.sh's reason, which Copilot hands the agent as a prompt (common.sh's handoff_reason).
  # Nobody typed it: the mark is left as it is, as for a worker's message, so the continuation's
  # reply is still voice's.
  hlog prompt handoff note "mark kept"
elif [[ $VA_AGENT == copilot && $prompt == "<peer_message>"$'\n'"From Copilot session "* ]]; then
  # Another session's message, or a child session's answer reaching its parent (VA-79): Copilot hands
  # either over as a prompt opening exactly so, the sender's session id next (probes, 2026-11-20,
  # 1.0.114, specs/copilot-session-tools.md, References). Nobody typed it, so the mark is kept, as for
  # Claude Code's below (decision 6). Copilot fires no userPromptTransformed for it, so no hook can
  # add the voice context to its turn. The sender's id is logged as the letters, digits and hyphens
  # it opens with (at most 64), so no message text reaches the log whatever follows it.
  sender=${prompt#*From Copilot session }; sender=${(M)sender##[A-Za-z0-9-]##}
  hlog prompt message note "mark kept" from "${sender[1,64]}" "${nlog[@]}"
elif [[ $prompt == '<cross-session-message from='* || $prompt == '[Cross-session idle notice] '* ]]; then
  # Another session's message or an idle notice, which Claude Code hands a coordinator as a prompt
  # (specs/archive/mac-coordinator.md, decision 8). The input has no origin field, so its opening tells it
  # apart (probe, 2026-11-13). Nobody typed it: the mark is left exactly as it is, so the next voice
  # prompt still matches it. Checked first, so a notice landing between R's token and its Return
  # leaves the token for R's prompt.
  if [[ $prompt == '<'* ]]; then hlog prompt message note "mark kept" "${flog[@]}" "${nlog[@]}"; else hlog prompt notice note "mark kept" "${nlog[@]}"; fi
  one_question
elif [[ -f $MARK && "$(<$MARK)" == "<accepted suggestion>" ]]; then
  # R wrote this one-shot token just before its Return (specs/archive/mac-accept-suggestion.md), since a long
  # suggestion may not read back exactly from the screen: it matches this prompt only. The prompt goes
  # into the mark, so the next one is compared as usual and a typed one still removes it.
  print -rn -- $prompt > $MARK
  hlog prompt voice text "$prompt" note accepted "${flog[@]}" "${nlog[@]}"
  one_question
elif [[ -f $MARK && $(bare $prompt) == "$(bare "$(<$MARK)")" ]]; then
  hlog prompt voice text "$prompt" "${flog[@]}" "${nlog[@]}"
  one_question
elif voice_on; then
  # A mark, so va-send and the listener treat the tab as voice's; its text is left as it was.
  [[ -f $MARK ]] || : > $MARK
  hlog prompt typed note "voice on: mark kept" "${flog[@]}" "${nlog[@]}"
  one_question
else
  # The tab stops being voice's here, but a coordinator's is still told (decision 13).
  rm -f $MARK
  hlog prompt typed note "voice mark removed" "${nlog[@]}"
  notice_alone
fi
exit 0
