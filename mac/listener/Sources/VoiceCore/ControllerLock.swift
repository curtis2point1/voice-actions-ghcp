import Foundation

// The desk's controller lock and speaker guard (specs/controller-lock.md). The phone keeps the same
// rules in its own Kotlin (`core/ControllerLock.kt`); the two products share no code, so the
// spec's D-numbers are the shared reference, and a rule changed here is changed there too.
//
// The model (D5): two pieces of state, the lock (off, manual or automatic) and the guard (on from a
// headset drop until a headset connects or the gesture's unlock). The guard is only ever on while
// locked. A drop turns the guard on and, when unlocked, the lock on as automatic; a headset connect
// turns the guard off and lifts an automatic lock (a manual one stays, D4); the gesture's unlock
// turns both off, and with no headset that unlock is how Curtis chooses the speakers: speech plays
// there until a headset connects, and the next drop guards again. While the guard is on nothing is
// said on the Mac's own output (`run/speaker-guard`, which the speech scripts read); the lock alone,
// with the headset on, silences nothing.
//
// The lock covers the desk's own Zero 2 only (D13): the phone's presses that reach the listener
// through the bridge are under the phone's lock. A controller reconnect lifts nothing (D8): a stray
// press of Start powers the controller on, so a connect says nothing about Curtis's intent.

/// The lock: off, set by Curtis's gesture (manual), or set by a headset drop (automatic, D3).
public enum LockKind: String, Equatable, Sendable {
    case off, manual, automatic
}

/// How long Select and Start are held together before the lock toggles (D2): clear of the
/// firmware's Select held 3 s (pairing) and Start held 8 s (off).
public let lockChordHold = 1.0

/// The locked tone at most once in this many seconds (D9), so a run of presses on the desk doesn't
/// keep sounding.
public let lockedCueInterval = 2.0

/// A headset on the Mac (D6): a default output whose route (outputRoute) is `bluetooth` or `call`.
/// Anything else, the built-in speakers, a display's, the headphone jack, counts as the speaker, so
/// wired headphones are guarded as a speaker would be (decide in use).
public func isHeadsetRoute(_ route: String) -> Bool { route == "bluetooth" || route == "call" }

/// What the listener does with one controller button change (ControllerLock.button).
public enum LockPress: Equatable, Sendable {
    /// Handled as before the lock: `pressed` or `released`.
    case pass
    /// Ignored while locked: no action, nothing counted. `cue`: play the locked tone (already limited
    /// to one per lockedCueInterval).
    case ignored(cue: Bool)
    /// Select and Start are both down: both buttons' tap runs are cancelled, with the press state of
    /// the first one down, and the toggle is due after lockChordHold (chordHeld with this `token`).
    case chordStarted(token: Int)
    /// Part of a chord, or the release of a press the lock never passed: nothing.
    case swallowed
    /// The chord's buttons are both up, released before lockChordHold: no toggle. Unlocked, the
    /// nothing tone, as any press that does nothing; locked, the locked tone when `cue`.
    case chordShort(locked: Bool, cue: Bool)
}

/// A change of the lock or the guard, for the listener to act on and log.
public enum LockChange: Equatable, Sendable {
    /// The lock came on, by the gesture (manual) or a headset drop (automatic): the press state is
    /// cleared (D2). `guardOn`: the guard is on now (always for an automatic lock).
    case locked(LockKind, guardOn: Bool)
    /// The gesture's unlock: lock and guard off. `guardEnded`: the guard was on, so its file goes and
    /// the speakers are chosen (D5).
    case unlocked(guardEnded: Bool)
    /// A headset drop while already locked by hand: the guard alone comes on, the lock stays manual (D4).
    case guardOn
    /// A headset connected: the guard went off (`guardEnded`), and an automatic lock was lifted (`lifted`).
    case headsetBack(lifted: Bool, guardEnded: Bool)
}

/// What the listener does at its start with a left-over `run/speaker-guard` (D10).
public enum GuardAtStart: Equatable, Sendable {
    /// No file left over: start unlocked, the lock in memory lost.
    case none
    /// A file left over with the output on the speakers: keep it and start locked (automatic), as if
    /// the drop had just come (a crash's restart by va-keep is no choice of the speakers).
    case keep
    /// A file left over with a headset as the output: remove it and start unlocked.
    case remove
}

public func guardAtStart(fileLeft: Bool, route: String) -> GuardAtStart {
    guard fileLeft else { return .none }
    return isHeadsetRoute(route) ? .remove : .keep
}

/// The lock, the guard, and the Select and Start chord that toggles the lock (D2). Fed every desk
/// button change with its time (`button`), the chord's timer (`chordHeld`), each default-output
/// change (`outputChanged`) and the controller's disconnect. Pure: the listener plays the cues,
/// writes the guard file and clears its own press state from what each call returns.
public struct ControllerLock: Sendable {
    public private(set) var lock: LockKind
    public private(set) var guardOn: Bool
    public var isLocked: Bool { lock != .off }

    /// The buttons physically down, and those whose down was passed to the listener, so only their
    /// releases are passed: a press held through a lock, or one ignored while locked, has a release
    /// that acts on nothing (D2).
    private var down: Set<Button> = []
    private var passed: Set<Button> = []
    /// The chord from the second of Select and Start going down until both are up: `fired` once it
    /// toggled, `broken` once either was released before it could.
    private var chord: (token: Int, fired: Bool, broken: Bool)?
    private var tokens = 0
    private var lastLockedCue: Double?

    public init(lock: LockKind = .off, guardOn: Bool = false) {
        self.lock = lock
        self.guardOn = guardOn
    }

    /// The listener's start (D10): a kept left-over guard starts locked (automatic) and guarded.
    public init(start: GuardAtStart) {
        self.init(lock: start == .keep ? .automatic : .off, guardOn: start == .keep)
    }

    /// One desk button going down or up at `time` (seconds). A repeat down of a button already down
    /// changes nothing (passed on only when its first down was).
    public mutating func button(_ button: Button, down isDown: Bool, at time: Double) -> LockPress {
        let chordButton = button == .select || button == .start
        if isDown {
            if down.contains(button) { return passed.contains(button) ? .pass : .swallowed }
            down.insert(button)
            if chordButton, chord != nil { return .swallowed }
            if chordButton, down.contains(.select), down.contains(.start) {
                tokens += 1
                chord = (tokens, false, false)
                passed.remove(.select)
                passed.remove(.start)
                return .chordStarted(token: tokens)
            }
            if isLocked { return .ignored(cue: lockedCue(at: time)) }
            passed.insert(button)
            return .pass
        }
        down.remove(button)
        if chordButton, var current = chord {
            if !current.fired { current.broken = true }
            chord = current
            guard !down.contains(.select), !down.contains(.start) else { return .swallowed }
            chord = nil
            if current.fired { return .swallowed }
            return .chordShort(locked: isLocked, cue: isLocked && lockedCue(at: time))
        }
        return passed.remove(button) != nil ? .pass : .swallowed
    }

    /// The chord's timer, lockChordHold after `chordStarted(token)`: with both still down, the lock
    /// toggles (the gesture's lock is manual; its unlock lifts either kind and ends the guard). Nil
    /// for a chord released or replaced since.
    public mutating func chordHeld(token: Int) -> LockChange? {
        guard var current = chord, current.token == token, !current.fired, !current.broken,
              down.contains(.select), down.contains(.start) else { return nil }
        current.fired = true
        chord = current
        if isLocked {
            let ended = guardOn
            lock = .off
            guardOn = false
            return .unlocked(guardEnded: ended)
        }
        lock = .manual
        passed.removeAll()
        return .locked(.manual, guardOn: guardOn)
    }

    /// A D-pad move at `time`: nil when unlocked (handled as before), else whether to play the locked
    /// tone, the move itself ignored.
    public mutating func dpad(at time: Double) -> Bool? {
        isLocked ? lockedCue(at: time) : nil
    }

    /// The default output's route changed from `old` to `new` (outputRoute's values). Only a change
    /// between a headset and anything else counts (D6): headset to speaker guards, and locks when
    /// unlocked; speaker to headset ends the guard and lifts an automatic lock. Nil for any other change.
    public mutating func outputChanged(from old: String, to new: String) -> LockChange? {
        let was = isHeadsetRoute(old), now = isHeadsetRoute(new)
        if was, !now {
            guardOn = true
            // A chord under way is spent, its release swallowed with no tone: its timer would otherwise
            // toggle the lock the drop just set back off and end the guard, choosing the speakers
            // nobody chose (D5), as every other timer is cancelled at a lock (D2). The phone's
            // `headsetDropped` does the same.
            spendChord()
            guard lock == .off else { return .guardOn }
            lock = .automatic
            passed.removeAll()
            return .locked(.automatic, guardOn: true)
        }
        if !was, now {
            let ended = guardOn
            let lifted = lock == .automatic
            guardOn = false
            if lifted {
                lock = .off
                spendChord()   // an unlock chord under way can't then lock by hand (the phone's `headsetConnected`)
            }
            guard ended || lifted else { return nil }
            return .headsetBack(lifted: lifted, guardEnded: ended)
        }
        return nil
    }

    /// The controller disconnected: no releases will come, so the chord and the presses are
    /// forgotten; the lock and the guard stay (D8).
    public mutating func controllerDisconnected() {
        down.removeAll()
        passed.removeAll()
        chord = nil
    }

    /// The chord under way, if any, toggles nothing and its buttons' ups are swallowed with no tone.
    private mutating func spendChord() {
        guard var current = chord else { return }
        current.fired = true
        chord = current
    }

    /// The locked tone, at most once per lockedCueInterval.
    private mutating func lockedCue(at time: Double) -> Bool {
        if let last = lastLockedCue, time - last < lockedCueInterval { return false }
        lastLockedCue = time
        return true
    }
}

/// The phone's Mac mode is exempt from the guard's pause at a drop (D6): taking the Shokz to the phone
/// is what moves the Mac's output off them. `run/remote/active` holds the bridge's pid (bridge's
/// `turnOn`), and counts only while that pid is a running bridge, a `node` whose command line names
/// `src/server.ts` (`bridge/bin/start`'s absolute path, or bridge/README's and `npm start`'s
/// `node src/server.ts` from the bridge's folder), since a crashed bridge or a reboot leaves the flag
/// until the bridge's next start while va-speak falls back to playing here. Even then only the phone's
/// items are left alone: speech playing on the Mac is still stopped (localSpeechAudioPattern).
public func remoteFlagPid(_ text: String) -> Int32? {
    Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0 > 1 ? $0 : nil }
}

public func isBridgeCommand(_ command: String?) -> Bool {
    guard let words = command?.split(whereSeparator: \.isWhitespace), words.count >= 2 else { return false }
    return words[0].hasSuffix("node") && words.dropFirst().contains { $0 == "src/server.ts" || $0.hasSuffix("/src/server.ts") }
}

/// The Mac's own speech audio, for the guard's stop in Mac mode (D6): va-speak's local players
/// (`ffplay … -window_title va-speak`), never its POSTs to the phone (`curl -A va-speak`). With
/// `say`, matched by name, every audio process a va-speak plays here.
public let localSpeechAudioPattern = "ffplay .*-window_title va-speak "

/// A va-speak's own process and its subshells (speechProcessPattern's first part).
public let speakerProcessPattern = "^/bin/zsh [^ ]*bin/va-speak "

/// The va-speak run each local audio process (`audio`: localSpeechAudioPattern's and `say`'s pids)
/// plays for: walking up `parents` from it, the topmost of an unbroken run of `speakers`
/// (speakerProcessPattern's pids), so a subshell's or an intro's player leads to the run's own main
/// process, whose TERM trap logs the stop and unmarks a request it marked (va-speak). An audio
/// process under no va-speak (a session's own `say`) gives none.
public func localSpeakerRoots(audio: [Int], speakers: Set<Int>, parents: [Int: Int]) -> Set<Int> {
    var roots = Set<Int>()
    for pid in audio {
        var current: Int? = pid, top: Int?, steps = 0
        while let p = current, steps < 64 {   // bounded, as speechPidsToStop's walk
            if speakers.contains(p) { top = p } else if top != nil { break }
            current = parents[p]
            steps += 1
        }
        if let top { roots.insert(top) }
    }
    return roots
}

/// The pids of `matching` that are `roots` or under one by `parents`: a va-speak run's whole tree
/// (its subshells, its download, its player, an intro's run), to stop it all and nothing else.
public func pidsUnder(_ roots: Set<Int>, matching: [Int], parents: [Int: Int]) -> [Int] {
    guard !roots.isEmpty else { return [] }
    return matching.filter { pid in
        var current: Int? = pid, steps = 0
        while let p = current, steps < 64 {
            if roots.contains(p) { return true }
            current = parents[p]
            steps += 1
        }
        return false
    }
}

/// Whether run/playing.json names a va-speak playing on the Mac: a local one names its audio `file`;
/// one in phone mode writes `file` empty, its player the POST (va-speak's `playing`).
public func playingHere(_ data: Data) -> Bool {
    guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
    return !((object["file"] as? String) ?? "").isEmpty
}
