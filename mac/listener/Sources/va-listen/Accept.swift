import Foundation
import VoiceCore

// R is recommendations: its hold accepts the reply Claude Code suggests in a session's input line
// (specs/archive/mac-accept-suggestion.md). Since 2026-11-13 it allows no permission request (B does).
// The suggestion is only on screen, so this reads it with `zmx history --vt` (VoiceCore's inputLine
// decides what the line holds), sends Tab, checks the line is now typed text, and sends Return.
// With VA_SPEAK_SUGGESTION=off (config.sh, exported by bin/va-listen) it never takes a suggestion
// and always types "Go with your recommendation." (Curtis, 2026-11-13).

/// Whether R takes a suggestion shown in the input line: VA_SPEAK_SUGGESTION=on, read at the
/// listener's start, so a change reaches R after a restart.
let takesSuggestions = env["VA_SPEAK_SUGGESTION"] == "on"

/// After the Tab, how often the input line is read again, and for how long, until it is typed text.
let acceptPoll = 0.1, acceptTimeout = 1.0
/// If the line still isn't typed text when the poll ends, one more look this much later.
let acceptLateLook = 0.5

/// A session's screen with its colour codes, for inputLine.
func screenWithCodes(_ session: String) -> String {
    sh(["zmx", "history", session, "--vt"], capture: true).output
}

/// R's hold on this session. With a permission request waiting in it, says the request instead
/// (remindInstead), as A does. With none, sends the suggestion shown in its input line as its next
/// prompt, a voice one: Tab, then Return once the line holds the filled-in text, with the voice mark
/// written first. With an empty line, or any line with takesSuggestions off, it types "Go with your
/// recommendation." instead (sendReply).
/// Refuses, with the reason spoken, with no live Claude, on a dialog, and when the line has a draft
/// or the placeholder; mid-turn it sends, and Claude Code queues it, as for A. A send says a line for
/// the prompt it sent (saySent: "Suggestion taken!" or "Great, I'll go with my recommendation."), with no tick. Logs `tab_sent` and `accepted`, `reply` or `said`, in `entry`.
/// Returns whether a prompt was sent.
@discardableResult
func acceptSuggestion(_ session: String, _ entry: inout [String: Any]) -> Bool {
    entry["session"] = session
    entry["tab_sent"] = false
    func refuse(_ speech: String) -> Bool { entry["said"] = speech; say(speech); return false }

    if remindInstead(session, &entry) { return false }
    guard let claude = liveClaudeSessions()[session] else { return refuse(noSessionInTabSpeech(agent)) }
    // As A: only a dialog refuses; mid-turn the prompt is queued, and a busy session can show a suggestion.
    // Logged on every press, so a send mid-turn shows as one.
    entry["status"] = claude.status ?? "none"
    if let refusal = typingRefusal(status: claude.status) { return refuse(refusal) }
    // Read before anything is sent: a draft is never sent, the placeholder would only ignore the Tab,
    // and an empty line gets the recommendation reply typed in, as a quick reply is.
    // With Copilot, its own input box (VoiceCore's copilotInputLine); one it can't read is logged, and
    // gets the recommendation typed as an empty line does (specs/archive/copilot-voice-parity.md, decision B).
    let read = inputLine(screenWithCodes(session), agent: agent)
    if read == .unreadable { entry["input_line"] = "unreadable" }
    switch acceptStep(read, takesSuggestions: takesSuggestions) {
    case .refuse(let speech): return refuse(speech)
    case .reply(let text):
        return sendReply(text, to: session, &entry)   // send says why not; once sent, it says the reply
    case .tab: break
    }

    let started = Date()
    guard sh(["zmx", "send", session, "\t"]).status == 0 else { return refuse(noSessionSpeech) }
    entry["tab_sent"] = true
    // The press's queue hold (stopSpeech, queueHoldSeconds) would run out during the poll and the late
    // look, letting a queued summary or request start under R's reply: hold the queue through both.
    writeQueueHold(seconds: acceptTimeout + acceptLateLook + queueHoldSeconds)
    var line = InputLine.empty
    let deadline = Date().addingTimeInterval(acceptTimeout)
    repeat {
        Thread.sleep(forTimeInterval: acceptPoll)
        line = inputLine(screenWithCodes(session))
        if case .typed = line { break }
    } while Date() < deadline
    // A Tab that lands after the poll would leave the suggestion typed in the line while R says there
    // was none, and the next A take would be typed after it: look once more.
    if case .typed = line {} else {
        Thread.sleep(forTimeInterval: acceptLateLook)
        line = inputLine(screenWithCodes(session))
    }
    entry["tab_ms"] = milliseconds(since: started)
    guard case .typed(let text) = line else { return refuse(noSuggestionSpeech) }

    // The voice mark, so the reply is summarized: the one-shot token hooks/prompt.sh matches. Its old
    // contents come back if the Return fails, so the token never outlives a failed accept.
    let mark = "\(run)/voice/\(session)"
    let before = FileManager.default.contents(atPath: mark)
    FileManager.default.createFile(atPath: mark, contents: Data(acceptedSuggestionMark.utf8))
    let status = sh(["zmx", "send", session, "\r"]).status
    guard status == 0 else {
        entry["return_exit"] = Int(status)
        if let before { FileManager.default.createFile(atPath: mark, contents: before) }
        else { try? FileManager.default.removeItem(atPath: mark) }
        return refuse(noSessionSpeech)
    }
    deliveryLog("va-listen \(session) accepted \(text.count) characters")
    dropHeard(session, &entry)   // as send does: the summary this answers shouldn't play again
    entry["accepted"] = text
    saySent(text, &entry)
    return true
}

/// R held for minimumHold(.r): accept the suggestion in the tab in front (A's target), or say its
/// waiting request. The caller has stopped speech, which also cancels a pause. On `work`, or from
/// `--once R`.
func acceptPressed() {
    var entry: [String: Any] = ["button": Button.r.rawValue, "held_s": minimumHold(.r)]
    defer { log(entry) }
    guard let (session, _) = frontSession(&entry) else { return }
    acceptSuggestion(session, &entry)
}

/// One line in run/delivery.log, as va-send writes them.
func deliveryLog(_ message: String) {
    let formatter = DateFormatter()
    formatter.dateFormat = "HH:mm:ss"
    let url = URL(fileURLWithPath: "\(run)/delivery.log")
    if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
    guard let handle = try? FileHandle(forWritingTo: url) else { return }
    handle.seekToEndOfFile()
    handle.write(Data("\(formatter.string(from: Date())) \(message)\n".utf8))
    try? handle.close()
}
