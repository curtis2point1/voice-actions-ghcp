import Foundation
import Testing
@testable import VoiceCore

// D-pad left and right: every tab, in every worktree, in the order each was last in front, round and
// round in either direction, with no time limit.

let voice = "%2Fr%2Fvoice-actions%2F", ops = "%2Fr%2Fai-ops%2F"

/// Two worktrees: voice-actions with V1, V2 and V3, ai-ops with A1 and A2.
let walkTrees = Layout(worktrees: [
    Worktree(id: voice, tabs: ["V1", "V2", "V3"], focusedTab: "V1"),
    Worktree(id: ops, tabs: ["A1", "A2"], focusedTab: "A1"),
], focusedWorktree: voice, claude: [:])

/// The layout with `front` in front.
func walkLayout(front: String) -> Layout { walkTrees.focusing(tab: front) }

func stops(_ order: [TabStop]) -> [String] { order.map(\.tab) }

/// Presses `directions` in turn, each from the tab the last one landed on, and returns where they went.
func walk(_ history: inout TabHistory, from front: String, _ directions: [Direction]) -> [String] {
    var front = front
    var landed: [String] = []
    for direction in directions {
        guard let target = history.press(direction, layout: walkLayout(front: front), focusedTab: front) else { break }
        landed.append(target.tab)
        front = target.tab
    }
    return landed
}

@Test func theTabInFrontMovesToTheFrontOfTheList() {
    var history = TabHistory(recent: ["V1", "A2", "V3"])
    history.observe(focusedTab: "V3")
    #expect(history.recent == ["V3", "V1", "A2"])
    history.observe(focusedTab: "V3")                                    // still in front: no change
    #expect(history.recent == ["V3", "V1", "A2"])
    history.observe(focusedTab: "a2")                                    // tab IDs match by their session
    #expect(history.recent == ["a2", "V3", "V1"])
    history.observe(focusedTab: "V2")                                    // a tab never seen joins at the front
    #expect(history.recent == ["V2", "a2", "V3", "V1"])
    var long = TabHistory()
    for n in 0..<300 { long.observe(focusedTab: "T\(n)") }
    #expect(long.recent.count == 300)                                    // no length cap
    #expect(long.recent.first == "T299")
}

@Test func closedTabsAreDroppedWhenAPressReadsTheLayout() {
    var history = TabHistory(recent: ["V1", "GONE", "a2", "V3"])
    history.prune(to: walkTrees)
    #expect(history.recent == ["V1", "a2", "V3"])
    history.prune(to: Layout(worktrees: [], focusedWorktree: nil, claude: [:]))   // Supacode not answering
    #expect(history.recent == ["V1", "a2", "V3"])
}

@Test func theListIsSavedAsAJSONArray() {
    let data = recentTabsJSON(["9BE7C661-878C-49D0-B9A6-9F24484142FB", "A2"])
    #expect(String(decoding: data, as: UTF8.self) == #"["9BE7C661-878C-49D0-B9A6-9F24484142FB","A2"]"# + "\n")
    #expect(parseRecentTabs(data) == ["9BE7C661-878C-49D0-B9A6-9F24484142FB", "A2"])
    #expect(parseRecentTabs(recentTabsJSON([])) == [])
    #expect(parseRecentTabs(nil) == [])                                  // no file yet
    for text in ["not json", "{}", "[1,2]", #"{"tabs":["A2"]}"#] {
        #expect(parseRecentTabs(Data(text.utf8)) == [], "\(text)")
    }
    #expect(parseRecentTabs(Data(#"["A2",""]"#.utf8)) == ["A2"])
}

@Test func theOrderIsTheRecentTabsThenTheUnseenWithTheTabInFrontFirst() {
    // Recent tabs still in the layout (GONE is closed; v1 matches V1), then the unseen ones in layout
    // order, worktree by worktree, with the tab in front moved to the start.
    let order = walkOrder(walkLayout(front: "V2"), recent: ["A2", "GONE", "v1", "A2"])
    #expect(stops(order) == ["V2", "A2", "V1", "V3", "A1"])
    #expect(order[1] == TabStop(worktree: ops, tab: "A2"))
    #expect(stops(walkOrder(walkLayout(front: "V1"), recent: [])) == ["V1", "V2", "V3", "A1", "A2"])
    let noFront = Layout(worktrees: walkTrees.worktrees, focusedWorktree: nil, claude: [:])
    #expect(stops(walkOrder(noFront, recent: ["A2"])) == ["A2", "V1", "V2", "V3", "A1"])
}

@Test func rightGoesToTheLastTabInFrontAndLeftToTheOldest() {
    var history = TabHistory(recent: ["V1", "A2", "V3"])
    // Order: V1 (in front), A2, V3, then the unseen V2 and A1.
    #expect(history.press(.right, layout: walkLayout(front: "V1"), focusedTab: "V1")
            == NavTarget(worktree: ops, tab: "A2", focusTab: false))
    #expect(history.walk?.position == 1)
    #expect(history.walk?.presses == 1)
    #expect(stops(history.walk?.order ?? []) == ["V1", "A2", "V3", "V2", "A1"])
    var left = TabHistory(recent: ["V1", "A2", "V3"])
    #expect(left.press(.left, layout: walkLayout(front: "V1"), focusedTab: "V1")
            == NavTarget(worktree: ops, tab: "A1", focusTab: false))
    #expect(left.walk?.position == 4)
    var near = TabHistory(recent: ["V1", "V3"])
    #expect(near.press(.right, layout: walkLayout(front: "V1"), focusedTab: "V1")
            == NavTarget(worktree: voice, tab: "V3", focusTab: true))    // in the worktree in front: the tab only
}

@Test func eachDirectionGoesRoundEveryTabAndWraps() {
    var right = TabHistory(recent: ["V1", "A2", "V3"])
    #expect(walk(&right, from: "V1", Array(repeating: .right, count: 6)) == ["A2", "V3", "V2", "A1", "V1", "A2"])
    var left = TabHistory(recent: ["V1", "A2", "V3"])
    #expect(walk(&left, from: "V1", Array(repeating: .left, count: 6)) == ["A1", "V2", "V3", "A2", "V1", "A1"])
    // Only a move to another worktree focuses the worktree too.
    var across = TabHistory(recent: ["V1", "A2", "V3"])
    var front = "V1"
    var focusTab: [Bool] = []
    for _ in 0..<5 {
        let target = across.press(.right, layout: walkLayout(front: front), focusedTab: front)!
        focusTab.append(target.focusTab)
        front = target.tab
    }
    #expect(focusTab == [false, false, true, false, false])
}

@Test func theOtherDirectionGoesBackTheWayItCame() {
    var history = TabHistory(recent: ["V1", "A2", "V3"])
    #expect(walk(&history, from: "V1", [.right, .right, .left, .left, .left]) == ["A2", "V3", "A2", "V1", "A1"])
    #expect(history.walk?.presses == 5)
    #expect(history.walk?.position == 4)
}

@Test func aWalkHasNoTimeLimit() {
    // Mac mode, 2026-11-14: each name finished on the phone 3 to 5 s after its press and the next press
    // came 4 to 11 s later; with a 3 s limit each started a new walk, back and forth between two tabs.
    // Now the poll sees the walk's tab in front for as long as it stays there, a tab is worked on
    // between presses, and the next press still goes on round.
    var history = TabHistory(recent: ["V1", "A2", "V3"])
    var front = "V1"
    for expected in ["A2", "V3", "V2", "A1", "V1"] {
        #expect(history.press(.right, layout: walkLayout(front: front), focusedTab: front)?.tab == expected)
        front = expected
        for _ in 0..<3600 { history.observe(focusedTab: front) }       // an hour on that tab
        #expect(history.recent == ["V1", "A2", "V3"])                    // the walk's own moves reorder nothing
    }
    #expect(history.walk?.presses == 5)
    // A continued press steps along the frozen order, whatever layout it is given.
    let empty = Layout(worktrees: [], focusedWorktree: nil, claude: [:])
    #expect(history.press(.right, layout: empty, focusedTab: "V1")?.tab == "A2")
}

@Test func theWalkEndsWhenSomethingElseMovesTheFocus() {
    let started = TabWalk(order: [TabStop(worktree: voice, tab: "V1"), TabStop(worktree: ops, tab: "A2")],
                          position: 1, presses: 1)
    #expect(started.continues(focusedTab: "A2"))
    #expect(started.continues(focusedTab: "a2"))
    #expect(!started.continues(focusedTab: "V3"))                        // the mouse, L, Y's new tab
    #expect(!started.continues(focusedTab: nil))

    // A press after the mouse moved the focus to V2 starts a new walk: where the last walk stopped
    // (A2) and the tab in front (V2) are recorded first.
    var history = TabHistory(recent: ["V1", "A2", "V3"])
    #expect(history.press(.right, layout: walkLayout(front: "V1"), focusedTab: "V1")?.tab == "A2")
    #expect(history.press(.right, layout: walkLayout(front: "V2"), focusedTab: "V2")?.tab == "A2")
    #expect(history.walk?.presses == 1)
    #expect(history.recent == ["V2", "A2", "V1", "V3"])

    // The poll after L moved the focus mid-walk: where the walk stopped, then the tab in front. Only
    // where it stopped counts, not the tabs it passed through.
    var polled = TabHistory(recent: ["V1", "A2", "V3"])
    #expect(walk(&polled, from: "V1", [.right, .right]) == ["A2", "V3"])
    polled.observe(focusedTab: "A1")
    #expect(polled.recent == ["A1", "V3", "V1", "A2"])
    #expect(polled.walk == nil)
    // The next right goes back to where the walk stopped.
    #expect(polled.press(.right, layout: walkLayout(front: "A1"), focusedTab: "A1")?.tab == "V3")
}

@Test func aWalkSkipsATabClosedMeanwhile() {
    var history = TabHistory(recent: ["V1", "A2", "V3"])
    #expect(walk(&history, from: "V1", [.right]) == ["A2"])           // order V1, A2, V3, V2, A1
    let noV3 = Layout(worktrees: [Worktree(id: voice, tabs: ["V1", "V2"], focusedTab: "V1"),
                                  Worktree(id: ops, tabs: ["A1", "A2"], focusedTab: "A2")],
                      focusedWorktree: ops, claude: [:])
    history.prune(to: noV3)
    #expect(stops(history.walk?.order ?? []) == ["V1", "A2", "V2", "A1"])
    #expect(history.walk?.position == 1)
    #expect(history.press(.right, layout: noV3, focusedTab: "A2")?.tab == "V2")
    #expect(history.walk?.presses == 2)

    // The walk's own tab closed: it ends, and where it stopped isn't recorded.
    var closed = TabHistory(recent: ["V1", "A2", "V3"])
    #expect(walk(&closed, from: "V1", [.right]) == ["A2"])
    let noA2 = Layout(worktrees: [walkTrees.worktrees[0], Worktree(id: ops, tabs: ["A1"], focusedTab: "A1")],
                      focusedWorktree: voice, claude: [:])
    closed.prune(to: noA2)
    #expect(closed.walk == nil)
    #expect(closed.recent == ["V1", "V3"])

    // One tab left: the walk ends where it stopped.
    var last = TabHistory(recent: ["V1", "A2"])
    #expect(walk(&last, from: "V1", [.right]) == ["A2"])
    last.prune(to: Layout(worktrees: [Worktree(id: ops, tabs: ["A2"], focusedTab: "A2")], focusedWorktree: ops, claude: [:]))
    #expect(last.walk == nil)
    #expect(last.recent == ["A2"])
}

@Test func aNewWalkRecordsTheTabInFrontTheLaggingPollMissed() {
    // V3 came to the front with the mouse half a second ago; the poll hasn't seen it yet.
    var history = TabHistory(recent: ["A2", "V1"])
    #expect(history.press(.right, layout: walkLayout(front: "V3"), focusedTab: "V3")?.tab == "A2")
    #expect(history.recent == ["V3", "A2", "V1"])
}

@Test func aPressThatDidntLandRecordsNothing() {
    var history = TabHistory(recent: ["V1", "A2", "V3"])
    _ = history.press(.right, layout: walkLayout(front: "V1"), focusedTab: "V1")
    history.dropWalk()                                                   // its focus failed
    #expect(history.walk == nil)
    history.observe(focusedTab: "V1")
    #expect(history.recent == ["V1", "A2", "V3"])
}

@Test func fewerThanTwoTabsIsNowhereToGo() {
    let one = Layout(worktrees: [Worktree(id: voice, tabs: ["V1"], focusedTab: "V1")], focusedWorktree: voice, claude: [:])
    var history = TabHistory(recent: ["V1", "GONE"])
    #expect(history.press(.right, layout: one, focusedTab: "V1") == nil)
    #expect(history.press(.left, layout: one, focusedTab: "V1") == nil)
    #expect(history.walk == nil)
    #expect(history.press(.right, layout: Layout(worktrees: [], focusedWorktree: nil, claude: [:]), focusedTab: nil) == nil)
}

@Test func withNoTabInFrontRightGoesToTheMostRecent() {
    let noFront = Layout(worktrees: walkTrees.worktrees, focusedWorktree: nil, claude: [:])
    var right = TabHistory(recent: ["A2", "V1"])
    #expect(right.press(.right, layout: noFront, focusedTab: nil) == NavTarget(worktree: ops, tab: "A2", focusTab: false))
    var left = TabHistory(recent: ["A2", "V1"])
    #expect(left.press(.left, layout: noFront, focusedTab: nil)?.tab == "A1")
}

@Test func upAndDownGoNowhere() {
    var history = TabHistory(recent: ["V1", "A2"])
    #expect(history.press(.up, layout: walkLayout(front: "V1"), focusedTab: "V1") == nil)
    #expect(history.press(.down, layout: walkLayout(front: "V1"), focusedTab: "V1") == nil)
    #expect(history == TabHistory(recent: ["V1", "A2"]))
}

@Test func aMoveToAnotherWorktreeSaysItsFolderFirst() throws {
    var history = TabHistory(recent: ["V1", "A2", "V3"])
    let pressed = history.press(.right, layout: walkLayout(front: "V1"), focusedTab: "V1")
    let across = try #require(pressed)
    let aiOps = try #require(walkTrees.worktrees.first { $0.id == across.worktree })
    #expect(navigationSpeech(worktree: aiOps, target: across, title: "Answer mode") == "ai ops. Answer mode")
    #expect(navigationSpeech(worktree: aiOps, target: across, title: nil) == "ai ops. Tab 2")
    let back = history.press(.right, layout: walkLayout(front: "A2"), focusedTab: "A2")
    #expect(back == NavTarget(worktree: voice, tab: "V3", focusTab: false))   // from ai-ops: another worktree again
    var near = TabHistory(recent: ["V1", "V3"])
    let pressedNear = near.press(.right, layout: walkLayout(front: "V1"), focusedTab: "V1")
    let same = try #require(pressedNear)
    let voiceTree = try #require(walkTrees.worktrees.first { $0.id == voice })
    #expect(navigationSpeech(worktree: voiceTree, target: same, title: "Voice work") == "Voice work")
    #expect(navigationSpeech(worktree: voiceTree, target: same, title: nil) == "voice actions, tab 3")
}
