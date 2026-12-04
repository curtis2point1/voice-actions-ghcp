import Foundation
import Testing
@testable import VoiceCore

@Test func recorderLinesRoundTrip() {
    let lines: [RecorderLine] = [
        .started(mic: "OpenRun Pro 2 by Shokz", transport: "blue", setupMS: 42),
        .audio(firstAudioMS: 470),
        .result(RecordingResult(mic: "MacBook Pro Microphone", transport: "bltn", liveMS: 190, level: 0.0125, samples: 64000)),
        .result(RecordingResult(mic: "MacBook Pro Microphone", transport: "bltn", liveMS: nil, level: 0, samples: 0)),
        .failed(reason: "FormatMismatch(tap: <AVAudioFormat 0x1: 1 ch, 48000 Hz, Float32>, hardware: <AVAudioFormat 0x2: 1 ch, 16000 Hz, Float32>)"),
    ]
    for line in lines {
        let text = recorderLineText(line)
        #expect(!text.contains("\n"))
        #expect(parseRecorderLine(text) == line, "\(text)")
    }
}

@Test func recorderLinesAreReadByTheirEvent() {
    #expect(parseRecorderLine(#"{"event":"started","mic":"M","transport":"usb ","setup_ms":51}"#)
        == .started(mic: "M", transport: "usb ", setupMS: 51))
    #expect(parseRecorderLine(#"{"event":"result","level":0.5,"samples":16000,"live_ms":230,"mic":"M","transport":"bltn"}"#)
        == .result(RecordingResult(mic: "M", transport: "bltn", liveMS: 230, level: 0.5, samples: 16000)))
    #expect(parseRecorderLine(#"{"event":"failed","reason":"engine didn't start"}"#) == .failed(reason: "engine didn't start"))
    #expect(parseRecorderLine(#"{"event":"audio","first_audio_ms":640}"#) == .audio(firstAudioMS: 640))
    #expect(parseRecorderLine(#"{"event":"audio"}"#) == nil)   // no time
    #expect(parseRecorderLine(#"{"event":"result","mic":"M"}"#) == nil)   // no level or samples
    #expect(parseRecorderLine(#"{"event":"other"}"#) == nil)
    #expect(parseRecorderLine("AddInstanceForFactory: No factory registered") == nil)
    #expect(parseRecorderLine("") == nil)
}

@Test func reportKeepsWhatVaRecordPrinted() {
    var report = RecorderReport()
    #expect(report.read("noise") == nil)
    #expect(report.read(#"{"event":"started","mic":"M","transport":"blue","setup_ms":40}"#) != nil)
    #expect(report.startedLine == RecorderReport.StartedLine(mic: "M", transport: "blue", setupMS: 40))
    #expect(report.audioMS == nil)
    #expect(report.read(#"{"event":"audio","first_audio_ms":250}"#) == .audio(firstAudioMS: 250))
    #expect(report.audioMS == 250)
    report.read(#"{"event":"result","level":0.25,"samples":8000,"mic":"M","transport":"blue"}"#)
    #expect(report.result?.level == 0.25 && report.result?.liveMS == nil)
    #expect(report.failure == nil)
}

private func started() -> RecorderReport {
    var report = RecorderReport()
    report.read(recorderLineText(.started(mic: "M", transport: "bltn", setupMS: 40)))
    return report
}

private func recorded() -> RecorderReport {
    var report = started()
    report.read(recorderLineText(.result(RecordingResult(mic: "M", transport: "bltn", liveMS: 200, level: 0.1, samples: 32000))))
    return report
}

@Test func aTakeStartsOnlyWhileVaRecordRuns() {
    #expect(recorderFailure(started(), end: nil, stopping: false) == nil)
    // A format mismatch: va-record says why and exits 1 before starting.
    var mismatch = RecorderReport()
    mismatch.read(recorderLineText(.failed(reason: "FormatMismatch(tap: a, hardware: b)")))
    #expect(recorderFailure(mismatch, end: .exited(1), stopping: false) == "FormatMismatch(tap: a, hardware: b)")
    // The installTap exception, if the check misses one: SIGABRT before "started".
    #expect(recorderFailure(RecorderReport(), end: .signaled(6), stopping: false) == "va-record killed by SIGABRT")
    #expect(recorderFailure(RecorderReport(), end: .exited(64), stopping: false) == "va-record exited 64")
    #expect(recorderFailure(RecorderReport(), end: .exited(0), stopping: false) == "va-record exited before starting")
    #expect(recorderFailure(RecorderReport(), end: .timedOut, stopping: false) == "va-record didn't start in 3 s")
    #expect(recorderFailure(RecorderReport(), end: nil, stopping: false) == "va-record closed its output without starting")
    // Started, then died before the listener looked.
    #expect(recorderFailure(started(), end: .signaled(11), stopping: false) == "va-record killed by SIGSEGV")
}

@Test func aTakeEndsWellOnlyWithAResultAndExitZero() {
    #expect(recorderFailure(recorded(), end: .exited(0), stopping: true) == nil)
    // The 2026-11-12 crash in the engine's stop, now in the child: the take fails, the listener goes on.
    #expect(recorderFailure(started(), end: .signaled(11), stopping: true) == "va-record killed by SIGSEGV")
    // A result printed, then a crash on the way out: the WAV may be unfinished.
    #expect(recorderFailure(recorded(), end: .signaled(11), stopping: true) == "va-record killed by SIGSEGV")
    #expect(recorderFailure(started(), end: .exited(0), stopping: true) == "va-record exited without a result")
    #expect(recorderFailure(started(), end: .exited(2), stopping: true) == "va-record exited 2")
    #expect(recorderFailure(recorded(), end: .timedOut, stopping: true) == "va-record didn't stop in 2 s")
    #expect(recorderFailure(started(), end: nil, stopping: true) == "va-record didn't stop")
}

@Test func timingFieldsRoundTrip() {
    let lines: [RecorderLine] = [
        .started(mic: "M", transport: "blue", setupMS: 448, loadMS: 6, engineMS: 270),
        .result(RecordingResult(mic: "M", transport: "blue", liveMS: 1500, firstAudioMS: 260, zerosMS: 128,
                                level: 0.1, samples: 48000)),
    ]
    for line in lines { #expect(parseRecorderLine(recorderLineText(line)) == line) }
    #expect(parseRecorderLine(#"{"event":"started","mic":"M","transport":"blue","setup_ms":448,"load_ms":6,"engine_ms":270}"#)
        == .started(mic: "M", transport: "blue", setupMS: 448, loadMS: 6, engineMS: 270))
    // A line from before these fields still reads, without them.
    var report = RecorderReport()
    report.read(#"{"event":"started","mic":"M","transport":"blue","setup_ms":40}"#)
    #expect(report.startedLine?.loadMS == nil && report.startedLine?.engineMS == nil)
    report.read(#"{"event":"result","level":0.5,"samples":16000,"first_audio_ms":300,"zeros_ms":1250,"mic":"M","transport":"blue"}"#)
    #expect(report.result?.firstAudioMS == 300 && report.result?.zerosMS == 1250)
}

private func zeros(_ buffers: [[Float]]) -> (LeadingZeros, [Bool]) {
    var zeros = LeadingZeros()
    let firsts = buffers.map { buffer in buffer.withUnsafeBufferPointer { zeros.read($0) } }
    return (zeros, firsts)
}

@Test func leadingZerosEndAtTheFirstSampleThatIsNotZero() {
    // A Bluetooth headset before its call link is up: two buffers of exact zeros, then sound 2 frames in.
    let (link, firsts) = zeros([[0, 0, 0, 0], [0, 0, 0, 0], [0, 0, 0.01, -0.02], [0, 0, 0, 0]])
    #expect(firsts == [false, false, true, false])
    #expect(link.found && link.frames == 10)
    #expect(link.milliseconds(sampleRate: 16000) == 1)
    // A live microphone: no zeros.
    let (live, _) = zeros([[0.001, 0], [0, 0]])
    #expect(live.found && live.frames == 0)
    // Silence the whole take: every frame counts.
    let (silent, silentFirsts) = zeros([[Float](repeating: 0, count: 16000), [Float](repeating: 0, count: 8000)])
    #expect(!silent.found && silentFirsts == [false, false])
    #expect(silent.milliseconds(sampleRate: 16000) == 1500)
    #expect(LeadingZeros().milliseconds(sampleRate: 0) == 0)
}

@Test func timingFieldsCountFromThePress() {
    // A Shokz take: launched 20 ms after the press, `started` at 468 ms, the tick 1.6 s later.
    let times = TakeTimes(launch: 0.020, started: 0.468, tick: 2.070, tickLeadMS: 0,
                          release: 5.0, stopAsked: 5.004, stopped: 5.090)
    let line = RecorderReport.StartedLine(mic: "M", transport: "blue", setupMS: 440, loadMS: 5, engineMS: 300)
    let result = RecordingResult(mic: "M", transport: "blue", liveMS: 1400, firstAudioMS: 250, zerosMS: 90,
                                 level: 0.1, samples: 72000)
    let fields = takeTimingFields(times, startedLine: line, result: result, tickDelayMS: 1600)
    #expect(fields == [
        "launch_ms": 20, "started_ms": 468, "recorder_ms": 448,
        "load_ms": 5, "setup_ms": 440, "engine_ms": 300,
        "tick_ms": 1600, "tick_at_ms": 2070,
        "release_ms": 5000, "stop_ms": 86,
        // va-record's recording start is engine_ms before `started`: 168 ms after the press.
        "live_ms": 1400, "live_at_ms": 1568, "first_audio_ms": 418, "zeros_ms": 90,
    ])
    // A lead before the tick is logged only when there was one.
    var led = times
    led.tickLeadMS = 750
    #expect(takeTimingFields(led, startedLine: line, result: result, tickDelayMS: 1600)["tick_lead_ms"] == 750)
}

@Test func aTakeIsLostWhenVaRecordEndsBeforeTheStop() {
    // Still recording: nothing to say.
    #expect(midTakeFailure(started(), end: nil, outputEnded: false, stopAsked: false) == nil)
    // The 11:04 crash: killed by SIGSEGV 3 s into an A hold. Said at once, not at the release.
    #expect(midTakeFailure(started(), end: .signaled(11), outputEnded: true, stopAsked: false) == "va-record killed by SIGSEGV")
    #expect(midTakeFailure(started(), end: .exited(1), outputEnded: true, stopAsked: false) == "va-record exited 1")
    #expect(midTakeFailure(started(), end: .exited(0), outputEnded: true, stopAsked: false) == "va-record exited without a result")
    // An exit 0 with a result, before the listener asked: the take was still cut short.
    #expect(midTakeFailure(recorded(), end: .exited(0), outputEnded: true, stopAsked: false) == "va-record exited mid-take")
    // Its output closed, with no exit seen: the pipe is lost.
    #expect(midTakeFailure(started(), end: nil, outputEnded: true, stopAsked: false) == "va-record closed its output mid-take")
    // Once the stop was asked, the stop reports it; before `started`, start() does.
    #expect(midTakeFailure(started(), end: .signaled(11), outputEnded: true, stopAsked: true) == nil)
    #expect(midTakeFailure(RecorderReport(), end: .signaled(6), outputEnded: true, stopAsked: false) == nil)
}

@Test func aFailedPressReleasedShortIsATapAndCompletesTheDoubleTap() {
    // 2026-11-15, 06:39:24 to :25: an A tap, then a second press about 0.1 s after its release whose
    // va-record failed to start (a FormatMismatch: the headset still on its call link). Nothing is
    // said at the failure; released short, it is a tap, and the double tap's second.
    for button in [Button.a, .y] {
        var run = TakeTapRun()
        let first = run.tap(pressedAt: 10, releasedAt: 10.32)
        #expect(!first)
        #expect(failedTake(button, held: 0, released: false) == .wait(0.3))
        #expect(failedTake(button, held: 0.12, released: true) == .tap)
        let second = run.tap(pressedAt: 10.42, releasedAt: 10.6)
        #expect(second, "\(button)")
    }
    // A loss mid-take before 0.3 s, then a short release, and a stop that failed on a short take: taps too.
    #expect(failedTake(.a, held: 0.29, released: true) == .tap)
}

@Test func aFailedPressStillHeldAtTheShortestTakeReports() {
    // Held on after the failure: decided again once the press reaches 0.3 s, then "Can't record.".
    guard case let .wait(remaining) = failedTake(.a, held: 0.1, released: false) else {
        Issue.record("not a wait"); return
    }
    #expect(abs(remaining - 0.2) < 1e-9)
    #expect(failedTake(.a, held: 0.3, released: false) == .take)
    #expect(failedTake(.y, held: 0.3, released: false) == .take)
    // Released at 0.3 s or later, it counted as a take.
    #expect(failedTake(.y, held: 0.3, released: true) == .take)
}

@Test func aFailureAfterTheShortestTakeReportsAtOnce() {
    // A loss mid-take 3 s into a hold (the 11:04 SIGSEGV of 2026-11-12), and a stop that failed after
    // a take that counted.
    #expect(failedTake(.a, held: 3, released: false) == .take)
    #expect(failedTake(.y, held: 0.5, released: false) == .take)
    #expect(failedTake(.a, held: 0.45, released: true) == .take)
    // Start's release doesn't end its take: a failure is said at once, however short, and a stop that
    // failed on a take under 0.3 s is dropped, as before.
    #expect(failedTake(.start, held: 0, released: false) == .take)
    #expect(failedTake(.start, held: 0.1, released: false) == .take)
    #expect(failedTake(.start, held: 0.1, released: true) == .tap)
}

@Test func aLostTakeHasItsTime() {
    let times = TakeTimes(launch: 0.005, started: 0.39, tick: 0.8, lost: 3.4)
    let fields = takeTimingFields(times, startedLine: nil, result: nil, tickDelayMS: 1600)
    #expect(fields["lost_at_ms"] == 3400 && fields["release_ms"] == nil)
}

@Test func theTickComesAtTheAudioLineOrTheDelayWhicheverIsFirst() {
    #expect(tickAudioMarginMS == 150)
    // Not before va-record has started, even with an `audio` line read.
    #expect(tickDue(started: nil, audio: 0.6, delayMS: 1600) == nil)
    // A warm Shokz take (2026-11-12): `started` at 390 ms, the link up at 645 ms, the tick 150 ms later.
    let warm = tickDue(started: 0.390, audio: 0.645, delayMS: 1600)
    #expect(warm?.by == .audio && abs((warm?.at ?? 0) - 0.795) < 1e-9)
    // After music or a long idle, the link up at 1.8 s: 1.95 s is still sooner than 1.6 s after `started`.
    #expect(tickDue(started: 0.390, audio: 1.8, delayMS: 1600)?.by == .audio)
    // Up at 1.9 s, 2.05 s with the margin, or never: the delay, as before.
    let late = tickDue(started: 0.390, audio: 1.9, delayMS: 1600)
    #expect(late?.by == .delay && abs((late?.at ?? 0) - 1.990) < 1e-9)
    #expect(tickDue(started: 0.390, audio: nil, delayMS: 1600)?.by == .delay)
    // A tie goes to the delay.
    #expect(tickDue(started: 0.5, audio: 0.5, delayMS: 100, marginMS: 100)?.by == .delay)
    // The MacBook mic (10:39:07): first audio about 205 ms after `started`, so its 200 ms delay wins.
    let builtIn = tickDue(started: 0.455, audio: 0.665, delayMS: tickDelayMS(transport: "bltn"))
    #expect(builtIn?.by == .delay && abs((builtIn?.at ?? 0) - 0.655) < 1e-9)
}

@Test func timingFieldsHoldOnlyTheStepsATookReached() {
    // va-record failed before `started`: only its launch.
    #expect(takeTimingFields(TakeTimes(launch: 0.015), startedLine: nil, result: nil, tickDelayMS: nil) == ["launch_ms": 15])
    // Released before the tick, and the stop failed with no result: no tick, no audio times.
    let line = RecorderReport.StartedLine(mic: "M", transport: "bltn", setupMS: 90, loadMS: 4, engineMS: 60)
    let early = TakeTimes(launch: 0.01, started: 0.12, release: 0.25, stopAsked: 0.26, stopped: 2.3)
    #expect(takeTimingFields(early, startedLine: line, result: nil, tickDelayMS: 200) == [
        "launch_ms": 10, "started_ms": 120, "recorder_ms": 110, "load_ms": 4, "setup_ms": 90, "engine_ms": 60,
        "tick_ms": 200, "release_ms": 250, "stop_ms": 2040,
    ])
    // A silent take: no live or first audio, all of it zeros; and an old started line, without engine_ms.
    let silent = RecordingResult(mic: "M", transport: "blue", liveMS: nil, firstAudioMS: nil, zerosMS: 4000, level: 0, samples: 64000)
    let old = RecorderReport.StartedLine(mic: "M", transport: "blue", setupMS: 400)
    let fields = takeTimingFields(TakeTimes(started: 0.5), startedLine: old, result: silent, tickDelayMS: nil)
    #expect(fields == ["started_ms": 500, "setup_ms": 400, "zeros_ms": 4000])
}

@Test func theMusicLinkWatchEndsWhenTheMusicLinkIsBack() {
    // Speakers or a wired output: no watch.
    #expect(musicBackStep(routeAtEnd: "other", route: "other", elapsedMS: 0) == .notBluetooth)
    // Already on the music link (a headset for output only, the MacBook mic recording).
    #expect(musicBackStep(routeAtEnd: "bluetooth", route: "bluetooth", elapsedMS: 3) == .back(afterMS: 3))
    // On the call link: read again, until the music link or the timeout.
    #expect(musicBackStep(routeAtEnd: "call", route: "call", elapsedMS: 0) == nil)
    #expect(musicBackStep(routeAtEnd: "call", route: "call", elapsedMS: 2150) == nil)
    #expect(musicBackStep(routeAtEnd: "call", route: "bluetooth", elapsedMS: 2200) == .back(afterMS: 2200))
    // Switched away to the speakers during the watch: it waits on, and times out still there.
    #expect(musicBackStep(routeAtEnd: "call", route: "other", elapsedMS: 1000) == nil)
    #expect(musicBackStep(routeAtEnd: "call", route: "call", elapsedMS: musicBackTimeoutMS) == .timedOut(still: "call"))
    #expect(musicBackStep(routeAtEnd: "call", route: "bluetooth", elapsedMS: musicBackTimeoutMS + 10) == .back(afterMS: 15010))
}

@Test func theMusicLinkLineHasItsFields() {
    let back = musicBackFields(routeAtEnd: "call", .back(afterMS: 2200))
    #expect(back["event"] as? String == "output after take" && back["route_at_end"] as? String == "call")
    #expect(back["music_back_ms"] as? Int == 2200 && back["still"] == nil)
    let other = musicBackFields(routeAtEnd: "other", .notBluetooth)
    #expect(other.count == 2 && other["music_back_ms"] == nil)
    let timedOut = musicBackFields(routeAtEnd: "call", .timedOut(still: "call"))
    #expect(timedOut["music_back_ms"] is NSNull && timedOut["still"] as? String == "call" && timedOut["cut_short_ms"] == nil)
    let cut = musicBackFields(routeAtEnd: "call", .cutShort(afterMS: 900, still: "call"))
    #expect(cut["music_back_ms"] is NSNull && cut["still"] as? String == "call" && cut["cut_short_ms"] as? Int == 900)
    // The null is written as JSON null.
    let json = String(decoding: try! JSONSerialization.data(withJSONObject: timedOut, options: [.sortedKeys]), as: UTF8.self)
    #expect(json.contains(#""music_back_ms":null"#))
}

@Test func signalsHaveTheirNames() {
    #expect(signalName(11) == "SIGSEGV")
    #expect(signalName(6) == "SIGABRT")
    #expect(signalName(9) == "SIGKILL")
    #expect(signalName(30) == "signal 30")
}
