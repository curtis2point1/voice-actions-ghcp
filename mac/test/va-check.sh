#!/bin/zsh -f
# va-check.sh: bin/va-check's checks of both agents and of a switch between them
# (specs/archive/mac-agent-switch.md, step 3), on a copy of mac/ in a temporary folder with its own run/ and
# config.local.sh, a scratch HOME (its own ~/.zshrc, ~/.claude and ~/.copilot) and a PATH of stubs and
# the system's folders only: stub pgrep (the listener running or not), system_profiler, copilot and
# claude (each on the PATH only for the cases that want it), and in the copy stub bin/va-agent-home
# (its own behavior is agent-home.sh's: the stub exits as the case needs and records its arguments),
# bin/va-visual-server and bin/va-tts-server, so nothing asks a live server, and a stub
# bin/va-watchdog that records each start, with a stand-in for a running one (the stall watchdog's
# line, and va-start starting it in Copilot mode ahead of every exit). No sound, no real
# ~/.copilot, ~/.claude or listener. About 5 s. Prints each check; exits 1 if any failed.
emulate zsh
setopt extendedglob

mac=${0:A:h:h}
T=$(mktemp -d ${TMPDIR:-/tmp}/va-check.XXXXXX) || exit 1
T=${T:A}
M=$T/repo/mac R=$T/repo/mac/run H=$T/home
mkdir -p $M $R $H $T/stubs $T/copilot-bin $T/claude-bin
cp -R $mac/config.sh $mac/bin $mac/hooks $mac/ops-voice $M/
cp -R $mac:h/shared $M:h/   # the voice catalog config.sh reads (specs/voice-catalog.md)
# The stall watchdog: the copy's va-watchdog is a stub that records each start (va-start runs it under
# /usr/bin/python3 -I), so no real one is left running; and a stand-in for a running one, whose command
# line ends as the real one's does, named in run/watchdog.pid for the Copilot cases.
# Each start's line is its VA_WATCHDOG_POLL_S, which va-start passes on, so a case can set its own and
# a slow start from an earlier case (the scratch HOME makes /usr/bin/python3 slow to start) isn't
# counted as its own.
print -r -- "#!/usr/bin/python3 -I
import os
open('$T/watchdog-starts', 'a').write('start %s\\n' % os.environ.get('VA_WATCHDOG_POLL_S'))" > $M/bin/va-watchdog
perl -e 'sleep 600' -- -I $M/bin/va-watchdog &
watchdog_standin=$!
print $watchdog_standin > $R/watchdog.pid
trap 'kill $watchdog_standin 2>/dev/null; rm -rf $T' EXIT
unset VA_RUN VA_AGENT VA_COORDINATOR VA_SUMMARY_MODEL VA_SUMMARY_EFFORT VA_COPILOT_MODEL VA_STT_ENGINE \
  VA_VOICE_SUMMARY VA_VOICE_SHORT VA_VOICE_DEFAULT COPILOT_HOME ZDOTDIR CLAUDE_JOB_DIR
export HOME=$H

# The stubs. pgrep exits with $T/pgrep-exit (1, no listener, if none); system_profiler lists a
# controller; copilot and claude do nothing.
print -r -- "#!/bin/zsh -f
exit \$(cat $T/pgrep-exit 2>/dev/null || print 1)" > $T/stubs/pgrep
print -r -- '#!/bin/zsh -f
print "8BitDo Zero 2"' > $T/stubs/system_profiler
print -r -- '#!/bin/zsh -f' > $T/copilot-bin/copilot
print -r -- '#!/bin/zsh -f' > $T/claude-bin/claude
# The copy's va-agent-home: its arguments to $T/agent-home-args-<agent>, then exit
# $T/agent-home-exit-<agent> (0 if none), with $T/agent-home-lines-<agent>'s lines, or one stale line,
# when it isn't 0.
print -r -- "#!/bin/zsh -f
print -r -- \"\$*\" > $T/agent-home-args-\$1
code=\$(cat $T/agent-home-exit-\$1 2>/dev/null || print 0)
if (( code )); then
  if [[ -e $T/agent-home-lines-\$1 ]]; then cat $T/agent-home-lines-\$1
  elif [[ \$1 == copilot ]]; then print -r -- 'stale: agents/ops-coordinator.agent.md'
  else print -r -- 'behind: skills/ops-coordinator/SKILL.md'
  fi
fi
exit \$code" > $M/bin/va-agent-home
print -r -- '#!/bin/zsh -f
print running' > $M/bin/va-visual-server
# The copy's va-tts-server: each call's argument to $T/tts-calls; status prints $T/kokoro-state
# (stopped if none), exiting as the real one does.
print -r -- "#!/bin/zsh -f
print -r -- \$1 >> $T/tts-calls
state=\$(cat $T/kokoro-state 2>/dev/null || print stopped)
case \$1 in
  status) print -r -- \$state; [[ \$state == running ]] ;;
  *) print stopped ;;
esac" > $M/bin/va-tts-server
chmod +x $T/stubs/* $T/copilot-bin/* $T/claude-bin/* $M/bin/va-agent-home $M/bin/va-visual-server $M/bin/va-tts-server

# Nothing runs unless the copy's config points at the copy.
where=$(/bin/zsh -fc "source $M/config.sh; print -r -- \$VA_MAC \$VA_RUN")
[[ $where == "$M $R" ]] || { print "the copy's config points elsewhere: $where"; exit 1 }
# ElevenLabs names from the copy's catalog, never written here (specs/voice-catalog.md, decision 7):
# the first two offered, and Katie, a replaced voice (its line is kept for good), with the voice in
# its place.
eleven=("${(@f)$(/bin/zsh -fc "source $M/config.sh; print -rl -- \$VA_ELEVEN_OFFERED[1,2] \$(va_eleven_name Katie)")}")
V1=$eleven[1] V2=$eleven[2] KATIE_NOW=$eleven[3]
[[ -n $V2 && $KATIE_NOW != Katie ]] || { print "the copy's catalog gave no voices: $eleven"; exit 1 }

pass=0 fail=0
check() {  # check <what> <value> <expected>
  if [[ $2 == "$3" ]]; then print -r -- "  ok   $1"; (( pass += 1 ))
  else print -r -- "  FAIL $1: got '$2', expected '$3'"; (( fail += 1 )); fi
}
# run <agents on the PATH...>: va-check on the copy, its output in $T/out.
run() {
  local p=$T/stubs a
  for a in "$@"; do p+=:$T/$a-bin; done
  PATH=$p:/usr/bin:/bin:/usr/sbin:/sbin $M/bin/va-check > $T/out 2>&1
}
# has <text>: the output has a line holding it, as "MISSING", "ok" or a note ("note").
has() {
  local line
  for line in "${(@f)$(<$T/out)}"; do
    case $1 in
      MISSING) [[ $line == "MISSING  "*$2* ]] && { print yes; return } ;;
      ok) [[ $line == "ok       "*$2* ]] && { print yes; return } ;;
      note) [[ $line == "         "*$2* ]] && { print yes; return } ;;
    esac
  done
  print no
}
# local_cfg <lines...>: the copy's config.local.sh.
local_cfg() { print -rl -- "$@" > $M/config.local.sh }
zshrc() { print -rl -- "$@" > $H/.zshrc }
# Installs in the scratch HOME: Claude Code's hooks, with the copy's paths; Copilot's hooks file; agents.
claude_hooks() {
  mkdir -p $H/.claude
  jq --arg from '$CLAUDE_PROJECT_DIR/mac' --arg to $M '.hooks |= with_entries(.value |= map(.hooks |= map(.command |= sub("^[^ ]*/hooks/"; $to + "/hooks/"))))' \
    $M/hooks/settings.json > $H/.claude/settings.json
}
copilot_hooks() { mkdir -p $H/.copilot/hooks; PATH=/usr/bin:/bin $M/bin/va-hooks copilot > $H/.copilot/hooks/voice.json }
agents() { rm -rf $H/.copilot/agents; mkdir -p $H/.copilot/agents; local a; for a in "$@"; do print -r -- "---" > $H/.copilot/agents/$a.agent.md; done }

# A Claude Mac with both agents' installs, current: the starting point.
local_cfg 'VA_AGENT=claude' 'if [[ $VA_AGENT == copilot ]]; then' '  VA_SUMMARY_MODEL=gpt-6.1-terra' '  VA_SUMMARY_EFFORT=medium' 'fi'
mkdir -p $H/.local/bin; print -r -- $'#!/bin/zsh\nexec claude --append-system-prompt-file x "$@"' > $H/.local/bin/coo; chmod +x $H/.local/bin/coo
# The talk launcher: claude-config's bin/talk, run by its path, with no link (specs/talk-mode.md, step 3, decision 11).
mkdir -p $H/.claude/bin; print -r -- $'#!/bin/zsh\nexec claude --append-system-prompt-file x/ops-talk.md "$@"' > $H/.claude/bin/talk
chmod +x $H/.claude/bin/talk
zshrc "path=($H/.local/bin \$path)"
# The ops-voice links (specs/agent-names-and-home.md, step 4), each to the copy's mac/ops-voice: the copy
# isn't a git repo until a later case makes it one, and is its own main checkout either way.
voice_links() { mkdir -p $H/.claude/skills $H/.copilot/skills; ln -sfn $M/ops-voice $H/.claude/skills/ops-voice; ln -sfn $M/ops-voice $H/.copilot/skills/ops-voice }
claude_hooks; copilot_hooks; agents ops-coordinator ops-generalist; voice_links

print "Claude mode, everything current"
run claude copilot
check "Claude Code's hooks ok" "$(has ok 'the Claude Code hooks: current')" yes
check "the Copilot hooks file a note, current" "$(has note "the Copilot hooks file: current (the other agent's)")" yes
check "the Copilot install a note, current" "$(has note "the Copilot install in ~/.copilot: current (the other agent's)")" yes
check "the delegate agents a note" "$(has note "the coordinator's delegate agents: ops-generalist (the other agent's)")" yes
check "no Copilot line counted" "$(grep -c '^MISSING.*[Cc]opilot' $T/out)" 0
check "va-agent-home --check with no model" "$(<$T/agent-home-args-copilot)" "copilot --check --target $H/.copilot"
check "the summary note" "$(has note 'the summary call: claude -p, model opus, effort low')" yes
check "coo, a script running Claude Code" "$(has ok "coo, for Y's coordinator tab: $H/.local/bin/coo")" yes
check "the listener not running" "$(has MISSING "the listener isn't running")" yes

print "Claude mode, Copilot's installs stale or absent: notes, not counted"
print -r -- '{}' > $H/.copilot/hooks/voice.json
print 1 > $T/agent-home-exit-copilot
agents ops-coordinator ops-talk   # the talk agent is no delegate
local_cfg 'VA_AGENT=claude' 'VA_COPILOT_MODEL=gpt-6.1-terra'
run claude copilot
check "the hooks file stale, a note" "$(has note '~/.copilot/hooks/voice.json is stale: not this checkout'"'"'s current hooks (the other agent'"'"'s, not counted)')" yes
check "the Copilot install stale, a note" "$(has note 'the Copilot install in ~/.copilot is stale')" yes
check "va-agent-home's line shown" "$(has note '  stale: agents/ops-coordinator.agent.md')" yes
check "with this Mac's model" "$(<$T/agent-home-args-copilot)" "copilot --check --target $H/.copilot --model gpt-6.1-terra"
check "the fix names the model" "$(has note "fix: $M/bin/va-agent-home copilot --model gpt-6.1-terra")" yes
check "no delegate agents, a note" "$(has note "no agent in ~/.copilot/agents/ besides ops-coordinator")" yes
check "none counted" "$(grep -c '^MISSING.*\(copilot\|fd-\|delegate\)' $T/out)" 0
rm $H/.copilot/hooks/voice.json
run claude copilot
check "the hooks file absent, a note" "$(has note 'the Copilot hooks file ~/.copilot/hooks/voice.json: not installed (the other agent'"'"'s, not counted)')" yes

print "Claude mode, Copilot not on the PATH"
run claude
check "one note" "$(has note "Copilot CLI isn't on the PATH, so its installs aren't checked")" yes
check "no Copilot install line" "$(grep -c 'Copilot install' $T/out)" 0

print "Copilot mode, Copilot's installs stale or absent: counted"
local_cfg 'VA_AGENT=copilot' 'if [[ $VA_AGENT == copilot ]]; then' '  VA_SUMMARY_MODEL=gpt-6.1-terra' '  VA_SUMMARY_EFFORT=medium' 'fi'
zshrc "path=($H/.local/bin \$path)" "alias coo='copilot --disable-builtin-mcps --allow-all --agent ops-coordinator --model gpt-6.1-terra'" \
  "alias talk='copilot --disable-builtin-mcps --allow-all --agent ops-talk --model gpt-6.1-terra'"
run claude copilot
check "the hooks file absent" "$(has MISSING 'the Copilot hooks file ~/.copilot/hooks/voice.json: not installed')" yes
check "the Copilot install stale" "$(has MISSING 'the Copilot install in ~/.copilot is stale')" yes
check "no delegate agents" "$(has MISSING "no agent in ~/.copilot/agents/ besides ops-coordinator")" yes
check "the summary note" "$(has note 'the summary call: copilot -p, model gpt-6.1-terra, effort medium')" yes
check "coo, a Copilot alias" "$(has ok "coo, for Y's coordinator tab: an alias for copilot --disable-builtin-mcps")" yes
check "Claude Code's hooks a note" "$(has note "the Claude Code hooks: current (the other agent's)")" yes

print "Copilot mode, everything current"
copilot_hooks; rm -f $T/agent-home-exit-copilot; agents ops-coordinator ops-generalist ops-deep-think ops-talk
run claude copilot
check "the hooks file ok" "$(has ok 'the Copilot hooks file: current')" yes
check "the Copilot install ok" "$(has ok 'the Copilot install in ~/.copilot: current')" yes
check "the delegate agents ok" "$(has ok "the coordinator's delegate agents: ops-deep-think ops-generalist")" yes
check "no agent line counted" "$(grep -c '^MISSING.*\(Copilot\|copilot\|Claude\|coo\|summary\)' $T/out)" 0

print "Copilot mode, Claude Code's hooks absent or Claude Code not on the PATH"
print -r -- '{}' > $H/.claude/settings.json
run claude copilot
check "a note, not counted" "$(has note "Claude Code hooks missing or different in ~/.claude/settings.json")" yes
check "not MISSING" "$(has MISSING "Claude Code hooks")" no
run copilot
check "one note" "$(has note "Claude Code isn't on the PATH, so its installs aren't checked")" yes
claude_hooks

print "Claude mode, Claude Code's hooks absent: counted"
local_cfg 'VA_AGENT=claude'
zshrc "path=($H/.local/bin \$path)"
print -r -- '{}' > $H/.claude/settings.json
run claude copilot
check "MISSING" "$(has MISSING "Claude Code hooks missing or different in ~/.claude/settings.json")" yes
rm $H/.claude/settings.json
run claude copilot
check "no settings file: MISSING" "$(has MISSING "~/.claude/settings.json, read as JSON with jq")" yes
print -r -- '{}' > $H/.claude/settings.json
run copilot
check "claude not on the PATH: claude MISSING" "$(has MISSING "claude")" yes
check "and its hooks still checked" "$(has MISSING "Claude Code hooks missing or different in ~/.claude/settings.json")" yes
claude_hooks

print "Copilot mode, copilot not on the PATH: its installs still checked"
local_cfg 'VA_AGENT=copilot' 'VA_SUMMARY_MODEL=gpt-6.1-terra'
print -r -- '{}' > $H/.copilot/hooks/voice.json
run claude
check "copilot MISSING" "$(has MISSING "copilot")" yes
check "the stale hooks file counted" "$(has MISSING "~/.copilot/hooks/voice.json is stale")" yes
copilot_hooks
local_cfg 'VA_AGENT=claude'

print "the summary model belongs to the other agent"
local_cfg 'VA_AGENT=copilot'
zshrc "alias coo='copilot --agent ops-coordinator'"
run copilot
check "copilot with opus" "$(has MISSING "the summary model opus is Claude Code's, which copilot -p can't run")" yes
for m in sonnet haiku fable opusplan; do
  local_cfg 'VA_AGENT=copilot' "VA_SUMMARY_MODEL=$m"; run copilot
  check "copilot with $m" "$(has MISSING "the summary model $m is Claude Code's")" yes
done
local_cfg 'VA_AGENT=claude' 'VA_SUMMARY_MODEL=gpt-6.1-terra'
zshrc "path=($H/.local/bin \$path)"
run claude
check "claude with gpt-6.1-terra" "$(has MISSING "the summary model gpt-6.1-terra is Copilot's, which claude -p can't run")" yes
local_cfg 'VA_AGENT=claude'; run claude
check "claude with opus: no summary line counted" "$(has MISSING "the summary model")" no

print "Y's launcher runs the other agent"
local_cfg 'VA_AGENT=copilot' 'VA_SUMMARY_MODEL=gpt-6.1-terra'
zshrc "path=($H/.local/bin \$path)"
run claude copilot
check "copilot, coo is Claude's script" "$(has MISSING "coo, for Y's coordinator tab, is $H/.local/bin/coo, which doesn't run Copilot")" yes
check "the fix names the checklist" "$(grep -A1 "which doesn't run Copilot" $T/out | grep -c 'Switching this Mac')" 1
zshrc "alias coo='claude --agent x'"
run claude copilot
check "copilot, coo an alias for claude" "$(has MISSING "coo, for Y's coordinator tab, is an alias for claude --agent x, which doesn't run Copilot")" yes
mkdir -p $T/bin2; print -r -- $'#!/bin/zsh\n# runs the coordinator\nexec copilot --agent ops-coordinator "$@"' > $T/bin2/coo; chmod +x $T/bin2/coo
zshrc "path=($T/bin2 \$path)"
run claude copilot
check "copilot, coo a script running copilot" "$(has ok "coo, for Y's coordinator tab: $T/bin2/coo")" yes
local_cfg 'VA_AGENT=claude'
zshrc "alias coo='copilot --agent ops-coordinator'"
run claude copilot
check "claude, coo an alias for copilot" "$(has MISSING "coo, for Y's coordinator tab, is an alias for copilot --agent ops-coordinator, which runs Copilot")" yes
zshrc "path=($T/bin2 \$path)"
run claude copilot
check "claude, coo a script running copilot" "$(has MISSING "coo, for Y's coordinator tab, is $T/bin2/coo, which runs Copilot")" yes
zshrc ''
run claude copilot
check "claude, no coo at all" "$(has MISSING "coo in a tab's shell, for Y's coordinator tab")" yes
local_cfg 'VA_AGENT=copilot' 'VA_SUMMARY_MODEL=gpt-6.1-terra'
run claude copilot
check "copilot, no coo at all" "$(has MISSING "coo in a tab's shell, for Y's coordinator tab")" yes
zshrc "print -r -- 'VA-KIND alias'; print -r -- 'VA-ALIAS copilot'; alias coo='claude'"
run claude copilot
check "a startup file's own output can't fake the launcher" "$(has MISSING "coo, for Y's coordinator tab, is an alias for claude, which doesn't run Copilot")" yes

print "Y's launcher names the coordinator agent (specs/one-instruction-set.md, step 3)"
NOT_COO="which doesn't run the coordinator agent, --agent ops-coordinator"
zshrc "alias coo='copilot --allow-all --agent fd-coordinator'"
run claude copilot
check "copilot, coo on the old fd-coordinator: MISSING" "$(has MISSING "coo, for Y's coordinator tab, is an alias for copilot --allow-all --agent fd-coordinator, $NOT_COO")" yes
check "... with the fix" "$(grep -A1 "$NOT_COO" $T/out | grep -c 'make it --agent ops-coordinator; then open a new tab')" 1
zshrc "alias coo='copilot --allow-all'"
run claude copilot
check "copilot, coo with no --agent: MISSING" "$(has MISSING "coo, for Y's coordinator tab, is an alias for copilot --allow-all, $NOT_COO")" yes
zshrc "alias coo='copilot --agent ops-coordinatorx'"
run claude copilot
check "copilot, coo on a longer name: MISSING" "$(has MISSING "coo, for Y's coordinator tab, is an alias for copilot --agent ops-coordinatorx, $NOT_COO")" yes
zshrc "alias coo='copilot --allow-all --agent=ops-coordinator --model m'"
run claude copilot
check "copilot, coo --agent=ops-coordinator: ok" "$(has ok "coo, for Y's coordinator tab: an alias for copilot --allow-all --agent=ops-coordinator --model m")" yes
print -r -- $'#!/bin/zsh\nexec copilot --agent fd-coordinator "$@"' > $T/bin2/coo
zshrc "path=($T/bin2 \$path)"
run claude copilot
check "copilot, a coo script on the old agent: MISSING" "$(has MISSING "coo, for Y's coordinator tab, is $T/bin2/coo, $NOT_COO")" yes
print -r -- $'#!/bin/zsh\n# runs the coordinator\nexec copilot --agent ops-coordinator "$@"' > $T/bin2/coo
local_cfg 'VA_AGENT=claude'
zshrc "alias coo='$H/.claude/bin/coo'"
run claude copilot
check "claude mode: no coordinator-agent line" "$(grep -c "$NOT_COO" $T/out)" 0
local_cfg 'VA_AGENT=copilot' 'VA_SUMMARY_MODEL=gpt-6.1-terra'

print "the talk launcher (specs/talk-mode.md, steps 3 and 6; optional, decision 10)"
# Talk mode is optional (Curtis, 2026-11-18, 11:51): a launcher that isn't set up is a note with its
# fix, never a MISSING line, so it leaves va-check's exit status alone.
TALK_LAUNCHER="talk, for a talk tab (optional): not set up, no executable ~/.claude/bin/talk"
TALK_ALIAS="talk, for a talk tab (optional): not set up, as an alias running copilot --agent ops-talk"
# noted <what> <note>: the last run has that note, and no talk line among the counted ones.
noted() {
  check "$1: a note" "$(has note "$2")" yes
  check "$1: not counted" "$(grep -c '^MISSING.*talk' $T/out)" 0
}
# The exit status, with the copy's listener and everything else as the case left it, and with no talk:
# the same, since the talk line is never counted.
exit_of() { local p=$T/stubs a; for a in "$@"; do p+=:$T/$a-bin; done; PATH=$p:/usr/bin:/bin:/usr/sbin:/sbin $M/bin/va-check > /dev/null 2>&1; print $? }
# Claude Code (decision 11, Curtis, 2026-11-18, 12:34): claude-config's launcher by its path, executable;
# no link, and whatever a shell finds as talk doesn't matter.
local_cfg 'VA_AGENT=claude'
zshrc "path=($H/.local/bin \$path)"
run claude copilot
check "claude, ~/.claude/bin/talk executable: ok" "$(has ok "talk, for a talk tab: ~/.claude/bin/talk")" yes
check "... and no talk line counted" "$(grep -c '^MISSING.*talk' $T/out)" 0
with_launcher=$(exit_of claude copilot)
mkdir -p $T/other; print -r -- $'#!/bin/zsh\nexec /usr/bin/true' > $T/other/talk; chmod +x $T/other/talk
zshrc "path=($T/other \$path)" "alias talk='claude'"
run claude copilot
check "claude, another talk or an alias in the shell: still ok, by the path alone" "$(has ok "talk, for a talk tab: ~/.claude/bin/talk")" yes
chmod -x $H/.claude/bin/talk
zshrc "path=($H/.local/bin \$path)"
run claude copilot
noted "claude, ~/.claude/bin/talk not executable" "$TALK_LAUNCHER"
check "... with the fix" "$(grep -A1 "^         $TALK_LAUNCHER" $T/out | grep -c 'to set it up: install claude-config in ~/.claude')" 1
check "... and the same exit status as with the launcher" "$(exit_of claude copilot)" $with_launcher
mv $H/.claude/bin/talk $T/talk.saved
zshrc "path=($T/other \$path)"
run claude copilot
noted "claude, no ~/.claude/bin/talk, though a talk is on the PATH" "$TALK_LAUNCHER"
mkdir -p $H/.claude/bin/talk
run claude copilot
noted "claude, a folder at ~/.claude/bin/talk" "$TALK_LAUNCHER"
rmdir $H/.claude/bin/talk; mv $T/talk.saved $H/.claude/bin/talk; chmod +x $H/.claude/bin/talk
local_cfg 'VA_AGENT=copilot' 'VA_SUMMARY_MODEL=gpt-6.1-terra'
zshrc "path=($H/.local/bin \$path)" "alias talk='copilot --disable-builtin-mcps --allow-all --agent ops-talk --model gpt-6.1-terra'"
run claude copilot
check "copilot, the ops-talk alias: ok" "$(has ok "talk, for a talk tab: an alias for copilot --disable-builtin-mcps --allow-all --agent ops-talk")" yes
with_alias=$(exit_of claude copilot)
zshrc "path=($H/.local/bin \$path)" "alias talk='copilot --agent=ops-talk'"
run claude copilot
check "copilot, --agent=ops-talk: ok" "$(has ok "talk, for a talk tab: an alias for copilot --agent=ops-talk")" yes
zshrc "path=($T/other \$path)"
run claude copilot
noted "copilot, no alias, only a talk command" "$TALK_ALIAS (found $T/other/talk)"
check "... with the alias's fix" "$(grep -A1 "^         $TALK_ALIAS" $T/out | grep -c "to set it up: .*alias talk='copilot --disable-builtin-mcps --allow-all --agent ops-talk'")" 1
check "... and the same exit status as with the alias" "$(exit_of claude copilot)" $with_alias
zshrc "path=($H/.local/bin \$path)" "alias talk='copilot --agent ops-coordinator'"
run claude copilot
noted "copilot, an alias for another agent" "$TALK_ALIAS (found an alias for copilot --agent ops-coordinator)"
zshrc "path=($H/.local/bin \$path)" "alias talk='copilot --agent ops-talkx'"
run claude copilot
noted "copilot, ops-talkx" "$TALK_ALIAS"
local_cfg 'VA_AGENT=claude'
zshrc "path=($H/.local/bin \$path)"

print "the session and context tools (specs/copilot-session-tools.md, step 4; decisions 5 and 8)"
# In Copilot mode a note, never counted, on whether ~/.copilot/settings.json turns them on; read only,
# since they are Curtis's to set by hand. In Claude mode no line.
TOOLS_ON="the session and context tools: on in ~/.copilot/settings.json"
TOOLS_OFF="the session and context tools (optional): not all on in ~/.copilot/settings.json, off:"
TOOLS_UNREAD="the session and context tools (optional): not checked, no readable JSON in ~/.copilot/settings.json"
TOOLS_FIX="  fix, by hand (Curtis's, mac/ONBOARDING.md step 8): in ~/.copilot/settings.json set sessionManagementTools' enabled, list, create, message and close, contextManagementTools and subagents.contextManagementTools to true"
fixes() { grep -c "^         $TOOLS_FIX" $T/out }
tools_uncounted() { grep -c '^MISSING.*\(session and context\|settings\.json\)' $T/out }
all_on='{"theme":"dark","sessionManagementTools":{"enabled":true,"list":true,"create":true,"message":true,"close":true},"contextManagementTools":true,"subagents":{"contextManagementTools":true}}'
local_cfg 'VA_AGENT=copilot'
zshrc "path=($H/.local/bin \$path)" "alias coo='copilot --agent ops-coordinator'"
rm -f $H/.copilot/settings.json
run claude copilot
check "no settings.json: not checked" "$(has note "$TOOLS_UNREAD")" yes
check "... with the fix" "$(fixes)" 1
check "... not counted" "$(tools_uncounted)" 0
without=$(exit_of claude copilot)
print -r -- $all_on > $H/.copilot/settings.json
sum=$(cksum < $H/.copilot/settings.json)
run claude copilot
check "all on: the note" "$(has note "$TOOLS_ON")" yes
check "... and no fix" "$(fixes)" 0
check "... and no off line" "$(has note "$TOOLS_OFF")" no
check "... and the same exit status as with none" "$(exit_of claude copilot)" $without
check "... settings.json unchanged" "$(cksum < $H/.copilot/settings.json)" $sum
print -r -- '{"sessionManagementTools":{"enabled":true,"list":true,"create":true,"message":true,"close":false},"contextManagementTools":true}' > $H/.copilot/settings.json
run claude copilot
check "one off and one absent: both named" "$(has note "$TOOLS_OFF sessionManagementTools.close, subagents.contextManagementTools")" yes
check "... with the fix" "$(fixes)" 1
check "... not counted" "$(tools_uncounted)" 0
check "... the same exit status" "$(exit_of claude copilot)" $without
print -r -- '{"sessionManagementTools":true,"contextManagementTools":"true","subagents":{"contextManagementTools":true}}' > $H/.copilot/settings.json
run claude copilot
check "a bare true for the session tools, a string for the context tools: each off" \
  "$(has note "$TOOLS_OFF sessionManagementTools.enabled, sessionManagementTools.list, sessionManagementTools.create, sessionManagementTools.message, sessionManagementTools.close, contextManagementTools")" yes
print -r -- '{"sessionManagementTools":' > $H/.copilot/settings.json
run claude copilot
check "bad JSON: not checked" "$(has note "$TOOLS_UNREAD")" yes
check "... with the fix" "$(fixes)" 1
: > $H/.copilot/settings.json
run claude copilot
check "an empty file: not checked" "$(has note "$TOOLS_UNREAD")" yes
print -r -- $all_on > $H/.copilot/settings.json
local_cfg 'VA_AGENT=claude'
zshrc "path=($H/.local/bin \$path)"
run claude copilot
check "Claude mode: no line" "$(grep -c 'session and context tools' $T/out)" 0
rm -f $H/.copilot/settings.json

print "the listener's agent"
local_cfg 'VA_AGENT=claude'
zshrc "path=($H/.local/bin \$path)"
print 0 > $T/pgrep-exit
rm -f $R/listener-agent
run claude copilot
check "no record: MISSING" "$(has MISSING "the listener runs an agent it didn't record")" yes
check "the fix restarts it" "$(grep -A1 "the listener runs an agent" $T/out | tail -1)" "         fix: restart the listener: /ops-voice stop, then $M/bin/va-start"
print copilot > $R/listener-agent
run claude copilot
check "the other agent: MISSING" "$(has MISSING "the listener runs copilot, not claude")" yes
print claude > $R/listener-agent
run claude copilot
check "the agent in use: ok" "$(has ok "the listener runs claude")" yes
rm -f $T/pgrep-exit
run claude copilot
check "not running: no agent line" "$(grep -c 'the listener runs' $T/out)" 0

print "the speech engines fit the agent"
copilot_block() { local_cfg 'VA_AGENT=copilot' 'if [[ $VA_AGENT == copilot ]]; then' '  VA_SUMMARY_MODEL=gpt-6.1-terra' "$@" 'fi' }
zshrc "alias coo='copilot --agent ops-coordinator'"
copilot_block
run claude copilot
check "Copilot's defaults: no ElevenLabs engine" "$(has MISSING 'speech through ElevenLabs')" no
check "no Scribe" "$(has MISSING 'transcription by Scribe')" no
check "no ElevenLabs voice" "$(has MISSING 'ElevenLabs voices in Copilot mode')" no
copilot_block '  VA_VOICE_DEFAULT_COPILOT=eleven'
run claude copilot
check "the eleven engine" "$(has MISSING 'speech through ElevenLabs in Copilot mode (summary eleven, short eleven)')" yes
check "its fix" "$(grep -A1 'speech through ElevenLabs' $T/out | tail -1)" "         fix: $M/bin/va-engine kokoro"
# This Mac's Copilot mode transcribes with Scribe on purpose (specs/scribe-stt.md D19): no miss.
copilot_block '  VA_STT_ENGINE=scribe-batch'
run claude copilot
check "Scribe v3 batch in Copilot mode: no miss" "$(has MISSING 'transcription by Scribe')" no
check "... and no key: the key's miss names the engine" \
  "$(has MISSING 'ELEVENLABS_API_KEY in ~/.config/voice-actions/env, for VA_STT_ENGINE=scribe-batch')" yes
mkdir -p $H/.config/voice-actions
print -r -- 'ELEVENLABS_API_KEY=made-up' > $H/.config/voice-actions/env
run claude copilot
check "... with the key: ok, naming the model" "$(has ok 'the ElevenLabs key, for Scribe transcription (scribe_v3)')" yes
rm -rf $H/.config
copilot_block "VA_PERSONA_VOICES_COPILOT[gravel]=$V1" "VA_VOICE_FAVORITES_COPILOT=(Heart $V2 say)"
run claude copilot
check "an ElevenLabs favorite and persona voice" "$(has MISSING "ElevenLabs voices in Copilot mode, which local speech can't play: favorites $V2, gravel $V1")" yes
copilot_block 'VA_PERSONA_VOICES_COPILOT[gravel]=Katie' 'VA_VOICE_FAVORITES_COPILOT=(Heart Katie say)'
run claude copilot
check "a replaced name: found as the voice in its place" "$(has MISSING "ElevenLabs voices in Copilot mode, which local speech can't play: favorites $KATIE_NOW, gravel $KATIE_NOW")" yes
local_cfg 'VA_AGENT=claude' "VA_PERSONA_VOICES_CLAUDE[gravel]=$V1" 'VA_STT_ENGINE=scribe'
zshrc "path=($H/.local/bin \$path)"
run claude copilot
check "Claude mode: ElevenLabs and Scribe fit" "$(grep -c 'in Copilot mode' $T/out)" 0

print "the Inworld key (specs/inworld-fallback.md): optional, a note either way"
mkdir -p $H/.config/voice-actions
print -r -- 'ELEVENLABS_API_KEY=made-up' > $H/.config/voice-actions/env
run claude copilot
check "no key: a note" "$(has note 'no INWORLD_API_KEY (optional): ElevenLabs falls back to Kokoro, then say')" yes
check "never MISSING" "$(has MISSING 'INWORLD')" no
print -r -- 'ELEVENLABS_API_KEY=made-up'$'\n''INWORLD_API_KEY=made-up' > $H/.config/voice-actions/env
run claude copilot
check "a key: a note naming the model and voice" "$(has note 'the Inworld key: ElevenLabs falls back to Inworld (inworld-tts-2, Sienna), then Kokoro')" yes
check "not MISSING either" "$(has MISSING 'Inworld')" no
local_cfg 'VA_AGENT=claude' 'VA_VOICE_DEFAULT_CLAUDE=inworld'
run claude copilot
check "the inworld engine with its key: ok" "$(has ok 'the Inworld key (inworld-tts-2, Sienna)')" yes
check "no ElevenLabs key line for it" "$(grep -c 'ELEVENLABS_API_KEY' $T/out)" 0
print -r -- 'ELEVENLABS_API_KEY=made-up' > $H/.config/voice-actions/env
run claude copilot
check "the inworld engine with no Inworld key: MISSING, with the fix" \
  "$(has MISSING 'INWORLD_API_KEY in ~/.config/voice-actions/env, for the inworld engine')" yes
copilot_block
run claude copilot
check "the kokoro engine: no Inworld line" "$(grep -c 'Inworld\|INWORLD' $T/out)" 0
rm -rf $H/.config
local_cfg 'VA_AGENT=claude' "VA_PERSONA_VOICES_CLAUDE[gravel]=$V1" 'VA_STT_ENGINE=scribe'

print "the voice catalog (specs/voice-catalog.md, Expected outcome 6)"
run claude copilot
check "read: ok, with the default" "$(has ok "the voice catalog: ")" yes
check "its default is the first offered" "$(has ok "$V1 the default")" yes
mv $T/repo/shared/voices.txt $T/voices.held
check "sourcing config.sh without it: no output" "$(/bin/zsh -fc "source $M/config.sh" 2>&1)" ""
/bin/zsh -fc "source $M/config.sh" >/dev/null 2>&1; check "and exit 0" $? 0
run claude copilot
check "missing: MISSING" "$(has MISSING "the voice catalog $T/repo/shared/voices.txt (unreadable, or no offered voice)")" yes
check "its fix" "$(grep -A1 'the voice catalog' $T/out | tail -1)" "         fix: git -C $T/repo restore shared/voices.txt"
print -r -- '# no voices' > $T/repo/shared/voices.txt
run claude copilot
check "no offered voice: MISSING" "$(has MISSING 'the voice catalog')" yes
mv -f $T/voices.held $T/repo/shared/voices.txt

print "the Kokoro server fits the engines"
copilot_block
rm -f $T/kokoro-state
zshrc "alias coo='copilot --agent ops-coordinator'"
run claude copilot
check "kokoro, the server stopped" "$(has MISSING "the Kokoro server isn't running")" yes
check "its fix" "$(grep -A1 "the Kokoro server isn't running" $T/out | tail -1)" "         fix: $M/bin/va-tts-server start"
print running > $T/kokoro-state
run claude copilot
check "kokoro, the server running" "$(has ok 'the Kokoro server: running')" yes
local_cfg 'VA_AGENT=claude'
zshrc "path=($H/.local/bin \$path)"
run claude copilot
check "eleven, the server running: a note" "$(has note "the Kokoro server is running: not needed in this mode; the listener's next start stops it")" yes
check "not counted" "$(has MISSING 'Kokoro server')" no
mkdir -p $R; print -r -- $(( $(date +%s) + 300 )) > $R/eleven-trouble   # the ElevenLabs trouble window open (AO-33)
run claude copilot
check "eleven, the server running in the trouble window: kept" "$(has note "the Kokoro server is running: kept for the ElevenLabs trouble window until ")" yes
rm -f $R/eleven-trouble $T/kokoro-state
run claude copilot
check "eleven, the server stopped: nothing" "$(grep -c 'Kokoro server' $T/out)" 0

print "the stall watchdog (specs/archive/copilot-stall-watchdog.md)"
copilot_block
run claude copilot
check "Copilot mode, running: ok" "$(has ok 'the stall watchdog is running')" yes
mv $R/watchdog.pid $T/watchdog.pid.saved
run claude copilot
check "Copilot mode, no pid file: MISSING" "$(has MISSING "the stall watchdog isn't running")" yes
check "its fix" "$(grep -A1 "the stall watchdog isn't running" $T/out | tail -1)" "         fix: $M/bin/va-start"
print $$ > $R/watchdog.pid
run claude copilot
check "a pid that isn't the watchdog's: MISSING" "$(has MISSING "the stall watchdog isn't running")" yes
mv $T/watchdog.pid.saved $R/watchdog.pid
local_cfg 'VA_AGENT=claude'
run claude copilot
check "Claude mode: no line" "$(grep -c 'stall watchdog' $T/out)" 0

print "va-start stops a Kokoro server the mode doesn't need"
rm -rf $M/build
start() { rm -f $T/tts-calls; PATH=$T/stubs:/usr/bin:/bin:/usr/sbin:/sbin $M/bin/va-start > $T/out 2>&1; print -r -- $? }
local_cfg 'VA_AGENT=claude'
check "eleven: exits at the build check" "$(start)" 1
check "it says so" "$(<$T/out)" "va-start: not built; run mac/bin/build"
check "eleven: the server stopped" "$(<$T/tts-calls)" stop
local_cfg 'VA_AGENT=claude' 'VA_VOICE_DEFAULT_CLAUDE=say'
start >/dev/null
check "say: the server stopped" "$(<$T/tts-calls)" stop
copilot_block
start >/dev/null
# va-start runs the start in the background: wait for its call, so it can't land in the next case.
for i in {1..30}; do grep -q start $T/tts-calls 2>/dev/null && break; sleep 0.1; done
check "kokoro: the server started" "$(cat $T/tts-calls 2>/dev/null)" start
check "kokoro: no stop" "$(grep -c stop $T/tts-calls 2>/dev/null)" 0
local_cfg 'VA_AGENT=claude'
print 0 > $T/pgrep-exit
check "the listener running: running" "$(start; cat $T/out)" $'0\nrunning'
check "and no server call" "$(cat $T/tts-calls 2>/dev/null)" ""
rm -f $T/pgrep-exit

print "va-start starts the stall watchdog in Copilot mode, ahead of every exit"
starts() {  # starts <case>: wait up to 5 s for that case's start; print how many there were
  local i
  for i in {1..50}; do grep -qx "start $1" $T/watchdog-starts 2>/dev/null && break; sleep 0.1; done
  grep -cx "start $1" $T/watchdog-starts 2>/dev/null
}
local_cfg 'VA_AGENT=claude' 'VA_WATCHDOG_POLL_S=11'
start >/dev/null
local_cfg 'VA_AGENT=copilot' 'VA_WATCHDOG_POLL_S=12'
check "Copilot mode, not built: exits at the build check" "$(start)" 1
check "and started it first, once" "$(starts 12)" 1
print 0 > $T/pgrep-exit
local_cfg 'VA_AGENT=copilot' 'VA_WATCHDOG_POLL_S=13'
check "Copilot mode, the listener running: running" "$(start; cat $T/out)" $'0\nrunning'
check "and started it too, once" "$(starts 13)" 1
check "Claude mode: never started" "$(grep -cx 'start 11' $T/watchdog-starts)" 0
rm -f $T/pgrep-exit $T/watchdog-starts

print "va-listen records the agent"
mkdir -p $M/build/release
print -r -- '#!/bin/zsh -f
print -r -- "ran $*"' > $M/build/release/va-listen; chmod +x $M/build/release/va-listen
rm -f $R/listener-agent
local_cfg 'VA_AGENT=copilot'
check "with no arguments, it runs" "$(PATH=/usr/bin:/bin $M/bin/va-listen)" "ran "
check "and writes listener-agent" "$(<$R/listener-agent)" copilot
local_cfg 'VA_AGENT=claude'
check "with arguments, it runs" "$(PATH=/usr/bin:/bin $M/bin/va-listen --suggestion s)" "ran --suggestion s"
check "and leaves listener-agent alone" "$(<$R/listener-agent)" copilot
rm -rf $M/build

print "the last update (specs/archive/mac-updates.md, step 3)"
# The copy as a git repo, with two commits: the older one plays the last finished update.
gitc() { GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@x.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@x.invalid GIT_CONFIG_NOSYSTEM=1 git -C $T/repo "$@" }
print -rl -- mac/run/ mac/config.local.sh mac/build/ > $T/repo/.gitignore
gitc init -q -b main && gitc add -A && gitc commit -q -m one && old=$(gitc rev-parse HEAD)
gitc commit -q --allow-empty -m two && new=$(gitc rev-parse HEAD)
for agent in claude copilot; do
  local_cfg "VA_AGENT=$agent"
  run claude copilot
  check "$agent, not a pull-only clone: no line" "$(grep -c 'last update\|no update recorded\|the clone is at' $T/out)" 0
  local_cfg "VA_AGENT=$agent" 'VA_PULL_ONLY=1'
  run claude copilot
  check "$agent, no ref: a note" "$(has note "no update recorded; the first $M/bin/va-update apply records one")" yes
  gitc update-ref refs/va/installed $new
  run claude copilot
  check "$agent, the ref at HEAD: ok" "$(has ok "the last update: voice-actions ${new[1,7]}")" yes
  gitc update-ref refs/va/installed $old
  run claude copilot
  check "$agent, an older ref: the whole MISSING line" "$(grep '^MISSING  the clone is at' $T/out)" "MISSING  the clone is at ${new[1,7]}, the last finished update at ${old[1,7]}"
  check "$agent, its fix" "$(grep -A1 'the clone is at' $T/out | tail -1)" "         fix: $M/bin/va-update, then $M/bin/va-update apply"
  VA_INSTALLING=$new run claude copilot
  check "$agent, VA_INSTALLING at HEAD over an older ref: ok" "$(has ok "the last update: voice-actions ${new[1,7]}")" yes
  gitc update-ref refs/va/installed $new
  VA_INSTALLING=$old run claude copilot
  check "$agent, VA_INSTALLING older than HEAD: the whole MISSING line" "$(grep '^MISSING  the clone is at' $T/out)" "MISSING  the clone is at ${new[1,7]}, the last finished update at ${old[1,7]}"
  gitc update-ref -d refs/va/installed
done

print "Claude Code's hooks: the fix is /ops-voice setup hooks (specs/shared-claude-catalog.md, step 7)"
local_cfg 'VA_AGENT=claude'
zshrc "path=($H/.local/bin \$path)"
print -r -- '{}' > $H/.claude/settings.json
run claude copilot
check "the fix line" "$(grep -A1 'Claude Code hooks missing or different' $T/out | tail -1)" \
  "         fix: run /ops-voice setup hooks in a Claude Code session (until the ops-voice link exists, ask it to read $M/ops-voice/SKILL.md and follow its \"Claude Code hooks\"), which shows the change to ~/.claude/settings.json and writes it after your yes"
claude_hooks

print "the shared Claude catalog: a note, never counted (specs/shared-claude-catalog.md, step 14)"
rm -f $T/agent-home-args-claude $T/agent-home-exit-claude $T/agent-home-lines-claude
uncounted() { grep -c '^MISSING.*\(ops-\|catalog\|agent-home\|Claude tree\|claude-config\)' $T/out }
cloner="the Claude catalog (mac/agent-home/claude/) is a distribution copy of Curtis's coordinator files; to install it if wanted: /ops-voice setup catalog in a Claude Code session (until the ops-voice link exists, ask it to read $M/ops-voice/catalog.md and follow it)"
not_run() { [[ -e $T/agent-home-args-claude ]] && print run || print "not run" }
cg() { git -C $H/.claude -c user.name=test -c user.email=test@example.invalid "$@" }
# A scratch claude-config with one commit, and the copy's tree, committed with a trailer naming it.
mkdir -p $T/cc && git -C $T/cc init -q -b main
git -C $T/cc -c user.name=test -c user.email=test@example.invalid commit -q --allow-empty -m seed
seed=$(git -C $T/cc rev-parse HEAD)
mkdir -p $M/agent-home/claude && print -r -- made-up > $M/agent-home/claude/CLAUDE.md
gitc add mac/agent-home && gitc commit -q -m "a tree with no trailer"
run claude copilot
check "no trailer in the checkout: the cloner's note" "$(has note "$cloner")" yes
check "va-agent-home claude not run" "$(not_run)" "not run"
print -r -- changed > $M/agent-home/claude/CLAUDE.md
gitc add mac/agent-home && gitc commit -q -m "the tree exported" -m "Claude-config: $seed"
run claude copilot
check "~/.claude not a git repo: the cloner's note" "$(has note "$cloner")" yes
check "not run" "$(not_run)" "not run"
check "nothing counted" "$(uncounted)" 0
cg init -q -b main && cg commit -q --allow-empty -m "a cloner's own"
run claude copilot
check "a repo without the trailer's commit: the cloner's note" "$(has note "$cloner")" yes
check "still not run" "$(not_run)" "not run"
check "nothing counted there" "$(uncounted)" 0
rm -rf $H/.claude/.git
git clone -q $T/cc $T/cc-clone && mv $T/cc-clone/.git $H/.claude/.git && rm -rf $T/cc-clone
cg commit -q --allow-empty -m "a later commit"
short=$(cg rev-parse --short HEAD)
run claude copilot
check "claude-config, current: a note" "$(has note "the Claude tree: current with claude-config $short")" yes
check "va-agent-home claude --check on ~/.claude" "$(<$T/agent-home-args-claude)" "claude --check --target $H/.claude"
check "no cloner's note" "$(has note "$cloner")" no
check "not an ok line" "$(has ok "the Claude tree")" no
print 1 > $T/agent-home-exit-claude
run claude copilot
check "behind: a note" "$(has note "mac/agent-home/claude/ is behind or differs from claude-config $short (not counted):")" yes
check "va-agent-home's line shown" "$(has note '  behind: skills/ops-coordinator/SKILL.md')" yes
check "its fix" "$(grep -A2 'mac/agent-home/claude/ is behind or differs' $T/out | tail -1)" \
  "         fix: $M/bin/va-agent-home claude, then read the staged diff and commit it (mac/agent-home/README.md)"
check "behind: nothing counted" "$(uncounted)" 0
print -rl -- 'edited in the tree: skills/ops-spec/create.md' 'behind: l2' 'behind: l3' 'behind: l4' 'behind: l5' \
  'behind: l6' 'behind: l7' > $T/agent-home-lines-claude
run claude copilot
check "edited in the tree: shown" "$(has note '  edited in the tree: skills/ops-spec/create.md')" yes
check "the fifth line shown" "$(has note '  behind: l5')" yes
check "the sixth not" "$(has note '  behind: l6')" no
check "edited in the tree: nothing counted" "$(uncounted)" 0
local_cfg 'VA_AGENT=copilot'
zshrc "alias coo='copilot --agent ops-coordinator'"
run claude copilot
check "Copilot mode: the same note" "$(has note "mac/agent-home/claude/ is behind or differs from claude-config $short (not counted):")" yes
check "Copilot mode: nothing counted" "$(uncounted)" 0
rm -rf $H/.claude/.git $T/agent-home-exit-claude $T/agent-home-lines-claude $T/cc $M/agent-home

print "COPILOT_HOME"
local_cfg 'VA_AGENT=copilot'
print -r -- '{}' > $H/.copilot/hooks/voice.json   # ~/.copilot's stale, the other home's current
mkdir -p $T/ch2/hooks; PATH=/usr/bin:/bin $M/bin/va-hooks copilot > $T/ch2/hooks/voice.json
mkdir -p $T/ch2/agents; print -r -- "---" > $T/ch2/agents/ops-other.agent.md
rm -f $T/agent-home-exit-copilot
COPILOT_HOME=$T/ch2 run copilot
check "the hooks file read from COPILOT_HOME" "$(has ok "the Copilot hooks file: current")" yes
check "va-agent-home --check on it" "$(<$T/agent-home-args-copilot)" "copilot --check --target $T/ch2"
check "the Copilot install line names it" "$(has ok "the Copilot install in $T/ch2: current")" yes
check "the delegate agents from it" "$(has ok "the coordinator's delegate agents: ops-other")" yes
print -r -- $all_on > $H/.copilot/settings.json   # ~/.copilot's all on, the other home has none
COPILOT_HOME=$T/ch2 run copilot
check "the session and context tools read from it" "$(has note "the session and context tools (optional): not checked, no readable JSON in $T/ch2/settings.json")" yes
rm -f $H/.copilot/settings.json
rm -f $T/ch2/hooks/voice.json
COPILOT_HOME=$T/ch2 run copilot
check "absent there: MISSING naming it" "$(has MISSING "the Copilot hooks file $T/ch2/hooks/voice.json: not installed")" yes
check "its fix writes there" "$(grep -A1 "the Copilot hooks file $T/ch2" $T/out | tail -1)" "         fix: mkdir -p $T/ch2/hooks && $M/bin/va-hooks copilot > $T/ch2/hooks/voice.json, then restart open Copilot sessions"
check "the ops-voice link looked for there" "$(has MISSING "the ops-voice link $T/ch2/skills/ops-voice: missing")" yes

print "the ops-voice links (specs/agent-names-and-home.md, step 4)"
local_cfg 'VA_AGENT=claude'
zshrc "path=($H/.local/bin \$path)"
copilot_hooks; claude_hooks; voice_links
run claude copilot
check "Claude's right: ok" "$(has ok "the ops-voice link ~/.claude/skills/ops-voice: $M/ops-voice")" yes
check "Copilot's right: a note" "$(has note "the ops-voice link ~/.copilot/skills/ops-voice: $M/ops-voice (the other agent's)")" yes
rm $H/.claude/skills/ops-voice
run claude copilot
check "Claude's missing: MISSING" "$(has MISSING "the ops-voice link ~/.claude/skills/ops-voice: missing")" yes
check "its fix reads catalog.md by path" "$(grep -A1 'the ops-voice link ~/.claude/skills/ops-voice: missing' $T/out | tail -1)" \
  "         fix: in a Claude Code session, read $M/ops-voice/catalog.md and run its part \"The ops-voice link\" (once linked, /ops-voice setup catalog runs it)"
ln -s $T/gone $H/.claude/skills/ops-voice
run claude copilot
check "Claude's broken: MISSING" "$(has MISSING "the ops-voice link ~/.claude/skills/ops-voice is broken (to $T/gone)")" yes
mkdir -p $T/other/mac/ops-voice; print -r -- x > $T/other/mac/ops-voice/SKILL.md
ln -sfn $T/other/mac/ops-voice $H/.claude/skills/ops-voice
run claude copilot
check "Claude's elsewhere: MISSING" "$(has MISSING "the ops-voice link ~/.claude/skills/ops-voice points at $T/other/mac/ops-voice, not $M/ops-voice")" yes
rm $H/.claude/skills/ops-voice; mkdir $H/.claude/skills/ops-voice
run claude copilot
check "Claude's a folder: MISSING" "$(has MISSING "~/.claude/skills/ops-voice is not a link to $M/ops-voice")" yes
rmdir $H/.claude/skills/ops-voice; voice_links
rm $H/.copilot/skills/ops-voice
run claude copilot
check "Copilot's missing in Claude mode: a note" "$(has note "the ops-voice link ~/.copilot/skills/ops-voice: missing (the other agent's, not counted)")" yes
check "with its fix" "$(grep -A1 'the ops-voice link ~/.copilot/skills/ops-voice: missing' $T/out | tail -1)" \
  "         fix: $M/bin/va-agent-home copilot, from the main checkout"
check "nothing counted for it" "$(grep -c '^MISSING.*ops-voice' $T/out)" 0
local_cfg 'VA_AGENT=copilot'
zshrc "alias coo='copilot --agent ops-coordinator'"
run claude copilot
check "Copilot's missing in Copilot mode: MISSING" "$(has MISSING "the ops-voice link ~/.copilot/skills/ops-voice: missing")" yes
voice_links

print "the agents this Mac installs (VA_INSTALL_AGENTS, decision 26)"
local_cfg 'VA_AGENT=claude'
zshrc "path=($H/.local/bin \$path)"
run claude copilot
check "no line: how to record it" "$(has note "the agents this Mac installs aren't recorded: add VA_INSTALL_AGENTS=")" yes
local_cfg 'VA_AGENT=claude' 'VA_INSTALL_AGENTS=(claude)'
rm $H/.copilot/skills/ops-voice
run claude copilot
check "recorded: no such note" "$(has note "aren't recorded")" no
check "Copilot not chosen: a note" "$(has note "Copilot CLI isn't among this Mac's agents (VA_INSTALL_AGENTS=(claude)), so its installs aren't checked")" yes
check "no Copilot line" "$(grep -c 'Copilot install\|Copilot hooks\|copilot/skills/ops-voice\|delegate agents' $T/out)" 0
check "Claude's still checked" "$(has ok "the ops-voice link ~/.claude/skills/ops-voice")" yes
local_cfg 'VA_AGENT=claude' 'VA_INSTALL_AGENTS=(claude copilot)'
run claude
check "both chosen: Copilot checked off the PATH" "$(has note "the ops-voice link ~/.copilot/skills/ops-voice: missing (the other agent's, not counted)")" yes
local_cfg 'VA_AGENT=copilot' 'VA_INSTALL_AGENTS=(copilot)'
zshrc "alias coo='copilot --agent ops-coordinator'"
voice_links
run claude copilot
check "Claude not chosen: a note" "$(has note "Claude Code isn't among this Mac's agents (VA_INSTALL_AGENTS=(copilot)), so its installs aren't checked")" yes
check "no Claude line" "$(grep -c 'Claude Code hooks\|claude/skills/ops-voice\|Claude catalog\|Claude tree' $T/out)" 0

print "skill-name collisions (decision 26): a note, never counted"
local_cfg 'VA_AGENT=claude' 'VA_INSTALL_AGENTS=(claude copilot)'
zshrc "path=($H/.local/bin \$path)"
HM=$T/the-home
mkdir -p $HM $H/.claude/skills/ops-commit $H/.copilot/skills/ops-spec $H/r1/.claude/skills/ops-commit \
  $H/r1/.github/skills/ops-spec $H/r2/.claude/skills/both $H/r2/.github/skills/both $H/r3/.claude/skills/own
print -r -- "{\"home\": \"$HM\"}" > $H/.claude/home.json
print -r -- '{"projects": [{"id": "r1", "path": "$HOME/r1"}, {"id": "r2", "path": "$HOME/r2"}, {"id": "r3", "path": "$HOME/r3"}, {"id": "gone", "path": "$HOME/nowhere"}]}' > $HM/projects.json
run claude copilot
check "a repo skill named like a Claude user skill" "$(has note "  r1's .claude/skills/ops-commit is named like ~/.claude/skills/ops-commit; the repo's wins there")" yes
check "a repo skill named like a Copilot user skill" "$(has note "  r1's .github/skills/ops-spec is named like ~/.copilot/skills/ops-spec; the repo's wins there")" yes
check "one name in both folders" "$(has note "  r2 has both in both .claude/skills/ and .github/skills/")" yes
check "an own name: no line" "$(grep -c "skills/own" $T/out)" 0
check "never counted" "$(grep -c '^MISSING.*\(collision\|skills/\(ops-commit\|ops-spec\|both\)\)' $T/out)" 0
local_cfg 'VA_AGENT=claude' 'VA_INSTALL_AGENTS=(claude)'
run claude copilot
check "Copilot not chosen: its user skills not compared" "$(has note "r1's .github/skills/ops-spec")" no
rm -rf $H/r1 $H/r2
run claude copilot
check "none" "$(has note "no skill-name collisions in the repos $HM/projects.json maps")" yes
rm -rf $H/r3 $H/.claude/skills/ops-commit $H/.copilot/skills/ops-spec $H/.claude/home.json $HM

print "the home and the queue's repo map (specs/agent-names-and-home.md, step 10)"
local_cfg 'VA_AGENT=claude' 'VA_INSTALL_AGENTS=(claude copilot)'
run claude copilot
check "no home file: a note" "$(has note "no home file ($H/.claude/home.json), so no coordinator queue here")" yes
check "not counted" "$(grep -c '^MISSING.*\(the home \|home file\)' $T/out)" 0
HM=$T/the-home
print -r -- "{\"home\": \"$HM\"}" > $H/.claude/home.json
run claude copilot
check "a home that doesn't exist: MISSING" "$(has MISSING "the home $HM, which $H/.claude/home.json names, doesn't exist")" yes
check "its fix names the home part" "$(grep -A1 "the home $HM, which" $T/out | tail -1)" \
  "         fix: $M/bin/va-agent-home home --agent claude --home <path> (mac/agent-home/README.md, \"The home part\"), or point $H/.claude/home.json at the home"
mkdir -p $HM
run claude copilot
check "a folder that isn't a repo: MISSING" "$(has MISSING "the home $HM, which $H/.claude/home.json names, isn't a git repo's top")" yes
git -C $HM init -q -b main
run claude copilot
check "a git repo: ok" "$(has ok "the home: $HM")" yes
mkdir -p $H/r1
print -rl -- '# Work queue' '' '## Todo' '' '| ID | Title | Repo | Spec | Blocked by | Owner | Added | Note |' '|---|---|---|---|---|---|---|---|' \
  '| VA-1 | Old | voice-actions | [old](../voice-actions/specs/old.md) | | | 2026-11-20 | |' \
  '| VA-2 | New | r1 | specs/new.md | | | 2026-11-20 | |' \
  '| VA-3 | Unmapped | r2 | specs/other.md | | | 2026-11-20 | |' \
  '| AO-4 | No spec | r3 | | | | 2026-11-20 | |' '' '## Done' '' '| ID | Title | Spec | Repo |' '|---|---|---|---|' \
  '| VA-5 | Elsewhere | specs/x.md | r4 |' > $HM/QUEUE.md
run claude copilot
check "new-form rows with no projects.json: a note" "$(has note "no $HM/projects.json, the repo map, so the queue's repos aren't checked")" yes
check "not counted (a home from before the map, an older home)" "$(grep -c '^MISSING.*projects.json' $T/out)" 0
check "the old form: a note" "$(has note "1 queue rows link their spec in the old form")" yes
print -r -- '{"projects": [{"id": "r1", "path": "$HOME/r1"}, {"id": "r4", "path": "$HOME/r4"}, {"id": "r3", "path": "$HOME/nowhere"}]}' > $HM/projects.json
run claude copilot
check "a mapped repo that exists: ok" "$(has ok 'the queue'"'"'s repo r1: $HOME/r1')" yes
check "a repo the map lacks: MISSING" "$(has MISSING "the queue names the repo r2, which $HM/projects.json doesn't map")" yes
check "its fix" "$(grep -A1 'the queue names the repo r2' $T/out | tail -1)" "         fix: add {\"id\": \"r2\", \"path\": \"\$HOME/<its folder>\"} to its projects"
check "a mapped path that doesn't exist, columns in another order: MISSING" "$(has MISSING "$HM/projects.json maps r4 to \$HOME/r4, which doesn't exist")" yes
check "a row with no spec isn't checked" "$(grep -c 'repo r3' $T/out)" 0
check "the old form's repo isn't checked" "$(grep -c "repo voice-actions" $T/out)" 0
rm -rf $HM $H/r1 $H/.claude/home.json

print "Copilot's home file at its fd- path, before an install copies it (specs/one-instruction-set.md, decision 15)"
local_cfg 'VA_AGENT=copilot' 'VA_SUMMARY_MODEL=gpt-6.1-terra' 'VA_INSTALL_AGENTS=(claude copilot)'
HM=$T/the-old-home; mkdir -p $HM $H/.copilot/skills/fd-coordinator; git -C $HM init -q -b main
print -r -- "{\"home\": \"$HM\"}" > $H/.copilot/skills/fd-coordinator/personal-home.json
run claude copilot
check "only the fd- file: its home is read" "$(has ok "the home: $HM")" yes
HN=$T/the-new-home; mkdir -p $HN $H/.copilot/skills/ops-coordinator; git -C $HN init -q -b main
print -r -- "{\"home\": \"$HN\"}" > $H/.copilot/skills/ops-coordinator/personal-home.json
run claude copilot
check "both: the ops- one wins" "$(has ok "the home: $HN") $(has ok "the home: $HM")" "yes no"
rm -rf $HM $HN $H/.copilot/skills/fd-coordinator $H/.copilot/skills/ops-coordinator

print "rg, for the knowledge skills' reads: a note, never counted (specs/knowledge-management.md, step 9)"
run claude copilot
check "not on the PATH: a MISSING note" "$(has note 'MISSING rg, for the knowledge skills'"'"' reads (not counted)')" yes
check "its fix" "$(grep -A1 'MISSING rg' $T/out | tail -1)" "           fix: brew install ripgrep"
check "not counted" "$(grep -c '^MISSING  rg' $T/out)" 0
missing_without=$(grep -c '^MISSING' $T/out)
mkdir -p $T/rg-bin; print -r -- '#!/bin/zsh -f' > $T/rg-bin/rg; chmod +x $T/rg-bin/rg
run claude copilot rg
check "on the PATH: a note" "$(has note "rg, for the knowledge skills' reads: on the PATH")" yes
check "no MISSING rg note" "$(grep -c 'MISSING rg' $T/out)" 0
check "the count the same either way" "$(grep -c '^MISSING' $T/out)" $missing_without

print "the speaker guard: a note while run/speaker-guard exists, never counted (specs/controller-lock.md, step 5)"
run claude copilot
check "no guard file: no note" "$(grep -c 'speaker guard' $T/out)" 0
missing_without=$(grep -c '^MISSING' $T/out)
print -r -- '{"pid":1}' > $R/speaker-guard
run claude copilot
check "a note" "$(has note "the speaker guard is on ($R/speaker-guard)")" yes
check "not MISSING" "$(has MISSING 'speaker guard')" no
check "the count the same" "$(grep -c '^MISSING' $T/out)" $missing_without
rm -f $R/speaker-guard

print "$pass passed, $fail failed"
(( fail == 0 ))
