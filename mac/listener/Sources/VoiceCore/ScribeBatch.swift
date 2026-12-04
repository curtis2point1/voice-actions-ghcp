import Foundation

// ElevenLabs Scribe v3 batch at the desk (specs/scribe-stt.md step 6, Curtis's D18 to D22): after the
// release, the take's WAV goes to `POST /v1/speech-to-text` in one multipart request, and local Whisper
// runs instead on any failure (D20). The request and the parse follow the phone's (android/app/…/api/
// Scribe.kt and SpeechMarks.kt, confirmed against the real service in that spec's step 3): one repeated
// `keyterms` field per term, `tag_audio_events`, word timestamps, and `no_verbatim` off. The desk sends
// the PCM va-record writes, as `pcm_s16le_16`. These are the pure parts; va-listen's ScribeBatch.swift
// makes the call.

/// The service's base URL (`VA_SCRIBE_URL` overrides it, which only the stub test sets) and the model.
public let scribeBatchDefaultBase = "https://api.elevenlabs.io"
public let scribeBatchModel = "scribe_v3"

/// The request's URL on `base`: http or https only, else nil.
public func scribeBatchURL(base: String) -> URL? {
    let trimmed = base.hasSuffix("/") ? String(base.dropLast()) : base
    guard let url = URL(string: trimmed + "/v1/speech-to-text"), let scheme = url.scheme,
          ["http", "https"].contains(scheme), url.host != nil else { return nil }
    return url
}

/// Keyterms (the spec's D8): at most 100 (more adds a 20 s minimum billable duration per request),
/// each at most 50 characters and 5 words, none holding `< > { } [ ] \`. Realtime's limits are its own
/// (scribeKeyterms).
public let scribeBatchMaxKeyterms = 100
public let scribeBatchMaxKeytermLength = 50
public let scribeBatchMaxKeytermWords = 5
let scribeBatchBanned: Set<Character> = ["<", ">", "{", "}", "[", "]", "\\"]

/// vocabulary.txt's names as keyterms, in order, and the names left out, for the log's `keyterms_dropped`.
public func scribeBatchKeyterms(_ names: [String]) -> (terms: [String], dropped: [String]) {
    var terms: [String] = [], dropped: [String] = []
    for raw in names {
        let name = raw.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { continue }
        let ok = name.count <= scribeBatchMaxKeytermLength
            && name.split(whereSeparator: \.isWhitespace).count <= scribeBatchMaxKeytermWords
            && !name.contains(where: scribeBatchBanned.contains)
        if ok, terms.count < scribeBatchMaxKeyterms { terms.append(name) } else { dropped.append(name) }
    }
    return (terms, dropped)
}

/// The form's fields after the file, in order. Each is sent, since the docs give no defaults:
/// `tag_audio_events` for the laughs and sighs (D5), word timestamps for the pause marks (D4),
/// `no_verbatim` off (on, it drops the non-speech sounds too), and the PCM's format.
public func scribeBatchFields(terms: [String]) -> [(String, String)] {
    [("model_id", scribeBatchModel), ("tag_audio_events", "true"), ("timestamps_granularity", "word"),
     ("no_verbatim", "false"), ("file_format", "pcm_s16le_16"), ("language_code", "en")]
        + terms.map { ("keyterms", $0) }
}

/// The multipart body: the PCM as the `file` part, then the fields.
public func scribeBatchForm(pcm: Data, terms: [String], boundary: String) -> Data {
    var body = Data()
    func add(_ text: String) { body.append(Data(text.utf8)) }
    add("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"take.pcm\"\r\n")
    add("Content-Type: application/octet-stream\r\n\r\n")
    body.append(pcm)
    add("\r\n")
    for (name, value) in scribeBatchFields(terms: terms) {
        add("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n")
    }
    add("--\(boundary)--\r\n")
    return body
}

/// The PCM from its first sample that isn't an exact zero (Realtime's Decision 6: a Bluetooth
/// headset's lead-in is neither sent nor billed). Empty when every sample is zero.
public func pcmFromFirstSound(_ pcm: Data) -> Data {
    let bytes = [UInt8](pcm)
    var at = 0
    while at + 1 < bytes.count, bytes[at] == 0, bytes[at + 1] == 0 { at += 2 }
    return at + 1 < bytes.count ? Data(bytes[at..<(bytes.count - bytes.count % 2)]) : Data()
}

/// How long the call may take before Whisper runs instead: 4 s plus 0.05 s per second of audio.
/// The spec's step 3 measured a slowest 2.56 s on a 115 s take (9.75 s here); Whisper's desk median is
/// 1.2 s, so a hung call costs a few seconds more than Whisper alone. Tuned in use.
public func scribeBatchDeadline(audioSeconds: Double) -> Double { 4 + 0.05 * max(0, audioSeconds) }

// The marks (the spec's D4): a gap between two words of at least speechShortPauseS is a short pause,
// at least speechLongPauseS a long one. The reply side uses the same two tags for its own voice
// (shared/prompts/speech.md), so the line the agents get (hooks/context.sh) says these are the user's.
public let speechShortPauseS = 1.5
public let speechLongPauseS = 5.0
public let shortPauseMark = "[short pause]"
public let longPauseMark = "[long pause]"

/// The mark for a gap, or nil under speechShortPauseS.
public func pauseMark(gapSeconds: Double) -> String? {
    gapSeconds >= speechLongPauseS ? longPauseMark : gapSeconds >= speechShortPauseS ? shortPauseMark : nil
}

/// A sound tag as the model sees it (D5): as Scribe writes it ("[laughs]") when it has parentheses or
/// brackets, else wrapped as "(<event>)". Empty for an empty event.
public func speechEventTag(_ text: String) -> String {
    let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !t.isEmpty else { return "" }
    return t.contains(where: { "()[]".contains($0) }) ? t : "(\(t))"
}

/// One response's text and counts.
public struct ScribeBatchResult: Equatable, Sendable {
    public let text: String
    public let events: Int
    public let pauses: Int
    public let durationSeconds: Double?
    public let requestID: String?
}

/// A 200's body: the text built from `words[]` in order (a `word` as it is, a `spacing` as one space,
/// an `audio_event` as speechEventTag gives it), with a pause mark in front of a word whose gap from
/// the word before passes the thresholds; silence before the first word or after the last is not
/// marked. Without `words`, the response's `text`. Whitespace collapsed. Nil for a body that isn't a
/// JSON object.
public func parseScribeBatch(_ body: Data) -> ScribeBatchResult? {
    guard let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else { return nil }
    let duration = (object["audio_duration_secs"] as? NSNumber)?.doubleValue
    let requestID = object["transcription_id"] as? String
    let words = (object["words"] as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
    guard !words.isEmpty else {
        return ScribeBatchResult(text: collapseSpaces(object["text"] as? String ?? ""), events: 0, pauses: 0,
                                 durationSeconds: duration, requestID: requestID)
    }
    var out = "", events = 0, pauses = 0
    var lastEnd: Double?
    for word in words {
        let text = word["text"] as? String ?? ""
        switch word["type"] as? String {
        case "spacing":
            out += " "
        case "audio_event":
            let tag = speechEventTag(text)
            if !tag.isEmpty { events += 1; out += " \(tag) " }
        default:
            let start = (word["start"] as? NSNumber)?.doubleValue
            if let lastEnd, let start, let mark = pauseMark(gapSeconds: start - lastEnd) {
                out += " \(mark) "
                pauses += 1
            }
            if let end = (word["end"] as? NSNumber)?.doubleValue { lastEnd = end }
            out += text
        }
    }
    return ScribeBatchResult(text: collapseSpaces(out), events: events, pauses: pauses,
                             durationSeconds: duration, requestID: requestID)
}

/// An error body's `detail.status` (ElevenLabs' `{"detail":{"status":"invalid_api_key","message":…}}`),
/// for the log's `stt_fallback`; empty when there is none. Only the status code word: a message is
/// left out, so nothing of a request can reach the log.
public func scribeBatchErrorDetail(_ body: Data) -> String {
    guard let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
          let detail = object["detail"] as? [String: Any], let status = detail["status"] as? String else { return "" }
    return String(status.filter { $0.isLetter || $0.isNumber || $0 == "_" }.prefix(60))
}

/// Scribe's text as the desk delivers it (D7, D21): empty when cleanTranscript empties it (only tags,
/// marks or Whisper's silence phrases), else with its tags and marks kept and the names' casing fixed.
public func scribeBatchSpeech(_ text: String, names: [String]) -> String {
    cleanTranscript(text).isEmpty ? "" : fixNameCasing(collapseSpaces(text), names: names)
}

/// Whether a desk take's delivery keeps the tags and marks (step 6): A's prompts, to a tab or the
/// chat, keep them, and so does desk chat mode's Y, whose words go to the chat's control `name`,
/// where the chat's ConversationName strips them from the new conversation's name
/// (specs/chat-y-names-conversation.md; it was the conversation's first line until 2026-11-25).
/// Start's (its exact phrases, commands and router) and a tab-mode Y's (the new tab's name) get
/// cleanTranscript's strip, so "voice on" and the slash commands still match.
public func speechTagsKept(_ button: Button, chat: Bool) -> Bool {
    switch button {
    case .a: return true
    case .y: return chat
    default: return false
    }
}

// The markers between A's parts (D4, D21): graded by the wall-clock gap from one kept part's release
// to the next one's press, with the pause thresholds.
public let nextPartMarker = "[next part]"
public let nextPartShortMarker = "[next part, short pause]"
public let nextPartLongMarker = "[next part, long pause]"

public func partMarker(gapSeconds: Double) -> String {
    switch pauseMark(gapSeconds: gapSeconds) {
    case longPauseMark?: return nextPartLongMarker
    case shortPauseMark?: return nextPartShortMarker
    default: return nextPartMarker
    }
}

func collapseSpaces(_ text: String) -> String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
