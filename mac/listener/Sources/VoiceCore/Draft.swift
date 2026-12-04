import Foundation

/// A's draft (specs/multi-segment-prompts.md): the prompt spoken in segments and sent as one, with a
/// line break between them, to the tab that was in front when it opened (its anchor, decision 7).
/// The listener keeps it in memory only, on its delivery queue (decision 17); DraftGesture decides
/// the gestures on main.
public struct Draft: Equatable, Sendable {
    /// The zmx session of the tab in front at the draft-opening press; nil when Supacode reported none.
    public let anchor: String?
    /// Whether the joins carry the part markers (specs/scribe-stt.md D4 and D21): the engine's `marks`,
    /// so with Whisper, Copilot mode's default engine, the draft is as it was.
    public let marks: Bool
    /// The kept segments, in order, each with its whitespace collapsed.
    public private(set) var segments: [String] = []
    /// Each kept segment's press and release on the wall clock: a desk part's, nil for the phone's.
    public private(set) var times: [PartTimes?] = []

    public struct PartTimes: Equatable, Sendable {
        public let pressed: Date, released: Date
        public init(pressed: Date, released: Date) { self.pressed = pressed; self.released = released }
    }

    public init(anchor: String?, marks: Bool = false) { self.anchor = anchor; self.marks = marks }

    /// Appends a segment's text, its own whitespace (newlines included) collapsed to single spaces,
    /// with its times when it is the desk's. One with nothing left is not kept. Returns whether it was.
    @discardableResult
    public mutating func append(_ text: String, times: PartTimes? = nil) -> Bool {
        let segment = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !segment.isEmpty else { return false }
        segments.append(segment)
        self.times.append(times)
        return true
    }

    public var isEmpty: Bool { segments.isEmpty }

    /// Whether a part about to join this draft finds its anchor tab closed (`gone`, asked only when it
    /// matters: draftAnchorGone on one `zmx list`), so the draft is dropped. A draft with no part yet
    /// (the part opening it, just anchored) or no anchor is never asked.
    public func anchorClosed(_ gone: (String) -> Bool) -> Bool {
        guard !isEmpty, let anchor else { return false }
        return gone(anchor)
    }

    /// The prompt: the segments in order, one line break between each two (decision 9), and with
    /// `marks` the next part's marker after it ("one\n[next part, short pause] two").
    public var text: String { joined("\n") }

    /// The prompt as one line, the segments joined by a space, for a Mac chat tab (decision 29): the
    /// chat program sends each line it reads, and a bracketed paste's codes would reach it as text.
    public var line: String { joined(" ") }

    /// The marker goes between two desk parts, graded by the gap from the earlier one's release to
    /// the later one's press (partMarker). Beside a phone part, which came plain (D6), the break alone.
    private func joined(_ separator: String) -> String {
        var out = ""
        for (i, segment) in segments.enumerated() {
            if i > 0 {
                out += separator
                if marks, let before = times[i - 1], let this = times[i] {
                    out += partMarker(gapSeconds: this.pressed.timeIntervalSince(before.released)) + " "
                }
            }
            out += segment
        }
        return out
    }
}

/// Where a draft's anchor tab is when its send is refused (decision 27, Curtis, 2026-11-17, 18:35):
/// in front, so the refusal is said as A's is; behind, so the listener brings it to the front first,
/// as L's jump to a request does, and B, X and the next tap act on it; closed, its zmx session gone
/// (draftAnchorGone), so the draft is dropped; or unfound, in no worktree with its session still
/// running (a Supacode read that failed, or an archived worktree), so the draft is kept.
public enum DraftAnchorPlace: Equatable, Sendable {
    case inFront
    case behind(NavTarget)
    case closed
    case unfound
}

/// The anchor's place in `layout`, matched by its zmx session, so a tab ID's case doesn't matter.
/// `gone` is draftAnchorGone's answer, which wins: nothing can be typed into a session that's gone.
public func draftAnchorPlace(_ layout: Layout, anchor: String, gone: Bool) -> DraftAnchorPlace {
    if gone { return .closed }
    if let front = layout.frontTab, zmxSession(tab: front) == anchor { return .inFront }
    guard let holder = layout.worktrees.first(where: { $0.tabs.contains { zmxSession(tab: $0) == anchor } }),
          let tab = holder.tabs.first(where: { zmxSession(tab: $0) == anchor }) else { return .unfound }
    return .behind(NavTarget(worktree: holder.id, tab: tab, focusTab: holder.id == layout.focusedWorktree))
}

/// Whether a draft's anchor tab has been closed (Curtis, 2026-11-29): its zmx session is missing from
/// `zmx list`'s output (`list`, its exit `status`), as it is once its Supacode tab closes, by an L
/// hold, Start's "close tab" or the mouse. Only a good list is evidence: a non-zero exit, or one that
/// names no session (zmx failed, or "no sessions found"), says nothing, and a line naming the anchor in
/// any state (no `pid=`, an `err=`, `status=cleaning up`) counts it present, so only a session truly
/// missing drops a draft. A draft whose anchor is gone is dropped, never sent to another tab: its
/// parts may be half a message meant for the closed tab's session.
public func draftAnchorGone(anchor: String, list: String, status: Int32) -> Bool {
    guard status == 0 else { return false }
    var names: Set<String> = []
    for line in list.split(whereSeparator: \.isNewline) {
        for field in line.split(whereSeparator: { $0 == " " || $0 == "\t" }) where field.hasPrefix("name=") {
            names.insert(String(field.dropFirst(5)))
        }
    }
    return !names.isEmpty && !names.contains(anchor)
}

/// A refusal said once the anchor has been brought to the front: its name first, as a landing says
/// it, so the line is heard as that tab's ("Voice actions. Answer the request first.").
public func draftRefusedSpeech(name: String, refusal: String) -> String { "\(name). \(refusal)" }

/// What a draft's refused va-send says, and from where (decision 27). Exit 3 is a request that came
/// after the listener's own check: said from the anchor (`.fromAnchor`, refuseFromAnchor), brought
/// to the front first when it is behind, so B and X answer it. Any other refusal is said as A's
/// is (refusalSpeech); a send that went through says nothing.
public enum DraftSendRefusal: Equatable, Sendable {
    case none
    case fromAnchor
    case say(String)
}

public func draftSendRefusal(sendExit: Int32) -> DraftSendRefusal {
    if sendExit == 3 { return .fromAnchor }
    return refusalSpeech(sendExit: sendExit).map(DraftSendRefusal.say) ?? .none
}

/// The line owed after a draft is dropped for its closed tab (Curtis's coordinator, 2026-11-29): from
/// the drop until "The draft's tab is closed. Draft dropped." (draftTabClosedSpeech) has been heard to
/// its end, every A press is swallowed, so the rest of a message spoken across the close, a send tap
/// or a double tap never goes, unheard, to the tab in front. A swallowed press starts no take, counts
/// as no tap or double tap, opens no draft and stops no speech (so it can't kill the line); at its end,
/// whatever it came to (a release, a tap, a failed take, an X or lock drop), the line is said again
/// unless one still plays. A press already down at the drop (a part recording, a tap not yet
/// released) is swallowed too. The line is paid only by a va-speak that exits on its own (exit 0); one
/// a press stopped or that failed leaves it owed. A line whose end never comes (a va-speak that hangs)
/// stops counting `closedTabLineCap` after it started, and the debt lapses then too. Main-queue state;
/// times are seconds on one clock (the listener's: Date's reference date).
public struct ClosedTabWindow: Sendable {
    private var owedSince: Double?
    private var playing = 0
    private var startedAt: Double?
    /// The A press down now is swallowed.
    public private(set) var swallowing = false

    public init() {}

    /// A draft was dropped for its closed tab at `time`; `aDown`: an A press is down now, swallowed
    /// with the rest. Returns whether to say the line now: not while one still plays, which would
    /// overlap it.
    public mutating func dropped(at time: Double, aDown: Bool) -> Bool {
        owedSince = time
        if aDown { swallowing = true }
        return !isPlaying(at: time)
    }

    /// The line's va-speak starts at `time`. One started a cap ago or more that never reported its end
    /// no longer counts as playing, so a hung va-speak can't hold every later window open.
    public mutating func lineStarted(at time: Double) {
        if let startedAt, time - startedAt >= closedTabLineCap { playing = 0 }
        playing += 1
        startedAt = time
        owedSince = time
    }

    /// A line's va-speak has exited: `heard` when it played to its end (exit 0), which pays the line;
    /// stopped by a press or failed, it stays owed.
    public mutating func lineEnded(heard: Bool) {
        playing = max(0, playing - 1)
        if heard { owedSince = nil }
    }

    /// Whether a line plays at `time`, under the cap since the newest began.
    public func isPlaying(at time: Double) -> Bool {
        guard playing > 0, let startedAt else { return false }
        return time - startedAt < closedTabLineCap
    }

    /// Whether the line is owed at `time`: not yet heard to its end, under the cap since it was last
    /// said (or the drop).
    public func isOwed(at time: Double) -> Bool {
        guard let owedSince else { return false }
        return time - owedSince < closedTabLineCap
    }

    /// An A press at `time`: whether it is swallowed (the line is owed).
    public mutating func aPressed(at time: Double) -> Bool {
        swallowing = isOwed(at: time)
        return swallowing
    }

    /// The end of the A press down now, at `time`, whatever it came to: nil when it wasn't swallowed;
    /// otherwise whether to say the line again (none playing now). Asked once per press.
    public mutating func pressEnded(at time: Double) -> Bool? {
        guard swallowing else { return nil }
        swallowing = false
        return !isPlaying(at: time)
    }
}

/// The backstop on ClosedTabWindow. A line on the Shokz's call link starts after VA_LEAD_CALL_MS
/// (1250 ms) of lead, plus va-speak's start and the voice's first byte (an uncached line's first time),
/// and takes about 2 s to say: about 3.5 to 4.5 s in all, so 6 s leaves a margin. It bounds only a
/// va-speak that never exits (Mac mode's POST waits on the phone).
public let closedTabLineCap = 6.0

/// A draft whose anchor tab has been closed, at its send or its next part (draftAnchorGone): it is
/// dropped, every part with it, so the next A hold opens a new draft on the tab in front, once the
/// line has played (ClosedTabWindow).
public let draftTabClosedSpeech = "The draft's tab is closed. Draft dropped."

/// A refused send whose anchor is in no worktree while its session still runs: the draft is kept.
public let draftTabUnfoundSpeech = "Couldn't find the draft's tab."
