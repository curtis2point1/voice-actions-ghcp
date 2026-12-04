import Foundation
import Testing
@testable import VoiceCore

// AO-13: a tab reached by a click or the keyboard plays its waiting summary once it has stayed in
// front about a second, unless the listener brought it there.

@Test func arrivalActsOnceAfterTheTabStaysInFront() {
    var watch = ArrivalWatch()
    // The listener's start: the tab in front then is never acted on.
    #expect(watch.observe(tab: "AAA", now: 0, listenerMoved: false) == nil)
    #expect(watch.observe(tab: "AAA", now: 1, listenerMoved: false) == nil)
    // A click to B: seen at 2.3, still there a second later, acted on once.
    #expect(watch.observe(tab: "BBB", now: 2.3, listenerMoved: false) == nil)
    #expect(watch.pending)
    #expect(watch.observe(tab: "BBB", now: 3.3, listenerMoved: false) == "supa-bbb")
    #expect(watch.observe(tab: "BBB", now: 4.3, listenerMoved: false) == nil)
    #expect(watch.observe(tab: "bbb", now: 5.3, listenerMoved: false) == nil)   // the same session, any case
}

@Test func arrivalWaitsOutTheDwellAndIgnoresFlicking() {
    var watch = ArrivalWatch()
    _ = watch.observe(tab: "AAA", now: 0, listenerMoved: false)
    _ = watch.observe(tab: "BBB", now: 1, listenerMoved: false)
    // Gone a second later: B is never acted on, and C starts its own wait.
    #expect(watch.observe(tab: "CCC", now: 2, listenerMoved: false) == nil)
    #expect(watch.observe(tab: "CCC", now: 2.5, listenerMoved: false) == nil)   // under the dwell
    #expect(watch.observe(tab: "CCC", now: 2.95, listenerMoved: false) == "supa-ccc")   // a tick a little early
}

@Test func arrivalLeavesTheListenersOwnMovesAlone() {
    var watch = ArrivalWatch()
    _ = watch.observe(tab: "AAA", now: 0, listenerMoved: false)
    // A D-pad or L landing already said it.
    #expect(watch.observe(tab: "BBB", now: 1, listenerMoved: true) == nil)
    #expect(watch.observe(tab: "BBB", now: 2, listenerMoved: false) == nil)
    #expect(watch.observe(tab: "BBB", now: 5, listenerMoved: false) == nil)
    // Then a click back to A is an arrival.
    _ = watch.observe(tab: "AAA", now: 6, listenerMoved: false)
    #expect(watch.observe(tab: "AAA", now: 7, listenerMoved: false) == "supa-aaa")
}

@Test func listenerMoveCountsForItsTabWithinTheWindow() {
    let move = ListenerMove(at: 10, tab: "BBB")
    #expect(move.brought("bbb", now: 11))
    #expect(!move.brought("CCC", now: 11))   // a click elsewhere just after an L jump is a click
    #expect(!move.brought("BBB", now: 10 + listenerMoveWindow))
    // Y's new tab and "open <repo>": the tab isn't known, so any new tab in the window is the move's.
    #expect(ListenerMove(at: 10, tab: nil).brought("CCC", now: 12))
    #expect(!ListenerMove(at: 10, tab: nil).brought("CCC", now: 13))
}

@Test func arrivalPlaysTheNewestWaitingSummary() {
    let names = ["1794930703.5.txt", "1794930600.25.txt", "notes.json"]
    #expect(arrivalAction(session: "supa-b", waiting: names, voiceTab: true, request:false, recording: false, speaking: false,
                          played: []) == .play("1794930703.5.txt"))
    #expect(arrivalAction(session: "supa-b", waiting: ["x.json"], voiceTab: true, request:false, recording: false, speaking: false,
                          played: []) == .nothing("nothing waiting"))
    #expect(arrivalAction(session: "supa-b", waiting: [], voiceTab: true, request:true, recording: false, speaking: false,
                          played: []) == .nothing("nothing waiting"))
}

@Test func bReplayDeletesTheWaitingFileOnlyWhenItIsTheSavedSummary() {
    // AO-13 review: cut off after its download by a press that doesn't move (an L double tap,
    // Select), then heard in full by B's replay: its waiting file goes, so a click won't play it again.
    let saved = SavedSummary(text: " The tests pass. ", format: "pcm")
    #expect(savedWaiting(saved, waiting: [(file: "/w/1.txt", text: "The tests pass.\n")]) == ["/w/1.txt"])
    // A newer summary waiting while an older one is saved is never deleted unheard.
    #expect(savedWaiting(saved, waiting: [(file: "/w/2.txt", text: "Something new.")]) == [])
    #expect(savedWaiting(saved, waiting: []) == [])
}

@Test func arrivalSaysNothingWithVoiceOff() {
    // va-voice off removes the marks and the switch but keeps run/waiting/: a click stays silent,
    // even with a request waiting, and records nothing as played.
    #expect(arrivalAction(session: "supa-b", waiting: ["100.txt"], voiceTab: false, request: false, recording: false,
                          speaking: false, played: []) == .nothing("voice off"))
    #expect(arrivalAction(session: "supa-b", waiting: ["100.txt"], voiceTab: false, request: true, recording: false,
                          speaking: false, played: []) == .nothing("voice off"))
}

@Test func arrivalNeverPlaysOverATakeOrSpeech() {
    let names = ["100.txt"]
    #expect(arrivalAction(session: "supa-b", waiting: names, voiceTab: true, request:false, recording: true, speaking: false,
                          played: []) == .nothing("take"))
    #expect(arrivalAction(session: "supa-b", waiting: names, voiceTab: true, request:true, recording: false, speaking: true,
                          played: []) == .nothing("speech"))
}

@Test func arrivalSaysAWaitingRequestInsteadAndPlaysEachSummaryOnce() {
    let names = ["100.txt"]
    #expect(arrivalAction(session: "supa-b", waiting: names, voiceTab: true, request:true, recording: false, speaking: false,
                          played: []) == .request)
    let played: Set<String> = [arrivalKey(session: "supa-b", file: "100.txt")]
    #expect(arrivalAction(session: "supa-b", waiting: names, voiceTab: true, request:false, recording: false, speaking: false,
                          played: played) == .nothing("played"))
    // A newer summary in that tab plays.
    #expect(arrivalAction(session: "supa-b", waiting: ["100.txt", "200.txt"], voiceTab: true, request:false, recording: false,
                          speaking: false, played: played) == .play("200.txt"))
    var watch = ArrivalWatch()
    watch.markPlayed(arrivalKey(session: "supa-b", file: "100.txt"))
    #expect(watch.played == played)
}
