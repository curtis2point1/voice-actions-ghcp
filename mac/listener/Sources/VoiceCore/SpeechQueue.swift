import Foundation

/// run/recording: the listener writes it while a take records or is being delivered (Controller.swift),
/// so the hooks' speech queue (bin/va-queue.sh) holds automatic speech (the Stop hook's summary or
/// tone, a permission request) until the take is over. JSON: `{"at": <epoch seconds>, "button": "A",
/// "pid": <va-listen's pid>}`; the zsh side reads only `pid`, with jq.
public struct RecordingMarker: Equatable, Sendable {
    public let pid: Int32
    public let button: Button
    public let at: Double

    public init(pid: Int32, button: Button, at: Double) {
        self.pid = pid; self.button = button; self.at = at
    }

    public func encoded() -> Data {
        let object: [String: Any] = ["pid": Int(pid), "button": button.rawValue, "at": at]
        return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
    }

    public static func parse(_ data: Data) -> RecordingMarker? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pid = object["pid"] as? Int, pid > 1,
              let button = (object["button"] as? String).flatMap(Button.init(rawValue:)),
              let at = object["at"] as? Double else { return nil }
        return RecordingMarker(pid: Int32(pid), button: button, at: at)
    }

    /// The liveness rule, which va-queue.sh's `vq_recording` follows: a marker counts only while its pid
    /// is a running listener, its `ps -o command=` naming build/release/va-listen (nil: no such
    /// process). So a crashed listener's marker, or one whose pid was reused, never holds speech.
    public static func isLive(command: String?) -> Bool {
        command?.contains("build/release/va-listen") ?? false
    }
}

/// run/hold: written by the listener's stopSpeech(), for every press that stops speech, so the speech
/// queue doesn't start automatic speech in the moment before that press's own speech (a tab's name,
/// a replay, a reply) has launched. JSON: `{"pid": <va-listen's pid>, "until": <epoch seconds>}`. A
/// sibling of run/recording: live while its pid is a running listener, as `RecordingMarker.isLive`,
/// and until `until`. va-queue.sh's `vq_hold` follows the same rule.
public struct QueueHold: Equatable, Sendable {
    public let pid: Int32
    public let until: Double

    public init(pid: Int32, until: Double) {
        self.pid = pid; self.until = until
    }

    public func encoded() -> Data {
        let object: [String: Any] = ["pid": Int(pid), "until": until]
        return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
    }

    public static func parse(_ data: Data) -> QueueHold? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pid = object["pid"] as? Int, pid > 1,
              let until = (object["until"] as? NSNumber)?.doubleValue else { return nil }
        return QueueHold(pid: Int32(pid), until: until)
    }

    /// `command` is the pid's `ps -o command=` (nil: no such process); `now` in epoch seconds.
    public func isLive(command: String?, now: Double) -> Bool {
        now < until && RecordingMarker.isLive(command: command)
    }
}

/// How long a press that stops speech holds the queue: longer than the slowest of the listener's own
/// speech to launch after it (a D-pad name after its lookups and `landingQuietPeriod`, a replay).
public let queueHoldSeconds = 1.5
