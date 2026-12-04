import CoreAudio
import Foundation
import VoiceCore

// The speaker guard's side effects (specs/controller-lock.md, D6 and D10; VoiceCore's ControllerLock
// holds the rules): the default-output watch, `run/speaker-guard`, and the pause or stop of the speech
// playing at a guarded drop. Controller.swift feeds the watch's changes to the lock and calls these.

/// run/speaker-guard: present while the guard is on. bin/va-queue.sh holds every item while it exists
/// and bin/va-speak plays nothing here, both unless the phone's Mac mode is on. It has no liveness
/// check (unlike run/recording and run/hold): a crashed or stopped listener must not let held speech
/// out on the speakers, so only the listener removes it (an unlock, a headset connect, or its start
/// with a headset as the output, D10). Its JSON is for a person reading it; the scripts test existence.
var speakerGuardPath: String { "\(run)/speaker-guard" }

func writeSpeakerGuard(why: String) {
    let object: [String: Any] = ["pid": Int(getpid()), "at": Date().timeIntervalSince1970, "why": why]
    let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
    try? data.write(to: URL(fileURLWithPath: speakerGuardPath), options: .atomic)
}

func removeSpeakerGuard() { try? FileManager.default.removeItem(atPath: speakerGuardPath) }

func speakerGuardExists() -> Bool { FileManager.default.fileExists(atPath: speakerGuardPath) }

/// The default output device's name, for the `output` log line ("" when it can't be read).
func defaultOutputName() -> String {
    var address = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var id = AudioDeviceID(0)
    var size = UInt32(MemoryLayout<AudioDeviceID>.size)
    guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id) == noErr,
          id != 0 else { return "" }
    address.mSelector = kAudioObjectPropertyName
    var name: Unmanaged<CFString>?
    size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &name) == noErr, let name else { return "" }
    return name.takeRetainedValue() as String
}

/// A CoreAudio listener on the default output device (kAudioHardwarePropertyDefaultOutputDevice):
/// at each change, `onChange` on main with the new route (currentOutputRoute) and the time the change
/// was seen, for the guard's ms. The listener's only CoreAudio use besides the route reads: no audio I/O.
final class OutputWatch: @unchecked Sendable {
    private let queue = DispatchQueue(label: "va-listen.output")

    /// Nil, or the CoreAudio error when the listener couldn't be added.
    func start(onChange: @escaping (_ route: String, _ device: String, _ seen: Date) -> Void) -> OSStatus? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        let status = AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue) { _, _ in
            let seen = Date()
            let route = currentOutputRoute(), device = defaultOutputName()
            DispatchQueue.main.async { onChange(route, device, seen) }
        }
        return status == noErr ? nil : status
    }
}

let outputWatch = OutputWatch()

/// Whether the phone's Mac mode is on for the guard's pause (D6): `run/remote/active` exists and the
/// pid in it is a running bridge (VoiceCore's remoteFlagPid and isBridgeCommand), since a crashed
/// bridge or a reboot leaves the flag while va-speak falls back to playing here.
func macModeLive() -> Bool {
    guard let text = try? String(contentsOfFile: "\(run)/remote/active", encoding: .utf8),
          let pid = remoteFlagPid(text) else { return false }
    return isBridgeCommand(sh(["ps", "-o", "command=", "-p", String(pid)], capture: true).output)
}

/// At a guarded drop (the guard just came on), off main: a summary or replay playing is paused as X's
/// tap pauses it (SIGUSR1: run/paused.json keeps its place for B after the unlock), and every other
/// speech is stopped as a barge-in stops it, a pause already there kept (stopSpeech's keepingPause).
/// In the phone's Mac mode only the speech playing on the Mac is (macModeGuard), the phone's items left
/// alone. Held, not dropped: queued items wait on the guard file. Logs what it did and the ms since the
/// route change was seen (the speakers may have carried that much).
func guardSpeech(since seen: Date) {
    DispatchQueue.global().async {
        var entry: [String: Any] = ["guard": "on"]
        if macModeLive() {
            macModeGuard(&entry)
        } else {
            // What was under way, read before the stop: a summary or replay playing is paused; any
            // other speech process (a name, a line, a download) is stopped.
            let playing = playingSpeech()
            let speaking = !sh(["pgrep", "-f", speechProcessPattern], capture: true).output.isEmpty
            stopSpeech(keepingPause: true)
            if let playing { entry["paused"] = Int(playing.pid) }
            entry["speech"] = playing != nil ? "paused" : (speaking ? "stopped" : "none")
        }
        entry["ms"] = milliseconds(since: seen)
        log(entry)
    }
}

/// The guard's stop in the phone's Mac mode: a va-speak can still play on the Mac then (one started
/// before Mac mode came on, or one whose POST failed and fell back to here), and its audio must stop
/// too, while a SIGUSR1 or a kill of a phone item's POST would end the phone's request (va-speak's
/// header). So each va-speak run playing here is stopped whole, as a barge-in stops it: the run
/// run/playing.json names as playing here (playingHere) and the run over every local audio process
/// (localSpeechAudioPattern, `say`; localSpeakerRoots), its main process first, so its TERM trap logs
/// the stop and unmarks a request it marked, then its tree (pidsUnder). Stopped, not paused (the
/// coordinator's call on the re-review): a pause would hold that tab's next summaries for the phone
/// as `paused`; the cut summary's waiting file stays, for B, L and the D-pad after the unlock or a
/// newer turn's fold. Any other `say` (a session's own) is stopped too. The POSTs, under no local
/// player, are left alone. A va-speak still before its player checks the guard itself.
func macModeGuard(_ entry: inout [String: Any]) {
    entry["mac_mode"] = true
    func pids(_ arguments: [String]) -> [Int] {
        sh(arguments, capture: true).output.split(whereSeparator: \.isNewline)
            .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
    }
    let audio = pids(["pgrep", "-f", localSpeechAudioPattern]) + pids(["pgrep", "-x", "say"])
    let speakers = Set(pids(["pgrep", "-f", speakerProcessPattern]))
    var playingRun: Int?
    if let playing = playingSpeech(), let data = FileManager.default.contents(atPath: playingFile), playingHere(data) {
        playingRun = Int(playing.pid)
    }
    guard !audio.isEmpty || playingRun != nil else { entry["speech"] = "none"; return }
    let parents = parseParents(sh(["ps", "-axo", "pid=,ppid="], capture: true).output)
    var roots = localSpeakerRoots(audio: audio, speakers: speakers, parents: parents)
    if let playingRun { roots.formUnion(localSpeakerRoots(audio: [playingRun], speakers: speakers.union([playingRun]), parents: parents)) }
    for pid in roots { kill(pid_t(pid), SIGTERM) }   // the main processes first: their traps unmark
    let tree = Set(pidsUnder(roots, matching: pids(["pgrep", "-f", speechProcessPattern]) + audio, parents: parents))
    for pid in tree.union(audio).subtracting(roots) { kill(pid_t(pid), SIGTERM) }
    entry["speech"] = "stopped"
    entry["stopped"] = roots.sorted()
}
