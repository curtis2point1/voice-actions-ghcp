import Foundation
import Testing
@testable import VoiceCore

// Desk chat mode (DeskChat.swift, specs/desk-chat-mode.md).

/// A Start press of `length` seconds at `at`, through its TapRun: the release's tap, and the release time.
private func startTap(_ run: inout TapRun, at: Double, length: Double = 0.1) -> (press: Tap?, release: Tap?, end: Double) {
    let press = run.press(at: at)
    return (press, run.release(at: at + length), at + length)
}

// MARK: The mode and Start's run (decisions 1, 4 and 7)

@Test func theDeskStartsInMacModeAndTheDoubleTapTogglesBothWays() {
    var mode = DeskMode.mac   // what the listener holds at its start and after a reconnect
    #expect(startTapAction(.double, mode: mode) == .toggle)
    mode = mode.toggled
    #expect(mode == .chat)
    #expect(startTapAction(.double, mode: mode) == .toggle)
    mode = mode.toggled
    #expect(mode == .mac)
}

@Test func theRunFileHoldsChatOnly() {
    #expect(deskModeFileName == "desk-mode")
    #expect(deskModeFileText == "chat\n")
}

@Test func startsDoubleTapIsTwoPressesWithinTheWindowAndNeverATake() {
    var run = TapRun(hold: startTapHold)
    let first = startTap(&run, at: 10)
    #expect(first.release == .first)
    #expect(startTapAction(first.release!, mode: .mac) == nil)   // waits: no take at the first release
    let second = startTap(&run, at: first.end + 0.35)
    #expect(second.release == .double)
    #expect(startTapAction(.double, mode: .mac) == .toggle)
    #expect(startTapAction(.double, mode: .chat) == .toggle)
    #expect(run.windowEnded(after: second.end) == nil)   // no single tap after it
}

@Test func startsDoubleTapIsTurnedDownWhileAsPartsAreKept() {
    // The coordinator's calls (2026-11-22, under decision 2): a draft never crosses modes.
    #expect(startTapAction(.double, mode: .mac, draftMode: .mac) == .refuseToggle)
    #expect(startTapAction(.double, mode: .chat, draftMode: .chat) == .refuseToggle)
    #expect(startTapAction(.double, mode: .mac, draftMode: nil) == .toggle)
    // Chat-mode parts kept across a reconnect (which lands in Mac mode): the way back is open.
    #expect(startTapAction(.double, mode: .mac, draftMode: .chat) == .toggle)
    #expect(startTapAction(.single, mode: .mac, draftMode: .mac) == .beginTake)   // the single tap is unchanged
    #expect(startTapAction(.single, mode: .chat, draftMode: .chat) == .nothing)
}

// MARK: Start's double tap over the chat's reply (Curtis, 2026-11-23: the same as the phone)

private let toggleRun = "/r/run/waiting"
private let chatZmx = "supa-chat"
private let chatFile = "\(toggleRun)/\(chatZmx)/1700000000.1.txt"
private let idleAnswer = ControlAnswer.waiting(waiting: false, turning: false, live: true)

private func toggleStep(mode: DeskMode = .chat, busy: Bool = false, answer: ControlAnswer? = idleAnswer,
                        chat: String? = chatZmx, playing: PlayingSpeech? = nil,
                        paused: PausedSpeech? = nil) -> StartToggleStep {
    startToggleStep(mode: mode, busy: busy, answer: answer, chatSession: chat, waitingDir: toggleRun,
                    playing: playing, paused: paused)
}

@Test func startsDoubleTapStopsTheChatsPlayingReplyAndDropsItsWaitingFile() {
    let playing = PlayingSpeech(session: chatZmx, waiting: [chatFile])
    #expect(toggleStep(playing: playing) == .stopFirst(over: "playing", stop: .everything, waiting: [chatFile]))
    // No answer from the chat in time counts as no turn, as Y's down does.
    #expect(toggleStep(answer: nil, playing: playing) == .stopFirst(over: "playing", stop: .everything, waiting: [chatFile]))
}

@Test func startsDoubleTapOverTheChatsReplyKeepsAnotherTabsPause() {
    // The chat's reply playing while another tab's summary is paused: that pause stays, for B.
    let playing = PlayingSpeech(session: chatZmx, waiting: [chatFile])
    let agentPause = PausedSpeech(session: "supa-agent", position: 7, waiting: ["\(toggleRun)/supa-agent/1.txt"])
    #expect(toggleStep(playing: playing, paused: agentPause)
            == .stopFirst(over: "playing", stop: .sparingPause, waiting: [chatFile]))
    // A pause of the chat's own ends with its reply.
    let chatPause = PausedSpeech(session: chatZmx, position: 7)
    #expect(toggleStep(playing: playing, paused: chatPause) == .stopFirst(over: "playing", stop: .everything, waiting: [chatFile]))
}

@Test func startsDoubleTapStopsTheChatsPausedReply() {
    let paused = PausedSpeech(session: chatZmx, position: 12, waiting: [chatFile])
    #expect(toggleStep(paused: paused) == .stopFirst(over: "paused", stop: .everything, waiting: [chatFile]))
    // Another tab's speech playing over it (the phone's Mac mode): only the pause ends.
    let other = PlayingSpeech(session: "supa-agent", waiting: ["\(toggleRun)/supa-agent/1.txt"])
    #expect(toggleStep(playing: other, paused: paused) == .stopFirst(over: "paused", stop: .pauseOnly, waiting: [chatFile]))
}

@Test func startsDoubleTapLeavesAnotherTabsSpeechAlone() {
    let agent = "supa-agent"
    #expect(toggleStep(playing: PlayingSpeech(session: agent, waiting: ["\(toggleRun)/\(agent)/1.txt"])) == .toggle)
    #expect(toggleStep(paused: PausedSpeech(session: agent, position: 3)) == .toggle)
    #expect(toggleStep() == .toggle)                                   // nothing playing
    #expect(toggleStep(chat: nil, playing: PlayingSpeech(session: chatZmx)) == .toggle)   // no live chat found
}

@Test func startsDoubleTapIsRefusedDuringTheChatsTurnOrATake() {
    let playing = PlayingSpeech(session: chatZmx, waiting: [chatFile])
    let turning = ControlAnswer.waiting(waiting: false, turning: true, live: true)
    #expect(toggleStep(answer: turning, playing: playing) == .refuse("turning"))
    #expect(toggleStep(busy: true, playing: playing) == .refuse("busy"))
    // A take or delivery under way at Start's press uses it up before any double tap (startTap).
    #expect(startTap(recording: .a, delivering: false) == .ignore)
    #expect(startTap(recording: nil, delivering: true) == .ignore)
}

@Test func startsDoubleTapIntoChatModeStopsNothing() {
    let playing = PlayingSpeech(session: chatZmx, waiting: [chatFile])
    let turning = ControlAnswer.waiting(waiting: false, turning: true, live: true)
    #expect(toggleStep(mode: .mac, busy: true, answer: turning, playing: playing) == .toggle)
}

@Test func startsDoubleTapRemovesOnlyFilesInTheChatsOwnWaitingFolder() {
    let stray = ["\(toggleRun)/supa-agent/1.txt", "\(toggleRun)/\(chatZmx)/../supa-agent/1.txt",
                 "\(toggleRun)/\(chatZmx)/", "/elsewhere/\(chatZmx)/1.txt", "\(toggleRun)/\(chatZmx)/sub/1.txt"]
    let playing = PlayingSpeech(session: chatZmx, waiting: stray + [chatFile])
    #expect(toggleStep(playing: playing) == .stopFirst(over: "playing", stop: .everything, waiting: [chatFile]))
    #expect(toggleStep(chat: "../x", playing: PlayingSpeech(session: "../x")) == .toggle)
}

@Test func startsDoubleTapRemovesOnlyTextFilesAndNeverForADotSession() {
    // removeItem takes a folder with everything in it: only `.txt` names go, and a chat session of
    // "." or ".." (its folder the waiting folder itself, or run/) names nothing to remove.
    let folder = "\(toggleRun)/\(chatZmx)"
    let stray = ["\(folder)/.", "\(folder)/..", "\(folder)/sub", "\(folder)/1.json", "\(folder)/.txt", "\(folder)/1.txt.part"]
    let playing = PlayingSpeech(session: chatZmx, waiting: stray + [chatFile])
    #expect(toggleStep(playing: playing) == .stopFirst(over: "playing", stop: .everything, waiting: [chatFile]))
    for dot in [".", ".."] {
        let files = ["\(toggleRun)/\(dot)/supa-agent", "\(toggleRun)/\(dot)/1.txt"]
        #expect(toggleStep(chat: dot, playing: PlayingSpeech(session: dot, waiting: files)) == .toggle)
        #expect(toggleStep(chat: dot, paused: PausedSpeech(session: dot, position: 1, waiting: files)) == .toggle)
    }
}

@Test func aPartJoinsOnlyADraftOfItsOwnMode() {
    #expect(partJoinsDraft(draftMode: nil, pressMode: .chat))
    #expect(partJoinsDraft(draftMode: .chat, pressMode: .chat))
    #expect(!partJoinsDraft(draftMode: .mac, pressMode: .chat))   // the phone's Mac-mode draft
    #expect(!partJoinsDraft(draftMode: .chat, pressMode: .mac))
}

@Test func theSwitchBacksPlaybackGoesThroughTheSpeechQueue() {
    let speak = speakArguments(mac: "/m", text: "The tests pass.", kind: "summary", session: "supa-a",
                               intro: "Claude asks to run git push.", waiting: ["/r/w/1.txt"], spokenMark: "/r/p/1.json")
    #expect(queuedArguments(mac: "/m", speak) == ["VA_SPEAK_SPOKEN_MARK=/r/p/1.json", "/m/bin/va-play", "/m/bin/va-speak",
                                                  "summary", "The tests pass.", "supa-a", "--intro",
                                                  "Claude asks to run git push.", "--waiting", "/r/w/1.txt"])
    #expect(queuedArguments(mac: "/m", ["/m/bin/va-speak", "short", "A=B"]) == ["/m/bin/va-play", "/m/bin/va-speak", "short", "A=B"])
    // The re-review: the check at the item's turn goes between va-play and the speech.
    let check = frontCheckArguments(mac: "/m", session: "supa-a", pending: "/r/p/1.json", unsaid: true, waiting: ["/r/w/1.txt"])
    #expect(check == ["/m/bin/va-front-check", "supa-a", "--pending", "/r/p/1.json", "--unsaid", "--waiting", "/r/w/1.txt", "--"])
    #expect(queuedArguments(mac: "/m", speak, check: check)
            == ["VA_SPEAK_SPOKEN_MARK=/r/p/1.json", "/m/bin/va-play"] + check + Array(speak.dropFirst()))
    #expect(frontCheckArguments(mac: "/m", session: "supa-a") == ["/m/bin/va-front-check", "supa-a", "--"])
    #expect(frontCheckArguments(mac: "/m", session: "supa-a", pending: "/r/p/1.json")
            == ["/m/bin/va-front-check", "supa-a", "--pending", "/r/p/1.json", "--"])
}

@Test func theSwitchBackPlaysTheFrontTabsRequestThenItsSummaries() {
    // Hooks review, must-fix 1: L never picks the tab in front, so the switch back plays what waited there.
    #expect(switchBackPlay(reminder: "Claude asks to run git push.", summaries: "The tests pass.")
            == .summaries(intro: "Claude asks to run git push."))
    #expect(switchBackPlay(reminder: nil, summaries: "The tests pass.") == .summaries(intro: nil))
    #expect(switchBackPlay(reminder: "Claude asks to run git push.", summaries: "") == .request)
    #expect(switchBackPlay(reminder: nil, summaries: "") == .nothing)
}

@Test func theAgentTabsWaitOnlyInChatModeWithThePhonesMacModeOff() {
    #expect(agentSpeechWaits(mode: .chat, remoteActive: false))
    #expect(!agentSpeechWaits(mode: .chat, remoteActive: true))   // the phone's Mac mode: its speech, as before
    #expect(!agentSpeechWaits(mode: .mac, remoteActive: false))
}

@Test func startsSingleTapActsOnlyOnceTheWindowHasPassed() {
    for length in [0.05, 0.3, 0.9, 0.999] {   // any press released under 1 s is a tap, slow ones too
        var run = TapRun(hold: startTapHold)
        let tap = startTap(&run, at: 10, length: length)
        #expect(tap.release == .first)
        #expect(run.windowEnded(after: tap.end) == .single)
        #expect(startTapAction(.single, mode: .mac) == .beginTake)
        #expect(startTapAction(.single, mode: .chat) == .nothing)
    }
    // A second press 0.45 s after the release is too late: the first is a single tap at that press.
    var run = TapRun(hold: startTapHold)
    let tap = startTap(&run, at: 10)
    #expect(run.press(at: tap.end + 0.45) == .single)
}

@Test func aStartPressOf1sOrMoreDoesNothing() {
    // Curtis, 2026-11-24 (AO-73): the phone's 1 s ceiling, keeping the controller's power on
    // (about 4.6 s) and power off (8 s) out.
    #expect(startTapHold == 1.0)
    for length in [1.0, 1.001, 4.6, 8.0] {
        var run = TapRun(hold: startTapHold)
        let press = startTap(&run, at: 10, length: length)
        #expect(press.release == nil)
        #expect(run.windowEnded(after: press.end) == nil)   // no single tap: no take, no nothing tone
        #expect(run.press(at: press.end + 2) == nil)   // and no run left for a later press to end
    }
}

@Test func aSlowPressUnder1sStillMakesTheDoubleTap() {
    for (first, second) in [(0.9, 0.1), (0.1, 0.9), (0.999, 0.999)] {
        var run = TapRun(hold: startTapHold)
        let one = startTap(&run, at: 10, length: first)
        #expect(one.release == .first)
        let two = startTap(&run, at: one.end + 0.3, length: second)
        #expect(two.release == .double)
        #expect(run.timing.holds.count == 2)
        #expect(abs(run.timing.holds[0] - first) < 1e-9)
    }
    // A press of 1 s or more inside the window is no second tap: the run ends with nothing, as any
    // TapRun hold drops its first tap.
    var run = TapRun(hold: startTapHold)
    let one = startTap(&run, at: 10)
    let long = startTap(&run, at: one.end + 0.3, length: 4.6)
    #expect(long.release == nil)
    #expect(run.windowEnded(after: long.end) == nil)
}

@Test func theRunSaysWhetherAPressIsDown() {
    var run = TapRun(hold: startTapHold)
    #expect(!run.isDown)
    _ = run.press(at: 10)
    #expect(run.isDown)
    _ = run.release(at: 11.5)
    #expect(!run.isDown)
}

// MARK: The button map (specs/chat-bindings.md, "The desk's chat mode")

@Test func everyRowOfTheMapHasItsAction() {
    let rows: [(Button, ChatGesture, ChatAction)] = [
        (.a, .hold, .take),
        (.a, .tap, .aTap),
        (.a, .double, .aTap),   // two taps are two taps: no text
        (.y, .hold, .newConversationTake),
        (.y, .tap, .yTap),
        (.y, .double, .yTap),
        (.x, .tap, .playback),
        (.x, .hold, .playback),   // a press of any length is a tap
        (.x, .double, .playback),
        (.b, .tap, .playback),
        (.b, .hold, .playback),
        (.b, .double, .playback),
        (.r, .tap, .nothing),   // every R press: the nothing tone
        (.r, .hold, .nothing),
        (.r, .double, .nothing),
        (.select, .tap, .control(.next)),
        (.select, .double, .control(.voice)),
        (.start, .double, .toggleMode),
        (.start, .tap, .nothing),
        (.l, .double, .control(.whereAmI)),
        (.l, .tap, .nothing),
        (.l, .hold, .nothing),   // the close-tab hold is off in chat mode
    ]
    for (button, gesture, action) in rows {
        #expect(chatModeAction(button, gesture) == action, "\(button) \(gesture)")
    }
    #expect(chatModeAction(.up) == .control(.mode(deeper: true)))
    #expect(chatModeAction(.down) == .control(.mode(deeper: false)))
    #expect(chatModeAction(.right) == .control(.walk(older: true)))
    #expect(chatModeAction(.left) == .control(.walk(older: false)))
}

@Test func chatModeTypesNoFixedTextAndMacModeKeepsItsQuickReplies() {
    // Decision 7: no chat-mode press maps to anything but a take, a tap, playback, a control request,
    // the nothing tone or the toggle.
    for button in Button.allCases {
        for gesture in [ChatGesture.tap, .double, .hold] {
            switch chatModeAction(button, gesture) {
            case .take, .newConversationTake, .aTap, .yTap, .playback, .control, .nothing, .toggleMode: break
            }
        }
    }
    // The desk's Mac-mode quick replies and A's status double tap are unchanged.
    #expect(takeDoubleTap(.a) == .status)
    #expect(takeDoubleTap(.y) == .quickReply)
    #expect(quickReply(.x, double: true) == "In two sentences, recap what you've recently completed.")
    #expect(quickReply(.b, double: true) == "What's open and what's the next step?")
    #expect(quickReply(.r, double: true) == "What is your recommendation?")
    #expect(quickReply(.y, double: true) == doneQuestion)
    #expect(quickReply(.b) == "Yes, proceed.")   // B's and X's holds there
    #expect(quickReply(.x) == explainAgainReply)
}

// MARK: Taps at once (specs/chat-bindings.md, decision 19)

@Test func chatModesXBAndRActAtTheirDown() {
    // X, B and R act at the down, with no TapRun; A and Y at their short take's release (shortTake).
    for button in [Button.x, .b, .r] { #expect(chatActsAtDown(button), "\(button)") }
    for button in [Button.a, .y, .select, .l, .start] { #expect(!chatActsAtDown(button), "\(button)") }
    #expect(chatCancelHold == minimumHold(.b))   // the desk's acting hold, not the phone's 1 s
}

@Test func xDuringATakeDropsItInMacModeOnly() {
    for button in [Button.a, .y, .start] {
        #expect(xDropsTake(recording: button))
        #expect(xDropsTake(recording: button, mode: .mac))
        #expect(!xDropsTake(recording: button, mode: .chat))   // decision 20: turned down, the take goes on
    }
    #expect(!xDropsTake(recording: nil, mode: .chat))
}

// MARK: Y's down (decision 17)

@Test func ysDownIsADropDuringATakeATurnCancelOverATurnAndElseATake() {
    let turn = ControlAnswer.waiting(waiting: false, turning: true, live: true)
    let idle = ControlAnswer.waiting(waiting: false, turning: false, live: true)
    let asking = ControlAnswer.waiting(waiting: true, turning: false, live: true)
    // During a recording or an untyped delivery: a drop, whatever the chat says (waiting isn't asked).
    #expect(chatYDown(busy: true, answer: nil) == .drop)
    #expect(chatYDown(busy: true, answer: turn) == .drop)   // never a `cancel`: it could stop an earlier line's answer
    #expect(chatYDown(busy: false, answer: turn) == .cancelTurn)
    #expect(chatYDown(busy: false, answer: idle) == .take)
    #expect(chatYDown(busy: false, answer: asking) == .take)   // a confirmation waiting is no turn
    #expect(chatYDown(busy: false, answer: nil) == .take)      // no chat, or no answer in time
    #expect(chatYDown(busy: false, answer: .refused("bad")) == .take)
    #expect(chatYWaitingTimeout <= 0.25)
}

@Test func ysDropTakesAPartAloneAndXsTheWholeDraft() {
    // Y in chat mode: the part goes, the kept parts stay, as on the phone.
    #expect(!dropClosesDraft(by: .y, recording: .a, draftOpen: true, take: .segment))
    #expect(!dropClosesDraft(by: .y, recording: .a, draftOpen: false, take: .opensDraft))
    // X in Mac mode, as before (specs/multi-segment-prompts.md, decision 14).
    #expect(dropClosesDraft(by: .x, recording: .a, draftOpen: true, take: .segment))
    #expect(!dropClosesDraft(by: .x, recording: .a, draftOpen: true, take: .plain))
    #expect(!dropClosesDraft(by: .x, recording: .y, draftOpen: true, take: .segment))
}

// MARK: The delivery gate (ChatDeliveries; decision 17, the ready test's second round)

@Test func aDropBeforeTheTypingStopsTheLine() {
    let gate = ChatDeliveries()
    let line = gate.started()
    #expect(gate.untyped(line))
    gate.yPressed()
    #expect(gate.drop(line))
    #expect(!gate.untyped(line))
    #expect(!gate.pass(line))   // never typed, and no wait: the press is no longer down
    // The next delivery is untouched by it.
    let next = gate.started()
    #expect(next != line)
    #expect(gate.pass(next))
}

@Test func aLineTypedBeforeTheHoldIsNotDropped() {
    let gate = ChatDeliveries()
    let line = gate.started()
    #expect(gate.pass(line))   // no Y press down: through at once
    #expect(!gate.untyped(line))
    gate.yPressed()            // a later press is no longer during this delivery
    #expect(!gate.drop(line))
    #expect(!gate.untyped(line))
}

@Test func theTypingWaitsWhileYIsDownAndGoesOnAtItsRelease() async {
    let gate = ChatDeliveries(bound: 5)
    let line = gate.started()
    gate.yPressed()
    let started = Date()
    async let passed = Task.detached { gate.pass(line) }.value
    try? await Task.sleep(nanoseconds: 100_000_000)
    #expect(gate.untyped(line))   // still waiting
    gate.yReleased()
    #expect(await passed)
    let waited = Date().timeIntervalSince(started)
    #expect(waited >= 0.09 && waited < 2)
    #expect(!gate.untyped(line))
}

@Test func aHoldDuringTheWaitDropsTheLine() async {
    let gate = ChatDeliveries(bound: 5)
    let line = gate.started()
    gate.yPressed()
    async let passed = Task.detached { gate.pass(line) }.value
    try? await Task.sleep(nanoseconds: 100_000_000)
    #expect(gate.drop(line))
    #expect(await passed == false)
}

@Test func theWaitEndsAtItsBoundWithNoRelease() {
    #expect(ChatDeliveries().untyped(1))   // the default bound is chatCancelHold plus a second, 1.5 s
    let gate = ChatDeliveries(bound: 0.2)
    let line = gate.started()
    gate.yPressed()
    let started = Date()
    #expect(gate.pass(line))   // nobody released: typed once the bound has passed
    let waited = Date().timeIntervalSince(started)
    #expect(waited >= 0.19 && waited < 1.5)
    #expect(!gate.untyped(line))
    #expect(!gate.drop(line))   // a hold that comes later finds it typed
}

@Test func anATakeIsTypedWithNoGuardWhileAConfirmationWaits() {
    // Decision 4's check: "yes" or "no" is said with A's take, typed as any line; nothing in the map
    // asks `waiting` for it, and a waiting confirmation doesn't turn Y's take into anything else.
    #expect(chatModeAction(.a, .hold) == .take)
    #expect(chatYDown(busy: false, answer: .waiting(waiting: true, turning: false, live: true)) == .take)
}

// MARK: Y names a new conversation (specs/chat-y-names-conversation.md)

@Test func yesNameIsAskedOnlyForATakeWithWordsAndSaidOnlyFromTheChatsLine() {
    #expect(newConversationStep(hasWords: false) == .empty)   // nothing sent
    #expect(newConversationStep(hasWords: true) == .askName)
    #expect(newConversationStep(answer: .speech(say: "Named Tax questions.", voice: "Jonathan", uncached: true)) == .say)
    #expect(newConversationStep(answer: .refused("turn")) == .drop)   // a turn runs: the nothing tone
    #expect(newConversationStep(answer: .refused("empty")) == .drop)  // no name in the take
    #expect(newConversationStep(answer: .refused("bad")) == .drop)    // a chat built before `name`
    #expect(newConversationStep(answer: .ok) == .drop)                // never typed: nothing to type now
    #expect(newConversationStep(answer: nil) == .drop)
    #expect(newConversationStep(answer: .waiting(waiting: false, turning: false, live: true)) == .drop)
}

// MARK: The socket's lines (decision 6)

@Test func eachRequestIsOneJSONLine() {
    let lines: [(ControlRequest, String)] = [
        (.state, #"{"op":"state"}"#),
        (.next, #"{"op":"next"}"#),
        (.voice, #"{"op":"voice"}"#),
        (.mode(deeper: true), #"{"op":"mode","dir":"up"}"#),
        (.mode(deeper: false), #"{"op":"mode","dir":"down"}"#),
        (.walk(older: true), #"{"op":"walk","dir":"older"}"#),
        (.walk(older: false), #"{"op":"walk","dir":"newer"}"#),
        (.whereAmI, #"{"op":"where"}"#),
        (.waiting, #"{"op":"waiting"}"#),
        (.cancel, #"{"op":"cancel"}"#),
        (.name("Tax questions"), #"{"op":"name","name":"Tax questions"}"#),
        // A take's quotes, backslash and slash, JSON-encoded so the chat reads the line.
        (.name(#"The "D-pad" fix \ 1/2"#), #"{"op":"name","name":"The \"D-pad\" fix \\ 1/2"}"#),
    ]
    for (request, json) in lines {
        #expect(request.line == json + "\n")
        let object = try? JSONSerialization.jsonObject(with: Data(request.line.utf8)) as? [String: String]
        #expect(object?["op"] == request.op)
        #expect(ControlRequest(op: request.op, dir: object?["dir"], name: object?["name"]) == request)   // va-listen --control's parse
    }
    #expect(ControlRequest(op: "new") == nil)   // gone (specs/chat-y-names-conversation.md)
    #expect(ControlRequest(op: "name") == nil)
    #expect(ControlRequest(op: "state", name: "x") == nil)
    #expect(ControlRequest(op: "mode") == nil)
    #expect(ControlRequest(op: "walk", dir: "up") == nil)
    #expect(ControlRequest(op: "next", dir: "older") == nil)
    #expect(ControlRequest(op: "delete") == nil)
    #expect(ControlRequest(op: "cancel", dir: "up") == nil)
}

@Test func cancelsAnswersAreOkOrARefusal() {
    // Decision 16's contract: ok when a running turn was cancelled, refused empty with none; a chat
    // built before the op refuses it as bad. The listener plays the nothing tone for each.
    #expect(ControlAnswer.parse(#"{"ok":true}"#) == .ok)
    #expect(ControlAnswer.parse(#"{"refused":"empty"}"#) == .refused("empty"))
    #expect(ControlAnswer.parse(#"{"refused":"bad"}"#) == .refused("bad"))
}

@Test func eachAnswerIsParsed() {
    #expect(ControlAnswer.parse(#"{"say":"Chat mode, General.","voice":"Siren"}"#)
            == .speech(say: "Chat mode, General.", voice: "Siren", uncached: false))
    #expect(ControlAnswer.parse(#"{"say":"Lighthouse story. Yesterday.","voice":"Hana","uncached":true}"#)
            == .speech(say: "Lighthouse story. Yesterday.", voice: "Hana", uncached: true))
    #expect(ControlAnswer.parse(#"{"say":"Standard.","voice":null}"#) == .speech(say: "Standard.", voice: nil, uncached: false))
    #expect(ControlAnswer.parse(#"{"say":"Deep.","voice":""}"#) == .speech(say: "Deep.", voice: nil, uncached: false))
    #expect(ControlAnswer.parse(#"{"waiting":true,"turning":false,"live":true}"#) == .waiting(waiting: true, turning: false, live: true))
    #expect(ControlAnswer.parse(#"{"waiting":false,"turning":true,"live":true}"#) == .waiting(waiting: false, turning: true, live: true))
    #expect(ControlAnswer.parse(#"{"waiting":false,"turning":false,"live":false}"#) == .waiting(waiting: false, turning: false, live: false))
    #expect(ControlAnswer.parse(#"{"waiting":true,"turning":false}"#) == .waiting(waiting: true, turning: false, live: true))   // without it: live
    #expect(ControlAnswer.parse(#"{"ok":true}"#) == .ok)
    #expect(ControlAnswer.parse(#"{"refused":"turn"}"#) == .refused("turn"))
    #expect(ControlAnswer.parse(#"{"refused":"end"}"#) == .refused("end"))
    // Anything else is no answer, and plays the nothing tone where one was needed.
    #expect(ControlAnswer.parse("") == nil)
    #expect(ControlAnswer.parse("not json") == nil)
    #expect(ControlAnswer.parse(#"{"say":"  "}"#) == nil)
    #expect(ControlAnswer.parse(#"{"waiting":true}"#) == nil)
    #expect(ControlAnswer.parse(#"{"ok":false}"#) == nil)
    #expect(ControlAnswer.parse(#"["say"]"#) == nil)
}

@Test func theModeLineIsTheChatsInItsVoiceOrChatModeWithNoAnswer() {
    let line = chatModeLine(.speech(say: "Chat mode, General.", voice: "Siren", uncached: false))
    #expect(line.say == "Chat mode, General." && line.voice == "Siren")
    let none = chatModeLine(nil)
    #expect(none.say == "Chat mode." && none.voice == nil)
    #expect(chatModeLine(.refused("bad")).say == "Chat mode.")
    #expect(ControlAnswer.speech(say: "x", voice: "Katie", uncached: false).voice == "Katie")
    #expect(ControlAnswer.ok.voice == nil)
}

@Test func anUncachedLineGoesToVaSpeakMarked() {
    let args = speakArguments(mac: "/m", text: "Lighthouse story.", voice: "Hana", uncached: true)
    #expect(args == ["VA_SPEAK_VOICE=Hana", "VA_SPEAK_UNCACHED=1", "/m/bin/va-speak", "short", "Lighthouse story."])
    #expect(!speakArguments(mac: "/m", text: "Deep.").contains("VA_SPEAK_UNCACHED=1"))
}

// MARK: Which chat, and the markers' new fields

@Test func chatModeDrivesTheNewestMarker() {
    let old = ChatSession(pid: 10, zmx: "supa-a", started: 100)
    let new = ChatSession(pid: 11, zmx: "supa-b", started: 200)
    let none = ChatSession(pid: 12, zmx: "supa-c")
    #expect(chatModeChat(["supa-a": old, "supa-b": new, "supa-c": none]) == new)
    #expect(chatModeChat(["supa-c": none]) == none)
    #expect(chatModeChat([:]) == nil)
}

@Test func aMarkersStartedAndSocketAreRead() {
    let files = chatSessionFiles([
        Data(#"{"pid": 7, "zmx": "supa-a", "started": 1763400000, "title": "chat va", "sock": "/r/chat/7.sock"}"#.utf8),
        Data(#"{"pid": 8, "zmx": "supa-b", "started": true, "sock": ""}"#.utf8),
        Data(#"{"pid": 9, "zmx": "supa-c", "started": "soon", "sock": 3}"#.utf8),
    ])
    #expect(files.map(\.session) == [
        ChatSession(pid: 7, zmx: "supa-a", title: "chat va", started: 1763400000, sock: "/r/chat/7.sock"),
        ChatSession(pid: 8, zmx: "supa-b"),
        ChatSession(pid: 9, zmx: "supa-c"),
    ])
}

// MARK: Decision 10: A in the chat's tab in Mac mode

@Test func aTakeOrSendToAChatTabInMacModeIsRefusedWithTheHint() {
    // The same target the desk's A take, its send and the remote's take and send all look up.
    let zmx = ["supa-a": 100]
    let parents = [100: 1, 101: 100, 102: 101]
    let chat = ChatSession(pid: 102, zmx: "supa-a")
    let chats = chatSessions(zmx: zmx, parents: parents, files: [(102, chat)])
    let target = aTakeTarget(session: "supa-a", agents: [:], chats: chats)
    #expect(macModeRefusal(target) == "Double tap Start for chat mode.")
    let agent = ClaudeSession(sessionId: "s", cwd: "/tmp")
    #expect(macModeRefusal(.agent(agent)) == nil)
    #expect(macModeRefusal(.none) == nil)
}

// MARK: Decision 5: the remote always acts in Mac mode

@Test func theRemoteKeepsItsMacModeGestures() {
    // Start takes only a `take` from the phone (its double tap is the phone's own switch), so no remote
    // line can toggle the desk's mode, and every other gesture runs Mac mode's handlers (remoteLine).
    #expect(remoteKinds(.start) == [.take])
    #expect(RemoteGesture.parse(#"{"g":"START","kind":"double"}"#) == nil)
    #expect(RemoteGesture.parse(#"{"g":"START","kind":"take","text":"close tab"}"#) == .take(.start, text: "close tab"))
}

// MARK: Decision 9: the agent tabs' speech waits in chat mode

@Test func anArrivalInChatModePlaysNothingSoItsSummaryWaits() {
    let names = ["1794930703.5.txt"]
    #expect(arrivalAction(session: "supa-b", waiting: names, voiceTab: true, request: false, recording: false,
                          speaking: false, played: [], chatMode: true) == .nothing("chat mode"))
    #expect(arrivalAction(session: "supa-b", waiting: names, voiceTab: true, request: true, recording: false,
                          speaking: false, played: [], chatMode: true) == .nothing("chat mode"))   // nor its request
    #expect(arrivalAction(session: "supa-b", waiting: names, voiceTab: true, request: false, recording: false,
                          speaking: false, played: []) == .play("1794930703.5.txt"))   // Mac mode, as before
}

// MARK: A's lone tap in chat mode

@Test func aTapInChatModeSendsAtItsReleaseAndTwoTapsAreTwoTaps() {
    // Controller's chatATapped: the run ends with each tap (takeEnded), then sendNow. With parts kept,
    // the send at once, with no window; with none, nothing to send (the nothing tone).
    var gesture = DraftGesture()
    _ = gesture.press(at: 20)
    gesture.segmentRecorded(.opensDraft)
    _ = gesture.press(at: 22)
    gesture.takeEnded()
    #expect(gesture.sendNow() == true)
    #expect(!gesture.isOpen)
    gesture.takeEnded()   // a second tap at once after: nothing kept, so the nothing tone
    #expect(gesture.sendNow() == false)
    // A part dropped by Y (dropTake by Y: takeEnded, the draft still open) leaves the kept parts to send.
    var kept = DraftGesture()
    _ = kept.press(at: 30)
    kept.segmentRecorded(.opensDraft)
    #expect(kept.press(at: 32) == .segment)
    kept.takeEnded()
    #expect(kept.isOpen)
    #expect(kept.sendNow() == true)
}
