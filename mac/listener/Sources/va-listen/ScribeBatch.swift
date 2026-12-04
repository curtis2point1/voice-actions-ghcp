import Foundation
import VoiceCore

// ElevenLabs Scribe v3 batch (specs/scribe-stt.md step 6): with VA_STT_ENGINE=scribe-batch, the take's
// WAV goes to the service after the release in one multipart POST, on `work` where `transcript` runs,
// and Whisper runs instead on any failure (D20). The request, the parse and the rules are VoiceCore's
// (ScribeBatch.swift); this is the call. The key is read at each take (scribeKey, as Realtime's) and
// sent only in the `xi-api-key` header: never logged, never on a command line.

/// The service's base URL: `VA_SCRIBE_URL`, which only the stub test sets, or ElevenLabs'.
let scribeBatchBase = env["VA_SCRIBE_URL"].flatMap { $0.isEmpty ? nil : $0 } ?? scribeBatchDefaultBase

/// The take's text from Scribe v3 batch, tags and marks in (the empty rule and the casing are the
/// caller's), or why Whisper must run. Adds `audio_s`, `keyterms`, `keyterms_dropped` (only when any
/// were), `scribe_ms` (the call), `stt_events`, `stt_pauses` and `scribe_request_id`.
func scribeBatchTranscript(wav: String, names: [String], _ entry: inout [String: Any]) -> (text: String?, fallback: ScribeFallback?) {
    guard let key = scribeKey() else { return (nil, .noKey) }
    guard let data = FileManager.default.contents(atPath: wav), let whole = wavPCM16k(data) else { return (nil, .badAudio) }
    let pcm = pcmFromFirstSound(whole)
    guard !pcm.isEmpty else { return (nil, .badAudio) }
    let seconds = Double(pcm.count / 2) / Double(scribeSampleRate)
    entry["audio_s"] = (seconds * 100).rounded() / 100
    let keyterms = scribeBatchKeyterms(names)
    entry["keyterms"] = keyterms.terms.count
    if !keyterms.dropped.isEmpty { entry["keyterms_dropped"] = keyterms.dropped }
    guard let url = scribeBatchURL(base: scribeBatchBase) else { return (nil, .connect("bad URL \(scribeBatchBase)")) }

    let deadline = scribeBatchDeadline(audioSeconds: seconds)
    let boundary = "va-listen-\(UUID().uuidString)"
    var request = URLRequest(url: url, timeoutInterval: deadline)
    request.httpMethod = "POST"
    request.setValue(key, forHTTPHeaderField: "xi-api-key")
    request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
    let config = URLSessionConfiguration.ephemeral   // no disk cache or cookie store for a keyed request
    config.timeoutIntervalForRequest = deadline
    config.timeoutIntervalForResource = deadline
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }

    final class Reply: @unchecked Sendable { var data: Data?, response: URLResponse?, error: Error? }
    let reply = Reply()
    let done = DispatchSemaphore(value: 0)
    let started = Date()
    let task = session.uploadTask(with: request, from: scribeBatchForm(pcm: pcm, terms: keyterms.terms, boundary: boundary)) {
        reply.data = $0; reply.response = $1; reply.error = $2
        done.signal()
    }
    task.resume()
    let timedOut = done.wait(timeout: .now() + deadline) == .timedOut
    entry["scribe_ms"] = milliseconds(since: started)
    if timedOut {
        task.cancel()
        return (nil, .timeout)
    }
    if let error = reply.error {
        // The error's code only: its description could name the URL, and nothing of the request is logged.
        guard let urlError = error as? URLError else { return (nil, .connect(String(describing: type(of: error)))) }
        return (nil, urlError.code == .timedOut ? .timeout : .connect("URLError \(urlError.code.rawValue)"))
    }
    let status = (reply.response as? HTTPURLResponse)?.statusCode ?? 0
    let body = reply.data ?? Data()
    guard status == 200 else { return (nil, .http(status: status, detail: scribeBatchErrorDetail(body))) }
    guard let result = parseScribeBatch(body) else { return (nil, .badResponse) }
    entry["stt_events"] = result.events
    entry["stt_pauses"] = result.pauses
    if let id = result.requestID { entry["scribe_request_id"] = id }
    return (result.text, nil)
}
