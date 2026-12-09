# Onboarding a new Mac

The steps that put the Mac voice on another Mac, where GitHub Copilot CLI runs in the Supacode tabs. `README.md` explains how it all works; this file is only the install.

## How to use this file

- **Guided.** In a Supacode tab, start `copilot` in this clone and say: "Read mac/ONBOARDING.md and mac/ops-voice/SKILL.md, and take me through the install, one step at a time." The `ops-voice` skill's `setup` part says how to guide: it runs each command after your yes, checks it, and waits for you on the steps only you can do. Before the install links it into `~/.copilot/skills/` (step 8, `mac/bin/va-agent-home copilot`), no repo has an `ops-voice` skill, so the first run reads it from the clone by that path (`specs/agent-names-and-home.md`, decision 12); from then on `/ops-voice` works in any repo's tab.
- **By hand.** Run each step's command yourself.
- **The live checklist** is `mac/bin/va-check`. It reads this Mac and prints `ok` or `MISSING` with the fix for most steps. Run it at the start, after any step, and at the end. It installs and starts nothing.
- **Step numbers never change.** Specs and docs cite these steps by number, so a new step takes a number that moves none of the others (the clone is step 0 for that reason).

Run the commands from the clone's root, in a Supacode tab, from step 1 on.

## Checklist

| Step | What | Who | Checked by |
|---|---|---|---|
| Before you start | The controller pairs, and no management profile (MDM) blocks the microphone | you | System Settings |
| 0 | The clone: a full clone of the public repo over HTTPS | you, then a command | `git rev-parse HEAD`, and two files |
| 1 | Mac apps: Command Line Tools, Homebrew, Supacode, Copilot CLI | you | `va-check` (swift, supacode, copilot) |
| 2 | Command-line tools: `jq`, `ffmpeg`, `whisper-cpp`, `uv`, and a link to Supacode's `zmx` | a command | `va-check` |
| 3 | The Whisper model | a command | `va-check` |
| 4 | This machine's settings, `mac/config.local.sh` | a command, then an edit | `va-check`'s first line |
| 5 | The Python environment for the Kokoro voice | a command | `va-check`, and you hear it |
| 6 | The listener's build | a command | `va-check` |
| 7 | The hooks file, `~/.copilot/hooks/voice.json` | a command, with your yes | `va-check` |
| 8 | Optional: the coordinator's files, with `mac/bin/va-agent-home copilot`; the session and context tools in `~/.copilot/settings.json` by hand; the home | you, then a command with your yes | `/model` in a `coo` session, the install commit in `~/.copilot`, `va-check`'s session and context tools note |
| 9 | The controller, paired | you | `va-check` |
| 10 | The listener, started, and the shell line that starts it in each new tab | a command, then an edit with your yes | `va-check`, and in a new tab after `va-stop` |
| 11 | Microphone access for Supacode | you | the first take |
| 12 | First use, and the acceptance checks | you | `ACCEPTANCE.md`, "Copilot CLI" |

## What needs installing, by kind

- **AI assets: nothing to copy, except the optional coordinator files** (step 8, which a script installs into `~/.copilot`). Everything else Copilot or the hooks read is in the clone:
  - The summary's instructions (`mac/prompts/summary.md`, then `shared/prompts/speech.md`, the speech rules the phone shares, beside `mac/` in the clone, and on Kokoro or `say` `mac/prompts/speech-plain.md` last), the personas (only `standard` ships, and it has no file; `mac/personas/local/` is a Mac's own, which git ignores: copy one over by hand to use it here), the names speech-to-text mishears (`mac/vocabulary.txt`) and the one-question rule (`mac/config.sh`). The hooks pass these to Copilot; no instruction file is installed anywhere.
  - Copilot CLI reads the repo's `CLAUDE.md` and the `ops-voice` skill from the clone by itself (`copilot instruction list` and `copilot skill list` show them).
- **Python: one environment, for the Kokoro voice only** (step 5). `uv` builds it as a tool, with its own Python 3.12, outside the repo. Nothing in `mac/` needs a virtual environment.
- **Node: none.** Copilot CLI is a single program.
- **Swift: the listener is built on this Mac** (step 6) with the Command Line Tools' compiler. There is no app bundle and nothing to download.
- **Mac apps:** Supacode and Copilot CLI, both Homebrew casks, plus Homebrew and the Command Line Tools. Nothing else. Raycast is optional (`mac/raycast/` has two keyboard shortcuts).
- **Downloads:** the Whisper model (874 MB, step 3) and the Kokoro model (340 MB, step 5).
- **Outside the repo:** one hooks file (step 7), the optional coordinator files, installed and committed in `~/.copilot` (step 8), and one line in the shell setup that starts the listener in a new tab (step 10).
- **No keys.** Kokoro runs on this Mac, and the summary is a `copilot -p` call on your Copilot login. The ElevenLabs key file isn't needed. Without it, a Select tap's persona speaks in its own Kokoro voice (`config.sh`'s Copilot default: standard in Bella), and an ElevenLabs voice named for a persona loads Kokoro instead.
  - An Inworld key (`INWORLD_API_KEY=` in `~/.config/voice-actions/env`) is optional too, and does nothing here: Inworld is only the fallback for ElevenLabs speech (`specs/inworld-fallback.md`), which a Mac speaking in Kokoro never makes. On a Mac with the `eleven` engine, a key from platform.inworld.ai/api-keys makes an ElevenLabs outage speak in Inworld's voice before Kokoro; `mac/bin/va-check` notes whether it is there.

## Before you start

A management profile (MDM) can block the controller or the microphone, and the voice needs both. Check them before anything is installed:

- Pair the controller now, by step 9, which needs nothing else.
- Open System Settings, Privacy & Security, Microphone, and look for a note that a profile manages it.

If either is blocked, stop: nothing else is worth installing until that is allowed. The real microphone test stays at step 11, since it needs the build and a running listener.

## Steps

### 0. The clone

The repo is public on GitHub, so any account, or none, can clone it over HTTPS:

```sh
git clone https://github.com/curtis2point1/voice-actions-ghcp.git <folder>
```

Any folder works: `config.sh` takes its paths from its own location. Make a full clone, never a sparse one: the guided mode reads `mac/ops-voice/` and the root `CLAUDE.md`. Nothing is committed or pushed from the clone; it only pulls, which is all `va-update` needs.

Done when `git -C <folder> rev-parse HEAD` prints the commit `main` was pushed at (`git -C <folder> ls-remote origin main` shows it), and `<folder>/mac/ops-voice/SKILL.md` and `<folder>/CLAUDE.md` both exist.

**Moving from an older clone.** A Mac that already runs the voice from another clone (its hooks file, shell line and `ops-voice` link name that clone's path) moves to this one after steps 4 to 6 in the new clone (copy the old clone's `mac/config.local.sh` across rather than starting from the example):

1. `<old clone>/mac/bin/va-stop`, so the old listener and watchdog stop.
2. `mac/bin/va-hooks copilot > ~/.copilot/hooks/voice.json` from the new clone (step 7), then restart the open Copilot sessions.
3. `mac/bin/va-agent-home copilot` from the new clone (step 8). This first install from the new clone is needed before `va-update`: until `~/.copilot` has an install commit naming one of this repo's commits, `va-update` refuses, since the older install commit names a commit this repo doesn't have.
4. Point step 10's shell line at the new clone, open a new tab, and run `mac/bin/va-check` there.

### 1. Mac apps

Check each; install what is missing.

| What | Check | Install |
|---|---|---|
| Command Line Tools (the Swift compiler) | `xcode-select -p` prints a path | `xcode-select --install` |
| Homebrew, on Apple Silicon | `brew --prefix` prints `/opt/homebrew` | https://brew.sh |
| Supacode | `command -v supacode` prints a path in one of its tabs | `brew install --cask supacode` |
| Copilot CLI, logged in | `copilot` starts without asking to log in | `brew install --cask copilot-cli`, then `/login` inside `copilot` |

### 2. Command-line tools

```sh
brew install jq ffmpeg whisper-cpp uv
ln -s /Applications/supacode.app/Contents/Resources/zmx/zmx /opt/homebrew/bin/zmx
```

- `ffmpeg` brings `ffplay`, which plays all speech. `uv` is for Kokoro, and for the knowledge skills' helpers.
- The knowledge skills (`ops-knowledge` and its connector and brief) also read their stores with `rg`, which the voice doesn't need: `brew install ripgrep` if `command -v rg` prints nothing. `va-check` notes it, never counted.
- `zmx` is how the voice types into Supacode's tabs, lists them and reads their screen. Supacode runs every tab with its own copy, inside the app, but doesn't put it on the PATH. The second line links that copy into Homebrew's `bin`, so nothing new is installed and the command always matches Supacode's version (Curtis, 2026-11-13). Skip it if `command -v zmx` already prints a path.
- The first Mac has used this link since 2026-11-13: it lists the tabs' sessions, and a throwaway session was created, typed into, read back and removed through it.
- If Supacode's app is ever missing, the link is broken, and `brew cleanup` removes broken links: make it again after reinstalling Supacode. `va-check` reports `zmx` as missing in both cases, a broken link or none, and its fix line (`ln -sf`) replaces a broken one.
- The fallback is `brew install neurosnap/tap/zmx`, a separate build from a third-party tap, which the first Mac used from September until then. Its version can drift from Supacode's.

### 3. The Whisper model

Skip this if the model is already on the Mac: step 4 points at it. Otherwise:

```sh
mkdir -p ~/models/whisper
curl -L -o ~/models/whisper/ggml-large-v3-turbo-q8_0.bin \
  https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo-q8_0.bin
```

It is 874 MB. Done when `ls -l` shows 874188075 bytes.

### 4. This machine's settings

```sh
cp mac/config.local.sh.example mac/config.local.sh
```

Then check these lines in `mac/config.local.sh` (it isn't in git):

- `VA_AGENT=copilot`: as it comes. The voice needs no line: `config.sh`'s defaults for Copilot are the Kokoro engine and voice Heart (`specs/archive/mac-agent-switch.md`, decision 8).
- `VA_INSTALL_AGENTS=(copilot)`: the agents this Mac installs (`specs/agent-names-and-home.md`, decision 26), as it comes for a Copilot Mac. The guided setup asks which to install: Claude Code, Copilot or both. A target Mac normally gets one; Curtis's own Mac has `(claude copilot)`, for testing. `mac/bin/va-agent-home copilot` refuses on a Mac whose line doesn't name `copilot`, and `va-check` checks only the named agents' installs, noting the rest.
- `VA_PULL_ONLY=1`: as it comes. It says this clone only pulls, which lets `mac/bin/va-update` update it later ("Updating", below). Leave it out only on the Mac where fixes are made and pushed, which `va-update` then refuses.
- `VA_COORDINATOR`: leave it commented. Y's new tab then types `coo --no-ask-user`, so `coo` must be your Copilot coordinator's alias (or a script on the `PATH`) in a tab's shell; `va-check` checks it. Set it only to use another launcher. With step 8's files, `coo` must pass `--agent ops-coordinator` (`va-check` counts any other agent as missing).
- Talk mode's launcher, `talk` (README, "Talk mode"): an alias beside `coo`'s in the shell setup, with `coo`'s `--model` if it has one: `alias talk='copilot --disable-builtin-mcps --allow-all --agent ops-talk'`. It needs step 8's files, which hold the `ops-talk` agent. Talk mode is optional: until a tab's shell finds the alias, `va-check` prints a note with this fix, which it doesn't count, so the install and every `va-update` stay clean. Start's "open a new talk tab" says "Talk isn't set up." and opens no tab, and the `ops-talk` skill opens nothing that works. It is your own shell setup, added by hand (`va-update` changes no startup file).
- `VA_AGENT_ARGS`: leave it unset, as the example does. Y adds it after the launcher, so an `--agent` here would give `coo` a second one.
- The voices a Select double tap goes through, and each persona's: no line. `config.sh`'s Copilot defaults hold only voices a Mac without an ElevenLabs key can play: favorites Heart, Bella and `say`, and standard in Bella. A persona of your own in `personas/local/` (`mkdir -p mac/personas/local` first: a fresh clone has no `personas/` folder) needs a Kokoro voice, as the example's commented `VA_PERSONA_VOICES_COPILOT[mypersona]=Heart` shows. Don't add a plain `VA_VOICE_FAVORITES=` or `VA_PERSONA_VOICES[…]=` line: it would beat those defaults.
- `VA_SUMMARY_MODEL` and `VA_SUMMARY_EFFORT`, inside the `if [[ $VA_AGENT == copilot ]]` block: the model that writes the spoken summary. The example's `gpt-6.1-terra`, GPT-6.1 Terra, at `medium` is confirmed (2026-11-16): `/model` in Copilot only checks that it is listed. If `/model` shows a different ID for Terra, stop and ask Curtis, and change nothing in the clone. Left empty, a flag is left out and Copilot uses its default.
- `VA_WHISPER_MODEL`: uncomment and set it only if the model isn't at `~/models/whisper/ggml-large-v3-turbo-q8_0.bin`.

Done when `mac/bin/va-check`'s first line says `agent copilot, engine kokoro`.

### 5. The Python environment for Kokoro

```sh
uv tool install --force --python 3.12 mlx-audio --with 'misaki[en]' \
  --with 'en_core_web_sm @ https://github.com/explosion/spacy-models/releases/download/en_core_web_sm-3.8.0/en_core_web_sm-3.8.0-py3-none-any.whl'
mac/bin/va-tts-server start
mac/bin/va-speak short "Kokoro is working."
```

- The first command builds the environment in `~/.local/share/uv/tools/mlx-audio`. Leave it there: in a folder with a much longer path the server fails.
- The second downloads the model (340 MB, into `~/.cache/huggingface`) and starts the local server. It waits 60 s. If it prints "didn't start", the download is still going: run `mac/bin/va-tts-server status` until it prints `running`.
- The third speaks. Done when you hear the sentence in Kokoro's voice, not the Mac's system voice.

### 6. The listener's build

```sh
mac/bin/build
```

About 30 s. `mac/bin/test` runs its unit tests, if you want them. A later rebuild needs the listener stopped first (`mac/bin/va-stop`); once step 10's shell line is in, a new Supacode tab starts it again, so stop, build and start (`mac/bin/va-start`) from one tab without opening another in between.

### 7. The hooks

```sh
mkdir -p ~/.copilot/hooks && mac/bin/va-hooks copilot > ~/.copilot/hooks/voice.json
```

This is the one file written outside the repo and the caches, apart from step 8's optional coordinator files. Then quit and restart every open Copilot session: Copilot reads its hooks only when a session starts.

How the hooks are configured:

- **One file.** Copilot CLI runs every `~/.copilot/hooks/*.json`. `voice.json` is `{"version": 1, "hooks": {…}}`, with one command for each of nine events.
- **Made by `va-hooks copilot`,** so each command holds this clone's own path. If the clone moves, write it again with the command above. After the install, `mac/bin/va-update apply` rewrites it with each update ("Updating", below). `va-check` says when the file no longer matches.
- **Each command** is `'<clone>/mac/hooks/<script>' <event> || true`. The event's name is passed because Copilot's input doesn't carry it. `|| true` is there because a failing `preToolUse` command would deny the tool.

  | Event | Script | What it does |
  |---|---|---|
  | `sessionStart` | `session-start.sh` | starts the listener if it isn't running |
  | `userPromptSubmitted`, `userPromptTransformed` | `prompt.sh` | tells a spoken prompt from a typed one, and adds the one-question rule and the names to a spoken one; tells a coordinator once when its context is past 250 thousand tokens |
  | `preToolUse` | `pretool.sh` | refuses Copilot's multiple-choice dialog in a voice tab, and notes what a tool is for |
  | `permissionRequest` | `permission.sh` | speaks the request and waits for B (yes) or X (no) |
  | `postToolUse`, `postToolUseFailure` | `status.sh` | marks the session busy |
  | `agentStop` | `stop.sh`, then `handoff.sh` | summarizes the turn and speaks it; past 450 thousand tokens, has a coordinator hand off to a new tab with `ops-handoff` |
  | `sessionEnd` | `session-end.sh` | clears the tab's voice state when Copilot exits |

- **Timeouts.** 10 s each, and 3600 s for `permissionRequest`, which waits for your answer.
- **What makes them Copilot's.** `VA_AGENT=copilot` in `mac/config.local.sh` (step 4). The same scripts serve Claude Code on the first Mac.
- **When they act.** Only in Supacode tabs, and they speak only in a tab you have spoken to, or in every tab while the voice switch is on. In other tabs they only note whether Copilot is busy, apart from a coordinator's context notice and handoff, which run in every `coo` tab and make no sound there.
- **Copilot policy.** A Copilot policy that sets `allowManagedHooksOnly` would block this file. Also check the Copilot settings and policy for what still makes Copilot ask under `--allow-all`: an organization's "ask" rules, or `permissions.disableBypassPermissionsMode`. In a `--allow-all` tab, such as `coo`'s, the permission hook steps aside and says nothing (`README.md`, Copilot CLI, "Pre-approved sessions"), so such a dialog would wait on screen unspoken, and an A take's Return could answer it.

### 8. The coordinator's files (optional)

For a Mac that runs the Copilot coordinator workflow (`coo`). `mac/agent-home/copilot/` holds its files finished, laid out like `~/.copilot`, under `ops-` names: the always-on `ops-core` and `ops-memory` instructions, the `ops-coordinator` and `ops-talk` agents, the delegate agents, and the `ops-` skills (`mac/agent-home/README.md`). The install never touches your other agents and skills. A Mac without them can skip this step: `va-check` then lists the Copilot install and the coordinator's delegate agents as MISSING, which it can leave.

`~/.copilot` must be a git repo (git is the backup). `mac/bin/va-agent-home copilot` copies the tree into `~/.copilot` (or `$COPILOT_HOME`; `--target <dir>` for another folder), links the `ops-voice` skill to this clone's `mac/ops-voice`, and makes one commit there that names this clone's commit. It refuses, changing nothing, when any path it would write or remove has uncommitted changes there, or when `VA_INSTALL_AGENTS` in `mac/config.local.sh` doesn't name `copilot`.

1. In Copilot, `/model`: check that each model in the agents' frontmatter (`mac/agent-home/copilot/agents/`) is offered with that exact ID. If one is missing, install with `--model <id>` naming one your plan has.
2. Install, then quit and restart every open Copilot session:

   ```sh
   mac/bin/va-agent-home copilot
   ```

3. Check: `/model` in a `coo` session shows the coordinator agent's model; `readlink ~/.copilot/skills/ops-voice` prints this clone's `mac/ops-voice`; `copilot skill list` lists `ops-voice` under the personal skills; `git -C ~/.copilot show --stat HEAD` lists only the tree's paths. For C27's handoff, the coordinator model's window must be over 450,000 tokens: after a `coo` session's first reply, `jq -r 'select(.type == "session.usage_record" and (.agentId | not)) | .data.usage.maxPromptTokens' ~/.copilot/session-state/<id>/events.jsonl | tail -n 1` prints it.
4. Optional, by hand in `~/.copilot/settings.json`: `sessionManagementTools` with `enabled`, `list`, `create`, `message` and `close` all `true`, `contextManagementTools: true` and `subagents.contextManagementTools: true`, so the talk recap reaches a running coordinator and the coordinator can run workers. `va-check` notes, never counting it, whether they are on.
5. The home, the coordinator's work queue repo: `mac/bin/va-agent-home home --agent copilot --home <path>` makes and fills it (`QUEUE.md`, an empty `projects.json`, the queue section as Copilot instructions in `.github/instructions/ops-home-queue.instructions.md`, the `ops-doc` and `ops-visualize` skills), commits them there, and writes the home file naming it. A Copilot home has no `CLAUDE.md`: the home part neither writes nor needs one. A home set up before this, whose queue section is a block in its `CLAUDE.md`, gets the instructions file at the next update and keeps its `CLAUDE.md` as it is: remove the block by hand, or the file with it if nothing else is in it, unless Claude Code uses the same home. The default path is the clone's parent folder plus `ai-ops`, which a run with no `--home` prints. A Mac whose home file already names another home keeps it unless you add `--yes`. Done when `mac/bin/va-agent-home home --agent copilot --check` exits 0.

A later fix to a tree file reaches this Mac with `mac/bin/va-update apply` ("Updating", below), which runs `va-agent-home copilot` itself. Never edit an installed ops- file in `~/.copilot` by hand: the update refuses one, and the fix goes into the tree on the Mac where fixes are made.

### 9. The controller

Turn the 8BitDo Zero 2 on, hold Select for 3 s until its light blinks fast, and pair "8BitDo Zero 2 gamepad" in System Settings, Bluetooth. If the Mac can't see it, a management profile may be blocking Bluetooth pairing, and the voice can't work until that is allowed.

### 10. Start the listener

```sh
mac/bin/va-check
mac/bin/va-start
```

`va-check` should print "Nothing missing." once the listener runs. The hooks start it again with a Copilot session's first prompt, but Copilot has no hook at launch, so after a login or a stop nothing would hear the controller until a prompt is typed. So, with your yes (it changes a file outside the repo), add one line at the very end of this Mac's interactive shell setup (the end of `~/.zshrc`, or of whatever file your setup keeps local lines in, after anything that sets `PATH`), with the clone's real path:

```sh
if [[ -n ${ZMX_SESSION-} && -t 0 ]]; then <the clone>/mac/bin/va-shell-start; fi
```

At the end, because the listener keeps the environment the shell has at that line for as long as it runs: a `PATH` entry added later (Homebrew's `shellenv`, npm's folder for `copilot`) would be missing from it, and it would not find `zmx` or `copilot`. The `if` form leaves the shell's status 0 outside Supacode, where `[[ … ]] && …` would leave 1 and the first prompt would show an error mark.

`mac/bin/va-shell-start` then starts the listener in the background whenever a Supacode tab's shell opens, with `VA_AGENT=copilot`, and does nothing anywhere else: outside Supacode, in any shell whose input or output isn't the terminal (such as `va-check`'s own `zsh -ic`), in a background or detached session, or on a Claude Code Mac. It prints nothing and the prompt shows at once (`specs/archive/copilot-voice-parity.md`, decision D). Check it: `mac/bin/va-stop`, open a new Supacode tab and type nothing, then `mac/bin/va-check` in it says the listener runs. If it doesn't, the shell setup may point its input away from the terminal while it starts, as powerlevel10k's instant prompt does; put the line after that part, or ask Curtis. Since a new tab starts the listener again, stop it, build and start it from one tab when you rebuild (step 6).

`va-start` also starts the visual summary window's server (`specs/archive/mac-tab-sidebar.md`). Open its window once, then put it on the display you read from your seat, full screen:

```sh
mac/bin/va-visual-server open
```

D-pad up and down switch its pages (status, summary, spoken, reply), and the sidebar on the left lists the Copilot tabs.

On the first Mac, `/ops-voice` in Claude Code starts and stops the listener. Copilot lists the same skill (`copilot skill list`), so asking it in words ("stop the voice listener") should work, but that is untried. The commands always work:

| To | Run |
|---|---|
| Start the listener | `mac/bin/va-start` |
| Stop it (before a rebuild) | `mac/bin/va-stop` |
| Turn voice on or off for every tab | `mac/bin/va-voice on`, `off` or `status` |
| Switch the voice | `mac/bin/va-engine kokoro`, `say` or `status` |

### 11. Microphone

Open a new Supacode tab, run `copilot`, hold A on the controller and say something. The first time, macOS asks to let Supacode use the microphone: allow it. If you hear "Can't record." or "Didn't catch that." every time, turn Supacode on in System Settings, Privacy & Security, Microphone. A management profile can block this too.

### 12. First use

- Hold A and ask for something small. The words appear in the tab as the prompt, and at the end of the turn you hear a summary in Kokoro's voice.
- Hold Y and say a name for the tab: a new tab opens, running Copilot, and your words are its name (`/rename`, then "Named <name>."). Hold A to send its first prompt.
- Then run these checks from `ACCEPTANCE.md`, "Copilot CLI" unless named otherwise. They are Curtis's, and none blocks unless he makes it a blocker:
  - C1 to C10, C4 and C10 included. Skip C10's timeout part if it already ran on the first Mac in Copilot mode.
  - C11, if the install was guided.
  - The coordinator checks below run in the home's tab (step 8 item 5).
  - C12 to C15, in a `coo` tab, C13's "busy while the subagent works" part included.
  - C16, the handoff, with check 91's Copilot item: the new session's command line holds the prompt file's path, not the prompt.
  - C18, the memory folder and the report files.
  - Check 86, a coordinator's status turns are silent, now in a Copilot coordinator.
  - C19, ops-orchestrator's status, and C20, the newer buttons in a Copilot tab.
  - C27, a coordinator told of its context and then handing off (`specs/archive/copilot-coordinator-context.md`), in an all-day `coo` tab; it needs the coordinator model's window past 450,000 (step 8 item 3).
  - A few plain summaries timed on Terra (`summary_s` in `mac/run/hooks.log`).
  - C29 (the first real update), C30 (going to a tab by voice), C31 to C38 (Copilot tabs speak as Claude tabs do), C39 (the visual window), C40 (the stall watchdog), C41 (the handoff in about four model calls), C42 (the summary calls get no tools: run it first, right after the install) C43 (the stall watchdog's recovery, after the watchdog has restarted on the new code) C44 (a routed Start take in Copilot mode, the Start router, after the listener has restarted on the new code), C46 (a coordinator using the renamed names), C47 (talk mode on Copilot) and C48 (talk mode's takes).

## Updating

Every change after the install reaches this Mac through `mac/bin/va-update`, in one pass (`specs/archive/mac-updates.md`). This clone only pulls: nothing is committed or pushed from it, and fixes are made and pushed from the Mac where the repo is developed.

1. **Pick a quiet moment.** No Copilot turn running, and open no tab and start no session until the update ends: a session's first prompt, or a new tab, can start the listener mid-build. Run it from a terminal tab, not through an agent's shell tool, which may stop a long command partway.
2. **The public HTTPS clone** (step 0) needs no login to pull.
3. **If `mac/bin/va-update` is missing** (a clone from before it came), run `git pull --ff-only` once.
4. **`VA_PULL_ONLY=1`** must be in `mac/config.local.sh` (step 4). A clone installed before the line came adds it once, by hand; `va-update` refuses without it and says so.
5. **Look first:**

   ```sh
   mac/bin/va-update
   ```

   It changes nothing. Its first line names the clone and the Copilot folder it acts on. Then it lists the commits since the last install, what the update will rebuild and install, any change to `mac/config.local.sh.example` to compare with this Mac's `config.local.sh`, the settings to review ("Settings to review (mac/SETTINGS.md):", the entries added since the last install: a value this Mac's `config.local.sh` may name that was renamed or removed, with what to change it to; the update never changes the file, so make each change by hand, before or after `apply`), and the new checks in `ACCEPTANCE.md` to visit. If it lists something it would refuse, it says why.
6. **Apply, with your yes:**

   ```sh
   mac/bin/va-update apply
   ```

   It stops the voice, pulls, rebuilds the listener, rewrites the hooks file, installs the fd- files, starts the voice and runs `va-check`. It ends by naming the open sessions to restart: quit and restart those by hand.
7. **Check.** `mac/bin/va-check` prints "Nothing missing.", with "the last update: voice-actions <commit>". Visit the new checks it listed.

If something goes wrong:

- **A step failed.** `apply` has already gone back to the last good install and started it. Note what it printed and bring it to the Mac where fixes are made.
- **It says the files are back but the rebuild or the start failed.** Don't run `rollback`, which would go one install further back. Once the cause is fixed, run the commands it printed.
- **It says putting the files back failed, or that a go-back or rollback didn't finish.** Once the cause is fixed, run `mac/bin/va-update rollback`. It finishes going back to the same install, the one it names, and goes no further.
- **`va-check` listed something missing at the end.** The new install is in place. Fix the line it names, then run `mac/bin/va-update apply` again, or `mac/bin/va-update rollback`.
- **The only line missing is "the stall watchdog isn't running".** A Copilot Mac's first start of it can take longer than `va-check`'s 2 s wait. `apply` has then exited without recording the install, so `va-check` would go on saying the last finished update is the old one. Run `mac/bin/va-check` until the watchdog's line is ok (if it stays missing, run `mac/bin/va-start` first). Then run `mac/bin/va-update apply` again, which records the install this time.
- **The update works but something is wrong in use.** `mac/bin/va-update rollback` goes back to the install before it. It stops and starts the voice.
- **A hand edit in `~/.copilot` or the clone is refused.** Bring it to the Mac where fixes are made; it reaches this Mac with the next update.

## If a step fails

- Run `mac/bin/va-check` first.
- `mac/run/listener.out` and `mac/run/listener.log`: the listener. `mac/run/hooks.log`: the hooks. `mac/run/kokoro.log`: the Kokoro server.
- Presses do nothing: `mac/bin/va-listen --probe` prints each press it sees. No lines means the controller isn't reaching the Mac.

## Removing it

- Delete `~/.copilot/hooks/voice.json` and restart Copilot. That alone turns everything off. Where it was committed in `~/.copilot`, delete it with `git -C ~/.copilot rm hooks/voice.json` and a commit.
- `git -C ~/.copilot revert <install commit>` takes out step 8's coordinator files (the commit `va-agent-home` printed; `git -C ~/.copilot log --oneline` shows it as "Install voice-actions agent home"). Revert the latest install first if there were several.
- `va-update`'s records of the last installs are the `refs/va/installed` and `refs/va/previous` refs in the clone and in `~/.copilot`. Deleting the clone takes its own. In `~/.copilot`, `git -C ~/.copilot update-ref -d refs/va/installed` and the same for `refs/va/previous`.
- Remove step 10's `va-shell-start` line from the shell setup, so a new tab doesn't start the listener again. Then stop the listener and the Kokoro server (step 10's table, and `mac/bin/va-tts-server stop`).
- `uv tool uninstall mlx-audio`, and delete `~/.cache/huggingface/hub/models--mlx-community--Kokoro-82M-bf16`.
- Delete the clone, and the Whisper model if nothing else uses it.
