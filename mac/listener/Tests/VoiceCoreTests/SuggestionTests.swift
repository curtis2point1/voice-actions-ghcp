import Foundation
import Testing
@testable import VoiceCore

/// A `zmx history --vt` capture from Fixtures/ (the last 4 KB of each, Claude Code 2.1.322).
func fixture(_ name: String) throws -> String {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("Fixtures").appendingPathComponent(name)
    return try String(contentsOf: url, encoding: .utf8)
}

@Test func fixturesGiveEachInputLine() throws {
    #expect(inputLine(try fixture("input-fresh.vt")) == .hint("Try \"write a test for Screens.kt\""))
    #expect(inputLine(try fixture("input-suggest.vt")) == .hint("check the voice listener status"))
    #expect(inputLine(try fixture("input-suggest-tab.vt")) == .typed("check the voice listener status"))
    #expect(inputLine(try fixture("input-reply.vt")) == .empty)
}

@Test func onlyTheLastPromptWithANoBreakSpaceCounts() {
    // A past prompt in the scrollback has an ordinary space after ❯.
    let screen = "\u{1B}[0m❯ \u{1B}[0mold prompt\r\n❯\u{00A0}\u{1B}[0m\u{1B}[2mrun the tests\u{1B}[0m\r\n  status line\r\n"
    #expect(inputLine(screen) == .hint("run the tests"))
    #expect(inputLine("❯ old prompt\r\n  status line\r\n") == .empty)
    #expect(inputLine("no prompt here\r\n") == .empty)
    #expect(inputLine("") == .empty)
}

@Test func plainTextAfterThePromptIsATypedDraft() {
    #expect(inputLine("header\r\n❯\u{00A0}fix the build\r\n") == .typed("fix the build"))
    #expect(inputLine("❯\u{00A0}\u{1B}[38;5;15mfix\u{1B}[0m the build  ") == .typed("fix the build"))
    #expect(inputLine("❯\u{00A0}  \r\n") == .empty)
}

@Test func suggestionIsTheDimTextButNotThePlaceholder() throws {
    #expect(suggestion(try fixture("input-suggest.vt")) == "check the voice listener status")
    #expect(suggestion(try fixture("input-fresh.vt")) == nil)
    #expect(suggestion(try fixture("input-suggest-tab.vt")) == nil)
    #expect(suggestion(try fixture("input-reply.vt")) == nil)
    #expect(suggestion("") == nil)
}

@Test func suggestionSpeechDropsBackticks() {
    #expect(suggestionSpeech("commit it now") == "I suggest: commit it now")
    #expect(suggestionSpeech("run `mac/bin/test`") == "I suggest: run mac/bin/test")
    #expect(noSuggestionSpeech == "No suggested reply.")
    #expect(draftInPromptSpeech == "The prompt already has text.")
}

/// R refuses as A does (typingRefusal): only on a dialog. A busy session can show a suggestion while a
/// background agent runs, and Claude Code queues a prompt sent mid-turn (Curtis, 2026-11-12 15:34).
@Test func rRefusesOnlyOnADialog() {
    #expect(typingRefusal(status: "waiting") == answerRequestFirstSpeech)
    for status in ["idle", "shell", "busy", nil] as [String?] { #expect(typingRefusal(status: status) == nil) }
}

@Test func theAcceptedSuggestionMarkIsFixed() {
    #expect(acceptedSuggestionMark == "<accepted suggestion>")   // hooks/prompt.sh compares this text
}

@Test func acceptStepTabsForASuggestionAndTakesTheRecommendationWithNone() {
    #expect(acceptStep(.typed("a draft"), takesSuggestions: true) == .refuse("The prompt already has text."))
    #expect(acceptStep(.empty, takesSuggestions: true) == .reply("Go with your recommendation."))
    #expect(acceptStep(.hint("Try \"write a test for va.sh\""), takesSuggestions: true) == .refuse("No suggested reply."))
    #expect(acceptStep(.hint("check the voice listener status"), takesSuggestions: true) == .tab)
}

@Test func withSuggestionsOffAcceptStepAlwaysTakesTheRecommendation() {
    // VA_SPEAK_SUGGESTION=off: a suggestion showing gets the fixed reply typed over it, never the Tab.
    #expect(acceptStep(.hint("check the voice listener status"), takesSuggestions: false) == .reply("Go with your recommendation."))
    #expect(acceptStep(.empty, takesSuggestions: false) == .reply("Go with your recommendation."))
    #expect(acceptStep(.hint("Press up to edit queued messages"), takesSuggestions: false) == .reply("Go with your recommendation."))
    // Unchanged: a draft is never sent, and a session with no prompt yet has nothing to recommend.
    #expect(acceptStep(.typed("a draft"), takesSuggestions: false) == .refuse("The prompt already has text."))
    #expect(acceptStep(.hint("Try \"write a test for va.sh\""), takesSuggestions: false) == .refuse("No suggested reply."))
}

@Test func theQueuedPromptHintIsNotASuggestion() {
    // Dim text Claude Code shows while a prompt is queued mid-turn (seen 2026-11-13).
    let screen = "❯\u{00A0}\u{1B}[2mPress up to edit queued messages\u{1B}[0m\r\n  status line\r\n"
    #expect(inputLine(screen) == .hint("Press up to edit queued messages"))
    #expect(suggestion(screen) == nil)
    #expect(acceptStep(.hint("Press up to edit queued messages"), takesSuggestions: true) == .reply("Go with your recommendation."))
}

// Copilot CLI's input box (specs/archive/copilot-voice-parity.md, step 6): step 1's screens, Copilot 1.0.112.

@Test func copilotFixturesGiveEachInputLine() throws {
    #expect(inputLine(try fixture("copilot-input-empty.vt"), agent: .copilot) == .empty)
    #expect(inputLine(try fixture("copilot-input-after.vt"), agent: .copilot) == .empty)
    #expect(inputLine(try fixture("copilot-input-draft.vt"), agent: .copilot) == .typed("draft text here"))
}

@Test func rOnCopilotTypesTheRecommendationOnlyIntoAnEmptyBox() throws {
    for takes in [false, true] {
        #expect(acceptStep(inputLine(try fixture("copilot-input-empty.vt"), agent: .copilot), takesSuggestions: takes)
                == .reply("Go with your recommendation."))
        #expect(acceptStep(inputLine(try fixture("copilot-input-after.vt"), agent: .copilot), takesSuggestions: takes)
                == .reply("Go with your recommendation."))
        #expect(acceptStep(inputLine(try fixture("copilot-input-draft.vt"), agent: .copilot), takesSuggestions: takes)
                == .refuse("The prompt already has text."))
    }
}

@Test func aScreenWithNoCopilotBoxIsUnreadableAndStillGetsTheRecommendation() throws {
    // Claude Code's screens, read as Copilot's, have no box: unreadable (decision B: R still types).
    for name in ["input-fresh.vt", "input-suggest.vt", "input-suggest-tab.vt", "input-reply.vt"] {
        #expect(inputLine(try fixture(name), agent: .copilot) == .unreadable, "\(name)")
    }
    #expect(inputLine("", agent: .copilot) == .unreadable)
    #expect(inputLine("┃ a box with no edges\r\n", agent: .copilot) == .unreadable)
    #expect(inputLine("╻▄▄▄\r\n╹▀▀▀\r\n", agent: .copilot) == .unreadable)   // no line between
    #expect(acceptStep(.unreadable, takesSuggestions: false) == .reply("Go with your recommendation."))
    #expect(acceptStep(.unreadable, takesSuggestions: true) == .reply("Go with your recommendation."))
}

@Test func aCopilotDraftOverSeveralLinesIsJoined() {
    let screen = "\u{1B}[38;2;1;2;3m╻\u{1B}[0m▄▄▄\r\n\u{1B}[38;2;1;2;3m┃\u{1B}[0m first line   \r\n┃ second\r\n╹▀▀▀\r\n"
        + "\u{1B}]7;kitty-shell-cwd://mac/tmp\u{07}"
    #expect(inputLine(screen, agent: .copilot) == .typed("first line second"))
    // The last box counts, and a ❯ sent prompt above it is not the input.
    #expect(inputLine("❯ sent prompt\r\n╻▄\r\n┃ old\r\n╹▀\r\n╻▄\r\n┃   \r\n╹▀\r\n", agent: .copilot) == .empty)
}

@Test func claudesInputLineIsUnchangedByTheAgentParameter() throws {
    for name in ["input-fresh.vt", "input-suggest.vt", "input-suggest-tab.vt", "input-reply.vt"] {
        let screen = try fixture(name)
        #expect(inputLine(screen, agent: .claude) == inputLine(screen), "\(name)")
    }
    #expect(inputLine("no prompt here\r\n", agent: .claude) == .empty)
}
