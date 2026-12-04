import Foundation
import VoiceCore

// One take's ElevenLabs Scribe Realtime session (specs/archive/mac-streaming-stt.md): a thin client on
// URLSessionWebSocketTask, with the decisions in VoiceCore's ScribeTake. va-record's reader thread hands
// each `pcm` line to `audio`, which only queues it, so nothing on the recording's path waits on the
// network (Decision 5). The session opens once the take counts (`open`), sends what was buffered at
// `session_started`, commits per the rule, sends the final commit once the recorder's stop has
// returned (`finish`), and `result` waits for the text within scribeFinalBudget of the release.

/// The engine, the model and the service's base URL, read at the listener's start (Q4: a restart
/// switches engines). `VA_SCRIBE_URL` is set only by the stub test.
let sttEngine = STTEngine(env["VA_STT_ENGINE"])
let scribeModel = env["VA_SCRIBE_MODEL"].flatMap { $0.isEmpty ? nil : $0 } ?? scribeDefaultModel
let scribeBase = env["VA_SCRIBE_URL"].flatMap { $0.isEmpty ? nil : $0 } ?? scribeDefaultBase

/// The ElevenLabs key, read at each take from `$HOME/.config/voice-actions/env` as va-speak reads it,
/// with HOME from the environment (Decision 14: Foundation's home directory ignores a test's HOME).
/// Never logged, never on a command line.
func scribeKey() -> String? {
    guard let home = env["HOME"], !home.isEmpty,
          let text = try? String(contentsOfFile: "\(home)/.config/voice-actions/env", encoding: .utf8) else { return nil }
    return keysFileValue(text, name: "ELEVENLABS_API_KEY")
}

final class ScribeSession: @unchecked Sendable {
    /// Sends, the socket and the buffer before `session_started`, in order.
    private let queue = DispatchQueue(label: "va-listen.scribe")
    /// Guards `state` and is signalled at each change, for `result`.
    private let condition = NSCondition()
    private var state = ScribeTake()
    private let pressedAt: Date
    // On `queue` only.
    private var session: URLSession?
    private var task: URLSessionWebSocketTask?
    private var waiting: [String] = []
    private var started = false, opened = false, closed = false
    private var keyterms: (terms: [String], dropped: [String]) = ([], [])
    /// Set once the URL is built with the keyterms: the count sent.
    private var keytermsSent: Int?

    /// A take pressed at `pressedAt`: the log's times count from it.
    init(pressedAt: Date) { self.pressedAt = pressedAt }

    private func now() -> Double { Date().timeIntervalSince(pressedAt) }

    private func update(_ change: (inout ScribeTake) -> Void) {
        condition.lock()
        change(&state)
        condition.broadcast()
        condition.unlock()
    }

    private func read<T>(_ value: (ScribeTake) -> T) -> T {
        condition.lock()
        defer { condition.unlock() }
        return value(state)
    }

    /// One `pcm` line's audio, from va-record's reader thread: queued, never waited on.
    func audio(_ base64: String) { queue.async { self.chunk(base64) } }

    private func chunk(_ base64: String) {
        guard !closed, let stats = scribeChunkStats(audioBase64: base64) else { return }
        var commit = false, failed = false
        update { take in
            failed = take.fallback != nil || take.cancelled
            if !failed { commit = take.chunk(seconds: stats.seconds, levelDB: stats.levelDB, at: now()) }
        }
        guard !failed else { return }
        send(scribeChunk(audioBase64: base64, commit: commit))
    }

    /// Before `session_started`, buffered; after it, sent at once.
    private func send(_ message: String) {
        guard started, let task else { return waiting.append(message) }
        task.send(.string(message)) { _ in }   // a failed send ends the receive too, which reports it
    }

    /// Opens the session: the take counts (Decision 8). Reads the key and the vocabulary now.
    func open() {
        queue.async { [self] in
            guard !opened, !closed else { return }
            opened = true
            update { $0.opened(at: now()) }
            guard let key = scribeKey() else { return update { $0.noKey() } }
            keyterms = scribeKeyterms(vocabularyNames((try? String(contentsOfFile: "\(mac)/vocabulary.txt", encoding: .utf8)) ?? ""))
            guard let url = scribeURL(base: scribeBase, model: scribeModel, keyterms: keyterms.terms) else {
                return update { $0.connectFailed("bad URL \(scribeBase)") }
            }
            keytermsSent = keyterms.terms.count
            var request = URLRequest(url: url)
            request.setValue(key, forHTTPHeaderField: "xi-api-key")
            let session = URLSession(configuration: .ephemeral)
            let task = session.webSocketTask(with: request)
            self.session = session
            self.task = task
            task.resume()
            receive(task)
            queue.asyncAfter(deadline: .now() + scribeStartLimit) { [self] in
                update { $0.check(at: now()) }
                if read({ $0.fallback }) != nil { closeSocket() }
            }
        }
    }

    private func receive(_ task: URLSessionWebSocketTask) {
        task.receive { [self] result in
            queue.async { [self] in
                guard self.task === task else { return }
                switch result {
                case .success(.string(let text)):
                    let message = parseScribeMessage(text)
                    update { $0.received(message, at: now()) }
                    if case .sessionStarted = message, !started {
                        started = true
                        let buffered = waiting
                        waiting = []
                        buffered.forEach(send)
                    }
                    if case .error = message { return closeSocket() }
                    receive(task)
                case .success:
                    receive(task)
                case .failure(let error):
                    let code = task.closeCode.rawValue
                    if code != 0 {
                        update { $0.closed(code: code) }
                    } else if !started {
                        update { $0.connectFailed(error.localizedDescription) }
                    } else {
                        update { $0.closed(code: 1006) }
                    }
                    closeSocket()
                }
            }
        }
    }

    /// The take was released at `releasedAt` and the recorder's stop has returned, so every chunk is
    /// queued: the budget counts from the release, and the final commit follows them (Decision 9).
    func finish(releasedAt: Date) {
        update { $0.released(at: releasedAt.timeIntervalSince(pressedAt)) }
        queue.async { [self] in
            var commit = false
            update { commit = $0.finalCommit(at: now()) }
            if commit { send(scribeChunk(audioBase64: "", commit: true)) }
        }
    }

    /// Waits until the text is complete, or Scribe has failed, or scribeFinalBudget has passed since
    /// the release (call after `finish`): the text, or why Whisper must run instead.
    func result() -> (text: String?, fallback: ScribeFallback?) {
        condition.lock()
        defer { condition.unlock() }
        let deadline = pressedAt.addingTimeInterval((state.releasedAt ?? now()) + scribeFinalBudget)
        while !state.isDecided {
            if !condition.wait(until: deadline) { state.check(at: now()) }
        }
        return state.isComplete ? (state.text, nil) : (nil, state.fallback)
    }

    /// The session's log fields (VoiceCore's ScribeTake.logFields), with the keyterms sent.
    var logFields: [String: Any] {
        var fields = read { $0.logFields }
        queue.sync {
            if let keytermsSent { fields["keyterms"] = keytermsSent }
            if keytermsSent != nil, !keyterms.dropped.isEmpty { fields["keyterms_dropped"] = keyterms.dropped }
        }
        return fields
    }

    /// Closes the session with no commit: the take is over, delivered or dropped. Nothing more is sent.
    func close() {
        update { $0.cancel() }   // at once: a chunk or final commit still queued sends nothing
        queue.async { [self] in
            closed = true
            waiting = []
            closeSocket()
        }
    }

    private func closeSocket() {
        task?.cancel(with: .normalClosure, reason: nil)
        session?.invalidateAndCancel()
        task = nil
        session = nil
    }
}
