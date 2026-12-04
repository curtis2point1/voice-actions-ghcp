// va-output: prints where speech would play now, "call", "bluetooth" or "other" (VoiceCore's
// outputRoute), for va-speak's lead. Prints "other" when there is no default output.
import CoreAudio
import VoiceCore

var address = AudioObjectPropertyAddress(
    mSelector: kAudioHardwarePropertyDefaultOutputDevice,
    mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
var id = AudioDeviceID(0)
var size = UInt32(MemoryLayout<AudioDeviceID>.size)
var transport = "", rate = Float64(0)
if AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id) == noErr, id != 0 {
    address.mSelector = kAudioDevicePropertyTransportType
    var type: UInt32 = 0
    size = UInt32(MemoryLayout<UInt32>.size)
    _ = AudioObjectGetPropertyData(id, &address, 0, nil, &size, &type)
    transport = String(decoding: withUnsafeBytes(of: type.bigEndian) { Array($0) }, as: UTF8.self)
    address.mSelector = kAudioDevicePropertyNominalSampleRate
    size = UInt32(MemoryLayout<Float64>.size)
    _ = AudioObjectGetPropertyData(id, &address, 0, nil, &size, &rate)
}
print(outputRoute(transport: transport, sampleRate: rate))
