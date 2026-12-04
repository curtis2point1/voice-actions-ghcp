import Foundation
import GameController
import VoiceCore

/// The controller's element names, as GameController reports them, for the labels printed on the pad.
/// An L tap jumps to the next tab with a waiting summary and an L hold closes the tab in front; an R
/// hold accepts Claude Code's suggested reply in the tab in front (Accept.swift).
/// Start is "Button Menu"; Select is "Button Options", whose tap switches the summaries' persona and
/// whose double tap switches the voice.
let elementLabels: [String: Button] = ["Button A": .a, "Button B": .b, "Button X": .x, "Button Y": .y,
                                       "Left Shoulder": .l, "Right Shoulder": .r, "Button Menu": .start,
                                       "Button Options": .select]
/// The D-pad, as a dpad element. Its "Left Thumbstick Up/Down/Left/Right" buttons are noisy and not used.
let navigationDpad = "Left Thumbstick"

/// Reads the controller until the process is stopped. `probe` only prints each press, for checking the map.
func runController(probe: Bool) -> Never {
    setvbuf(stdout, nil, _IOLBF, 0)
    // One listener at a time: two would both record and send. The lock is released when the process ends.
    if !probe, open("\(run)/listener.lock", O_CREAT | O_RDWR | O_EXLOCK | O_NONBLOCK, 0o644) < 0 {
        print("Another listener is running.")
        exit(0)
    }
    // Ones left by an earlier listener; and the desk starts in Mac mode, its run file removed
    // (specs/desk-chat-mode.md, decision 4: no mode is kept across a restart).
    if !probe { removeTakeMarker(); removeQueueHold(); desk.reset(reason: "start") }
    /// The controller lock and the speaker guard (VoiceCore's ControllerLock; specs/controller-lock.md),
    /// in memory: every desk button goes through it before `pressed` and `released`, and every
    /// default-output change (`outputChanged`). Main-queue state. At the start a left-over
    /// run/speaker-guard is kept, and the lock starts automatic, when the output is the speakers (a
    /// crash's restart by va-keep isn't Curtis's choice of them), and removed when it is a headset (D10).
    var outputRoute = currentOutputRoute()
    let atStart = probe ? GuardAtStart.none : guardAtStart(fileLeft: speakerGuardExists(), route: outputRoute)
    if atStart == .remove { removeSpeakerGuard() }
    var lock = ControllerLock(start: atStart)
    if !probe {
        var entry: [String: Any] = ["event": "lock at start", "route": outputRoute, "lock": lock.lock.rawValue]
        if atStart != .none { entry["guard_left"] = atStart == .keep ? "kept" : "removed" }
        log(entry)
    }
    let recorder = Recorder()
    /// After every take, how long the headset takes to get back to its music link.
    let music = MusicLinkWatch()
    let work = DispatchQueue(label: "va-listen.deliver")
    let navigation = DispatchQueue(label: "va-listen.navigate")
    var downAt: [Button: Date] = [:]
    var recording: Button?
    /// When the listener had the take's `started` line from va-record, which `held_s` and Start's
    /// max length count from (the timing fields count from the press, `downAt`).
    var takeStarted = Date()
    /// When the listener handled the take's press, for A and Y's double taps.
    var takePressed = Date()
    /// A and Y's double taps, each counted from its own takes too short to count (VoiceCore's
    /// TakeTapRun, takeDoubleTap): A's says the status of the tab in front (statusTapped), Y's types
    /// its question into it (doubleTapped). Their holds are takes as before.
    var takeTaps: [Button: TakeTapRun] = [:]
    /// A or Y presses whose take failed short of minimumHold and are still held (VoiceCore's
    /// failedTake `.wait`): nothing is said until the release, a tap, or minimumHold, "Can't record."
    /// Each with its take, the take's start (or the failure, for one that never started), its press
    /// and its log line so far (takeFailed).
    var failedPresses: [Button: (take: Int, started: Date, pressed: Date, entry: [String: Any])] = [:]
    /// The start of a Start take va-record lost mid-take, until the next Start tap (VoiceCore's
    /// startTap) or the next take.
    var lostStartTake: Date?
    var delivering = false
    /// The recording take's Scribe session (Scribe.swift), with an engine that streams: made at the
    /// press, opened once the take counts, handed to the delivery at the release, closed with no commit
    /// when the take ends any other way. Read and written only on main.
    var scribe: ScribeSession?
    /// Counts A, Y and Start holds, so a tick's tab is opened only for the hold it belongs to.
    var take = 0
    /// Y's tab, opened at the tick. Read and written only on `work`, so a release's delivery,
    /// queued after the open, finds it there.
    var openedTab: NewTab?
    /// L's run of jumps. Read and written only on `navigation`, with the D-pad.
    var jumps = JumpRun()
    /// Select's voice and persona switches, one at a time and in order, each name said before the next switch.
    let selectSwitch = DispatchQueue(label: "va-listen.persona")
    /// R, B, X, Select and L count their taps (VoiceCore's TapRun) for double taps; the other buttons
    /// keep their own paths and timing.
    let tapButtons: Set<Button> = [.r, .b, .x, .select, .l]
    var tapRuns: [Button: TapRun] = [:]
    /// Whether the first release of X's latest run acted (paused speech or rewound a pause), so its
    /// single tap doesn't go to the end. Read and written only on `xFirst`, in the order of the taps; its
    /// work is short (a pause, or a rewrite of run/paused.json and a tick).
    var xActedAtFirst = false
    let xFirst = DispatchQueue(label: "va-listen.xtap")
    /// Remote takes that came while a take was being delivered, each run once the delivery before it
    /// ends, in the order they came (Decision 31): one arrives recorded and transcribed, after the
    /// phone's sent tone, so dropping it would lose it unheard. Read and written only on main.
    var remoteTakes: [(button: Button, text: String, came: Date)] = []
    /// A's drafts (specs/multi-segment-prompts.md, VoiceCore's DraftGesture): in `parts` mode
    /// (decision 28) every A hold is a part, kept on `work` and never sent at its release; a lone tap
    /// with parts kept sends them all as one prompt to the tab that was in front at the first part,
    /// and a single Y tap cancels them (specs/parts-listen-between.md; an X tap with no playback until 2026-11-19). In `hold-to-send` (decision 31,
    /// currentAMode at each press) a hold is a plain take, sent at its release. A's double tap is
    /// counted here too, not in `takeTaps`. Read and written only on main.
    var aDraft = DraftGesture()
    /// What the A take recording now was pressed as (aDraft.press), and the WAV it records to: a
    /// part's own (segmentWav), or run/take.wav for a plain take, Y's or Start's.
    var aTake = ATake.opensDraft
    var takeWav = "\(run)/take.wav"
    /// From a draft's drop for its closed tab until its line has played (VoiceCore's ClosedTabWindow):
    /// A parts pressed then, or recording as the drop lands, are dropped at their release with the
    /// nothing tone, open no draft, and say the line again (sayTabClosed, finishTake). Main-queue state.
    var closedTab = ClosedTabWindow()
    /// The tab in front at a draft-opening press, looked up as it is pressed; used if its take counts.
    var draftAnchor: DraftAnchor?
    /// The draft's text (VoiceCore's Draft): read and written only on `work`, in the order main
    /// queues its segments, its send and its drop.
    var draft: Draft?
    /// Start's taps (specs/desk-chat-mode.md, decision 1): every press released under 1 s a tap
    /// (startTapHold), a longer one nothing; a single tap acts once doubleTapWindow has passed with no second press, and
    /// the double tap toggles the desk's mode. A press while a Start take records ends it, outside
    /// the run. Main-queue state.
    var startRun = TapRun(hold: startTapHold)
    /// Whether the A or Y take recording now (or just released) was pressed in chat mode, so it goes
    /// to the chat (decision 2) and Y's tick opens no tab. Main-queue state, set at the take's press.
    var takeInChat = false
    /// Whether the open draft's first part was a desk part in chat mode (false for Mac mode's, the
    /// phone's included), set as a draft opens. A draft holds parts of its own mode only, and Start's
    /// double tap away from that mode is turned down (draftMode; specs/desk-chat-mode.md, decision 2).
    var draftChat = false
    /// The open draft's mode, or nil with none open.
    var draftMode: DeskMode? { aDraft.isOpen ? (draftChat ? .chat : .mac) : nil }
    /// The chat-mode delivery under way, by its number in `chatDeliveries` (a released take's line or
    /// A's send of chat parts), until its work ends: a Y press while its line is still untyped drops it
    /// (specs/chat-bindings.md, decision 17). Main-queue state.
    var chatDelivery: Int?
    /// A chat-mode Y press that isn't a take (chatYDown's `.drop` or `.cancelTurn`), from its down until
    /// its release or chatCancelHold: what it is, the chat its `waiting` asked, and its log line so far.
    /// Main-queue state.
    var yPress: (kind: ChatYDown, chat: ChatSession?, fields: [String: Any])?
    /// Chat mode's B and X taps, each decided and started at its press, in order, so quick taps stack
    /// (each X 10 s more, each B 5 s more) and never act on the same state at once; the playback each
    /// starts runs off it (xTapped's and bTapped's `inOrder`; the table's B row).
    let chatPlayback = DispatchQueue(label: "va-listen.chat-playback")

    /// Tells the bridge, while it is connected, whether A's draft is open (decision 20), for the
    /// phone's own copy: after every draft gesture and change from either input, and at its connect.
    /// Main-queue state, so called on main. With no client connected it writes nothing.
    func reportDraft() {
        _ = remote.write(line: remoteDraftLine(open: aDraft.isOpen))
    }

    /// A part of draft `number` came back silent or empty (or with no draft to keep it): not kept,
    /// and the draft closes when it was the last (DraftGesture's segmentEmpty).
    func segmentCameBackEmpty(_ number: Int) {
        aDraft.segmentEmpty(draft: number)
        reportDraft()
    }

    /// "The draft's tab is closed. Draft dropped.", said and waited for off main: its exit, on its own
    /// (exit 0) or stopped by a press, is reported to `closedTab`, which owes the line until one is
    /// heard to its end.
    func sayTabClosed() {
        closedTab.lineStarted(at: Date().timeIntervalSinceReferenceDate)
        DispatchQueue.global().async {
            let status = sh(speakArguments(mac: mac, text: draftTabClosedSpeech)).status
            DispatchQueue.main.async { closedTab.lineEnded(heard: status == 0) }
        }
    }

    /// A draft was dropped for its closed tab (at a part or a send): the line is owed (closedTab), an A
    /// press down now is swallowed, and the line is said unless one still plays. Never a new draft on
    /// the tab in front for a part pressed before Curtis has heard why: it may be the rest of the closed
    /// tab's message.
    func tabClosedDropped() {
        if closedTab.dropped(at: Date().timeIntervalSinceReferenceDate, aDown: downAt[.a] != nil) { sayTabClosed() }
    }

    /// The A press swallowed while the closed tab's line is owed has ended, whatever it came to
    /// (`entry`: how): logged, and the line said again unless one still plays. Returns false, doing
    /// nothing, when the press wasn't swallowed.
    func swallowedPressEnded(_ entry: [String: Any]) -> Bool {
        guard let again = closedTab.pressEnded(at: Date().timeIntervalSinceReferenceDate) else { return false }
        var entry = entry
        entry["button"] = Button.a.rawValue
        entry["ignored"] = "draft dropped, tab closed"
        if again {
            entry["said"] = draftTabClosedSpeech
            sayTabClosed()
        }
        log(entry)
        return true
    }

    /// Draft `number` was dropped on `work` at a part, its anchor tab closed (dropIfAnchorClosed): it
    /// closes here and on the phone, and its line is owed (tabClosedDropped). A phone part already on
    /// its way opens a new draft (a `segment` line names no draft; decide in use).
    func draftClosedAtPart(_ number: Int) {
        aDraft.anchorGone(draft: number)
        reportDraft()
        tabClosedDropped()
    }

    /// run/recording (TakeMarker.swift) spans the whole take, through its delivery: written as a take
    /// starts, before va-record launches and speech is stopped, and removed here once neither
    /// `recording` nor `delivering` holds, nor a failed press waits (`failedPresses`). Called after each
    /// change that can end a take.
    func updateTakeMarker() {
        if recording == nil, !delivering, failedPresses.isEmpty { removeTakeMarker() }
    }

    /// The recording take ended without a delivery (dropped, lost, failed, disconnected): its Scribe
    /// session closes with no commit.
    func closeScribe() {
        scribe?.close()
        scribe = nil
    }

    // deliveryEnded and startRemoteTake come before the closures on `work` that call them: a local
    // function used in one before its declaration is taken to run concurrently (Swift 6 warnings).

    /// A take's delivery is over (a take from the controller or the remote): the next remote take that
    /// waited for it starts now, keeping run/recording, or the marker goes.
    func deliveryEnded() {
        delivering = false
        guard remoteTakes.isEmpty else {
            let next = remoteTakes.removeFirst()
            return startRemoteTake(next.button, next.text, waitedSince: next.came)
        }
        updateTakeMarker()
    }

    /// A take from the phone, already recorded and transcribed: its words are delivered as a released
    /// take's are (deliverTranscript), marked as finishTake marks one (`delivering`, run/recording),
    /// on `work`. Y's tab opens now: there was no tick on the Mac to open it at. It doesn't stop speech:
    /// the take's press sent its own `stop` line.
    func startRemoteTake(_ button: Button, _ text: String, waitedSince: Date? = nil) {
        writeTakeMarker(button)
        delivering = true
        work.async {
            var entry: [String: Any] = ["button": button.rawValue, "source": "remote"]
            if let waitedSince { entry["waited_ms"] = milliseconds(since: waitedSince) }
            deliverTranscript(button, text, &entry)
            log(entry)
            DispatchQueue.main.async { deliveryEnded() }
        }
    }

    /// A's send tap, once its window has passed (aDraft.windowEnded or .overdue): the sent tone
    /// (`VA_SENT_SOUND`, sentSound(); the `sent` cue in Mac mode; decision 32) at once, then on `work`, behind every part's
    /// transcription, the text typed into the anchor tab (sendDraft). Marked as a take's delivery
    /// (`delivering`, run/recording) when nothing else is under way. A refused send opens the draft
    /// again for a later tap (decision 16). The phone's `send` (`tone` false, decision 22) runs the
    /// same with no sent tone: the phone played its own at its tap. `chat`: the desk's mode at the
    /// tap, for parts anchored on the chat (sendDraft's chatMode; the remote's is always Mac mode).
    func draftSendTapped(tone: Bool = true, chat: Bool = false) {
        // The send ends a summary its press kept paused (specs/parts-listen-between.md, decision 4),
        // as a press barged in before 2026-11-19, noting it as heard so its prompt drops it.
        stopSpeech()
        let exitedAt = recorder.exitedAt   // the recorder's last take: the send tap's
        if tone { doneTone(.a, exitedAt: exitedAt, sound: sentSound(), cue: .sent, event: "sent tone") }
        reportDraft()   // closed; open again below if refused
        let marks = recording == nil && !delivering
        if marks {
            writeTakeMarker(.a)
            delivering = true
        }
        // A chat-mode send can be stopped by a Y drop until its line is typed (ChatDeliveries).
        let delivery = chat ? chatDeliveries.started() : nil
        if let delivery { chatDelivery = delivery }
        work.async {
            let outcome = sendDraft(&draft, exitedAt: exitedAt, navigation: navigation, chatMode: chat, delivery: delivery)
            DispatchQueue.main.async {
                if outcome == .refused {
                    aDraft.reopen()
                    reportDraft()
                }
                if outcome == .tabClosed { tabClosedDropped() }
                if let delivery, chatDelivery == delivery { chatDelivery = nil }
                if marks { deliveryEnded() }
            }
        }
    }

    /// A single Y tap with parts kept (VoiceCore's yTapAction `.cancelDraft`,
    /// specs/parts-listen-between.md, decision 1, Curtis, 2026-11-19; X's tap until then,
    /// specs/multi-segment-prompts.md, decision 30): every kept part goes, on `work` after any part
    /// still being transcribed, with the nothing tone, as X's drop of a take (decision 32). `number` is
    /// the draft the tap saw: one sent, dropped or replaced since is left alone. An A part pressed since
    /// the tap (just after its window, before this ran) was pressed as the next part: it becomes the
    /// first part of a new draft instead, anchored on the tab in front now, so it isn't lost with the
    /// parts the tap cancelled. `source` is "remote" for the phone's tap (Mac mode).
    func cancelDraft(number: Int, by button: Button, source: String? = nil) {
        var entry: [String: Any] = ["button": button.rawValue]
        if let source { entry["source"] = source }
        guard aDraft.isOpen, aDraft.number == number else {
            entry["tap"] = YTapAction.cancelDraft.rawValue
            entry["ignored"] = "no draft"
            return log(entry)
        }
        entry["event"] = "draft cancelled"
        closeDraft(entry)
        doneTone(button, exitedAt: recorder.exitedAt, sound: nothingSound(), cue: .nothing, event: "cancel tone")
    }

    /// Y's short take in Mac mode, once doubleTapWindow has passed since its release at `release` with
    /// no Y press since (TakeTapRun's `windowEnded`): a single Y tap, which cancels A's kept parts or
    /// does nothing (yTapAction, specs/parts-listen-between.md, decisions 1 and 11). Chat mode's acts
    /// at the release instead (chatYTapped).
    func yWindowEnded(after release: Double) {
        guard takeTaps[.y, default: TakeTapRun()].windowEnded(after: release, down: downAt[.y] != nil) else { return }
        let action = yTapAction(draftOpen: aDraft.isOpen)
        guard action == .cancelDraft else { return }
        log(["button": Button.y.rawValue, "tap": action.rawValue])
        cancelDraft(number: aDraft.number, by: .y)
    }

    /// Y's tap in chat mode, at its release with no window (specs/chat-bindings.md, decisions 3 and
    /// 19): with A's parts kept it cancels them (yTapAction, with the nothing tone); with none, the
    /// nothing tone, unless a take records now (no tone into it). `afterTake`: the tap was a short take,
    /// whose press opened the mic, so the tone waits for the call link as cancelDraft's does; a turn
    /// cancel's short press opened none.
    func chatYTapped(afterTake: Bool) {
        guard yTapAction(draftOpen: aDraft.isOpen) == .cancelDraft else {
            if recording == nil {
                let fields: [String: Any] = ["button": Button.y.rawValue, "tap": "single", "chat_action": ChatAction.yTap.logName]
                let take = afterTake ? (button: Button.y, exitedAt: recorder.exitedAt) : nil
                chatControl.async { chatNothingPressed(fields, afterTake: take) }
            }
            return
        }
        log(["button": Button.y.rawValue, "tap": YTapAction.cancelDraft.rawValue, "mode": DeskMode.chat.rawValue])
        cancelDraft(number: aDraft.number, by: .y)
    }

    /// Y's down in chat mode (specs/chat-bindings.md, decision 17), on main before any take starts.
    /// During a recording, or a chat-mode delivery whose line isn't typed yet, the press is a drop, and
    /// `waiting` isn't asked: the delivery's typing waits while it is down (ChatDeliveries). Otherwise
    /// the chat's `waiting`, within chatYWaitingTimeout: a turn running makes it a turn cancel (speech
    /// stopped now, as a Y press stops it); anything else, no chat or no answer included, Y's take as
    /// before. A drop or a cancel acts once held chatCancelHold (yHeld); a release before is nothing for
    /// a drop and Y's tap for a cancel (released).
    func chatYPressed() {
        guard !desk.opening else { return beginTake(.y) }   // turned down there, with the nothing tone
        let started = downAt[.y]
        let busy = recording != nil || chatDelivery.map { chatDeliveries.untyped($0) } == true
        var fields: [String: Any] = ["button": Button.y.rawValue, "mode": DeskMode.chat.rawValue]
        var answer: ControlAnswer?
        let chat = busy ? nil : chatForYDown()
        if let chat { answer = control(.waiting, chat: chat, timeout: chatYWaitingTimeout, &fields) }
        let kind = chatYDown(busy: busy, answer: answer)
        switch kind {
        case .take: return beginTake(.y)
        case .drop: chatDeliveries.yPressed()
        case .cancelTurn: stopSpeech()
        }
        fields["chat_action"] = kind.rawValue
        if let take = recording { fields["take"] = take.rawValue }
        yPress = (kind, chat, fields)
        DispatchQueue.main.asyncAfter(deadline: .now() + chatCancelHold) {
            guard downAt[.y] == started, let press = yPress else { return }
            yPress = nil
            yHeld(press)
        }
    }

    /// A chat-mode Y press held chatCancelHold that isn't a take (chatYPressed). A drop: the take
    /// recording now goes (a part alone, the kept parts staying: dropTake by Y), or else the chat-mode
    /// delivery whose line isn't typed yet, never typed (a Y take's `name` never sent), each with the nothing
    /// tone once; no `cancel` is sent, so an earlier line's answer the chat is giving goes on. With
    /// neither left (the take released as a kept part meanwhile), nothing but the log line. A turn
    /// cancel: the nothing tone, then control `cancel` to the chat found turning, off main.
    func yHeld(_ press: (kind: ChatYDown, chat: ChatSession?, fields: [String: Any])) {
        var entry = press.fields
        entry["held_s"] = chatCancelHold
        switch press.kind {
        case .take:
            return
        case .drop:
            if recording != nil {
                chatDeliveries.yReleased()
                return dropTake(by: .y)
            }
            if let delivery = chatDelivery, chatDeliveries.drop(delivery) {
                entry["event"] = "delivery dropped"
                log(entry)
                // Through the release tone's wait: the take whose line this was may have just closed
                // the mic, and a tone as the headset leaves its call link is often not heard.
                doneTone(.y, exitedAt: recorder.exitedAt, sound: nothingSound(), cue: .nothing, event: "drop tone")
                return
            }
            chatDeliveries.yReleased()
            entry["ignored"] = "nothing to drop"
            log(entry)
        case .cancelTurn:
            playTone(nothingSound(), cue: .nothing)
            entry["played"] = "nothing tone"
            guard let chat = press.chat else { return log(entry) }
            DispatchQueue.global().async { chatCancelPressed(chat, entry) }
        }
    }

    /// A's tap in chat mode, at its release with no window (specs/chat-bindings.md, decisions 1, 2 and
    /// 19): with parts kept, the send now (the sent tone, then the parts typed into the chat); with none,
    /// the nothing tone, through the release tone's wait, since the tap's press opened the mic
    /// (chatNothingPressed's `afterTake`); not into a take or delivery under way.
    func chatATapped() {
        aDraft.takeEnded()   // no double tap in chat mode: the tap is its own
        if aDraft.sendNow() { return draftSendTapped(chat: true) }
        let fields: [String: Any] = ["button": Button.a.rawValue, "tap": "single", "chat_action": ChatAction.aTap.logName]
        guard recording == nil, !delivering else {
            return log(fields.merging(["ignored": "busy", "mode": DeskMode.chat.rawValue]) { _, new in new })
        }
        let exitedAt = recorder.exitedAt
        chatControl.async { chatNothingPressed(fields, afterTake: (.a, exitedAt)) }
    }

    /// A desk A part recording now as the open draft's next part, when that draft is closed under it
    /// (cancelled, dropped or sent from the phone): it becomes the first part of a new draft instead,
    /// anchored on the tab in front now, so it isn't lost.
    func recordingPartOpensNewDraft() {
        if recording == .a, aTake == .segment {
            aTake = .opensDraft
            draftAnchor = DraftAnchor(on: navigation, chat: takeInChat)   // a chat-mode part stays the chat's
        }
    }

    /// The open draft goes, every kept part with it, on `work` after any part still being
    /// transcribed, logged as `entry` with its part count: a Y tap's cancel, or the phone's `drop`
    /// (decision 20). An A part pressed since, at the desk, becomes the first part of a new draft,
    /// anchored on the tab in front now, so it isn't lost with them.
    func closeDraft(_ entry: [String: Any]) {
        recordingPartOpensNewDraft()
        aDraft.dropped()
        reportDraft()
        work.async {
            var entry = entry
            entry["segments"] = draft?.segments.count ?? 0
            draft = nil
            log(entry)
        }
    }

    /// A or Y's run of short takes is over (a take that counted, failed as one, or was dropped).
    func endTakeRun(_ button: Button) {
        if button == .a { aDraft.takeEnded() } else { takeTaps[button]?.end() }
    }

    /// Y's tick: open the new tab now, so Claude starts while you speak. On `work`, ahead of the release.
    func openAtTick(_ current: Int) {
        guard recording == .y, take == current else { return }
        work.async {
            var entry: [String: Any] = ["button": Button.y.rawValue, "event": "new tab at tick"]
            openedTab = openNewTab(&entry)
            if openedTab == nil { log(entry) }   // delivery tries again
        }
    }

    /// A Y take that ended with nothing to send: close the tab opened at its tick.
    func discardOpenedTab(_ entry: [String: Any]) {
        work.async {
            var entry = entry
            discardNewTab(openedTab, &entry)
            openedTab = nil
            log(entry)
        }
    }

    /// A tap in R, B, X, Select or L's run (TapRun). R has only a double tap. X acts at its first
    /// release too, pausing at once or, while paused, stepping back, and its single tap with neither
    /// leaves the last summary paused 10 s before its end (xTapped); B's single tap skips 5 s ahead,
    /// resumes, or with neither plays the last summary from its start (bTapped); Select's single tap
    /// is the next persona and its double tap the next voice. A double tap on R, B or X types its
    /// question (doubleTapped) on `work`, after any delivery, as B's hold does: the line said for the
    /// prompt is its acknowledgment, with no tick (Curtis, 2026-11-13: never a tick and speech both). L's single
    /// tap jumps, once the window has passed, and its double tap says the name of the tab in front.
    /// `timing` is the run's (TapRun's), for each line the tap logs: its hold, and a double tap's two
    /// holds and gap (withTiming); a remote gesture's has none. `chat`: a desk tap in chat mode
    /// (chatTapped); the remote's taps are always Mac mode's (specs/desk-chat-mode.md, decision 5).
    func tapped(_ button: Button, _ tap: Tap, timing: TapTiming, chat: Bool = false) {
        if chat { return chatTapped(button, tap, timing: timing) }
        let busy = recording != nil || delivering
        let ignoredBusy = withTiming(["button": button.rawValue, "ignored": "busy"], timing)
        switch (button, tap) {
        case (.l, .single), (.l, .double):
            // On `navigation`, in order with the D-pad, and not while A, Y or Start records or delivers
            // (as `moved`). A hold that reached minimumHold(.l) closed the tab in `pressed`.
            guard !busy else { return log(ignoredBusy) }
            navigation.async { if tap == .single { jumpPressed(&jumps, timing: timing) } else { namePressed(timing: timing) } }
        case (.x, .first):
            // Off the main queue, so the controller stays free; on `xFirst`, so the single tap reads it.
            if busy { log(ignoredBusy) }
            xFirst.async { xActedAtFirst = !busy && xTapped(timing: timing, tap: .first) != nil }
        case (.x, .single):
            guard !busy else { return log(ignoredBusy) }
            // A's kept parts change nothing: X's tap never cancels them (specs/parts-listen-between.md,
            // decision 2; Y's tap does). The tap from the end looks up the tab in front inside xTapped:
            // off `xFirst`, so a later tap doesn't wait on it.
            xFirst.async {
                let actedAtFirst = xActedAtFirst
                DispatchQueue.global().async { xTapped(timing: timing, tap: .single, actedAtFirst: actedAtFirst) }
            }
        case (.b, .single):
            // Not while A, Y or Start records or delivers, as X. A skip or resume plays to its end
            // inside bTapped, so off the main queue, where a later X or B tap can still act on it.
            guard !busy else { return log(ignoredBusy) }
            DispatchQueue.global().async { bTapped(timing: timing) }
        case (.r, .double), (.b, .double), (.x, .double):
            work.async { doubleTapped(button, timing: timing) }
        case (.select, .single), (.select, .double):
            // Not while A, Y or Start records or delivers, as the D-pad. The stop is at once; the switch
            // and the name are on `selectSwitch`, in order with earlier taps. The name is the tap's
            // acknowledgment, with no tick.
            guard !busy else { return log(ignoredBusy) }
            stopSpeech()
            selectSwitch.async { tap == .single ? selectPersonaTapped(timing: timing) : selectVoiceTapped(timing: timing) }
        default:
            break
        }
    }

    /// A desk tap in chat mode that went through a TapRun (specs/desk-chat-mode.md, the button map):
    /// Select's and L's, whose double taps stay, and a B, X or R press begun in Mac mode and released
    /// in chat mode. Each single and double tap runs its chat action; a first release does nothing.
    /// Chat mode's own B, X and R presses act at their down (chatPressedAtDown), with no run.
    func chatTapped(_ button: Button, _ tap: Tap, timing: TapTiming) {
        guard tap != .first else { return }
        let gesture: ChatGesture = tap == .double ? .double : .tap
        runChatAction(chatModeAction(button, gesture), button: button, gesture: gesture, timing: timing)
    }

    /// B, X or R pressed in chat mode (chatActsAtDown; specs/chat-bindings.md, decisions 5 to 7 and
    /// 19): its tap's action at once, with no TapRun and no hold timer, so a press of any length is one
    /// tap and quick taps stack. The press isn't kept in `downAt`, so its release does nothing.
    func chatPressedAtDown(_ button: Button) {
        runChatAction(chatModeAction(button, .tap), button: button, gesture: .tap, timing: TapTiming(), atDown: true)
    }

    /// One chat-mode action from the desk (chatModeAction), on its queue: control requests, the nothing
    /// tones and the toggle on `chatControl`, in order; B's and X's taps on `chatPlayback`, in order,
    /// each started there and played off it, on the chat's reply. The takes and A's and Y's taps are
    /// decided at their presses and short takes. Chat mode types no fixed text (specs/chat-bindings.md).
    /// During a take or its delivery a playback tap or a nothing press is turned down, logged
    /// `ignored busy`, silent: X no longer drops the take (decision 20; Y held does).
    func runChatAction(_ action: ChatAction, button: Button, gesture: ChatGesture, timing: TapTiming = TapTiming(),
                       atDown: Bool = false) {
        let busy = recording != nil || delivering
        var fields: [String: Any] = ["button": button.rawValue, "chat_action": action.logName]
        fields[gesture == .hold ? "held_s" : "tap"] = gesture == .hold ? minimumHold(button) : (gesture == .double ? "double" : "single")
        if atDown { fields["at"] = "press" }
        fields = withTiming(fields, timing)
        let ignoredBusy = fields.merging(["ignored": "busy", "mode": DeskMode.chat.rawValue]) { _, new in new }
        switch action {
        case .control(let request):
            // Not while A, Y or Start records or delivers, as Select and the D-pad in Mac mode. The
            // stop is at once; the request and its line on `chatControl`, in order with earlier presses.
            guard !busy else { return log(ignoredBusy) }
            stopSpeech()
            chatControl.async { chatControlPressed(request, fields) }
        case .playback:
            guard !busy else { return log(ignoredBusy) }
            // X: pause, 10 s back while paused, or with neither the chat's last reply paused 10 s before
            // its end; B: 5 s ahead, resume, or the chat's last reply. Each decided and started in turn.
            let x = button == .x
            chatPlayback.async {
                var entry = fields.merging(["mode": DeskMode.chat.rawValue]) { _, new in new }
                guard let chat = chatOrClosed(&entry) else { return log(entry) }
                if x { xTapped(timing: timing, tap: .single, chatSession: chat.zmx, inOrder: true) }
                else { bTapped(timing: timing, chatSession: chat.zmx, inOrder: true) }
            }
        case .nothing:
            guard !busy else { return log(ignoredBusy) }   // no tone into a take's recording
            chatControl.async { chatNothingPressed(fields) }
        case .toggleMode:
            // Out of chat mode (startToggleStep): refused while busy or while the chat's turn runs
            // (control `waiting`, bounded as Y's down asks it, on main); over the chat's own reply,
            // playing or paused, the reply stops at once, as Select's switch stops it above, and its
            // waiting files go, so nothing plays it again; the mode line names which it was.
            var stoppedFirst: String?
            if desk.isChat {
                var asked: [String: Any] = [:]
                let chat = busy ? nil : chatForYDown()
                let answer = chat.flatMap { control(.waiting, chat: $0, timeout: chatYWaitingTimeout, &asked) }
                let playing = playingSpeech() == nil ? nil : FileManager.default.contents(atPath: playingFile).flatMap(parsePlaying)
                let paused = FileManager.default.contents(atPath: pausedFile).flatMap(parsePaused)
                switch startToggleStep(mode: .chat, busy: busy, answer: answer, chatSession: chat?.zmx,
                                       waitingDir: "\(run)/waiting", playing: playing, paused: paused) {
                case .refuse(let why):
                    return log(fields.merging(asked) { _, new in new }.merging(["ignored": why, "mode": DeskMode.chat.rawValue]) { _, new in new })
                case .stopFirst(let over, let stop, let waiting):
                    switch stop {
                    case .everything: stopSpeech()
                    case .sparingPause: stopSpeech(keepingPause: true, pausing: false)
                    case .pauseOnly: try? FileManager.default.removeItem(atPath: pausedFile)
                    }
                    for file in waiting { try? FileManager.default.removeItem(atPath: file) }
                    stoppedFirst = over
                case .toggle:
                    break
                }
            }
            chatControl.async { toggleDeskMode(timing: timing, stoppedFirst: stoppedFirst) }
        case .take, .newConversationTake, .aTap, .yTap:
            break
        }
    }

    /// Start's tap, from its run (decisions 1 and 7): once the window has passed, a command take in
    /// Mac mode or the nothing tone in chat mode; the double tap toggles the mode in either, starting
    /// no take; out of chat mode it is refused while busy or during the chat's turn, and first stops
    /// the chat's own reply (startToggleStep).
    /// With A's parts kept the double tap is turned down with the nothing tone, so a draft never
    /// crosses modes (the coordinator's call, 2026-11-22, under decision 2).
    func startTapped(_ tap: Tap, timing: TapTiming) {
        guard let action = startTapAction(tap, mode: desk.mode, draftMode: draftMode) else { return }
        switch action {
        case .beginTake: beginTake(.start)
        case .nothing: runChatAction(.nothing, button: .start, gesture: .tap, timing: timing)
        case .toggle: runChatAction(.toggleMode, button: .start, gesture: .double, timing: timing)
        case .refuseToggle:
            log(withTiming(["button": Button.start.rawValue, "tap": "double", "ignored": "parts kept"], timing))
            playTone(nothingSound(), cue: .nothing)
        }
    }

    func pressed(_ button: Button) {
        // In chat mode B, X and R act at their down, each press one tap (chatPressedAtDown), with no
        // run, hold or drop: X during a take is turned down there (specs/chat-bindings.md).
        if desk.isChat, chatActsAtDown(button) { return chatPressedAtDown(button) }
        // X while A, Y or Start records drops the take at once in Mac mode (dropTake). The press is
        // kept out of `downAt` and X's TapRun, so it is used up: its release finds no press
        // (`released`), so no tap, and no hold is scheduled, which would deny a request or type X's
        // quick reply.
        if button == .x, xDropsTake(recording: recording, mode: desk.mode) { return dropTake() }
        downAt[button] = Date()
        // An A send tap whose window has passed but whose timer hasn't run yet goes first: this press
        // then comes during its delivery, as any press after a send.
        if button == .a, let start = downAt[button], aDraft.overdue(at: start.timeIntervalSinceReferenceDate) {
            draftSendTapped(chat: desk.isChat)
        }
        if tapButtons.contains(button), let start = downAt[button],
           let ended = tapRuns[button, default: TapRun(hold: minimumHold(button))].press(at: start.timeIntervalSinceReferenceDate) {
            // The last run's single tap, whose window's timer hasn't run yet, with that run's times.
            tapped(button, ended, timing: tapRuns[button]?.timing ?? TapTiming(), chat: desk.isChat)
        }
        switch button {
        case .start:
            // Start is tapped: one tap begins a command take once doubleTapWindow has passed with no
            // second press (startTapped, specs/desk-chat-mode.md, decision 1), the next ends it at
            // once (startTap), and a double tap toggles the desk's mode. The tap that wakes the
            // controller never reaches the listener (no short Start hold in the log, 2026-11-12).
            let sinceLost = lostStartTake.map { Date().timeIntervalSince($0) }
            lostStartTake = nil   // one tap at most ends the lost take
            switch startTap(recording: recording, delivering: delivering, sinceLostTake: sinceLost) {
            case .finish: return finishTake(.start)
            case .endsLostTake: return log(["button": button.rawValue, "ignored": "take already lost"])
            // During another take or a delivery the press is used up, as before decision 1: no tap,
            // no toggle, no tone into the recording. beginTake checks again once the tap is single.
            case .ignore: return log(["button": button.rawValue, "ignored": "busy"])
            case .begin: break
            }
            if let start = downAt[button], let ended = startRun.press(at: start.timeIntervalSinceReferenceDate) {
                startTapped(ended, timing: startRun.timing)   // the last run's single tap, its timer not run yet
            }
        case .y where desk.isChat:
            chatYPressed()   // a drop, a turn cancel or Y's take, from what is under way
        case .a, .y:
            // While the closed tab's line is owed, an A press is swallowed: no take, tap or draft, and
            // no speech stopped, so the line plays on (closedTab, swallowedPressEnded at its end).
            if button == .a, closedTab.aPressed(at: (downAt[button] ?? Date()).timeIntervalSinceReferenceDate) {
                return log(["button": button.rawValue, "event": "press swallowed", "ignored": "draft dropped, tab closed"])
            }
            beginTake(button)
        case .b, .x, .l, .r:
            // B, X, L and R act as soon as the hold reaches minimumHold (`held`), so the release time
            // doesn't matter. A release before it is a tap (`released`). In the mode of the press.
            let started = downAt[button]
            let chat = desk.isChat
            DispatchQueue.main.asyncAfter(deadline: .now() + minimumHold(button)) {
                guard downAt[button] == started else { return }
                held(button, chat: chat)
            }
        case .select:
            break   // taps act on release
        }
    }

    /// A take starts: A's or Y's at its press, Start's once its single tap's window has passed
    /// (startTapped). Refused while a take records or delivers. An A or Y take pressed in chat mode
    /// goes to the chat (`takeInChat`): A's parts are anchored on it, and Y's tick opens no tab.
    func beginTake(_ button: Button) {
            guard recording == nil, !delivering else { return log(["button": button.rawValue, "ignored": "busy"]) }
            let inChat = button != .start && desk.isChat
            // While Start's double tap waits for a chat it opened, neither mode would take an A or Y
            // take as meant: turned down with the nothing tone.
            if button != .start, desk.opening {
                log(["button": button.rawValue, "ignored": "opening chat"])
                playTone(nothingSound(), cue: .nothing)
                return
            }
            if button == .a, aDraft.isOpen,
               takeTaps[.y, default: TakeTapRun()].settle(at: (downAt[button] ?? Date()).timeIntervalSinceReferenceDate) {
                // Y's lone tap still inside its window (specs/parts-listen-between.md, decision 12):
                // settled before this press, as `overdue` settles A's own send, so its cancel comes
                // before the press opens a fresh draft and isn't lost once A records.
                log(["button": Button.y.rawValue, "tap": YTapAction.cancelDraft.rawValue, "settled_by": "A press"])
                cancelDraft(number: aDraft.number, by: .y)
            }
            // A part of the other mode's draft (the phone's while the desk is in chat mode, or chat-mode
            // parts kept across a reconnect) isn't kept: the nothing tone, and nothing records. After
            // Y's settle, so a draft that Y's tap just cancelled no longer counts.
            let aMode = currentAMode()
            if button == .a, aMode == .parts, aDraft.isOpen, !partJoinsDraft(draftMode: draftMode, pressMode: inChat ? .chat : .mac) {
                log(["button": button.rawValue, "ignored": "draft of the other mode", "mode": inChat ? "chat" : "mac"])
                playTone(nothingSound(), cue: .nothing)
                return
            }
            takeInChat = inChat
            music.cutShort()
            lostStartTake = nil
            take += 1
            let current = take
            if button == .a {
                // What the take is if it counts, in A's mode as config.local.sh has it now (decision
                // 31): in `parts`, a new draft's first part (its anchor looked up now, on `navigation`
                // after any focus under way) or the open draft's next part, each to its own WAV, a
                // press that turns out a tap dropping its lookup unused; in `hold-to-send`, a plain take.
                aTake = aDraft.press(at: (downAt[button] ?? Date()).timeIntervalSinceReferenceDate, mode: aMode)
                draftAnchor = aTake == .opensDraft ? DraftAnchor(on: navigation, chat: inChat) : nil
            }
            takeWav = button == .a && aTake != .plain ? segmentWav(take: current) : "\(run)/take.wav"
            writeTakeMarker(button)
            closeScribe()   // one left by a take that ended without reaching the release (none expected)
            let session = sttEngine.streams ? ScribeSession(pressedAt: downAt[button] ?? Date()) : nil
            scribe = session
            do {
                // Speech stops once va-record is launched, while its engine starts: its two pkill runs
                // (about 135 ms) no longer delay the launch. An A press in parts mode keeps a summary
                // paused instead, playing or paused (specs/parts-listen-between.md, decisions 3 and 7).
                let keep = button == .a && aPressSpeech(aTake) == .keepPause
                try recorder.start(to: URL(fileURLWithPath: takeWav), pressedAt: downAt[button] ?? Date(),
                                   engine: sttEngine, afterLaunch: {
                                       if stopSpeech(keepingPause: keep) == .keepPause {
                                           log(["button": button.rawValue, "speech": PressSpeech.keepPause.rawValue])
                                       }
                                   },
                                   onLost: { reason in DispatchQueue.main.async { lostTake(button, current, reason) } },
                                   onAudio: session.map { session in { session.audio($0) } },
                                   onTick: {
                    let lead = tick()
                    // In chat mode Y's take is a new conversation, and opens no coordinator tab.
                    if button == .y, !inChat { DispatchQueue.main.async { openAtTick(current) } }
                    return lead
                })
                recording = button
                takeStarted = Date()
                takePressed = downAt[button] ?? takeStarted
                if let session {
                    // Opened once the take counts (Decision 8), timed from the start as `held_s` is: a
                    // tap shorter than that never connects. finishTake opens it too, for a release
                    // that comes first.
                    DispatchQueue.main.asyncAfter(deadline: .now() + minimumHold(button)) {
                        guard recording == button, take == current else { return }
                        session.open()
                    }
                }
                if button == .start {
                    DispatchQueue.main.asyncAfter(deadline: .now() + startMaxTake) {
                        guard recording == .start, take == current else { return }
                        log(["button": button.rawValue, "event": "max length", "max_s": startMaxTake])
                        finishTake(.start)
                    }
                }
            } catch {
                // va-record didn't start: an A or Y press is decided at its release or minimumHold,
                // counted from now (takeFailed); Start says "Can't record." at once.
                closeScribe()
                var entry = recorder.timing
                entry["button"] = button.rawValue
                entry["error"] = "recording failed: \(error)"
                let failed = Date()
                takeFailed(button, current, started: failed, pressed: downAt[button] ?? failed, entry, released: nil)
                music.watch(after: button, exitedAt: recorder.exitedAt)
            }
    }

    /// A hold that reached minimumHold, on the controller (`pressed`) or from the remote input. `chat`:
    /// a desk hold in chat mode, where only L's is timed (the nothing tone, its close off): B, X and R
    /// act at their down there, with no hold (specs/chat-bindings.md); the remote's holds are always
    /// Mac mode's (decision 5).
    func held(_ button: Button, chat: Bool = false) {
        if chat {
            if button == .l { runChatAction(chatModeAction(button, .hold), button: button, gesture: .hold) }
            return
        }
        switch button {
        case .b, .x:
            // B's allow, X's deny or the quick reply. An allow or deny ticks, since nothing is said; a
            // quick reply is said back instead. On `work`, after any delivery: a quick reply runs the
            // Supacode lookups and va-send.
            work.async { if answer(button, held: minimumHold(button)) { tick() } }
        case .l:
            // Closes the tab in front, with a tick, as Start's "close tab" does; a tap jumps instead, or
            // with a second one says the tab's name (`tapped`). On `navigation`, in order with the D-pad,
            // and not while A, Y or Start records or delivers (as `moved`).
            guard recording == nil, !delivering else { return log(["button": button.rawValue, "ignored": "busy"]) }
            let lead = tick(), tickedAt = Date()
            stopSpeech()
            navigation.async {
                var entry: [String: Any] = ["button": button.rawValue, "held_s": minimumHold(button)]
                closeTab(&entry, tick: (tickedAt, lead))
                log(entry)
            }
        case .r:
            // Accepts the suggested reply in the tab in front, or says its waiting request. Not while A,
            // Y or Start records or delivers, or its Tab and Return would reach the tab before the take.
            // Speech stops at once (cancelling a pause); the lookups, the Tab, the Return and the tick
            // are on `work`.
            guard recording == nil, !delivering else { return log(["button": button.rawValue, "ignored": "busy"]) }
            stopSpeech()
            work.async { acceptPressed() }
        case .a, .y, .start, .select:
            break   // A, Y and Start record from the press; Select's hold does nothing (held 3 s, it pairs)
        }
    }

    func released(_ button: Button) {
        guard let pressed = downAt.removeValue(forKey: button) else { return }
        let now = Date()
        // A chat-mode Y press that wasn't a take, released before chatCancelHold: over a take or a
        // delivery nothing (the typing goes on); over a turn, Y's tap (specs/chat-bindings.md, decision 17).
        if button == .y, let press = yPress {
            yPress = nil
            if press.kind == .drop {
                chatDeliveries.yReleased()
                return log(press.fields.merging(["ignored": "short press"]) { _, new in new })
            }
            return chatYTapped(afterTake: false)   // a turn cancel's press opened no mic
        }
        if tapButtons.contains(button) {
            // A tap counts in the button's run (`tapped`), with the run's times; a hold that reached
            // minimumHold acted in `pressed` (Select's does nothing: held 3 s, the controller starts
            // pairing). The run's single tap waits for doubleTapWindow with no second press.
            let at = now.timeIntervalSinceReferenceDate
            if let tap = tapRuns[button, default: TapRun(hold: minimumHold(button))].release(at: at) {
                tapped(button, tap, timing: tapRuns[button]?.timing ?? TapTiming(), chat: desk.isChat)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + doubleTapWindow) {
                if let tap = tapRuns[button]?.windowEnded(after: at) {
                    tapped(button, tap, timing: tapRuns[button]?.timing ?? TapTiming(), chat: desk.isChat)
                }
            }
            return
        }
        if button == .start {
            // A tap in Start's run if released under startTapHold (1 s); a longer press does nothing,
            // logged. The press that ended a take, or one used up as busy, isn't in the run.
            let at = now.timeIntervalSinceReferenceDate
            let inRun = startRun.isDown
            if let tap = startRun.release(at: at) { startTapped(tap, timing: startRun.timing) }
            else if inRun, now.timeIntervalSince(pressed) >= startTapHold {
                log(withTiming(["button": button.rawValue, "ignored": "long press"],
                               TapTiming(holds: [now.timeIntervalSince(pressed)])))
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + doubleTapWindow) {
                if let tap = startRun.windowEnded(after: at) { startTapped(tap, timing: startRun.timing) }
            }
            return
        }
        // A swallowed A press (closedTab) with no take recording: its end, never a tap. One down at the
        // drop whose take failed is waiting here too: it goes the same way, with no "Can't record.".
        if button == .a, recording != .a, closedTab.swallowing {
            failedPresses[.a] = nil
            updateTakeMarker()
            _ = swallowedPressEnded(["event": "press ended", "held_s": now.timeIntervalSince(pressed)])
            return
        }
        // A or Y's failed take, still waiting: released short, a tap; at minimumHold or later, a take.
        if let press = failedPresses.removeValue(forKey: button) {
            return takeFailed(button, press.take, started: press.started, pressed: press.pressed, press.entry, released: now)
        }
        // Start's release does nothing: its next tap, or startMaxTake, ends the take.
        guard button != .start, recording == button else { return }
        finishTake(button)
    }

    /// Ends the take `button` is recording: an A or Y release, a second Start tap, or Start's max length.
    func finishTake(_ button: Button) {
        let released = Date()
        let held = (released.timeIntervalSince(takeStarted) * 100).rounded() / 100
        let counts = holdCounts(button, seconds: held)
        let level: Float
        defer { music.watch(after: button, exitedAt: recorder.exitedAt) }
        defer { updateTakeMarker() }   // a take that goes on to delivery keeps it (`delivering`)
        // The take's session: opened now if the release beat the timer; a short take never connects.
        let session = scribe
        scribe = nil
        if counts { session?.open() } else { session?.close() }
        do {
            level = try recorder.stop(releasedAt: released)
        } catch {
            // va-record died or hung: only this take is lost. Short, it is still a tap (takeFailed).
            session?.close()
            recording = nil
            var entry = recorder.timing
            entry["button"] = button.rawValue
            entry["error"] = "recording failed: \(error)"
            return takeFailed(button, take, started: takeStarted, pressed: takePressed, entry, released: released)
        }
        // An A take down at a closed tab's drop (closedTab): dropped whatever it came to, never a part,
        // a take or a tap; the nothing tone when it recorded, and the line said again unless it plays.
        if button == .a, closedTab.swallowing {
            session?.close()
            recording = nil
            draftAnchor = nil
            aDraft.takeEnded()
            var entry = recorder.timing
            entry["event"] = "take swallowed"
            entry["held_s"] = held
            _ = swallowedPressEnded(entry)
            if counts { doneTone(button, exitedAt: recorder.exitedAt, sound: nothingSound(), cue: .nothing, event: "nothing tone") }
            return
        }
        // In parts mode every A take that counts is a draft's part: kept, not sent, and with no tone
        // (decision 28: on the Shokz's lag a release tone overlapped the send tap). A plain take
        // (hold-to-send), Y and Start keep the release tone.
        let segment = button == .a && aTake != .plain
        if counts, !segment {   // once va-record has exited and the mic is closed
            doneTone(button, exitedAt: recorder.exitedAt)
        }
        let timing = recorder.timing
        recording = nil
        guard counts else {
            return shortTake(button, timing.merging(["button": button.rawValue, "held_s": held]) { _, new in new },
                             pressed: takePressed, released: released)
        }
        if segment {
            // Opens the draft (with the anchor looked up at the press) or adds to it; transcribed and
            // appended on `work`, behind any segment before it, and never sent (keepSegment). No
            // `delivering`: the next A press, the send tap included, is never refused as busy
            // (decision 18), and speech between segments goes on (decision 19).
            // A part pressed for a draft that has since become the other mode's (the phone's part opened
            // one under it) isn't kept: the nothing tone (decision 2, the coordinator's call).
            let chat = takeInChat
            if aTake == .segment, !partJoinsDraft(draftMode: draftMode, pressMode: chat ? .chat : .mac) {
                session?.close()
                draftAnchor = nil
                aDraft.takeEnded()
                log(["button": button.rawValue, "event": "segment", "ignored": "draft of the other mode"])
                doneTone(button, exitedAt: recorder.exitedAt, sound: nothingSound(), cue: .nothing, event: "nothing tone")
                return
            }
            let opening = aTake == .opensDraft ? draftAnchor : nil
            draftAnchor = nil
            if aTake == .opensDraft { draftChat = chat }
            aDraft.segmentRecorded(aTake)
            reportDraft()
            let number = aDraft.number
            if scribeFinishesAtRelease(level: level) { session?.finish(releasedAt: released) } else { session?.close() }
            let wav = takeWav
            let pressed = takePressed   // the part marker's gap runs from the last part's release to this press
            work.async {
                if let opening {
                    // In Mac mode a draft is never anchored on the chat's tab (decision 10, the
                    // coordinator's call): the part is dropped at once with the hint, so the hint is
                    // never said for parts kept there.
                    if !chat, let anchor = opening.session, macModeRefusal(chatTabTarget(anchor)) != nil {
                        session?.close()
                        draft = nil   // so a quick second part can't join an older draft
                        log(["button": button.rawValue, "event": "segment", "ignored": "chat tab", "said": chatModeHintSpeech])
                        say(chatModeHintSpeech)
                        DispatchQueue.main.async { segmentCameBackEmpty(number) }
                        return
                    }
                    draft = Draft(anchor: opening.session, marks: sttEngine.marks)
                    log(["button": button.rawValue, "event": "draft opened", "anchor": draft?.anchor ?? "none"])
                }
                switch keepSegment(&draft, wav: wav, held: held, level: level, timing: timing,
                                   pressed: pressed, released: released, scribe: session) {
                case .kept: break
                case .empty: DispatchQueue.main.async { segmentCameBackEmpty(number) }
                case .dropped: DispatchQueue.main.async { draftClosedAtPart(number) }
                }
            }
            return
        }
        endTakeRun(button)
        delivering = true
        // The stop has returned, so va-record's last `pcm` line is queued: the final commit follows it.
        // A silent take sends none: its session closes now, and deliver says "Didn't catch that."
        if scribeFinishesAtRelease(level: level) { session?.finish(releasedAt: released) } else { session?.close() }
        let chat = button != .start && takeInChat
        // A chat-mode take's line can be stopped by a Y drop until it is typed (ChatDeliveries).
        let delivery = chat ? chatDeliveries.started() : nil
        if let delivery { chatDelivery = delivery }
        work.async {
            let tab = openedTab
            openedTab = nil
            deliver(button, wav: "\(run)/take.wav", held: held, level: level, timing: timing, newTab: tab,
                    released: released, scribe: session, chat: chat, delivery: delivery)
            // Any reply (say) has started by now, so the marker goes after it has.
            DispatchQueue.main.async {
                if let delivery, chatDelivery == delivery { chatDelivery = nil }
                deliveryEnded()
            }
        }
    }

    /// A or Y's double tap (two of its takes too short to count, or a remote `double`), on `work`
    /// after any delivery: A's says the status of the tab in front, Y's types its question into it.
    /// `timing` (TakeTapRun's: both takes' holds and the gap; none for a remote one) goes on its line.
    /// Mac mode only: in chat mode A's and Y's taps act at their release, with no double tap
    /// (specs/chat-bindings.md, decisions 2 and 3).
    func takeDoubleTapped(_ button: Button, timing: TapTiming = TapTiming()) {
        work.async {
            if takeDoubleTap(button) == .status { statusTapped(timing: timing) } else { doubleTapped(button, timing: timing) }
        }
    }

    /// A take released too short to count, recorded or failed (takeFailed): an ignored short hold. A or
    /// Y's second in a row is its double tap, on `work` after any delivery and the closing of a tab
    /// opened at a Y take's tick: A's says the status of the tab in front, Y's types its question into
    /// it. No tick: what is said is its acknowledgment (Curtis, 2026-11-13: a tick or speech, never both).
    func shortTake(_ button: Button, _ entry: [String: Any], pressed: Date, released: Date) {
        var entry = entry
        entry["ignored"] = "short hold"
        let press = pressed.timeIntervalSinceReferenceDate, release = released.timeIntervalSinceReferenceDate
        // The mode of the take's press (specs/desk-chat-mode.md): in chat mode A's and Y's taps act now,
        // with no window and no double tap (specs/chat-bindings.md, decisions 2, 3 and 19).
        let chat = button != .start && takeInChat
        if chat {
            if button == .a, aDraft.isOpen { entry["draft"] = "open" }
            if button == .a, aTapEndsPause(take: aTake, draftOpen: aDraft.isOpen) { stopSpeech() }
            entry["mode"] = DeskMode.chat.rawValue
            button == .y ? discardOpenedTab(entry) : log(entry)
            return button == .a ? chatATapped() : chatYTapped(afterTake: true)
        }
        let double: Bool
        if button == .a {
            // With parts kept, a lone tap is the send once the window passes with no press since;
            // with none, it does nothing (in chat mode, the nothing tone).
            if aDraft.isOpen { entry["draft"] = "open" }
            // With nothing kept, the tap ends the pause its press kept, as its press stopped speech
            // before (specs/parts-listen-between.md, decision 10).
            if aTapEndsPause(take: aTake, draftOpen: aDraft.isOpen) { stopSpeech() }
            double = aDraft.tap(pressedAt: press, releasedAt: release)
            DispatchQueue.main.asyncAfter(deadline: .now() + doubleTapWindow) {
                if aDraft.windowEnded(after: release) { draftSendTapped(chat: desk.isChat) }
            }
        } else {
            double = takeDoubleTap(button) != nil
                && takeTaps[button, default: TakeTapRun()].tap(pressedAt: press, releasedAt: release)
            if button == .y, !double {
                // A lone Y tap cancels A's kept parts once the window passes with no Y press since
                // (specs/parts-listen-between.md, decisions 1 and 11).
                DispatchQueue.main.asyncAfter(deadline: .now() + doubleTapWindow) { yWindowEnded(after: release) }
            }
        }
        if double { entry["tap"] = "double" }
        button == .y ? discardOpenedTab(entry) : log(entry)
        if double {
            takeDoubleTapped(button, timing: button == .a ? aDraft.timing : takeTaps[button]?.timing ?? TapTiming())
        }
    }

    /// A take that failed, decided by VoiceCore's failedTake (Curtis, 2026-11-15: A and Y's double taps
    /// never say "Can't record."): at va-record's failure to start (`pressed`), its loss mid-take
    /// (`lostTake`) or its stop (`finishTake`), and again at the release or minimumHold of an A or Y
    /// press still held short of it (`failedPresses`). Released short, it is a short take that
    /// recorded nothing (shortTake), so it can be the double tap; long enough to count, "Can't
    /// record." and nothing is sent. Its line is the failure's, with `held_s` and `failed_as`.
    func takeFailed(_ button: Button, _ current: Int, started: Date, pressed: Date, _ entry: [String: Any],
                    released: Date?) {
        var entry = entry
        let held = ((released ?? Date()).timeIntervalSince(started) * 100).rounded() / 100
        entry["held_s"] = held
        // An A take swallowed at a closed tab's drop (closedTab) that failed: never a tap or "Can't
        // record.". Released, its end now; still held, its release ends it (`released`).
        if button == .a, closedTab.swallowing {
            endTakeRun(button)
            if released != nil { entry["event"] = "take swallowed"; _ = swallowedPressEnded(entry) }
            return updateTakeMarker()
        }
        switch failedTake(button, held: held, released: released != nil) {
        case .wait(let remaining):
            failedPresses[button] = (current, started, pressed, entry)
            DispatchQueue.main.asyncAfter(deadline: .now() + remaining) {
                guard let press = failedPresses[button], press.take == current else { return }   // released
                failedPresses[button] = nil
                takeFailed(button, current, started: started, pressed: pressed, press.entry, released: nil)
            }
            return   // run/recording stays until it is decided
        case .tap:
            entry["failed_as"] = "tap"
            shortTake(button, entry, pressed: pressed, released: released ?? Date())
        case .take:
            entry["failed_as"] = "take"
            say("Can't record.")   // with a draft open, it stays open (decision 16)
            endTakeRun(button)
            button == .y ? discardOpenedTab(entry) : log(entry)
        }
        updateTakeMarker()   // after the reply has started, so queued speech waits for it
    }

    /// va-record died mid-take, before the release (VoiceCore's midTakeFailure): the take is over. Once
    /// it is minimumHold long, "Can't record." now, not at the release; shorter, an A or Y press waits
    /// for its release, a tap, or minimumHold (takeFailed). Its release, or Start's next tap, then does
    /// nothing more; Y's tab opened at the tick is closed, as for any failed take.
    func lostTake(_ button: Button, _ current: Int, _ reason: String) {
        guard recording == button, take == current else { return }   // released already: its stop reported it
        recording = nil
        closeScribe()
        if button == .start { lostStartTake = takeStarted }
        _ = try? recorder.stop(releasedAt: nil)   // va-record has gone: this only collects its status
        var entry = recorder.timing
        entry["button"] = button.rawValue
        entry["error"] = "recording failed: \(reason)"
        entry["lost"] = "mid-take"
        takeFailed(button, current, started: takeStarted, pressed: takePressed, entry, released: nil)
        music.watch(after: button, exitedAt: recorder.exitedAt)
    }

    /// X pressed while A, Y or Start records (VoiceCore's xDropsTake): the take is dropped at once,
    /// with the nothing tone (as a Y tap's cancel of A's parts, decision 32) and nothing transcribed or typed, so a take
    /// said wrong can be started over. As lostTake: va-record is stopped with no release, and Y's tab
    /// opened at the tick is closed again, but with no "Can't record.". `lostStartTake` stays unset, so
    /// Start's next tap begins a new take; an A or Y release that follows finds no `recording` and does
    /// nothing (`released`); A or Y's run of short takes ends, so the drop is never half a double tap.
    /// `by` .y: chat mode's Y held chatCancelHold during the take (yHeld; specs/chat-bindings.md): the
    /// same drop, except that an A part goes alone and the parts kept before it stay (dropClosesDraft),
    /// as on the phone. `forLock`: the lock came on during the take (specs/controller-lock.md, D2): Y's
    /// rule, so a part goes alone and A's kept parts stay, never X's, and no tone (the gesture plays the
    /// lock's tone instead; an automatic lock plays none).
    func dropTake(by dropper: Button = .x, forLock: Bool = false) {
        guard let button = recording else { return }
        let rule = forLock ? Button.y : dropper
        let dropsDraft = dropClosesDraft(by: rule, recording: button, draftOpen: aDraft.isOpen, take: aTake)
        recording = nil
        closeScribe()   // no commit: the take's audio already sent is never transcribed (Q6)
        _ = try? recorder.stop(releasedAt: nil)   // SIGTERM: va-record ends; the WAV is never read
        var entry: [String: Any] = ["button": dropper.rawValue, "event": "take dropped", "take": button.rawValue]
        if forLock { entry["button"] = nil; entry["by"] = "lock" }
        else if dropper == .y { entry["mode"] = DeskMode.chat.rawValue; entry["held_s"] = chatCancelHold }
        if dropsDraft {
            // A part with parts kept: the whole draft goes (decision 14), on `work` after any part still
            // being transcribed, so none is left to open a new one.
            entry["draft"] = "dropped"
            work.async {
                let segments = draft?.segments.count ?? 0
                draft = nil
                log(["button": Button.x.rawValue, "event": "draft dropped", "segments": segments])
            }
        }
        if rule == .y, button == .a, aTake == .segment, !dropsDraft {
            // Y's drop of a part with parts kept: that part alone, the draft still open with them.
            entry["draft"] = "kept"
            aDraft.takeEnded()
            draftAnchor = nil
        } else if button == .a, aTake != .plain {
            // A part: with parts kept the draft is closed (above); A's first part, with nothing kept
            // yet, just never opens it.
            aDraft.dropped()
            draftAnchor = nil
            reportDraft()
        } else {
            // Y, Start, or a plain A take (hold-to-send), whose drop leaves any parts left over from
            // parts mode kept.
            endTakeRun(button)
        }
        // Through the release tone's wait: played at once, on the closing call link, it is often not heard.
        if !forLock { doneTone(button, exitedAt: recorder.exitedAt, sound: nothingSound(), cue: .nothing, event: "drop tone") }
        button == .y ? discardOpenedTab(entry) : log(entry)
        // An A take swallowed at a closed tab's drop: its end, the line said again unless it plays.
        if button == .a { _ = swallowedPressEnded(["event": "take swallowed", "by": forLock ? "lock" : dropper.rawValue]) }
        updateTakeMarker()
        music.watch(after: button, exitedAt: recorder.exitedAt)
    }

    /// A D-pad press: left and right focus the next tab of their walk through the recent tabs and speak
    /// its name. Not while A or Y records or delivers, so A's target can't change under a take. Presses
    /// run in order; each stops the last one's speech once its tab is in front (in dpadPressed). Up and
    /// down switch the visual summary window's page (pageStep, pagePressed), on the same queue after
    /// the same busy checks, stopping no speech. While the window shows the reply page, left and right
    /// scroll it instead of walking the tabs (scrollPressed, AO-12). The bridge's Mac mode sends its
    /// D-pad presses here too (remoteLine), always in Mac mode. In chat mode (`chat`, a desk press's)
    /// up and down step the chat's answer mode and left and right walk its conversations
    /// (chatModeAction; specs/desk-chat-mode.md).
    func moved(_ direction: Direction, chat: Bool = false) {
        if chat {
            var fields: [String: Any] = ["dpad": direction.rawValue]
            let action = chatModeAction(direction)
            fields["chat_action"] = action.logName
            guard recording == nil, !delivering, case .control(let request) = action else {
                return log(fields.merging(["ignored": "busy", "mode": DeskMode.chat.rawValue]) { _, new in new })
            }
            stopSpeech()
            return chatControl.async { chatControlPressed(request, fields) }
        }
        guard recording == nil, !delivering else { return log(["dpad": direction.rawValue, "ignored": "busy"]) }
        if pageStep(direction) != nil { return navigation.async { pagePressed(direction) } }
        navigation.async { if !scrollPressed(direction) { dpadPressed(direction) } }
    }

    /// A part from the phone (a remote `segment`, decision 20), on main: it opens a draft, anchored on
    /// the tab in front as the line arrives (decision 21), or adds to the open one, from either
    /// input. Appended on `work` behind any part before it, typing nothing and with no delivery, so it
    /// never waits for one (decision 18). A desk part recording now that was to open a draft becomes
    /// its next part instead, behind this one. One with no words (the phone says its own line for an
    /// empty take) isn't kept.
    func remoteSegment(_ text: String) {
        // The phone's parts are Mac mode's (decision 5): with the desk's chat-mode draft open, this
        // one isn't kept, with the nothing tone (the phone's cue), and the desk's parts stay as they are.
        guard partJoinsDraft(draftMode: draftMode, pressMode: .mac) else {
            log(["button": Button.a.rawValue, "source": "remote", "event": "segment", "ignored": "draft of the other mode"])
            reportDraft()
            playTone(nothingSound(), cue: .nothing)
            return
        }
        let take = aDraft.remoteSegment()
        if take == .opensDraft { draftChat = false }
        let opening = take == .opensDraft ? DraftAnchor(on: navigation) : nil
        if recording == .a, aTake == .opensDraft {
            aTake = .segment
            draftAnchor = nil
        }
        reportDraft()
        let number = aDraft.number
        work.async {
            if let opening {
                draft = Draft(anchor: opening.session, marks: sttEngine.marks)
                log(["button": Button.a.rawValue, "source": "remote", "event": "draft opened", "anchor": draft?.anchor ?? "none"])
            }
            var entry: [String: Any] = ["button": Button.a.rawValue, "source": "remote", "event": "segment", "text": text]
            if dropIfAnchorClosed(&draft, &entry) {
                log(entry)
                DispatchQueue.main.async { draftClosedAtPart(number) }
                return
            }
            if draft?.append(text) == true {
                entry["event"] = "segment kept"
                entry["segments"] = draft?.segments.count ?? 0
                entry["anchor"] = draft?.anchor ?? "none"
            } else {
                entry["ignored"] = draft == nil ? "no draft" : "empty"
            }
            log(entry)
            if entry["ignored"] != nil { DispatchQueue.main.async { segmentCameBackEmpty(number) } }
        }
    }

    /// A remote `send` or `drop` with no draft open: the nothing tone, which goes to the phone as its
    /// cue in Mac mode, and the draft's state again, so the phone's copy closes.
    func noRemoteDraft(_ gesture: RemoteGesture) {
        var entry: [String: Any] = gesture.logFields
        entry["source"] = "remote"
        entry["ignored"] = "no draft"
        log(entry)
        reportDraft()
        playTone(nothingSound(), cue: .nothing)
    }

    /// One line from run/remote.sock (VoiceCore's RemoteGesture), on main: logged with
    /// `"source":"remote"`, then run through the controller's own handlers, with their busy checks,
    /// stopSpeech() calls and queues. One the busy checks refuse is dropped with their log line, as the
    /// desk refuses the press, except a take that comes during a delivery, which waits for it.
    func remoteLine(_ line: String) {
        guard let gesture = RemoteGesture.parse(line) else {
            return log(["source": "remote", "ignored": "not a gesture", "line": String(line.prefix(200))])
        }
        var fields: [String: Any] = gesture.logFields
        fields["source"] = "remote"
        log(fields)
        switch gesture {
        case .stop(let button):
            // Sent at a press that stops speech at the desk (an A or Y press, Start's take as it starts)
            // whose gesture comes later or never, so the heard rule and the pause's cancel act as at the
            // desk; Select's tap, the phone's own voice until 2026-11-14, sent one too, and is now a `tap`
            // gesture. Under an A press's busy check. An A press in the Mac's parts mode keeps a pause
            // (specs/parts-listen-between.md, decision 9), as the desk's does.
            guard recording == nil, !delivering else { return log(["g": "stop", "source": "remote", "ignored": "busy"]) }
            let keep = remoteStopSpeech(button: button, mode: currentAMode()) == .keepPause
            if stopSpeech(keepingPause: keep) == .keepPause {
                log(["g": "stop", "source": "remote", "speech": PressSpeech.keepPause.rawValue])
            }
        case .tap(.y):
            // The phone's single Y tap, timed there (decision 13): it cancels A's kept parts, as the
            // desk's does once its window passes; with none it does nothing, as the desk's.
            guard yTapAction(draftOpen: aDraft.isOpen) == .cancelDraft else {
                return log(["button": Button.y.rawValue, "source": "remote", "ignored": "no draft"])
            }
            cancelDraft(number: aDraft.number, by: .y, source: "remote")
        case .tap(let button):
            // As the controller's tap: its first release, then the window passing with no second press.
            // No times: the phone timed it.
            tapped(button, .first, timing: TapTiming())
            tapped(button, .single, timing: TapTiming())
        case .double(let button) where takeDoubleTap(button) != nil:
            // A or Y's: under the busy check its second press would pass to be a take; no stopSpeech(),
            // since each press sent its `stop` line.
            guard recording == nil, !delivering else { return log(["button": button.rawValue, "ignored": "busy"]) }
            takeDoubleTapped(button)
        case .double(.x):
            // X's first release (a pause, or a pause 10 s back) is not replayed: the phone paused its own
            // speech at its first tap, so here it would take that fresh pause 10 s back with a tick, which
            // the desk's double tap doesn't do. Only the recap.
            tapped(.x, .double, timing: TapTiming())
        case .double(let button):
            tapped(button, .first, timing: TapTiming())
            tapped(button, .double, timing: TapTiming())
        case .hold(let button):
            held(button)
        case .take(let button, let text):
            // Refused while a take records on the Mac; during a delivery it waits (remoteTakes).
            if recording != nil { return log(["button": button.rawValue, "source": "remote", "ignored": "busy"]) }
            if delivering { return remoteTakes.append((button, text, Date())) }
            startRemoteTake(button, text)
        case .segment(let text):
            remoteSegment(text)
        case .send:
            // The phone's send tap, timed there: as the desk's once its window passes, on `work` after
            // any delivery, with no sent tone (the phone played its own, decision 22).
            guard aDraft.sendNow() else { return noRemoteDraft(gesture) }
            recordingPartOpensNewDraft()
            draftSendTapped(tone: false)
        case .drop:
            // X during a part on the phone (decision 20): the kept parts go, with no tone here (the phone
            // played its nothing tone, decision 32).
            guard aDraft.isOpen else { return noRemoteDraft(gesture) }
            closeDraft(["button": Button.a.rawValue, "source": "remote", "event": "draft dropped"])
        case .dpad(let direction):
            moved(direction)
        }
    }

    /// One line from run/focus.sock, on main: a tap on the visual window's sidebar row
    /// (specs/mac-visual-mobile.md) goes to that tab as an L arrival does (goToPressed), on
    /// `navigation` with the D-pad and L, and not while A, Y or Start records or delivers (as `moved`).
    func focusLine(_ line: String) {
        guard let tab = focusTab(line: line) else {
            return log(["source": "visual", "ignored": "not a tab", "line": String(line.prefix(200))])
        }
        guard recording == nil, !delivering else { return log(["go": tab, "source": "visual", "ignored": "busy"]) }
        navigation.async { goToPressed(tab) }
    }

    /// Every lock, the gesture's and the automatic one, clears the press state (specs/controller-lock.md,
    /// D2), so nothing from before the lock acts after it and nothing stays down: a take recording is
    /// dropped unsent by Y's rule (a part alone, A's kept parts staying), a failed press still waiting
    /// is forgotten (no "Can't record."), every press and its hold timer (B, X, L and R's, set in
    /// `pressed`, which check `downAt`), every tap run and its window (A's pending send, Y's cancel,
    /// Start's tap) and a chat-mode Y press go. A's kept parts, a delivery under way, a reply playing
    /// and a chat turn go on. The lock itself passes no release of a press from before it (ControllerLock).
    func clearPressState() {
        if recording != nil { dropTake(forLock: true) }
        _ = swallowedPressEnded(["event": "press ended", "by": "lock"])   // a swallowed A press with no take
        failedPresses.removeAll()
        downAt.removeAll()
        tapRuns.removeAll()
        takeTaps.removeAll()
        startRun = TapRun(hold: startTapHold)
        aDraft.reset()
        if yPress != nil {
            yPress = nil
            chatDeliveries.yReleased()   // a delivery's typing held by a Y press goes on
        }
        updateTakeMarker()
    }

    /// A change of the lock or the guard (ControllerLock), on main: the guard file, the press state,
    /// the cue (D9: the gesture's only, on the Mac) and the log line. The guard's pause of the speech
    /// playing is the output watch's (outputChanged), since only a drop starts it.
    func lockChanged(_ change: LockChange) {
        switch change {
        case .locked(let kind, let guardOn):
            if guardOn { writeSpeakerGuard(why: "the headset disconnected") }
            clearPressState()
            var entry: [String: Any] = ["lock": "on", "by": kind.rawValue]
            if kind == .automatic { entry["why"] = "the headset disconnected" }
            if guardOn { entry["guard"] = "on" }
            log(entry)
            if kind == .manual { playLockCue(lockSound()) }
        case .unlocked(let guardEnded):
            removeSpeakerGuard()   // with no headset, the speakers are chosen until one connects (D5)
            var entry: [String: Any] = ["lock": "off", "by": "gesture"]
            if guardEnded { entry["guard"] = "off"; entry["speaker"] = "chosen (unlocked with no headset)" }
            log(entry)
            playLockCue(unlockSound())
        case .guardOn:
            writeSpeakerGuard(why: "the headset disconnected")
            log(["guard": "on", "lock": "manual", "why": "the headset disconnected"])
        case .headsetBack(let lifted, let guardEnded):
            removeSpeakerGuard()
            var entry: [String: Any] = lifted ? ["lock": "off", "by": "a headset connected"] : ["lock": lock.lock.rawValue]
            if guardEnded { entry["guard"] = "off" }
            log(entry)
        }
    }

    /// One desk button change, through the lock (D1, D2) before `pressed` or `released`. While locked a
    /// press does nothing but log `ignored locked` and, at most once per 2 s, play the locked tone.
    /// Select and Start down together start the chord: both buttons' runs are cancelled with the press
    /// state of the first one down, and the lock toggles after 1 s with both still down.
    func controllerButton(_ button: Button, down: Bool) {
        switch lock.button(button, down: down, at: Date().timeIntervalSinceReferenceDate) {
        case .pass:
            down ? pressed(button) : released(button)
        case .swallowed:
            break
        case .ignored(let cue):
            log(["button": button.rawValue, "ignored": "locked"])
            if cue { playLockCue(lockedSound()) }
        case .chordStarted(let token):
            tapRuns[.select] = nil
            startRun = TapRun(hold: startTapHold)
            downAt[.select] = nil
            downAt[.start] = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + lockChordHold) {
                if let change = lock.chordHeld(token: token) { lockChanged(change) }
            }
        case .chordShort(let locked, let cue):
            log(["event": "lock chord", "ignored": "released before 1 s", "lock": lock.lock.rawValue])
            if locked { if cue { playLockCue(lockedSound()) } }
            else { playTone(nothingSound(), cue: .nothing) }
        }
    }

    /// The default output changed (OutputWatch, `seen` when CoreAudio said so): logged with the old and
    /// new route and the device's name. A move from a headset to anything else guards (and locks when
    /// unlocked), then the speech playing is paused or stopped unless the phone's Mac mode has it
    /// (guardSpeech); a move back to a headset ends the guard and lifts an automatic lock (D3 to D6).
    func outputChanged(to route: String, device: String, seen: Date) {
        let old = outputRoute
        outputRoute = route
        log(["event": "output", "from": old, "to": route, "device": device])
        guard let change = lock.outputChanged(from: old, to: route) else { return }
        lockChanged(change)
        switch change {
        case .guardOn, .locked: guardSpeech(since: seen)
        case .unlocked, .headsetBack: break
        }
    }

    NotificationCenter.default.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { note in
        GCController.shouldMonitorBackgroundEvents = true   // setting it before a controller connects has crashed
        guard let controller = note.object as? GCController else { return }
        let name = controller.vendorName ?? "controller"
        print("connected: \(name)")
        // macOS binds the Zero 2's Select ("Button Options") to a system gesture, which swallowed a
        // quick second press, so Select's double tap never arrived (2026-11-13). Opt every button the
        // listener uses out of its gesture, and log which ones were bound.
        var gestures: [String] = []
        for (element, input) in controller.physicalInputProfile.buttons
        where elementLabels[element] != nil && input.isBoundToSystemGesture {
            input.preferredSystemGestureState = .disabled
            gestures.append(element)
        }
        log(["controller": name, "event": "connected", "system_gestures_disabled": gestures.sorted()])
        // A reconnect lands in Mac mode, silently, its run file removed (specs/desk-chat-mode.md, decision 4).
        if !probe { desk.reset(reason: "reconnect") }
        for (element, input) in controller.physicalInputProfile.buttons {
            input.pressedChangedHandler = { _, _, isDown in
                if probe {
                    print("\(element) \(isDown ? "down" : "up")  label: \(elementLabels[element]?.rawValue ?? "-")")
                } else if let button = elementLabels[element] {
                    controllerButton(button, down: isDown)
                }
            }
        }
        if !probe, let pad = controller.physicalInputProfile.dpads[navigationDpad] {
            var reader = DpadReader()
            pad.valueChangedHandler = { _, x, y in
                guard let direction = reader.update(x: x, y: y) else { return }
                // Locked: the move is dropped (D1), with the locked tone at most once per 2 s.
                if let cue = lock.dpad(at: Date().timeIntervalSinceReferenceDate) {
                    log(["dpad": direction.rawValue, "ignored": "locked"])
                    if cue { playLockCue(lockedSound()) }
                    return
                }
                moved(direction, chat: desk.isChat)
            }
        }
        if probe {
            for (element, pad) in controller.physicalInputProfile.dpads {
                pad.valueChangedHandler = { _, x, y in print("\(element) x=\(x) y=\(y)") }
            }
            print("buttons: \(controller.physicalInputProfile.buttons.keys.sorted())")
            print("dpads: \(controller.physicalInputProfile.dpads.keys.sorted())")
        }
    }
    NotificationCenter.default.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main) { _ in
        print("disconnected")
        log(["event": "disconnected"])
        if let button = recording {
            closeScribe()
            _ = try? recorder.stop()
            recording = nil
            updateTakeMarker()
            music.watch(after: button, exitedAt: recorder.exitedAt)
            if button == .y { discardOpenedTab(["button": button.rawValue, "ignored": "disconnected"]) }
        }
        downAt.removeAll()
        tapRuns.removeAll()
        takeTaps.removeAll()
        startRun = TapRun(hold: startTapHold)
        aDraft.reset()   // a draft stays open (decision 10); a segment recording now is lost
        draftAnchor = nil
        yPress = nil   // a chat-mode Y drop or cancel still held never acts
        chatDeliveries.yReleased()
        lock.controllerDisconnected()   // the chord and the presses forgotten; the lock stays (D8)
    }
    // Not in probe mode: the look at the tab in front once a second, for left and right's recent order,
    // on `navigation` with the D-pad (startTabPoll); each tab's background count every 2 s for the
    // visual window's sidebar, on its own queue (startActivityPoll); and the remote input (Remote.swift):
    // the layout the phone times its gestures with, for the bridge to serve, and the socket the bridge
    // sends them on.
    if !probe {
        startTabPoll(on: navigation)
        startActivityPoll()
        layoutWatch.start()   // with A's mode, rewritten when it changes
        // At the bridge's connect, whether or not Mac mode's flag is written yet (the bridge connects
        // first), the draft's state, so one left open shows on the phone (decision 20).
        if let error = remote.start(at: remoteSocketPath, onConnect: { DispatchQueue.main.async { reportDraft() } },
                                    onLine: { line in DispatchQueue.main.async { remoteLine(line) } }) {
            log(["event": "remote input", "error": error])
        }
        if let error = focusInput.start(at: focusSocketPath, onLine: { line in DispatchQueue.main.async { focusLine(line) } }) {
            log(["event": "focus input", "error": error])
        }
        // The default output, for the speaker guard (specs/controller-lock.md, D6).
        if let status = outputWatch.start(onChange: { route, device, seen in outputChanged(to: route, device: device, seen: seen) }) {
            log(["event": "output watch", "error": Int(status)])
        }
    }
    print(probe ? "Press buttons; Ctrl-C to stop." : "Listening. A, held: speak a part of a prompt, kept and not sent; each later hold adds a line; tapped: send the parts as one prompt to the tab the first started in (with VA_A_MODE=hold-to-send, bin/va-a-mode: each hold sent at its release); double tap: the status of the tab in front. Y: new session; tapped with A's parts kept: cancel them; double tap: ask the tab in front whether it is done and can close. Start: tap, say a command (clear, copy, restart, rename, model, effort), tap again. D-pad left and right: the tabs, in every worktree, most recent first. L: the next tab with a waiting summary; held, close the tab. R, held: send the suggested reply or go with the recommendation; double tap: ask for the recommendation. B, held: allow a request, or with none yes, proceed; tapped: skip ahead 5 s, resume a pause, or play the last summary; double tap: ask what's open and what's next. X, held: deny a request, or with none ask for the last reply again in more detail; tapped: pause, back 10 s while paused, or the last summary paused 10 s before its end; double tap: ask for a recap; pressed during an A, Y or Start take: drop the take (during A's part with parts kept, all of them). Select: the next persona; double tap: the next voice. Ctrl-C to stop.")
    RunLoop.main.run()
    exit(0)
}
