# Controller: 8BitDo Zero 2

Official firmware only. It can be updated with 8BitDo's updater, but it can't be programmed, so the key codes are fixed. The trigger flow is to **tap to wake the screen, feel the ready buzz, then hold to talk** (SPEC.md §3). Media keys are never used.

## Modes (8BitDo manual)

| Mode | Turn on with | LED | Use here |
|---|---|---|---|
| Keyboard | R + Start | blinks 5× per cycle | Candidate. The device input language must be English |
| Android (gamepad) | B + Start | blinks 1× per cycle | Candidate, preferred if it wakes the screen: gamepad buttons can't type text. The mode the phone, the Mac and the iPad (below) all use |
| Windows / macOS / Switch | X / A / Y + Start | 2× / 3× / 4× | — |

- **Pairing:** with the controller on, hold Select for 3 s. The LED blinks rapidly, then goes solid once connected. Select and Start held together for 1 s is the phone's controller lock (below, `specs/controller-lock.md`): it toggles at 1 s with a cue, so let go then; holding on to 3 s still starts the pairing, which no software can stop.
- **Reconnect:** press Start.
- **Force off:** hold Start for 8 s.
- In Android mode the D-pad acts as the left analog stick by default, so it sends motion events, not keys. Use the face and shoulder buttons as triggers.
- Idle sleep: ~10–15 min (K5). Only Start wakes it.

## Mapping (SPEC v0.78, trimmed 2026-11-22)

Since v0.78 (`specs/archive/chat-buttons-and-tags.md`) chat mode follows the desk's layout: Y over a reply asks in a new conversation (since 2026-11-25 it names one, as the desk's Y names a tab, `specs/chat-y-names-conversation.md`), and the D-pad steps the mode and walks past conversations. Since 2026-11-22 (`specs/chat-bindings.md`, the same at the desk's chat mode) no press sends a fixed text: the held texts and double taps of v0.78 ("Yes, proceed.", "Give me the bottom line." and the rest) and their said-back lines are gone. Yes and no are said out loud with A's take, which reaches the model as any take does, a confirmation waiting or not. With no double tap left, A's, Y's, X's, B's and R's taps act at once, with no 0.4 s wait: X, B and R at the press, A and Y at the release, and quick taps of X or B stack. Y held is the only cancel; X is pause and rewind only.

In chat mode no press is silent (v0.75, VA-72): with nothing under way, a press that does nothing plays Mac mode's nothing tone (523 then 392 Hz), so a press always tells you the app is awake and the audio works. And when the controller reconnects (Start after its idle sleep), the phone says the mode it's in, "Chat mode." or "Mac mode.", once, on the speaker if no headset is on; not during a call, a take or a reply. With more than one chat category, chat mode's line names the active one, "Chat mode, General.", and the first reply of a session the idle reset started (a day idle since AO-63, an hour before) begins "New session, General." (2026-11-21, `specs/chat-tune-ups.md` D1); with one, neither names it.

**The controller lock** (2026-11-25, `specs/controller-lock.md`, every build; in chat mode and Mac mode, on the Zero 2 and the shutter remote): Select and Start held together for 1 s locks the controller, with the lock tone (two low pips), and the same again unlocks it, with the unlock tone (three low notes rising). It toggles at 1 s with both still down, not at the release. Once both are down together neither button's own tap or double tap counts, however they're released; either one released before 1 s breaks the chord, which then changes nothing even if the other is held on, with the nothing tone once both are up (the locked tone while locked). While locked every press is ignored: no action, not a press for the active window or held timers, still consumed, with the locked tone (one low note) at its down (Select's and Start's at their release, since either may still be the chord); a held button's repeats give none. The lock comes on by itself when the headset drops, with no cue, and a headset connecting lifts it; a lock set by hand stays until the gesture. From the drop until a headset connects or the unlock, nothing is said on the speaker (the speaker guard): a reply pauses for B, timers wait, everything else is dropped. Unlocking with no headset chooses the speaker: speech plays there until a headset connects and drops again. With no headset the lock and locked cues are a short buzz instead (at most one locked buzz in 5 s), and the unlock's tone plays on the speaker. A typed Send ends the guard, so its reply plays on the speaker, and leaves the lock. A controller reconnect changes neither; while locked its line says "Chat mode. Locked.". Whenever the lock comes on, a take recording is dropped unsent (A's kept parts stay) and every pending tap and hold is cancelled. With the screen dark, the first press only wakes it (Android drops it), so press the chord after the wake.

| Button | Action |
|---|---|
| A | tap to wake (with the screen on, a tap under 0.5 s plays the nothing tone at its release, v0.75; 0.3 s until 2026-11-24, when Curtis moved A's and Y's line between a tap and a hold to 0.5 s, in Mac mode too, so a slow tap to send isn't read as a hold; after a 0.4 s wait for a double tap until 2026-11-22); hold to talk, in the answer mode set by voice (fast, standard or deep; v0.39; standard since 2026-11-22, deep turbo from v0.84, fast only before). Parts mode (v0.86, the default; Settings → A button, `specs/multi-segment-prompts.md`): each hold records one part of a question, kept with no tone at the release, and a tap with parts kept sends them at its release as one question, with line breaks, to the conversation current at the first part, with the sent beep (a quick tap right after the press that woke the screen sends too, since 2026-11-24; until then a tap within 0.5 s of the screen coming on never sent); Hold to send: each hold is sent at its release, as before. Two quick taps are two taps (the double tap's "Give me the bottom line.", v0.78, is gone). A tool's yes or no is said with a take: "yes" or "no" In Mac mode A follows the Mac's A mode. If the phone lost A's release and the take still records, the next press of A, a tap too, ends and sends it (v0.70; the same for Y's take and in Mac mode); B, Select and Start's double tap, turned down meanwhile, play the nothing tone |
| Y | with nothing under way or over a reply: hold and say a name: a new conversation with that name, current at once, "Named <name>." said, and the next A hold asks its first question there, as Mac mode's Y names a new tab (since 2026-11-25, `specs/chat-y-names-conversation.md`; until then the take was the new conversation's first question); a take with no name says "Didn't catch that." and leaves the conversation as it was. A's parts kept across a naming stay with the conversation they were started in. The same in the desk's chat mode, but for the parts, which A's tap there sends into the new named conversation (Curtis, 2026-11-25); over a reply the press stops it first, as A's does (v0.78; it cancelled the reply before). A tap, at its release: with A's parts kept, cancel them, with the nothing tone (`specs/parts-listen-between.md` decision 15); with none, the nothing tone (v0.75); right after a wake too since 2026-11-24. Two quick taps are two taps (the double tap's "What am I missing?", v0.78, is gone). During a recording or while a question is processed: hold 0.5 s to cancel, as at the desk, with the cancel tone (1 s until 2026-11-24; v0.63, `specs/archive/button-remap.md`; the same as A from v0.39, deep in v0.38, B before); during one of A's parts, that part alone goes and the kept parts stay. A tap then, while a question is processed, still cancels A's kept parts |
| X | each press acts at once (2026-11-22, `specs/chat-bindings.md`), so taps stack: pause the reply, or with it paused take it 10 s back, still paused, each press 10 s more (v0.54, 10 s since v0.59; it resumed before); with nothing under way, leave the last reply paused 10 s before its end, for B, and each further press 10 s further back (ElevenLabs replies only; v0.54, it replayed before), or with no reply to rewind the nothing tone (v0.75). While A or Y is held for a take: turned down with the nothing tone, and the take goes on (it dropped the take from v0.63 to 2026-11-22: Y held cancels now). X never cancels A's kept parts (`specs/parts-listen-between.md` decision 2). Its double tap (the recap) and its 1 s hold (explain again, or "No, stop." to a waiting tool) are gone: a press of any length is a tap |
| B | each press acts at once (2026-11-22), so taps stack: skip 5 s ahead in the reply playing, each press 5 s more (v0.67; 10 s from v0.59, 5 s before), resume the one paused, or with nothing under way play the last reply again, from where X left it or from its start (v0.54), taking audio focus at the press, and with none to play the nothing tone (v0.75). During a take or a question, turned down (the nothing tone during a take). Its double tap ("Double-check…") and its 1 s hold ("Yes, proceed.") are gone |
| R | every press, at its down: the nothing tone (2026-11-22; its hold "Go with your recommendation." and double tap "What is your recommendation?", v0.78 to 2026-11-22, are gone) |
| Select | tap (released before 0.5 s, no second press within 0.4 s): with more than one chat category, the next category, said by name in its voice, with its persona; with one (every Play install), the next persona, said by name, keeping the voice in use (`specs/chat-categories.md` decisions 4 and 12; until then a persona brought its own voice); double tap: the next of the offered reply voices (`shared/voices.txt`, in its order; Curtis's catalog since 2026-11-21, `specs/chat-tune-ups.md` D3; ten until then), said by name in it and kept as the category's (v0.60; the other way round from v0.52; `KEYCODE_BUTTON_SELECT`). Both act while idle and, since 2026-11-22 (`specs/chat-bindings.md` decision 14, as at the desk), over a reply playing or paused: the reply stops first with no cue of its own (it ends, not resumable), then the switch says its name. After a category switch B with nothing under way plays the nothing tone, since the stopped reply belongs to the conversation left; after a persona or voice switch B plays it from its start (Curtis, 2026-11-22 17:28). During a take or a question, turned down. A longer press does nothing. Held with Start, it is the controller lock's chord (above), and a ragged chord (Select released first) fires nothing. Every press after the one that wakes the screen counts, so a double tap from a dark screen does the single tap's action (until 2026-11-24 a tap within 0.5 s of the screen coming on was ignored, on every button) |
| Start | double tap (a second press within 0.4 s of a tap's release, `KEYCODE_BUTTON_START`): Mac mode, and again back to chat mode (v0.53, only with `VA_BRIDGE_URL` provisioned; without it every Start press plays the nothing tone, v0.75). A tap is any press released before 1 s, in chat mode and Mac mode (0.5 s until 2026-11-24; the desk's ceiling too since then); a longer one, such as the controller's power-on press (about 4.6 s), is ignored with no sound, as at the desk, and inside the window it drops the first tap. A single tap, and a third tap of a run, play the nothing tone in chat mode (v0.75; silent before). Held with Select, it is the controller lock's chord (above), and a ragged chord fires nothing |
| D-pad | up and down (v0.78): the next answer mode, deeper or faster, through fast, standard and deep (standard since 2026-11-22, `specs/chat-bindings.md`; deep turbo from v0.84), said by name ("Standard."); at either end the nothing tone, with no wrap. Left and right (v0.78): walk through past conversations of the chat category in use, whatever their persona (every persona's before categories), newest activity first, as the desk walks its tabs: right's first press lands on the one before the current conversation and goes older, left goes newer, each wraps, and each landing says the title and the day ("Lighthouse story. Yesterday."; the persona's name first until 2026-11-22). Landing changes nothing; a turn sent there (A held, A's parts sent, the shutter remote's ask) carries on that conversation, in the category's persona and voice. The walk ends at that turn, a Y take, a Select press, or an hour after its last press. A push acts while idle or over its own spoken name, which it cuts short; otherwise it's turned down |
| L | double tap: say where you are, the chat category, the current conversation and the answer mode (the mode since 2026-11-24), "General, Lighthouse story, fast mode." or "General, new conversation, fast mode." (with one category only the conversation and the mode: "Lighthouse story, deep mode.", "New conversation, standard mode."), the conversation's title or the first eight words of its first question, as the D-pad's walk says it (2026-11-21, `specs/chat-tune-ups.md` D5, as the desk's L double tap names the tab in front); a tap plays the nothing tone once 0.4 s pass with no second tap (v0.75; at the press until 2026-11-21). A tap is any press released before 2 s, as in Mac mode and at the desk (0.5 s until 2026-11-24) |

In Mac mode (v0.53, `specs/archive/mac-bridge.md` step 9) every button and the D-pad is the desk controller's (the Mac table below and `mac/README.md`), timed by the layout the Mac publishes, Select's tap and double tap included (the Mac's persona and voice, since v0.60; until then the tap was the phone's next voice), and the Mac's speech plays on the phone in the Mac persona's voice when it is one of the phone's nine ElevenLabs voices: Start's tap begins a command take and the next tap ends it, and its double tap goes back to chat mode. The phone records A, Y and Start's takes itself, so an X press while one records drops it on the phone, with the cancel tone, and the desk sees no X and no take (v0.65, `specs/archive/button-remap.md` step 7).

## Measured key map (fill in from Phase 0 K1)

Gamepad mode, from K1-gp, K2-gp and K7 on 2026-11-08. A held button auto-repeats (KeyEvent repeatCount > 0).

- **Media apps:** no button ever affected Spotify (K7, P3).
- **Other apps:** while VA Lab has focus it consumes every controller key. Otherwise Android's default gamepad navigation applies in the focused app: in Chrome the buttons moved forward/back and selected fields (A = select, B = back, D-pad/stick = move focus).

| Button | Keyboard mode keyCode | Gamepad mode keyCode | Side effects (system action, types text, media) |
|---|---|---|---|
| D-pad up | | left stick AXIS_Y −1 (motion, not a key) | doesn't wake the screen (K2-gp run 1); the app logs `DPAD up` |
| D-pad down | | left stick AXIS_Y +1 (motion) | doesn't wake the screen (K2-gp run 1); the app logs `DPAD down` |
| D-pad left | | left stick AXIS_X −1 (motion) | doesn't wake the screen (K2-gp run 1); the app logs `DPAD left` |
| D-pad right | | left stick AXIS_X +1 (motion) | doesn't wake the screen (K2-gp run 1); the app logs `DPAD right` |
| A | | KEYCODE_BUTTON_A | wakes the screen; the waking tap is swallowed (K2-gp) |
| B | | KEYCODE_BUTTON_B |  |
| X | | KEYCODE_BUTTON_X |  |
| Y | | KEYCODE_BUTTON_Y |  |
| L | | KEYCODE_BUTTON_L1 |  |
| R | | KEYCODE_BUTTON_R1 |  |
| Select | | KEYCODE_BUTTON_SELECT |  |
| Start | | KEYCODE_BUTTON_START |  |

- **D-pad reading (app, `specs/archive/mac-bridge.md` step 4):** `ControllerKeyService` asks for the joystick's motion events, and `core/DpadReader` turns AXIS_X and AXIS_Y into one direction per push: a push starts when either axis goes past ±0.5 and ends once both are back under 0.2. With both axes moved, the one further from the centre at the push's start wins, and a tie (a diagonal) goes to left or right, as on the Mac. A push that rolls to another direction without coming back stays the first. Each push logs `DPAD up|down|left|right` in the event log; in Mac mode (v0.53) a push in a direction the Mac's layout has also goes to the Mac as the desk's D-pad: all four since 2026-11-15, when up and down became the window's pages (only left and right from 2026-11-14 until then). The phone reads the layout when it enters Mac mode, so it forwards up and down once it has entered Mac mode after the listener's restart. `tools/va.sh pad dpad <direction>` sends one through a virtual pad.

Paired device names:
- Keyboard mode:
- Gamepad mode: **8BitDo Zero 2 gamepad** (input source keyboard|gamepad)

Idle sleep (K5): **turns itself off after ~10–15 min idle**, even while connected. A does not wake it. **Start** powers it on and reconnects in **2–3 s** (2026-11-08).

## On the Mac (second Zero 2, measured 2026-11-10)

Used by the Mac voice listener (`mac/`), which reads it with Apple's GameController framework from a plain command-line binary, with `GCController.shouldMonitorBackgroundEvents` on.

- **Mode:** the Mac lists it as **8BitDo Zero 2 gamepad** (vendor 0x2DC8, product 0x3230), the name the Android gamepad mode (B + Start) gave on the phone. Curtis did not note the mode he paired in, so that is inferred from the name.
- **Profile:** GameController reports category `HID` with no extended or micro gamepad profile. The buttons come through `physicalInputProfile`.
- **Presses arrive with another app in front,** and nothing reaches that app: with TextEdit in front, no button typed anything (Curtis).
- **Idle:** it disconnected after about 20 minutes without a press and reconnected later; the listener picked it up again without a restart.
- **Two modes, as on the phone** (since 2026-11-22, `specs/desk-chat-mode.md`): Start's double tap toggles the desk between Mac mode, the table below and the default, and desk chat mode, in which every button acts as in the phone's chat mode (above) aimed at the Mac chat, whatever tab is in front; its map is `mac/README.md`, "Mac chat", "Desk chat mode". A listener start and a reconnect land in Mac mode. The phone's own Mac mode always drives the desk's tabs in Mac mode.

| Printed label | GameController element | Mac voice action |
|---|---|---|
| A | Button A | hold over 0.3 s: speak one part of a prompt, kept and not sent, with no tone; tap, with parts kept: send them as one prompt, with line breaks, to the tab the first part started in, with the release tone (parts mode, the default since 2026-11-17, `specs/multi-segment-prompts.md`; `mac/bin/va-a-mode hold-to-send` brings back the hold that speaks to the session in the tab in front at its release); double tap: say the status of the tab in front in one sentence (working, waiting for you or done), then "N in background." when it has tasks running there, typing nothing (since 2026-11-13; Y's double tap until 12:38; the count since 2026-11-14) |
| Y | Button Y | hold over 0.3 s: open a new coordinator tab, brought to the front, and say its name; the take names it (since 2026-11-14), and A held next sends its first prompt; double tap: ask the tab in front "Is the work in this tab complete, and can it be closed?" (since 2026-11-13, 12:38) |
| B | Button B | hold 0.5 s: yes (allow a permission request, or with none send "Yes, proceed.", "Go ahead." until 2026-11-14); double tap: ask the tab in front "What's open and what's the next step?" (since 2026-11-13; before, the hold asked it); tap, after 0.4 s with no second tap: play. Resume a paused summary from where it is, or skip a playing one 5 s ahead (since 2026-11-13, 19:38; 5 s since 2026-11-15, 10 s from 2026-11-14, 15:49 until then, 5 s before), or with neither play the last one of the tab in front from its start (since 2026-11-14), or its summary still waiting unheard when that is newer (since 2026-11-17, AO-13) |
| X | Button X | hold 0.5 s: no (deny a permission request, or with none send "I didn't follow your last reply. Explain it again in more detail, in plain words.", since 2026-11-16; "Pause for now." until then); double tap: ask for a two-sentence recap of what was recently completed; tap: go back. Pause a summary at once, or with one paused take it 10 s back at once, with a tick, still paused (since 2026-11-13, 19:36, 5 s until 2026-11-14, 15:49; B resumes it), or with neither, after 0.4 s with no second tap, cancel A's kept parts with the nothing tone (since 2026-11-17, `specs/multi-segment-prompts.md`, decision 30; three quick falling notes until decision 32, 2026-11-18), or with none kept leave the last one of the tab in front paused 10 s before its end, with a tick, for B to play (since 2026-11-14). Pressed during an A, Y or Start take: drop the take at once, with the nothing tone, nothing typed and Y's new tab closed, and during one of A's parts every part kept; that press does nothing else (since 2026-11-15, `specs/archive/button-remap.md`) |
| R | Right Shoulder | hold 0.5 s: accept Claude Code's suggested reply in the tab in front, the dim text in its input line, or with no suggestion send "Go with your recommendation."; double tap: ask "What is your recommendation?". It allows no permission request since 2026-11-13 (B does) |
| L | Left Shoulder | tap: go to the next tab with a waiting permission request, then with a waiting summary, oldest first in each (newest first until 2026-11-14), and play it; a soft tone when nothing waits. Double tap: say the name of the tab in front, with the same working and background tail as a landing. Hold 2 s (0.5 s until 2026-11-16; a shorter press is a tap): close the tab in front, then go to the tab a tap would pick, or with none, the tab whose Claude session was last active |
| Start | Button Menu (measured 2026-11-11 with `va-listen --probe`) | tap, speak a command for the tab in front (`/clear`, `/copy`, `/restart`, `/rename <name>`, `/model`, `/effort`, paste, close tab and the rest, or "open <repo>" / "go to <repo>", which brings a Supacode repo to the front for Y's next tab), tap again; it ends by itself after 15 s (10 s until 2026-11-19). Tapped, not held, since held 8 s it turns the controller off (2026-11-12). The take begins once 0.4 s pass after the tap's release with no second press, and a double tap toggles desk chat mode, saying "Chat mode, <category>." or "Mac mode." (since 2026-11-22, `specs/desk-chat-mode.md`; in chat mode a single tap plays the nothing tone). Pressed with Select, the lock's chord (the Select and Start row), and its tap doesn't count |
| Select | Button Options (measured 2026-11-11) | tap (released before 0.5 s): the summaries' next persona, standard (the only one that ships, since 2026-11-17), then this Mac's own in `mac/personas/local/`, said by name in its own voice (`VA_PERSONA_VOICES`; since 2026-11-14, `specs/archive/select-persona-voice.md`; a single tap from 2026-11-12, a double tap from 2026-11-13); double tap: the next favorite voice (`VA_VOICE_FAVORITES`), said by name in that voice and kept as the persona's (since 2026-11-14; a single tap from 2026-11-13). A longer hold does nothing; held 3 s it starts pairing. macOS binds Button Options to a system gesture (the only button so bound), which swallowed a quick second press until the listener opted it out (2026-11-13). Pressed with Start, the lock's chord (next row), and neither tap counts |
| Select and Start | both, held together | 1 s: lock the controller, or unlock it, with a tone on the Mac at 1 s (let go then: Select held 3 s pairs, Start held 8 s turns the controller off); in Mac mode and desk chat mode. Locked, every press and the D-pad does nothing but a low tone, at most once per 2 s. A headset drop locks it too and holds the Mac's speech off its speakers until the unlock or the headset's return (since 2026-11-25, `specs/controller-lock.md`; `mac/README.md`, "Controller lock"). Released before 1 s, nothing toggles; a ragged release fires no Select tap |
| D-pad | the dpad `Left Thumbstick` (its buttons Left Thumbstick Up, Down, Left, Right are not used) | left, right: round every tab, in every worktree, in the order each was last in front (since 2026-11-14): right from the last tab toward the oldest, left from the oldest the other way, with no time limit between presses; a move in the worktree in front speaks the tab's name, a move to another worktree the worktree's folder and then the tab's name, each followed for a Claude Code tab by "Working." and "N in background." when either is so ("Coordinator. Working, 2 in background."; since 2026-11-14, `specs/archive/mac-tab-activity.md`); while the visual summary window shows its reply page, they scroll the reply five lines instead, right up and left down, with no sound (in Mac mode a tick on the phone), or the nothing tone at its top or end (since 2026-11-17, AO-12; `mac/README.md`). Up, down: the visual summary window's pages (status, summary, spoken, reply; status, spoken, summary, reply until 2026-11-17, 20:42) with a tick, or "No window." with no window's server (since 2026-11-15, `specs/archive/mac-status-panel.md`; unassigned from 2026-11-14 until then, and before that the previous or next worktree with a Claude session), on the reply page too |

- **Double taps (R, B, X, Select, L, A and Y, since 2026-11-13):** a second press within 0.4 s of a tap's release; three or more taps count as one double tap. A and Y's taps are their takes too short to count, so their holds are unchanged. The window comes from the tap timings in `mac/README.md`, "Measured", and the rules are in its "Double taps".
- **D-pad (measured 2026-11-11):** `physicalInputProfile.dpads` has one element, `Left Thumbstick`, with x and y from −1 to 1: up y=+1, down y=−1, left x=−1, right x=+1. The matching `Left Thumbstick Up/Down/Left/Right` buttons are noisy: a right press also reported "Up down" from a 0.0039 value. The listener reads only the dpad's values: a direction fires once when one axis reaches ±0.5, and again only after both are back under 0.5. `mac/bin/va-listen --probe` prints the values.

## On the iPad (a third Zero 2 use, measured 2026-11-26)

The iPad chat's page (`specs/ipad-chat.md`) reads the Zero 2 in Chrome on iPadOS through the Gamepad API, in **Android mode (B + Start) only**, the mode the phone and the Mac use (Curtis, 2026-11-26, 13:22: the macOS, Switch and keyboard modes are skipped and not supported). Measured with the probe page (`mac/ipad/probe.html`, step 1) in Chrome 158 on iPadOS 26.6.1, read from `mac/run/ipad-probe.jsonl`:

- **Seen as** "8BitDo Zero 2 gamepad" (`id` "8BitDo Zero 2 gamepad Gamepad"), 16 buttons, 4 axes, `mapping` "" (not the standard layout, so the page maps the indices itself).
- **Listed only after a press:** no pad is listed at a page load; it appears at the first press after the load, which is seen in the same frame and counts. Connected before the load or after it, the same.
- **The map:**

| Printed label | Gamepad API |
|---|---|
| A | button 0 |
| B | button 1 |
| X | button 2 |
| Y | button 3 |
| L | button 4 |
| R | button 5 |
| Select | button 8 |
| Start | button 9 |
| D-pad left, right | axis 0, −1 and +1 |
| D-pad up, down | axis 1, −1 and +1 |

- **No side effects:** no press scrolled the page, went back or moved focus, and the on-screen keyboard didn't show with the pad.
- **Sound from a press:** a sound started from a pad press (the page polls the pad each animation frame, which WebKit doesn't count as a gesture) plays through Web Audio once the page's first tap has started its `AudioContext`, and not through a fresh `play()` of an `<audio>` element, which resolved but wasn't heard. A pad-started take records with no tap, once the mic was granted.
- **Bindings** (`specs/ipad-chat.md` steps 6 and 7, built 2026-11-26): the phone's chat-mode table above, in both of the page's views, with these differences: no Mac mode, so Start's taps are the nothing tone; no controller lock or speaker guard, so Select and Start held together only keep either tap from counting; no wake press and no reconnect line. `mac/README.md`, "Mac chat", "On the iPad", has them in full; the rules are the page's own `android/mac-chat/web/pad.js`.

## JOBY Impulse (camera shutter remote, phone only)

A one-button Bluetooth camera remote, the Android app's second controller type since SPEC v0.61 (`specs/archive/shutter-button.md`, `core/ControllerType.kt`). The app knows it by its device, never by its key, since its key is the phone's own volume-up code. While the app's key service is on, or Voice Actions is in front, every key from it is consumed, so none changes the volume, except the press that wakes the screen (below). With the service off and another app in front, each press raises the volume. It needs no setting and works next to the Zero 2. It isn't used on the Mac.

### Measured (Pixel 9 Pro XL, 2026-11-10)

Screen on and unlocked, with `adb shell getevent -lt` and `adb shell dumpsys input`:

| What | Result |
|---|---|
| Devices | Two external Bluetooth input devices at one address: "JOBY Impulse Consumer Control" (classes KEYBOARD, EXTERNAL) and "JOBY Impulse Keyboard" (KEYBOARD, ALPHAKEY, EXTERNAL). Neither has the gamepad source |
| Identity | bus `0x0005`, vendor `0x248a`, product `0x8266`, version `0x0111`; key layout `Generic.kl` |
| The button | `KEY_VOLUMEUP` (HID consumer usage `0x0c00e9`), from the Consumer Control device. The Keyboard device sent no keys |
| Tap | down, then up 150 ms later |
| Hold | one down, then one up 3.45 s later; the remote sends no repeats of its own |
| Two quick taps | two separate down and up pairs, 112 ms and 76 ms long, 110 ms apart |

Screen off, phone locked, Spotify playing on a Sonos speaker through Spotify Connect (not on the phone), with `getevent -lt` and `adb logcat`; three presses (a 4.9 s hold, a 443 ms press followed 75 ms later by a 150 ms press, and a 147 ms press):

| What | Result |
|---|---|
| Wakes the screen | Yes, all three times (`WAKE_REASON_WAKE_KEY`), within 5 ms of the down |
| The waking press | Its down and its up both went from the system straight to `MediaSessionService` (`dispatchVolumeKeyEvent, pkg=android`), Android's screen-off volume path, even the up of the 4.9 s hold, long after the screen was on. So the waking press never reaches the app (inferred from the path) |
| The press after the wake | The 150 ms press, 0.5 s after the wake, went the normal way (`pkg=com.android.systemui`, the volume dialog opened), the path the accessibility service filters (inferred) |
| Volume | Unchanged at 8 of 25, only because nothing was playing on the phone ("Nothing is playing on the music stream. Skipping volume event"). With music playing on the phone or the Shokz, the waking press would probably raise the volume, and the app can't consume it. Not measured |
| Idle | Its device id changed from 76 and 77 to 78 between the two tests, about 20 minutes apart, so it reconnected meanwhile |

Not measured yet: the waking press with music on the phone, a press over the lock screen with the screen already on, Android's `repeatCount` on a hold, the idle sleep and reconnect time, and whether the button opens the camera in any state. These are `android/ACCEPTANCE.md` JB1 to JB6.

**On the emulator** (`emulator-5554`, Android 17, 2026-11-14), the virtual remote `tools/va.sh shutter` (a uinput keyboard, "VA Test Shutter", vendor `0x248a`, product `0x8266`, `KEY_VOLUMEUP`) under `va.sh keytest`, before the app had a shutter type, logged `KEYTEST VOLUME_UP from "VA Test Shutter" vendor 0x248a product 0x8266: no type, via service`: the accessibility service is handed a volume key from an external device that isn't a gamepad. Not consumed, it went to `MediaSessionService` (`dispatchVolumeKeyEvent`) and opened the volume dialog, with the volume unchanged (nothing playing). With the shutter type, no press reached `MediaSessionService` (SPEC §5.9).

### Mapping (SPEC v0.61)

The phase is read at each press's down; a hold is 1 s (`Tuning.SHUTTER_HOLD_MS`; it was Y's cancel hold too until 2026-11-24, when Y's became the desk's 0.5 s).

| When | Press | Hold 1 s |
|---|---|---|
| Idle | Ask in the stored answer mode, at the release (the early mic and the link come up at the down) | Play the last reply again |
| Asked, before the start tone | Ignored | Ignored |
| Recording | Send, at the down | (nothing more) |
| Reply being prepared | Nothing | Cancel |
| Reply playing or paused | Pause, or resume | Cancel |
| Mac mode | Nothing | Back to chat mode ("Chat mode.") |

While the controller lock is on (above, `specs/controller-lock.md` D12) every press of the remote is ignored, with the locked cue; it has no Select or Start, so it can't unlock, but a headset connecting still lifts an automatic lock.

There's no barge-in (hold to cancel, then press to ask) and no discard gesture (send, then hold to cancel). On the Shokz mic a take with nothing said 10 s after the ask is dropped unsent, with the cancel tone (three falling notes; one tick until v0.62). With the screen off, the first press only wakes it: no start tone after a press means press again.
