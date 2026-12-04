import Foundation

// R accepts the reply Claude Code suggests in the input line (specs/archive/mac-accept-suggestion.md). The
// suggestion is only on screen: va-listen reads it with `zmx history <session> --vt`, and this file
// decides what the input line holds and what R does with it.

/// The agent's input line. `.hint` is dim text: a fresh session's placeholder (`Try "…"`) or a
/// suggestion before Tab; the two are coded alike and differ only in wording (Claude Code only).
/// `.typed` is text that Tab filled in or someone typed. `.unreadable`: Copilot only, a screen with
/// no input box in the shape its fixtures show (specs/archive/copilot-voice-parity.md, step 6).
public enum InputLine: Equatable, Sendable {
    case empty
    case hint(String)
    case typed(String)
    case unreadable
}

private let inputPrompt = "❯\u{00A0}"
private let escape: Character = "\u{1B}"

/// The input line of a `zmx history --vt` screen. The input's `❯` is followed by a no-break space,
/// past prompts in the scrollback by an ordinary space or a colour code, so the last `❯` + U+00A0
/// starts it, and it runs to the next newline (the screen ends lines with CRLF, one Character).
/// Text after `ESC[2m` up to `ESC[0m` is dim; every other escape code is dropped. All dim is
/// `.hint`, no text `.empty`, any plain text `.typed` (with the dim text, if any, in place).
/// No input prompt on screen is `.empty`. With Copilot, `copilotInputLine`.
public func inputLine(_ screen: String, agent: Agent = .claude) -> InputLine {
    if agent == .copilot { return copilotInputLine(screen) }
    guard let start = screen.range(of: inputPrompt, options: [.backwards, .literal]) else { return .empty }
    let rest = screen[start.upperBound...]
    let line = rest.prefix { !$0.isNewline }

    var all = "", plain = ""
    var dim = false
    var index = line.startIndex
    while index < line.endIndex {
        let character = line[index]
        index = line.index(after: index)
        guard character == escape else {
            all.append(character)
            if !dim { plain.append(character) }
            continue
        }
        guard index < line.endIndex, line[index] == "[" else { continue }
        index = line.index(after: index)
        // A CSI code: parameters, then one final character from @ to ~.
        var parameters = ""
        while index < line.endIndex {
            let c = line[index]
            index = line.index(after: index)
            if let ascii = c.asciiValue, (0x40...0x7E).contains(ascii) {
                if c == "m" {
                    if parameters == "2" { dim = true }
                    else if parameters == "0" || parameters.isEmpty { dim = false }
                }
                break
            }
            parameters.append(c)
        }
    }

    let text = all.trimmingCharacters(in: .whitespaces)
    if text.isEmpty { return .empty }
    if plain.trimmingCharacters(in: .whitespaces).isEmpty { return .hint(text) }
    return .typed(text)
}

/// A line with its escape codes dropped: CSI (`ESC [` … a final byte from @ to ~), OSC (`ESC ]` …
/// BEL or `ESC \`), and any other two-byte escape.
func visibleText(_ line: Substring) -> String {
    var text = "", index = line.startIndex
    while index < line.endIndex {
        let character = line[index]
        index = line.index(after: index)
        guard character == escape else { text.append(character); continue }
        guard index < line.endIndex else { break }
        let kind = line[index]
        index = line.index(after: index)
        if kind == "[" {
            while index < line.endIndex {
                let c = line[index]
                index = line.index(after: index)
                if let ascii = c.asciiValue, (0x40...0x7E).contains(ascii) { break }
            }
        } else if kind == "]" {
            while index < line.endIndex {
                let c = line[index]
                index = line.index(after: index)
                if c == "\u{07}" { break }
                if c == escape { if index < line.endIndex { index = line.index(after: index) }; break }
            }
        }
    }
    return text
}

/// Copilot CLI's input box on a `zmx history --vt` screen (1.0.112, step 1's fixtures,
/// Fixtures/copilot-input-*.vt): a `╻▄▄…` line, then one `┃ <text>` line per line of the draft, then
/// a `╹▀▀…` line, each after its colour codes. The `❯` above it marks prompts already sent. The last
/// such box on screen is read: no text in it is `.empty`, any text `.typed` (its lines joined by a
/// space). A screen with no box in that shape is `.unreadable`. Copilot shows no suggestion, and its
/// fixtures show no placeholder, so it has no `.hint`.
public func copilotInputLine(_ screen: String) -> InputLine {
    let lines = screen.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        .map { visibleText($0).trimmingCharacters(in: .whitespaces) }
    guard let bottom = lines.lastIndex(where: { $0.hasPrefix("╹") }) else { return .unreadable }
    var top = bottom - 1
    while top >= 0, lines[top].hasPrefix("┃") { top -= 1 }
    guard top >= 0, top < bottom - 1, lines[top].hasPrefix("╻") else { return .unreadable }
    let text = lines[(top + 1)..<bottom]
        .map { $0.dropFirst().trimmingCharacters(in: .whitespaces) }
        .filter { !$0.isEmpty }
        .joined(separator: " ")
    return text.isEmpty ? .empty : .typed(text)
}

/// Claude Code's placeholder for a session that has had no prompt yet, not a suggestion.
private func isPlaceholder(_ hint: String) -> Bool { hint.hasPrefix("Try \"") }

/// Claude Code's dim hint while a prompt is queued mid-turn ("Press up to edit queued messages"),
/// not a suggestion: on 2026-11-13 it was read as one for the two minutes a prompt was queued.
private func isQueuedHint(_ hint: String) -> Bool { hint.hasPrefix("Press up to edit queued") }

/// The suggested reply on screen, or nil when the input line holds none (empty, typed, the
/// placeholder or the queued-prompt hint).
public func suggestion(_ screen: String) -> String? {
    guard case .hint(let text) = inputLine(screen), !isPlaceholder(text), !isQueuedHint(text) else { return nil }
    return text
}

/// The Stop hook says this after the summary, from Claude's side as the buttons' lines are ("Suggested
/// reply: …" until Curtis, 2026-11-13, 12:24). Backticks are dropped, as for the summary: `say` reads them aloud.
public func suggestionSpeech(_ text: String) -> String { "I suggest: \(text.replacingOccurrences(of: "`", with: ""))" }
public let noSuggestionSpeech = "No suggested reply."
public let draftInPromptSpeech = "The prompt already has text."

/// The voice mark R writes just before its Return: hooks/prompt.sh takes it as a match for the next
/// prompt only, since a long suggestion may not read back exactly from the screen.
public let acceptedSuggestionMark = "<accepted suggestion>"

/// What R sends when the input line shows no suggestion. A voice reply asks one question with its
/// options and a recommendation (VA_ONE_QUESTION), so this takes the recommendation. It was B's
/// quick reply until 2026-11-12 (Curtis). Once sent, its line is said, "Great, I'll go with my recommendation." (sentPromptSpeech).
public let recommendationReply = "Go with your recommendation."

public enum AcceptStep: Equatable, Sendable {
    case tab
    case reply(String)
    case refuse(String)
}

/// What R does with the input line it read before sending anything. A suggestion gets the Tab when
/// `takesSuggestions` (VA_SPEAK_SUGGESTION=on in config.sh), and recommendationReply typed over it
/// when not (Curtis, 2026-11-13: with suggestions unspoken, R sent text nobody had heard); an empty
/// line gets recommendationReply typed in, and so does one holding only the queued-prompt hint,
/// where the reply queues as A's take does; a typed draft is never sent; and the placeholder is a
/// session with no prompt yet, so there is no recommendation to take. A Copilot screen whose input
/// box can't be read gets recommendationReply typed too, as an empty line does (Curtis, 2026-11-16,
/// specs/archive/copilot-voice-parity.md, decision B: R stays usable when the read fails, accepting the rare
/// typed draft it could send).
public func acceptStep(_ line: InputLine, takesSuggestions: Bool) -> AcceptStep {
    switch line {
    case .typed: return .refuse(draftInPromptSpeech)
    case .empty, .unreadable: return .reply(recommendationReply)
    case .hint(let text):
        if isQueuedHint(text) { return .reply(recommendationReply) }
        if isPlaceholder(text) { return .refuse(noSuggestionSpeech) }
        return takesSuggestions ? .tab : .reply(recommendationReply)
    }
}
