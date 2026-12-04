import Foundation
import VoiceCore

// A's draft at the desk (specs/multi-segment-prompts.md): its segments are kept on `work` (the
// delivery queue) and typed into the anchor tab as one prompt at the send tap, never one by one.
// Controller.swift decides the gestures (VoiceCore's DraftGesture) on main; these run on `work`.

/// The tab in front at a draft-opening press, looked up off the main queue so the press isn't held
/// up (decision 7: the draft goes where it started). On `queue`, the D-pad's (`navigation`): a D-pad
/// move, L jump or sidebar click still focusing its tab finishes first, so the anchor is the tab it
/// brought to the front, never the one it left. Nothing on that queue waits on `work`, where
/// `session` waits for the lookup. In chat mode (`chat`, specs/desk-chat-mode.md, decision 2) the
/// anchor is the live chat's zmx session, whatever tab is in front.
final class DraftAnchor: @unchecked Sendable {
    private let done = DispatchGroup()
    private var value: String?

    init(on queue: DispatchQueue, chat: Bool = false) {
        done.enter()
        queue.async {
            self.value = chat ? currentChat()?.zmx : aTarget(focusedTab: focusedTab())
            self.done.leave()
        }
    }

    var session: String? {
        done.wait()
        return value
    }
}

/// A segment's WAV, one of a few in turn, never run/take.wav: a segment's press may come while the
/// one before is still being transcribed, and its Whisper fallback reads its WAV after the release
/// (decision 18). Eight in turn: one is reused only eight segments later, long after it was read.
func segmentWav(take: Int) -> String { "\(run)/segment-\(take % 8).wav" }

/// What a draft's send did, for the gesture on main.
/// `dropped`: a chat-mode send a Y drop stopped before its line was typed. `tabClosed`: a send whose
/// anchor tab is closed (refuseFromAnchor), whose line main says (sayTabClosed). Either way the draft
/// is gone, as a sent one is, and never opens again.
enum DraftOutcome { case sent, refused, empty, dropped, tabClosed }

/// What a part's release came to on `work`: kept; not kept (silent, empty or no draft), which may
/// close the draft (segmentCameBackEmpty); or the draft dropped with it, its anchor tab closed
/// (dropIfAnchorClosed), which closes the draft and says its line on main (draftClosedAtPart).
enum SegmentOutcome { case kept, empty, dropped }

/// Whether `anchor`'s tab has been closed: its zmx session is gone from one good `zmx list`
/// (VoiceCore's draftAnchorGone, which a failed or empty list never satisfies).
func draftAnchorClosed(_ anchor: String) -> Bool {
    let zmx = sh(["zmx", "list"], capture: true)
    return draftAnchorGone(anchor: anchor, list: zmx.output, status: zmx.status)
}

/// A part about to join the open draft, on `work` (a desk part or the phone's): when the draft has
/// parts and its anchor tab has been closed since, the draft is dropped, every part with this one, so
/// no part joins a draft that can never be sent (Curtis, 2026-11-29). Never sent to another tab: the
/// parts may be half a message for the closed tab's session. Returns whether it was dropped; the
/// caller closes the gesture on main and says "The draft's tab is closed. Draft dropped." there
/// (draftClosedAtPart, sayTabClosed), which opens ClosedTabWindow.
func dropIfAnchorClosed(_ draft: inout Draft?, _ entry: inout [String: Any]) -> Bool {
    guard let current = draft, current.anchorClosed(draftAnchorClosed) else { return false }
    entry["event"] = "draft dropped"
    entry["ignored"] = "tab closed"
    entry["anchor"] = current.anchor ?? "none"
    entry["segments"] = current.segments.count
    entry["said"] = draftTabClosedSpeech
    draft = nil
    return true
}

/// A segment's release that counted, on `work`: transcribed as a take is (`transcript`, after the
/// silence check `deliver` makes), and appended to the open draft, never sent. A silent or empty one
/// says "Didn't catch that." and isn't kept (decision 16). One whose draft's anchor tab has been
/// closed drops the draft (dropIfAnchorClosed). `pressed` and `released` time the part markers
/// (specs/scribe-stt.md D21, Draft's `marks`).
func keepSegment(_ draft: inout Draft?, wav: String, held: Double, level: Float, timing: [String: Any],
                 pressed: Date, released: Date, scribe: ScribeSession?) -> SegmentOutcome {
    var entry: [String: Any] = ["button": Button.a.rawValue, "event": "segment", "held_s": held,
                                "level_db": levelDB(level)]
    entry.merge(timing) { current, _ in current }
    defer { log(entry) }
    if isSilent(level: level) {
        scribe?.close()   // no commit (Decision 12 of mac-streaming-stt)
        entry["ignored"] = "silent take"
        entry["said"] = emptySpeech
        say(emptySpeech, extraLeadMS: silentTakeExtraLeadMS)
        return .empty
    }
    let text = transcript(wav: wav, released: released, scribe: scribe, &entry)
    entry["text"] = text
    guard draft != nil else {
        entry["ignored"] = "no draft"   // the draft opens before its first segment, or was dropped since
        return .empty
    }
    if dropIfAnchorClosed(&draft, &entry) { return .dropped }
    guard draft!.append(text, times: Draft.PartTimes(pressed: pressed, released: released)) else {
        entry["said"] = emptySpeech
        say(emptySpeech)
        return .empty
    }
    entry["event"] = "segment kept"
    entry["segments"] = draft!.segments.count
    entry["anchor"] = draft!.anchor ?? "none"
    return .kept
}

/// A refused send's line, said from its anchor tab (decision 27, Curtis, 2026-11-17, 18:35): B and X
/// answer the tab in front, and the next tap sends to the anchor, so with the anchor behind it is
/// brought to the front first. A waiting request (`refusal` nil) then lands as L's jump to one does
/// (`arrive`: focus, speech stopped, the tab's name and the request, marked spoken); any other
/// refusal is said after the tab's name (draftRefusedSpeech). In front, each is said as A's is. A
/// closed anchor (its zmx session gone, draftAnchorClosed) drops the draft (its line said on main), and one in no
/// worktree whose session still runs says it can't be found and keeps it. Run on `navigation`.
/// Returns whether the draft is dropped (Curtis, 2026-11-29: kept, it took every later part and
/// refused every send, since the tab could never come back).
func refuseFromAnchor(_ anchor: String, refusal: String?, _ entry: inout [String: Any]) -> Bool {
    let layout = currentLayout()
    switch draftAnchorPlace(layout, anchor: anchor, gone: draftAnchorClosed(anchor)) {
    case .inFront:
        if let refusal {
            entry["said"] = refusal
            say(refusal)
        } else if !remindInstead(anchor, &entry) {   // answered since it was read: the next tap sends
            entry["said"] = answerRequestFirstSpeech
            say(answerRequestFirstSpeech)
        }
    case .closed:
        entry["event"] = "draft dropped"
        entry["ignored"] = "tab closed"
        entry["said"] = draftTabClosedSpeech   // said on main, with its window (sayTabClosed)
        return true
    case .unfound:
        entry["said"] = draftTabUnfoundSpeech
        say(draftTabUnfoundSpeech)
    case .behind(let target):
        entry["brought_to_front"] = true
        let session = layout.session(ofTab: target.tab)
        let name = layout.worktrees.first(where: { $0.id == target.worktree })
            .map { navigationSpeech(worktree: $0, target: target, title: title(ofTab: target.tab, session: session)) } ?? ""
        guard let refusal else {
            arrive(at: target, name: name, session: session, focus: focusCommands(target), label: "draft",
                   dry: false, &entry)
            return false
        }
        for command in focusCommands(target) {
            let status = sh(command).status
            if status != 0 { entry["focus_exit"] = Int(status) }
        }
        listenerMoves.note(tab: target.tab)
        stopSpeech()
        let speech = name.isEmpty ? refusal : draftRefusedSpeech(name: name, refusal: refusal)
        entry["said"] = speech
        say(speech)
    }
    return false
}

/// The send tap's work, on `work` behind every segment's transcription: the draft's text typed into
/// its anchor tab as one paste and submitted (step 1: a bracketed paste keeps its line breaks in
/// both agents), or into a Mac chat tab as one line (decision 29). Refused as A's take is (no tab,
/// no session in it, a waiting request, a dialog), keeping the draft for a later tap, but dropped
/// when its anchor tab has been closed (refuseFromAnchor, `.tabClosed`, so it never opens again); with no
/// segment kept (its last part came back empty after the send tap's sent tone), the nothing tone,
/// through the release tone's wait from the send tap's `exitedAt` (doneTone), and it closes. Parts
/// anchored on a chat tab go only in chat mode (`chatMode`, the desk's mode at the send tap; the
/// remote's send is Mac mode's): in Mac mode the send is refused with "Double tap Start for chat
/// mode." and the parts are kept (specs/desk-chat-mode.md, decision 10). `delivery`: a chat-mode
/// send's number in `chatDeliveries`, which a Y drop can stop before the typing.
func sendDraft(_ draft: inout Draft?, exitedAt: Date?, navigation: DispatchQueue, chatMode: Bool = false,
               delivery: Int? = nil) -> DraftOutcome {
    var entry: [String: Any] = ["button": Button.a.rawValue, "event": "draft sent"]
    defer { log(entry) }
    guard let current = draft, !current.isEmpty else {
        draft = nil
        entry["event"] = "draft empty"
        entry["segments"] = 0
        doneTone(.a, exitedAt: exitedAt, sound: nothingSound(), cue: .nothing, event: "nothing tone")
        return .empty
    }
    entry["segments"] = current.segments.count
    entry["chars"] = current.text.count
    guard let anchor = current.anchor else {
        entry["event"] = "draft refused"
        entry["said"] = noSessionSpeech
        say(noSessionSpeech)
        return .refused
    }
    entry["session"] = anchor
    let agents = liveClaudeSessions()
    let claude = agents[anchor]
    // A Mac chat tab (decision 29, Curtis, 2026-11-17, 19:23): the parts as one line, typed as A's
    // take to a chat is, with no paste (its codes would reach the chat as text) and no dialog to
    // refuse on. The chat markers are read only for a tab with no agent session, as frontTakeTarget does.
    var chat = false
    if claude == nil, case .chat = aTakeTarget(session: anchor, agents: agents, chats: liveChatSessions()) {
        chat = true
        entry["chat"] = true
        if !chatMode {
            entry["event"] = "draft refused"
            entry["said"] = chatModeHintSpeech
            say(chatModeHintSpeech)
            return .refused
        }
        entry["mode"] = DeskMode.chat.rawValue
    } else if chatMode {
        // In chat mode nothing reaches an agent tab, and no tab moves (decision 2): parts not anchored
        // on the live chat (the phone's, from its Mac mode) are kept; a chat gone since says so.
        entry["event"] = "draft refused"
        entry["mode"] = DeskMode.chat.rawValue
        if claude == nil, currentChat() == nil {
            entry["said"] = chatClosedSpeech
            _ = desk.leaveChat(reason: "chat closed")
            say(chatClosedSpeech)
        } else {
            // An agent tab's parts, or a chat that isn't the one now live: kept, with the nothing tone.
            entry["ignored"] = "not the chat"
            doneTone(.a, exitedAt: exitedAt, sound: nothingSound(), cue: .nothing, event: "nothing tone")
        }
        return .refused
    }
    // A's refusals, in A's order: no session in the tab, a waiting request (said as its reminder,
    // `refusal` nil), then a dialog. Said from the anchor tab (refuseFromAnchor).
    let request = claude != nil && requestReminder(requests(in: anchor, waitingRequests())) != nil
    let refusal = chat ? nil : claude == nil ? noSessionInTabSpeech(agent) : request ? nil : typingRefusal(status: claude?.status)
    if request || refusal != nil {
        entry["event"] = "draft refused"
        if refusal != nil, let claude { entry["status"] = claude.status ?? "none" }
        // On `navigation`, in order with the D-pad, L and sidebar clicks, which focus tabs there.
        if navigation.sync(execute: { refuseFromAnchor(anchor, refusal: refusal, &entry) }) {
            draft = nil   // the anchor tab is closed: dropped, never kept for a tap that can't send
            return .tabClosed
        }
        return .refused
    }
    let file = "\(run)/draft.txt"
    guard (try? (chat ? current.line : current.text).write(toFile: file, atomically: true, encoding: .utf8)) != nil else {
        entry["event"] = "draft refused"
        entry["error"] = "couldn't write \(file)"
        return .refused
    }
    // A chat-mode send waits while a Y press made during it is down, and a Y held chatCancelHold stops
    // it before its line is typed (specs/chat-bindings.md, decision 17). The parts go with it, as the
    // phone's send takes its draft at the tap and never gives it back (decision 13: Y's hold cancels a
    // question once it is sent), so a later part opens a new draft.
    if chat, let delivery, !chatDeliveries.pass(delivery) {
        entry["event"] = "draft dropped"
        entry["ignored"] = "dropped by Y"
        draft = nil
        return .dropped
    }
    let started = Date()
    let status = send(file, to: anchor, &entry, paste: !chat, quiet: true)
    switch draftSendRefusal(sendExit: status) {
    case .none:
        break
    case .fromAnchor:   // a request came after the check above: said from the anchor, as that one is
        entry["event"] = "draft refused"
        if navigation.sync(execute: { refuseFromAnchor(anchor, refusal: nil, &entry) }) {
            draft = nil
            return .tabClosed
        }
        return .refused
    case .say(let speech):
        entry["event"] = "draft refused"
        entry["said"] = speech
        say(speech)
        return .refused
    }
    entry["deliver_ms"] = milliseconds(since: started)
    draft = nil
    return .sent
}
