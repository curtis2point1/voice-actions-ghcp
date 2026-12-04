import Foundation

// The listener's remote input (specs/mac-bridge.md, step 6, Decision 16): the phone works out each
// gesture with the timing rules the Mac publishes (remoteLayout, written to run/remote-layout.json),
// and the bridge sends the gesture's name, one JSON object per line, to run/remote.sock. The listener
// runs each through the same code as its own controller. Names, not raw presses: a release delayed
// on the network could turn a B double tap into a B hold, which allows a permission request.

/// A gesture line's `kind`. A's `segment`, `send` and `drop` are its draft's, from the phone's Mac
/// mode in parts mode (specs/multi-segment-prompts.md, decision 20).
public enum RemoteKind: String, CaseIterable, Sendable {
    case tap, double, hold, take, segment, send, drop
}

/// The kinds each button takes from the remote: the desk's gestures that act. R has no single tap
/// (`tapped`'s comment in the listener), B, X and L have all three (B's tap skips ahead or resumes,
/// since 2026-11-13), A and Y a take and a double tap (TakeTapRun), Start a take only (its double
/// tap is the phone's mode switch, Decision 19), and Select a tap and a double tap, the Mac's
/// persona and voice, as at the desk (specs/archive/select-persona-voice.md, 2026-11-14; until then its tap
/// was the phone's own voice, Decision 18). A also takes its draft's three (decision 20): a part the
/// phone recorded and transcribed (`segment`), the send tap (`send`) and X during a part (`drop`).
/// Y also takes a single `tap`, which cancels A's kept parts (specs/parts-listen-between.md,
/// decisions 1 and 13).
public func remoteKinds(_ button: Button) -> [RemoteKind] {
    switch button {
    case .a: return [.take, .double, .segment, .send, .drop]
    case .y: return [.tap, .take, .double]
    case .start: return [.take]
    case .r: return [.double, .hold]
    case .b, .x, .l: return [.tap, .double, .hold]
    case .select: return [.tap, .double]
    }
}

/// One line from run/remote.sock: `{"g":"R","kind":"double"}` (`g` a button as Button names it, `kind`
/// one of its remoteKinds), `{"g":"A","kind":"take","text":"…"}`, A's draft lines
/// `{"g":"A","kind":"segment","text":"…"}`, `{"g":"A","kind":"send"}` and `{"g":"A","kind":"drop"}`,
/// `{"g":"dpad","dir":"left"}` or `{"g":"stop"}` (stopSpeech() alone, sent at a press that stops
/// speech at the desk, with `"button":"A"` from an A press, decision 9 of
/// specs/parts-listen-between.md).
public enum RemoteGesture: Equatable, Sendable {
    case tap(Button), double(Button), hold(Button)
    /// A take the phone recorded and transcribed: its words on one line, as Whisper's are
    /// (cleanTranscript), so a newline is never typed as a Return.
    case take(Button, text: String)
    /// A's part, recorded and transcribed on the phone, for the listener's draft: its words on one
    /// line, as a take's are; the listener puts the line break between parts itself (Draft).
    case segment(text: String)
    /// A's send tap, and A's drop (X pressed during a part), for the listener's draft.
    case send, drop
    case dpad(Direction)
    /// Speech stopped at a press on the phone, by `button` when it says (`{"g":"stop","button":"A"}`,
    /// specs/parts-listen-between.md, decision 9: A's press in parts mode keeps a pause); nil from a
    /// phone that doesn't, or for a value that isn't a button, which stops as before.
    case stop(Button?)

    /// Nil for anything else: not JSON, an unknown `g`, a kind the button doesn't take, a take or a
    /// segment with no text.
    public static func parse(_ line: String) -> RemoteGesture? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
              let g = object["g"] as? String else { return nil }
        switch g {
        case "stop": return .stop((object["button"] as? String).flatMap(Button.init(rawValue:)))
        case "dpad": return (object["dir"] as? String).flatMap(Direction.init(rawValue:)).map(RemoteGesture.dpad)
        default:
            guard let button = Button(rawValue: g), let kind = (object["kind"] as? String).flatMap(RemoteKind.init(rawValue:)),
                  remoteKinds(button).contains(kind) else { return nil }
            switch kind {
            case .tap: return .tap(button)
            case .double: return .double(button)
            case .hold: return .hold(button)
            case .take, .segment:
                guard let text = object["text"] as? String else { return nil }
                let words = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                return kind == .take ? .take(button, text: words) : .segment(text: words)
            case .send: return .send
            case .drop: return .drop
            }
        }
    }

    /// The gesture for its listener.log line: `g`, and `kind` or `dir` (a take's words are on its delivery's line).
    public var logFields: [String: String] {
        switch self {
        case .tap(let button): return ["g": button.rawValue, "kind": RemoteKind.tap.rawValue]
        case .double(let button): return ["g": button.rawValue, "kind": RemoteKind.double.rawValue]
        case .hold(let button): return ["g": button.rawValue, "kind": RemoteKind.hold.rawValue]
        case .take(let button, _): return ["g": button.rawValue, "kind": RemoteKind.take.rawValue]
        case .segment: return ["g": Button.a.rawValue, "kind": RemoteKind.segment.rawValue]
        case .send: return ["g": Button.a.rawValue, "kind": RemoteKind.send.rawValue]
        case .drop: return ["g": Button.a.rawValue, "kind": RemoteKind.drop.rawValue]
        case .dpad(let direction): return ["g": "dpad", "dir": direction.rawValue]
        case .stop(let button): return button.map { ["g": "stop", "button": $0.rawValue] } ?? ["g": "stop"]
        }
    }
}

/// One line from run/focus.sock, the visual server's (specs/mac-visual-mobile.md): `{"tab":"<id>"}`,
/// a tap on that tab's sidebar row. The ID, or nil for anything else: not JSON, no `tab`, or not a
/// Supacode tab ID (`validTabID`).
public func focusTab(line: String) -> String? {
    guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
          let tab = object["tab"] as? String, validTabID(tab) else { return nil }
    return tab
}

/// A Supacode tab ID as the visual server checks it too (server.py's `valid_tab`): a letter or digit,
/// then letters, digits, `-`, `_` or `.`, at most 64 in all (a UUID on this Mac, 36).
public func validTabID(_ tab: String) -> Bool {
    let ascii = tab.unicodeScalars.allSatisfy { $0.isASCII }
    guard ascii, (1...64).contains(tab.count), let first = tab.unicodeScalars.first,
          CharacterSet.alphanumerics.contains(first) else { return false }
    let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.")
    return tab.unicodeScalars.allSatisfy { allowed.contains($0) }
}

/// The socket's bytes cut into lines at each newline; a line not yet ended waits for the rest. Blank
/// lines are dropped.
public struct LineBuffer: Sendable {
    private var pending = Data()

    public init() {}

    public mutating func append(_ data: Data) -> [String] {
        pending.append(data)
        var lines: [String] = []
        while let end = pending.firstIndex(of: 0x0A) {
            lines.append(String(decoding: pending[pending.startIndex..<end], as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines))
            pending.removeSubrange(pending.startIndex...end)
        }
        return lines.filter { !$0.isEmpty }
    }
}

/// run/remote-layout.json, written at the listener's start and again whenever A's mode changes, for
/// the bridge to serve: first `a_mode`, A's mode (AMode's word, `parts` or `hold-to-send`), which
/// the phone's Mac mode follows over its own setting (specs/multi-segment-prompts.md, decision 31);
/// then the timing rules the phone tells gestures apart with, from the listener's own values, in
/// milliseconds. Each button,
/// by its `g`: its `kinds` (remoteKinds); `hold_ms` (minimumHold), the press after which it is a hold,
/// a release before it being a tap; for A, Y and Start `shortest_take_ms` instead (minimumHold, the
/// shortest take kept: a shorter one is a tap, two of them A or Y's double tap); and Start's
/// `max_take_ms` (startMaxTake). Then `double_tap_window_ms` (doubleTapWindow) and the D-pad's
/// assigned directions (assignedDirections: all four, left and right for the tabs, up and down for the window's pages). Sorted keys, so the text is the same each time (Fixtures/remote-layout.json).
public func remoteLayout(aMode: AMode = .parts) -> Data {
    func ms(_ seconds: Double) -> Int { Int((seconds * 1000).rounded()) }
    var buttons: [String: Any] = [:]
    for button in Button.allCases {
        let kinds = remoteKinds(button)
        var entry: [String: Any] = ["kinds": kinds.map(\.rawValue)]
        entry[kinds.contains(.take) ? "shortest_take_ms" : "hold_ms"] = ms(minimumHold(button))
        if button == .start { entry["max_take_ms"] = ms(startMaxTake) }
        buttons[button.rawValue] = entry
    }
    let layout: [String: Any] = ["a_mode": aMode.rawValue, "buttons": buttons,
                                 "double_tap_window_ms": ms(doubleTapWindow), "dpad": assignedDirections.map(\.rawValue)]
    let data = (try? JSONSerialization.data(withJSONObject: layout, options: [.prettyPrinted, .sortedKeys])) ?? Data()
    return data + Data("\n".utf8)
}

/// A tone the listener sends to the phone instead of playing it, in Mac mode with the bridge
/// connected: the tick, the release tone, L's "nothing waiting" sound (also a Y tap's cancel of A's
/// kept parts), and the sent tone of a tap that sends A's kept parts (specs/multi-segment-prompts.md,
/// decision 32), for the phone's own sent chirp. A kept part has no tone (decision 28).
public enum RemoteCue: String, CaseIterable, Sendable {
    case tick, done, nothing, sent
}

/// The cue's line on run/remote.sock: `{"cue":"tick"}`.
public func remoteCueLine(_ cue: RemoteCue) -> String { "{\"cue\":\"\(cue.rawValue)\"}\n" }

/// Whether A's draft is open, for the phone's own copy (specs/multi-segment-prompts.md, decision 20):
/// `{"draft":"open"}` or `{"draft":"closed"}`, written on run/remote.sock when the bridge connects and
/// after every draft gesture and change while it is connected. The bridge sends it to the phone as a
/// `draft` event, so a send the Mac refused can be sent again from the phone, and a draft the desk
/// opened, or a Y tap's cancel, shows there.
public func remoteDraftLine(open: Bool) -> String { "{\"draft\":\"\(open ? "open" : "closed")\"}\n" }
