import Foundation

// Permission requests that wait for a voice answer (specs/mac-copilot-cli.md, decision 10 and step
// 12). hooks/permission.sh writes one file per request, run/pending/<zmx session>/<nonce>.json, and
// waits for run/pending/<zmx session>/<nonce>.decision, which the listener writes on B or X. A request
// is never denied by the hook: with no answer it steps aside, and the agent's own dialog takes over.

/// One waiting request, as hooks/permission.sh writes it: `{nonce, session, text, at, pid, spoken}`.
/// `at` is the hook's start (EPOCHREALTIME), `pid` the hook's own process (a file whose hook has gone
/// is stale), and `spoken` false until the request has been said, by the hook or by a reminder.
public struct PermissionRequest: Equatable, Sendable {
    public let nonce: String
    public let session: String
    public let text: String
    public let at: Double
    public let pid: Int32
    public let spoken: Bool

    public init(nonce: String, session: String, text: String, at: Double, pid: Int32, spoken: Bool) {
        self.nonce = nonce; self.session = session; self.text = text; self.at = at; self.pid = pid; self.spoken = spoken
    }

    /// Nil unless it has a nonce, a session, the text and the hook's pid. A file without `spoken`
    /// counts as spoken.
    public static func parse(_ data: Data) -> PermissionRequest? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let nonce = object["nonce"] as? String, !nonce.isEmpty,
              let session = object["session"] as? String, !session.isEmpty,
              let text = object["text"] as? String, !text.isEmpty,
              let pid = object["pid"] as? Int, pid > 1 else { return nil }
        return PermissionRequest(nonce: nonce, session: session, text: text,
                                 at: (object["at"] as? NSNumber)?.doubleValue ?? 0, pid: Int32(pid),
                                 spoken: object["spoken"] as? Bool != false)
    }

    /// No hook lives longer than its 3600 s timeout, so an older file is a leftover (a hook ended by a
    /// signal before its trap ran), even if its pid has come back for another process.
    public static let maxAge = 3600.0

    /// Whether the file still stands for a waiting request: its hook's pid runs (`pidRuns`) and it is
    /// under `maxAge` seconds old at `now` (epoch seconds).
    public func isLive(pidRuns: Bool, now: Double) -> Bool { pidRuns && now - at < Self.maxAge }

    /// Oldest first, by the hook's start; ties by nonce, so the order is the same on every read.
    static func oldestFirst(_ a: PermissionRequest, _ b: PermissionRequest) -> Bool {
        a.at != b.at ? a.at < b.at : a.nonce < b.nonce
    }
}

/// The requests waiting in one tab (its zmx session), oldest first. None for no session.
public func requests(in session: String?, _ all: [PermissionRequest]) -> [PermissionRequest] {
    guard let session else { return [] }
    return all.filter { $0.session == session }.sorted(by: PermissionRequest.oldestFirst)
}

/// What B or X answers: the oldest request of the tab in front that has been spoken. Nil when there
/// is none: B and X then send their quick replies (each gives a reminder instead while one is unspoken).
public func requestToAnswer(front session: String?, _ all: [PermissionRequest]) -> PermissionRequest? {
    requests(in: session, all).first { $0.spoken }
}

/// The contents of run/pending/<session>/<nonce>.decision for a B (allow) or X (deny) hold; nil for
/// any other button (R allowed from 2026-11-12 to 2026-11-13, B before).
public func decisionData(for button: Button, request: PermissionRequest) -> Data? {
    guard button == .b || button == .x else { return nil }
    let answer = ["nonce": request.nonce, "decision": button == .b ? "allow" : "deny"]
    return try? JSONSerialization.data(withJSONObject: answer, options: [.sortedKeys])
}

/// What follows the tab's title in a request's text, as hooks/permission.sh writes it.
public let approvalPhrase = " requests approval for: "

/// What a press in a tab with waiting requests says instead of acting (A, Y, Start, an R hold, a
/// double tap, an L hold, and B or X with none spoken), and what landing on the tab adds after its
/// name: the oldest request, as the hook speaks it ("<title> requests approval for: … Hold B to allow,
/// X to deny.", the folder until the session has a title),
/// and how many more wait. Nil with none. `requests` is one tab's, oldest first (`requests(in:)`).
public func requestReminder(_ requests: [PermissionRequest]) -> String? {
    guard let oldest = requests.first else { return nil }
    switch requests.count {
    case 1: return oldest.text
    case 2: return "\(oldest.text) 1 more request waits."
    default: return "\(oldest.text) \(requests.count - 1) more requests wait."
    }
}

/// L's keys for the tabs with waiting requests: each session's oldest request (its hook's start), the
/// one landing on the tab says and B and X then answer (newest until 2026-11-14, when L's order became
/// oldest first). A later request in the same tab leaves the key as it is.
public func requestKeys(_ all: [PermissionRequest]) -> [String: Double] {
    var keys: [String: Double] = [:]
    for request in all { keys[request.session] = min(keys[request.session] ?? .infinity, request.at) }
    return keys
}

/// Replaces the file at `path` with `contents` in one step, only if it is still there: the contents
/// go in a temporary file beside it (`<path>.<pid>`, not read as a request), which is swapped with
/// it (renamex_np's RENAME_SWAP fails when `path` is gone), then removed. So a request file its hook
/// has just removed is never written back. Returns whether it was replaced.
@discardableResult
public func replaceIfPresent(_ path: String, with contents: Data) -> Bool {
    let temporary = "\(path).\(getpid())"
    guard FileManager.default.createFile(atPath: temporary, contents: contents) else { return false }
    let swapped = renamex_np(temporary, path, UInt32(RENAME_SWAP)) == 0
    try? FileManager.default.removeItem(atPath: temporary)   // the old contents, or the unswapped new ones
    return swapped
}
