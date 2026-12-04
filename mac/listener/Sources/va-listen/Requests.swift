import Foundation
import VoiceCore

// The permission requests waiting for a voice answer, one file per request that hooks/permission.sh
// writes: run/pending/<zmx session>/<nonce>.json. B or X answers with <nonce>.decision beside it.
// VoiceCore's Permission.swift decides which one, and what a reminder says.

var pendingDir: String { "\(run)/pending" }

func requestFile(_ request: PermissionRequest, _ suffix: String = "json") -> String {
    "\(pendingDir)/\(request.session)/\(request.nonce).\(suffix)"
}

/// Every waiting request whose hook still runs, in any tab. A file whose hook has gone (ended before
/// its EXIT trap ran) or that is past PermissionRequest.maxAge is stale and left out; the next request
/// in that tab removes it.
func waitingRequests() -> [PermissionRequest] {
    let files = FileManager.default
    let now = Date().timeIntervalSince1970
    var result: [PermissionRequest] = []
    for session in (try? files.contentsOfDirectory(atPath: pendingDir)) ?? [] {
        let dir = "\(pendingDir)/\(session)"
        for name in (try? files.contentsOfDirectory(atPath: dir)) ?? [] where name.hasSuffix(".json") {
            guard let data = files.contents(atPath: "\(dir)/\(name)"), let request = PermissionRequest.parse(data),
                  request.session == session,
                  request.isLive(pidRuns: kill(request.pid, 0) == 0 || errno == EPERM, now: now) else { continue }
            result.append(request)
        }
    }
    return result
}

/// A press in a tab with a waiting request says the request instead of acting (A, Y, Start, an R
/// hold, a double tap, an L hold, and B or X with none spoken): the oldest one, which is then
/// spoken, so B and X answer it: once va-speak plays it, or in Mac mode once the phone starts saying
/// it (markSpokenWhenSaid).
/// Returns whether it did.
func remindInstead(_ session: String, _ entry: inout [String: Any]) -> Bool {
    let waiting = requests(in: session, waitingRequests())
    guard let reminder = requestReminder(waiting) else { return false }
    let mark = markSpokenWhenSaid(waiting[0])
    entry["session"] = session
    entry["requests"] = waiting.count
    entry["said"] = reminder
    say(reminder, spokenMark: mark)
    return true
}
