import Foundation

// Double taps on R, B, X and Select (specs/archive/mac-button-remap.md). A tap is a press released before
// the button's hold time (minimumHold); a second press that starts within doubleTapWindow of a tap's
// release continues the run, and its release as a tap is the double tap. There are no triple taps.
// A and Y count their double taps from their takes instead (TakeTapRun, below).

/// The longest gap from a tap's release to the next press that still makes a double tap. Measured on
/// B and R (2026-11-13, mac/README.md, "Measured"): 69 to 240 ms inside a double tap, 640 ms and more
/// between separate taps. 0.3 until 2026-11-21, when Curtis's double taps (Start's on the phone most)
/// often took a couple of tries: 0.4 on every button at the desk and on the phone, which reads it from
/// the published layout, each single tap acting 0.1 s later (specs/chat-tune-ups.md D4).
public let doubleTapWindow = 0.4

/// What a run of taps says to do.
public enum Tap: Equatable, Sendable {
    /// The run's first tap, at its release: only X acts on it (a pause or a rewind, at once).
    case first
    /// The run ended after one tap: doubleTapWindow passed with no second press. B, X, Select and L have one.
    case single
    /// The second tap of a run, at its release. A third or later tap does nothing.
    case double
}

/// A run of taps' times, as its run saw them (seconds): how long each of its counted taps was held,
/// the first first, and the gap from the first tap's release to the second's press. For listener.log,
/// so the hold times and doubleTapWindow can be tuned from what the presses were (Curtis, 2026-11-14,
/// 13:12, after a single B press counted as a double tap). Counting doesn't read it.
public struct TapTiming: Equatable, Sendable {
    public var holds: [Double]
    public var gap: Double?
    public init(holds: [Double] = [], gap: Double? = nil) { self.holds = holds; self.gap = gap }

    /// Its listener.log fields, in seconds to the millisecond: `held_s`, the last tap's hold (a single
    /// tap's, or a double tap's second), and with two taps `first_held_s` and `gap_s`. None with no
    /// taps, as for a remote gesture, whose times are the phone's.
    public var logFields: [String: Double] {
        func seconds(_ value: Double) -> Double { (value * 1000).rounded() / 1000 }
        guard let last = holds.last else { return [:] }
        var fields = ["held_s": seconds(last)]
        if holds.count > 1 { fields["first_held_s"] = seconds(holds[0]) }
        if let gap { fields["gap_s"] = seconds(gap) }
        return fields
    }
}

/// One button's run of taps, fed each press and release with its time (seconds, any clock), and told
/// when doubleTapWindow has passed after a release. A press that reaches `hold` is a hold, which the
/// listener acts on itself: it drops the run's first tap.
public struct TapRun: Sendable {
    public let hold: Double
    private var taps = 0
    /// The run's last tap release; nil with no run.
    private var lastRelease: Double?
    private var pressedAt: Double?
    /// The times of the run so far: its first two taps' holds, and the gap before the second.
    private var times = TapTiming()
    /// The times of the run the last tap returned (by `press`, `release` or `windowEnded`) belongs to,
    /// for its log line: one hold for `.first` and `.single`, two and the gap for `.double`.
    public private(set) var timing = TapTiming()

    public init(hold: Double) { self.hold = hold }

    /// Whether the run holds a press not yet released, so its release is counted (a tap or a hold).
    public var isDown: Bool { pressedAt != nil }

    /// A press at `time`. Within doubleTapWindow of the run's last tap it continues the run. Later, the
    /// run is over (its window's timer has not run yet): returns its single tap, if it had one, and a
    /// new run starts with this press.
    public mutating func press(at time: Double) -> Tap? {
        pressedAt = time
        guard let last = lastRelease else { return nil }
        guard time - last > doubleTapWindow else {
            if taps == 1 { times.gap = time - last }
            return nil
        }
        return end()
    }

    /// A release at `time`. A hold (`hold` or longer) ends the run with nothing; a tap counts in it:
    /// the first is `.first`, the second `.double`, any later one nothing.
    public mutating func release(at time: Double) -> Tap? {
        guard let start = pressedAt else { return nil }
        pressedAt = nil
        guard time - start < hold else { taps = 0; lastRelease = nil; times = TapTiming(); return nil }
        taps += 1
        lastRelease = time
        if taps <= 2 { times.holds.append(time - start) }
        switch taps {
        case 1: return returned(.first)
        case 2: return returned(.double)
        default: return nil
        }
    }

    /// doubleTapWindow has passed since the release at `release`: with no press since, the run ends,
    /// with `.single` if it had one tap. Nil for an older release, or while the button is down.
    public mutating func windowEnded(after release: Double) -> Tap? {
        guard pressedAt == nil, lastRelease == release else { return nil }
        return end()
    }

    /// Another button's press settles the run now, before its window has passed (X's lone tap at an A
    /// press, which would otherwise be refused as busy once A records): `.single` if the run holds one
    /// tap, and the run ends, so its window's timer then finds nothing. Nil with no run, or while the
    /// button is down; a run that already gave its double tap just ends.
    public mutating func settle() -> Tap? {
        guard pressedAt == nil, lastRelease != nil else { return nil }
        return end()
    }

    private mutating func end() -> Tap? {
        defer { taps = 0; lastRelease = nil; times = TapTiming() }
        return taps == 1 ? returned(.single) : nil
    }

    private mutating func returned(_ tap: Tap) -> Tap {
        timing = times
        return tap
    }
}

/// A or Y's double tap, counted from the button's takes, not from press and release: every A or Y
/// press starts a take at once, and the press blocks the listener while va-record starts (0.25 to
/// 0.55 s on the Shokz), so a tap's release is seen only after that and can't be told from a hold by
/// its own times. A take too short to count (holdCounts false, measured from the take's start) is a
/// tap. A tap whose press came within doubleTapWindow of the last tap's release, both as the listener
/// handled them, is the double tap; a third or later one does nothing. A take that failed and was
/// released short is a tap too (failedTake `.tap`, since 2026-11-15). A take that counts, or one that
/// failed at minimumHold or later ("Can't record."), ends the run (`end`). One run per button.
/// Neither has a single tap: a lone short take does nothing, as before.
public struct TakeTapRun: Sendable {
    private var taps = 0
    /// The run's last tap release; nil with no run.
    private var lastRelease: Double?
    /// The run's first take's hold, from its press to its release.
    private var firstHold: Double?
    /// The times of the run's last double tap, once `tap` has returned true, for its log line: both
    /// takes' holds, each from its press to its release as the listener handled them (so with
    /// va-record's start in them), and the gap from the first's release to the second's press.
    public private(set) var timing = TapTiming()

    public init() {}

    /// A take too short to count, pressed at `press` and released at `release` (seconds, any clock).
    /// Returns whether it is the run's double tap.
    public mutating func tap(pressedAt press: Double, releasedAt release: Double) -> Bool {
        if let last = lastRelease, press - last <= doubleTapWindow {
            taps += 1
            if taps == 2, let firstHold { timing = TapTiming(holds: [firstHold, release - press], gap: press - last) }
        } else {
            taps = 1
            firstHold = release - press
        }
        lastRelease = release
        return taps == 2
    }

    /// A take that counted, or failed as one (failedTake `.take`): the run is over.
    public mutating func end() { taps = 0; lastRelease = nil; firstHold = nil }

    /// Whether the run holds one tap and no more: a second press now would make the double tap.
    public var isLoneTap: Bool { taps == 1 }

    /// doubleTapWindow has passed since the tap released at `release`: true when it is still the run's
    /// lone tap, with the button not down (`down`: a press since that hasn't been counted yet), and
    /// the run ends. Y's single tap (specs/parts-listen-between.md, decision 11), as DraftGesture's
    /// `windowEnded` finds A's send. False for an older release, a run that became the double tap or
    /// ended in a take, or while the button is down.
    public mutating func windowEnded(after release: Double, down: Bool) -> Bool {
        guard !down, taps == 1, lastRelease == release else { return false }
        end()
        return true
    }

    /// Another button's press at `time` settles a lone tap still inside its window (an A press settles
    /// Y's, decision 12): true when the run holds one tap released no more than doubleTapWindow
    /// before, and the run ends, so its window's timer then finds nothing.
    public mutating func settle(at time: Double) -> Bool {
        guard taps == 1, let last = lastRelease, time - last <= doubleTapWindow else { return false }
        end()
        return true
    }
}

/// How A's holds behave (specs/multi-segment-prompts.md, decision 31, Curtis, 2026-11-17, 19:25):
/// `parts`, the default, every hold a kept part and a lone tap the send (decision 28), or
/// `holdToSend`, the original push to talk, every hold sent at its release with no draft. The one
/// value DraftGesture branches on. Its raw values are the setting's words (VA_A_MODE in
/// config.local.sh, bin/va-a-mode) and the remote layout's `a_mode`.
public enum AMode: String, Equatable, Sendable, CaseIterable {
    case parts
    case holdToSend = "hold-to-send"
}

/// The A mode config.local.sh sets (`VA_A_MODE=parts` or `VA_A_MODE=hold-to-send`, quoted or not,
/// with `export` before it or a comment after it, as zsh reads them), read by the listener at each A
/// press so a switch needs no restart. The last such line wins, as when zsh sources the file; with
/// none, or a value that isn't a mode, `parts`, which `va-a-mode status` says too. A line inside an
/// `if` counts whatever its condition: keep the setting on a line of its own, as va-a-mode writes it.
public func aModeSetting(_ configLocal: String) -> AMode {
    var mode = AMode.parts
    for line in configLocal.split(whereSeparator: \.isNewline) {
        var text = Substring(line.trimmingCharacters(in: .whitespaces))
        // `export VA_A_MODE=…` sets it as zsh sources the file.
        if text.hasPrefix("export ") { text = text.dropFirst("export ".count).drop(while: \.isWhitespace) }
        guard text.hasPrefix("VA_A_MODE=") else { continue }
        let rest = text.dropFirst("VA_A_MODE=".count)
        let value: Substring
        if let quote = rest.first, quote == "\"" || quote == "'" {
            // A quoted word: what is inside the quotes, whatever follows them (a comment).
            let inside = rest.dropFirst()
            value = inside.prefix { $0 != quote }
        } else {
            // A bare word: up to the first space, so `VA_A_MODE=hold-to-send # note` is hold-to-send.
            value = rest.prefix { !$0.isWhitespace && $0 != ";" }
        }
        mode = AMode(rawValue: String(value)) ?? .parts
    }
    return mode
}

/// What an A take is, decided at its press (DraftGesture), for when it counts: in `parts` mode, with
/// no draft open, the first part of a new one (its anchor looked up at this press), or with one
/// open, one more part, kept and not sent (decision 28); in `holdToSend`, a plain take sent at its
/// release. A take too short to count is a tap whatever it was pressed as.
public enum ATake: Equatable, Sendable {
    case plain, opensDraft, segment
}

/// A's drafts at the desk in `parts` mode (specs/multi-segment-prompts.md, decision 28, Curtis,
/// 2026-11-17, 19:14 and 19:17), counted from A's takes as A's double tap is (TakeTapRun, which it
/// holds for A): every take that counts is a part, kept and not sent, the first opening the draft. A
/// lone tap with parts kept is the send once doubleTapWindow has passed with no press since; with
/// none kept it does nothing, as a lone A tap always has. Two taps are still A's double tap (the
/// status), and leave the draft open; a third does nothing. A press within the window of a pending
/// send cancels it: its take is a part, or with that tap the double tap. Main-queue state: the text
/// lives on the delivery queue (Draft), so this only counts the parts not yet known to be empty; the
/// last of them coming back empty closes the draft, so a tap then does nothing and the next hold
/// opens a new one.
public struct DraftGesture: Sendable {
    public private(set) var isOpen = false
    private var run = TakeTapRun()
    /// A lone tap's release with a draft open: the send, once doubleTapWindow passes with no press.
    private var pendingSend: Double?
    /// Parts that counted since the draft opened, less those that came back empty.
    private var kept = 0
    /// Counts the drafts opened, so a part's late report (segmentEmpty) applies to its own only.
    public private(set) var number = 0

    public init() {}

    /// The run's last double tap's times (TakeTapRun's), for its log line.
    public var timing: TapTiming { run.timing }

    /// An A press that starts a take (or fails to), at `time` as the listener handled it, in `mode`:
    /// what its take is if it counts. It cancels a pending send. In `holdToSend` every take is plain,
    /// even with a draft left open from `parts` mode, which a lone tap still sends or a Y tap cancels.
    public mutating func press(at time: Double, mode: AMode = .parts) -> ATake {
        pendingSend = nil
        if mode == .holdToSend { return .plain }
        return isOpen ? .segment : .opensDraft
    }

    /// An A take too short to count, as TakeTapRun's `tap`: returns whether it is A's double tap. With
    /// a draft open, a lone one waits for its window to be the send (`windowEnded`).
    public mutating func tap(pressedAt press: Double, releasedAt release: Double) -> Bool {
        let double = run.tap(pressedAt: press, releasedAt: release)
        if isOpen, run.isLoneTap { pendingSend = release }
        return double
    }

    /// An A take that counted as a plain take (hold to send), or failed as one ("Can't record."): the
    /// run of taps is over; a draft stays open.
    public mutating func takeEnded() { run.end() }

    /// An A take pressed as `.opensDraft` or `.segment` counted, at its release: a part.
    /// `.opensDraft` starts a new draft, with the next `number`; either way the draft is open and
    /// holds one more part until it comes back empty.
    public mutating func segmentRecorded(_ take: ATake) {
        run.end()
        if take == .opensDraft {
            kept = 0
            number += 1
        }
        isOpen = true
        kept += 1
    }

    /// A part of draft `draft` (its `number`) was silent, empty or not transcribed: it isn't in the
    /// draft. With no part left the draft closes, and a pending send with it: a tap with nothing kept
    /// does nothing. One from an older draft (dropped or sent since) changes nothing.
    public mutating func segmentEmpty(draft: Int) {
        guard draft == number else { return }
        kept = max(0, kept - 1)
        if kept == 0 {
            isOpen = false
            pendingSend = nil
        }
    }

    /// doubleTapWindow has passed since the tap released at `release`: whether it is the draft's
    /// send, with no press since. False for an older release or with no send pending.
    public mutating func windowEnded(after release: Double) -> Bool {
        guard let pending = pendingSend, pending == release else { return false }
        send()
        return true
    }

    /// A press at `time`, before `press`: whether a pending send's window has passed (its timer not
    /// run yet), so it is sent now and the press comes after it.
    public mutating func overdue(at time: Double) -> Bool {
        guard let pending = pendingSend, time - pending > doubleTapWindow else { return false }
        send()
        return true
    }

    /// The phone's send tap (a remote `send`, decision 20), timed on the phone, and the desk's A tap
    /// in chat mode, at its release with no window (specs/chat-bindings.md, decision 2): with a draft
    /// open it is sent now, as a Mac-mode desk tap is once its window passes; false with none open.
    public mutating func sendNow() -> Bool {
        guard isOpen else { return false }
        send()
        return true
    }

    /// A part the phone recorded and transcribed (a remote `segment`, decision 20): what it is to the
    /// draft, opening one with none open, and counted as a desk part that counted is
    /// (segmentRecorded).
    public mutating func remoteSegment() -> ATake {
        let take: ATake = isOpen ? .segment : .opensDraft
        segmentRecorded(take)
        return take
    }

    /// The send was refused (a waiting dialog, no session or no tab): the draft is open again, as it
    /// was, for a later tap (decision 16).
    public mutating func reopen() { isOpen = true }

    /// X dropped the draft, or the first part before it opened (xDropsDraft, dropTake).
    public mutating func dropped() {
        isOpen = false
        kept = 0
        pendingSend = nil
        run.end()
    }

    /// Draft `draft` (its `number`) was dropped on `work` because its anchor tab is closed
    /// (draftAnchorGone, at a part): it closes, with every part counted for it and a pending send, so a
    /// tap does nothing and the next hold opens a new draft. One from an older draft changes nothing.
    /// The run of taps goes on: a tap in it may be the double tap.
    public mutating func anchorGone(draft: Int) {
        guard draft == number else { return }
        isOpen = false
        kept = 0
        pendingSend = nil
    }

    /// The controller went away: the run of taps and a pending send end; the draft stays open.
    public mutating func reset() {
        pendingSend = nil
        run.end()
    }

    private mutating func send() {
        pendingSend = nil
        run.end()
        isOpen = false
    }
}

/// What a double tap counted from takes (TakeTapRun) does (Curtis, 2026-11-13, 12:38): A's says the
/// status of the tab in front (until then Y's), and Y's types its question into the tab in front as
/// a quick reply (quickReply(.y, double: true)). Start has none: its taps begin and end a take.
public enum TakeDoubleTap: Equatable, Sendable {
    case status
    case quickReply
}

public func takeDoubleTap(_ button: Button) -> TakeDoubleTap? {
    switch button {
    case .a: return .status
    case .y: return .quickReply
    default: return nil
    }
}
