import Foundation
import Testing
@testable import VoiceCore

// A's draft's text (Draft.swift, specs/multi-segment-prompts.md). `append` is mutating, so each call
// is compared (`== true`) rather than passed bare, which #expect can't expand.

@Test func aDraftJoinsItsSegmentsWithOneLineBreak() {
    var draft = Draft(anchor: "supa-abc")
    #expect(draft.isEmpty && draft.text == "")
    #expect(draft.append("First, look at the listener.") == true)
    #expect(draft.append("Then the bridge.") == true)
    #expect(draft.append("And tell me which is slower.") == true)
    #expect(draft.text == "First, look at the listener.\nThen the bridge.\nAnd tell me which is slower.")
    #expect(draft.segments.count == 3)
    #expect(draft.anchor == "supa-abc")
}

@Test func aSegmentsOwnWhitespaceIsCollapsed() {
    var draft = Draft(anchor: nil)
    #expect(draft.append("  two   spaces\tand a tab \n and a newline  ") == true)
    #expect(draft.append("\r\nsecond\n") == true)
    #expect(draft.text == "two spaces and a tab and a newline\nsecond")
}

@Test func aChatTabGetsTheSegmentsOnOneLine() {
    // Decision 29: the chat program sends each line it reads.
    var draft = Draft(anchor: "supa-chat")
    #expect(draft.append("First part.") == true)
    #expect(draft.append("second\npart") == true)
    #expect(draft.line == "First part. second part")
    #expect(!draft.line.contains("\n"))
}

// The part markers (specs/scribe-stt.md D4 and D21): with `marks` (the scribe-batch engine), graded by
// the gap from one desk part's release to the next one's press; a phone part on either side gets the
// break alone; without `marks`, the draft is as before.

private func at(_ seconds: Double) -> Date { Date(timeIntervalSinceReferenceDate: 1000 + seconds) }
private func part(_ pressed: Double, _ released: Double) -> Draft.PartTimes { .init(pressed: at(pressed), released: at(released)) }

@Test func desksPartsGetGradedMarkers() {
    var draft = Draft(anchor: "supa-abc", marks: true)
    #expect(draft.append("one", times: part(0, 3)) == true)
    #expect(draft.append("two", times: part(3.5, 6)) == true)     // 0.5 s
    #expect(draft.append("three", times: part(7.5, 9)) == true)   // 1.5 s
    #expect(draft.append("four", times: part(14, 15)) == true)    // 5 s
    #expect(draft.text == "one\n[next part] two\n[next part, short pause] three\n[next part, long pause] four")
    #expect(draft.line == "one [next part] two [next part, short pause] three [next part, long pause] four")
}

@Test func aPhonePartBesideADeskPartGetsTheBreakAlone() {
    var draft = Draft(anchor: "supa-abc", marks: true)
    #expect(draft.append("desk", times: part(0, 1)) == true)
    #expect(draft.append("phone") == true)
    #expect(draft.append("desk again", times: part(10, 11)) == true)
    #expect(draft.text == "desk\nphone\ndesk again")
}

@Test func anEmptyPartIsNotKeptSoTheGapRunsFromTheKeptOne() {
    var draft = Draft(anchor: nil, marks: true)
    #expect(draft.append("kept", times: part(0, 1)) == true)
    #expect(draft.append("  ", times: part(1.2, 1.4)) == false)
    #expect(draft.append("next", times: part(2.6, 3)) == true)   // 1.6 s from "kept", not 1.2 s from the empty one
    #expect(draft.text == "kept\n[next part, short pause] next")
}

@Test func withoutMarksTheDraftIsAsBefore() {
    var draft = Draft(anchor: nil)
    #expect(draft.append("one", times: part(0, 1)) == true)
    #expect(draft.append("two", times: part(10, 11)) == true)
    #expect(draft.text == "one\ntwo")
    #expect(draft.line == "one two")
}

// Where a refused send's anchor is (decision 27): in front, behind (brought to the front first, as
// L's jump to a request does), or closed.

private let anchorLayout = Layout(worktrees: [
    Worktree(id: "%2Fr%2Fvoice%2F", tabs: ["V1-AB", "V2-CD"], focusedTab: "V2-CD"),
    Worktree(id: "%2Fr%2Farch%2F", tabs: ["R1-EF"], focusedTab: "R1-EF"),
], focusedWorktree: "%2Fr%2Fvoice%2F", claude: [:])

@Test func anAnchorInFrontStaysWhereItIs() {
    #expect(draftAnchorPlace(anchorLayout, anchor: "supa-v2-cd", gone: false) == .inFront)
}

@Test func anAnchorBehindIsBroughtToTheFront() {
    // Another tab in the worktree in front: only the tab is focused.
    #expect(draftAnchorPlace(anchorLayout, anchor: "supa-v1-ab", gone: false)
            == .behind(NavTarget(worktree: "%2Fr%2Fvoice%2F", tab: "V1-AB", focusTab: true)))
    // A tab in another worktree: its worktree is focused first, and the tab keeps its ID's case.
    #expect(draftAnchorPlace(anchorLayout, anchor: "supa-r1-ef", gone: false)
            == .behind(NavTarget(worktree: "%2Fr%2Farch%2F", tab: "R1-EF", focusTab: false)))
}

@Test func anAnchorWhoseSessionIsGoneIsClosed() {
    // Closed (its zmx session gone): the draft is dropped, wherever the layout read puts the tab.
    #expect(draftAnchorPlace(anchorLayout, anchor: "supa-gone", gone: true) == .closed)
    #expect(draftAnchorPlace(anchorLayout, anchor: "supa-v2-cd", gone: true) == .closed)
    let none = Layout(worktrees: [], focusedWorktree: nil, claude: [:])
    #expect(draftAnchorPlace(none, anchor: "supa-v1-ab", gone: true) == .closed)
}

@Test func anAnchorInNoWorktreeWithItsSessionRunningIsUnfound() {
    // A Supacode read that failed, or an archived worktree: kept, not dropped.
    #expect(draftAnchorPlace(anchorLayout, anchor: "supa-gone", gone: false) == .unfound)
    let none = Layout(worktrees: [], focusedWorktree: nil, claude: [:])
    #expect(draftAnchorPlace(none, anchor: "supa-v1-ab", gone: false) == .unfound)
}

private let closedAnchor = "supa-0a5b696f-696d-49d0-ae0c-670e4a78c0c7"
private let liveList = """
      name=supa-95515f55-beb2-4ebb-b531-d450095c47b6\tpid=82786\tclients=1\tcreated=1795902629
      name=supa-99a27d9d-8b31-4121-85cb-431375d2b458\tpid=37818\tclients=1\tcreated=1795960602
    """

@Test func anAnchorIsGoneWhenAGoodListLeavesItOut() {
    // The evidence of 2026-11-29: the anchor's tab closed by an L hold, its session gone from zmx.
    #expect(draftAnchorGone(anchor: closedAnchor, list: liveList, status: 0))
    #expect(!draftAnchorGone(anchor: "supa-99a27d9d-8b31-4121-85cb-431375d2b458", list: liveList, status: 0))
}

@Test func aFailedOrEmptyZmxListIsNoEvidence() {
    // A non-zero exit, even with lines printed; nothing printed; zmx's own "none" line.
    #expect(!draftAnchorGone(anchor: closedAnchor, list: liveList, status: 1))
    #expect(!draftAnchorGone(anchor: closedAnchor, list: "", status: 0))
    #expect(!draftAnchorGone(anchor: closedAnchor, list: "no sessions found in /tmp/zmx\n", status: 0))
}

@Test func anAnchorListedInAnyStateIsPresent() {
    // A session zmx lists with no pid, an error or while cleaning up is not "gone": the line names it.
    let troubled = liveList + "\n  name=\(closedAnchor)\terr=ConnectionRefused\tstatus=cleaning up\n"
    #expect(!draftAnchorGone(anchor: closedAnchor, list: troubled, status: 0))
    let noPid = "  name=\(closedAnchor)\tclients=0\n"
    #expect(!draftAnchorGone(anchor: closedAnchor, list: noPid, status: 0))
}

@Test func onlyAPartJoiningKeptPartsAsksWhetherTheAnchorIsClosed() {
    var asked: [String] = []
    let gone: (String) -> Bool = { asked.append($0); return true }
    // The opening part: the draft has no part yet, so its new anchor is never asked about.
    var draft = Draft(anchor: "supa-v1-ab")
    #expect(!draft.anchorClosed(gone))
    #expect(asked.isEmpty)
    // With a part kept, the anchor is asked about, and its answer decides.
    draft.append("one")
    #expect(draft.anchorClosed(gone))
    #expect(asked == ["supa-v1-ab"])
    #expect(!draft.anchorClosed { _ in false })
    // No anchor (no tab in front at the opening press): never asked, never dropped.
    var tabless = Draft(anchor: nil)
    tabless.append("one")
    #expect(!tabless.anchorClosed(gone))
    #expect(asked.count == 1)
}

// The line owed after a closed tab's drop (ClosedTabWindow): every A press until it has been heard to its
// end is swallowed, and its end says the line again unless one still plays.

/// The mutating calls, outside #expect, which can't make them.
private func dropped(_ window: inout ClosedTabWindow, at time: Double, aDown: Bool = false) -> Bool {
    window.dropped(at: time, aDown: aDown)
}
private func pressed(_ window: inout ClosedTabWindow, at time: Double) -> Bool { window.aPressed(at: time) }
private func ended(_ window: inout ClosedTabWindow, at time: Double) -> Bool? { window.pressEnded(at: time) }

/// A drop at 100 whose line is said at once, as the listener does.
private func droppedAndSaid() -> ClosedTabWindow {
    var window = ClosedTabWindow()
    #expect(dropped(&window, at: 100))
    window.lineStarted(at: 100)
    return window
}

@Test func aSendTapDuringTheLineIsSwallowedAndOwesTheLine() {
    // The likeliest case: the send tap lands in the line's lead. It is no tap, and it stops no speech;
    // at its release, with the line still playing, nothing more is said.
    var window = droppedAndSaid()
    #expect(pressed(&window, at: 100.4))
    #expect(window.swallowing)
    #expect(ended(&window, at: 100.55) == false)
    #expect(ended(&window, at: 100.6) == nil)   // asked once
    // Once the line has played to its end it is paid, and the next press is a press again.
    window.lineEnded(heard: true)
    #expect(!pressed(&window, at: 104))
    #expect(ended(&window, at: 104.2) == nil)
}

@Test func aPressAfterTheLineWasStoppedOwesItAgain() {
    // Another press (a D-pad step, a Y) stopped the line: it stays owed, so the next A press is
    // swallowed, and its end, with no line playing, says it again.
    var window = droppedAndSaid()
    window.lineEnded(heard: false)
    #expect(pressed(&window, at: 101.5))
    #expect(ended(&window, at: 101.7) == true)
    window.lineStarted(at: 101.7)
    // A double tap's second press, a failed take, an X or lock drop all end a press the same way.
    #expect(pressed(&window, at: 101.9))
    window.lineEnded(heard: false)
    #expect(ended(&window, at: 102) == true)
}

@Test func aPressDownAtTheDropIsSwallowed() {
    // A part recording, or a tap not yet released, as the drop reaches main: swallowed with the rest.
    // The line plays during it, so its end says nothing more while the line still plays.
    var window = ClosedTabWindow()
    #expect(dropped(&window, at: 100, aDown: true))
    window.lineStarted(at: 100)
    #expect(ended(&window, at: 102) == false)
    // With none down, nothing is swallowed until a press.
    var other = ClosedTabWindow()
    #expect(dropped(&other, at: 100))
    #expect(ended(&other, at: 101) == nil)
}

@Test func aDropWhileTheLinePlaysDoesNotSayItOverItself() {
    var window = droppedAndSaid()
    #expect(!dropped(&window, at: 101))   // a second drop: the first line still plays
    window.lineEnded(heard: false)
    #expect(dropped(&window, at: 102))
}

@Test func aHungLineStopsCountingAtTheCap() {
    var window = droppedAndSaid()   // its va-speak never exits (Mac mode's POST)
    #expect(window.isPlaying(at: 100 + closedTabLineCap - 0.1))
    #expect(!window.isPlaying(at: 100 + closedTabLineCap))
    #expect(!window.isOwed(at: 100 + closedTabLineCap))
    #expect(!pressed(&window, at: 100 + closedTabLineCap + 1))
    // A later drop's line isn't held open by the hung one: once it exits, none plays.
    #expect(dropped(&window, at: 200))
    window.lineStarted(at: 200)
    window.lineEnded(heard: false)
    #expect(!window.isPlaying(at: 200.5))
}

@Test func theCapCoversALineOnTheCallLink() {
    // 1250 ms of lead on the Shokz's call link, about 2 s of speech, and the first byte: about 4.5 s.
    #expect(closedTabLineCap >= 1.25 + 2 + 1.25)
}

@Test func aClosedAnchorSaysTheDraftIsDropped() {
    #expect(draftTabClosedSpeech == "The draft's tab is closed. Draft dropped.")
    #expect(draftTabUnfoundSpeech == "Couldn't find the draft's tab.")
}

@Test func aRefusalBroughtToTheFrontSaysTheTabFirst() {
    #expect(draftRefusedSpeech(name: "Voice actions", refusal: answerRequestFirstSpeech)
            == "Voice actions. \(answerRequestFirstSpeech)")
}

@Test func aRequestVaSendFindsIsSaidFromTheAnchor() {
    // va-send's exit 3: a request came after the listener's own check.
    #expect(draftSendRefusal(sendExit: 3) == .fromAnchor)
    #expect(draftSendRefusal(sendExit: 0) == .none)
    // Its other refusals are said as A's are.
    #expect(draftSendRefusal(sendExit: 2) == .say(noSessionSpeech))
    #expect(draftSendRefusal(sendExit: 4) == .say(refusalSpeech(sendExit: 4)!))
    #expect(draftSendRefusal(sendExit: 1) == .say("Couldn't send that."))
}

@Test func anEmptySegmentIsNotKept() {
    var draft = Draft(anchor: "supa-abc")
    #expect(draft.append("") == false)
    #expect(draft.append(" \n\t ") == false)
    #expect(draft.isEmpty)
    #expect(draft.append("one") == true)
    #expect(draft.append("  ") == false)
    #expect(draft.text == "one")
}
