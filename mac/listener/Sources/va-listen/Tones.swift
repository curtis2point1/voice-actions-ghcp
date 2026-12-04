import CoreAudio
import Foundation
import VoiceCore

/// Where a sound would play now (VoiceCore's outputRoute), read as va-output does.
func currentOutputRoute() -> String {
    var address = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var id = AudioDeviceID(0)
    var size = UInt32(MemoryLayout<AudioDeviceID>.size)
    guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id) == noErr,
          id != 0 else { return outputRoute(transport: "", sampleRate: 0) }
    address.mSelector = kAudioDevicePropertyTransportType
    var type: UInt32 = 0
    size = UInt32(MemoryLayout<UInt32>.size)
    _ = AudioObjectGetPropertyData(id, &address, 0, nil, &size, &type)
    let transport = String(decoding: withUnsafeBytes(of: type.bigEndian) { Array($0) }, as: UTF8.self)
    address.mSelector = kAudioDevicePropertyNominalSampleRate
    var rate = Float64(0)
    size = UInt32(MemoryLayout<Float64>.size)
    _ = AudioObjectGetPropertyData(id, &address, 0, nil, &size, &rate)
    return outputRoute(transport: transport, sampleRate: rate)
}

private let ffplay = "/opt/homebrew/bin/ffplay"

/// Plays a tone without waiting, with silence before it on a headset's music link (toneLeadMS).
/// Without ffplay it plays at once, as before. In Mac mode with the bridge connected it is sent to the
/// phone as `cue` instead (sentAsCue, Remote.swift), with no lead. Returns the lead, for the take's
/// `tick_lead_ms`.
@discardableResult
func playTone(_ sound: String, cue: RemoteCue) -> Int {
    sentAsCue(cue) ? 0 : playOnMac(sound, leadMS: toneLeadMS(route: currentOutputRoute()))
}

/// Plays a tone without waiting, with `leadMS` of silence before it (at once without ffplay), or
/// sends it as `cue`, as above.
@discardableResult
func playTone(_ sound: String, cue: RemoteCue, leadMS: Int) -> Int {
    sentAsCue(cue) ? 0 : playOnMac(sound, leadMS: leadMS)
}

/// The controller lock's cues (specs/controller-lock.md, D9): played on the Mac always, never sent to
/// the phone as a RemoteCue, since the desk's controller is at the desk; a tone, never speech, so the
/// Mac's speakers may carry one while guarded. Each a `VA_*_SOUND` in config.sh, made with ffmpeg
/// (README, "Controller lock").
func playLockCue(_ sound: String) {
    playOnMac(sound, leadMS: toneLeadMS(route: currentOutputRoute()))
}

/// The lock's tone at the gesture: a high note then a lower one (`VA_LOCK_SOUND`, sounds/lock.wav).
func lockSound() -> String { soundSetting("VA_LOCK_SOUND", "lock.wav") }
/// The unlock's: the same two notes rising (`VA_UNLOCK_SOUND`, sounds/unlock.wav).
func unlockSound() -> String { soundSetting("VA_UNLOCK_SOUND", "unlock.wav") }
/// A press ignored while locked: two short low notes (`VA_LOCKED_SOUND`, sounds/locked.wav).
func lockedSound() -> String { soundSetting("VA_LOCKED_SOUND", "locked.wav") }

private func soundSetting(_ name: String, _ file: String) -> String {
    env[name].flatMap { $0.isEmpty ? nil : $0 } ?? "\(mac)/sounds/\(file)"
}

@discardableResult
private func playOnMac(_ sound: String, leadMS: Int) -> Int {
    let lead = FileManager.default.isExecutableFile(atPath: ffplay) ? leadMS : 0
    sh(toneArguments(sound: sound, leadMS: lead, ffplay: ffplay), wait: false)
    return lead
}
