import Foundation
import Testing
@testable import VoiceCore

// Scribe v3 batch at the desk (ScribeBatch.swift, specs/scribe-stt.md step 6). Fixtures/stt/ holds two
// real Scribe v3 responses to `say -o` clips, copied from the phone's tests
// (android/app/src/test/resources/stt/): one with gaps of 2.12 s and 6.14 s mid-sentence, one with a
// 6 s silent tail.

@Test func theBatchEngineIsItsOwnSettingAndDoesNotStream() {
    #expect(STTEngine("scribe-batch") == .scribeBatch)
    #expect(STTEngine(" Scribe-Batch ") == .scribeBatch)
    #expect(!STTEngine.scribeBatch.streams)
    #expect(STTEngine.scribeBatch.marks)
    #expect(!STTEngine.scribe.marks && !STTEngine.whisper.marks)
    #expect(recorderArguments(wav: "/r/take.wav", engine: .scribeBatch) == ["/r/take.wav"])
}

@Test func theBatchURLIsHTTPOnly() {
    #expect(scribeBatchURL(base: "https://api.elevenlabs.io")?.absoluteString == "https://api.elevenlabs.io/v1/speech-to-text")
    #expect(scribeBatchURL(base: "http://127.0.0.1:5000/")?.absoluteString == "http://127.0.0.1:5000/v1/speech-to-text")
    #expect(scribeBatchURL(base: "wss://api.elevenlabs.io") == nil)
    #expect(scribeBatchURL(base: "not a url") == nil)
}

@Test func theFormCarriesThePCMEachFieldAndOneKeytermFieldPerTerm() {
    let pcm = Data([1, 0, 2, 0])
    let body = String(decoding: scribeBatchForm(pcm: pcm, terms: ["Claude", "Eleven Labs"], boundary: "B"), as: UTF8.self)
    let parts = body.components(separatedBy: "--B")
    #expect(parts.first == "")
    #expect(parts.last == "--\r\n")
    #expect(parts[1] == "\r\nContent-Disposition: form-data; name=\"file\"; filename=\"take.pcm\"\r\n"
        + "Content-Type: application/octet-stream\r\n\r\n\u{1}\u{0}\u{2}\u{0}\r\n")
    func field(_ name: String, _ value: String) -> String { "\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n" }
    #expect(Array(parts[2..<(parts.count - 1)]) == [
        field("model_id", "scribe_v3"), field("tag_audio_events", "true"), field("timestamps_granularity", "word"),
        field("no_verbatim", "false"), field("file_format", "pcm_s16le_16"), field("language_code", "en"),
        field("keyterms", "Claude"), field("keyterms", "Eleven Labs"),
    ])
}

@Test func keytermsFollowTheBatchLimits() {
    let long = String(repeating: "x", count: 51)
    let result = scribeBatchKeyterms(["Claude", " Supacode ", "", long, "one two three four five six", "a [b]", "back\\slash",
                                      "Five words is just fine"])
    #expect(result.terms == ["Claude", "Supacode", "Five words is just fine"])
    #expect(result.dropped == [long, "one two three four five six", "a [b]", "back\\slash"])
    let many = (1...105).map { "name\($0)" }
    let capped = scribeBatchKeyterms(many)
    #expect(capped.terms.count == 100)
    #expect(capped.dropped == ["name101", "name102", "name103", "name104", "name105"])
}

@Test func thePCMIsSentFromItsFirstSound() {
    #expect(pcmFromFirstSound(Data([0, 0, 0, 0, 5, 0, 0, 0])) == Data([5, 0, 0, 0]))
    #expect(pcmFromFirstSound(Data([0, 1, 0, 0])) == Data([0, 1, 0, 0]))   // a high byte counts
    #expect(pcmFromFirstSound(Data([0, 0, 0, 0])).isEmpty)
    #expect(pcmFromFirstSound(Data()).isEmpty)
}

@Test func theDeadlineGrowsWithTheAudio() {
    #expect(scribeBatchDeadline(audioSeconds: 0) == 4)
    #expect(abs(scribeBatchDeadline(audioSeconds: 115) - 9.75) < 1e-9)
    #expect(scribeBatchDeadline(audioSeconds: -1) == 4)
}

@Test func theRealResponseGetsBothPauseMarks() throws {
    // "Claude" ends at 0.76 and "about" starts at 2.88 (2.12 s); "tabs." ends at 4.14 and "And" at 10.28 (6.14 s).
    let result = try #require(parseScribeBatch(Data(try fixture("stt/scribe_pauses.json").utf8)))
    #expect(result.text == "I asked Claude [short pause] about the supercode tabs. [long pause] And then it answered.")
    #expect(result.pauses == 2)
    #expect(result.events == 0)
    #expect(result.durationSeconds == 11.0669375)
    #expect(result.requestID == "LpiUSXzfkecHssKIP9Ro")
}

@Test func aSilentTailIsNotMarked() throws {
    let result = try #require(parseScribeBatch(Data(try fixture("stt/scribe_silent_tail.json").utf8)))
    #expect(result.text == "Send that to Claude.")
    #expect(result.pauses == 0)
    #expect(result.durationSeconds == 6.9335625)
}

@Test func eventsAreTaggedAsScribeWritesThemOrWrapped() throws {
    let body = """
    {"text":"x","words":[
      {"text":"Well","type":"word","start":0.0,"end":0.3},
      {"text":" ","type":"spacing","start":0.3,"end":0.4},
      {"text":"[laughs]","type":"audio_event","start":0.4,"end":1.0},
      {"text":" ","type":"spacing","start":1.0,"end":1.1},
      {"text":"sigh","type":"audio_event","start":1.1,"end":1.5},
      {"text":"","type":"audio_event"},
      {"text":"okay.","type":"word","start":1.6,"end":1.9},
      {"text":" ","type":"spacing","start":1.9,"end":3.39},
      {"text":"Under","type":"word","start":3.39,"end":3.6},
      {"text":" ","type":"spacing"},
      {"text":"untimed","type":"word"},
      {"text":" ","type":"spacing"},
      {"text":"five.","type":"word","start":8.59,"end":9.0}
    ]}
    """
    let result = try #require(parseScribeBatch(Data(body.utf8)))
    // Events and spacing neither end nor start a gap: "Well" (0.3) to "okay." (1.6) is 1.3 s, unmarked;
    // "okay." (1.9) to "Under" (3.39) is 1.49 s, unmarked; "Under" (3.6) to "five." (8.59) is 4.99 s, a short
    // pause, across the untimed word.
    #expect(result.text == "Well [laughs] (sigh) okay. Under untimed [short pause] five.")
    #expect(result.events == 2)
    #expect(result.pauses == 1)
    #expect(result.durationSeconds == nil && result.requestID == nil)
}

@Test func theMarksAtTheirThresholds() {
    #expect(pauseMark(gapSeconds: 1.49) == nil)
    #expect(pauseMark(gapSeconds: 1.5) == "[short pause]")
    #expect(pauseMark(gapSeconds: 4.99) == "[short pause]")
    #expect(pauseMark(gapSeconds: 5) == "[long pause]")
    #expect(partMarker(gapSeconds: 0.2) == "[next part]")
    #expect(partMarker(gapSeconds: 1.5) == "[next part, short pause]")
    #expect(partMarker(gapSeconds: 5) == "[next part, long pause]")
}

@Test func withNoWordsTheTextIsUsed() throws {
    #expect(parseScribeBatch(Data(#"{"text":"  Just   the text. ","words":[]}"#.utf8))?.text == "Just the text.")
    #expect(parseScribeBatch(Data(#"{"text":""}"#.utf8))?.text == "")
    #expect(parseScribeBatch(Data("not json".utf8)) == nil)
    #expect(parseScribeBatch(Data("[1]".utf8)) == nil)
}

@Test func theEmptyRuleStripsTagsMarksAndSilencePhrases() {
    let names = ["Claude"]
    #expect(scribeBatchSpeech("[laughs]", names: names) == "")
    #expect(scribeBatchSpeech("(laughter) [short pause]", names: names) == "")
    #expect(scribeBatchSpeech("Thank you.", names: names) == "")
    #expect(scribeBatchSpeech("[laughs] ask claude [short pause] now", names: names) == "[laughs] ask Claude [short pause] now")
}

@Test func onlyPromptsKeepTheTags() {
    #expect(speechTagsKept(.a, chat: false))
    #expect(speechTagsKept(.a, chat: true))
    #expect(speechTagsKept(.y, chat: true))     // chat mode's new conversation: its first line
    #expect(!speechTagsKept(.y, chat: false))   // a new tab's name
    #expect(!speechTagsKept(.start, chat: false))
    // Start's strip is cleanTranscript's: the exact phrases still match.
    #expect(cleanTranscript("[laughs] Voice on. [short pause]") == "Voice on.")
}

@Test func theErrorDetailIsTheStatusWordOnly() {
    #expect(scribeBatchErrorDetail(Data(#"{"detail":{"status":"invalid_api_key","message":"Invalid API key: sk_abc"}}"#.utf8)) == "invalid_api_key")
    #expect(scribeBatchErrorDetail(Data(#"{"detail":[{"loc":["body"],"msg":"x"}]}"#.utf8)) == "")
    #expect(scribeBatchErrorDetail(Data("oops".utf8)) == "")
}

@Test func theBatchFallbacksSayWhy() {
    #expect(ScribeFallback.http(status: 401, detail: "invalid_api_key").reason == "http 401: invalid_api_key")
    #expect(ScribeFallback.http(status: 503, detail: "").reason == "http 503")
    #expect(ScribeFallback.timeout.reason == "timeout")
    #expect(ScribeFallback.badResponse.reason == "bad response")
    #expect(ScribeFallback.badAudio.reason == "bad audio")
    let fields = sttFields(date: "d", delivered: .scribeBatch, engine: .scribeBatch, sttMS: 700, fallback: nil)
    #expect(fields["stt"] as? String == "scribe-batch")
    #expect(fields["stt_engine"] as? String == "scribe-batch")
    let fellBack = sttFields(date: "d", delivered: .whisper, engine: .scribeBatch, sttMS: 9000, fallback: .timeout)
    #expect(fellBack["stt"] as? String == "whisper")
    #expect(fellBack["stt_fallback"] as? String == "timeout")
}
