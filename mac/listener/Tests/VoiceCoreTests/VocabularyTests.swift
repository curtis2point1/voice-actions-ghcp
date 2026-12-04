import Foundation
import Testing
@testable import VoiceCore

@Test func vocabularyNamesReadsBothFormatsAndSkipsComments() {
    let file = """
    # a comment: not a name
    Claude: Cloud, Clod, Clawd
    Supacode, Shokz
      ;  ElevenLabs; claude
    """
    #expect(vocabularyNames(file) == ["Claude", "Supacode", "Shokz", "ElevenLabs"])
    #expect(vocabularyNames("") == [])
}

@Test func whisperPromptNamesTwiceAndCaps() {
    #expect(whisperPrompt([]) == nil)
    #expect(whisperPrompt(["Claude", "Supacode"]) == "We talk about Claude, Supacode, and Claude, Supacode.")
    let many = (1...80).map { "Name\($0)" }
    let prompt = whisperPrompt(many)!
    #expect(prompt.count < 2 * 300 + 30)
    #expect(!prompt.contains("Name80"))
}

@Test func fixNameCasingWholeWordsOnly() {
    let names = ["Claude", "Shokz"]
    #expect(fixNameCasing("ask CLAude about shokz.", names: names) == "ask Claude about Shokz.")
    #expect(fixNameCasing("claudes and preclaude stay", names: names) == "claudes and preclaude stay")
}
