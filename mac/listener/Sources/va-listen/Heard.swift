import Foundation
import VoiceCore

// A summary heard in part and then acted on shouldn't play again on the next visit to its tab
// (Curtis, 2026-11-13). Every press that stops speech notes which waiting summaries were heard
// (VoiceCore's heardWaiting: playing or paused, `heardSeconds` in); a prompt then sent to their tab
// deletes them. One that never started stays in run/waiting/, to be heard. Kept in memory: after a
// listener restart, a summary cut off before it is kept.

/// The waiting files heard in part, from any queue.
final class HeardSummaries: @unchecked Sendable {
    private let lock = NSLock()
    private var files = Set<String>()

    func note(_ heard: [String]) {
        lock.lock(); defer { lock.unlock() }
        files.formUnion(heard)
    }

    /// This session's heard files, forgotten as they are returned.
    func take(_ session: String) -> [String] {
        lock.lock(); defer { lock.unlock() }
        let taken = heardFiles(files, session: session)
        files.subtract(taken)
        return taken
    }
}

let heard = HeardSummaries()

/// From stopSpeech(), before it stops va-speak and removes run/paused.json: note the summary this
/// press cuts off, if it has been heard. run/playing.json counts only while its va-speak runs.
func noteHeard() {
    let playing = FileManager.default.contents(atPath: playingFile).flatMap { data in
        playingPid(data).flatMap { kill($0, 0) == 0 ? parsePlaying(data) : nil }
    }
    let paused = FileManager.default.contents(atPath: pausedFile).flatMap(parsePaused)
    heard.note(heardWaiting(playing: playing, paused: paused, now: Date().timeIntervalSince1970))
}

/// A prompt was sent to this session: its heard summaries go. Logs how many as `dropped_heard`.
/// It looks again first: B and X's holds don't stop speech, so a summary can still be playing or
/// paused here (a paused one can still be resumed with a B tap; only its waiting file goes).
func dropHeard(_ session: String, _ entry: inout [String: Any]) {
    noteHeard()
    let files = heard.take(session).filter { FileManager.default.fileExists(atPath: $0) }
    for file in files { try? FileManager.default.removeItem(atPath: file) }
    if !files.isEmpty { entry["dropped_heard"] = files.count }
}
