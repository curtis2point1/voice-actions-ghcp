// va-record [--stream] <wav path>: records the macOS default input to a 16 kHz mono 16-bit WAV, for one
// take of the listener, which starts it for every take (va-listen's Recorder.swift). In its own process, so a
// CoreAudio crash loses only that take, not the listener. Prints one JSON line per event on stdout
// (VoiceCore's RecorderLine): `started` once the engine runs, `audio` as soon as the input's first
// buffer that isn't all exact zeros comes (never before `started`, and not at all if none does), then
// on SIGTERM or the end of stdin `result` and exit 0. A failure before `started` prints `failed` with the reason and exits 1.
// With --stream (the Scribe engine, specs/archive/mac-streaming-stt.md), each converted buffer from that first
// one with a sample that isn't an exact zero is also printed as a `pcm` line, its samples as 16-bit
// little-endian PCM in base64, so a headset's lead-in of zeros is neither sent nor billed; the WAV keeps
// it, as before. No `pcm` line comes after `result`. Without the flag, nothing changes.
// Run by hand, keep stdin open (`sleep 60 | va-record take.wav`): at the end of stdin it stops.
import AVFoundation
import CoreAudio
import Foundation
import VoiceCore

setvbuf(stdout, nil, _IOLBF, 0)
let launched = Date()
// Set up before anything else, so a SIGTERM that comes early still ends the take with its result.
signal(SIGTERM, SIG_IGN)
let terminate = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
terminate.resume()   // its handler, set below, runs on the main queue once dispatchMain starts it

func emit(_ line: RecorderLine) { print(recorderLineText(line)) }
func fail(_ reason: String) -> Never {
    emit(.failed(reason: reason))
    exit(1)
}

var commandArguments = Array(CommandLine.arguments.dropFirst())
let stream = commandArguments.first == "--stream"
if stream { commandArguments.removeFirst() }
guard commandArguments.count == 1 else {
    FileHandle.standardError.write(Data("usage: va-record [--stream] <wav path>\n".utf8))
    exit(64)
}
let url = URL(fileURLWithPath: commandArguments[0])

/// The default input's CoreAudio ID, name and transport type as its four-character code ("blue",
/// "bltn", "usb "), or nil when there is none.
func defaultInput() -> (id: AudioDeviceID, name: String, transport: String)? {
    var address = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultInputDevice,
        mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var id = AudioDeviceID(0)
    var size = UInt32(MemoryLayout<AudioDeviceID>.size)
    guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id) == noErr,
          id != 0 else { return nil }
    address.mSelector = kAudioDevicePropertyTransportType
    var type: UInt32 = 0
    size = UInt32(MemoryLayout<UInt32>.size)
    _ = AudioObjectGetPropertyData(id, &address, 0, nil, &size, &type)
    address.mSelector = kAudioObjectPropertyName
    var name: Unmanaged<CFString>?
    size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    _ = AudioObjectGetPropertyData(id, &address, 0, nil, &size, &name)
    let code = String(decoding: withUnsafeBytes(of: type.bigEndian) { Array($0) }, as: UTF8.self)
    return (id, (name?.takeRetainedValue() as String?) ?? "?", code)
}

/// When the kernel created this process (posix_spawn's fork), or nil if sysctl can't say: with
/// `launched`, the launch and runtime load before the first line of code.
func processStart() -> Date? {
    var info = kinfo_proc()
    var size = MemoryLayout<kinfo_proc>.stride
    var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
    guard sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
    let start = info.kp_proc.p_un.__p_starttime
    return Date(timeIntervalSince1970: Double(start.tv_sec) + Double(start.tv_usec) / 1_000_000)
}
let loadMS = processStart().map { Int((launched.timeIntervalSince($0) * 1000).rounded()) }

/// The take's sums and times, written on the tap's thread and read once the tap is removed. The lock
/// also covers writing to `file`, so finish() can't close the WAV under a write.
final class Take: @unchecked Sendable {
    let lock = NSLock()
    var sumOfSquares = 0.0, samples = 0
    var liveMS: Int?
    var zeros = LeadingZeros()
    var firstAudioMS: Int?
    /// Set once `started` is printed: the `audio` line comes after it, from whichever of the tap and
    /// the main thread sees both.
    var started = false
    /// With --stream: `pcm` lines are printed while this holds; finish() clears it before `result`.
    var streaming = stream
}

let input = defaultInput()
let mic = input?.name ?? "?", transport = input?.transport ?? "?"
// A fresh engine for every take (one process per take), so it has the mic selected in System Settings
// and that mic's format now. A reused engine kept a Bluetooth headset's old format after it switched
// profile, and installTap's mismatch exception ended the listener (2026-11-12).
let engine = AVAudioEngine()
let inputNode = engine.inputNode
let inFormat = inputNode.outputFormat(forBus: 0)
let hardware = inputNode.inputFormat(forBus: 0)
// Checked here because a mismatch inside installTap is an exception that ends the process.
guard tapFormatUsable(sampleRate: inFormat.sampleRate, channels: inFormat.channelCount,
                      hardwareRate: hardware.sampleRate, hardwareChannels: hardware.channelCount)
else { fail("FormatMismatch(tap: \(inFormat), hardware: \(hardware))") }
let settings: [String: Any] = [
    AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1,
    AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
]
/// Set to nil to close the WAV: exit() alone would leave its header unwritten.
var file: AVAudioFile?
do { file = try AVAudioFile(forWriting: url, settings: settings) } catch { fail("can't write \(url.path): \(error)") }
let outFormat = file!.processingFormat
guard let converter = AVAudioConverter(from: inFormat, to: outFormat) else { fail("NoInput: no converter from \(inFormat)") }
let take = Take()
/// The recording's start, which the result line's times count from.
let startedAt = Date()
inputNode.installTap(onBus: 0, bufferSize: 4096, format: inFormat) { buffer, _ in
    let arrived = Int(Date().timeIntervalSince(startedAt) * 1000)
    // The input's own samples, before conversion, for the exact zeros a headset sends until its link is up.
    if let raw = buffer.floatChannelData?[0] {
        let samples = UnsafeBufferPointer(start: raw, count: Int(buffer.frameLength))
        take.lock.withLock {
            if take.zeros.read(samples) {
                take.firstAudioMS = arrived
                if take.started { emit(.audio(firstAudioMS: arrived)) }   // the listener's tick waits on it
            }
        }
    }
    let capacity = AVAudioFrameCount(Double(buffer.frameLength) * outFormat.sampleRate / inFormat.sampleRate) + 16
    guard let out = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: capacity) else { return }
    var fed = false
    converter.convert(to: out, error: nil) { _, status in
        if fed { status.pointee = .noDataNow; return nil }
        fed = true
        status.pointee = .haveData
        return buffer
    }
    guard out.frameLength > 0 else { return }
    var sum = 0.0, count = 0, live = false
    var pcm: String?
    if let samples = out.floatChannelData?[0] {
        count = Int(out.frameLength)
        for i in 0..<count { sum += Double(samples[i] * samples[i]) }
        live = micIsLive(Array(UnsafeBufferPointer(start: samples, count: count)))
        // Encoded off the lock; printed under it, only from the first buffer that isn't all zeros.
        if stream { pcm = pcm16(UnsafeBufferPointer(start: samples, count: count)).base64EncodedString() }
    }
    take.lock.withLock {
        take.sumOfSquares += sum
        take.samples += count
        if take.liveMS == nil, live { take.liveMS = arrived }
        // Under the lock: finish() sets `file` to nil under it, so a write never races the close.
        try? file?.write(from: out)
        if let pcm, take.streaming, take.zeros.found { emit(.pcm(audioBase64: pcm)) }
    }
}
do {
    try engine.start()
} catch {
    inputNode.removeTap(onBus: 0)
    fail("engine didn't start: \(error)")
}
emit(.started(mic: mic, transport: transport, setupMS: Int(Date().timeIntervalSince(launched) * 1000),
              loadMS: loadMS, engineMS: Int(Date().timeIntervalSince(startedAt) * 1000)))
take.lock.withLock {
    take.started = true
    if let first = take.firstAudioMS { emit(.audio(firstAudioMS: first)) }   // it came during the engine's start
}

/// Stops the engine, closes the WAV and prints the result. On the main queue, once.
var finished = false
func finish() {
    guard !finished else { return }
    finished = true
    inputNode.removeTap(onBus: 0)
    engine.stop()
    let (sum, count, live, first, zeros) = take.lock.withLock {
        file = nil   // closes the WAV, with no write under way (the tap writes under the lock)
        take.streaming = false   // no `pcm` line after `result`
        return (take.sumOfSquares, take.samples, take.liveMS, take.firstAudioMS,
                take.zeros.milliseconds(sampleRate: inFormat.sampleRate))
    }
    let level = count > 0 ? Float((sum / Double(count)).squareRoot()) : 0
    emit(.result(RecordingResult(mic: mic, transport: transport, liveMS: live, firstAudioMS: first,
                                 zerosMS: zeros, level: level, samples: count)))
    exit(0)
}
terminate.setEventHandler { finish() }
Thread.detachNewThread {
    while !FileHandle.standardInput.availableData.isEmpty {}
    DispatchQueue.main.async { finish() }
}
dispatchMain()
