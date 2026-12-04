# voice-actions-ghcp

Voice for GitHub Copilot CLI sessions in Supacode tabs on a Mac. Hold a button on an 8BitDo Zero 2 controller, speak, and the words go to the Copilot session in the tab in front as its prompt. When the turn ends, a short spoken summary says what happened and what you owe. The D-pad moves between tabs and says where it landed; other buttons answer permission requests, replay summaries and switch voices.

It is the Mac part of a larger project, with only what runs with Copilot CLI on a Mac: the Swift listener, the zsh hooks and scripts, the visual summary window, the Copilot stall watchdog, the local Kokoro voice server, and the optional Copilot coordinator files. It needs no API keys: speech is local (Kokoro or the system voice) and the summaries are `copilot -p` calls on your own Copilot login.

## Where to start

- `mac/ONBOARDING.md`: the install on a new Mac, step by step. Copilot can guide it: start `copilot` in a Supacode tab in the clone and say "Read mac/ONBOARDING.md and mac/ops-voice/SKILL.md, and take me through the install, one step at a time."
- `mac/README.md`: how it works, every button, the settings and the run files.
- `controller/README.md`: the controller's modes and key map.
- `mac/ACCEPTANCE.md`: the checks that need a person, the controller and headphones.

## Layout

| Path | What |
|---|---|
| `mac/listener/` | The listener, a Swift package: the controller, recording, transcription, the speech queue |
| `mac/bin/` | The commands: `build`, `test`, `va-start`, `va-stop`, `va-check`, `va-hooks`, `va-update` and the rest |
| `mac/hooks/` | The Copilot CLI hooks (`mac/bin/va-hooks copilot` writes the hooks file) |
| `mac/visual/` | The visual summary window's server and page |
| `mac/watchdog/` | The Copilot stall watchdog |
| `mac/tts/` | The local Kokoro server |
| `mac/agent-home/copilot/` | The optional Copilot coordinator files, installed by `mac/bin/va-agent-home copilot` |
| `mac/test/` | The zsh test suites |
| `shared/` | The spoken-reply guidance and the voice catalog |

Many docs here cite `specs/`, `android/` and `bridge/` paths from the larger project; those files aren't part of this one.
