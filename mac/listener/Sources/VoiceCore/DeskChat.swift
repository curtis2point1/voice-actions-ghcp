import Foundation

// Desk chat mode (specs/desk-chat-mode.md): Start's double tap toggles the listener between Mac mode,
// its usual Supacode-tab map, and chat mode, in which every button acts as in the phone's chat mode,
// aimed at the live Mac chat (bin/va-chat) whatever tab is in front. The remote's gestures (the
// phone's Mac mode) always act in Mac mode (decision 5). The listener starts in Mac mode, and a
// controller reconnect lands there too, silently (decision 4).

/// The desk's mode. Mac mode is the default; chat mode only by Start's double tap (decision 10).
public enum DeskMode: String, Equatable, Sendable {
    case mac, chat

    /// Start's double tap: the other one.
    public var toggled: DeskMode { self == .mac ? .chat : .mac }
}

/// The run file holding the mode for va-chat-speak and the hooks (decision 4; the contract with
/// step 3): `run/desk-mode`, holding the one line `chat` in chat mode, and no file in Mac mode. The
/// listener writes it with a temp file and a rename at each switch into chat mode, and removes it at
/// a switch to Mac mode, at its start, at a controller reconnect and when the chat closes; va-stop
/// removes it too. Readers count chat mode only when it reads `chat` and run/remote/active doesn't exist.
public let deskModeFileName = "desk-mode"
public let deskModeFileText = "chat\n"

/// The lines chat mode says (decision 4), the first until the chat's `state` answers.
public let chatModeSpeech = "Chat mode."
public let macModeSpeech = "Mac mode."
/// With no chat running, the double tap opens one in a background tab; this when it never answers.
public let couldNotOpenChatSpeech = openChatFailedSpeech
/// The chat exited during chat mode: said at the next press, which goes back to Mac mode (decision 2).
public let chatClosedSpeech = "The chat closed."
/// A's take or send to the chat's tab in Mac mode (decision 10).
public let chatModeHintSpeech = "Double tap Start for chat mode."

/// How long the double tap waits for a chat it opened to answer `state` (decision 2): its marker,
/// then its socket, which serves only after the chat's first sync. A chat whose marker names no socket
/// (a build before ChatControl) counts once its marker is there.
public let chatOpenTimeout = 30.0

/// Start is tapped, never held: a press released under 1 s is a tap, the first or second of a double
/// tap too, and a longer one does nothing (the listener logs it as a long press). The ceiling keeps
/// the controller's own presses out, its power on (about 4.6 s) and power off (8 s), and slow taps
/// in; the phone counts Start's tap with the same 1 s (Curtis, 2026-11-24, AO-73). Until then every
/// press was a tap, whatever its length (decision 1). As for any TapRun hold, a long press inside a
/// run's window drops the run's first tap.
public let startTapHold = 1.0

/// What a Start tap does, from its TapRun (decisions 1 and 7): nothing at its first release, which
/// waits doubleTapWindow for a second press; a single tap begins a command take in Mac mode, or plays
/// the nothing tone in chat mode; the double tap toggles the mode and starts no take, stopping speech
/// only as it leaves chat mode, and then only the chat's own reply (startToggleStep). A press while a Start take records ends it at
/// once, before the run (Controller.swift).
/// The double tap is turned down with the nothing tone while A's parts made in this mode are kept
/// (`draftMode`, the mode of the open draft's first part; nil with none), as the phone turns presses
/// down during a take, so a draft never crosses modes: send the parts (A's tap) or cancel them (Y's
/// tap) first. A toggle back into the draft's mode (chat-mode parts kept across a reconnect, which
/// lands in Mac mode) goes ahead (the coordinator's calls, 2026-11-22, under decision 2).
public enum StartTapAction: String, Equatable, Sendable {
    case beginTake = "take", nothing, toggle
    case refuseToggle = "toggle refused"
}

public func startTapAction(_ tap: Tap, mode: DeskMode, draftMode: DeskMode? = nil) -> StartTapAction? {
    switch tap {
    case .first: return nil
    case .single: return mode == .mac ? .beginTake : .nothing
    case .double: return draftMode == mode ? .refuseToggle : .toggle
    }
}

/// What Start's double tap does before it toggles (Curtis, 2026-11-23: the same on the phone and at
/// the desk, the phone's VoiceController.enterMac). Into chat mode (`mode` Mac): the toggle, as
/// before, stopping nothing. Out of chat mode:
/// - refused, silently, while a take records or a chat-mode delivery runs (`busy`: a take pressed
///   between Start's second press and its release), with no tone into the take, and while the chat's
///   turn runs (`answer`, control `waiting`, says `turning`), as the phone refuses during a take or a
///   question;
/// - over the chat's own reply (`chatSession`, the chat's zmx session) playing, or paused with nothing
///   playing or something else playing, it stops first, quietly, as Select's switch stops it
///   (specs/chat-bindings.md, decision 14), so "Mac mode." is the only sound. `stop`, ToggleStop:
///   what is stopped. `waiting`: the reply's waiting files (from run/playing.json or
///   run/paused.json), to remove, so the switch back's playback, L and a landing don't play it
///   again; only `.txt` files directly in `waitingDir`/`chatSession`/, a session of `.` or `..`
///   naming none, since the removal would take a folder with everything in it. The stopped reply
///   can't be resumed; back in chat mode B with nothing under way plays the chat's last saved reply
///   from its start;
/// - otherwise (another tab's summary playing or paused, or nothing) the toggle, stopping nothing,
///   since the phone stops only its own reply.
public enum StartToggleStep: Equatable, Sendable {
    case toggle
    case stopFirst(over: String, stop: ToggleStop, waiting: [String])
    case refuse(String)
}

/// What the toggle over the chat's reply stops (startToggleStep).
public enum ToggleStop: Equatable, Sendable {
    /// Every speech, and any pause (stopSpeech()): the chat's reply plays with no pause, or the
    /// chat's paused reply with nothing playing.
    case everything
    /// Every speech, but another tab's paused summary stays paused, its download spared, for B to
    /// resume (stopSpeech(keepingPause: true, pausing: false)): the chat's reply plays over it.
    case sparingPause
    /// Only the chat's pause ends: another tab's speech plays over it (the phone's Mac mode).
    case pauseOnly
}

public func startToggleStep(mode: DeskMode, busy: Bool, answer: ControlAnswer?, chatSession: String?,
                            waitingDir: String, playing: PlayingSpeech?, paused: PausedSpeech?) -> StartToggleStep {
    guard mode == .chat else { return .toggle }
    if busy { return .refuse("busy") }
    if case .waiting(_, true, _)? = answer { return .refuse("turning") }
    guard let chatSession, !chatSession.isEmpty, !chatSession.contains("/"),
          chatSession != ".", chatSession != ".." else { return .toggle }
    let folder = "\(waitingDir)/\(chatSession)/"
    func own(_ files: [String]) -> [String] {
        files.filter { file in
            guard file.hasPrefix(folder) else { return false }
            let name = file.dropFirst(folder.count)
            return name.hasSuffix(".txt") && name.count > 4 && !name.contains("/")
        }
    }
    if let playing, playing.session == chatSession {
        // The queue plays no reply of a tab while one of its own is paused, so a pause here is
        // normally another tab's; one of the chat's own ends with the rest.
        let otherPaused = paused.map { $0.session != chatSession } ?? false
        return .stopFirst(over: "playing", stop: otherPaused ? .sparingPause : .everything, waiting: own(playing.waiting))
    }
    if let paused, paused.session == chatSession {
        return .stopFirst(over: "paused", stop: playing == nil ? .everything : .pauseOnly, waiting: own(paused.waiting))
    }
    return .toggle
}

/// Whether an A part pressed in `pressMode` joins the open draft, made in `draftMode` (nil with none
/// open): only in the same mode. A chat-mode part while a Mac-mode draft is open (the phone's, say),
/// or the other way, isn't kept and plays the nothing tone, so a draft never holds both.
public func partJoinsDraft(draftMode: DeskMode?, pressMode: DeskMode) -> Bool { draftMode.map { $0 == pressMode } ?? true }

/// A speech command (speakArguments) as one item of the speech queue: bin/va-play after its
/// environment assignments, so it waits its turn behind other speech, a take (run/recording) and a
/// press's hold (run/hold), and stops if a take starts while it plays. The switch back's playback of
/// the front tab (decision 9), which can come right before a take or over a chat reply. `check`, a
/// command such as frontCheckArguments, runs at the item's turn, holding the queue's lock, before
/// the speech, which it runs only while it is still wanted.
public func queuedArguments(mac: String, _ speak: [String], check: [String] = []) -> [String] {
    let assignments = speak.prefix { $0.range(of: "^[A-Z_][A-Z0-9_]*=", options: .regularExpression) != nil }
    return Array(assignments) + ["\(mac)/bin/va-play"] + check + speak.dropFirst(assignments.count)
}

/// bin/va-front-check's arguments for the switch back's item, up to its `--`: at its turn it plays
/// only while `session` is still the tab in front, every `waiting` file is still there (the tab's own
/// Stop-hook item hasn't played it, nor a newer reply replaced it), and the request's `pending` file
/// is still there and unanswered, and with `unsaid` (it was unspoken when queued) still unspoken.
public func frontCheckArguments(mac: String, session: String, pending: String? = nil, unsaid: Bool = false,
                                waiting: [String] = []) -> [String] {
    ["\(mac)/bin/va-front-check", session]
        + (pending.map { ["--pending", $0] + (unsaid ? ["--unsaid"] : []) } ?? [])
        + (waiting.isEmpty ? [] : ["--waiting"] + waiting) + ["--"]
}

/// A press as chat mode's map sees it.
public enum ChatGesture: String, Equatable, Sendable {
    case tap, double, hold
}

/// One request on the chat's control socket (decision 6): one JSON line, `{"op": …}`, with `dir`
/// for `mode` (`up`, deeper, as the phone's D-pad up, or `down`) and `walk` (`older`, the D-pad's
/// right, or `newer`, its left). `cancel` (specs/chat-bindings.md, decision 16) stops the turn the
/// chat runs: `{"ok":true}` when it cancelled one, `{"refused":"empty"}` with none to cancel, and
/// from a chat built before it `{"refused":"bad"}`; the listener plays the nothing tone for each.
/// `name` (specs/chat-y-names-conversation.md) carries Y's take, whose words name a new conversation:
/// `{"op":"name","name":"…"}`, answered with the "Named <name>." line. It replaced `new`, which made
/// the next line a new conversation's first question, under a new op so that a listener and a chat
/// from either side of the change refuse each other's (`bad`) rather than misread it.
public enum ControlRequest: Equatable, Sendable {
    case state, next, voice, mode(deeper: Bool), walk(older: Bool), whereAmI, name(String), waiting, cancel

    /// A request by its `op` and `dir` as the lines name them (`va-listen --control`), and for
    /// `name` its `name`; nil for anything else, or a `dir` or `name` missing, extra or wrong.
    public init?(op: String, dir: String? = nil, name: String? = nil) {
        if op == "name" {
            guard dir == nil, let name else { return nil }
            self = .name(name)
            return
        }
        guard name == nil else { return nil }
        switch (op, dir) {
        case ("state", nil): self = .state
        case ("next", nil): self = .next
        case ("voice", nil): self = .voice
        case ("mode", "up"?): self = .mode(deeper: true)
        case ("mode", "down"?): self = .mode(deeper: false)
        case ("walk", "older"?): self = .walk(older: true)
        case ("walk", "newer"?): self = .walk(older: false)
        case ("where", nil): self = .whereAmI
        case ("waiting", nil): self = .waiting
        case ("cancel", nil): self = .cancel
        default: return nil
        }
    }

    public var op: String {
        switch self {
        case .state: return "state"
        case .next: return "next"
        case .voice: return "voice"
        case .mode: return "mode"
        case .walk: return "walk"
        case .whereAmI: return "where"
        case .name: return "name"
        case .waiting: return "waiting"
        case .cancel: return "cancel"
        }
    }

    /// The request's line, newline included.
    public var line: String {
        switch self {
        case .mode(let deeper): return #"{"op":"mode","dir":"\#(deeper ? "up" : "down")"}"# + "\n"
        case .walk(let older): return #"{"op":"walk","dir":"\#(older ? "older" : "newer")"}"# + "\n"
        // The take's words JSON-encoded, since a transcript can hold quotes and backslashes.
        case .name(let name): return #"{"op":"name","name":"# + jsonString(name) + "}\n"
        default: return #"{"op":"\#(op)"}"# + "\n"
        }
    }
}

/// The chat's answer line (decision 6): a line to say, in `voice` (a name va-speak's VA_SPEAK_VOICE
/// takes; none for the default voice), uncached when it names a conversation; the confirmation and
/// turn state, with `live` false when a turn now would start a new conversation (the contract's
/// addition agreed with ChatControl, 2026-11-22; an answer without it counts as live); `cancel`'s
/// acceptance; or a refusal, which plays the nothing tone whatever its reason. Y's `name` answers
/// with a line to say ("Named <name>.").
public enum ControlAnswer: Equatable, Sendable {
    case speech(say: String, voice: String?, uncached: Bool)
    case waiting(waiting: Bool, turning: Bool, live: Bool)
    case ok
    case refused(String)

    /// Nil for a line that isn't one of these: the listener treats it as no answer.
    public static func parse(_ line: String) -> ControlAnswer? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { return nil }
        if let reason = object["refused"] { return .refused(reason as? String ?? "") }
        if let say = object["say"] as? String, !say.trimmingCharacters(in: .whitespaces).isEmpty {
            let voice = (object["voice"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            return .speech(say: say, voice: voice, uncached: object["uncached"] as? Bool ?? false)
        }
        if let waiting = object["waiting"] as? Bool, let turning = object["turning"] as? Bool {
            return .waiting(waiting: waiting, turning: turning, live: object["live"] as? Bool ?? true)
        }
        if object["ok"] as? Bool == true { return .ok }
        return nil
    }

    /// The category's voice from a `state` answer, for the said-back lines; nil for any other.
    public var voice: String? {
        if case .speech(_, let voice, _) = self { return voice }
        return nil
    }
}

/// What a press does in chat mode: the button map's desk column (specs/desk-chat-mode.md).
public enum ChatAction: Equatable, Sendable {
    /// A held: a take (parts or hold to send, as at the desk), typed into the chat as one line.
    case take
    /// Y held: a take whose words name a new conversation (control `name`, nothing typed;
    /// specs/chat-y-names-conversation.md).
    /// With a take recording or a turn running, Y's press is a cancel instead (chatYDown).
    case newConversationTake
    /// A control request whose answer the listener speaks (Select, the D-pad, L's double tap).
    case control(ControlRequest)
    /// B's and X's taps, as at the desk, on the chat's reply; with nothing under way, its last reply.
    case playback
    /// A's lone tap: the send with parts kept, else the nothing tone.
    case aTap
    /// Y's lone tap: cancels A's parts, else the nothing tone.
    case yTap
    /// The nothing tone: R's and L's taps, L's hold (its close is off), Start's single tap.
    case nothing
    /// Start's double tap.
    case toggleMode

    /// Its name in listener.log's `chat_action` (Expected outcome 6: the log names each action).
    public var logName: String {
        switch self {
        case .take: return "take"
        case .newConversationTake: return "new conversation take"
        case .control(let request): return "control \(request.op)"
        case .playback: return "playback"
        case .aTap: return "a tap"
        case .yTap: return "y tap"
        case .nothing: return "nothing"
        case .toggleMode: return "toggle mode"
        }
    }
}

/// The button map's desk column (specs/chat-bindings.md, "The desk's chat mode"). Chat mode sends no
/// fixed text (decision 7): A's and Y's holds are takes, decided at their press, and their taps act at
/// the release; X's and B's every press is a playback tap and R's every press the nothing tone, each at
/// the down (chatActsAtDown). With no double tap or hold left on those five, a `.double` or `.hold`
/// asked of them is their tap: two taps are two taps. Select has no hold (held 3 s it pairs), and
/// Start no hold of its own: both are the nothing tone there.
public func chatModeAction(_ button: Button, _ gesture: ChatGesture) -> ChatAction {
    switch (button, gesture) {
    case (.a, .hold): return .take
    case (.a, .tap), (.a, .double): return .aTap
    case (.y, .hold): return .newConversationTake
    case (.y, .tap), (.y, .double): return .yTap
    case (.x, _), (.b, _): return .playback
    case (.r, _): return .nothing
    case (.select, .tap): return .control(.next)
    case (.select, .double): return .control(.voice)
    case (.select, .hold): return .nothing
    case (.start, .double): return .toggleMode
    case (.start, .tap), (.start, .hold): return .nothing
    case (.l, .double): return .control(.whereAmI)
    case (.l, .tap), (.l, .hold): return .nothing
    }
}

/// The D-pad in chat mode: up and down step the answer mode (up deeper, as on the phone), right walks
/// to older conversations and left to newer ones.
public func chatModeAction(_ direction: Direction) -> ChatAction {
    switch direction {
    case .up: return .control(.mode(deeper: true))
    case .down: return .control(.mode(deeper: false))
    case .right: return .control(.walk(older: true))
    case .left: return .control(.walk(older: false))
    }
}

/// The buttons whose chat-mode press acts at its down, with no TapRun and no hold timer
/// (specs/chat-bindings.md, decision 19): X's pause, step back or end pause, B's skip, resume or
/// replay, R's nothing tone. Each press is one tap, so quick taps stack. Mac mode keeps their runs.
public func chatActsAtDown(_ button: Button) -> Bool { [.x, .b, .r].contains(button) }

/// How long Y is held to cancel in chat mode: the desk's acting hold (minimumHold of B, X and R),
/// the phone's too since 2026-11-24 (AO-73; its 1 s until then, decision 17). A shorter press over a take does nothing; over a turn it is Y's tap.
public let chatCancelHold = 0.5

/// How long Y's down waits for the chat's `waiting` before it starts a take (decision 17): a local
/// socket that answers at once, so a short bound; with no answer in it, the press is a take as before.
public let chatYWaitingTimeout = 0.25

/// What Y's down is in chat mode (decision 17). `busy`: a take records (A's part or take, or Start's)
/// or a chat-mode delivery hasn't typed its line yet; then the press drops it once held chatCancelHold,
/// and `waiting` isn't asked: the chat may be answering an earlier line, and a `cancel` would stop that
/// answer, not this take, so a drop never sends `cancel`. Otherwise `answer`, control `waiting`'s
/// (nil with none in chatYWaitingTimeout): a turn running makes the press a turn cancel, sent once held
/// chatCancelHold (a release before is Y's tap); anything else, a take, as before.
public enum ChatYDown: String, Equatable, Sendable {
    case drop
    case cancelTurn = "cancel turn"
    case take
}

public func chatYDown(busy: Bool, answer: ControlAnswer?) -> ChatYDown {
    if busy { return .drop }
    if case .waiting(_, true, _)? = answer { return .cancelTurn }
    return .take
}

/// The chat-mode deliveries a Y drop can stop (specs/chat-bindings.md, decision 17, the ready test's
/// second round): a released A or Y take's line, or A's send of chat parts, each numbered on the
/// listener's main queue as it starts (`started`). A Y press during a recording or such a delivery is
/// marked down (`yPressed`); the delivery, on the listener's `work` queue, calls `pass` just before Y's
/// `name` or A's typing, and waits while that press is down, so a Y held chatCancelHold (`drop`, from
/// main's timer) always comes before the line is typed; a release before (`yReleased`) lets it go on.
/// The wait is bounded (`bound` from the press, chatCancelHold plus a second), so a timer that never
/// fires can't hold a delivery for good. Once `pass` lets a line through it counts as typed: a later
/// Y press is no longer during that delivery (`untyped`), and a drop of it answers false.
public final class ChatDeliveries: @unchecked Sendable {
    private let condition = NSCondition()
    private let bound: Double
    private var count = 0
    private var yDownAt: Date?
    private var dropped: Int?
    private var typed: Int?

    public init(bound: Double = chatCancelHold + 1) { self.bound = bound }

    /// A chat-mode delivery starts: its number.
    public func started() -> Int { condition.withLock { count += 1; return count } }

    /// A Y press during a recording or an untyped delivery is down.
    public func yPressed() { condition.withLock { yDownAt = Date() } }

    /// That press is released, or decided, or the controller went away: a waiting `pass` goes on.
    public func yReleased() {
        condition.lock()
        yDownAt = nil
        condition.broadcast()
        condition.unlock()
    }

    /// At the hold: delivery `number` is dropped, unless its line has gone already. Returns whether it
    /// dropped it. Either way the press is no longer down.
    public func drop(_ number: Int) -> Bool {
        condition.lock()
        defer { condition.broadcast(); condition.unlock() }
        yDownAt = nil
        guard typed != number else { return false }
        dropped = number
        return true
    }

    /// Whether delivery `number` hasn't typed its line, nor been dropped.
    public func untyped(_ number: Int) -> Bool { condition.withLock { typed != number && dropped != number } }

    /// Just before the typing: false when a Y drop stopped delivery `number`; else true, and the line
    /// counts as typed.
    public func pass(_ number: Int) -> Bool {
        condition.lock()
        defer { condition.unlock() }
        while dropped != number, let down = yDownAt {
            let deadline = down.addingTimeInterval(bound)
            guard Date() < deadline else { break }
            condition.wait(until: deadline)
        }
        guard dropped != number else { return false }
        typed = number
        return true
    }
}

/// Whether a take's drop closes A's draft, every kept part with it: X's in Mac mode during a part with
/// parts kept (xDropsDraft); Y's in chat mode never, so a part alone goes and the kept parts stay, as
/// on the phone (specs/chat-bindings.md, step 2).
public func dropClosesDraft(by button: Button, recording: Button?, draftOpen: Bool, take: ATake) -> Bool {
    button == .x && xDropsDraft(recording: recording, draftOpen: draftOpen, take: take)
}

/// What Y's take does once its words are known (specs/chat-y-names-conversation.md): with none,
/// "Didn't catch that." and nothing sent; with words, control `name`, and nothing typed: the chat
/// makes the named conversation and answers its "Named <name>." line, which the listener says
/// (`say`); refused (a turn runs, or no name), unanswered, or any other answer (an `ok` from a chat
/// built before `name` never comes, since that chat refuses the op as `bad`), the nothing tone.
public enum NewConversationStep: Equatable, Sendable {
    case empty, askName, say, drop
}

/// Before `name`: a take with no words sends none.
public func newConversationStep(hasWords: Bool) -> NewConversationStep { hasWords ? .askName : .empty }

/// After `name`'s answer (nil with none).
public func newConversationStep(answer: ControlAnswer?) -> NewConversationStep {
    if case .speech? = answer { return .say }
    return .drop
}

/// [text] as a JSON string literal, quotes and all.
func jsonString(_ text: String) -> String {
    guard let data = try? JSONSerialization.data(withJSONObject: text, options: [.fragmentsAllowed, .withoutEscapingSlashes]),
          let s = String(data: data, encoding: .utf8) else { return "\"\"" }
    return s
}

/// The chat chat mode drives: with more than one live, the newest marker by `started` (a marker with
/// none counts as oldest), ties to the higher pid. Nil with none.
public func chatModeChat(_ chats: [String: ChatSession]) -> ChatSession? {
    chats.values.max { ($0.started ?? -1, $0.pid) < ($1.started ?? -1, $1.pid) }
}

/// What the double tap into chat mode says once the chat has answered `state`, and in which voice
/// (decision 4): the chat's line ("Chat mode, General.") in the category's voice, or with no answer
/// to say, "Chat mode." in the summaries' voice. Fixed lines stay cached.
public func chatModeLine(_ answer: ControlAnswer?) -> (say: String, voice: String?) {
    if case .speech(let say, let voice, _)? = answer { return (say, voice) }
    return (chatModeSpeech, nil)
}

/// Whether the agent tabs' speech follows chat mode (decisions 4, 5 and 9): only with the phone's
/// Mac mode off (no run/remote/active), as va-chat-speak and the hooks read it. The arrival watch's skip.
public func agentSpeechWaits(mode: DeskMode, remoteActive: Bool) -> Bool { mode == .chat && !remoteActive }

/// What the switch back to Mac mode plays for the tab in front after "Mac mode." (decision 9, the
/// hooks' review, 2026-11-22): in chat mode its summaries and requests waited with the tone, and L
/// never picks the tab in front, so they play now as a landing plays them, without the tab's name:
/// its oldest waiting request (`reminder`) as the intro, then its waiting summaries; or the request
/// alone; or nothing.
public enum SwitchBackPlay: Equatable, Sendable {
    case nothing, request
    case summaries(intro: String?)
}

public func switchBackPlay(reminder: String?, summaries: String) -> SwitchBackPlay {
    if !summaries.isEmpty { return .summaries(intro: reminder) }
    return reminder == nil ? .nothing : .request
}

/// In Mac mode no button acts on the Mac chat (decision 10): A's take, and A's send for parts whose
/// anchor is the chat's tab, are refused with this line, from the desk and from the remote alike.
public func macModeRefusal(_ target: ATakeTarget) -> String? {
    if case .chat = target { return chatModeHintSpeech }
    return nil
}
