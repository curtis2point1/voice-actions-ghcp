import Foundation
import VoiceCore

/// Records a take through `build/release/va-record`, a child process started for every take, so a
/// CoreAudio crash (an uncaught installTap exception, or a SIGSEGV on the audio IO thread during the
/// engine's stop, both seen 2026-11-12) loses only that take, with "Can't record.", and never the
/// listener. va-record builds a fresh audio engine each time, so it follows the default input and a
/// headset's format change. Its output lines and what a failure means are VoiceCore's (Recording.swift).
final class Recorder {
    struct Failed: Error, CustomStringConvertible { let description: String }

    private let lock = NSLock()
    private var process: Process?
    /// Kept open while recording: va-record also stops at the end of its stdin, so it ends if the
    /// listener does.
    private var input: Pipe?
    private var report = RecorderReport()
    private var end: RecorderEnd?
    /// Set when the listener gave up on va-record and killed it: the take failed as timed out.
    private var killed = false
    /// Signalled at va-record's `started` line and at the end of its output.
    private var startedOrEnded = DispatchSemaphore(value: 0)
    /// Signalled at the end of its output (it has exited, or is exiting).
    private var outputEnded = DispatchSemaphore(value: 0)
    private var exited = DispatchSemaphore(value: 0)
    /// Counts starts and stops, so a tick due after its recording has ended doesn't play.
    private var generation = 0
    /// Counts starts only, so a tick's lead is kept for its own take.
    private var take = 0
    /// The take's press (or Start's first tap), and when its steps happened (VoiceCore's TakeTimes).
    private var pressedAt = Date()
    private var times = TakeTimes()
    private var tickDelay: Int?
    /// The take's tick, set once va-record has started, and the time it is scheduled for (tickDue).
    private var tickAction: (@Sendable () -> Int)?
    private var scheduledTick: TickDue?
    /// Told once, off the main thread, when va-record is lost mid-take (VoiceCore's midTakeFailure).
    /// Set once va-record has started; cleared when it has told, and by stop().
    private var lostAction: ((String) -> Void)?
    /// Set by stop(), before it signals va-record: an exit from then on is the stop's to report.
    private var stopAsked = false
    /// va-record's output has ended.
    private var outputDone = false
    private var exitDate: Date?
    /// For the take's log line: `mic` and `transport` once va-record has started, and the timing
    /// fields of VoiceCore's takeTimingFields, for the steps the take reached.
    var timing: [String: Any] {
        lock.withLock {
            var fields: [String: Any] = takeTimingFields(times, startedLine: report.startedLine,
                                                         result: report.result, tickDelayMS: tickDelay)
            if let started = report.startedLine { fields["mic"] = started.mic; fields["transport"] = started.transport }
            if let by = times.tickBy { fields["tick_by"] = by.rawValue }
            return fields
        }
    }
    /// When the last va-record exited, if the listener saw it: the music link's watch counts from here.
    var exitedAt: Date? { lock.withLock { exitDate } }

    private func since(_ date: Date) -> Double { date.timeIntervalSince(pressedAt) }

    /// Starts recording, for a take whose press (or Start's first tap) was at `pressedAt`. `afterLaunch`
    /// runs once va-record is launched (or failed to launch), while its engine starts. `onTick` runs
    /// once, off the main thread, when VoiceCore's tickDue says: `tickAudioMarginMS` after va-record's
    /// `audio` line, or `tickDelayMS` after its `started` line, whichever is first; it returns the
    /// silence its tone plays first (toneLeadMS). `onLost` runs at most once, off the main thread, with
    /// the reason, when va-record exits, dies or closes its output after it started and before stop()
    /// (the take is lost: no tick after it, and stop() then throws). Throws `Failed` when va-record
    /// can't start, exits, or doesn't start in time. With an engine that streams, va-record runs with
    /// `--stream` and `onAudio` gets each `pcm` line's audio on the reader thread, outside the lock: it
    /// must only hand it on, never wait (the Scribe session queues it).
    func start(to url: URL, pressedAt: Date, engine: STTEngine = .whisper, afterLaunch: () -> Void = {},
               onLost: @escaping (String) -> Void = { _ in },
               onAudio: ((String) -> Void)? = nil,
               onTick: @escaping @Sendable () -> Int) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "\(mac)/build/release/va-record")
        process.arguments = recorderArguments(wav: url.path, engine: engine)
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        let startedOrEnded = DispatchSemaphore(value: 0), outputEnded = DispatchSemaphore(value: 0)
        let exited = DispatchSemaphore(value: 0)
        lock.withLock {
            generation += 1
            take += 1
            report = RecorderReport()
            end = nil
            killed = false
            self.pressedAt = pressedAt
            times = TakeTimes()
            tickDelay = nil
            tickAction = nil
            scheduledTick = nil
            lostAction = nil
            stopAsked = false
            outputDone = false
            exitDate = nil
            self.process = process
            self.input = input
            self.startedOrEnded = startedOrEnded
            self.outputEnded = outputEnded
            self.exited = exited
        }
        process.terminationHandler = { [self] process in
            let end: RecorderEnd = process.terminationReason == .uncaughtSignal
                ? .signaled(process.terminationStatus) : .exited(process.terminationStatus)
            let at = Date()
            let lost: (() -> Void)? = lock.withLock {
                guard self.process === process else { return nil }
                self.end = end
                exitDate = at
                return takeLost()
            }
            exited.signal()
            lost?()
        }
        let launched = Date()
        lock.withLock { times.launch = since(launched) }
        do { try process.run() } catch {
            lock.withLock { self.process = nil; self.input = nil }
            afterLaunch()
            throw Failed(description: "va-record didn't launch: \(error)")
        }
        // Off the main thread: one line at a time, until va-record's output ends.
        let reader = output.fileHandleForReading
        Thread.detachNewThread { [self] in
            var pending = Data()
            while true {
                let chunk = reader.availableData
                if chunk.isEmpty { break }
                pending.append(chunk)
                while let newline = pending.firstIndex(of: UInt8(ascii: "\n")) {
                    let line = String(decoding: pending[pending.startIndex..<newline], as: UTF8.self)
                    pending.removeSubrange(pending.startIndex...newline)
                    let arrived = Date()
                    let event: RecorderLine? = lock.withLock {
                        guard self.process === process else { return nil }
                        let event = report.read(line)
                        switch event {
                        case .started?: times.started = since(arrived)
                        case .audio?:
                            times.audio = since(arrived)
                            planTick()
                        default: break
                        }
                        return event
                    }
                    if case .started = event { startedOrEnded.signal() }
                    if case let .pcm(audio)? = event { onAudio?(audio) }
                }
            }
            lock.withLock { if self.process === process { outputDone = true } }
            startedOrEnded.signal()
            outputEnded.signal()
            // Its exit status usually follows at once, and names the cause; without one, the output
            // closing alone loses the take.
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) { [self] in
                let lost: (() -> Void)? = lock.withLock { self.process === process ? takeLost() : nil }
                lost?()
            }
        }
        afterLaunch()

        if startedOrEnded.wait(timeout: .now() + recorderStartTimeout) == .timedOut {
            kill(process: process)
        }
        // Not started: it has ended, or is ending. Wait briefly for its status.
        if lock.withLock({ report.startedLine == nil }) { _ = exited.wait(timeout: .now() + 1) }
        let (failure, started): (String?, RecorderReport.StartedLine?) = lock.withLock {
            (recorderFailure(report, end: killed ? .timedOut : end, stopping: false), report.startedLine)
        }
        if let failure {
            if process.isRunning { kill(process: process) }
            lock.withLock {
                generation += 1
                self.process = nil
                self.input = nil
            }
            throw Failed(description: failure)
        }
        let delay = tickDelayMS(transport: started?.transport ?? "")
        let lost: (() -> Void)? = lock.withLock {
            tickDelay = delay
            tickAction = onTick
            planTick()   // an `audio` line may already have come
            lostAction = onLost
            return takeLost()   // it may have died since the check above
        }
        lost?()
    }

    /// When va-record is lost mid-take (VoiceCore's midTakeFailure) and nobody has been told yet: marks
    /// the take lost (no tick from now on) and returns the call that tells `onLost`, to make once the
    /// lock is released. Called with the lock held, for the current process.
    private func takeLost() -> (() -> Void)? {
        guard let onLost = lostAction,
              let reason = midTakeFailure(report, end: killed ? .timedOut : end, outputEnded: outputDone,
                                          stopAsked: stopAsked) else { return nil }
        lostAction = nil
        tickAction = nil
        generation += 1   // a tick already scheduled doesn't play
        times.lost = since(Date())
        return { onLost(reason) }
    }

    /// Schedules the tick for when VoiceCore's tickDue says it is due now, if that is sooner than the
    /// time already scheduled: the delay after `started` once start() has armed it, then the `audio`
    /// line's time if it comes first. The first timer to fire plays the tick; the others find it
    /// played. No tick after the take's stop, or once va-record has died. Called with the lock held.
    private func planTick() {
        guard let onTick = tickAction, let delay = tickDelay, times.tick == nil,
              let due = tickDue(started: times.started, audio: times.audio, delayMS: delay),
              scheduledTick.map({ due.at < $0.at }) ?? true else { return }
        scheduledTick = due
        let current = generation, thisTake = take
        let wait = max(0, due.at - since(Date()))
        DispatchQueue.global().asyncAfter(deadline: .now() + wait) { [self] in
            let ticking: Bool = lock.withLock {
                guard generation == current, end == nil, times.tick == nil else { return false }
                times.tick = since(Date())
                times.tickBy = due.by
                return true
            }
            guard ticking else { return }
            let lead = onTick()
            lock.withLock { if take == thisTake { times.tickLeadMS = lead } }
        }
    }

    /// Stops recording, for a take released (or ended) at `releasedAt`, and returns the take's average
    /// level (RMS), from 0 to 1. Throws `Failed` when va-record died during the take, exited without a
    /// result, or didn't stop in `recorderStopTimeout` (it is then killed). Waits at most about that long.
    /// `releasedAt` nil, for a take already lost mid-take, cleans up without logging a release.
    @discardableResult
    func stop(releasedAt: Date? = Date()) throws -> Float {
        let (process, outputEnded, exited): (Process?, DispatchSemaphore, DispatchSemaphore) = lock.withLock {
            generation += 1
            tickAction = nil   // a late `audio` line schedules no tick
            lostAction = nil   // the stop reports its own failure
            stopAsked = true
            if let releasedAt { times.release = since(releasedAt) }
            return (self.process, self.outputEnded, self.exited)
        }
        guard let process else { throw Failed(description: "not recording") }
        let asked = Date()
        if process.isRunning { process.terminate() }   // SIGTERM: va-record closes the WAV and prints its result
        if outputEnded.wait(timeout: .now() + recorderStopTimeout) == .timedOut {
            kill(process: process)
        }
        _ = exited.wait(timeout: .now() + 1)   // its status; after SIGKILL, one that hangs is left behind
        let stopped = Date()
        return try lock.withLock {
            self.process = nil
            try? input?.fileHandleForWriting.close()
            input = nil
            times.stopAsked = since(asked)
            times.stopped = since(stopped)
            if let failure = recorderFailure(report, end: killed ? .timedOut : end, stopping: true) {
                throw Failed(description: failure)
            }
            return report.result?.level ?? 0
        }
    }

    /// SIGKILL, for a va-record that hangs: the take fails as timed out.
    private func kill(process: Process) {
        lock.withLock { killed = true }
        _ = Darwin.kill(process.processIdentifier, SIGKILL)
    }
}
