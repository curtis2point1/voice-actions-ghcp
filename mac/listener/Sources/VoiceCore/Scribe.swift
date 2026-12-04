import Foundation

// Streaming transcription with ElevenLabs Scribe Realtime (specs/archive/mac-streaming-stt.md): va-record
// prints each tap buffer's samples as a `pcm` line while the button is held, the listener streams them
// over one WebSocket session per take, and the text is ready about 0.1 s after the release. Local
// Whisper stays the fallback, and the default engine. These are the pure parts: the engine switch, the
// session's URL and messages, the commit rule, and one take's state (ScribeTake).

/// Which engine transcribes the desk's takes: `VA_STT_ENGINE` in config.sh, read at the listener's
/// start: `whisper` (the shared default: local, on this Mac), `scribe`
/// (Scribe Realtime, streamed during the hold) or `scribe-batch` (Scribe v3 batch after the release,
/// with tags and pause marks, specs/scribe-stt.md step 6; ScribeBatch.swift). Anything else, or
/// nothing, is `whisper`.
public enum STTEngine: String, Equatable, Sendable {
    case whisper, scribe
    case scribeBatch = "scribe-batch"
    public init(_ value: String?) {
        self = value.flatMap { STTEngine(rawValue: $0.trimmingCharacters(in: .whitespaces).lowercased()) } ?? .whisper
    }
    /// Whether takes stream to Scribe (Realtime only: the batch engine records as Whisper does).
    public var streams: Bool { self == .scribe }
    /// Whether the text carries Scribe's sound tags and pause marks, and a draft its part markers
    /// (specs/scribe-stt.md D21): the batch engine only, so Whisper's prompts are unchanged.
    public var marks: Bool { self == .scribeBatch }
}

/// The service's base URL (`VA_SCRIBE_URL`, which only the stub test sets) and the model
/// (`VA_SCRIBE_MODEL` in config.sh; Q2: v3 Live).
public let scribeDefaultBase = "wss://api.elevenlabs.io"
public let scribeDefaultModel = "scribe_v3_live"
/// The PCM format va-record streams: 16 kHz mono 16-bit little-endian.
public let scribeSampleRate = 16000
/// Keyterms: up to 50, each at most 20 characters (the API's limits).
public let scribeMaxKeyterms = 50
public let scribeMaxKeytermLength = 20
/// How long after the release the final text must be complete before Whisper runs instead
/// (Decision 10: measured 85 to 151 ms after the last commit at real pace; Whisper's median is 1.2 s).
public let scribeFinalBudget = 1.5
/// How long after opening the session `session_started` may take (Decision 11).
public let scribeStartLimit = 3.0
/// The commit rule (Decision 9): once this much audio is uncommitted, commit at the first chunk
/// under silenceLevelDB, and at scribeCommitForced regardless. The server commits by itself after
/// about 36 s; committing first keeps every `committed_transcript` an answer to a commit sent.
public let scribeCommitAfter = 20.0
public let scribeCommitForced = 30.0

/// The session's URL: `/v1/speech-to-text/realtime` on `base`, with a manual commit strategy and
/// one `keyterms` parameter per term, each value percent-encoded. Nil for a base that isn't a URL.
public func scribeURL(base: String, model: String, keyterms: [String]) -> URL? {
    var allowed = CharacterSet.alphanumerics.intersection(CharacterSet(charactersIn: Unicode.Scalar(0)..<Unicode.Scalar(128)))
    allowed.insert(charactersIn: "-._~")
    func encode(_ value: String) -> String { value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "" }
    let query = [("model_id", model), ("audio_format", "pcm_\(scribeSampleRate)"), ("language_code", "en"),
                 ("commit_strategy", "manual")] + keyterms.map { ("keyterms", $0) }
    let trimmed = base.hasSuffix("/") ? String(base.dropLast()) : base
    let text = trimmed + "/v1/speech-to-text/realtime?" + query.map { "\($0.0)=\(encode($0.1))" }.joined(separator: "&")
    guard let url = URL(string: text), let scheme = url.scheme, ["ws", "wss"].contains(scheme) else { return nil }
    return url
}

/// The keyterms sent with every take: the names in vocabulary.txt (vocabularyNames, in its order),
/// within the API's limits. A name over 20 characters, or past the 50th, is dropped and listed, for
/// the log's `keyterms_dropped`.
public func scribeKeyterms(_ names: [String]) -> (terms: [String], dropped: [String]) {
    var terms: [String] = [], dropped: [String] = []
    for name in names {
        if name.count > scribeMaxKeytermLength || terms.count >= scribeMaxKeyterms { dropped.append(name) } else { terms.append(name) }
    }
    return (terms, dropped)
}

/// One `input_audio_chunk` message: the base64 of 16 kHz mono 16-bit PCM, as va-record's `pcm` line
/// carries it, and whether it commits. The final commit is a chunk with empty audio and `commit` true.
public func scribeChunk(audioBase64: String, commit: Bool) -> String {
    let object: [String: Any] = ["message_type": "input_audio_chunk", "audio_base_64": audioBase64,
                                 "commit": commit, "sample_rate": scribeSampleRate]
    let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
    return String(decoding: data, as: UTF8.self)
}

/// The error message types the server sends before it closes (the event reference, 2026-11-16).
public let scribeErrorTypes: Set<String> = [
    "error", "auth_error", "quota_exceeded", "commit_throttled", "unaccepted_terms", "rate_limited",
    "queue_overflow", "resource_exhausted", "session_time_limit_exceeded", "input_error", "invalid_request",
    "chunk_size_exceeded", "insufficient_audio_activity", "transcriber_error",
]

/// One message from the server.
public enum ScribeMessage: Equatable, Sendable {
    case sessionStarted(id: String)
    case partial(text: String)
    case committed(text: String)
    /// A documented error type, or any other message type carrying `error`.
    case error(type: String, message: String)
    /// Anything else (its message type, or "" for a line that isn't a JSON object).
    case other(String)
}

public func parseScribeMessage(_ text: String) -> ScribeMessage {
    guard let object = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] else { return .other("") }
    let type = object["message_type"] as? String ?? ""
    let errorText = (object["error"] as? String) ?? (object["message"] as? String)
    switch type {
    case "session_started": return .sessionStarted(id: object["session_id"] as? String ?? "")
    case "partial_transcript": return .partial(text: object["text"] as? String ?? "")
    case "committed_transcript": return .committed(text: object["text"] as? String ?? "")
    default:
        if scribeErrorTypes.contains(type) || object["error"] != nil {
            return .error(type: type, message: errorText ?? "")
        }
        return .other(type)
    }
}

/// The commit rule (Decision 9), for a chunk about to be sent: `uncommittedSeconds` counts the audio
/// sent since the last commit, this chunk included. Commits at the first quiet chunk (under
/// silenceLevelDB) once scribeCommitAfter is reached, and at scribeCommitForced regardless: fixed
/// commits split words, commits at a pause lost nothing (Measured).
public func scribeCommitDue(uncommittedSeconds: Double, chunkLevelDB: Double) -> Bool {
    if uncommittedSeconds >= scribeCommitForced { return true }
    return uncommittedSeconds >= scribeCommitAfter && chunkLevelDB < silenceLevelDB
}

/// The length and level of one chunk of 16 kHz mono 16-bit little-endian PCM given as base64 (a
/// `pcm` line's), worked out from its sample count (a tap buffer's length varies with the input's
/// rate). Nil when it isn't base64 of whole samples.
public func scribeChunkStats(audioBase64: String) -> (seconds: Double, levelDB: Double)? {
    guard let data = Data(base64Encoded: audioBase64), data.count % 2 == 0 else { return nil }
    return pcmStats(data)
}

/// The length and level of 16 kHz mono 16-bit little-endian PCM.
public func pcmStats(_ data: Data) -> (seconds: Double, levelDB: Double) {
    let count = data.count / 2
    guard count > 0 else { return (0, levelDB(0)) }
    var sum = 0.0
    data.withUnsafeBytes { raw in
        for i in 0..<count {
            let sample = Double(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: i * 2, as: Int16.self))) / 32768
            sum += sample * sample
        }
    }
    return (Double(count) / Double(scribeSampleRate), levelDB(Float((sum / Double(count)).squareRoot())))
}

/// Float samples (from -1 to 1) as 16-bit little-endian PCM, clipped: va-record's `pcm` lines.
public func pcm16(_ samples: UnsafeBufferPointer<Float>) -> Data {
    var data = Data(capacity: samples.count * 2)
    for sample in samples {
        let value = Int16((max(-1, min(1, sample)) * 32767).rounded()).littleEndian
        withUnsafeBytes(of: value) { data.append(contentsOf: $0) }
    }
    return data
}

/// The PCM of a WAV file that is 16 kHz mono 16-bit (`say -o … --data-format=LEI16@16000`, or a
/// take), for `va-listen --transcribe`. Nil for anything else.
public func wavPCM16k(_ data: Data) -> Data? {
    let bytes = [UInt8](data)
    func u32(_ at: Int) -> Int { Int(bytes[at]) | Int(bytes[at + 1]) << 8 | Int(bytes[at + 2]) << 16 | Int(bytes[at + 3]) << 24 }
    func u16(_ at: Int) -> Int { Int(bytes[at]) | Int(bytes[at + 1]) << 8 }
    guard bytes.count >= 12, String(decoding: bytes[0..<4], as: UTF8.self) == "RIFF",
          String(decoding: bytes[8..<12], as: UTF8.self) == "WAVE" else { return nil }
    var at = 12, formatOK = false
    while at + 8 <= bytes.count {
        let id = String(decoding: bytes[at..<at + 4], as: UTF8.self), size = u32(at + 4), body = at + 8
        if id == "fmt ", body + 16 <= bytes.count {
            formatOK = u16(body) == 1 && u16(body + 2) == 1 && u32(body + 4) == scribeSampleRate && u16(body + 14) == 16
        } else if id == "data" {
            guard formatOK else { return nil }
            return Data(bytes[body..<min(bytes.count, body + size)])
        }
        at = body + size + (size % 2)
    }
    return nil
}

/// A file's PCM cut into chunks of `samples` samples, for `va-listen --transcribe` to send as a live
/// take does: from the first chunk with a sample that isn't an exact zero (Decision 6: a headset's
/// lead-in is neither sent nor billed).
public func pcmChunks(_ pcm: Data, samples: Int) -> [Data] {
    let size = samples * 2
    var chunks: [Data] = []
    var start = pcm.startIndex
    var found = false
    while start < pcm.endIndex {
        let end = min(pcm.endIndex, start + size)
        let chunk = pcm[start..<end]
        if !found { found = chunk.contains { $0 != 0 } }
        if found { chunks.append(Data(chunk)) }
        start = end
    }
    return chunks
}

/// Why a take that was meant to be Scribe's went to Whisper (`stt_fallback` in listener.log).
public enum ScribeFallback: Equatable, Sendable {
    case noKey
    case connect(String)
    case noSession
    case server(type: String, message: String)
    case closed(Int)
    /// The budget passed; `sessionStarted` false when `session_started` never came either.
    case finalTimeout(sessionStarted: Bool)
    /// No audio was sent for a take that wasn't silent (no `pcm` line reached the client).
    case noAudio
    // The batch engine's (ScribeBatch.swift), beside noKey and connect: a status other than 200 (with
    // the body's `detail.status` when it has one), no answer within scribeBatchDeadline, a 200 that
    // isn't Scribe's JSON, and a WAV that isn't 16 kHz mono 16-bit or holds no sound.
    case http(status: Int, detail: String)
    case timeout
    case badResponse
    case badAudio

    public var reason: String {
        switch self {
        case .noKey: return "no key"
        case let .connect(error): return "connect: \(error)"
        case .noSession: return "no session in \(Int(scribeStartLimit)) s"
        case let .server(type, message): return "server: \(type): \(message.prefix(200))"
        case let .closed(code): return "closed: \(code)"
        case let .finalTimeout(started): return started ? "final timeout" : "final timeout (no session)"
        case .noAudio: return "no audio sent"
        case let .http(status, detail): return detail.isEmpty ? "http \(status)" : "http \(status): \(detail.prefix(100))"
        case .timeout: return "timeout"
        case .badResponse: return "bad response"
        case .badAudio: return "bad audio"
        }
    }
}

/// One take's Scribe session, fed every event in order, with its times in seconds from the take's
/// press. It says when a chunk commits (scribeCommitDue), whether a final commit is due after the
/// stop, when the text is complete (every commit sent has its `committed_transcript`, after the final
/// step), the text, and the fallback, if any (Decision 11).
public struct ScribeTake: Equatable, Sendable {
    public private(set) var openedAt: Double?
    public private(set) var sessionID: String?
    public private(set) var sessionAt: Double?
    /// Seconds of audio sent (queued to send), in all and since the last commit, and the chunks since it.
    public private(set) var sentSeconds = 0.0
    public private(set) var uncommittedSeconds = 0.0
    public private(set) var chunksSinceCommit = 0
    public private(set) var commitsSent = 0
    public private(set) var lastCommitAt: Double?
    /// The final commit's time, when one was sent.
    public private(set) var finalCommitAt: Double?
    /// Every `committed_transcript`, empty ones included, and when the last came.
    public private(set) var segments: [String] = []
    public private(set) var lastCommittedAt: Double?
    public private(set) var releasedAt: Double?
    /// Set once the stop has returned and the final commit (if any) is sent.
    public private(set) var finalDone = false
    public private(set) var fallback: ScribeFallback?
    /// The take ended without a delivery (silent, short, dropped, lost): nothing more is sent.
    public private(set) var cancelled = false
    public init() {}

    /// A silent, short, dropped or lost take closes its session (Decision 12): no chunk and no final
    /// commit after it.
    public mutating func cancel() { cancelled = true }

    /// Every commit sent has its answer, after the final step, with no failure. With a final commit,
    /// the last answer must also have come after it: a commit the server made by itself would
    /// otherwise stand in for the final one's answer and lose the take's end. A count that never
    /// matches again goes to Whisper at the budget.
    public var isComplete: Bool {
        guard fallback == nil, finalDone, segments.count == commitsSent else { return false }
        guard let finalCommitAt else { return true }
        return (lastCommittedAt ?? -.infinity) >= finalCommitAt
    }
    /// Complete or failed: the delivery can go on.
    public var isDecided: Bool { isComplete || fallback != nil }
    /// The committed segments joined with a space, empty ones skipped.
    public var text: String {
        segments.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: " ")
    }

    private mutating func fail(_ reason: ScribeFallback) { if !isDecided { fallback = reason } }

    /// The session is being opened (the take counts).
    public mutating func opened(at: Double) { if openedAt == nil { openedAt = at } }
    public mutating func noKey() { fail(.noKey) }
    public mutating func connectFailed(_ error: String) { fail(.connect(error)) }

    /// A chunk of `seconds` audio at `levelDB` is about to be sent, at `at`: returns whether it commits.
    public mutating func chunk(seconds: Double, levelDB: Double, at: Double? = nil) -> Bool {
        guard !cancelled else { return false }
        sentSeconds += seconds
        uncommittedSeconds += seconds
        chunksSinceCommit += 1
        guard scribeCommitDue(uncommittedSeconds: uncommittedSeconds, chunkLevelDB: levelDB) else { return false }
        commitSent(at: at)
        return true
    }

    private mutating func commitSent(at: Double?) {
        commitsSent += 1
        uncommittedSeconds = 0
        chunksSinceCommit = 0
        if let at { lastCommitAt = at }
    }

    /// The release (or a file's last chunk): the budget counts from here.
    public mutating func released(at: Double) { if releasedAt == nil { releasedAt = at } }

    /// The stop has returned, so every chunk is in: returns whether a final commit (a chunk with empty
    /// audio) is sent. None when no chunk was sent since the last commit (a commit with no audio is
    /// untried); a take that sent no audio at all falls back.
    public mutating func finalCommit(at: Double) -> Bool {
        guard !finalDone, !cancelled else { return false }
        if sentSeconds == 0 { fail(.noAudio) }
        finalDone = true
        guard fallback == nil, chunksSinceCommit > 0 else { return false }
        commitSent(at: at)
        finalCommitAt = at
        return true
    }

    public mutating func received(_ message: ScribeMessage, at: Double) {
        switch message {
        case let .sessionStarted(id):
            if sessionAt == nil { sessionID = id; sessionAt = at }
        case let .committed(text):
            guard !isDecided else { return }
            segments.append(text)
            lastCommittedAt = at
        case let .error(type, message):
            fail(.server(type: type, message: message))
        case .partial, .other:
            break
        }
    }

    /// The socket closed (by the server, or failing): a fallback unless the text is complete.
    public mutating func closed(code: Int) {
        if sessionAt == nil, openedAt != nil, code != 1000 { return fail(.connect("closed \(code) before session_started")) }
        fail(.closed(code))
    }

    /// The time limits, checked at `at`: no `session_started` within scribeStartLimit of opening, or
    /// the text not complete within scribeFinalBudget of the release.
    public mutating func check(at: Double) {
        if let releasedAt, at - releasedAt >= scribeFinalBudget, !isComplete {
            return fail(.finalTimeout(sessionStarted: sessionAt != nil))
        }
        if let openedAt, sessionAt == nil, at - openedAt >= scribeStartLimit { fail(.noSession) }
    }

    /// The session's listener.log fields (Step 4): `scribe_session`, `scribe_open_ms` (press to
    /// `session_started`), `scribe_sent_s`, `scribe_commits`, `scribe_final_ms` (the last commit sent to
    /// the last `committed_transcript`, when the text completed).
    public var logFields: [String: Any] {
        func ms(_ s: Double) -> Int { Int((s * 1000).rounded()) }
        var fields: [String: Any] = ["scribe_sent_s": (sentSeconds * 100).rounded() / 100, "scribe_commits": commitsSent]
        if let sessionID { fields["scribe_session"] = sessionID }
        if let sessionAt { fields["scribe_open_ms"] = ms(sessionAt) }
        if isComplete, let lastCommitAt, let lastCommittedAt { fields["scribe_final_ms"] = ms(lastCommittedAt - lastCommitAt) }
        return fields
    }
}

/// Whether a released take that counts sends its final commit (`finish`) rather than closing its
/// session with no commit: a take under silenceLevelDB is never transcribed (Decision 12), so its
/// session closes at the release, before any final commit is queued.
public func scribeFinishesAtRelease(level: Float) -> Bool { !isSilent(level: level) }

/// va-record's arguments for a take: `--stream` only when the engine streams, so with Whisper it runs
/// exactly as before.
public func recorderArguments(wav: String, engine: STTEngine) -> [String] {
    engine.streams ? ["--stream", wav] : [wav]
}

/// A value from the keys file's text (`NAME=value` lines, as va-speak reads them): the text after the
/// first `=` of the first line for `name`, trimmed; nil when there is none or it is empty.
public func keysFileValue(_ text: String, name: String) -> String? {
    for line in text.split(whereSeparator: \.isNewline) where line.hasPrefix("\(name)=") {
        let value = line.dropFirst(name.count + 1).trimmingCharacters(in: .whitespaces)
        return value.isEmpty ? nil : value
    }
    return nil
}

/// The STT fields every transcribed take's line gets (Step 4): `date`, `stt` (whose text was
/// delivered), `stt_engine` (the configured one), `stt_ms` (release to the text being ready) and
/// `stt_fallback` when Scribe was meant to deliver and Whisper did.
public func sttFields(date: String, delivered: STTEngine, engine: STTEngine, sttMS: Int,
                      fallback: ScribeFallback?) -> [String: Any] {
    var fields: [String: Any] = ["date": date, "stt": delivered.rawValue, "stt_engine": engine.rawValue, "stt_ms": sttMS]
    if let fallback { fields["stt_fallback"] = fallback.reason }
    return fields
}
