# CLAUDE.md

Working context for agents in this repo (Copilot CLI reads this file too).

## What this is

The Mac voice for GitHub Copilot CLI sessions in Supacode tabs, driven by an 8BitDo Zero 2 controller: a Swift listener (`mac/listener/`), zsh hooks and scripts (`mac/hooks/`, `mac/bin/`), the visual summary window (`mac/visual/`), the Copilot stall watchdog (`mac/watchdog/`) and the optional Copilot coordinator files (`mac/agent-home/copilot/`). It is the Mac part of a larger project, so docs often cite `specs/`, `android/` and `bridge/` paths that aren't here. `README.md` is the overview; `mac/README.md` the full design; `mac/ONBOARDING.md` the install; `mac/ACCEPTANCE.md` the checks that need a person.

## Copilot mode

`VA_AGENT=copilot` in `mac/config.local.sh` (copied from `mac/config.local.sh.example`, not in git) points the listener, the hooks and the summary call at Copilot CLI. The listener and hooks are one code path for both agents; Claude Code branches in shared code stay, but this repo is set up and tested for Copilot.

## Build and test

- `mac/bin/build`: builds the listener to `mac/build/release/`.
- `mac/bin/test`: the listener's unit tests.
- The zsh suites in `mac/test/`, one at a time, each with `zsh -f` (for example `zsh -f mac/test/copilot-hooks.sh`), so a PATH stub can't be beaten by the shell setup and play real sound.
- The Python tests, with macOS's own Python, which the visual server and the watchdog run on: `/usr/bin/python3 -m unittest discover -s mac/visual -p 'test_*.py'` and the same for `mac/watchdog`.

`mac/config.sh` finds the repo from its own path, so a clone's run files are its own `mac/run/`.

## Rules

- Never print, commit or put on a command line a key value. Keys, if any, live in `~/.config/voice-actions/env`, outside the repo.
- zsh doesn't word-split `$VAR`, and macOS has no `timeout`.
- Nothing private goes in this repo: it is public.
