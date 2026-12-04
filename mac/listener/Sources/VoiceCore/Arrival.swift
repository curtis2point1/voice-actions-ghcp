import Foundation

// Arriving at a tab by a click or the keyboard (AO-13, Curtis, 2026-11-17): a D-pad or L landing says
// a tab's waiting summary, but a tab reached any other way was only recorded by the tab poll, so a
// background tab's summary that got only the waiting tone stayed unheard. The listener's once-a-second
// look at the tab in front (startTabPoll) feeds `ArrivalWatch`; once a tab the listener didn't bring
// to the front has stayed there `arrivalDwellSeconds`, `arrivalAction` decides what it says.

/// How long a tab reached by a click or the keyboard stays in front before its waiting summary plays,
/// so flicking through tabs plays nothing. The poll runs every `recentTabsPollInterval` (1 s), so a
/// tab is acted on at the second tick that sees it: 1 to 2 s after the click. Just under the poll's
/// interval, for the timer's jitter.
public let arrivalDwellSeconds = 0.9

/// How long after the listener moved the focus itself (the D-pad, L, a close, Y's new tab, Start's
/// "open <repo>") a new tab in front counts as that move's, not a click's: the poll's lag (up to 1 s)
/// and a slow focus command, with room.
public let listenerMoveWindow = 2.5

/// The listener's own last move of the focus: when it was, in epoch seconds, and the tab it brought to
/// the front when it knows it (nil for Y's new tab and "open <repo>", whose tab Supacode picks).
public struct ListenerMove: Equatable, Sendable {
    public let at: Double
    public let tab: String?
    public init(at: Double, tab: String?) { self.at = at; self.tab = tab }

    /// Whether `tab`, first seen in front at `now`, is this move's.
    public func brought(_ tab: String, now: Double) -> Bool {
        guard now - at < listenerMoveWindow else { return false }
        return self.tab.map { zmxSession(tab: $0) == zmxSession(tab: tab) } ?? true
    }
}

/// The tab poll's view of arrivals: the tab in front, since when, and whether it is still to be acted
/// on (it came by a click or the keyboard, and hasn't been yet). Kept on the listener's `navigation`
/// queue, with TabHistory. `played` holds the waiting summaries an arrival has played (`<session>/<file
/// name>`), so each plays this way at most once; the D-pad, L and B still play them.
public struct ArrivalWatch: Equatable, Sendable {
    public private(set) var front: String?
    public private(set) var since = 0.0
    public private(set) var pending = false
    public private(set) var played: Set<String> = []

    public init() {}

    /// One tick of the poll: `tab` is Supacode's tab in front at `now`; `listenerMoved` says the
    /// listener brought it there (a D-pad walk still on it, or `ListenerMove.brought`). Returns the zmx
    /// session to act on, once, when a tab reached any other way has stayed in front
    /// `arrivalDwellSeconds`. The first tab seen (the listener's start) is never acted on.
    public mutating func observe(tab: String, now: Double, listenerMoved: Bool) -> String? {
        let session = zmxSession(tab: tab)
        guard session == front else {
            pending = front != nil && !listenerMoved
            front = session
            since = now
            return nil
        }
        guard pending, now - since >= arrivalDwellSeconds else { return nil }
        pending = false
        return session
    }

    public mutating func markPlayed(_ key: String) { played.insert(key) }
}

/// What an arrival by a click or the keyboard does, for the log: nothing (with why), the tab's waiting
/// request said as landing says it, or its newest waiting summary played (its file name).
public enum ArrivalAction: Equatable, Sendable {
    case nothing(String)
    case request
    case play(String)
}

/// Decides an arrival at `session`, whose run/waiting/ folder holds `waiting` (file names). Only a
/// voice tab (`voiceTab`: its voice mark, run/voice/<session>, or the voice switch, run/voice-on, as
/// the speech queue's `wanted` has it) with a waiting summary does anything: a click never speaks
/// with voice off, though `va-voice off` keeps the waiting files for the D-pad and L. Never during a
/// take (`recording`) or other speech (`speaking`: a va-speak running, a pause, the speech queue's
/// lock held, or a press's hold, run/hold, before its own speech); those play nothing, and a later
/// arrival can play the summary. With a permission request waiting in the tab, the request is said
/// instead, as landing says it, and the summary keeps waiting. A summary an arrival has played
/// (`played`) doesn't play this way again. In desk chat mode (`chatMode`) an arrival plays nothing,
/// so the tab's summary still waits (specs/desk-chat-mode.md, decision 9).
public func arrivalAction(session: String, waiting: [String], voiceTab: Bool, request: Bool, recording: Bool,
                          speaking: Bool, played: Set<String>, chatMode: Bool = false) -> ArrivalAction {
    guard let newest = waitingFiles(waiting).last else { return .nothing("nothing waiting") }
    if chatMode { return .nothing("chat mode") }
    if !voiceTab { return .nothing("voice off") }
    if recording { return .nothing("take") }
    if speaking { return .nothing("speech") }
    if request { return .request }
    if played.contains(arrivalKey(session: session, file: newest)) { return .nothing("played") }
    return .play(newest)
}

/// A waiting summary's key in `ArrivalWatch.played`.
public func arrivalKey(session: String, file: String) -> String { "\(session)/\(file)" }
