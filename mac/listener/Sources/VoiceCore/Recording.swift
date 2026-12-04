import Foundation

// The take's recorder runs in its own process, va-record, one per take, so a CoreAudio crash (an
// uncaught installTap exception, a SIGSEGV on the audio IO thread during the engine's stop, both
// seen 2026-11-12) loses only that take. va-record prints one JSON line per event on stdout; these
// are its lines and what the listener makes of them and of how the child ended.

/// How long the listener waits for va-record's `started` line, and for it to exit once told to
/// stop, before killing it with SIGKILL and failing the take.
public let recorderStartTimeout = 3.0
public let recorderStopTimeout = 2.0

/// What va-record recorded, from its `result` line. Its times are milliseconds from the recording's
/// start: in va-record, just before it installs its tap and starts the engine (`engineMS` before its
/// `started` line). Each buffer is timed when it reaches the tap, up to one buffer after its first sample.
public struct RecordingResult: Equatable, Sendable {
    public var mic: String, transport: String
    /// The first steady sound (micIsLive), if there was any.
    public var liveMS: Int?
    /// The first buffer that isn't all exact zeros (digital silence), if there was one: a Bluetooth
    /// headset sends exact zeros until its call link is up.
    public var firstAudioMS: Int?
    /// How much audio, in milliseconds, came as exact zeros before the first sample that isn't zero
    /// (all of it, when there was none).
    public var zerosMS: Int?
    /// The take's average level (RMS), from 0 to 1.
    public var level: Float
    /// 16 kHz samples written to the WAV.
    public var samples: Int
    public init(mic: String, transport: String, liveMS: Int?, firstAudioMS: Int? = nil, zerosMS: Int? = nil,
                level: Float, samples: Int) {
        self.mic = mic; self.transport = transport; self.liveMS = liveMS
        self.firstAudioMS = firstAudioMS; self.zerosMS = zerosMS
        self.level = level; self.samples = samples
    }
}

/// One line of va-record's output.
public enum RecorderLine: Equatable, Sendable {
    /// The engine is running: the tick comes at most tickDelayMS after it (tickDue). `setupMS` is va-record's own time from its
    /// first line of code to the engine's start; `loadMS` from the process's creation (the kernel's
    /// start time) to that first line, its launch and runtime load; `engineMS` the part of `setupMS`
    /// from the recording's start (installing the tap) to the engine's start.
    case started(mic: String, transport: String, setupMS: Int, loadMS: Int? = nil, engineMS: Int? = nil)
    /// The input's first buffer that isn't all exact zeros reached the tap, `firstAudioMS` after the
    /// recording's start: a Bluetooth headset's call link is up. Printed once, after `started`, and
    /// only when such a buffer comes. The tick can be timed from it (tickDue).
    case audio(firstAudioMS: Int)
    case result(RecordingResult)
    /// It couldn't record, and exits non-zero. Printed before `started`.
    case failed(reason: String)
    /// With `--stream`: one tap buffer's samples as 16 kHz mono 16-bit little-endian PCM, in base64,
    /// from the first buffer with a sample that isn't an exact zero, for the Scribe session.
    case pcm(audioBase64: String)
}

private struct Wire: Codable {
    var event: String
    var mic: String?, transport: String?
    var setup_ms: Int?, load_ms: Int?, engine_ms: Int?
    var live_ms: Int?, first_audio_ms: Int?, zeros_ms: Int?, samples: Int?
    var level: Float?
    var reason: String?
    var audio_base_64: String?
}

/// The line va-record prints for `line`: one JSON object, with no newline.
public func recorderLineText(_ line: RecorderLine) -> String {
    let wire: Wire
    switch line {
    case let .started(mic, transport, setupMS, loadMS, engineMS):
        wire = Wire(event: "started", mic: mic, transport: transport, setup_ms: setupMS, load_ms: loadMS, engine_ms: engineMS)
    case let .audio(firstAudioMS):
        wire = Wire(event: "audio", first_audio_ms: firstAudioMS)
    case let .result(r):
        wire = Wire(event: "result", mic: r.mic, transport: r.transport, live_ms: r.liveMS,
                    first_audio_ms: r.firstAudioMS, zeros_ms: r.zerosMS, samples: r.samples, level: r.level)
    case let .failed(reason):
        wire = Wire(event: "failed", reason: reason)
    case let .pcm(audio):
        wire = Wire(event: "pcm", audio_base_64: audio)
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return String(decoding: (try? encoder.encode(wire)) ?? Data(), as: UTF8.self)
}

/// One line of va-record's output, or nil for anything else (CoreAudio's own messages go to stderr,
/// but nothing else on stdout should be taken for an event).
public func parseRecorderLine(_ text: String) -> RecorderLine? {
    guard let wire = try? JSONDecoder().decode(Wire.self, from: Data(text.utf8)) else { return nil }
    switch wire.event {
    case "started":
        return .started(mic: wire.mic ?? "?", transport: wire.transport ?? "?", setupMS: wire.setup_ms ?? 0,
                        loadMS: wire.load_ms, engineMS: wire.engine_ms)
    case "audio":
        guard let first = wire.first_audio_ms else { return nil }
        return .audio(firstAudioMS: first)
    case "result":
        guard let level = wire.level, let samples = wire.samples else { return nil }
        return .result(RecordingResult(mic: wire.mic ?? "?", transport: wire.transport ?? "?",
                                       liveMS: wire.live_ms, firstAudioMS: wire.first_audio_ms,
                                       zerosMS: wire.zeros_ms, level: level, samples: samples))
    case "failed":
        return .failed(reason: wire.reason ?? "unknown")
    case "pcm":
        guard let audio = wire.audio_base_64 else { return nil }
        return .pcm(audioBase64: audio)
    default:
        return nil
    }
}

/// What one va-record run has printed so far, read line by line.
public struct RecorderReport: Equatable, Sendable {
    public private(set) var startedLine: StartedLine?
    /// The `audio` line's `first_audio_ms`, from the recording's start.
    public private(set) var audioMS: Int?
    public private(set) var result: RecordingResult?
    public private(set) var failure: String?
    public struct StartedLine: Equatable, Sendable {
        public var mic: String, transport: String, setupMS: Int
        public var loadMS: Int? = nil, engineMS: Int? = nil
    }
    public init() {}

    /// Reads one line; returns the event it held, if any. A `pcm` line is passed through, not kept.
    @discardableResult
    public mutating func read(_ text: String) -> RecorderLine? {
        guard let line = parseRecorderLine(text) else { return nil }
        switch line {
        case let .started(mic, transport, setupMS, loadMS, engineMS):
            startedLine = StartedLine(mic: mic, transport: transport, setupMS: setupMS, loadMS: loadMS, engineMS: engineMS)
        case let .audio(first): audioMS = first
        case let .result(r): result = r
        case let .failed(reason): failure = reason
        case .pcm: break
        }
        return line
    }
}

/// How a va-record run ended: its exit status, the signal that killed it, or the listener giving up
/// on it (and killing it) after recorderStartTimeout or recorderStopTimeout.
public enum RecorderEnd: Equatable, Sendable {
    case exited(Int32), signaled(Int32), timedOut
}

/// Darwin's names for the signals a crash or a kill ends va-record with.
public func signalName(_ signal: Int32) -> String {
    let names: [Int32: String] = [4: "SIGILL", 5: "SIGTRAP", 6: "SIGABRT", 9: "SIGKILL", 10: "SIGBUS",
                                  11: "SIGSEGV", 13: "SIGPIPE", 15: "SIGTERM"]
    return names[signal] ?? "signal \(signal)"
}

/// Why the take failed, for its "recording failed" log line, or nil when it didn't. Starting
/// (`stopping` false): va-record must have printed `started` and still be running (`end` nil).
/// Stopping: it must have exited 0 with a `result` line. A `failed` line's reason is used when there
/// is one; otherwise the exit status, the signal, or the timeout.
public func recorderFailure(_ report: RecorderReport, end: RecorderEnd?, stopping: Bool) -> String? {
    if !stopping, end == nil, report.startedLine != nil { return nil }
    if stopping, end == .exited(0), report.result != nil { return nil }
    if let failure = report.failure { return failure }
    switch end {
    case nil:
        return stopping ? "va-record didn't stop" : "va-record closed its output without starting"
    case .timedOut:
        return stopping ? "va-record didn't stop in \(Int(recorderStopTimeout)) s"
                        : "va-record didn't start in \(Int(recorderStartTimeout)) s"
    case .exited(0):
        return stopping ? "va-record exited without a result" : "va-record exited before starting"
    case let .exited(status):
        return "va-record exited \(status)"
    case let .signaled(signal):
        return "va-record killed by \(signalName(signal))"
    }
}

/// Why a take va-record had started is lost before the listener asked it to stop, or nil while it
/// still records (or once the stop was asked, which reports its own failure): it exited, died by a
/// signal, or closed its output mid-take. The listener then says "Can't record." at once and the take
/// is over, rather than recording nothing until the release (a SIGSEGV 3 s into an A hold, 2026-11-12
/// 11:04, was only said 34 s later). An exit 0 mid-take is a failure too: the take was cut short.
public func midTakeFailure(_ report: RecorderReport, end: RecorderEnd?, outputEnded: Bool, stopAsked: Bool) -> String? {
    guard !stopAsked, report.startedLine != nil else { return nil }
    if let end { return recorderFailure(report, end: end, stopping: true) ?? "va-record exited mid-take" }
    return outputEnded ? "va-record closed its output mid-take" : nil
}

/// What a press whose take failed (va-record didn't start, was lost mid-take, or failed at the stop)
/// comes to: `failed_as` in its listener.log line. A or Y's double tap must always work and never say
/// "Can't record." (Curtis, 2026-11-15): a double tap's first press can leave a Bluetooth headset on
/// its call link, and the second, about 0.1 s later, opens the mic mid-switch, so va-record fails to
/// start (a FormatMismatch, or the engine's -10868; 7 of the log's 8 failures by then, about 1 double
/// tap in 10).
public enum FailedTake: Equatable, Sendable {
    /// Still held, short of minimumHold: nothing yet. Decide again in this many seconds, or at the release.
    case wait(Double)
    /// Released short of minimumHold: an ignored short hold, as a take that recorded, so A or Y's can be
    /// its double tap (TakeTapRun). Nothing is said.
    case tap
    /// Long enough to count: "Can't record.", and nothing is sent.
    case take
}

/// The decision for `button`'s failed take, `held` seconds after its start (va-record's `started`
/// line, or for one that never started, its failure), as the listener measures a take that counts
/// (holdCounts), and `released` once the button's press has ended it (A or Y's release, Start's
/// second tap). Start's release doesn't end its take, so it has nothing to wait for: it is a take at
/// once, as before.
public func failedTake(_ button: Button, held: Double, released: Bool) -> FailedTake {
    if holdCounts(button, seconds: held) { return .take }
    if released { return .tap }
    return takeDoubleTap(button) == nil ? .take : .wait(minimumHold(button) - held)
}

/// The exact zeros (digital silence) at the start of a take, read buffer by buffer in va-record: a
/// Bluetooth headset sends them until its call link is up.
public struct LeadingZeros: Equatable, Sendable {
    /// Frames of exact zeros before the first sample that isn't zero (all frames read, until there is one).
    public private(set) var frames = 0
    public private(set) var found = false
    public init() {}

    /// Reads the next buffer's samples; true only for the first buffer with a sample that isn't zero.
    public mutating func read(_ samples: UnsafeBufferPointer<Float>) -> Bool {
        guard !found else { return false }
        guard let index = samples.firstIndex(where: { $0 != 0 }) else {
            frames += samples.count
            return false
        }
        frames += index
        found = true
        return true
    }

    /// `frames` as milliseconds of audio at `sampleRate`.
    public func milliseconds(sampleRate: Double) -> Int {
        sampleRate > 0 ? Int((Double(frames) * 1000 / sampleRate).rounded()) : 0
    }
}

/// When one take's steps happened as the listener saw them, in seconds from the press (or Start's
/// first tap). Nil for a step the take didn't reach.
public struct TakeTimes: Equatable, Sendable {
    /// The listener launching va-record.
    public var launch: Double?
    /// Its `started` line reaching the listener.
    public var started: Double?
    /// The tick's tone being started (afplay or ffplay launched), and the silence ffplay plays first.
    public var tick: Double?, tickLeadMS: Int?
    /// The release (A, Y), Start's second tap or its max length.
    public var release: Double?
    /// The listener asking va-record to stop (SIGTERM), and having its exit status, or giving up.
    public var stopAsked: Double?, stopped: Double?
    /// Its `audio` line reaching the listener, and the rule that timed the tick (tickDue).
    public var audio: Double?, tickBy: TickBy?
    /// The listener finding va-record lost mid-take (midTakeFailure), before any release.
    public var lost: Double?
    public init(launch: Double? = nil, started: Double? = nil, tick: Double? = nil, tickLeadMS: Int? = nil,
                release: Double? = nil, stopAsked: Double? = nil, stopped: Double? = nil,
                audio: Double? = nil, tickBy: TickBy? = nil, lost: Double? = nil) {
        self.launch = launch; self.started = started; self.tick = tick; self.tickLeadMS = tickLeadMS
        self.release = release; self.stopAsked = stopAsked; self.stopped = stopped
        self.audio = audio; self.tickBy = tickBy; self.lost = lost
    }
}

/// Which rule timed a take's tick (`tick_by` in listener.log).
public enum TickBy: String, Equatable, Sendable {
    /// va-record's `audio` line, plus tickAudioMarginMS.
    case audio
    /// tickDelayMS after its `started` line: no `audio` line came before that.
    case delay
}

/// When a take's tick is due, in seconds from the press, and the rule that set it.
public struct TickDue: Equatable, Sendable {
    public var at: Double
    public var by: TickBy
    public init(at: Double, by: TickBy) { self.at = at; self.by = by }
}

/// How long after va-record's `audio` line the tick plays. That line means the input has sent its
/// first buffer that isn't all exact zeros: on the Shokz, the call link is up. It is the link, not
/// speech: in silence they send low noise once linked (a silent take, 2026-11-12 10:31, had its first
/// audio 650 ms after the press at -82 dB), and exact zeros only before. The tick plays out over the
/// same link, so a short margin lets its output side settle; 150 ms is a start, to tune from
/// `tick_at_ms` against `first_audio_ms` and whether every tick is heard whole.
public let tickAudioMarginMS = 150

/// When the take's tick is due, from when va-record's `started` and `audio` lines reached the
/// listener (seconds from the press): `audio` plus `marginMS`, or `started` plus `delayMS`
/// (tickDelayMS, the time it always waited before), whichever is first, so an input that never sends
/// anything but exact zeros (a link that never comes up, a gated studio mic in silence) still gets
/// its tick as before, and none waits longer than before. A tie goes to the delay. Nil before
/// `started`: no tick until va-record has started.
public func tickDue(started: Double?, audio: Double?, delayMS: Int, marginMS: Int = tickAudioMarginMS) -> TickDue? {
    guard let started else { return nil }
    let byDelay = started + Double(delayMS) / 1000
    if let audio, audio + Double(marginMS) / 1000 < byDelay {
        return TickDue(at: audio + Double(marginMS) / 1000, by: .audio)
    }
    return TickDue(at: byDelay, by: .delay)
}

/// The take's timing fields for its listener.log line, in milliseconds. From the press: `launch_ms`,
/// `started_ms`, `tick_at_ms`, `release_ms`, `lost_at_ms`, `live_at_ms`, `first_audio_ms`. Durations: `recorder_ms`
/// (launch to `started`), `load_ms`, `setup_ms` and `engine_ms` (va-record's own, from its `started`
/// line), `stop_ms` (asked to stop to its exit). `tick_ms` is the tick's configured delay after
/// `started`, `tick_lead_ms` ffplay's silence before it (only when there was some). `live_ms` and
/// `zeros_ms` are va-record's (from the recording's start, and audio length). va-record's times are
/// put on the press's clock through its `started` line: the recording's start is `engine_ms` before it.
public func takeTimingFields(_ times: TakeTimes, startedLine: RecorderReport.StartedLine?,
                             result: RecordingResult?, tickDelayMS: Int?) -> [String: Int] {
    func ms(_ seconds: Double) -> Int { Int((seconds * 1000).rounded()) }
    var fields: [String: Int] = [:]
    if let launch = times.launch { fields["launch_ms"] = ms(launch) }
    if let started = times.started {
        fields["started_ms"] = ms(started)
        if let launch = times.launch { fields["recorder_ms"] = ms(started - launch) }
    }
    if let line = startedLine {
        fields["setup_ms"] = line.setupMS
        fields["load_ms"] = line.loadMS
        fields["engine_ms"] = line.engineMS
    }
    fields["tick_ms"] = tickDelayMS
    if let tick = times.tick {
        fields["tick_at_ms"] = ms(tick)
        if let lead = times.tickLeadMS, lead > 0 { fields["tick_lead_ms"] = lead }
    }
    if let release = times.release { fields["release_ms"] = ms(release) }
    if let lost = times.lost { fields["lost_at_ms"] = ms(lost) }
    if let asked = times.stopAsked, let stopped = times.stopped { fields["stop_ms"] = ms(stopped - asked) }
    if let result {
        fields["live_ms"] = result.liveMS
        fields["zeros_ms"] = result.zerosMS
        if let started = times.started, let engine = startedLine?.engineMS {
            let recordingStart = ms(started) - engine
            if let live = result.liveMS { fields["live_at_ms"] = recordingStart + live }
            if let first = result.firstAudioMS { fields["first_audio_ms"] = recordingStart + first }
        }
    }
    return fields
}

// After every take, the listener watches the default output for a Bluetooth headset's return from its
// call link (16 kHz or lower, which recording puts it on) to its music link, and logs how long it took
// from va-record's exit: groundwork for holding a summary until the music link is back.

/// How often the output's route is read after a take, and for how long at most.
public let musicBackPollInterval = 0.05
public let musicBackTimeoutMS = 15_000

/// How the watch after a take ended.
public enum MusicBack: Equatable, Sendable {
    /// The output at va-record's exit wasn't a Bluetooth headset (`outputRoute` "other"): no poll.
    case notBluetooth
    /// The route was "bluetooth", the music link, this long after the exit (0 when it already was).
    case back(afterMS: Int)
    /// Still not on the music link after musicBackTimeoutMS; `still` is the last route read.
    case timedOut(still: String)
    /// A new take started this long after the exit, before the music link was back.
    case cutShort(afterMS: Int, still: String)
}

/// The watch's next step after reading the route `route`, `elapsedMS` after va-record's exit, where
/// the first read (at the exit) was `routeAtEnd`: how it ended, or nil to read again in
/// musicBackPollInterval.
public func musicBackStep(routeAtEnd: String, route: String, elapsedMS: Int) -> MusicBack? {
    if routeAtEnd == "other" { return .notBluetooth }
    if route == "bluetooth" { return .back(afterMS: elapsedMS) }
    if elapsedMS >= musicBackTimeoutMS { return .timedOut(still: route) }
    return nil
}

/// The watch's listener.log fields: `event` "output after take", `route_at_end`, and unless the output
/// wasn't Bluetooth, `music_back_ms` (null when it didn't come back), with `still` and, for a watch a
/// new take ended, `cut_short_ms`. A null is NSNull, for JSONSerialization.
public func musicBackFields(routeAtEnd: String, _ outcome: MusicBack) -> [String: Any] {
    var fields: [String: Any] = ["event": "output after take", "route_at_end": routeAtEnd]
    switch outcome {
    case .notBluetooth:
        break
    case let .back(afterMS):
        fields["music_back_ms"] = afterMS
    case let .timedOut(still):
        fields["music_back_ms"] = NSNull()
        fields["still"] = still
    case let .cutShort(afterMS, still):
        fields["music_back_ms"] = NSNull()
        fields["still"] = still
        fields["cut_short_ms"] = afterMS
    }
    return fields
}
