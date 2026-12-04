---
name: ops-voice
description: Start, stop or check the Mac voice listener, which lets the 8BitDo controller send spoken prompts to Claude Code or Copilot CLI sessions in Supacode tabs, turn voice on or off for every tab, switch the speaking voice (ElevenLabs, Inworld, Kokoro or the system voice), set the voice up on a new Mac, and install or update the Claude Code voice hooks in ~/.claude/settings.json. Use when the user runs /ops-voice or asks to start, stop or check voice or the listener, to turn voice on or off, to switch the voice engine, to set up, install or onboard the voice on this Mac, to install or update the Claude Code hooks (/ops-voice setup hooks), or to install or update the coordinator workflow's Claude Code files (/ops-voice setup catalog).
---

# Voice listener

Run the listener for the user, so they never type its command. The argument is `start` (the default), `stop`, `status`, `on`, `off`, `engine [eleven|inworld|kokoro|say]`, `setup`, `setup hooks` or `setup catalog`. `mac/README.md` explains the system.

All paths are under `mac/` in the repo's main checkout, never a worktree's: the installed hooks and the running listener use the main checkout's `mac/run/`, so a listener built or started from a worktree would hear the controller and find none of their files.

This skill works from any repo's tab: it is a user-level skill on both agents, `~/.claude/skills/ops-voice` and `~/.copilot/skills/ops-voice`, each a link to `mac/ops-voice/` in the voice-actions main checkout (`specs/agent-names-and-home.md`, decisions 12 and 14). So find the repo from this file, never from the folder the session runs in: `M`, the `mac/` folder, is the parent of the folder this file really lives in, `M=$(cd "$(dirname "$(realpath <this SKILL.md's path>)")/.." && pwd -P)`, and `$M/bin/va-check` must exist. Before the link exists (a new Mac's first setup), the session reads this file from the clone by its path, `<clone>/mac/ops-voice/SKILL.md`, and the same command finds the clone. If that `M` is in a worktree (`git -C "$M" rev-parse --path-format=absolute --git-common-dir` isn't `$M/../.git`), use the parent folder of that common dir as the main checkout instead.

Call `bin/va-stop`, `bin/build` and `bin/va-start` by that main checkout's `mac/` path written out literally, such as `/Users/<you>/<repo>/mac/bin/va-stop`: never through `$M`, a `cd` and a relative path, `zsh` in front, a `VAR=…` prefix or an extra argument, and one script per call, chained only with commands that are themselves allowed. Claude Code's permission allow rules match the command's literal text, so a rule for each of the three lets a coordinator run them on a relayed approval.

## start

The listener normally starts by itself: a SessionStart hook runs `bin/va-start` whenever a Claude Code session opens in a Supacode tab. Use this when it was stopped or didn't start.

1. If `build/release/va-listen` is missing or older than a file in `listener/Sources`, stop any running listener (see stop) and run `<main checkout>/mac/bin/build`.
2. Run `<main checkout>/mac/bin/va-start`. It prints `running` if a listener is already up and `started` if it launched one. The listener is detached, so it keeps running after this session ends; do not use `run_in_background`.
3. Wait up to 5 s for a new `"event":"connected"` line at the end of `run/listener.log`.
   - With one, tell the user it is listening, and give the buttons in one line: hold A to speak to the tab in front and double tap it to hear that tab's status, hold Y to start a new one and double tap it to ask the tab in front whether its work is done and it can be closed, the D-pad's left and right to go round the tabs of every worktree, right most recent first and left oldest first (up and down switch the window's pages, and on its reply page left and right scroll the reply instead, right up and left down), tap Start, say a command (clear, copy, restart, rename, model, effort) and tap again, press L for the next tab with a waiting summary, double tap it to hear the name of the tab in front, or hold it to close that tab, hold B for yes (it allows a request, or with none says yes, proceed), double tap it to ask what's open and what's next and tap it to play: resume a paused summary, skip a playing one 5 s ahead, or with neither play the last one from its start, hold X for no (it denies a request, or with none asks for the last reply again in more detail), double tap it for a short recap and tap it to pause a summary, go 10 s back while paused, or with neither leave the last one paused 10 s before its end, and press it during an A, Y or Start take to drop the take, for B, hold R to accept Claude Code's suggested reply or go with its recommendation and double tap it to ask for one, tap Select for the next persona, in its own voice, and double tap it for the next favorite voice, which that persona keeps.
   - Without one, the controller is asleep or not paired (Start wakes it). Say so and leave the listener running; it picks the controller up when it connects.

## stop

Run `<main checkout>/mac/bin/va-stop`. It stops the keep-alive loop `va-keep` first, so a listener between a crash and its restart isn't started again, then the listener, each by pid, found by its exact command line (never `pkill -f`, which also kills any session whose command line mentions them). On a Copilot Mac it also stops the stall watchdog, `bin/va-watchdog`, by the pid in `run/watchdog.pid`. It prints `stopped` or `not running`, and exits 1 if any of them is still running 2 s later. Tell the user it will start again with the next Claude Code session opened in Supacode, or on a Copilot Mac with the next Copilot tab, which starts the watchdog too.

## status

Say whether it is running (`pgrep -f 'build/release/va-listen$'`), give the voice switch's state (`bin/va-voice status`), and show the last three lines of `run/listener.log`. On a Copilot Mac, also say whether the stall watchdog runs: `bin/va-check` prints its line, "the stall watchdog is running" or MISSING. Mention any `warned` lines in today's `run/watchdog.log`, giving only the tab and time, since the log holds nothing more. If `listener.log` has `"event":"restarted"` lines today, say how many: each is a crash the loop recovered from.

## on

Run `bin/va-voice on`. Tell the user every Supacode tab is now a voice tab, typed or spoken, in any worktree: summaries and permission requests are spoken until `/ops-voice off` (or Start and "voice off" on the controller). It doesn't need the listener, but B and X answer requests only while it runs.

## off

Run `bin/va-voice off`. Tell the user all voice is off: the switch and every tab's voice mark are gone, so no tab speaks until A, Start, R, B or X gives one a mark again or voice is turned on. Summaries already waiting are kept for the D-pad and L.

## engine

`/ops-voice engine eleven|inworld|kokoro|say` runs `bin/va-engine <name>`, which switches the voice for every speech from the next one, with no restart, by writing the agent in use's `VA_VOICE_DEFAULT_CLAUDE` or `VA_VOICE_DEFAULT_COPILOT` line in `mac/config.local.sh` (where the ElevenLabs and Kokoro voices and the persona are set too, per agent: `mac/README.md`, Settings, "Per agent"). Change the engine with this command, never by editing a plain `VA_VOICE_DEFAULT=` line, which would decide both agents' modes. `kokoro` starts the local Kokoro server and waits until it is warm, up to about 5 s; `eleven` (ElevenLabs), `inworld` (Inworld TTS-2 in `VA_INWORLD_VOICE`, Sienna; it needs `INWORLD_API_KEY` in the keys file, `specs/inworld-fallback.md` step 13) and `say` (the system voice) stop it, except while the ElevenLabs trouble window is open (`mac/run/eleven-trouble`, AO-33), when they leave it running and print "kept for the ElevenLabs trouble window". Tell the user the engine and the server state it prints. `/ops-voice engine` with no name runs `bin/va-engine status`. A speech whose engine fails falls back: ElevenLabs to Inworld (with its key), then Kokoro (once its server is up, which the first failure starts); Inworld to Kokoro; and Kokoro to the system voice. To pick Sienna by name, as a Select double tap does, run `bin/va-favorite Sienna`, which sets the Inworld voice and the engine.

## setup

Take the user through `mac/ONBOARDING.md` on a Mac that doesn't have the voice yet. That file has every step, its command and how it is checked; follow it rather than your own idea of the install.

1. Read `mac/ONBOARDING.md`, then run `bin/va-check`. It installs and starts nothing. Tell the user in a few lines what is already there and what is missing. If its first notes say the agents this Mac installs aren't recorded, ask which to install, Claude Code, Copilot or both (a target Mac normally gets one; both only for testing), and record the answer as `VA_INSTALL_AGENTS=(claude)`, `(copilot)` or `(claude copilot)` in `mac/config.local.sh` (`ONBOARDING.md` step 4). Every later step is only for the chosen agents.
2. Go through the file's steps in order, skipping the ones `va-check` shows as done. For each step:
   - Say in a sentence what it installs and where.
   - Ask before running a command that installs, downloads or writes outside the repo (the Homebrew installs, the model downloads, the `uv tool install`, and the hooks file `~/.copilot/hooks/voice.json`). Don't ask for a command that only reads or that writes inside the checkout.
   - Run it, then show the step is done with the check the file names, or with `bin/va-check`.
   - If it fails, say what failed, and stop on that step until it works or the user says to go on.
3. Some steps only the user can do: installing an app that asks for a password, logging in to Copilot, checking the summary model in `/model` (a different ID means stop and ask Curtis), pairing the controller, and allowing the microphone. Say exactly what to do, wait for them to say it is done, then check it.
4. Never run the commands in the file's "Removing it" part unless the user asks for a removal.
5. On a Claude Code Mac, when `bin/va-check` shows the Claude Code hooks missing or different, run "Claude Code hooks" below.
6. On a Claude Code Mac, once the hooks are done, run `catalog.md`'s part "The ops-voice link", so this skill works from every repo's tab. Then offer the rest of "Claude catalog" below as optional, for someone who wants the coordinator workflow's Claude Code files. Run it only on their yes.
7. The home, for each chosen agent (`mac/agent-home/README.md`, "The home part"): the home repo, named ai-ops on every Mac, which the coordinators' queue lives in. Its first run is always explicit. Ask the user where the home goes (a run with no `--home` writes nothing and prints the default, the clone's parent folder plus `ai-ops`), then, with their yes, run `bin/va-agent-home home --agent copilot --home <path>` on a Copilot Mac (`ONBOARDING.md` step 8.10), or follow `catalog.md`'s part "The home" on a Claude Code Mac. Check it with the same command and `--check`.
8. End with `bin/va-check`'s output and the steps still open. The hooks file takes effect in Copilot sessions started after it was written, so tell the user to restart this one before trying the controller.

### Claude Code hooks

`/ops-voice setup hooks` runs this part alone. It is for Claude Code only (Copilot's hooks file is `bin/va-hooks copilot`, in `mac/ONBOARDING.md`). It puts `mac/hooks/settings.json`'s hooks into `~/.claude/settings.json` with the main checkout's paths, and leaves every other hook and setting as it is (`specs/shared-claude-catalog.md`, decision 7). The file is Curtis's own and private: show its diff only to him, and copy nothing from it anywhere else. In the commands, `M` is the main checkout's `mac/` folder, an absolute path, and `H` is `$M/hooks/`, with its trailing slash.

1. **Compare.** Run `jq -r -f $M/bin/va-check-hooks.jq --arg hooks $H --slurpfile want $M/hooks/settings.json ~/.claude/settings.json`, as `va-check` does. It prints one `<event> <script>` line per voice hook missing, different or stale. With no line, say the hooks are current and write nothing. If jq can't read the file as JSON, say so and stop.
2. **Build the new file** into a scratch file outside `~/.claude` (the session's scratchpad), with this filter, run with the same `--arg hooks $H --slurpfile want $M/hooks/settings.json` on `~/.claude/settings.json`. It drops every hook handler whose command starts with `$H`, and any matcher group or event that leaves empty, then adds `mac/hooks/settings.json`'s entries with each command as `$H<script>`, as `va-check-hooks.jq` reads them:

   ```jq
   def ours: (.command | type) == "string" and (.command | startswith($hooks));
   def script: .command | split("/") | last;
   .hooks = ((.hooks // {}) | with_entries(
       if any(.value[]?.hooks[]?; ours) then
         .value |= map(if any(.hooks[]?; ours) then (.hooks |= map(select(ours | not))) | select(.hooks | length > 0) else . end)
         | select(.value | length > 0)
       else . end))
   | reduce ($want[0].hooks | to_entries[]) as $e (.;
       .hooks[$e.key] += ($e.value | map(.hooks |= map(.command = $hooks + script))))
   ```

3. **Back up and show.** Copy `~/.claude/settings.json` to `~/.claude/settings.json.bak-<yyyymmdd-hhmmss>` beside it (claude-config's allowlist ignores it), then show Curtis `diff -u` of the backup and the new file, and ask whether to write it. This needs his yes every time, since it changes the hooks every session runs.
4. **Write, after his yes only.** First check the file is still the backup (`cmp -s`): Claude Code rewrites it itself, so if it changed, build the new file again from step 2 and show the new diff. Check the new file with `jq empty`, copy it to `~/.claude/settings.json.new`, `chmod 600` that (the file is private, and a new file would get the umask's 644), and `mv` it over `~/.claude/settings.json`, so the file is replaced whole. Without his yes, write nothing and leave the backup.
5. **Confirm.** Run step 1's command again, which must print nothing, and `stat -f %Lp ~/.claude/settings.json`, which must print `600`, then `bin/va-check` and give its Claude Code hooks line. Tell Curtis that open Claude Code sessions take the change when restarted.

### Claude catalog

`/ops-voice setup catalog` runs this part alone. Read `catalog.md`, beside this file, and follow it: it first links this skill into `~/.claude/skills/` (on every Mac, Curtis's claude-config included), then installs the tree `mac/agent-home/claude/` into the `~/.claude` of someone who cloned the repo, file by file on their yes, and writes no catalog file on Curtis's claude-config. On a Copilot Mac the link comes from `bin/va-agent-home copilot` instead (`ONBOARDING.md`).

## If something is wrong

- Presses do nothing: check `run/listener.out`, then run `bin/va-listen --probe` in the background for a few seconds while the user presses a button, and read its output. No lines means the controller isn't reaching the Mac.
- A recording fails, or every take comes back "Didn't catch that.": ask the user to check System Settings → Privacy & Security → Microphone for the app this session runs in.
