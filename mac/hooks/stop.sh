#!/bin/zsh
# Stop (async): save and speak the summary for a voice-prompted session. No folder name: the D-pad
# speaks the tab's name when you move to it, so the summary is only the content. In desk chat mode
# (common.sh's desk_chat_mode) the summary of the tab in front plays the waiting tone and waits, as a
# background tab's does.
source ${0:A:h}/common.sh
# Copilot (agentStop) has no async hooks: it waits for this one, so the rest runs detached (before
# the queue: the detached run is another process, and the ticket is named by its pid).
if [[ $VA_AGENT == copilot && -z ${VA_DETACHED-} ]]; then detach; exit 0; fi
# The summary (or its tone) plays through the speech queue (bin/va-queue.sh). Its place is taken now,
# before the summary call, so summaries play in the order their turns ended.
source $VA_MAC/bin/va-queue.sh
vq_join 1 summary
trap 'rm -f -- $VQ_TICKET; [[ -n ${tmp-} ]] && rm -f -- $tmp/*.$$.*(N)' EXIT
jq -n --arg session "$ZMX_SESSION" --arg worktree "${SUPACODE_WORKTREE_ID-}" --arg cwd "$(field .cwd)" \
  '{session: $session, worktree: $worktree, cwd: $cwd}' > $VA_RUN/last.json

tmp=$VA_RUN/tmp/$ZMX_SESSION
mkdir -p $tmp
# This run's scratch files carry its pid (<name>.$$.txt): a coordinator's tab runs two Stop hooks
# seconds apart (a worker's message, then its idle notice), and with shared names one call's output
# was emptied by the next one's (2026-11-13, "rewrite call returned nothing"). Once read, the reply and
# the summary are kept under the usual names (reply.txt, summary.txt), as before; the trap removes the rest.
block=   # a coordinator's spoken block (below)
if [[ $VA_AGENT == copilot ]]; then
  # Copilot's input has no reply: it is the turn's last text in the transcript (hooks/copilot-reply.jq).
  # Emptied first: with no transcript the redirect from it fails before reply.txt is opened, and the
  # last turn's reply would be summarized again. That text is also the one the spoken block is read
  # from, as last_assistant_message is with Claude Code (specs/mac-copilot-coordinator.md, decision 3).
  : > $tmp/reply.$$.txt
  jq -Rrn -f $VA_MAC/hooks/copilot-reply.jq < "$(field .transcriptPath)" > $tmp/reply.$$.txt 2>/dev/null
  last=$(<$tmp/reply.$$.txt)
else
  last=$(field .last_assistant_message) transcript=$(field .transcript_path)
fi
# A talk tab (common.sh's talk_tab; specs/talk-mode.md): its reply is spoken itself (talk_speech,
# below), ahead of the Quiet and Spoken checks, which a talk reply never takes.
talk=
talk_tab && talk=1
# The reply's last paragraph (paragraphs split on a blank line, trailing whitespace ignored), where a
# coordinator puts its spoken block or its quiet marker (below).
para=${last%%[[:space:]]#}
para=${${para##*$'\n'[[:blank:]]#$'\n'}##[[:space:]]#}
# A coordinator's quiet marker (specs/archive/quiet-coordinators.md, decision 4): a status turn whose last
# paragraph starts with the bold label **Quiet:**, a line for the screen only. With nothing after the
# label it is quiet too. No summary or rewrite call, no visual summary, no waiting file, no tone and
# no speech, and the tab's older waiting summaries stay, so an unheard one is still there for L and
# the tab keeps its ding state. run/last.json is written (above), and the queue's place is left at once.
if [[ -z $talk && $para == '**Quiet:**'* ]]; then
  vq_leave quiet
  quiet=${para#'**Quiet:**'}
  hlog quiet "${${${quiet//$'\n'/ }##[[:space:]]#}%%[[:space:]]#}"
  exit 0
fi
if [[ $VA_AGENT == copilot && -n $last ]]; then
  # The whole turn, as Claude's below (hooks/copilot-turn.jq, specs/archive/copilot-voice-parity.md, step 4):
  # each of the turn's prompts from Curtis, one sent mid-turn too, with its part's reply, the last
  # part's being the reply above. When that fails, the reply alone, as before. With no reply, the
  # file stays empty, so the turn says "Finished.".
  jq -Rrn --arg last "$last" --arg mode turn -f $VA_MAC/hooks/copilot-turn.jq < "$(field .transcriptPath)" \
    > $tmp/reply.$$.txt 2>/dev/null && [[ -s $tmp/reply.$$.txt ]] || print -r -- "$last" > $tmp/reply.$$.txt
fi
if [[ $VA_AGENT != copilot ]]; then
  # The whole turn (hooks/claude-turn.jq): a prompt sent during a turn joins it, so one turn can
  # answer several prompts. Without a readable transcript, the last message alone, as before.
  if ! { [[ -r $transcript ]] &&
         jq -rn --arg last "$last" -f $VA_MAC/hooks/claude-turn.jq < $transcript > $tmp/reply.$$.txt 2>/dev/null }; then
    print -r -- "$last" > $tmp/reply.$$.txt
  fi
  # A turn started by an idle notice (specs/archive/mac-coordinator.md, Live check): its reply must not
  # replace a waiting reply of this tab that hasn't been heard (below). Read from the transcript, not
  # from prompt.sh: a notice arrives about 15 ms after the turn before it ends, so its prompt hook
  # runs alongside that turn's Stop (2026-11-14). The turn is found by its own last text,
  # last_assistant_message, so entries written after it (the next turn's) don't count: it is a
  # notice's when the prompt-like user entries before that text with no assistant entry between them
  # (a batch: what was queued when the last turn ended opens the next one together) are all notices.
  # A message or typed prompt in the batch, any later user entry with text, or a joining prompt
  # (queued_command) makes it not one. Only read when the transcript holds a notice at all; a
  # half-written last line is skipped.
  # The turn's last text is not in the transcript when this hook starts: Claude Code writes it, with
  # the turn's stop_hook_summary, 107 to 137 ms later (four Stop inputs captured by a probe,
  # 2026-11-14, 2.1.325; the first live run read too early and found nothing). So when the text isn't
  # found and the transcript's last opening is a notice's, the transcript is read again each time it
  # has grown, looked at every 50 ms until 2 s after this hook started. Any other last opening is not a
  # notice's turn at once, with no wait, so only a notice's turn waits, about 0.1 s. Never found: not
  # one, as before, logged as turn "reply not found".
  notice=
  if [[ -n $last && -r $transcript ]] && grep -qF '[Cross-session idle notice] ' $transcript 2>/dev/null; then
    zmodload -F zsh/stat b:zstat
    turn_kind() {   # "<this turn's opening, empty when its text isn't found>/<the transcript's last opening>"
      jq -Rrn --arg last "$last" '
       def words: if type == "string" then . else [.[]? | select(.type == "text") | .text] | join("\n") end;
       def trim: sub("\\s+$"; "");
       ($last | trim) as $l
       | reduce (inputs | fromjson? | select(.isSidechain != true)) as $e ({open: "", kind: "", batch: false};
           if $e.type == "user" and ($e.message.content | type == "string" or
                (type == "array" and all(.[]; .type != "tool_result"))) then
             (if $e.message.content | words | startswith("[Cross-session idle notice] ") then "notice" else "other" end) as $k
             | .open = (if .batch and .open == "other" then "other" else $k end) | .batch = true
           elif $e.type == "attachment" and $e.attachment.type? == "queued_command" then .open = "other"
           elif $e.type == "assistant" then
             .batch = false
             | if $l != "" and ([$e.message.content[]? | select(.type == "text") | .text] | join("\n") | trim) == $l then .kind = .open else . end
           else . end)
       | "\(.kind)/\(.open)"' < $transcript 2>/dev/null
    }
    size=$(zstat +size -- $transcript 2>/dev/null)   # before the read, so growth during it is seen
    kind=$(turn_kind)
    while [[ $kind == /notice ]] && (( EPOCHREALTIME - START < 2 )); do
      sleep 0.05
      grown=$(zstat +size -- $transcript 2>/dev/null)
      [[ $grown == $size ]] || { size=$grown; kind=$(turn_kind) }
    done
    [[ $kind == notice/* ]] && notice=1
  fi
  # The visual summary (specs/archive/mac-visual-summary.md): the last reply to bin/va-visual, detached, beside
  # the spoken summary's call, which it never waits for or delays; without the visual server running it
  # exits at once. Both ends of the pipe are off this hook's output, and it holds no file the EXIT trap
  # removes. A notice's turn leaves the window as it was. A coordinator's spoken block gets one too.
  if [[ -n $last && -z $notice ]]; then
    { print -r -- "$last" | $VA_MAC/bin/va-visual $ZMX_SESSION $START "$transcript" } > /dev/null 2>&1 < /dev/null &!
  fi
elif [[ -n $last ]]; then
  # Copilot's visual summary (specs/mac-tab-sidebar.md, step 7): the reply copilot-reply.jq read, the
  # same way, with the event log as the transcript (va-visual's title is its workspace.yaml's name).
  # This run is already detached from Copilot, and the call is again, so the spoken summary never waits.
  { print -r -- "$last" | $VA_MAC/bin/va-visual $ZMX_SESSION $START "$(field .transcriptPath)" } > /dev/null 2>&1 < /dev/null &!
fi
# A coordinator's spoken block (specs/archive/mac-coordinator.md, decision 1; settled by a probe, 2026-11-13;
# Copilot's coordinator since 2026-11-16, specs/mac-copilot-coordinator.md, decision 3): the last
# paragraph of last_assistant_message, or Copilot's reply above (para, above; not claude-turn.jq's
# turn) starts with the bold label **Spoken:**, which
# both agents show as a bold "Spoken:" with no asterisks. The rest of that paragraph, newlines to
# spaces, trimmed and without backticks as the summary's, is spoken in place of the summary, with no
# summary call: as written, or with a persona rewritten in it (below). A label with nothing after it,
# or a label in any other paragraph, is no block.
block=$para
if [[ -z $talk && $block == '**Spoken:**'* ]]; then
  block=${block#'**Spoken:**'}
  block=${${${block//$'\n'/ }##[[:space:]]#}%%[[:space:]]#}
  block=${block//\`/}
else
  block=
fi
summary= why= pfile=
# claude_call <system prompt> <input file>: the summary model's call (Claude Code), in the background,
# its output in summary.txt. call_result <what> <pid>: waits for that call, killed after 20 s (macOS
# has no timeout), and sets summary to its output on one line, or empty with why.
claude_call() {
  VA_SUMMARY=1 claude -p --model $VA_SUMMARY_MODEL --effort $VA_SUMMARY_EFFORT --no-session-persistence --safe-mode --tools "" \
    --system-prompt "$1" < $2 > $tmp/summary.$$.txt 2> $tmp/summary.$$.err &
}
# copilot_call <instructions> <input file> <what>: the same call with Copilot. copilot -p has no
# system prompt, so the instructions and the input go in one prompt, the input between <what> tags.
# No tools (as claude's --tools ""), no ask_user, and no custom instructions (AGENTS.md and the like).
# Copilot has no documented "no tools" form, and an empty --available-tools leaves every tool on
# (github/copilot-cli#5306; seen in 1.0.113's debug log, 29 tools with bash and edit). So the list
# names one tool that doesn't exist, __none__, the issue's workaround: --log-level debug's "turn tool
# surface resolved" line read tool_count 0 (1.0.113, 2026-11-17, AO-24). va-status and va-visual pass
# the same flag. An empty VA_SUMMARY_MODEL or VA_SUMMARY_EFFORT leaves its flag out, so Copilot picks (auto).
copilot_call() {
  VA_SUMMARY=1 copilot -p "$1

Where these instructions say the user's message, they mean the $3 between the <$3> tags below.

<$3>
$(<$2)
</$3>" -s --no-color --no-ask-user --no-custom-instructions \
    ${VA_SUMMARY_MODEL:+--model} ${VA_SUMMARY_MODEL:+$VA_SUMMARY_MODEL} \
    ${VA_SUMMARY_EFFORT:+--reasoning-effort} ${VA_SUMMARY_EFFORT:+$VA_SUMMARY_EFFORT} \
    --available-tools=__none__ < /dev/null > $tmp/summary.$$.txt 2> $tmp/summary.$$.err &
}
call_result() {
  local pid=$2 watchdog rc
  { sleep 20; kill $pid } 2>/dev/null &
  watchdog=$!
  wait $pid; rc=$?
  kill $watchdog 2>/dev/null
  summary=$(tr '\n' ' ' < $tmp/summary.$$.txt)
  summary=${${summary##[[:space:]]#}%%[[:space:]]#}
  summary=${summary//\`/}   # say would read a backtick aloud
  if (( rc > 128 )); then why="$1 call took over 20 s"; summary=
  elif (( rc != 0 )); then why="$1 call failed ($rc): $(head -c 300 $tmp/summary.$$.err)"; summary=
  elif [[ -z $summary ]]; then why="$1 call returned nothing"
  fi
}
# The summary's instructions: the summary prompt, then the spoken-reply guidance the phone shares
# (config.sh, VA_SPEECH; specs/shared-speech-guidance.md), for every persona, then the persona's
# (config.sh, VA_PERSONA) unless it is standard, from personas/local/ or personas/ (config.sh,
# va_persona_file), with the persona-only remark rule (prompts/summary-persona.md) just before the
# persona's file, so standard's summary has no rule on banter or remarks (Curtis, 2026-12-04, AO-99).
# A missing shared file or a persona with no file is left out, and the log says
# so. A persona with a name (the ElevenLabs voice's, va_persona_name;
# specs/archive/mac-persona-remarks.md) is told it after its file, in the summary's and the
# rewrite's instructions, so a sentence that speaks to it by name is its to answer.
# When the summary engine is neither eleven nor inworld (Kokoro or say, which perform no audio tags;
# va-speak converts the tags for Inworld, specs/inworld-fallback.md step 13), the plain-speech
# guidance (config.sh, VA_SPEECH_PLAIN; specs/kokoro-speech.md) comes last, in the summary's and the
# rewrite's instructions: no tags, prosody from punctuation alone, a full stop only at a sentence's
# end. Last, so it overrides the shared file's tag paragraph and any persona's tag line (decision D2).
# It is logged as plain, or as missing, as the shared file is.
# A talk tab makes no call, so it builds none of this and logs no persona (decision 8).
instructions=$(<$VA_MAC/prompts/summary.md) plog=() speech= persona= pname= plain=
if [[ -z $talk ]]; then
  if [[ -r $VA_SPEECH ]]; then
    speech=$(<$VA_SPEECH); instructions+=$'\n\n'$speech
  else
    plog=(speech "${VA_SPEECH:t} (no file)")
  fi
  if [[ $VA_PERSONA != standard ]]; then
    if pfile=$(va_persona_file $VA_PERSONA); then
      persona=$(<$pfile) pname=$(va_persona_name)
      [[ -n $pname ]] && persona+=$'\n\n'"Your name is $pname. A sentence in the prompt that speaks to $pname by name is said to you."
      instructions+=$'\n\n'$(<$VA_MAC/prompts/summary-persona.md)$'\n\n'$persona; plog+=(persona $VA_PERSONA ${pname:+name} ${pname:+$pname})
    else
      plog+=(persona "$VA_PERSONA (no file)")
    fi
  fi
  if [[ $VA_VOICE_SUMMARY != (eleven|inworld) ]]; then
    if [[ -r $VA_SPEECH_PLAIN ]]; then
      plain=$(<$VA_SPEECH_PLAIN); instructions+=$'\n\n'$plain; plog+=(plain ${VA_SPEECH_PLAIN:t})
    else
      plog+=(plain "${VA_SPEECH_PLAIN:t} (no file)")
    fi
  fi
fi
if [[ -n ${notice-} ]]; then plog+=(turn notice)
elif [[ ${kind-} == /notice ]]; then plog+=(turn "reply not found")
fi
# A persona's memory of its exchanges (AO-78, Curtis, 2026-11-24): every fresh call reached for the
# same phrases and jokes, and banter couldn't build. So each summary or rewrite call for a persona with
# a file gets that persona's last VA_PERSONA_LINES spoken lines (config.sh), from every tab, at the
# start of its input as "Earlier exchanges:", oldest first (earlier_for), and the line the persona's
# call wrote is kept once it is saved to be spoken (remember_line, below). Since 2026-11-25
# (specs/persona-remarks-split.md, decision 2) each line comes with the user's own prompts of its turn
# (turn_prompts), so the persona can build on what the user said too: each exchange is the user's
# prompts as "User: …", then the persona's line as "You: …", exchanges a blank line apart; a turn with
# no prompt of the user's (a worker's message, a notice) keeps the persona's line alone. The exchanges are what was already said, never this
# update's news, and prompts/summary.md and rewrite.md say what is wanted of them: guidance, not a
# rule. With none to send (standard, a persona with no file, VA_PERSONA_LINES 0, an empty file, a talk
# tab), the rule that describes them is taken out of the instructions too (drop_earlier_rule), so such
# a call is exactly as before. The file, run/persona-lines/<persona>.txt, holds one exchange per line,
# the newest last: each prompt, then the line, tab-separated, the line last (a line kept before
# 2026-11-25 has no tab and reads as a line with no prompt), and is only ever replaced whole, by a
# rename under its lock, so a read needs no lock. Logged as persona_lines, the count sent, never the
# text: the exchanges are private.
lines_file= earlier=() earlier_text= pline=
if [[ -n $pfile && $VA_PERSONA == [[:alnum:]_-]## ]] && (( VA_PERSONA_LINES > 0 )); then
  lines_file=$VA_RUN/persona-lines/$VA_PERSONA.txt
  # A persona file changed since the last kept line starts its memory over (Curtis, 2026-11-24,
  # review item 3): lines in the old wording would pull an edit back toward it. So none are sent
  # while the file is newer, and remember_line starts the file again from the next line. The
  # prompts go with their lines (specs/persona-remarks-split.md, decision 3).
  [[ -r $lines_file && ! $pfile -nt $lines_file ]] && earlier=("${(@f)$(<$lines_file)}")
  earlier=(${earlier:#})
  # zsh gives nothing for a slice that starts before the first line, hence the test.
  (( $#earlier > VA_PERSONA_LINES )) && earlier=("${(@)earlier[-VA_PERSONA_LINES,-1]}")
fi
# earlier_for <folded speech>: sets earlier_text to the exchanges this call gets, leaving out any whose
# line the fold carries in full (its Unheard: is the newest of them, said again on purpose;
# prompts/summary.md), prompts and all.
earlier_for() {
  local l p x; local -a keep f
  for l in "${earlier[@]}"; do [[ -n $1 && $1 == *"${l##*$'\t'}"* ]] || keep+=("$l"); done
  earlier_text=
  for l in "${keep[@]}"; do
    f=("${(@ps:\t:)l}") x=
    for p in "${(@)f[1,-2]}"; do x+="User: $p"$'\n'; done
    earlier_text+=${earlier_text:+$'\n\n'}"${x}You: ${f[-1]}"
  done
  (( $#keep )) && plog+=(persona_lines $#keep)
  return 0
}
# drop_earlier_rule <variable>: that variable's instructions without the line about "Earlier exchanges:".
drop_earlier_rule() {
  local -a l=("${(@f)${(P)1}}")
  local v=${(F)l:#- Sometimes the message starts with \"Earlier exchanges:\"*}   # unquoted: filtered line by line
  typeset -g "$1=$v"
}
# turn_prompts: sets prompts to this turn's own prompts from Curtis, each "Prompt: …", a blank line
# between (hooks/claude-prompts.jq, or with Copilot hooks/copilot-turn.jq's prompts mode); nothing for a
# turn a worker's message or a notice opened, or with no readable transcript. Read once, and before
# the call (specs/persona-remarks-split.md, decision 6): Copilot's filter takes the turn between the
# last two agentStop records, so a read after a long call could get the tab's next turn.
prompts= prompts_read=
turn_prompts() {
  [[ -z $prompts_read ]] || return 0
  prompts_read=1
  if [[ $VA_AGENT == copilot ]]; then
    prompts=$(jq -Rrn --arg last "" --arg mode prompts -f $VA_MAC/hooks/copilot-turn.jq \
      < "$(field .transcriptPath)" 2>/dev/null)
  elif [[ -r $transcript ]]; then
    prompts=$(jq -Rrn --arg last "$last" -f $VA_MAC/hooks/claude-prompts.jq < $transcript 2>/dev/null)
  fi
  return 0
}
# exchange_line: this turn's exchange as remember_line keeps it: Curtis's prompts, each with its
# whitespace collapsed to single spaces, up to VA_PERSONA_PROMPT_CAP characters in all (the prompt cut
# there ends in "...", any after it dropped, decision 5), then the persona's line as spoken (a tab
# made a space), tab-separated.
exchange_line() {
  local p rest=$VA_PERSONA_PROMPT_CAP out= said
  local -a ps=()
  [[ -n $prompts ]] && ps=("${(@ps|\n\nPrompt: |)${prompts#Prompt: }}")
  for p in "${ps[@]}"; do
    (( rest > 0 )) || break
    p=${(j: :)${=p}}
    [[ -n $p ]] || continue
    if (( $#p > rest )); then p=${p[1,rest]}...; rest=0; else (( rest -= $#p )); fi
    out+=$p$'\t'
  done
  # The line as the waiting file holds it (call_result has already made its newlines spaces), only
  # the separator taken out: earlier_for's fold check matches it against the waiting text, so
  # collapsing a paragraph break's two spaces would send an unheard line twice (review of AO-90).
  said=${summary//$'\t'/ }
  print -r -- "$out$said"
}
# remember_line: keep this summary, with this turn's prompts (exchange_line), as the persona's newest
# exchange, its last VA_PERSONA_LINES kept. Stop
# hooks from several tabs run at once, so the read, the trim and the rename happen under the file's
# lock (zsystem flock, 2 s at most); without it the line isn't kept, logged as persona_lines_kept.
# -i 0.01: without it flock -t tries only once a second, so hooks a few ms apart waited 1 s, then 2 s,
# and a fourth lost its line (review of AO-78); the hold itself is 5 to 8 ms.
remember_line() {
  zmodload zsh/system
  local entry=$(exchange_line)
  mkdir -p -m 700 ${lines_file:h}
  if ! ( : >> $lines_file.lock && zsystem flock -t 2 -i 0.01 $lines_file.lock || exit 1   # flock opens only a file that exists
         local -a l=()   # a persona file newer than the lines: start over (above), decided under the lock
         [[ $pfile -nt $lines_file ]] || l=("${(@f)$(cat -- $lines_file 2>/dev/null)}")
         l=(${l:#} "$entry")
         (( $#l > VA_PERSONA_LINES )) && l=("${(@)l[-VA_PERSONA_LINES,-1]}")
         print -rl -- "${l[@]}" > $tmp/persona-lines.$$.txt &&
           mv -f -- $tmp/persona-lines.$$.txt $lines_file ) 2>/dev/null; then
    plog+=(persona_lines_kept failed)
  fi
}
# talk_speech <reply>: a talk tab's spoken part (specs/talk-mode.md, decision 3), on one line: the
# reply up to a line holding only VA_TALK_SCREEN_MARK (the whole reply without one), cleaned for the
# ear. Dropped: fenced code blocks, table rows, horizontal rules, autolinks (<https://…>), bold and
# italic asterisks and backticks; heading, quote and list markers go, and a heading or list item
# that ends with no punctuation gets a full stop, so it doesn't run into the next line; a link or
# image is its text. Audio tags ([…]) stay, for the tag step below and va-speak.
talk_speech() {
  local line fence= item
  local -a out
  for line in "${(@f)1}"; do
    line=${${line##[[:space:]]#}%%[[:space:]]#}
    if [[ -n $fence ]]; then [[ $line == "$fence"* ]] && fence=; continue; fi
    [[ $line == "$VA_TALK_SCREEN_MARK" ]] && break
    if [[ $line == (#b)('```'|'~~~')* ]]; then fence=$match[1]; continue; fi
    [[ -z $line || $line == '|'* || $line == ([-*_][[:blank:]]#)(#c3,) ]] && continue
    item=
    while [[ $line == '>'* ]]; do line=${line#'>'}; line=${line##[[:blank:]]#}; item=1; done
    if [[ $line == (#b)('#'(#c1,6)|[-*+]|<->[.\)])[[:blank:]]##(*) ]]; then line=$match[2]; item=1; fi
    line=${line//(#b)'!['([^]]#)']('[^\)]#')'/$match[1]}
    line=${line//(#b)'['([^]]#)']('[^\)]#')'/$match[1]}
    line=${line//'<'(http|https|mailto):[^>]#'>'/}
    line=${${line//[*\`]/}//__/}
    line=${${line##[[:space:]]#}%%[[:space:]]#}
    [[ -n $line ]] || continue
    [[ -n $item && $line != *[.!?:\;,] ]] && line+=.
    out+=$line
  done
  print -r -- ${${(j: :)out}//[[:space:]]##/ }
}
# The fold (specs/reply-folding.md, decisions 3, 4 and 9): where this Stop makes the summary call (a
# plain tab, or a coordinator's reply with no spoken block), the tab's older waiting replies that it
# will delete below, still unheard or heard in part, go into the call's input ahead of the turn, as
# "Unheard:", so the summary carries forward what still matters (prompts/summary.md). Read before the
# call, since the deletion comes after it. Left out: one playing now (playing_now: it plays to its end,
# so it is heard), and every one on an idle notice's turn (it never replaces a reply that isn't a
# notice's, decision 3). A spoken block, a rewrite or a talk reply gets none here: prompt.sh's note
# told the agent instead. newer_waiting <file>: the deletion loop's own test of a file this Stop keeps.
newer_waiting() {
  [[ ${1:t:r} == <->.<-> ]] && (( ${1:t:r} > START )) && [[ -n ${notice-} || ! -e $tmp/notice-${1:t:r} ]]
}
folded= fold_files=()
fold_read() {
  [[ -z ${notice-} ]] || return 0
  local f text
  for f in $VA_RUN/waiting/$ZMX_SESSION/*.txt(Nn); do
    newer_waiting $f || playing_now $f && continue
    text=$(cat -- $f 2>/dev/null)
    text=${${text##[[:space:]]#}%%[[:space:]]#}
    [[ -n $text ]] || continue
    fold_files+=$f folded+=${folded:+ }$text
  done
  folded=${folded[1,$VA_FOLD_CAP]}
  [[ -n $folded ]] && plog+=(fold ${#folded})
  return 0
}
if [[ -n $talk ]]; then
  # No summary call and no rewrite (decision 8): the spoken part as written, the window getting the
  # whole reply (va-visual, above). Logged as talk, with the spoken part's words.
  summary=$(talk_speech "$last")
  if [[ -n $summary ]]; then plog+=(talk spoken words ${#${=summary}})
  else plog+=(talk "nothing to speak"); why="no spoken part in the talk reply"
  fi
elif [[ -n $block ]]; then
  # No summary call (specs/archive/mac-coordinator.md). With a persona that has a file, one call rewrites the
  # block in it (prompts/rewrite.md, the shared guidance, the persona's file, then on Kokoro or say
  # the plain-speech guidance, built once for either agent's call), with the summary call's command and
  # limit, and its result is spoken; when the call fails, times out or returns nothing, the block is
  # spoken as written and the log says why. Standard, or a persona with no file: spoken as written.
  # The Stop line logs which, the block's length (so drift shows) and the rewrite call's own time.
  # The call also gets this turn's own prompts from Curtis (hooks/claude-prompts.jq), as context, so
  # the persona can answer his thanks and remarks (specs/archive/mac-persona-remarks.md): each labelled
  # "Prompt:", then the block labelled "Update:", logged as prompts given. A turn with none (opened by
  # a worker's message or a notice), or no readable transcript: the bare block, as before. Read at
  # once, with no wait for the turn's last text (the filter's header says why that is safe). With
  # Copilot, the turn's prompts come from its events.jsonl (hooks/copilot-turn.jq's prompts mode;
  # specs/archive/copilot-voice-parity.md, step 4), and the call is copilot -p.
  if [[ -n $pfile ]]; then
    turn_prompts
    # The persona's earlier exchanges (above), when it has any, come first, and the block then always
    # has its Update: label.
    earlier_for ""
    head=
    [[ -n $earlier_text ]] && head="Earlier exchanges:"$'\n'"$earlier_text"$'\n\n'
    if [[ -n $prompts ]]; then
      print -r -- "$head$prompts"$'\n\n'"Update: $block" > $tmp/block.$$.txt; plog+=(prompts given)
    elif [[ -n $head ]]; then
      print -r -- "${head}Update: $block" > $tmp/block.$$.txt
    else
      print -r -- "$block" > $tmp/block.$$.txt
    fi
    rewrite=$(<$VA_MAC/prompts/rewrite.md)
    [[ -z $earlier_text ]] && drop_earlier_rule rewrite
    [[ -n $speech ]] && rewrite+=$'\n\n'$speech
    rewrite+=$'\n\n'$persona
    [[ -n $plain ]] && rewrite+=$'\n\n'$plain
    cd "$(field .cwd)"
    t0=$EPOCHREALTIME
    if [[ $VA_AGENT == copilot ]]; then
      copilot_call "$rewrite" $tmp/block.$$.txt update
    else
      claude_call "$rewrite" $tmp/block.$$.txt
    fi
    call_result rewrite $!
    rewrite_s=$(printf '%.1f' $((EPOCHREALTIME - t0)))
    if [[ -n $summary ]]; then plog+=(spoken_block rewritten) pline=1
    else summary=$block; plog+=(spoken_block "rewrite failed, spoken as written")
    fi
    plog+=(words ${#${=block}} rewrite_s $rewrite_s)
  else
    summary=$block
    plog+=(spoken_block "summary call skipped" words ${#${=block}})
  fi
elif [[ ! -s $tmp/reply.$$.txt || -z "$(<$tmp/reply.$$.txt)" ]] && { fold_read; [[ -z $folded ]] }; then
  if [[ $VA_AGENT == copilot ]]; then why="no reply in the transcript"; else why="no last_assistant_message"; fi
else
  # The call's input: a persona's earlier exchanges, if any (above), then the folded speech, if any,
  # then the turn as reply.txt keeps it; a turn with no reply, while an older one waits, is the folded
  # speech alone (decision 9), not "Finished.". A turn with no Prompt: label (the reply alone) gets
  # the Reply: label after either. With a memory to keep, this turn's prompts are read now, for
  # remember_line only, before the call (turn_prompts); the input never uses them.
  input=$tmp/reply.$$.txt
  [[ -s $input && -n "$(<$input)" ]] && fold_read
  earlier_for "$folded"
  [[ -z $earlier_text ]] && drop_earlier_rule instructions
  [[ -n $lines_file ]] && turn_prompts
  if [[ -n $folded || -n $earlier_text ]]; then
    input=$tmp/input.$$.txt
    turn=$(<$tmp/reply.$$.txt)
    parts=()
    [[ -n $earlier_text ]] && parts+=("Earlier exchanges:"$'\n'"$earlier_text")
    [[ -n $folded ]] && parts+=("Unheard: $folded")
    if [[ -z $turn ]]; then :
    elif [[ $turn == 'Prompt: '* ]]; then parts+=("$turn")
    else parts+=("Reply: $turn")
    fi
    print -r -- "${(pj:\n\n:)parts}" > $input
  fi
  # With the kokoro engine, wake the Kokoro server while the summary is being written (about 2.8 s):
  # after a few minutes idle its GPU render is slower (0.44 s to the first byte instead of 0.12 s).
  # One short sentence, rendered and thrown away; it starts the server first if it is down. Never
  # with another engine, so the server isn't started or kept busy for nothing.
  if [[ $VA_VOICE_SUMMARY == kokoro ]]; then
    { $VA_MAC/bin/va-tts-server start >/dev/null 2>&1
      jq -nc --arg voice $VA_KOKORO_VOICE '{text: "Okay.", voice: $voice}' |
        curl -s -m 5 -A va-tts-wake -o /dev/null -H 'Content-Type: application/json' --data-binary @- \
          http://127.0.0.1:$VA_KOKORO_PORT/speak
    } < /dev/null &!
  fi
  cd "$(field .cwd)"
  if [[ $VA_AGENT == copilot ]]; then
    copilot_call "$instructions" $input reply
  else
    claude_call "$instructions" $input
  fi
  call_result summary $!
  [[ -n $pfile && -n $summary ]] && pline=1
fi
for f in reply.txt summary.txt summary.err; do
  [[ -f $tmp/${f:r}.$$.${f:e} ]] && mv -f $tmp/${f:r}.$$.${f:e} $tmp/$f
done
summary_s=$(elapsed)
# Audio tags (any [...]: the personas write them for ElevenLabs, and va-speak drops them all for
# Kokoro and say): a tag with a word from VA_TAGS_EXCLUDED (config.sh) inside its brackets is dropped,
# whatever its case, and logged as tags_excluded. Every other tag is
# kept, repeats included (Curtis, 2026-11-16: the drop of a tag heard in the persona's last ten
# summaries removed most of the pause tags the personas now write).
if [[ $summary == *\[*\]* ]]; then
  found=(${(f)"$(print -r -- $summary | grep -o '\[[^]]*\]')"}) excluded=()
  for word in $VA_TAGS_EXCLUDED; do excluded+=(${(M)found:#(#i)\[*$word*\]}); done
  for tag in ${(u)excluded}; do summary=${summary//$tag/}; done
  (( $#excluded )) && plog+=(tags_excluded "${(j: :)${(u)excluded}}")
  summary=${${${summary//[[:space:]]##/ }##[[:space:]]#}%%[[:space:]]#}
fi
if [[ -n $summary ]]; then spoken=$summary; else spoken="Finished."; fi
# A context warning (Curtis, 2026-11-13; on Copilot too since 2026-11-16, specs/archive/copilot-voice-parity.md,
# decision 3): the session's context after this turn, from its transcript (common.sh's context_size:
# Claude Code's last reply's input, cache and output tokens, not a subagent's; Copilot's last
# main-agent usage record in events.jsonl), and a line
# after the summary the first time it passes each size in VA_CONTEXT_WARN. The largest size warned of
# is kept for the tab in $tmp/context, written once the summary waits (so a summary replaced by a
# newer turn's leaves the warning to that one), and lowered at once when the context shrinks (/clear,
# /compact), so each size warns again. The size is logged as context on every Stop line.
# A coordinator's tab (common.sh's coordinator_tab) gets no line at all: past 250 thousand prompt.sh
# tells the agent instead, and past 450 thousand hooks/handoff.sh has it hand off
# (specs/archive/quiet-coordinators.md, decision 3). The size still counts as warned of, so the check runs
# once per size. The skip is keyed on coordinator_tab alone, never on the agent: it recognises a
# Copilot coordinator too (specs/archive/copilot-coordinator-context.md), whose notice and handoff are
# VA-98's, so no tab gets both those and this line.
context= context_passed=0 context_warned=0
if [[ $VA_AGENT == copilot ]]; then context=$(context_size "$(field .transcriptPath)")
else context=$(context_size $transcript)
fi
if [[ $context == <-> ]]; then
  plog+=(context $context)
  for size in $VA_CONTEXT_WARN; do (( context >= size && size > context_passed )) && context_passed=$size; done
  [[ -r $tmp/context && $(<$tmp/context) == <-> ]] && context_warned=$(<$tmp/context)
  if (( context_passed > context_warned )); then
    if coordinator_tab; then plog+=(context_line "coordinator: none")
    else spoken+=" Context is past $(( context_passed / 1000 )) thousand tokens."
    fi
  elif (( context_passed < context_warned )); then print $context_passed > $tmp/context
  fi
fi
# The reply Claude Code suggests in the input line, if it shows one (R accepts it): read from the
# screen by the listener's binary, and said after the summary, so a waiting summary carries it too.
# Backticks dropped, as for the summary. It shows about 1.7 s after the turn ends (2026-11-12), often
# after the summary is ready, so it is looked for every 0.2 s until 3 s after this hook started
# (Curtis, 2026-11-12): a turn with none has its summary start up to about 1 s later. suggestion_s
# logs when it was found.
# Claude Code only: Copilot's input box has no suggestion to read. The read is killed after 2 s, as
# the summary call is after 20: it runs while this summary holds its queue ticket, so a hung
# `zmx history` would hold up every later summary. Only with VA_SPEAK_SUGGESTION=on (config.sh):
# off, nothing is read or said, and the summary doesn't wait for one.
read_suggestion() {
  $VA_MAC/bin/va-listen --suggestion $ZMX_SESSION > $tmp/suggestion.$$.txt 2>/dev/null &
  local pid=$! watchdog
  { sleep 2; kill $pid } >/dev/null 2>&1 &   # off the $(…) pipe, or the read would wait out the sleep
  watchdog=$!
  wait $pid
  kill $watchdog 2>/dev/null
  print -r -- "$(<$tmp/suggestion.$$.txt)"
}
suggestion= suggestion_s=
if [[ $VA_AGENT != copilot && $VA_SPEAK_SUGGESTION == on ]]; then
  while true; do
    suggestion=$(read_suggestion)
    [[ -n $suggestion ]] && { suggestion_s=$(elapsed); break }
    (( EPOCHREALTIME - START < ${VA_SUGGESTION_WAIT_S:-3} )) || break   # the environment wins, for tests
    sleep 0.2
  done
fi
suggestion=${suggestion//\`/}
[[ -n $suggestion ]] && spoken+=" I suggest: $suggestion"   # Claude's side, as the buttons' lines (Curtis, 2026-11-13)

# Every summary waits in run/waiting/ first. va-speak deletes it once it has played to the end, and
# the listener when a prompt is sent to this tab after part of the
# summary was heard (one that never started is kept); cut off or never
# played, it stays for the D-pad and L. It then waits for its turn in the queue. It is dropped when it
# is no longer wanted: its waiting file gone (the D-pad or L played it, or a newer summary
# for this tab replaced it), or its tab no
# longer a voice tab (a typed prompt removed the mark, or "voice off"). At its turn it is spoken only
# in the tab in front; a tab in the background plays a tone instead, waited for so it never sounds
# over the next speech. If Supacode doesn't answer, it is spoken. In desk chat mode the tab in front
# plays the tone too (desk_chat_mode). The tab lookup and the log line come
# first, so the last look (vq_settle) is right before va-speak or va-cue.
# Only the newest summary per tab is kept (Curtis, 2026-11-12): in a long unattended session the
# older ones are stale. The file is named by the hook's start, when the turn ended, so "newest" is
# the latest turn even when an earlier turn's summary call came back last. Writing it removes the
# tab's older waiting summaries (an unheard one folded into this one first: fold_read above, or
# prompt.sh's note in a coordinator's or talk tab; specs/reply-folding.md), so one still queued is dropped (no longer wanted) and the D-pad and
# L play only this one; one already playing plays to the end. A newer one already there makes this
# one stale: it is dropped at once.
# A turn started by an idle notice (above) is the exception (Curtis, 2026-11-14): while the tab has a
# waiting reply that isn't a notice's, unheard (still queued, playing, cut off or never played), its
# reply is not said and that one is kept. A notice's waiting reply is marked by $tmp/notice-<its
# name>, written just before it, so a slower hook of the turn before (its reply ready later) removes
# it as it would an older one, rather than being dropped as stale.
mkdir -p $VA_RUN/waiting/$ZMX_SESSION
waiting=$VA_RUN/waiting/$ZMX_SESSION/$START.txt
for f in $tmp/notice-*(N); do   # marks whose reply is gone (played to the end, heard in part and then a prompt sent to the tab, or the session ended); a fresh one may be about to get its file
  [[ -f $VA_RUN/waiting/$ZMX_SESSION/${${f:t}#notice-}.txt ]] || (( ${${f:t}#notice-} > START - 60 )) || rm -f -- $f
done
if [[ -n ${notice-} ]]; then
  for f in $VA_RUN/waiting/$ZMX_SESSION/*.txt(N); do
    [[ -e $tmp/notice-${f:t:r} ]] && continue
    vq_leave "reply waiting"
    hlog "${plog[@]}" summary_s $summary_s queue "reply waiting" not_said "$spoken" ${why:+why} ${why:+"$why"}
    exit 0
  done
fi
# Each older file deleted is logged on this Stop's line (decision 5): replaced, its characters (one
# number per file), and skipped, playing or notice, for one decision 9 leaves unfolded on purpose. A
# replaced one with neither this Stop's fold nor the turn's prompt-line fold (a coordinator's or talk
# tab's) is a missed fold. A Stop that turns out stale (newer, below) logs the same.
newer= replaced=() skipped=()
for f in $VA_RUN/waiting/$ZMX_SESSION/*.txt(N); do
  [[ $f == $waiting ]] && continue
  if newer_waiting $f; then newer=1
  else
    if (( ! ${fold_files[(Ie)$f]} )); then
      if [[ -n ${notice-} ]]; then skipped+=notice; elif playing_now $f; then skipped+=playing; fi
    fi
    replaced+=$(( $(wc -m < $f 2>/dev/null || print 1) - 1 ))
    rm -f -- $f $tmp/notice-${f:t:r}
  fi
done
(( $#replaced )) && plog+=(replaced "$replaced")
(( $#skipped )) && plog+=(skipped "${(j: :)${(u)skipped}}")
if [[ -n $newer ]]; then
  vq_leave replaced
  hlog "${plog[@]}" summary_s $summary_s queue replaced not_said "$spoken" ${why:+why} ${why:+"$why"}
  exit 0
fi
[[ -n ${notice-} ]] && : > $tmp/notice-$START
print -r -- "$spoken" > $waiting
# The persona's own line (above), once it is to be spoken: what its call wrote, after the tag
# exclusion, without the context line or the suggestion. A block spoken as written, a failed call, and
# a turn replaced or held back above, aren't the persona's lines heard. After the waiting file, never
# between the newer-file check and it: that gap must stay short, or an older and a newer summary of a
# tab could both be kept (review of AO-78).
[[ -n $pline && -n $lines_file && -n $summary ]] && remember_line
(( context_passed > context_warned )) && print $context_passed > $tmp/context
wanted() { [[ -f $waiting ]] && { [[ -f $MARK ]] || voice_on } }
if ! vq_wait dropped wanted; then
  vq_leave $VQ_RESULT
  hlog "${plog[@]}" summary_s $summary_s queue_s $VQ_WAITED_S queue "$VQ_RESULT" not_said "$spoken" ${why:+why} ${why:+"$why"} \
    ${suggestion:+suggestion} ${suggestion:+"$suggestion"} ${suggestion_s:+suggestion_s} ${suggestion_s:+$suggestion_s}
  exit 0
fi
focused() { local tab=$(supacode tab list -f 2>/dev/null); [[ -n $tab ]] && print -r -- supa-${(L)tab} }
front=$(focused)
played=spoke
[[ -n $front && $front != $ZMX_SESSION ]] && played=tone
desk_chat_mode && played=tone   # in chat mode the tab in front waits too (decision 9 of specs/desk-chat-mode.md)
vq_leave $played
if ! vq_settle wanted; then   # a take began at the last moment, and dropped it
  vq_leave dropped
  hlog "${plog[@]}" summary_s $summary_s queue_s $VQ_WAITED_S settle_s $VQ_SETTLED_S queue dropped not_said "$spoken" ${why:+why} ${why:+"$why"} \
    ${suggestion:+suggestion} ${suggestion:+"$suggestion"} ${suggestion_s:+suggestion_s} ${suggestion_s:+$suggestion_s}
  exit 0
fi
if [[ $played == tone ]]; then
  $VA_MAC/bin/va-cue waiting   # the tone, or in Mac mode the phone's (bin/va-cue)
  vq_release
  hlog "${plog[@]}" summary_s $summary_s queue_s $VQ_WAITED_S waiting "$spoken" ${why:+why} ${why:+"$why"} \
    ${suggestion:+suggestion} ${suggestion:+"$suggestion"} ${suggestion_s:+suggestion_s} ${suggestion_s:+$suggestion_s}
  exit 0
fi
say_s=$(elapsed)
# Logged once the speech ends, with what va-speak reports. Nothing reported: barge-in stopped it.
read -r engine first_byte_s cost fallback <<< "$($VA_MAC/bin/va-speak summary "$spoken" $ZMX_SESSION --waiting $waiting)"
vq_release
hlog "${plog[@]}" summary_s $summary_s queue_s $VQ_WAITED_S say_s $say_s say "$spoken" engine "${engine:-stopped}" ${why:+why} ${why:+"$why"} \
  ${${first_byte_s:#-}:+first_byte_s} ${${first_byte_s:#-}:+$first_byte_s} \
  ${${cost:#-}:+character_cost} ${${cost:#-}:+$cost} ${${fallback:#-}:+fallback} ${${fallback:#-}:+"$fallback"} \
  ${suggestion:+suggestion} ${suggestion:+"$suggestion"} ${suggestion_s:+suggestion_s} ${suggestion_s:+$suggestion_s}
exit 0
