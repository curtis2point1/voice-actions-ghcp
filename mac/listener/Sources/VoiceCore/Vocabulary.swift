import Foundation

/// Vocabulary hints (mac/vocabulary.txt), the Android app's format: entries on their own lines (or
/// split by ";"), each `Name: heard as, …` or, without a colon, comma-separated names; `#` starts a
/// comment line. The listener needs only the names; hooks/prompt.sh reads the mishearings for Claude.
public func vocabularyNames(_ text: String) -> [String] {
    var seen = Set<String>()
    return text.split(whereSeparator: \.isNewline)
        .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") }
        .flatMap { $0.split(separator: ";") }
        .flatMap { entry -> [Substring] in
            if let colon = entry.firstIndex(of: ":") { return [entry[..<colon]] }
            return entry.split(separator: ",")
        }
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
}

/// Whisper's prompt: the names twice in a plain sentence, as the Android app measured (naming a word
/// once gave odd spellings; twice gave "Claude" 4/4). Capped like the app's, to stay inside Whisper's
/// prompt limit. Nil with no names.
public func whisperPrompt(_ names: [String]) -> String? {
    guard !names.isEmpty else { return nil }
    var list = names.joined(separator: ", ")
    if list.count > 300, let cut = list.prefix(300).lastIndex(of: ",") { list = String(list[..<cut]) }
    return "We talk about \(list), and \(list)."
}

/// Each name's own spelling for whole-word, case-insensitive matches ("CLAude" becomes "Claude").
public func fixNameCasing(_ text: String, names: [String]) -> String {
    names.reduce(text) { t, name in
        let pattern = #"(?<![\p{L}\p{N}])"# + NSRegularExpression.escapedPattern(for: name) + #"(?![\p{L}\p{N}])"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return t }
        return regex.stringByReplacingMatches(in: t, range: NSRange(t.startIndex..., in: t),
                                              withTemplate: NSRegularExpression.escapedTemplate(for: name))
    }
}
