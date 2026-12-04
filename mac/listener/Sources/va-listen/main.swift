import AppKit   // NSPasteboard, for Start's paste
import Foundation
import VoiceCore

// va-listen                                               read the controller until stopped
// va-listen --probe                                       print each controller press
// va-listen --once A|Y|start (--wav <file> | --record <seconds>)   run one hold's path
// va-listen --once B|X                                       allow (B) or deny (X) the tab in front's oldest spoken request, or with none send "Yes, proceed." or X's ask for more detail
// va-listen --nav up|down|left|right [--dry]                 one D-pad press: left and right first ask the window's POST /scroll (with a port file; a scroll or an edge ends the press there), then walk from run/recent-tabs.json, --dry printing the scroll question, posting nothing, and what it would focus and say; up and down the window's page, --dry printing the POST it would send, posting nothing
// va-listen --jump [--dry] [--front <tab id>]                one L press; --front stands in for the tab in front
// va-listen --name [--dry]                                   one L double tap: say the name of the tab in front
// va-listen --tap X [--front <tab id>]                       one X tap: pause, a step back while paused, or the last summary of the tab in front paused 10 s before its end
// va-listen --once R                                         one R hold: accept the suggested reply in the tab in front, or say its waiting request
// va-listen --accept <zmx session>                           the same for any session, in front or not
// va-listen --suggestion <zmx session>                       print the session's suggested reply, or nothing (read-only)
// va-listen --status [--dry]                                 A's double tap: say the status of the tab in front; --dry prints it (read-only)
// va-listen --open "<take>" --dry                            Start's "open <repo>" on a take's text: print the match, the focus command and the line (read-only)
// va-listen --route "<words>" [--dry] [--reply <file>]        a Start take's words past the exact phrases: the list-tabs phrases, the exact tab-name match and the router (specs/start-router.md); --dry prints the tabs, repos, call, outcome and line and acts on nothing; --reply's file stands in for the model's reply and nothing is sent. Run it with both, or it spends and acts
// va-listen --transcribe [--burst] <wav>                     transcribe a 16 kHz WAV with the configured engine (VA_STT_ENGINE) as a take, print it and log it; delivers nothing
// va-listen --control <op> [<dir>] [--sock <path>]           one request on the Mac chat's control socket (desk chat mode), its answer printed; --sock for a stand-in
// Paths come from the environment, set by mac/bin/va-listen from mac/config.sh.

let env = ProcessInfo.processInfo.environment
func need(_ name: String) -> String {
    guard let value = env[name], !value.isEmpty else {
        FileHandle.standardError.write(Data("va-listen: \(name) is not set; run mac/bin/va-listen\n".utf8))
        exit(64)
    }
    return value
}
let mac = need("VA_MAC"), run = need("VA_RUN"), model = need("VA_WHISPER_MODEL")

@discardableResult
func sh(_ arguments: [String], wait: Bool = true, capture: Bool = false) -> (status: Int32, output: String) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = arguments
    let pipe = Pipe()
    process.standardOutput = capture ? pipe : FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    // Not waitUntilExit: it spins the run loop and added 60 to 65 ms to every command, even
    // `true` (2026-11-12); the handler fires as the child exits. Set before run(), so it can't be missed.
    let exited = DispatchSemaphore(value: 0)
    if wait { process.terminationHandler = { _ in exited.signal() } }
    do { try process.run() } catch { return (127, "") }
    guard wait else { return (0, "") }
    let data = capture ? pipe.fileHandleForReading.readDataToEndOfFile() : Data()
    exited.wait()
    return (process.terminationStatus, String(decoding: data, as: UTF8.self))
}

/// Speak a reply without waiting. va-speak reads config.sh on each run for the engine and the lead.
/// `spokenMark`: the permission request it says, for va-speak to mark spoken (markSpokenWhenSaid).
func say(_ text: String, extraLeadMS: Int = 0, spokenMark: String? = nil) {
    sh(speakArguments(mac: mac, text: text, extraLeadMS: extraLeadMS, spokenMark: spokenMark), wait: false)
}

/// The tick: the microphone is live (A, Y or Start), B or X answered a permission request, or an L hold
/// is closing the tab. A press that says something has no tick (Curtis, 2026-11-13): a prompt a button
/// sends is said back (saySent), and Select says its voice or persona. Returns its lead.
@discardableResult @Sendable func tick() -> Int { playTone("/System/Library/Sounds/Tink.aiff", cue: .tick) }
/// The lower tone on releasing a hold that counts: recording has stopped and the take is being
/// transcribed. The tick's own sound a fifth lower (sounds/done.wav), so the two are a pair; until
/// 2026-11-13 it was Bottle.aiff, a short downward run. Called once the recorder has stopped
/// (`exitedAt`, va-record's exit as the listener saw it), and played off the main queue when
/// VoiceCore's doneToneStep says: doneToneDelayMS later, or once a headset still on its call link is
/// on music, polled as the music link watch does. Logs one `"event":"done tone"` line. A take X dropped
/// (Controller's dropTake) plays the nothing tone through the same wait (`sound`, `cue`, `event`), since a
/// tone on the call link as it closes is often not heard on the Shokz (doneToneStep). `unlessTake`:
/// desk chat mode's A and Y tap tones (chatNothingPressed's `afterTake`), dropped when a take has
/// started by the time it is checked (run/recording there: the tap's own marker went long before),
/// about 0.35 s after the tap's release, so a bounce or a quick second press doesn't hear it. A press
/// after that check still can: the tone is already in its lead (750 ms on the music link) and nothing
/// stops it. Not for a tone whose own delivery still holds the marker, such as a delivery's drop; Y's
/// drop and cancel tones and the send's nothing tones aren't guarded either (decide in use).
func doneTone(_ button: Button, exitedAt: Date?, sound: String? = nil, cue: RemoteCue = .done,
              event: String = "done tone", unlessTake: Bool = false) {
    let exited = exitedAt ?? Date()
    Thread.detachNewThread {
        Thread.sleep(until: exited.addingTimeInterval(Double(doneToneDelayMS) / 1000))
        var route = currentOutputRoute()
        var step = doneToneStep(elapsedMS: milliseconds(since: exited), route: route)
        while step == .wait {
            Thread.sleep(forTimeInterval: musicBackPollInterval)
            route = currentOutputRoute()
            step = doneToneStep(elapsedMS: milliseconds(since: exited), route: route)
        }
        guard case let .play(leadMS) = step else { return }
        if unlessTake, FileManager.default.fileExists(atPath: takeMarkerPath) {
            return log(["event": event, "button": button.rawValue, "after_ms": milliseconds(since: exited),
                        "ignored": "take started"])
        }
        let lead = playTone(sound ?? "\(mac)/sounds/done.wav", cue: cue, leadMS: leadMS)
        log(["event": event, "button": button.rawValue, "after_ms": milliseconds(since: exited),
             "route": route, "lead_ms": lead])
    }
}

/// A tap line's fields with the tap's times added (VoiceCore's TapTiming): `held_s`, and for a
/// double tap `first_held_s` and `gap_s`. A remote gesture's timing has none.
func withTiming(_ fields: [String: Any], _ timing: TapTiming) -> [String: Any] {
    fields.merging(timing.logFields.mapValues { $0 as Any }) { _, new in new }
}

func log(_ fields: [String: Any]) {
    var line = fields
    let formatter = DateFormatter()
    formatter.dateFormat = "HH:mm:ss"
    line["at"] = formatter.string(from: Date())
    guard let data = try? JSONSerialization.data(withJSONObject: line, options: [.sortedKeys]) else { return }
    let url = URL(fileURLWithPath: "\(run)/listener.log")
    if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
    guard let handle = try? FileHandle(forWritingTo: url) else { return }
    handle.seekToEndOfFile()
    handle.write(data + Data("\n".utf8))
    try? handle.close()
}

func milliseconds(since start: Date) -> Int { Int(Date().timeIntervalSince(start) * 1000) }

/// Y's new tab: opened by va-new at the tick (or at delivery), running a coordinator (VA_COORDINATOR,
/// default `coo`, with either agent) with no prompt and no name yet; the take names it.
/// `front` is the zmx session that was in front before it opened: with a request waiting there, Y
/// says it instead of sending (remindInstead).
struct NewTab {
    let worktree: String, tab: String
    var front: String? = nil
    var session: String { zmxSession(tab: tab) }
}

let newSessionFailedSpeech = "Couldn't start a session."
/// How long Y waits for Claude to start in its new tab before giving up, and how often it looks.
let claudeStartTimeout = 15.0, claudeStartPoll = 0.2

/// Opens Y's new tab, in front, with bin/va-new and `arguments` after it (none for Y; the router's
/// new tab in a named repo, `--in <worktree>`, VoiceCore's newTabArguments). Logs va-new's exit and
/// output in `entry`.
func openNewTab(arguments: [String] = [], _ entry: inout [String: Any]) -> NewTab? {
    let front = aTarget(focusedTab: focusedTab())   // before va-new brings the new tab to the front
    // Noted before (a poll tick can see the tab while va-new still runs) and after (va-new can take seconds).
    listenerMoves.note(tab: nil)
    let result = sh(["\(mac)/bin/va-new"] + arguments, capture: true)
    listenerMoves.note(tab: nil)
    entry["new_exit"] = Int(result.status)
    entry["new_tab"] = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
    guard result.status == 0, let parsed = parseNewTab(result.output) else { return nil }
    return NewTab(worktree: parsed.worktree, tab: parsed.tab, front: front)
}

/// Closes a new tab whose take had no words, and removes its voice mark.
func closeNewTab(_ tab: NewTab, _ entry: inout [String: Any]) {
    listenerMoves.note(tab: nil)   // before and after, as openNewTab
    let status = sh(["supacode", "tab", "close", "--worktree", tab.worktree, "--tab", tab.tab, "--background"]).status
    listenerMoves.note(tab: nil)
    try? FileManager.default.removeItem(atPath: "\(run)/voice/\(tab.session)")
    entry["closed_tab"] = tab.tab
    if status != 0 { entry["close_exit"] = Int(status) }
}

/// A take with no words: close Y's tab if one was opened at the tick.
func discardNewTab(_ tab: NewTab?, _ entry: inout [String: Any]) {
    if newTabStep(hasWords: false, opened: tab != nil) == .close, let tab { closeNewTab(tab, &entry) }
}

/// Waits until the session is a live Claude Code session (its ~/.claude/sessions file has appeared).
func waitForClaude(_ session: String) -> Bool {
    let deadline = Date().addingTimeInterval(claudeStartTimeout)
    while Date() < deadline {
        if liveClaudeSessions()[session] != nil { return true }
        Thread.sleep(forTimeInterval: claudeStartPoll)
    }
    return false
}

/// Whisper on a take's WAV, with the vocabulary and the repos' names as its prompt: the text, cleaned
/// and with the names' casing fixed. Adds `whisper_ms`, and `error` when whisper-cli failed.
func whisperTranscript(wav: String, names: [String], _ entry: inout [String: Any]) -> String {
    // The repos' spoken names, for Start's "open <repo>": Whisper's prompt only, not the casing fix.
    let repos = sh(repoListArguments, capture: true)
    let hints = hintNames(vocabulary: names, worktrees: repos.status == 0 ? parseWorktreeList(repos.output) : [])
    var whisperArguments = ["whisper-cli", "-m", model, "-f", wav, "-l", "en", "-nt"]
    if let prompt = whisperPrompt(hints) { whisperArguments += ["--prompt", prompt] }
    let started = Date()
    let whisper = sh(whisperArguments, capture: true)
    entry["whisper_ms"] = milliseconds(since: started)
    if whisper.status != 0 { entry["error"] = "whisper-cli exited \(whisper.status)" }
    return fixNameCasing(cleanTranscript(whisper.output), names: names)
}

/// The take's text from the configured engine: Scribe Realtime's when its session completed within
/// the budget (cleaned and cased as Whisper's is, Decision 12), or Scribe v3 batch's (its tags and
/// pause marks kept, empty when it has nothing else, cased; specs/scribe-stt.md step 6), else
/// Whisper's on the WAV. Adds the STT fields (VoiceCore's sttFields, `stt_ms` from `released`) and the
/// engine's own. `whisperOnly`: `--once`'s takes, Whisper whatever the engine, so a hand-run take makes
/// no paid call.
func transcript(wav: String, released: Date, scribe: ScribeSession?, whisperOnly: Bool = false,
                _ entry: inout [String: Any]) -> String {
    // Read at every take, so an edit to vocabulary.txt applies without a restart.
    let names = vocabularyNames((try? String(contentsOfFile: "\(mac)/vocabulary.txt", encoding: .utf8)) ?? "")
    var text: String?, fallback: ScribeFallback?
    if let scribe {
        let result = scribe.result()
        scribe.close()
        entry.merge(scribe.logFields) { _, new in new }
        text = result.text.map { fixNameCasing(cleanTranscript($0), names: names) }
        fallback = result.fallback
    } else if sttEngine == .scribeBatch, !whisperOnly {
        let result = scribeBatchTranscript(wav: wav, names: names, &entry)
        text = result.text.map { scribeBatchSpeech($0, names: names) }
        fallback = result.fallback
    }
    let delivered: STTEngine = text == nil ? .whisper : scribe != nil ? .scribe : .scribeBatch
    let words = text ?? whisperTranscript(wav: wav, names: names, &entry)
    let date = DateFormatter()
    date.dateFormat = "yyyy-MM-dd"
    entry.merge(sttFields(date: date.string(from: Date()), delivered: delivered, engine: sttEngine,
                          sttMS: milliseconds(since: released), fallback: fallback)) { _, new in new }
    return words
}

/// A, Y or Start released after a hold that counted: transcribe the take and deliver it. `newTab` is Y's
/// tab if it was opened at the tick; it is closed when the take has no words. `scribe` is the take's
/// session when the engine streams; `released` starts the budget and `stt_ms`.
func deliver(_ button: Button, wav: String, held: Double, level: Float? = nil, timing: [String: Any] = [:],
             newTab: NewTab? = nil, released: Date = Date(), scribe: ScribeSession? = nil, chat: Bool = false,
             delivery: Int? = nil, whisperOnly: Bool = false) {
    var entry: [String: Any] = ["button": button.rawValue, "held_s": held]
    entry.merge(timing) { current, _ in current }
    if let newTab { entry["new_tab"] = "\(newTab.worktree) \(newTab.tab)"; entry["opened_at"] = "tick" }
    if let level {
        entry["level_db"] = levelDB(level)
        if isSilent(level: level) {
            scribe?.close()   // no commit (Decision 12)
            discardNewTab(newTab, &entry)
            entry["said"] = emptySpeech
            entry["ignored"] = "silent take"
            log(entry)
            return say(emptySpeech, extraLeadMS: silentTakeExtraLeadMS)
        }
    }
    let heard = transcript(wav: wav, released: released, scribe: scribe, whisperOnly: whisperOnly, &entry)
    // Scribe v3 batch's tags and marks go only where they are the user's words to a model: Start's
    // phrases and commands and a tab's name get the words alone (VoiceCore's speechTagsKept).
    let text = speechTagsKept(button, chat: chat) ? heard : cleanTranscript(heard)
    defer { log(entry) }
    deliverTranscript(button, text, newTab: newTab, chat: chat, delivery: delivery, &entry)
}

/// `va-listen --transcribe [--burst] <wav>`: the file through the configured engine, as a take (with
/// scribe-batch, the file's PCM in one request after the release, `--burst` changing nothing): with
/// Scribe Realtime, its PCM from the first sound, in chunks of one 16 kHz tap buffer (transcribeChunkSamples) at
/// real pace with the commit rule applied as it goes, or all at once with `--burst` (the stub test
/// only); the release after the last chunk, so `stt_ms` counts from the final commit. Prints the text
/// and logs the STT fields as `"event":"transcribe"`. Delivers nothing, stops no speech and writes no
/// run/hold or run/recording, so it can run beside the live listener.
func transcribeFile(_ path: String, burst: Bool) -> Never {
    guard let data = FileManager.default.contents(atPath: path), let pcm = wavPCM16k(data) else {
        FileHandle.standardError.write(Data("va-listen: \(path) is not a 16 kHz mono 16-bit WAV\n".utf8))
        exit(1)
    }
    var entry: [String: Any] = ["event": "transcribe", "file": (path as NSString).lastPathComponent]
    var session: ScribeSession?
    let start = Date()
    if sttEngine.streams {
        let scribe = ScribeSession(pressedAt: start)
        scribe.open()
        let chunks = pcmChunks(pcm, samples: transcribeChunkSamples)
        let chunkSeconds = Double(transcribeChunkSamples) / Double(scribeSampleRate)
        for (index, chunk) in chunks.enumerated() {
            scribe.audio(chunk.base64EncodedString())
            if !burst { Thread.sleep(until: start.addingTimeInterval(Double(index + 1) * chunkSeconds)) }
        }
        entry["audio_s"] = Double(pcm.count / 2) / Double(scribeSampleRate)
        session = scribe
    }
    let released = Date()
    session?.finish(releasedAt: released)
    let text = transcript(wav: path, released: released, scribe: session, &entry)
    entry["text"] = text
    log(entry)
    print(text)
    exit(0)
}

/// `--transcribe`'s chunk: one tap buffer of 4096 frames at 16 kHz (256 ms), the Bluetooth headset's,
/// which most takes are on (1,047 of 1,263).
let transcribeChunkSamples = 4096

/// A take's words, from Whisper (deliver) or from the phone (a remote take, Controller.swift's
/// remoteLine), sent as the button sends them: A's to the tab in front, Start's as a command, Y's as
/// the name of a new tab (a /rename), opened now when `newTab` is nil (a hold released before its
/// tick, or a remote take, which has no tick on the Mac). An empty text is "Didn't catch that.",
/// closing `newTab`. A desk take pressed in chat mode (`chat`, specs/desk-chat-mode.md) goes to the
/// live chat instead, whatever tab is in front: A's as a line, Y's as a new conversation
/// (deliverToChat), `delivery` its number for a Y drop (ChatDeliveries). Fills `entry`; the caller logs it.
func deliverTranscript(_ button: Button, _ text: String, newTab: NewTab? = nil, chat: Bool = false,
                       delivery: Int? = nil, _ entry: inout [String: Any]) {
    entry["text"] = text
    guard !text.isEmpty else {
        discardNewTab(newTab, &entry)
        entry["said"] = emptySpeech
        return say(emptySpeech)
    }
    let textFile = "\(run)/take.txt"
    try? text.write(toFile: textFile, atomically: true, encoding: .utf8)

    let sendStarted = Date()
    if chat, button == .a || button == .y {
        deliverToChat(button, textFile: textFile, delivery: delivery, &entry)
        entry["deliver_ms"] = milliseconds(since: sendStarted)
        return
    }
    switch button {
    case .a:
        guard let (session, target) = frontTakeTarget(&entry) else { return }
        if remindInstead(session, &entry) { return }
        switch target {
        case .agent(let claude):
            if let refusal = typingRefusal(status: claude.status) {
                entry["status"] = claude.status ?? "none"
                entry["said"] = refusal
                return say(refusal)
            }
        case .chat, .none:
            return   // frontTakeTarget refused a chat tab in Mac mode (decision 10) and said why
        }
        send(textFile, to: session, &entry)
    case .start:
        // The exact phrases first, in VoiceCore's startStep order; the rest goes to the router (Router.swift).
        switch startStep(text, agent: agent) {
        case .voiceSwitch(let on): return switchVoice(on, &entry)
        case .openChat: return openChat(&entry)
        case .openTalk: return openTalk(&entry)
        case .openRepo(let name):
            // With routing on, a repo miss goes on to the router (settled 9); off, it says "I know …" as before.
            if openRepo(name, missGoesOn: routerOn(), &entry) { return }
            route(text, &entry)
        case .paste: return paste(&entry)
        case .closeTab: return closeTab(&entry)
        case .command(let command): runCommand(command, &entry)
        case .route: route(text, &entry)
        }
    case .y:
        // The take names the new tab; the first prompt is the next A's, to the tab in front.
        guard let command = newTabRename(text) else {
            discardNewTab(newTab, &entry)
            entry["said"] = emptySpeech
            return say(emptySpeech)
        }
        entry["command"] = command
        try? command.write(toFile: textFile, atomically: true, encoding: .utf8)
        var tab = newTab
        if newTabStep(hasWords: true, opened: tab != nil) == .open {
            entry["opened_at"] = "release"
            tab = openNewTab(&entry)
        }
        print(entry["new_tab"] as? String ?? "")
        guard let tab else {
            entry["said"] = newSessionFailedSpeech
            return say(newSessionFailedSpeech)
        }
        // A request waiting in the tab that was in front: say it, and send nothing.
        if let front = tab.front, remindInstead(front, &entry) { return closeNewTab(tab, &entry) }
        nameNewTab(tab, command: command, said: newTabNamedSpeech(command), &entry)
    case .b, .x, .l, .r, .select:
        break
    }
    entry["deliver_ms"] = milliseconds(since: sendStarted)
}

/// A new tab's path from its rename on, Y's and the router's new tab's (specs/start-router-actions.md,
/// settled 5): the wait for its session (waitForClaude, both agents), `command` (its /rename) typed
/// with va-send, then `said`, or the refusal or "Couldn't start a session." Logs `session`,
/// `ready_ms` and `send_exit`.
func nameNewTab(_ tab: NewTab, command: String, said: String, _ entry: inout [String: Any]) {
    entry["session"] = tab.session
    // The coordinator has been starting since the tab opened; type the rename once it is up.
    let waitStarted = Date()
    let ready = waitForClaude(tab.session)
    entry["ready_ms"] = milliseconds(since: waitStarted)
    guard ready else {
        entry["said"] = newSessionFailedSpeech
        return say(newSessionFailedSpeech)
    }
    let textFile = "\(run)/take.txt"
    try? command.write(toFile: textFile, atomically: true, encoding: .utf8)
    let status = sh(["\(mac)/bin/va-send", tab.session, textFile]).status
    entry["send_exit"] = Int(status)
    let speech = refusalSpeech(sendExit: status) ?? said
    entry["said"] = speech
    say(speech)
}

/// Start's target (A's is frontTakeTarget): the tab in front in Supacode, whether it was started by
/// voice or typed, if it runs Claude: its zmx session and Claude session. Otherwise says why and
/// returns nil; with `dry`, prints why instead.
func frontSession(dry: Bool = false, _ entry: inout [String: Any]) -> (String, ClaudeSession)? {
    func refuse(_ speech: String) {
        entry["said"] = speech
        if dry { print("say: \(speech)") } else { say(speech) }
    }
    guard let session = aTarget(focusedTab: focusedTab()) else {
        refuse(noSessionSpeech)
        return nil
    }
    entry["session"] = session
    guard let claude = liveClaudeSessions()[session] else {
        refuse(noSessionInTabSpeech(agent))
        return nil
    }
    return (session, claude)
}

/// A Start command typed into the tab in front, an exact one or one the router chose: the tab in
/// front's session (frontSession), a waiting request said instead (remindInstead), the dialog refusal
/// (typingRefusal), va-send, then the command's confirmation (slashCommandSpeech). With `dry`, prints
/// what it would type and say, and types, says and marks nothing (requestReminder for remindInstead,
/// as statusTapped's).
func runCommand(_ command: String, dry: Bool = false, _ entry: inout [String: Any]) {
    entry["command"] = command
    func speak(_ speech: String) {
        entry["said"] = speech
        if dry { print("say: \(speech)") } else { say(speech) }
    }
    guard let (session, claude) = frontSession(dry: dry, &entry) else { return }
    if dry {
        if let reminder = requestReminder(requests(in: session, waitingRequests())) { return speak(reminder) }
    } else if remindInstead(session, &entry) {
        return
    }
    if let refusal = typingRefusal(status: claude.status) {
        entry["status"] = claude.status ?? "none"
        return speak(refusal)
    }
    if dry {
        print("type: \(command) into \(session)")
        return speak(slashCommandSpeech(command, agent: agent))
    }
    let textFile = "\(run)/take.txt"
    try? command.write(toFile: textFile, atomically: true, encoding: .utf8)
    if send(textFile, to: session, &entry) == 0 {   // send says why it wasn't
        speak(slashCommandSpeech(command, agent: agent))
    }
}

/// A's target in Mac mode: frontSession's. With none, says so as frontSession does and returns nil. A
/// Mac chat's tab in front (bin/va-chat's marker, specs/archive/mac-chat.md, step 6) is refused with
/// "Double tap Start for chat mode." (specs/desk-chat-mode.md, decision 10), from the desk and the
/// remote alike: chat mode is the one way to talk to the chat from the controller. The chat markers
/// are read only when the tab has no agent session, so an agent's tab costs nothing more.
func frontTakeTarget(_ entry: inout [String: Any]) -> (String, ATakeTarget)? {
    guard let session = aTarget(focusedTab: focusedTab()) else {
        entry["said"] = noSessionSpeech
        say(noSessionSpeech)
        return nil
    }
    entry["session"] = session
    let agents = liveClaudeSessions()
    let target = aTakeTarget(session: session, agents: agents,
                             chats: agents[session] == nil ? liveChatSessions() : [:])
    if target == .none {
        entry["said"] = noSessionInTabSpeech(agent)
        say(noSessionInTabSpeech(agent))
        return nil
    }
    if let refusal = macModeRefusal(target) {
        entry["chat_tab"] = true
        entry["said"] = refusal
        say(refusal)
        return nil
    }
    return (session, target)
}

/// Start's "voice on" and "voice off": the voice switch, with bin/va-voice. Needs no tab in front.
func switchVoice(_ on: Bool, _ entry: inout [String: Any]) {
    entry["command"] = on ? "voice on" : "voice off"
    let status = sh(voiceSwitchArguments(mac: mac, on: on)).status
    if status != 0 { entry["voice_exit"] = Int(status) }
    let speech = status == 0 ? voiceSwitchSpeech(on: on) : voiceSwitchFailedSpeech
    entry["said"] = speech
    say(speech)
}

/// Start's "open chat": a new tab in front running the Mac chat, by `va-new --chat`, in the worktree
/// Y's tab would open in. The chat writes its own marker (run/chat/<pid>.json) with the tab's
/// ZMX_SESSION, by which A's takes find it. Says so at once, without waiting for the chat to start.
/// The router's open_chat runs it too; with `dry`, prints the command and the line, and opens and
/// says nothing.
func openChat(dry: Bool = false, _ entry: inout [String: Any]) {
    entry["command"] = "open chat"
    if dry {
        print("run: \(openChatArguments(mac: mac).joined(separator: " "))")
        entry["said"] = chatOpenedSpeech
        return print("say: \(chatOpenedSpeech)")
    }
    listenerMoves.note(tab: nil)   // before and after, as openNewTab
    let result = sh(openChatArguments(mac: mac), capture: true)
    listenerMoves.note(tab: nil)
    entry["new_exit"] = Int(result.status)
    entry["chat_tab"] = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
    let speech = result.status == 0 ? chatOpenedSpeech : openChatFailedSpeech
    entry["said"] = speech
    say(speech)
}

/// Start's "open a new talk tab": a new tab in front running the talk launcher, by `va-new --talk`,
/// in the worktree Y's tab would open in, as "open chat" opens a chat (specs/talk-mode.md, step 9).
/// Says so at once, without waiting for the session to start. The router's open_talk runs it too;
/// with `dry`, prints the command and the line it says when the launcher is set up, and opens and
/// says nothing.
func openTalk(dry: Bool = false, _ entry: inout [String: Any]) {
    entry["command"] = "open talk tab"
    if dry {
        print("run: \(openTalkArguments(mac: mac).joined(separator: " "))")
        entry["said"] = talkOpenedSpeech
        return print("say: \(talkOpenedSpeech) (\"\(openTalkSpeech(status: 3))\" with no launcher of ours)")
    }
    listenerMoves.note(tab: nil)   // before and after, as openNewTab
    let result = sh(openTalkArguments(mac: mac), capture: true)
    listenerMoves.note(tab: nil)
    entry["new_exit"] = Int(result.status)
    entry["talk_tab"] = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
    let speech = openTalkSpeech(status: result.status)   // "Talk isn't set up." for no launcher of ours
    entry["said"] = speech
    say(speech)
}

/// Start's "open <repo>" and "go to <repo>", the match: the repo's main worktree from Supacode's live
/// list, brought to the front (focusRepo), or on a tie the repos it knows. Like the voice switch it
/// needs no tab in front and acts with a request waiting, since it types into no tab. A miss, with
/// `missGoesOn` (routing on), says nothing and returns false: the take goes on to the exact tab-name
/// match and the router (specs/start-router.md, settled 9); without it (routing off), it says the
/// repos it knows as a tie does, as before the router (the coordinator's call, 2026-11-17). With
/// `dry`, prints the match, the focus command and the line, and focuses and says nothing.
@discardableResult
func openRepo(_ name: String, missGoesOn: Bool = false, dry: Bool = false, _ entry: inout [String: Any]) -> Bool {
    entry["command"] = "open"
    entry["repo_name"] = name
    let list = sh(repoListArguments, capture: true)
    let worktrees = list.status == 0 ? parseWorktreeList(list.output) : []
    var speech = reposUnreadableSpeech
    if worktrees.isEmpty {
        if list.status != 0 { entry["list_exit"] = Int(list.status) }
        if dry { print("repos: none") }
    } else {
        switch matchRepo(name, worktrees: worktrees) {
        case .match(let worktree):
            if dry { print("match: \(worktreeFolder(worktree))") }
            speech = focusRepo(worktree, dry: dry, &entry)
        case .tie:
            entry["repo"] = "tie"
            if dry { print("match: tie") }
            speech = knownReposSpeech(worktrees)
        case .miss:
            entry["repo"] = "miss"
            if missGoesOn {
                entry.removeValue(forKey: "command")
                if dry { print("match: miss; on to the tab names and the router") }
                return false
            }
            if dry { print("match: miss") }
            speech = knownReposSpeech(worktrees)
        }
    }
    entry["said"] = speech
    if dry { print("say: \(speech)") } else { say(speech) }
    return true
}

/// Brings a repo's main worktree to the front, so Y's next tab opens there: "open <repo>"'s focus, and
/// the router's `open_repo`. Returns the line to say. With `dry`, prints the focus command and
/// focuses nothing.
func focusRepo(_ worktree: String, dry: Bool = false, _ entry: inout [String: Any]) -> String {
    entry["repo"] = worktree
    let arguments = openRepoArguments(worktree)
    if dry {
        print("focus: \(arguments.joined(separator: " "))")
        return openedRepoSpeech(worktree)
    }
    listenerMoves.note(tab: nil)   // before and after, as openNewTab
    let status = sh(arguments).status
    listenerMoves.note(tab: nil)
    if status != 0 { entry["focus_exit"] = Int(status) }
    return status == 0 ? openedRepoSpeech(worktree) : openRepoFailedSpeech(worktree)
}

/// A Select double tap: switch to the favorite voice after the current one (nextVoice) with
/// bin/va-favorite, which writes it to config.local.sh and keeps it as the current persona's (and
/// starts or stops the Kokoro server, as va-engine does), then say its name in the new voice, waiting
/// until it has been said, as selectPersonaTapped does. Off the main queue. `timing`, the double
/// tap's (withTiming), goes on its log line.
func selectVoiceTapped(timing: TapTiming = TapTiming()) {
    var entry = withTiming(["button": Button.select.rawValue, "tap": "double"], timing)
    defer { log(entry) }
    let started = Date()
    let from = sh(favoriteArguments(mac: mac, "current"), capture: true).output.trimmingCharacters(in: .whitespacesAndNewlines)
    let names = sh(favoriteArguments(mac: mac, "list"), capture: true).output.split(separator: "\n").map {
        $0.trimmingCharacters(in: .whitespaces)
    }.filter { !$0.isEmpty }
    entry["from"] = from
    var speech = voiceChangeFailedSpeech
    if let to = nextVoice(after: from, in: names) {
        let result = sh(favoriteArguments(mac: mac, to), capture: true)
        entry["to"] = to
        if result.status != 0 { entry["favorite_exit"] = Int(result.status) }
        if result.status == 0 { speech = voiceNameSpeech(to) }
    }
    entry["switch_ms"] = milliseconds(since: started)
    entry["said"] = speech
    writeQueueHold(seconds: queueHoldSeconds)   // the name's va-speak starts now, and holds the queue
    sh(speakArguments(mac: mac, text: speech))
}

/// A Select tap: switch to the persona after the current one (nextPersona) with bin/va-persona, which
/// writes it to config.local.sh and loads the persona's voice, then say the new persona's name in that
/// voice, waiting until it has been said, so switches run one after another do not overlap. Off the
/// main queue. `timing`, the tap's (withTiming), goes on its log line.
func selectPersonaTapped(timing: TapTiming = TapTiming()) {
    var entry = withTiming(["button": Button.select.rawValue, "tap": "single"], timing)
    defer { log(entry) }
    let started = Date()
    let from = sh(personaArguments(mac: mac, "current"), capture: true).output.trimmingCharacters(in: .whitespacesAndNewlines)
    let names = sh(personaArguments(mac: mac, "list"), capture: true).output.split(separator: "\n").map {
        $0.trimmingCharacters(in: .whitespaces)
    }.filter { !$0.isEmpty }
    let to = nextPersona(after: from, in: names)
    let result = sh(personaArguments(mac: mac, to), capture: true)
    entry["from"] = from
    entry["to"] = to
    entry["switch_ms"] = milliseconds(since: started)
    if result.status != 0 { entry["persona_exit"] = Int(result.status) }
    let speech = result.status == 0 ? personaSpeech(to) : personaSwitchFailedSpeech
    entry["said"] = speech
    writeQueueHold(seconds: queueHoldSeconds)   // the name's va-speak starts now, and holds the queue
    sh(speakArguments(mac: mac, text: speech))
}

/// Start's "paste": the clipboard's text (usually a reply taken with /copy) into the tab in front,
/// as one terminal paste, submitted. The reply's summary is spoken like A's.
func paste(_ entry: inout [String: Any]) {
    entry["command"] = "paste"
    guard let prompt = clipboardPrompt(NSPasteboard.general.string(forType: .string)) else {
        entry["said"] = emptyClipboardSpeech
        return say(emptyClipboardSpeech)
    }
    entry["pasted_chars"] = prompt.count
    let file = "\(run)/paste.txt"
    guard (try? prompt.write(toFile: file, atomically: true, encoding: .utf8)) != nil else { return }
    guard let (session, claude) = frontSession(&entry) else { return }
    if remindInstead(session, &entry) { return }
    if let refusal = typingRefusal(status: claude.status) {
        entry["status"] = claude.status ?? "none"
        entry["said"] = refusal
        return say(refusal)
    }
    if send(file, to: session, &entry, paste: true) == 0 {   // send says why it wasn't
        entry["said"] = pasteSpeech
        say(pasteSpeech)
    }
}

/// Start's "close tab": close the tab in front, unless its Claude session is mid-turn or on a
/// dialog, and remove its voice mark and saved summaries. With a tab afterClose picks (a waiting
/// request or summary, else the last active session), that tab comes to the front first, the close
/// is in the background, and the tab plays as L's does; with none, it says the name of the tab
/// Supacode put in front. `tick`, an L hold's (when it started and its lead): the speech after a
/// close waits until the tick has played (closeSpeechDelay), and the next press cancels it.
func closeTab(_ entry: inout [String: Any], tick: (at: Date, leadMS: Int)? = nil) {
    entry["command"] = "close tab"
    guard let tab = focusedTab(), let worktree = lines(["supacode", "worktree", "list", "--focused"]).first else {
        entry["said"] = noSessionSpeech
        return say(noSessionSpeech)
    }
    let session = zmxSession(tab: tab)
    entry["session"] = session
    if remindInstead(session, &entry) { return }
    let status = liveClaudeSessions()[session]?.status
    if let refusal = closeTabRefusal(status: status, agent: agent) {
        entry["status"] = status ?? "none"
        entry["said"] = refusal
        return say(refusal)
    }
    // With a tab to go to, it comes to the front first and the close is in the background, so the
    // closed tab's neighbor never shows (Curtis, 2026-11-13: it flashed when the close came first).
    let goTo = closeLanding(closing: tab)   // not `landing`, the landing speech's scheduler used below
    listenerMoves.note(tab: goTo?.target.tab)   // before the focus and the close, and again after
    for command in goTo.map({ focusCommands($0.target) }) ?? [] {
        let status = sh(command).status
        if status != 0 { entry["focus_exit"] = Int(status) }
    }
    let exit = sh(["supacode", "tab", "close", "--worktree", worktree, "--tab", tab] + (goTo == nil ? [] : ["--background"])).status
    listenerMoves.note(tab: goTo?.target.tab)   // with none, Supacode picks the tab in front
    guard exit == 0 else {
        entry["close_exit"] = Int(exit)
        entry["said"] = closeFailedSpeech
        return say(closeFailedSpeech)
    }
    entry["closed_tab"] = tab
    try? FileManager.default.removeItem(atPath: "\(run)/voice/\(session)")
    try? FileManager.default.removeItem(atPath: "\(run)/waiting/\(session)")
    let delay = tick.map { closeSpeechDelay(tickLeadMS: $0.leadMS, sinceTick: Date().timeIntervalSince($0.at)) } ?? 0
    if delay > 0 { entry["speech_delay_ms"] = Int(delay * 1000) }
    if let goTo {
        return arrive(at: goTo.target, name: goTo.name, session: goTo.session, focus: [], label: "close", dry: false,
                      after: delay, &entry)
    }
    var next: String?
    if let worktree = lines(["supacode", "worktree", "list", "--focused"]).first,
       let front = lines(["supacode", "tab", "list", "-w", worktree, "--focused"]).first {
        let tree = Worktree(id: worktree, tabs: lines(["supacode", "tab", "list", "-w", worktree]), focusedTab: front)
        next = spokenName(worktree: tree, tab: front,
                          title: title(ofTab: front, session: liveClaudeSessions()[zmxSession(tab: front)]))
    }
    let speech = closedTabSpeech(next: next)
    entry["said"] = speech
    guard delay > 0 else { return say(speech) }
    landing.schedule(after: delay) { { say(speech) } }
}

/// Types a text file into a session with va-send and says why if it was refused. A typed session
/// takes voice too: it gets a voice mark first, so its replies are spoken. Returns va-send's exit.
/// `quiet` says nothing on a refusal, for a caller that says it itself (a draft's, from its anchor).
@discardableResult
func send(_ textFile: String, to session: String, _ entry: inout [String: Any], paste: Bool = false,
          quiet: Bool = false) -> Int32 {
    let mark = "\(run)/voice/\(session)"
    let marked = !FileManager.default.fileExists(atPath: mark)
    if marked { FileManager.default.createFile(atPath: mark, contents: nil) }
    let status = sh(["\(mac)/bin/va-send"] + (paste ? ["--paste"] : []) + [session, textFile]).status
    entry["send_exit"] = Int(status)
    if marked {
        entry["marked"] = true
        if status != 0 { try? FileManager.default.removeItem(atPath: mark) }
    }
    if !quiet, let speech = refusalSpeech(sendExit: status) {
        entry["said"] = speech
        say(speech)
    }
    if status == 0 { dropHeard(session, &entry) }
    return status
}

/// Types a fixed reply into a session as its next prompt, through `send` (va-send, with the voice
/// mark), which says why when it is refused. Once sent, the reply is said (saySent). Logs it as
/// `reply`. Returns whether it was sent.
func sendReply(_ text: String, to session: String, _ entry: inout [String: Any]) -> Bool {
    let file = "\(run)/reply.txt"
    guard (try? text.write(toFile: file, atomically: true, encoding: .utf8)) != nil else { return false }
    entry["reply"] = text
    guard send(file, to: session, &entry) == 0 else { return false }
    saySent(text, &entry)
    return true
}

/// Says the line for a prompt a button has just sent (sentPromptSpeech), in the voice the rest of the
/// speech uses, without waiting. Logs it as `said`.
func saySent(_ prompt: String, _ entry: inout [String: Any]) {
    let speech = sentPromptSpeech(prompt)
    entry["said"] = speech
    sh(speakArguments(mac: mac, text: speech), wait: false)
}

/// B or X held with no spoken request, or R, B, X or Y double tapped (`double`), in the tab in front
/// (`front`, its zmx session). A request waiting there is said instead (for a hold, one still
/// unspoken; for a double tap, which answers none, any). Otherwise it types the quick reply into it
/// ("Yes, proceed.", X's explainAgainReply, or a double tap's question), unless its Claude session is on a
/// dialog. Returns whether it was sent.
func sendQuickReply(_ button: Button, double: Bool = false, front: String?, _ entry: inout [String: Any]) -> Bool {
    guard let text = quickReply(button, double: double) else { return false }
    func speak(_ speech: String) { entry["said"] = speech; say(speech) }
    guard let session = front else { speak(noSessionSpeech); return false }
    entry["session"] = session
    if remindInstead(session, &entry) { return false }
    guard let claude = liveClaudeSessions()[session] else { speak(noSessionInTabSpeech(agent)); return false }
    // As A: during a turn Claude Code queues the reply (a background task's turn often still wants
    // an answer, Curtis 2026-11-11); on a dialog the Return would answer it, so it isn't sent.
    if let refusal = typingRefusal(status: claude.status) {
        entry["status"] = claude.status ?? "none"
        speak(refusal)
        return false
    }
    return sendReply(text, to: session, &entry)   // send says why not; once sent, it says the reply (no tick)
}

/// B (allow) or X (deny) answers the oldest spoken permission request of the tab in front (`front`,
/// its zmx session; requestToAnswer) by writing its decision file. Logs the `decision`. Returns
/// whether there was one to answer; false for any other button (decisionData).
func answerRequest(_ button: Button, front: String?, _ entry: inout [String: Any]) -> Bool {
    guard let request = requestToAnswer(front: front, waitingRequests()),
          let data = decisionData(for: button, request: request) else { return false }
    try? data.write(to: URL(fileURLWithPath: requestFile(request, "decision")), options: .atomic)
    entry["session"] = request.session
    entry["decision"] = button == .b ? "allow" : "deny"
    return true
}

/// B or X held (minimumHold). B allows and X denies the oldest spoken permission request of the tab
/// in front (answerRequest), if there is one; otherwise the quick reply (sendQuickReply), which is
/// said back. Returns whether a request was answered, for the tick: a quick reply has none, since its
/// prompt said back is its acknowledgment.
@discardableResult
func answer(_ button: Button, held: Double) -> Bool {
    var entry: [String: Any] = ["button": button.rawValue, "held_s": held]
    let front = aTarget(focusedTab: focusedTab())
    let answered = answerRequest(button, front: front, &entry)
    if !answered { _ = sendQuickReply(button, front: front, &entry) }
    log(entry)
    return answered
}

/// R, B, X or Y double tapped: its question, typed into the tab in front as a quick reply
/// (sendQuickReply), which answers no request and gets its line said, with no tick. Y's comes from two
/// short takes (Controller's finishTake), and goes to the tab in front, never a new tab. Returns
/// whether it was sent. `timing`, the double tap's (withTiming), goes on its log line.
@discardableResult
func doubleTapped(_ button: Button, timing: TapTiming = TapTiming()) -> Bool {
    var entry = withTiming(["button": button.rawValue, "tap": "double"], timing)
    let sent = sendQuickReply(button, double: true, front: aTarget(focusedTab: focusedTab()), &entry)
    log(entry)
    return sent
}

/// A double tapped (Y's double tap until 2026-11-13, 12:38): the status of the session in the tab in
/// front, in one spoken sentence, with nothing typed into it and no tick, since it speaks (Curtis,
/// 2026-11-13). The lookups run on `work`, after any delivery. A voice request waiting there is said
/// instead (remindInstead), as for every double tap;
/// with no tab or no live session, the usual refusals. Otherwise the state line from its session file
/// (stateLine), then bin/va-status's sentence from its transcript, on `statusSentence`'s queue, said
/// as a summary with no session (not saved for replay, no waiting files), or the state line alone
/// when the call gives none (on either agent, since 2026-11-16). The tab's background tasks
/// (tabActivity) end the state line said alone, and follow the sentence ("… 2 in background."); the
/// line va-status gets has no count. A press that stops speech before the sentence
/// launches drops it. The speech queue is held from the tap until the speech has launched. `dry`
/// prints the state line and what it would say, and changes nothing. Logs one line, with `timing`, the
/// double tap's (withTiming).
func statusTapped(dry: Bool = false, timing: TapTiming = TapTiming()) {
    var entry = withTiming(["button": Button.a.rawValue, "tap": "double"], timing)
    if !dry { writeQueueHold(seconds: statusHoldSeconds) }
    /// Once speech has launched the long hold drops: va-speak holds the queue while it plays.
    func launched() {
        writeQueueHold(seconds: queueHoldSeconds)
        log(entry)
    }
    func refuse(_ speech: String) {
        entry["said"] = speech
        if dry { return print("say \"\(speech)\"") }
        say(speech)
        launched()
    }
    guard let session = aTarget(focusedTab: focusedTab()) else { return refuse(noSessionSpeech) }
    entry["session"] = session
    if dry {
        if let reminder = requestReminder(requests(in: session, waitingRequests())) { return refuse(reminder) }
    } else if remindInstead(session, &entry) {
        return launched()
    }
    guard let claude = liveClaudeSessions()[session] else { return refuse(noSessionInTabSpeech(agent)) }
    let now = Date().timeIntervalSince1970
    let modelState = stateLine(status: claude.status, activeAt: claude.activeAt, now: now)
    var state = modelState
    var activity: TabActivity?
    entry["status"] = claude.status ?? "none"
    entry["state"] = state
    /// va-status's sentence, from the session's transcript: Claude Code's, or Copilot's events.jsonl
    /// (copilotTranscriptPath; specs/archive/copilot-voice-parity.md, step 3), whose va-status runs
    /// bin/copilot-status.jq and copilot -p. The background count (tabActivity, tens of ms on a large
    /// transcript; Copilot's background subagents since specs/archive/mac-tab-sidebar.md, step 9)
    /// is read here, on the sentence's queue, so "Checking status." doesn't wait for it. It ends
    /// the state line, but va-status gets the line without it: the listener says it after the
    /// sentence, so the model never drops or rewords it (statusSpeech).
    func sentence() -> String {
        activity = tabActivity(of: claude)
        let background = activity?.background ?? 0
        state = stateLine(status: claude.status, activeAt: claude.activeAt, now: now, background: background)
        entry["state"] = state
        logActivity(&entry, activity)
        let started = Date()
        let transcript = agent == .copilot ? copilotTranscriptPath(home: home, session: claude)
                                           : transcriptPath(home: home, session: claude)
        let result = sh(statusArguments(mac: mac, transcript: transcript, state: modelState), capture: true)
        entry["status_ms"] = milliseconds(since: started)
        if result.status != 0 { entry["status_exit"] = Int(result.status) }
        return statusSpeech(result.status == 0 ? result.output : nil, state: state, background: background)
    }
    if dry {
        let said = sentence()
        print("state: \(state)")
        return print("say \"\(said)\"\(activityNote(activity))")
    }
    // "Checking status." at once, as R, B and X say a line for their prompts; the sentence
    // waits for it to end. A press that stops speech kills it, and drops the sentence.
    let prompt = DispatchGroup()
    entry["prompt_said"] = statusPrompt
    prompt.enter()
    DispatchQueue.global().async { sh(statusPromptArguments(mac: mac)); prompt.leave() }
    var speech: String?
    statusSentence.schedule(after: 0, dropped: {
        entry["ignored"] = "a press stopped speech"
        if let speech { entry["not_said"] = speech }
        log(entry)
    }) {
        speech = sentence()
        prompt.wait()
        return {
            entry["said"] = speech
            writeQueueHold(seconds: queueHoldSeconds)
            sh(statusSentenceArguments(mac: mac, text: speech ?? state), wait: false)
            log(entry)
        }
    }
}

/// va-speak's state files: what plays now, and a summary an X tap paused.
var playingFile: String { "\(run)/playing.json" }
var pausedFile: String { "\(run)/paused.json" }

/// The va-speak that run/playing.json names, if it is still running.
func playingSpeaker() -> Int32? { playingSpeech()?.pid }

/// The va-speak that run/playing.json names, with its command line, if it is still running.
func playingSpeech() -> (pid: Int32, command: String)? {
    guard let data = FileManager.default.contents(atPath: playingFile), let pid = playingPid(data) else { return nil }
    return speakerCommand(pid).map { (pid, $0) }
}

/// `pid`'s command line when it is a running va-speak, or nil: a pid read from a run file may have
/// ended, and been reused by another process since.
func speakerCommand(_ pid: Int32) -> String? {
    let command = sh(["ps", "-o", "command=", "-p", String(pid)], capture: true).output
    return command.contains("bin/va-speak") ? command : nil
}

/// An X tap (released before X's hold counts), in its run (xTapAction): at its first release
/// (`.first`), pause the summary or replay that is playing, at once, or with one paused, move it a
/// step back (rewindPaused, never before its start) and keep it paused, with a tick (one press, one
/// tick, no speech; B resumes it), unless a press has just cancelled the pause; once the double
/// tap's window has passed (`.single`, the default,
/// as `--tap X` has it), unless the first release acted, stop any speech and leave the last summary
/// of the tab in front paused a step before its end (endPaused: position -10, counted from the end by
/// whoever plays it), with a tick and no speech, for B to play (Curtis, 2026-11-14); with none saved
/// where it can be offered (canRewindFromEnd), "Nothing to replay." (in desk chat mode the nothing
/// tone, nothingToReplay). `front` stands in for
/// Supacode's tab in front. A's kept parts change nothing (specs/parts-listen-between.md, decision 2).
/// In chat mode (`chatSession`, the live chat's zmx session, specs/desk-chat-mode.md, decision 2) the
/// tap from the end acts on the chat's last reply, not the front tab's.
/// Returns what it did; logs only that, with `timing`, the tap's (withTiming: its `held_s`).
/// `inOrder` (chat mode's taps at the press, on `chatPlayback`, specs/chat-bindings.md): a pause
/// returns only once va-speak has written it (pauseSettled), so the next tap finds the reply paused
/// and takes it 10 s back.
@discardableResult
func xTapped(timing: TapTiming = TapTiming(), tap: Tap = .single, actedAtFirst: Bool = false, front: String? = nil,
             chatSession: String? = nil, inOrder: Bool = false) -> XAction? {
    let speaker = playingSpeaker()
    // Only a tap that nothing is playing for, and whose run hasn't acted yet, looks further, so a pause doesn't wait.
    let further = !actedAtFirst && speaker == nil
    let pausedData = further ? FileManager.default.contents(atPath: pausedFile) : nil
    let paused = pausedData.flatMap(parsePaused)
    // The tab in front matters only for a single tap from the end, so a pause or rewind doesn't wait on Supacode.
    let session = tap == .single && further && paused == nil ? chatSession ?? aTarget(focusedTab: front ?? focusedTab()) : nil
    // At the desk only one with its audio here counts; in Mac mode any (canRewindFromEnd).
    let saved = session.flatMap { FileManager.default.contents(atPath: "\(run)/tmp/\($0)/last.json") }.flatMap(parseSavedSummary)
    let offered = saved.map { canRewindFromEnd($0, macMode: remoteActive()) } ?? false
    guard let action = xTapAction(tap, actedAtFirst: actedAtFirst, playing: speaker != nil,
                                  paused: paused != nil, saved: offered) else { return nil }
    var entry = withTiming(["button": Button.x.rawValue], timing)
    if chatSession != nil { entry["mode"] = DeskMode.chat.rawValue }
    defer { log(entry) }
    entry["tap"] = action.rawValue
    if let session { entry["session"] = session }
    switch action {
    case .pause:
        guard let speaker else { return action }
        entry["pid"] = Int(speaker)
        kill(speaker, SIGUSR1)
        if inOrder, !pauseSettled(by: speaker) { entry["ignored"] = "no pause written" }
    case .rewind:
        guard let paused, let rewound = pausedData.flatMap(rewindPaused) else { return action }
        // Never written back once a press that stops speech has cancelled the pause (replaceIfPresent).
        guard replaceIfPresent(pausedFile, with: rewound) else {
            entry["ignored"] = "pause cancelled"
            return action
        }
        entry["session"] = paused.session
        entry["from_s"] = paused.position
        entry["position_s"] = rewoundPosition(paused.position)
        tick()
    case .rewindFromEnd:
        stopSpeech()
        guard let session, let saved else { return action }
        let dir = "\(run)/waiting/\(session)"
        let waiting = waitingFiles((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).map { "\(dir)/\($0)" }
            .compactMap { file in (try? String(contentsOfFile: file, encoding: .utf8)).map { (file: file, text: $0) } }
        guard let pause = endPaused(session: session, saved: saved, waiting: waiting), let written = parsePaused(pause),
              (try? pause.write(to: URL(fileURLWithPath: pausedFile), options: .atomic)) != nil else {
            entry["ignored"] = "pause not written"
            return action
        }
        entry["position_s"] = written.position
        if !written.waiting.isEmpty { entry["waiting"] = written.waiting.count }
        tick()
    case .nothingToReplay:
        stopSpeech()
        nothingToReplay(chat: chatSession != nil, &entry)
    case .deny:
        break
    }
    return action
}

/// X or B with nothing to pause, rewind or replay: in desk chat mode (`chat`) the nothing tone, as on
/// the phone (specs/chat-bindings.md, decision 5; B mirrors it); in Mac mode "Nothing to replay.".
/// Notes which in `entry`.
func nothingToReplay(chat: Bool, _ entry: inout [String: Any]) {
    if chat {
        entry["played"] = "nothing tone"
        playTone(nothingSound(), cue: .nothing)
    } else {
        entry["said"] = nothingToReplaySpeech
        say(nothingToReplaySpeech)
    }
}

/// How long B's skip waits for the paused file after its SIGUSR1, and how often it looks: va-speak's
/// pause writes it in tens of milliseconds; one that never comes had ended first.
let skipPauseTimeout = 1.0, skipPausePoll = 0.02

/// The pause va-speak `pid` writes to run/paused.json after a SIGUSR1, or nil by skipPauseTimeout.
func pauseWritten(by pid: Int32) -> PausedSpeech? {
    let deadline = Date().addingTimeInterval(skipPauseTimeout)
    repeat {
        if let paused = FileManager.default.contents(atPath: pausedFile).flatMap({ parsePaused($0, pausedBy: pid) }) {
            return paused
        }
        Thread.sleep(forTimeInterval: skipPausePoll)
    } while Date() < deadline
    return nil
}

/// A B tap (released before B's hold counts), once the double tap's window has passed (bTapAction):
/// with a summary or replay playing, skip it a step ahead: pause it as X does (SIGUSR1), wait for its
/// run/paused.json, and replay it from a step past that (`skipped`), following a download still
/// running; a skip past the end finishes it as if it had played to the end, so its waiting files go
/// (va-speak). With one paused, resume it from exactly its position. With neither, stop any speech
/// and play the last summary of the tab in front from its start, from its saved audio, without the
/// tab's name, or say "Nothing to replay." when none is saved (in desk chat mode the nothing tone,
/// nothingToReplay) (Curtis, 2026-11-14: B is play; X's tap
/// did this until then). The replay plays to its end here, so this runs off the controller's queue.
/// In chat mode (`chatSession`, the live chat's zmx session, specs/desk-chat-mode.md, decision 2) the
/// replay is the chat's last reply, not the front tab's. Logs one line, with `timing`, the tap's
/// (withTiming: its `held_s`). `inOrder` (chat mode's taps, on `chatPlayback`, specs/chat-bindings.md):
/// it returns once the replay or resume it starts plays, not at its end (playReplay), so the next tap,
/// queued behind it, finds it playing and skips it; the line is logged at the playback's exit then.
func bTapped(timing: TapTiming = TapTiming(), chatSession: String? = nil, inOrder: Bool = false) {
    var entry = withTiming(["button": Button.b.rawValue], timing)
    if chatSession != nil { entry["mode"] = DeskMode.chat.rawValue }
    var logged = false   // a replay's line is logged by playReplay's `finished`
    defer { if !logged { log(entry) } }
    let speaker = playingSpeaker()
    var paused = speaker == nil ? FileManager.default.contents(atPath: pausedFile).flatMap(parsePaused) : nil
    // The tab in front matters only with neither, for the replay, so a skip or resume doesn't wait on Supacode.
    let session = speaker == nil && paused == nil ? chatSession ?? aTarget(focusedTab: focusedTab()) : nil
    let saved = session.flatMap { session in
        (try? FileManager.default.attributesOfItem(atPath: "\(run)/tmp/\(session)/last.json"))?[.modificationDate] as? Date
    }?.timeIntervalSince1970
    let dir = session.map { "\(run)/waiting/\($0)" }
    let names = dir.flatMap { try? FileManager.default.contentsOfDirectory(atPath: $0) } ?? []
    let action = bTapAction(playing: speaker != nil, paused: paused != nil, saved: saved, waiting: waitingKey(names))
    entry["tap"] = action.rawValue
    if action == .playWaiting, let session, let dir, let newest = waitingFiles(names).last {
        // The tab's unheard summary, as a landing plays it but without the name: its waiting files go
        // once it has played to the end, and it is saved for the next B.
        entry["session"] = session
        entry["played"] = newest
        stopSpeech()
        let text = arrivalSummaries([(try? String(contentsOfFile: "\(dir)/\(newest)", encoding: .utf8)) ?? ""])
            .joined(separator: " ")
        guard !text.isEmpty else { return nothingToReplay(chat: chatSession != nil, &entry) }
        let files = waitingFiles(names).map { "\(dir)/\($0)" }
        let speak = speakArguments(mac: mac, text: text, kind: "summary", session: session, waiting: files)
        if inOrder { playReplay(speak, inOrder: true) { _ in } } else { sh(speak, wait: false) }
        return
    }
    // When the replay or resume finds nothing to play (va-speak's exit 1), with the tap's line.
    func finished(_ status: Int32) {
        var line = entry
        line["replay_exit"] = Int(status)
        if status == 1 { nothingToReplay(chat: chatSession != nil, &line) }
        log(line)
    }
    if action == .replay || action == .nothingToReplay {
        if let session { entry["session"] = session }
        stopSpeech()
        if let session, action == .replay, let dir {
            // The waiting files that are the saved summary go once it has played to the end (savedWaiting),
            // so a summary heard in full this way doesn't play again on the next arrival.
            let waiting = waitingFiles(names).map { "\(dir)/\($0)" }
                .compactMap { file in (try? String(contentsOfFile: file, encoding: .utf8)).map { (file: file, text: $0) } }
            let own = FileManager.default.contents(atPath: "\(run)/tmp/\(session)/last.json").flatMap(parseSavedSummary)
                .map { savedWaiting($0, waiting: waiting) } ?? []
            if !own.isEmpty { entry["waiting"] = own.count }
            logged = true
            return playReplay(replayArguments(mac: mac, session: session, waiting: own), inOrder: inOrder, finished: finished)
        }
        return nothingToReplay(chat: chatSession != nil, &entry)
    }
    // The hold first, before the skip's pause too: once that va-speak exits nothing else holds a
    // permission request, and nothing holds a summary between the pause's removal and this replay's
    // start. The pause is removed before the replay, which writes a new one if paused.
    writeQueueHold(seconds: queueHoldSeconds)
    if action == .skip, let speaker {
        entry["pid"] = Int(speaker)
        kill(speaker, SIGUSR1)
        guard let pause = pauseWritten(by: speaker) else { entry["ignored"] = "no pause written"; return }
        entry["from_s"] = pause.position
        paused = pause.skipped
    }
    guard let paused else { return }
    entry["session"] = paused.session
    entry["position_s"] = paused.position
    try? FileManager.default.removeItem(atPath: pausedFile)
    logged = true
    playReplay(resumeArguments(mac: mac, paused: paused), inOrder: inOrder, finished: finished)
}

/// How long an in-order B tap waits for the playback it started to be playing (run/playing.json naming
/// it) before the next tap runs: va-speak writes it as its player starts, from saved audio at once.
let playbackStartTimeout = 1.5

/// A replay or resume (`arguments`, a va-speak command), `finished` given its exit status. With
/// `inOrder` false it waits for the playback's end, as B's tap always has, and calls `finished` before
/// it returns. With `inOrder` (chat mode's B, on `chatPlayback`) it returns once the playback plays,
/// has exited, or playbackStartTimeout has passed, and `finished` runs at its exit off the queue: the
/// playback itself never holds the queue, so a later tap can still skip or pause it.
func playReplay(_ arguments: [String], inOrder: Bool, finished: @escaping (Int32) -> Void) {
    guard inOrder else { return finished(sh(arguments).status) }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = arguments
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    process.terminationHandler = { finished($0.terminationStatus) }   // set before run(), so it can't be missed
    do { try process.run() } catch { return finished(127) }
    // /usr/bin/env and zsh exec in place, so va-speak's own pid, the one run/playing.json names, is this one.
    let pid = process.processIdentifier
    let deadline = Date().addingTimeInterval(playbackStartTimeout)
    while process.isRunning, Date() < deadline {
        if FileManager.default.contents(atPath: playingFile).flatMap(playingPid) == pid { return }
        Thread.sleep(forTimeInterval: skipPausePoll)
    }
}

/// After an in-order X tap's pause (SIGUSR1 to `pid`): its run/paused.json written and run/playing.json
/// no longer naming it, within skipPauseTimeout, so the next tap queued behind it finds the reply
/// paused and steps it back instead of pausing it again. Whether the pause came.
func pauseSettled(by pid: Int32) -> Bool {
    guard pauseWritten(by: pid) != nil else { return false }
    let deadline = Date().addingTimeInterval(skipPauseTimeout)
    while FileManager.default.contents(atPath: playingFile).flatMap(playingPid) == pid, Date() < deadline {
        Thread.sleep(forTimeInterval: skipPausePoll)
    }
    return true
}

/// A hold on A or Y starts here: stop any speech that is playing. va-speak goes in the same
/// call as its players, so it can't fall back to say; say is stopped after it for that reason.
/// Every press that stops speech also cancels a pause (A, Y, Start, the D-pad, an L press that
/// jumps); its summary stays in run/waiting/ unless it was heard in part (noteHeard) and a prompt is
/// then sent to its tab (dropHeard). It also
/// cancels a D-pad landing's name still in its quiet period, and A's status sentence still being
/// written, so neither can start during a take.
/// It first writes run/hold (queueHoldSeconds), so the hooks' speech queue doesn't start a summary
/// or request before this press's own speech has launched; written before the pkill, so a queued
/// va-speak that started just before it is stopped by it.
/// `keepingPause` (an A press in parts mode, specs/parts-listen-between.md, decision 7): a summary or
/// replay playing is paused as an X tap pauses it (SIGUSR1: va-speak writes run/paused.json and lets
/// its download finish), every other speech process stops but that va-speak, any download a pause
/// waits on, and their children, and a pause, the new one or one already there, stays, with nothing
/// noted as heard: the send tap's stopSpeech() (Controller's `draftSendTapped`), or a lone A tap's at
/// its release, ends it and notes it (decisions 4 and 10). Returns what it did, for the take's log line.
/// `pausing` false, with `keepingPause` (Start's toggle out of chat mode over the chat's playing reply
/// while another tab's summary is paused, ToggleStop.sparingPause): the speech playing is stopped
/// with the rest, not paused or spared, and the pause already there stays, its download spared.
@discardableResult
func stopSpeech(keepingPause: Bool = false, pausing: Bool = true) -> PressSpeech {
    writeQueueHold(seconds: queueHoldSeconds)
    landing.cancel()
    statusSentence.cancel()
    if keepingPause {
        let playing = pausing ? playingSpeech() : nil
        if let playing { kill(playing.pid, SIGUSR1) }
        // Spared: the va-speak being paused, the download a pause already there waits on, and a
        // playing replay's download, so a resume follows each to its end (speechPidsToStop).
        var sparing = Set<Int>()
        if let playing {
            sparing.insert(Int(playing.pid))
            if let download = replayDownloadPid(command: playing.command) { sparing.insert(download) }
        }
        // Only while it is still a running va-speak: run/paused.json has no timeout, and its pid may
        // have been reused by another process since (landing review, 2026-11-19).
        if let download = FileManager.default.contents(atPath: pausedFile).flatMap(parsePaused)?.downloadPid,
           speakerCommand(download) != nil {
            sparing.insert(Int(download))
        }
        let matching = sh(["pgrep", "-f", speechProcessPattern], capture: true).output
            .split(whereSeparator: \.isNewline).compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        if !matching.isEmpty {
            let parents = sparing.isEmpty ? [:] : parseParents(sh(["ps", "-axo", "pid=,ppid="], capture: true).output)
            for pid in speechPidsToStop(matching: matching, parents: parents, sparing: sparing) {
                kill(pid_t(pid), SIGTERM)
            }
        }
        sh(["pkill", "-x", "say"])
        return .keepPause
    }
    noteHeard()   // before the pkill and the paused file's removal: it reads what they end
    sh(["pkill", "-f", speechProcessPattern])
    sh(["pkill", "-x", "say"])
    try? FileManager.default.removeItem(atPath: pausedFile)
    return .stop
}

func usage() -> Never {
    FileHandle.standardError.write(Data("""
    usage: va-listen                          read the controller
           va-listen --probe                  print each controller press
           va-listen --once A|Y|start --wav <file>
           va-listen --once A|Y|start --record <seconds>
           va-listen --once B|X|R
           va-listen --nav up|down|left|right [--dry]
           va-listen --jump [--dry] [--front <tab id>]
           va-listen --name [--dry]
           va-listen --go <tab id> [--dry]
           va-listen --tap X [--front <tab id>]
           va-listen --accept <zmx session>
           va-listen --suggestion <zmx session>
           va-listen --status [--dry]
           va-listen --open "<take>" --dry
           va-listen --route "<words>" [--dry] [--reply <file>]
           va-listen --transcribe [--burst] <wav>
           va-listen --control <op> [<dir>] [--sock <path>]

    """.utf8))
    exit(64)
}

var arguments = Array(CommandLine.arguments.dropFirst())
if arguments.isEmpty { runController(probe: false) }
if arguments == ["--probe"] { runController(probe: true) }
if arguments.count >= 2, arguments[0] == "--nav", let direction = Direction(rawValue: arguments[1].lowercased()) {
    let dry = arguments.dropFirst(2) == ["--dry"]
    guard dry || arguments.count == 2 else { usage() }
    if pageStep(direction) != nil {
        pagePressed(direction, dry: dry)
        exit(0)
    }
    if scrollPressed(direction, dry: dry) { exit(0) }
    loadRecentTabs()   // a new walk from run/recent-tabs.json as saved; --dry leaves it as it is
    dpadPressed(direction, dry: dry)
    landing.wait()   // the name is spoken after the quiet period
    exit(0)
}
if arguments.first == "--open" {
    // Start's "open <repo>" on a take's text, dry only: the match, the focus command and the line,
    // read from Supacode's live list, with no focus and no sound.
    guard arguments.count == 3, arguments[2] == "--dry" else { usage() }
    switch startStep(arguments[1], agent: agent) {   // in deliverTranscript's order: "open chat" first
    case .openChat:
        print("open chat: \(openChatArguments(mac: mac).joined(separator: " "))")
        print("say: \(chatOpenedSpeech)")
    case .openTalk:
        print("open talk tab: \(openTalkArguments(mac: mac).joined(separator: " "))")
        print("say: \(talkOpenedSpeech)")
    case .openRepo(let name):
        var entry: [String: Any] = [:]
        openRepo(name, missGoesOn: routerOn(), dry: true, &entry)
    default:
        print("not an open command")
    }
    exit(0)
}
if arguments.first == "--route" {
    // The router on a take's words, past the exact phrases (as --open, no stopSpeech). Without
    // --reply it makes the real call, and without --dry it acts: a session runs it with both.
    guard arguments.count >= 2 else { usage() }
    var dry = false, reply: String?
    var rest = arguments.dropFirst(2)
    while let flag = rest.popFirst() {
        if flag == "--dry" { dry = true } else if flag == "--reply", let file = rest.popFirst() { reply = file } else { usage() }
    }
    var entry: [String: Any] = ["event": "route", "text": arguments[1]]
    route(arguments[1], dry: dry, replyFile: reply, &entry)
    if !dry { log(entry) }
    landing.wait()
    exit(0)
}
if arguments.first == "--jump" {
    var dry = false, front: String?
    var rest = arguments.dropFirst()
    while let flag = rest.popFirst() {
        if flag == "--dry" { dry = true } else if flag == "--front", let tab = rest.popFirst() { front = tab } else { usage() }
    }
    var jumps = JumpRun()
    jumpPressed(&jumps, dry: dry, front: front)
    exit(0)
}
if arguments.first == "--go" {
    // A tap on the visual window's sidebar row, as run/focus.sock's line runs it.
    let dry = arguments.dropFirst(2) == ["--dry"]
    guard arguments.count == 2 || dry, validTabID(arguments[1]) else { usage() }
    goToPressed(arguments[1], dry: dry)
    exit(0)
}
if arguments.first == "--name" {
    let dry = arguments.dropFirst() == ["--dry"]
    guard dry || arguments.count == 1 else { usage() }
    namePressed(dry: dry)
    exit(0)
}
if arguments.count >= 2, arguments[0] == "--tap", arguments[1].uppercased() == Button.x.rawValue {
    var front: String?
    if arguments.count == 4, arguments[2] == "--front" { front = arguments[3] } else if arguments.count != 2 { usage() }
    xTapped(front: front)
    exit(0)
}
if arguments.count == 2, arguments[0] == "--accept" {
    var entry: [String: Any] = ["event": "accept"]
    acceptSuggestion(arguments[1], &entry)
    log(entry)
    exit(0)
}
if arguments.count == 2, arguments[0] == "--suggestion" {
    // Read-only, for the Stop hook: the suggested reply's bare text, or nothing.
    if let text = suggestion(screenWithCodes(arguments[1])) { print(text) }
    exit(0)
}
if arguments.first == "--transcribe" {
    var rest = arguments.dropFirst()
    let burst = rest.first == "--burst"
    if burst { rest = rest.dropFirst() }
    guard rest.count == 1, let path = rest.first else { usage() }
    transcribeFile(path, burst: burst)
}
if arguments.first == "--control" {
    // One request on a Mac chat's control socket (specs/desk-chat-mode.md, decision 6), its answer
    // printed as parsed, or why there was none (exit 1); nothing said, played or logged. With --sock,
    // that socket (a test's stand-in); without, the live chat chat mode would drive, whose state a
    // changing request (next, voice, mode, walk, name) changes, and whose running turn `cancel` stops.
    // `name <words>` names a new conversation, as Y's take does (specs/chat-y-names-conversation.md).
    var rest = arguments.dropFirst()
    guard let op = rest.popFirst() else { usage() }
    var dir: String?, sock: String?
    while let word = rest.popFirst() {
        if word == "--sock", let path = rest.popFirst() { sock = path } else if dir == nil, !word.hasPrefix("--") { dir = word } else { usage() }
    }
    guard let request = op == "name" ? ControlRequest(op: op, name: dir) : ControlRequest(op: op, dir: dir) else { usage() }
    guard let chat = sock.map({ ChatSession(pid: 0, sock: $0) }) ?? currentChat() else {
        print("no answer: no chat")
        exit(1)
    }
    var entry: [String: Any] = [:]
    guard let answer = control(request, chat: chat, &entry) else {
        print("no answer: \(entry["control_error"] ?? "")")
        exit(1)
    }
    switch answer {
    case .speech(let say, let voice, let uncached): print("say \(say) | voice \(voice ?? "-")\(uncached ? " | uncached" : "")")
    case .waiting(let waiting, let turning, let live): print("waiting \(waiting) | turning \(turning) | live \(live)")
    case .ok: print("ok")
    case .refused(let reason): print("refused \(reason)")
    }
    exit(0)
}
if arguments.first == "--status" {
    let dry = arguments.dropFirst() == ["--dry"]
    guard dry || arguments.count == 1 else { usage() }
    statusTapped(dry: dry)
    statusSentence.wait()   // the sentence is written and launched on its own queue
    exit(0)
}
guard arguments.count >= 2, arguments[0] == "--once", let button = Button(rawValue: arguments[1].uppercased()) else { usage() }
arguments.removeFirst(2)

switch button {
case .b, .x:
    answer(button, held: minimumHold(button))
case .r:
    guard arguments.isEmpty else { usage() }
    stopSpeech()
    acceptPressed()
case .l, .select:
    usage()   // L is --jump; Select has no command-line form
case .a, .y, .start:
    stopSpeech()
    if arguments.count == 2, arguments[0] == "--wav" {
        deliver(button, wav: arguments[1], held: 0, whisperOnly: true)
    } else if arguments.count == 2, arguments[0] == "--record", let length = Double(arguments[1]), length > 0 {
        let take = "\(run)/take.wav"
        let recorder = Recorder()
        do {
            try recorder.start(to: URL(fileURLWithPath: take), pressedAt: Date(), onTick: tick)
        } catch {
            log(recorder.timing.merging(["button": button.rawValue, "error": "recording failed: \(error)"]) { _, new in new })
            FileHandle.standardError.write(Data("va-listen: recording failed: \(error)\n".utf8))
            exit(1)
        }
        Thread.sleep(forTimeInterval: length)
        let level: Float
        do {
            level = try recorder.stop()
        } catch {
            log(recorder.timing.merging(["button": button.rawValue, "held_s": length,
                                         "error": "recording failed: \(error)"]) { _, new in new })
            FileHandle.standardError.write(Data("va-listen: recording failed: \(error)\n".utf8))
            exit(1)
        }
        if holdCounts(button, seconds: length) { doneTone(button, exitedAt: recorder.exitedAt) }
        let timing = recorder.timing
        guard holdCounts(button, seconds: length) else {
            log(timing.merging(["button": button.rawValue, "held_s": length, "ignored": "short hold"]) { _, new in new })
            exit(0)
        }
        deliver(button, wav: take, held: length, level: level, timing: timing, whisperOnly: true)
    } else {
        usage()
    }
}
