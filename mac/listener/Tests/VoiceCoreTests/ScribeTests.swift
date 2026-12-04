import Foundation
import Testing
@testable import VoiceCore

@Test func sttEngineFromItsSetting() {
    #expect(STTEngine("whisper") == .whisper)
    #expect(STTEngine("scribe") == .scribe)
    #expect(STTEngine(" Scribe ") == .scribe)
    #expect(STTEngine("compare") == .whisper)   // dropped (Decision 16)
    #expect(STTEngine("") == .whisper)
    #expect(STTEngine(nil) == .whisper)
    #expect(!STTEngine.whisper.streams)
    #expect(STTEngine.scribe.streams)
}

@Test func recorderStreamsOnlyForScribe() {
    #expect(recorderArguments(wav: "/r/take.wav", engine: .whisper) == ["/r/take.wav"])
    #expect(recorderArguments(wav: "/r/take.wav", engine: .scribe) == ["--stream", "/r/take.wav"])
}

@Test func scribeURLCarriesTheConfigAndEachKeyterm() throws {
    let url = try #require(scribeURL(base: "wss://api.elevenlabs.io", model: "scribe_v3_live",
                                     keyterms: ["Claude", "Eleven Labs", "a&b=c+d"]))
    #expect(url.absoluteString == "wss://api.elevenlabs.io/v1/speech-to-text/realtime?model_id=scribe_v3_live"
        + "&audio_format=pcm_16000&language_code=en&commit_strategy=manual"
        + "&keyterms=Claude&keyterms=Eleven%20Labs&keyterms=a%26b%3Dc%2Bd")
    let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
    #expect(items.filter { $0.name == "keyterms" }.map(\.value) == ["Claude", "Eleven Labs", "a&b=c+d"])
    #expect(scribeURL(base: "ws://127.0.0.1:5000/", model: "m", keyterms: [])?.absoluteString
        == "ws://127.0.0.1:5000/v1/speech-to-text/realtime?model_id=m&audio_format=pcm_16000&language_code=en&commit_strategy=manual")
    #expect(scribeURL(base: "https://api.elevenlabs.io", model: "m", keyterms: []) == nil)
    #expect(scribeURL(base: "not a url", model: "m", keyterms: []) == nil)
}

@Test func keytermsKeepTheVocabularyWithinTheLimits() {
    let file = """
    # names
    Claude: Cloud, Clod
    Supacode: Supercode
    AVeryLongNameOverTwentyChars: x
    Shokz
    """
    let names = vocabularyNames(file)
    let (terms, dropped) = scribeKeyterms(names)
    #expect(terms == ["Claude", "Supacode", "Shokz"])
    #expect(dropped == ["AVeryLongNameOverTwentyChars"])
    let twenty = String(repeating: "a", count: 20)
    #expect(scribeKeyterms([twenty]).terms == [twenty])
    let many = (1...55).map { "Name\($0)" }
    let capped = scribeKeyterms(many)
    #expect(capped.terms.count == 50)
    #expect(capped.terms.last == "Name50")
    #expect(capped.dropped == ["Name51", "Name52", "Name53", "Name54", "Name55"])
    #expect(scribeKeyterms([]) == ([], []))
}

@Test func chunkIsTheInputAudioChunkMessage() throws {
    let text = scribeChunk(audioBase64: "AAB/+w==", commit: false)
    #expect(text == #"{"audio_base_64":"AAB/+w==","commit":false,"message_type":"input_audio_chunk","sample_rate":16000}"#)
    let final = try #require(JSONSerialization.jsonObject(with: Data(scribeChunk(audioBase64: "", commit: true).utf8)) as? [String: Any])
    #expect(final["audio_base_64"] as? String == "")
    #expect(final["commit"] as? Bool == true)
}

@Test func serverMessagesAreParsed() {
    #expect(parseScribeMessage(#"{"message_type":"session_started","session_id":"abc","config":{"sample_rate":16000}}"#)
        == .sessionStarted(id: "abc"))
    #expect(parseScribeMessage(#"{"message_type":"partial_transcript","text":"hel"}"#) == .partial(text: "hel"))
    #expect(parseScribeMessage(#"{"message_type":"committed_transcript","text":"Hello there."}"#) == .committed(text: "Hello there."))
    #expect(parseScribeMessage(#"{"message_type":"committed_transcript","text":""}"#) == .committed(text: ""))
    for type in scribeErrorTypes.sorted() {
        #expect(parseScribeMessage(#"{"message_type":"\#(type)","error":"went wrong"}"#) == .error(type: type, message: "went wrong"))
    }
    #expect(scribeErrorTypes.count == 14)
    #expect(parseScribeMessage(#"{"message_type":"auth_error","message":"bad key"}"#) == .error(type: "auth_error", message: "bad key"))
    #expect(parseScribeMessage(#"{"message_type":"new_kind_of_failure","error":"x"}"#) == .error(type: "new_kind_of_failure", message: "x"))
    #expect(parseScribeMessage(#"{"message_type":"quota_exceeded"}"#) == .error(type: "quota_exceeded", message: ""))
    #expect(parseScribeMessage(#"{"message_type":"committed_transcript_with_timestamps","text":"x"}"#)
        == .other("committed_transcript_with_timestamps"))
    #expect(parseScribeMessage("not json") == .other(""))
}

@Test func commitRuleWaitsForAPauseAfterTwentySeconds() {
    #expect(!scribeCommitDue(uncommittedSeconds: 19.9, chunkLevelDB: -90))
    #expect(scribeCommitDue(uncommittedSeconds: 20, chunkLevelDB: -50.1))
    #expect(!scribeCommitDue(uncommittedSeconds: 25, chunkLevelDB: -50))   // not under the silence level
    #expect(!scribeCommitDue(uncommittedSeconds: 29.9, chunkLevelDB: -20))
    #expect(scribeCommitDue(uncommittedSeconds: 30, chunkLevelDB: -20))
}

@Test func chunkStatsFromTheSampleCount() throws {
    var loud = Data()
    for i in 0..<1600 { withUnsafeBytes(of: Int16(i % 2 == 0 ? 16384 : -16384).littleEndian) { loud.append(contentsOf: $0) } }
    let stats = try #require(scribeChunkStats(audioBase64: loud.base64EncodedString()))
    #expect(stats.seconds == 0.1)
    #expect(stats.levelDB == -6.0)
    let quiet = try #require(scribeChunkStats(audioBase64: Data(count: 8192).base64EncodedString()))
    #expect(quiet.seconds == 0.256)
    #expect(quiet.levelDB == -120)
    #expect(scribeChunkStats(audioBase64: "AAAA") == nil)   // three bytes: not whole samples
    #expect(scribeChunkStats(audioBase64: "!!") == nil)
}

@Test func pcm16ClipsAndIsLittleEndian() {
    let samples: [Float] = [0, 1, -1, 2, -2, 0.5]
    let data = samples.withUnsafeBufferPointer { pcm16($0) }
    let values = stride(from: 0, to: data.count, by: 2).map { Int16(data[$0]) | Int16(data[$0 + 1]) << 8 }
    #expect(values == [0, 32767, -32767, 32767, -32767, 16384])
}

/// A 16 kHz mono 16-bit WAV with an extra chunk before `data`, as `say -o` writes.
func scribeTestWAV(_ pcm: Data, rate: Int = 16000, channels: Int = 1) -> Data {
    func le32(_ v: Int) -> [UInt8] { [UInt8(v & 0xff), UInt8(v >> 8 & 0xff), UInt8(v >> 16 & 0xff), UInt8(v >> 24 & 0xff)] }
    func le16(_ v: Int) -> [UInt8] { [UInt8(v & 0xff), UInt8(v >> 8 & 0xff)] }
    var body: [UInt8] = Array("WAVE".utf8)
    body += Array("fmt ".utf8) + le32(16) + le16(1) + le16(channels) + le32(rate) + le32(rate * 2 * channels) + le16(2 * channels) + le16(16)
    body += Array("FLLR".utf8) + le32(3) + [0, 0, 0, 0]   // odd size, padded
    body += Array("data".utf8) + le32(pcm.count) + Array(pcm)
    return Data(Array("RIFF".utf8) + le32(body.count) + body)
}

@Test func wavPCMOnlyFromSixteenKilohertzMono() {
    let pcm = Data([1, 0, 2, 0, 3, 0])
    #expect(wavPCM16k(scribeTestWAV(pcm)) == pcm)
    #expect(wavPCM16k(scribeTestWAV(pcm, rate: 48000)) == nil)
    #expect(wavPCM16k(scribeTestWAV(pcm, channels: 2)) == nil)
    #expect(wavPCM16k(Data("not a wav".utf8)) == nil)
}

@Test func fileChunksStartAtTheFirstSoundAndKeepTheRest() {
    let pcm = Data(count: 8) + Data([0, 0, 5, 0]) + Data(count: 10)
    let chunks = pcmChunks(pcm, samples: 2)   // 4 bytes each
    #expect(chunks == [Data([0, 0, 5, 0]), Data(count: 4), Data(count: 4), Data(count: 2)])
    #expect(pcmChunks(Data(count: 16), samples: 2).isEmpty)
}

@Test func keysFileValueAsVaSpeakReadsIt() {
    let text = "GROQ_API_KEY=g\nELEVENLABS_API_KEY= sk_one \nELEVENLABS_API_KEY=second\n"
    #expect(keysFileValue(text, name: "ELEVENLABS_API_KEY") == "sk_one")
    #expect(keysFileValue("ELEVENLABS_API_KEY=\n", name: "ELEVENLABS_API_KEY") == nil)
    #expect(keysFileValue("XELEVENLABS_API_KEY=a\n", name: "ELEVENLABS_API_KEY") == nil)
    #expect(keysFileValue("", name: "ELEVENLABS_API_KEY") == nil)
}

// One take, as the client feeds it: times in seconds from the press.

@Test func normalTakeCompletesAtTheFinalCommitsAnswer() {
    var take = ScribeTake()
    take.opened(at: 0.3)
    do { let r = take.chunk(seconds: 0.256, levelDB: -30); #expect(!r) }   // buffered before session_started
    take.received(.sessionStarted(id: "s1"), at: 0.7)
    take.received(.partial(text: "hel"), at: 1.0)
    do { let r = take.chunk(seconds: 0.256, levelDB: -30); #expect(!r) }
    take.released(at: 2.0)
    #expect(!take.isDecided)
    do { let r = take.finalCommit(at: 2.1); #expect(r) }
    take.check(at: 2.2)
    #expect(!take.isDecided)
    take.received(.committed(text: " Hello there. "), at: 2.2)
    #expect(take.isComplete)
    #expect(take.text == "Hello there.")
    #expect(take.fallback == nil)
    let fields = take.logFields
    #expect(fields["scribe_session"] as? String == "s1")
    #expect(fields["scribe_open_ms"] as? Int == 700)
    #expect(fields["scribe_commits"] as? Int == 1)
    #expect(fields["scribe_sent_s"] as? Double == 0.51)
    #expect(fields["scribe_final_ms"] as? Int == 100)
    // Late messages change nothing.
    take.received(.committed(text: "more"), at: 2.3)
    take.closed(code: 1006)
    #expect(take.isComplete && take.text == "Hello there.")
}

@Test func longTakeCommitsAtAPauseAndJoinsTheSegments() {
    var take = ScribeTake()
    take.opened(at: 0.3)
    take.received(.sessionStarted(id: "s"), at: 0.5)
    var commits: [Int] = []
    for i in 0..<160 {   // 0.25 s chunks: 40 s; quiet only at chunk 90 (22.75 s) and 100
        let quiet = i == 90 || i == 100
        if take.chunk(seconds: 0.25, levelDB: quiet ? -80 : -30) { commits.append(i) }
    }
    // The first quiet chunk past 20 s commits; the one at 25.25 s is only 2.5 s after it, and the
    // 17.25 s that follow never reach 30 s.
    #expect(commits == [90])
    #expect(take.commitsSent == 1)
    take.received(.committed(text: "First part."), at: 23.5)
    take.released(at: 40.2)
    do { let r = take.finalCommit(at: 40.3); #expect(r) }
    #expect(!take.isComplete)
    take.received(.committed(text: ""), at: 40.4)   // the final commit's answer: the take ended on speech the model returned empty
    #expect(take.isComplete)
    #expect(take.text == "First part.")   // an empty segment is skipped
}

@Test func commitForcedAtThirtySecondsWithNoPause() {
    var take = ScribeTake()
    var commits: [Int] = []
    for i in 0..<130 where take.chunk(seconds: 0.25, levelDB: -30) { commits.append(i) }
    #expect(commits == [119])   // the 120th chunk reaches 30 s
    #expect(take.uncommittedSeconds == 2.5)
}

@Test func noFinalCommitWithNoAudioSinceTheLast() {
    var take = ScribeTake()
    take.opened(at: 0.3)
    take.received(.sessionStarted(id: "s"), at: 0.4)
    for _ in 0..<80 { _ = take.chunk(seconds: 0.25, levelDB: -30) }
    do { let r = take.chunk(seconds: 0.25, levelDB: -80); #expect(r) }   // 20.25 s, quiet: commits
    take.released(at: 21)
    do { let r = take.finalCommit(at: 21.1); #expect(!r) }
    #expect(take.commitsSent == 1)
    take.received(.committed(text: "All of it."), at: 21.2)
    #expect(take.isComplete && take.text == "All of it.")
    do { let r = take.finalCommit(at: 21.3); #expect(!r) }   // once only
}

@Test func takeWithNoAudioFallsBack() {
    var take = ScribeTake()
    take.opened(at: 0.3)
    take.received(.sessionStarted(id: "s"), at: 0.4)
    take.released(at: 1)
    do { let r = take.finalCommit(at: 1.1); #expect(!r) }
    #expect(take.fallback == .noAudio)
    #expect(take.fallback?.reason == "no audio sent")
}

@Test func aCancelledTakeSendsNoChunkAndNoCommit() {
    // A silent, dropped or lost take closes its session: nothing after the cancel is sent or committed.
    var take = ScribeTake()
    take.opened(at: 0.3)
    take.received(.sessionStarted(id: "s"), at: 0.4)
    for _ in 0..<80 { _ = take.chunk(seconds: 0.25, levelDB: -30) }
    take.cancel()
    do { let r = take.chunk(seconds: 0.25, levelDB: -80); #expect(!r) }   // would have committed at 20.25 s
    #expect(take.sentSeconds == 20)
    take.released(at: 21)
    do { let r = take.finalCommit(at: 21.1); #expect(!r) }
    #expect(take.commitsSent == 0)
}

@Test func aSilentTakeSendsNoFinalCommit() {
    #expect(!scribeFinishesAtRelease(level: 0))
    #expect(!scribeFinishesAtRelease(level: 0.003))   // -50.5 dB, under silenceLevelDB
    #expect(scribeFinishesAtRelease(level: 0.0032))   // -49.9 dB
    #expect(scribeFinishesAtRelease(level: 0.05))
}

@Test func fallbackReasons() {
    #expect(ScribeFallback.noKey.reason == "no key")
    #expect(ScribeFallback.connect("Could not connect to the server.").reason == "connect: Could not connect to the server.")
    #expect(ScribeFallback.noSession.reason == "no session in 3 s")
    #expect(ScribeFallback.server(type: "quota_exceeded", message: "Out of credits").reason == "server: quota_exceeded: Out of credits")
    #expect(ScribeFallback.server(type: "x", message: String(repeating: "a", count: 300)).reason.count == "server: x: ".count + 200)
    #expect(ScribeFallback.closed(1011).reason == "closed: 1011")
    #expect(ScribeFallback.finalTimeout(sessionStarted: true).reason == "final timeout")
    #expect(ScribeFallback.finalTimeout(sessionStarted: false).reason == "final timeout (no session)")
}

@Test func eachFailureFallsBackOnceWithTheFirstReason() {
    var take = ScribeTake()
    take.noKey()
    take.connectFailed("later")
    #expect(take.fallback == .noKey)
    #expect(take.isDecided && !take.isComplete)

    take = ScribeTake()
    take.opened(at: 0.3)
    take.connectFailed("Could not connect to the server.")
    #expect(take.fallback == .connect("Could not connect to the server."))

    take = ScribeTake()
    take.opened(at: 0.3)
    take.received(.sessionStarted(id: "s"), at: 0.5)
    _ = take.chunk(seconds: 0.25, levelDB: -30)
    take.received(.error(type: "rate_limited", message: "slow down"), at: 1)
    take.closed(code: 1008)
    #expect(take.fallback == .server(type: "rate_limited", message: "slow down"))

    take = ScribeTake()
    take.opened(at: 0.3)
    take.received(.sessionStarted(id: "s"), at: 0.5)
    _ = take.chunk(seconds: 0.25, levelDB: -30)
    take.closed(code: 1006)
    #expect(take.fallback == .closed(1006))

    take = ScribeTake()   // closed before session_started: a connection failure
    take.opened(at: 0.3)
    take.closed(code: 1006)
    #expect(take.fallback == .connect("closed 1006 before session_started"))
}

@Test func timeLimits() {
    var take = ScribeTake()
    take.opened(at: 0.3)
    take.check(at: 3.2)
    #expect(!take.isDecided)
    take.check(at: 3.3)
    #expect(take.fallback == .noSession)

    take = ScribeTake()
    take.opened(at: 0.3)
    take.received(.sessionStarted(id: "s"), at: 0.6)
    _ = take.chunk(seconds: 0.25, levelDB: -30)
    take.released(at: 5)
    _ = take.finalCommit(at: 5.1)
    take.check(at: 6.4)
    #expect(!take.isDecided)
    take.check(at: 6.5)
    #expect(take.fallback == .finalTimeout(sessionStarted: true))
    take.received(.committed(text: "too late"), at: 6.6)
    #expect(!take.isComplete)

    take = ScribeTake()   // a short take released before session_started: the budget passes first
    take.opened(at: 0.3)
    _ = take.chunk(seconds: 0.25, levelDB: -30)
    take.released(at: 0.6)
    _ = take.finalCommit(at: 0.7)
    take.check(at: 2.1)
    #expect(take.fallback == .finalTimeout(sessionStarted: false))
}

@Test func anUnaskedCommitNeverCompletesEarly() {
    var take = ScribeTake()
    take.opened(at: 0.3)
    take.received(.sessionStarted(id: "s"), at: 0.4)
    _ = take.chunk(seconds: 0.25, levelDB: -30)
    take.received(.committed(text: "server's own"), at: 1)   // not an answer to a commit sent
    take.released(at: 2)
    do { let r = take.finalCommit(at: 2.1); #expect(r) }
    take.received(.committed(text: "final"), at: 2.2)
    #expect(!take.isComplete)   // two answers for one commit: waits, and the budget sends it to Whisper
    take.check(at: 3.5)
    #expect(take.fallback == .finalTimeout(sessionStarted: true))
}

@Test func sttFieldsForEachEngine() {
    let whisper = sttFields(date: "2026-11-16", delivered: .whisper, engine: .whisper, sttMS: 1205, fallback: nil)
    #expect(whisper["date"] as? String == "2026-11-16")
    #expect(whisper["stt"] as? String == "whisper")
    #expect(whisper["stt_engine"] as? String == "whisper")
    #expect(whisper["stt_ms"] as? Int == 1205)
    #expect(whisper["stt_fallback"] == nil)
    let fellBack = sttFields(date: "d", delivered: .whisper, engine: .scribe, sttMS: 1600, fallback: .finalTimeout(sessionStarted: true))
    #expect(fellBack["stt"] as? String == "whisper")
    #expect(fellBack["stt_engine"] as? String == "scribe")
    #expect(fellBack["stt_fallback"] as? String == "final timeout")
    let scribe = sttFields(date: "d", delivered: .scribe, engine: .scribe, sttMS: 110, fallback: nil)
    #expect(scribe["stt"] as? String == "scribe")
}

@Test func pcmRecorderLineRoundTripsAndIsNotKept() {
    let line = RecorderLine.pcm(audioBase64: "AAB/+w==")
    let text = recorderLineText(line)
    #expect(text == #"{"audio_base_64":"AAB\/+w==","event":"pcm"}"# || text == #"{"audio_base_64":"AAB/+w==","event":"pcm"}"#)
    #expect(parseRecorderLine(text) == line)
    #expect(parseRecorderLine(#"{"event":"pcm"}"#) == nil)
    var report = RecorderReport()
    #expect(report.read(text) == line)
    #expect(report == RecorderReport())
}
