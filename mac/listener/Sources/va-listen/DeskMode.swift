import Foundation
import VoiceCore

// Desk chat mode (specs/desk-chat-mode.md; VoiceCore's DeskChat.swift): the desk's mode, its run file,
// the live chat it drives, the chat's control socket, and the actions chat mode's buttons run.
// Controller.swift decides which press is which (chatModeAction) and calls these on its queues.

/// The desk's mode, read on every queue (the arrival watch's `navigation`, `work`, main), written on
/// main and by the toggle and the chat's closing. Starts in Mac mode (decision 4).
final class DeskModeState: @unchecked Sendable {
    private let lock = NSLock()
    private var value = DeskMode.mac
    /// Counts the resets (the listener's start, each reconnect), so a toggle that waited for a chat
    /// through one doesn't then enter chat mode (enterChat's `since`).
    private var resets = 0

    /// While the double tap waits for a chat it opened (waitForChat, up to 30 s, silent): A's and Y's
    /// takes are turned down with the nothing tone, since neither mode would take them as meant.
    private var waitingForChat = false

    var mode: DeskMode { lock.withLock { value } }
    var isChat: Bool { mode == .chat }
    var generation: Int { lock.withLock { resets } }
    var opening: Bool {
        get { lock.withLock { waitingForChat } }
        set { lock.withLock { waitingForChat = newValue } }
    }

    /// Into chat mode, with its run file and one `"event":"mode"` line with `reason` and `fields`
    /// (decision 4; DC1), the mode and the file changed together under the lock. Not when a reset came
    /// since `since` (generation, read as the toggle began): returns whether it switched.
    func enterChat(since: Int, reason: String, _ fields: [String: Any] = [:]) -> Bool {
        let entered = lock.withLock { () -> Bool in
            guard resets == since else { return false }
            value = .chat
            writeDeskModeFile(.chat)
            return true
        }
        if entered { log(fields.merging(["event": "mode", "mode": DeskMode.chat.rawValue, "reason": reason]) { _, new in new }) }
        return entered
    }

    /// Out of chat mode, the run file removed under the lock, with its `mode` line: false (and no
    /// line) when the desk was in Mac mode already, so a closed chat seen twice switches once.
    func leaveChat(reason: String, _ fields: [String: Any] = [:]) -> Bool {
        let left = lock.withLock { () -> Bool in
            guard value == .chat else { return false }
            value = .mac
            writeDeskModeFile(.mac)
            return true
        }
        if left { log(fields.merging(["event": "mode", "mode": DeskMode.mac.rawValue, "reason": reason]) { _, new in new }) }
        return left
    }

    /// The listener's start and a controller reconnect: Mac mode, silently, the run file removed; a
    /// `mode` line only when it was chat mode (a reconnect during it).
    func reset(reason: String) {
        let was = lock.withLock { () -> DeskMode in
            defer { value = .mac; resets += 1; writeDeskModeFile(.mac) }
            return value
        }
        if was == .chat { log(["event": "mode", "mode": DeskMode.mac.rawValue, "reason": reason]) }
    }
}
let desk = DeskModeState()

var deskModePath: String { "\(run)/\(deskModeFileName)" }

/// run/desk-mode: `chat` written by a temp file and a rename, so a reader never sees half of it, or
/// the file removed for Mac mode.
func writeDeskModeFile(_ mode: DeskMode) {
    guard mode == .chat else {
        try? FileManager.default.removeItem(atPath: deskModePath)
        return
    }
    let temp = "\(deskModePath).\(getpid())"
    guard FileManager.default.createFile(atPath: temp, contents: Data(deskModeFileText.utf8)),
          rename(temp, deskModePath) == 0 else {
        try? FileManager.default.removeItem(atPath: temp)
        return log(["event": "mode", "error": "couldn't write \(deskModePath)"])
    }
}

/// What A's take would find in `session`'s tab: its agent, else its chat (aTakeTarget), the chat
/// markers read only for a tab with no agent session, as frontTakeTarget reads them.
func chatTabTarget(_ session: String) -> ATakeTarget {
    let agents = liveClaudeSessions()
    return aTakeTarget(session: session, agents: agents, chats: agents[session] == nil ? liveChatSessions() : [:])
}

/// The chat chat mode drives: the newest live marker (chatModeChat), or nil.
func currentChat() -> ChatSession? { chatModeChat(liveChatSessions()) }

/// The live chat for a chat-mode press, or with none (it exited during chat mode, decision 2) "The
/// chat closed." said, Mac mode again and nil.
func chatOrClosed(_ entry: inout [String: Any]) -> ChatSession? {
    if let chat = currentChat(), chat.zmx?.isEmpty == false {
        entry["chat"] = chat.zmx
        return chat
    }
    entry["said"] = chatClosedSpeech
    _ = desk.leaveChat(reason: "chat closed")
    say(chatClosedSpeech)
    return nil
}

/// Whether any chat marker's pid still runs: the tab poll's cheap look in chat mode (no zmx or ps),
/// so a chat that exits ends chat mode within a second (chatExited). A pid that runs but no longer
/// belongs to a chat is left to the next press (chatOrClosed).
func chatMarkerAlive() -> Bool {
    let dir = "\(run)/chat"
    let names = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
    let files = chatSessionFiles(names.filter { $0.hasSuffix(".json") }.compactMap { FileManager.default.contents(atPath: "\(dir)/\($0)") })
    return files.contains { kill(pid_t($0.pid), 0) == 0 || errno == EPERM }
}

/// The chat exited during chat mode (the tab poll, decision 2): back to Mac mode, its run file removed
/// at once so the hooks and va-chat-speak stop following chat mode, then "Mac mode." and the front
/// tab's waiting items, as Start's double tap back. On `chatControl`.
func chatExited() {
    guard desk.leaveChat(reason: "chat exited") else { return }
    var entry: [String: Any] = ["event": "chat exited", "said": macModeSpeech]
    defer { log(entry) }
    writeQueueHold(seconds: queueHoldSeconds)
    sh(speakArguments(mac: mac, text: macModeSpeech))
    playFrontWaiting(&entry)
}

/// After "Mac mode." (Start's double tap back, or the chat's exit): the tab in front's waiting request
/// and summaries, which waited with the tone in chat mode and which L never picks (switchBackPlay;
/// decision 9), said as a landing says them, without the tab's name, the request marked spoken as
/// a reminder's is.
func playFrontWaiting(_ entry: inout [String: Any]) {
    guard let session = aTarget(focusedTab: focusedTab()) else { return }
    let dir = "\(run)/waiting/\(session)"
    let files = waitingFiles((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).map { "\(dir)/\($0)" }
    let waiting = requests(in: session, waitingRequests())
    let reminder = requestReminder(waiting)
    let summaries = arrivalSummaries(files.compactMap { try? String(contentsOfFile: $0, encoding: .utf8) }).joined(separator: " ")
    let play = switchBackPlay(reminder: reminder, summaries: summaries)
    guard play != .nothing else { return }
    entry["front"] = session
    // As one item of the speech queue (bin/va-play, queuedArguments), never straight out: it waits
    // behind a take (an A hold right after the double tap), a press's hold and a chat reply still
    // playing, and stops if a take starts while it plays. So the request is marked spoken by va-speak
    // once it is said, never now (VA_SPEAK_SPOKEN_MARK), and B and X can't answer it unheard.
    let mark = waiting.first.flatMap { $0.spoken ? nil : requestFile($0) }
    if reminder != nil { entry["requests"] = waiting.count }
    entry["queued"] = true
    let speak: [String]
    switch play {
    case .nothing: return
    case .request: speak = speakArguments(mac: mac, text: reminder ?? "", spokenMark: mark)
    case .summaries(let intro):
        entry["waiting"] = files.count
        speak = speakArguments(mac: mac, text: summaries, kind: "summary", session: session, intro: intro, waiting: files,
                               spokenMark: mark)
    }
    // At its turn, under the queue's lock, it plays only while still wanted (bin/va-front-check): this
    // tab still in front, its waiting files still there, its request still unanswered (and unsaid).
    let check = frontCheckArguments(mac: mac, session: session, pending: reminder == nil ? nil : waiting.first.map { requestFile($0) },
                                    unsaid: mark != nil, waiting: play == .request ? [] : files)
    sh(queuedArguments(mac: mac, speak, check: check), wait: false)
}

/// How long the listener waits for the chat's answer on its socket: a local process, answering at
/// once or after a sync (decision 6: a changing action waits for a running sync).
let controlTimeout = 3.0

/// One request on the chat's control socket (decision 6): one JSON line written, one answer line
/// read, within `timeout` in all. Nil with no socket in the marker, no listener on it, no answer in
/// time, or a line that isn't an answer; each is logged in `entry` as `control_error`.
func control(_ request: ControlRequest, chat: ChatSession, timeout: Double = controlTimeout,
             _ entry: inout [String: Any]) -> ControlAnswer? {
    entry["control"] = request.op
    let started = Date()
    defer { entry["control_ms"] = milliseconds(since: started) }
    guard let path = chat.sock else {
        entry["control_error"] = "no socket"
        return nil
    }
    switch controlLine(request.line, path: path, timeout: timeout) {
    case .failure(let failure):
        entry["control_error"] = failure.reason
        return nil
    case .success(let line):
        guard let answer = ControlAnswer.parse(line) else {
            entry["control_error"] = "not an answer"
            return nil
        }
        if case .refused(let reason) = answer { entry["refused"] = reason }
        return answer
    }
}

struct ControlFailure: Error { let reason: String }

/// The socket's exchange: connect, write `line`, read up to the first newline or the close.
func controlLine(_ line: String, path: String, timeout: Double) -> Result<String, ControlFailure> {
    func fail(_ what: String) -> Result<String, ControlFailure> { .failure(ControlFailure(reason: what)) }
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(path.utf8)
    guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return fail("socket path too long") }
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }   // zero-filled after it
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return fail("socket: \(String(cString: strerror(errno)))") }
    defer { close(fd) }
    var on: Int32 = 1   // a chat gone mid-write fails the write instead of ending the listener
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    let deadline = Date().addingTimeInterval(timeout)
    func setTimeout() -> Bool {
        let left = max(0.01, deadline.timeIntervalSinceNow)
        var time = timeval(tv_sec: Int(left), tv_usec: Int32((left - left.rounded(.down)) * 1_000_000))
        let size = socklen_t(MemoryLayout<timeval>.size)
        return setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &time, size) == 0 && setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &time, size) == 0
    }
    guard setTimeout() else { return fail("timeout: \(String(cString: strerror(errno)))") }
    let connected = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
    guard connected == 0 else { return fail("connect: \(String(cString: strerror(errno)))") }
    let out = Array(line.utf8)
    var sent = 0
    while sent < out.count {
        let count = out[sent...].withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
        if count < 0, errno == EINTR { continue }
        guard count > 0 else { return fail("write: \(String(cString: strerror(errno)))") }
        sent += count
    }
    var received = Data()
    var buffer = [UInt8](repeating: 0, count: 1024)
    while !received.contains(UInt8(ascii: "\n")) {
        guard Date() < deadline, setTimeout() else { return fail("no answer in \(timeout) s") }
        let count = read(fd, &buffer, buffer.count)
        if count < 0, errno == EINTR { continue }
        if count < 0 { return fail(errno == EAGAIN ? "no answer in \(timeout) s" : "read: \(String(cString: strerror(errno)))") }
        if count == 0 { break }   // closed: what came is the answer
        received.append(contentsOf: buffer[0..<count])
        if received.count > 65_536 { return fail("answer too long") }
    }
    let text = String(decoding: received, as: UTF8.self)
    return .success(String(text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""))
}

/// The nothing tone, for a chat-mode press that does nothing or was refused.
func chatNothing(_ entry: inout [String: Any]) {
    entry["played"] = "nothing tone"
    playTone(nothingSound(), cue: .nothing)
}

/// Says a control answer (decision 6) at once, as Select's names are said: in the answer's voice,
/// uncached where it says so, waiting until it has been said so presses in a row don't overlap, with
/// the speech queue held until it launches. A refusal or no answer plays the nothing tone. `wait`
/// false launches it and returns at once, for Y's "Named <name>." at the end of a delivery
/// (deliverToChat): the delivery ends then, as Mac mode's Y says its line, so an A hold during the
/// line is a take that cuts it, as it cuts any speech (the landing review, 2026-11-25).
func speakControlAnswer(_ answer: ControlAnswer?, wait: Bool = true, _ entry: inout [String: Any]) {
    guard case .speech(let speech, let voice, let uncached)? = answer else { return chatNothing(&entry) }
    if let voice { entry["voice"] = voice }
    if uncached { entry["uncached"] = true } else { entry["said"] = speech }   // a conversation's name stays out of the log
    writeQueueHold(seconds: queueHoldSeconds)
    sh(speakArguments(mac: mac, text: speech, voice: voice, uncached: uncached), wait: wait)
}

/// Select's tap and double tap, the D-pad and L's double tap in chat mode: the request to the live
/// chat, its answer said. Runs on `chatControl`, one at a time and in order. Logs one line.
func chatControlPressed(_ request: ControlRequest, _ fields: [String: Any]) {
    var entry = fields.merging(["mode": DeskMode.chat.rawValue]) { _, new in new }
    defer { log(entry) }
    guard let chat = chatOrClosed(&entry) else { return }
    speakControlAnswer(control(request, chat: chat, &entry), &entry)
}
let chatControl = DispatchQueue(label: "va-listen.chat-control")

/// A press in chat mode that does nothing: the nothing tone, or "The chat closed." when the chat
/// has gone (decision 2's next press). Logs one line. `afterTake`: A's or Y's tap, a take too short to
/// count whose press opened the mic, with va-record's exit (`exitedAt`): the tone goes through the
/// release tone's wait (doneTone), since one played as the headset leaves its call link is often not
/// heard (specs/chat-bindings.md, the landing review).
func chatNothingPressed(_ fields: [String: Any], afterTake: (button: Button, exitedAt: Date?)? = nil) {
    var entry = fields.merging(["mode": DeskMode.chat.rawValue]) { _, new in new }
    defer { log(entry) }
    guard chatOrClosed(&entry) != nil else { return }
    guard let afterTake else { return chatNothing(&entry) }
    entry["played"] = "nothing tone"
    // Dropped if a take has started by its turn: a quick press again right after the tap.
    doneTone(afterTake.button, exitedAt: afterTake.exitedAt, sound: nothingSound(), cue: .nothing, event: "nothing tone",
             unlessTake: true)
}

/// The chat-mode deliveries a Y drop can stop (VoiceCore's ChatDeliveries).
let chatDeliveries = ChatDeliveries()

/// The newest live chat's socket for Y's down, read on main with no `zmx list` or `ps` (chatOrClosed's
/// lookup runs both): the markers whose pid still runs, newest by `started` (chatModeChat). A pid that
/// runs but is no longer the chat's answers nothing, and the press is a take, which chatOrClosed then
/// checks as before.
func chatForYDown() -> ChatSession? {
    let dir = "\(run)/chat"
    let names = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
    let files = chatSessionFiles(names.filter { $0.hasSuffix(".json") }.compactMap { FileManager.default.contents(atPath: "\(dir)/\($0)") })
    let live = files.filter { $0.session.sock != nil && (kill(pid_t($0.pid), 0) == 0 || errno == EPERM) }
    return chatModeChat(Dictionary(live.map { ("\($0.pid)", $0.session) }) { first, _ in first })
}

/// Y's turn cancel in chat mode (decision 16 and 17), held chatCancelHold over a turn found at its
/// down: control `cancel` to the chat whose `waiting` said `turning`, the nothing tone whatever it
/// answers (`ok`, `refused empty` once the reply is in, or `refused bad` from a chat built before the
/// op), already played by the caller. Nothing is typed. Off main, so the press never waits on it.
func chatCancelPressed(_ chat: ChatSession, _ fields: [String: Any]) {
    var entry = fields.merging(["mode": DeskMode.chat.rawValue]) { _, new in new }
    defer { log(entry) }
    if let answer = control(.cancel, chat: chat, &entry), answer == .ok { entry["cancelled"] = true }
}

/// A chat-mode take's words (deliverTranscript, `chat`): A's typed into the chat's zmx session as
/// one line, as A's take to a chat tab was; Y's name a new conversation (specs/chat-y-names-
/// conversation.md): control `name` with the words, nothing typed, and the chat's "Named <name>."
/// said uncached, or the nothing tone when it is refused (a turn runs, no name), unanswered, or
/// answered any other way (newConversationStep). The next A line then asks in it. An empty take was
/// said as "Didn't catch that." before this, and sends nothing. No take is guarded: with a
/// confirmation waiting (a "Delete 'X'?"), A's "yes" or "no" is typed as any line, and the chat's
/// model reads it (specs/chat-bindings.md, decision 4). `delivery`: its number in `chatDeliveries`,
/// so a Y drop during it stops it before `name` or the typing.
func deliverToChat(_ button: Button, textFile: String, delivery: Int? = nil, _ entry: inout [String: Any]) {
    entry["mode"] = DeskMode.chat.rawValue
    guard let chat = chatOrClosed(&entry), let session = chat.zmx else { return }
    entry["session"] = session
    if let delivery, !chatDeliveries.pass(delivery) {
        entry["ignored"] = "dropped by Y"
        return
    }
    if button == .y {
        let words = (try? String(contentsOfFile: textFile, encoding: .utf8)) ?? ""
        guard newConversationStep(hasWords: !words.isEmpty) == .askName else { return chatNothing(&entry) }
        let answer = control(.name(words), chat: chat, &entry)
        guard newConversationStep(answer: answer) == .say else {
            entry["ignored"] = answer == nil ? "no answer" : "refused"
            return chatNothing(&entry)
        }
        entry["new_conversation"] = true
        return speakControlAnswer(answer, wait: false, &entry)
    }
    send(textFile, to: session, &entry)
}

/// Start's double tap (decision 4), on `chatControl`: into chat mode, with the live chat's `state`
/// line in its category's voice ("Chat mode, General.", or "Chat mode." when it answers none), or
/// with no chat running one opened in a background tab first (`va-new --chat --background`) and the
/// line said once it answers, or "Couldn't open a chat." with the desk left in Mac mode (decision 2);
/// out of it, "Mac mode." in the summaries' voice, then the front tab's waiting request and summaries
/// (playFrontWaiting). The front tab never changes. A reconnect during the wait for a chat wins: the
/// desk stays in Mac mode. Logs the `mode` line, with `stopped_first` (`playing` or `paused`) when
/// the press stopped the chat's reply before it (Controller's runChatAction, startToggleStep).
func toggleDeskMode(timing: TapTiming, stoppedFirst: String? = nil) {
    var entry = withTiming(["button": Button.start.rawValue, "tap": "double"], timing)
    if let stoppedFirst { entry["stopped_first"] = stoppedFirst }
    let since = desk.generation
    guard desk.mode == .mac else {
        guard desk.leaveChat(reason: "start double tap", entry.merging(["said": macModeSpeech]) { _, new in new }) else { return }
        writeQueueHold(seconds: queueHoldSeconds)
        sh(speakArguments(mac: mac, text: macModeSpeech))
        var played: [String: Any] = ["event": "mac mode playback"]
        playFrontWaiting(&played)
        if played["front"] != nil { log(played) }
        return
    }
    var chat = currentChat()
    if chat == nil {
        desk.opening = true   // A and Y takes turned down until the chat answers or the wait ends
        let opened = sh(openChatArguments(mac: mac) + ["--background"], capture: true)
        entry["new_exit"] = Int(opened.status)
        entry["chat_tab"] = opened.output.trimmingCharacters(in: .whitespacesAndNewlines)
        if opened.status == 0 { chat = waitForChat(&entry) }
        desk.opening = false
        guard chat != nil else {
            entry["said"] = couldNotOpenChatSpeech
            entry["event"] = "mode"
            entry["ignored"] = "no chat"
            log(entry)
            return say(couldNotOpenChatSpeech)
        }
        entry["opened"] = true
    }
    guard let chat else { return }
    entry["chat"] = chat.zmx ?? ""
    var asked: [String: Any] = [:]
    let answer = chat.sock == nil ? nil : control(.state, chat: chat, &asked)
    entry.merge(asked) { _, new in new }
    let line = chatModeLine(answer)
    if let voice = line.voice { entry["voice"] = voice }
    entry["said"] = line.say
    guard desk.enterChat(since: since, reason: "start double tap", entry) else {
        entry["event"] = "mode"
        entry["ignored"] = "reconnected"
        entry["said"] = nil
        return log(entry)
    }
    writeQueueHold(seconds: queueHoldSeconds)
    sh(speakArguments(mac: mac, text: line.say, voice: line.voice))
}

/// After `va-new --chat --background`: the chat's marker, then its socket's first answer to `state`
/// (it syncs before it serves), within chatOpenTimeout. A marker with no socket (a build before
/// ChatControl) counts at once. Nil when neither came in time.
func waitForChat(_ entry: inout [String: Any]) -> ChatSession? {
    let started = Date()
    defer { entry["open_ms"] = milliseconds(since: started) }
    while Date().timeIntervalSince(started) < chatOpenTimeout {
        if let chat = currentChat() {
            guard chat.sock != nil else { return chat }
            var asked: [String: Any] = [:]
            if case .speech? = control(.state, chat: chat, timeout: 1, &asked) { return chat }
        }
        Thread.sleep(forTimeInterval: 0.25)
    }
    return nil
}
