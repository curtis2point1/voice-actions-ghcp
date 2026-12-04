import Foundation
import VoiceCore

/// run/recording (VoiceCore's RecordingMarker): present while a take records or is being delivered,
/// so the hooks' speech queue (bin/va-queue.sh) holds automatic speech until the take is over.
/// Controller.swift writes it as a take starts and removes it when the take and its delivery are over.
let takeMarkerPath = "\(run)/recording"

/// Written atomically (a temporary file renamed), so a reader never sees half of it.
func writeTakeMarker(_ button: Button) {
    let marker = RecordingMarker(pid: getpid(), button: button, at: Date().timeIntervalSince1970)
    try? marker.encoded().write(to: URL(fileURLWithPath: takeMarkerPath), options: .atomic)
}

func removeTakeMarker() {
    try? FileManager.default.removeItem(atPath: takeMarkerPath)
}

/// run/hold (VoiceCore's QueueHold): the queue waits `seconds` from now, written by stopSpeech() for
/// every press that stops speech and by Select's switches before they say the new voice or persona.
/// Atomic, as the marker.
let queueHoldPath = "\(run)/hold"

func writeQueueHold(seconds: Double) {
    let hold = QueueHold(pid: getpid(), until: Date().timeIntervalSince1970 + seconds)
    try? hold.encoded().write(to: URL(fileURLWithPath: queueHoldPath), options: .atomic)
}

func removeQueueHold() {
    try? FileManager.default.removeItem(atPath: queueHoldPath)
}
