import Foundation
import Testing
@testable import VoiceCore

// The listener's remote input (Remote.swift): the lines the bridge sends to run/remote.sock, and
// the layout it serves to the phone.

@Test func eachButtonsTapsDoubleTapsAndHoldsAreRead() {
    #expect(RemoteGesture.parse(#"{"g":"R","kind":"double"}"#) == .double(.r))
    #expect(RemoteGesture.parse(#"{"g":"R","kind":"hold"}"#) == .hold(.r))
    #expect(RemoteGesture.parse(#"{"g":"B","kind":"tap"}"#) == .tap(.b))
    #expect(RemoteGesture.parse(#"{"g":"B","kind":"double"}"#) == .double(.b))
    #expect(RemoteGesture.parse(#"{"g":"B","kind":"hold"}"#) == .hold(.b))
    #expect(RemoteGesture.parse(#"{"g":"X","kind":"tap"}"#) == .tap(.x))
    #expect(RemoteGesture.parse(#"{"g":"X","kind":"double"}"#) == .double(.x))
    #expect(RemoteGesture.parse(#"{"g":"X","kind":"hold"}"#) == .hold(.x))
    #expect(RemoteGesture.parse(#"{"g":"L","kind":"tap"}"#) == .tap(.l))
    #expect(RemoteGesture.parse(#"{"g":"L","kind":"double"}"#) == .double(.l))
    #expect(RemoteGesture.parse(#"{"g":"L","kind":"hold"}"#) == .hold(.l))
    #expect(RemoteGesture.parse(#"{"g":"SELECT","kind":"tap"}"#) == .tap(.select))
    #expect(RemoteGesture.parse(#"{"g":"SELECT","kind":"double"}"#) == .double(.select))
    #expect(RemoteGesture.parse(#"{"g":"A","kind":"double"}"#) == .double(.a))
    #expect(RemoteGesture.parse(#"{"g":"Y","kind":"double"}"#) == .double(.y))
}

@Test func onlyTheGesturesTheDeskActsOnAreRead() {
    // R has no single tap; Select's hold does nothing; Start's double tap is the phone's mode.
    #expect(RemoteGesture.parse(#"{"g":"R","kind":"tap"}"#) == nil)
    #expect(RemoteGesture.parse(#"{"g":"SELECT","kind":"hold"}"#) == nil)
    #expect(RemoteGesture.parse(#"{"g":"START","kind":"double"}"#) == nil)
    // A and Y record from the press: a hold is their take, with its text.
    #expect(RemoteGesture.parse(#"{"g":"A","kind":"hold"}"#) == nil)
    #expect(RemoteGesture.parse(#"{"g":"A","kind":"tap"}"#) == nil)
    #expect(RemoteGesture.parse(#"{"g":"B","kind":"take","text":"yes"}"#) == nil)
    // Button names as the listener's Button has them.
    #expect(RemoteGesture.parse(#"{"g":"r","kind":"double"}"#) == nil)
    #expect(RemoteGesture.parse(#"{"g":"Select","kind":"double"}"#) == nil)
}

@Test func aTakeCarriesItsWordsOnOneLine() {
    #expect(RemoteGesture.parse(#"{"g":"A","kind":"take","text":"Run the tests."}"#) == .take(.a, text: "Run the tests."))
    #expect(RemoteGesture.parse(#"{"g":"Y","kind":"take","text":"Start a spec."}"#) == .take(.y, text: "Start a spec."))
    #expect(RemoteGesture.parse(#"{"g":"START","kind":"take","text":"clear"}"#) == .take(.start, text: "clear"))
    // A newline would be typed as a Return, sending half the take.
    #expect(RemoteGesture.parse(#"{"g":"A","kind":"take","text":"  Run the tests.\nThen commit.\r\n"}"#)
            == .take(.a, text: "Run the tests. Then commit."))
    // No words is still a take: the listener says it didn't catch that, as for an empty transcript.
    #expect(RemoteGesture.parse(#"{"g":"A","kind":"take","text":""}"#) == .take(.a, text: ""))
    #expect(RemoteGesture.parse(#"{"g":"A","kind":"take"}"#) == nil)
    #expect(RemoteGesture.parse(#"{"g":"A","kind":"take","text":3}"#) == nil)
}

@Test func aDraftsLinesAreReadForAOnly() {
    // From the phone's Mac mode in parts mode (specs/multi-segment-prompts.md, decision 20).
    #expect(RemoteGesture.parse(#"{"g":"A","kind":"segment","text":"First the tests."}"#) == .segment(text: "First the tests."))
    #expect(RemoteGesture.parse(#"{"g":"A","kind":"send"}"#) == .send)
    #expect(RemoteGesture.parse(#"{"g":"A","kind":"drop"}"#) == .drop)
    // A part's own newlines are collapsed: the listener puts the line break between parts itself.
    #expect(RemoteGesture.parse(#"{"g":"A","kind":"segment","text":" Then\ncommit.\r\n"}"#) == .segment(text: "Then commit."))
    // A segment needs its text, as a take does.
    #expect(RemoteGesture.parse(#"{"g":"A","kind":"segment"}"#) == nil)
    #expect(RemoteGesture.parse(#"{"g":"A","kind":"segment","text":3}"#) == nil)
    // Only A has a draft.
    for button in ["Y", "START", "B", "X"] {
        for kind in ["segment", "send", "drop"] {
            #expect(RemoteGesture.parse(#"{"g":"\#(button)","kind":"\#(kind)","text":"x"}"#) == nil)
        }
    }
    #expect(remoteKinds(.a) == [.take, .double, .segment, .send, .drop])
    // Y's single tap cancels A's kept parts (specs/parts-listen-between.md, decision 13).
    #expect(remoteKinds(.y) == [.tap, .take, .double])
    #expect(RemoteGesture.parse(#"{"g":"Y","kind":"tap"}"#) == .tap(.y))
    // Their log fields name A and the kind, never the words, and read back as the same gesture.
    #expect(RemoteGesture.segment(text: "secret").logFields == ["g": "A", "kind": "segment"])
    for gesture in [RemoteGesture.send, .drop] {
        let line = String(decoding: try! JSONSerialization.data(withJSONObject: gesture.logFields), as: UTF8.self)
        #expect(RemoteGesture.parse(line) == gesture)
    }
}

@Test func theDraftsStateIsOneLine() {
    #expect(remoteDraftLine(open: true) == "{\"draft\":\"open\"}\n")
    #expect(remoteDraftLine(open: false) == "{\"draft\":\"closed\"}\n")
}

@Test func theDpadAndStopAreRead() {
    for direction in Direction.allCases {
        #expect(RemoteGesture.parse(#"{"g":"dpad","dir":"\#(direction.rawValue)"}"#) == .dpad(direction))
    }
    #expect(RemoteGesture.parse(#"{"g":"dpad","dir":"middle"}"#) == nil)
    #expect(RemoteGesture.parse(#"{"g":"dpad"}"#) == nil)
    #expect(RemoteGesture.parse(#"{"g":"stop"}"#) == .stop(nil))
    // The button whose press stopped speech (decision 9 of specs/parts-listen-between.md); one that
    // isn't a button stops as an older phone's does.
    #expect(RemoteGesture.parse(#"{"g":"stop","button":"A"}"#) == .stop(.a))
    #expect(RemoteGesture.parse(#"{"g":"stop","button":"Y"}"#) == .stop(.y))
    #expect(RemoteGesture.parse(#"{"g":"stop","button":"Z"}"#) == .stop(nil))
    #expect(RemoteGesture.parse(#"{"g":"stop","button":7}"#) == .stop(nil))
}

@Test func anythingElseIsNoGesture() {
    for line in ["", "stop", "[]", #"{"kind":"double"}"#, #"{"g":7}"#, #"{"g":"Z","kind":"tap"}"#,
                 #"{"g":"L","kind":"triple"}"#, #"{"g":"L"}"#, #"{"g":"L","kind":"double""#] {
        #expect(RemoteGesture.parse(line) == nil)
    }
}

@Test func eachGestureLogsItsNameAndKind() {
    #expect(RemoteGesture.double(.l).logFields == ["g": "L", "kind": "double"])
    #expect(RemoteGesture.take(.a, text: "Run the tests.").logFields == ["g": "A", "kind": "take"])
    #expect(RemoteGesture.dpad(.left).logFields == ["g": "dpad", "dir": "left"])
    #expect(RemoteGesture.stop(nil).logFields == ["g": "stop"])
    #expect(RemoteGesture.stop(.a).logFields == ["g": "stop", "button": "A"])
    // Every gesture's fields read back as the same gesture.
    for gesture in [RemoteGesture.tap(.x), .double(.select), .hold(.b), .dpad(.up), .stop(nil), .stop(.a), .tap(.y)] {
        let line = String(decoding: try! JSONSerialization.data(withJSONObject: gesture.logFields), as: UTF8.self)
        #expect(RemoteGesture.parse(line) == gesture)
    }
}

@Test func linesAreCutAtEachNewlineAndAPartLineWaits() {
    var buffer = LineBuffer()
    #expect(buffer.append(Data(#"{"g":"stop"}"#.utf8)) == [])
    #expect(buffer.append(Data("\n{\"g\":\"dpad\",".utf8)) == [#"{"g":"stop"}"#])
    #expect(buffer.append(Data("\"dir\":\"up\"}\r\n\n{\"g\":\"stop\"}\n".utf8)) == [#"{"g":"dpad","dir":"up"}"#, #"{"g":"stop"}"#])
    #expect(buffer.append(Data()) == [])
}

@Test func theLayoutMatchesItsFixture() throws {
    // The bridge's and the phone's tests read the fixture: a change here fails until it is updated.
    #expect(String(decoding: remoteLayout(), as: UTF8.self) == (try fixture("remote-layout.json")))
}

@Test func theLayoutComesFromTheListenersOwnValues() throws {
    let layout = try #require(JSONSerialization.jsonObject(with: remoteLayout()) as? [String: Any])
    #expect(layout["double_tap_window_ms"] as? Int == Int(doubleTapWindow * 1000))
    #expect(layout["dpad"] as? [String] == ["left", "right", "up", "down"])   // assignedDirections
    // A's mode, which Mac mode follows (decision 31): parts by default, hold-to-send when set.
    #expect(layout["a_mode"] as? String == "parts")
    let held = try #require(JSONSerialization.jsonObject(with: remoteLayout(aMode: .holdToSend)) as? [String: Any])
    #expect(held["a_mode"] as? String == "hold-to-send")
    let buttons = try #require(layout["buttons"] as? [String: [String: Any]])
    #expect(Set(buttons.keys) == Set(Button.allCases.map(\.rawValue)))
    for button in Button.allCases {
        let entry = try #require(buttons[button.rawValue])
        #expect(entry["kinds"] as? [String] == remoteKinds(button).map(\.rawValue))
        let time = remoteKinds(button).contains(.take) ? "shortest_take_ms" : "hold_ms"
        #expect(entry[time] as? Int == Int((minimumHold(button) * 1000).rounded()))
    }
    #expect(buttons["START"]?["max_take_ms"] as? Int == Int(startMaxTake * 1000))
}

@Test func aCueIsOneLine() {
    #expect(remoteCueLine(.tick) == "{\"cue\":\"tick\"}\n")
    #expect(remoteCueLine(.done) == "{\"cue\":\"done\"}\n")
    #expect(remoteCueLine(.nothing) == "{\"cue\":\"nothing\"}\n")
    #expect(remoteCueLine(.sent) == "{\"cue\":\"sent\"}\n")   // a tap sending A's kept parts (decision 32)
    // A draft's kept part has no tone, so no cue (decision 28), and a Y tap's cancel of the parts is
    // the nothing cue, with no cue of its own (decision 32).
    #expect(RemoteCue.allCases == [.tick, .done, .nothing, .sent])
}

// The visual server's line on run/focus.sock (specs/mac-visual-mobile.md): a tap on a sidebar row.

@Test func aFocusLineCarriesItsTab() {
    #expect(focusTab(line: #"{"tab":"023F3A85-2DFF-4BA8-90FA-828F650460A7"}"#) == "023F3A85-2DFF-4BA8-90FA-828F650460A7")
    #expect(focusTab(line: #"{"tab":"FX-A3"}"#) == "FX-A3")
    #expect(focusTab(line: #"{"tab":"a_b.c"}"#) == "a_b.c")
}

@Test func onlyATabIDIsAFocusLine() {
    for line in ["", "FX-A3", "{}", #"{"tab":""}"#, #"{"tab":3}"#, #"{"g":"dpad","dir":"left"}"#,
                 #"{"tab":"-A3"}"#, #"{"tab":"A3 B"}"#, #"{"tab":"A3/../B"}"#, #"{"tab":"é1"}"#,
                 #"{"tab":"A3\n"}"#, "{\"tab\":\"" + String(repeating: "a", count: 65) + "\"}"] {
        #expect(focusTab(line: line) == nil, "\(line)")
    }
    #expect(validTabID(String(repeating: "a", count: 64)))
}
