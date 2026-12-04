import Foundation
import Testing
@testable import VoiceCore

@Test func dpadFiresOncePerPressAndRearmsUnderHalf() {
    var pad = DpadReader()
    #expect(pad.update(x: 0, y: 0.0039) == nil)          // noise
    #expect(pad.update(x: 0.3, y: 0) == nil)
    #expect(pad.update(x: 1, y: 0) == .right)
    #expect(pad.update(x: 1, y: 0.0039) == nil)          // still held
    #expect(pad.update(x: 0.6, y: 0) == nil)
    #expect(pad.update(x: 0.4, y: 0) == nil)             // re-armed
    #expect(pad.update(x: -1, y: 0) == .left)
    #expect(pad.update(x: 0, y: 0) == nil)
    #expect(pad.update(x: 0, y: 1) == .up)
    #expect(pad.update(x: 0, y: 0) == nil)
    #expect(pad.update(x: 0, y: -0.5) == .down)          // exactly the threshold counts
    #expect(pad.update(x: 0.2, y: 0.49) == nil)
    #expect(pad.update(x: 0.7, y: 0.9) == .up)           // a diagonal goes to the larger axis
}

@Test func dpadStaysDisarmedUntilBothAxesReturn() {
    var pad = DpadReader()
    #expect(pad.update(x: 1, y: 0) == .right)
    #expect(pad.update(x: 0, y: 1) == nil)               // slid from right to up without releasing
    #expect(pad.update(x: 0, y: 0) == nil)
    #expect(pad.update(x: 0, y: 1) == .up)
}

@Test func stepsWrapAtTheEnds() {
    #expect(wrapStep(count: 4, from: 3, by: 1) == 0)
    #expect(wrapStep(count: 4, from: 0, by: -1) == 3)
    #expect(wrapStep(count: 4, from: 1, by: 1) == 2)
    #expect(wrapStep(count: 1, from: 0, by: -1) == 0)
}

let claudeA = ClaudeSession(sessionId: "s-a", cwd: "/r/voice-actions")
let claudeB = ClaudeSession(sessionId: "s-b", cwd: "/r/ai-ops")

/// Six worktrees like the live setup: two with Claude sessions, four without.
func sampleLayout(focused: String?, focusedTab: String = "T3") -> Layout {
    Layout(worktrees: [
        Worktree(id: "%2Fr%2Fai-ops%2F", tabs: ["B1"], focusedTab: "B1"),
        Worktree(id: "%2Fr%2Farch%2F", tabs: ["R1"], focusedTab: "R1"),
        Worktree(id: "%2Fr%2Flife%2F", tabs: ["L1"], focusedTab: "L1"),
        Worktree(id: "%2Fr%2Fvoice-actions%2F", tabs: ["T1", "T2", "T3", "T4"], focusedTab: focusedTab),
        Worktree(id: "%2Fr%2Fdotfiles%2F", tabs: ["D1"], focusedTab: "D1"),
    ], focusedWorktree: focused, claude: ["supa-b1": claudeB, "supa-t2": claudeA, "supa-r9": claudeA])
}

@Test func allFourDirectionsAreAssigned() {
    #expect(assignedDirections == [.left, .right, .up, .down])   // up and down: the window's pages
    #expect(Direction.allCases == [.up, .down, .left, .right])
}

@Test func upAndDownStepTheWindowsPages() {
    #expect(pageStep(.up) == "up")
    #expect(pageStep(.down) == "down")
    #expect(pageStep(.left) == nil)
    #expect(pageStep(.right) == nil)
    #expect(pageMissingSpeech == "No window.")
}

@Test func onlyLeftAndRightAskTheServerToScroll() {
    #expect(scrollPress(.left) == "left")
    #expect(scrollPress(.right) == "right")
    #expect(scrollPress(.up) == nil)   // up and down stay the page switch, on the reply page too
    #expect(scrollPress(.down) == nil)
}

@Test func aScrollAnswerTicksAndAnEdgeAnswerPlaysTheNothingTone() {
    #expect(replyScrollAnswer(status: 0, output: "up\n") == .scrolled)
    #expect(replyScrollAnswer(status: 0, output: "down\n") == .scrolled)
    #expect(replyScrollAnswer(status: 0, output: "top\n") == .atEdge)
    #expect(replyScrollAnswer(status: 0, output: "end\n") == .atEdge)
}

@Test func anyOtherAnswerWalksTheTabs() {
    #expect(replyScrollAnswer(status: 0, output: "no\n") == .walk)        // another page, or no window
    #expect(replyScrollAnswer(status: 0, output: "") == .walk)
    #expect(replyScrollAnswer(status: 0, output: "summary\n") == .walk)
    #expect(replyScrollAnswer(status: 22, output: "bad press\n") == .walk)   // curl --fail on a 400
    #expect(replyScrollAnswer(status: 7, output: "") == .walk)            // nothing listening on the port
    #expect(replyScrollAnswer(status: 28, output: "up") == .walk)         // timed out
    #expect(Double(scrollTimeout)! <= 0.5)
}

@Test func aMoveInTheWorktreeInFrontLeavesItsTabInFront() {
    let layout = sampleLayout(focused: "%2Fr%2Fvoice-actions%2F")
    let moved = layout.after(NavTarget(worktree: "%2Fr%2Fvoice-actions%2F", tab: "T4", focusTab: true))
    #expect(moved.focusedWorktree == "%2Fr%2Fvoice-actions%2F")
    #expect(moved.frontTab == "T4")
    #expect(moved.claude == layout.claude)
    #expect(moved.worktrees.filter { $0.id != "%2Fr%2Fvoice-actions%2F" } ==
            layout.worktrees.filter { $0.id != "%2Fr%2Fvoice-actions%2F" })
}

@Test func aMoveToAnotherWorktreeLeavesThatWorktreeInFront() {
    let layout = sampleLayout(focused: "%2Fr%2Fvoice-actions%2F")
    let moved = layout.after(NavTarget(worktree: "%2Fr%2Fai-ops%2F", tab: "B1", focusTab: false))
    #expect(moved.focusedWorktree == "%2Fr%2Fai-ops%2F")
    #expect(moved.frontTab == "B1")
    #expect(moved.worktrees.first { $0.id == "%2Fr%2Fvoice-actions%2F" }?.focusedTab == "T3")   // keeps its selection
    // A worktree with no selected tab gets the target's.
    let unselected = Layout(worktrees: [
        Worktree(id: "a", tabs: ["A1"], focusedTab: "A1"),
        Worktree(id: "b", tabs: ["B1", "B2"], focusedTab: nil),
    ], focusedWorktree: "a", claude: ["supa-a1": claudeA, "supa-b2": claudeB])
    #expect(unselected.after(NavTarget(worktree: "b", tab: "B2", focusTab: false)).frontTab == "B2")
    #expect(unselected.after(NavTarget(worktree: "gone", tab: "G1", focusTab: false)) == unselected)
}

@Test func theCacheIsReusedOnlyWhileItsTabIsInFrontAndItIsFresh() {
    let cache = NavCache(layout: sampleLayout(focused: "%2Fr%2Fvoice-actions%2F", focusedTab: "T4"), read: 100)
    #expect(cache.reusable(focusedTab: "T4", now: 100.5))
    #expect(cache.reusable(focusedTab: "t4", now: 100.5))                  // tab IDs match by their session
    #expect(!cache.reusable(focusedTab: "T2", now: 100.5))                 // the mouse, L or a new tab moved it
    #expect(!cache.reusable(focusedTab: nil, now: 100.5))
    #expect(!cache.reusable(focusedTab: "T4", now: 100 + navLayoutMaxAge))
    #expect(!cache.reusable(focusedTab: "T4", now: 99))                    // the clock went back
    #expect(!NavCache(layout: sampleLayout(focused: nil), read: 100).reusable(focusedTab: "T4", now: 100.5))
}

@Test func theSpokenNameIsTheTitleOrTheFolderAndPosition() {
    let worktree = Worktree(id: "%2FUsers%2Fc%2Fdev%2Fvoice-actions%2F", tabs: ["T1", "T2"], focusedTab: "T1")
    #expect(spokenName(worktree: worktree, tab: "T2", title: "Voice settings handoff") == "Voice settings handoff")
    #expect(spokenName(worktree: worktree, tab: "T2", title: nil) == "voice actions, tab 2")
    #expect(spokenName(worktree: worktree, tab: "T1", title: "") == "voice actions, tab 1")
    #expect(worktreeFolder("%2FUsers%2Fc%2Fai-ops") == "ai-ops")
    #expect(spokenFolder("%2FUsers%2Fc%2Fai_ops-x%2F") == "ai ops x")
}

@Test func savedSummariesPlayOldestFirstAfterTheName() {
    #expect(waitingFiles(["1794411200.5.txt", "x.tmp", "1794411100.25.txt", "999.txt"])
            == ["999.txt", "1794411100.25.txt", "1794411200.5.txt"])
    #expect(arrivalSpeech(name: "Voice settings handoff", waiting: []) == "Voice settings handoff")
    #expect(arrivalSpeech(name: "ai ops. Answer mode", waiting: ["First done.\n", " ", "Second done."])
            == "ai ops. Answer mode. First done. Second done.")
    #expect(arrivalSpeech(name: "Done.", waiting: ["It passed."]) == "Done. It passed.")
    // The summaries alone are what is saved for a replay.
    #expect(arrivalSummaries(["First done.\n", " ", "Second done."]) == ["First done.", "Second done."])
}

@Test func aMoveToAnotherWorktreeSaysTheWorktreeThenTheTab() {
    let worktree = Worktree(id: "%2FUsers%2Fc%2Fai-ops%2F", tabs: ["T1", "T2"], focusedTab: "T2")
    let tabMove = NavTarget(worktree: worktree.id, tab: "T2", focusTab: true)
    let worktreeMove = NavTarget(worktree: worktree.id, tab: "T2", focusTab: false)
    #expect(navigationSpeech(worktree: worktree, target: tabMove, title: "Answer mode") == "Answer mode")
    #expect(navigationSpeech(worktree: worktree, target: worktreeMove, title: "Answer mode") == "ai ops. Answer mode")
    #expect(navigationSpeech(worktree: worktree, target: worktreeMove, title: nil) == "ai ops. Tab 2")
}

@Test func theTitleIsTheLastAITitleLine() {
    let transcript = """
    {"type":"user","message":{"content":"mentions \\"ai-title\\" in text"}}
    {"type":"ai-title","aiTitle":"First title","sessionId":"s"}
    {"type":"assistant","message":{}}
    {"type":"ai-title","aiTitle":"Voice settings handoff","sessionId":"s"}
    {"type":"user","message":{"content":"later"}}
    """
    #expect(sessionTitle(transcript.split(whereSeparator: \.isNewline)) == "Voice settings handoff")
    #expect(sessionTitle(["{\"type\":\"user\"}"]) == nil)
    #expect(sessionTitle([]) == nil)
    #expect(sessionTitle(["not json \"ai-title\""]) == nil)
}

@Test func aCustomTitleBeatsTheAITitle() {
    // /rename writes custom-title; Claude keeps writing ai-title lines after it.
    let transcript = """
    {"type":"ai-title","aiTitle":"First title","sessionId":"s"}
    {"type":"custom-title","customTitle":"Old name","sessionId":"s"}
    {"type":"custom-title","customTitle":"Voice work","sessionId":"s"}
    {"type":"ai-title","aiTitle":"Later AI title","sessionId":"s"}
    """
    #expect(sessionTitle(transcript.split(whereSeparator: \.isNewline)) == "Voice work")
    #expect(sessionTitle(["{\"type\":\"custom-title\",\"customTitle\":\"\"}",
                          "{\"type\":\"ai-title\",\"aiTitle\":\"AI title\"}"]) == "AI title")
}

@Test func projectFolderReplacesSlashesAndDots() {
    #expect(projectFolder(cwd: "/Users/user/dev/personal/voice-actions") == "-Users-user-dev-personal-voice-actions")
    #expect(projectFolder(cwd: "/Users/user/dev/personal/voice-actions/mac/run/test") == "-Users-user-dev-personal-voice-actions-mac-run-test")
    #expect(projectFolder(cwd: "/Users/c/.config/x_y") == "-Users-c--config-x-y")
}

@Test func transcriptPathIsUnderTheProjectFolder() {
    let session = ClaudeSession(sessionId: "e451a4af", cwd: "/Users/c/dev/voice-actions")
    #expect(transcriptPath(home: "/Users/c", session: session)
            == "/Users/c/.claude/projects/-Users-c-dev-voice-actions/e451a4af.jsonl")
}

@Test func aCopilotTranscriptIsItsSessionsEventsFile() {
    let session = ClaudeSession(sessionId: "54c69f51-50ff-4b87-adba-fdade826d408", cwd: "/Users/c/dev/voice-actions")
    #expect(copilotTranscriptPath(home: "/Users/c", session: session)
            == "/Users/c/.copilot/session-state/54c69f51-50ff-4b87-adba-fdade826d408/events.jsonl")
}

@Test func zmxListAndPsAreParsed() {
    let zmx = """
      name=supa-0e80	pid=82141	clients=0	created=1791751353	cwd=/x	cmd=/usr/bin/login -flp c
    → name=supa-7956	pid=17753	clients=1	created=1794410739	cwd=kitty-shell-cwd://mac/x	cmd=/bin/zsh
    """
    #expect(parseZmxList(zmx) == ["supa-0e80": 82141, "supa-7956": 17753])
    #expect(parseParents("    1     0\n17753     1\n 17755 17753\n") == [1: 0, 17753: 1, 17755: 17753])
}

@Test func sessionFilesAreParsed() throws {
    let file = Data(#"{"pid":17796,"sessionId":"41b8","cwd":"/r/voice-actions","status":"busy"}"#.utf8)
    let parsed = try #require(parseSessionFile(file))
    #expect(parsed.pid == 17796)
    #expect(parsed.session == ClaudeSession(sessionId: "41b8", cwd: "/r/voice-actions", status: "busy"))
    #expect(parseSessionFile(Data(#"{"pid":1}"#.utf8)) == nil)
    let noStatus = try #require(parseSessionFile(Data(#"{"pid":2,"sessionId":"s","cwd":"/r"}"#.utf8)))
    #expect(noStatus.session.status == nil)
}

@Test func claudeSessionsAreFoundUnderTheirZmxSession() {
    let zmx = ["supa-a": 100, "supa-b": 200]
    // 100 → login → zsh 101 → claude 102; 200 has no Claude; 300 is Claude outside zmx (tuios).
    let parents = [100: 1, 101: 100, 102: 101, 200: 1, 201: 200, 300: 299, 299: 1]
    let live = ClaudeSession(sessionId: "s1", cwd: "/r")
    let outside = ClaudeSession(sessionId: "s2", cwd: "/r")
    let stale = ClaudeSession(sessionId: "s3", cwd: "/r")
    let found = claudeSessions(zmx: zmx, parents: parents,
                               files: [(102, live), (300, outside), (999, stale)])
    #expect(found == ["supa-a": live])
}

@Test func aTabsSessionIsTheOneNearestItsZmxSession() {
    // supa-a: zsh 101 → claude 102, whose Stop hook 103 runs the summary's claude -p 104, and whose
    // Bash tool 105 runs a script 106 with claude -p 107. Each claude has a session file while it runs.
    let zmx = ["supa-a": 100]
    let parents = [100: 1, 101: 100, 102: 101, 103: 102, 104: 103, 105: 102, 106: 105, 107: 106]
    let tab = ClaudeSession(sessionId: "tab", cwd: "/r", status: "idle")
    let summary = ClaudeSession(sessionId: "summary", cwd: "/r", status: "busy")
    let script = ClaudeSession(sessionId: "script", cwd: "/tmp/scratch", status: "busy")
    // Whatever order the files are read in.
    for files in [[(102, tab), (104, summary), (107, script)], [(107, script), (104, summary), (102, tab)],
                  [(104, summary), (102, tab), (107, script)]] {
        #expect(claudeSessions(zmx: zmx, parents: parents, files: files) == ["supa-a": tab])
    }
}

@Test func copilotLockFilesNameTheirProcess() {
    #expect(copilotLockPid("inuse.66027.lock") == 66027)   // as in ~/.copilot/session-state/<id>/, 2026-11-12
    for name in ["inuse.66027.hold", "events.jsonl", "inuse..lock", "inuse.x.lock", "workspace.yaml"] {
        #expect(copilotLockPid(name) == nil, "\(name)")
    }
}

@Test func copilotSessionsComeFromLocksWithTheHooksStatus() {
    let zmx = ["supa-a": 100, "supa-b": 200, "supa-c": 300]
    // supa-a: copilot 102, prompted (a status file), whose hook runs the summary's copilot -p 104.
    // supa-b: copilot 202, just started (a lock, no status yet). supa-c: copilot 302, a status but no lock.
    let parents = [100: 1, 101: 100, 102: 101, 103: 102, 104: 103, 200: 1, 201: 200, 202: 201,
                   300: 1, 301: 300, 302: 301]
    let statuses: [(pid: Int, session: ClaudeSession)] = [
        (102, ClaudeSession(sessionId: "old", cwd: "/r", status: "busy")),   // from before a /clear
        (302, ClaudeSession(sessionId: "c", cwd: "/r", status: "idle")),
        (999, ClaudeSession(sessionId: "gone", cwd: "/r", status: "idle")),
    ]
    let files = copilotSessionFiles(locks: [(102, "new"), (104, "summary"), (202, "b")], statuses: statuses)
    let found = claudeSessions(zmx: zmx, parents: parents, files: files)
    #expect(found["supa-a"] == ClaudeSession(sessionId: "new", cwd: "/r", status: "busy"))
    #expect(found["supa-b"] == ClaudeSession(sessionId: "b", cwd: "", status: nil))
    #expect(found["supa-c"] == ClaudeSession(sessionId: "c", cwd: "/r", status: "idle"))
    #expect(found.count == 3)
}

@Test func aCopilotStatusFilesTimeIsItsSessionsActiveAt() {
    // The hooks' run/copilot-sessions/<pid>.json with statusUpdatedAt (specs/archive/copilot-voice-parity.md, step 2).
    let data = Data(#"{"pid":102,"sessionId":"s","cwd":"/r","status":"busy","statusUpdatedAt":1763300000000}"#.utf8)
    let status = try! #require(parseSessionFile(data))
    let files = copilotSessionFiles(locks: [(102, "s")], statuses: [status])
    #expect(files.map(\.session) == [ClaudeSession(sessionId: "s", cwd: "/r", status: "busy", activeAt: 1_763_300_000)])
    let session = files[0].session
    #expect(stateLine(status: session.status, activeAt: session.activeAt, now: 1_763_300_000 + 4 * 60 + 10)
            == "Working, for 4 minutes.")
    // A file from before the time was written: the status alone, as before.
    let old = try! #require(parseSessionFile(Data(#"{"pid":102,"sessionId":"s","cwd":"/r","status":"idle"}"#.utf8)))
    #expect(copilotSessionFiles(locks: [(102, "s")], statuses: [old]).map(\.session.activeAt) == [nil])
}

@Test func aCopilotSessionsTitleIsItsWorkspaceName() {
    let yaml = """
    id: dea3429e-bbae-43d9-91ab-617735534e91
    cwd: /Users/c/voice-actions
    name: Voice test
    user_named: true
    """
    #expect(copilotTitle(yaml) == "Voice test")
    #expect(copilotTitle("id: x\nname: \"Fix: the hooks\"\n") == "Fix: the hooks")
    #expect(copilotTitle("name: 'It''s done'\n") == "It's done")
    #expect(copilotTitle("id: x\ncwd: /r\n") == nil)
    #expect(copilotTitle("name:\n") == nil)
}

// L: the tabs with waiting requests, then with waiting summaries, oldest first in each.

/// Two worktrees; T2 in front. Waiting keys are the newest summary's EPOCHREALTIME.
let jumpLayout = Layout(worktrees: [
    Worktree(id: "%2Fr%2Fvoice-actions%2F", tabs: ["T1", "T2", "T3"], focusedTab: "T2"),
    Worktree(id: "%2Fr%2Fai-ops%2F", tabs: ["B1", "B2"], focusedTab: "B1"),
], focusedWorktree: "%2Fr%2Fvoice-actions%2F", claude: [:])

@Test func aFoldersKeyIsItsNewestSummary() {
    #expect(waitingKey(["100.5.txt", "300.25.txt", "200.txt", "x.tmp"]) == 300.25)
    #expect(waitingKey(["x.tmp"]) == nil)
    #expect(waitingKey([]) == nil)
}

@Test func candidatesAreOldestFirstWithoutTheTabInFrontOrFoldersWithNoTab() {
    let waiting = ["supa-t1": 100.0, "supa-t2": 50, "supa-b2": 300, "supa-b1": 200, "supa-gone": 10]
    let candidates = jumpCandidates(jumpLayout, waiting: waiting)
    #expect(candidates.map(\.tab) == ["T1", "B1", "B2"])
    #expect(candidates.first == WaitingTab(worktree: "%2Fr%2Fvoice-actions%2F", tab: "T1", key: 100))
    #expect(jumpCandidates(jumpLayout, waiting: [:]).isEmpty)
    #expect(jumpCandidates(jumpLayout, waiting: ["supa-t2": 1, "supa-gone": 2]).isEmpty)
    // Ties by session, so the order is the same on every press.
    #expect(jumpCandidates(jumpLayout, waiting: ["supa-t3": 5, "supa-b2": 5, "supa-t1": 5]).map(\.tab) == ["B2", "T1", "T3"])
}

@Test func tabIDsMatchTheirLowercaseSessions() {
    let upper = Layout(worktrees: [Worktree(id: "w", tabs: ["AB-1", "CD-2"], focusedTab: "AB-1")],
                       focusedWorktree: "w", claude: [:])
    #expect(jumpCandidates(upper, waiting: ["supa-ab-1": 2, "supa-cd-2": 1]).map(\.tab) == ["CD-2"])
}

@Test func frontStandsInForTheFocusedTabAndWorktree() {
    #expect(jumpLayout.frontTab == "T2")
    let moved = jumpLayout.focusing(tab: "b2")
    #expect(moved.focusedWorktree == "%2Fr%2Fai-ops%2F")
    #expect(moved.frontTab == "B2")
    #expect(jumpCandidates(moved, waiting: ["supa-b2": 3, "supa-t2": 2]).map(\.tab) == ["T2"])
    #expect(jumpLayout.focusing(tab: "nowhere") == jumpLayout)
}

/// The candidates as the listener sees them, with `front` in front.
func jumpCandidates(_ waiting: [String: Double], requests: [String: Double] = [:], front: String) -> [WaitingTab] {
    jumpCandidates(jumpLayout.focusing(tab: front), waiting: waiting, requests: requests)
}

@Test func lVisitsTheWaitingTabsOldestFirst() {
    var run = JumpRun()
    var waiting = ["supa-t1": 100.0, "supa-b1": 300, "supa-b2": 200]
    #expect(run.next(jumpCandidates(waiting, front: "T3"))?.tab == "T1")
    waiting["supa-t1"] = nil   // played to the end
    #expect(run.next(jumpCandidates(waiting, front: "T1"))?.tab == "B2")
    waiting["supa-b2"] = nil
    #expect(run.next(jumpCandidates(waiting, front: "B2"))?.tab == "B1")
    waiting["supa-b1"] = nil
    #expect(run.next(jumpCandidates(waiting, front: "B1")) == nil)
}

@Test func lNeverPicksTheTabInFront() {
    var run = JumpRun()
    #expect(run.next(jumpCandidates(["supa-t2": 100.0, "supa-t1": 300], front: "T2"))?.tab == "T1")
    var alone = JumpRun()
    #expect(alone.next(jumpCandidates(["supa-t2": 300.0], front: "T2")) == nil)
}

@Test func aTabThatFinishesAgainGoesToTheBack() {
    var run = JumpRun()
    var waiting = ["supa-t1": 100.0, "supa-b1": 200, "supa-b2": 300]
    #expect(run.next(jumpCandidates(waiting, front: "T3"))?.tab == "T1")
    waiting["supa-t1"] = nil      // played to the end
    waiting["supa-b1"] = 1000.5   // B1 finished again: its new summary replaced the old one
    #expect(jumpCandidates(waiting, front: "T1").map(\.tab) == ["B2", "B1"])
    #expect(run.next(jumpCandidates(waiting, front: "T1"))?.tab == "B2")
    waiting["supa-b2"] = nil
    #expect(run.next(jumpCandidates(waiting, front: "B2"))?.tab == "B1")
}

@Test func aSummaryThatArrivesDuringARunTakesItsPlaceWithoutANewRun() {
    var run = JumpRun()
    var waiting = ["supa-t1": 100.0, "supa-b1": 200, "supa-b2": 300]
    #expect(run.next(jumpCandidates(waiting, front: "T3"))?.tab == "T1")   // cut off: it stays
    #expect(run.next(jumpCandidates(waiting, front: "T1"))?.tab == "B1")   // cut off too
    waiting["supa-t3"] = 1001.5   // finished after the run started
    // A new run would go back to T1, just cut off; the run goes on to B2, then the new one.
    #expect(run.next(jumpCandidates(waiting, front: "B1"))?.tab == "B2")
    #expect(run.next(jumpCandidates(waiting, front: "B2"))?.tab == "T3")
    // Every candidate is visited now (T1, B1 and B2 cut off): a new run starts, oldest first.
    #expect(run.next(jumpCandidates(waiting, front: "T3"))?.tab == "T1")
    #expect(run.visited == [WaitingItem(session: "supa-t1", key: 100, request: false)])
}

@Test func aCutOffSummaryComesRoundAgainOnceTheOthersAreVisited() {
    var run = JumpRun()
    var waiting = ["supa-t1": 100.0, "supa-b1": 300, "supa-b2": 200]
    #expect(run.next(jumpCandidates(waiting, front: "T3"))?.tab == "T1")   // cut off: it stays
    #expect(run.next(jumpCandidates(waiting, front: "T1"))?.tab == "B2")
    waiting["supa-b2"] = nil
    #expect(run.next(jumpCandidates(waiting, front: "B2"))?.tab == "B1")
    waiting["supa-b1"] = nil
    // Only T1 is left and it was visited in this run: a new run starts at once, with no nil.
    #expect(run.next(jumpCandidates(waiting, front: "B1"))?.tab == "T1")
    #expect(run.visited == [WaitingItem(session: "supa-t1", key: 100, request: false)])
}

@Test func aNewItemInAVisitedTabCountsAsUnvisited() {
    var run = JumpRun()
    var waiting = ["supa-t1": 100.0, "supa-b1": 200, "supa-b2": 300]
    #expect(run.next(jumpCandidates(waiting, front: "T3"))?.tab == "T1")   // cut off
    #expect(run.next(jumpCandidates(waiting, front: "T1"))?.tab == "B1")   // cut off
    waiting["supa-t1"] = 1001.5   // T1 finished again
    #expect(run.next(jumpCandidates(waiting, front: "B1"))?.tab == "B2")
    // T1's new summary hasn't been visited, though T1 has: it is next, with no new run (that would be B1).
    #expect(run.next(jumpCandidates(waiting, front: "B2"))?.tab == "T1")

    // A request arriving in a visited tab counts too, and goes ahead of the summaries left.
    var again = JumpRun()
    let summaries = ["supa-t1": 100.0, "supa-b1": 200, "supa-b2": 300]
    #expect(again.next(jumpCandidates(summaries, front: "T3"))?.tab == "T1")   // cut off
    #expect(again.next(jumpCandidates(summaries, front: "T1"))?.tab == "B1")
    let asks = ["supa-t1": 1001.5]
    #expect(again.next(jumpCandidates(summaries, requests: asks, front: "B1"))?.tab == "T1")
    // Answered, then on: B2, the summary left unvisited.
    #expect(again.next(jumpCandidates(summaries, front: "T1"))?.tab == "B2")
}

@Test func nothingWaitingIsNil() {
    var run = JumpRun()
    #expect(run.next([]) == nil)
    #expect(run.next(jumpCandidates(["supa-gone": 500.0], front: "T3")) == nil)
}

@Test func sessionFilesGiveTheLastStatusChange() throws {
    let file = Data(#"{"pid":3,"sessionId":"s","cwd":"/r","status":"idle","statusUpdatedAt":1794520014650}"#.utf8)
    #expect(try #require(parseSessionFile(file)).session.activeAt == 1794520014.65)
}

/// Two worktrees: A with tabs A1 (in front) and A2, B with B1 and B2, read before A1 is closed;
/// A1's session was the last active.
func closeLayout(activity: [String: Double]) -> Layout {
    let tabs = ["A1", "A2", "B1", "B2"]
    let claude = Dictionary(uniqueKeysWithValues: tabs.map { tab in
        (zmxSession(tab: tab), ClaudeSession(sessionId: tab, cwd: "/r", activeAt: activity[tab]))
    })
    return Layout(worktrees: [Worktree(id: "A", tabs: ["A1", "A2"], focusedTab: "A1"),
                              Worktree(id: "B", tabs: ["B1", "B2"], focusedTab: "B1")],
                  focusedWorktree: "A", claude: claude)
}

@Test func aCloseGoesToTheFirstTabInLsOrderThenTheLastActiveSession() {
    let layout = closeLayout(activity: ["A1": 900, "A2": 100, "B1": 300, "B2": 200])
    // A waiting summary wins over activity, the oldest first but not the closed tab's, and a request
    // over a summary, the oldest first, as for L.
    #expect(afterClose(layout, closed: "supa-a1", waiting: ["supa-b2": 50, "supa-b1": 99, "supa-a1": 10])
            == NavTarget(worktree: "B", tab: "B2", focusTab: false))
    #expect(afterClose(layout, closed: "supa-a1", waiting: ["supa-b2": 50], requests: ["supa-a2": 10])
            == NavTarget(worktree: "A", tab: "A2", focusTab: true))
    #expect(afterClose(layout, closed: "supa-a1", waiting: ["supa-b2": 50], requests: ["supa-a2": 20, "supa-b1": 10])
            == NavTarget(worktree: "B", tab: "B1", focusTab: false))
    // Nothing waiting: the session whose status changed last, not the closed one.
    #expect(afterClose(layout, closed: "supa-a1", waiting: [:]) == NavTarget(worktree: "B", tab: "B1", focusTab: false))
    // No activity known (Copilot): nil, so the tab Supacode put in front stays.
    #expect(afterClose(closeLayout(activity: [:]), closed: "supa-a1", waiting: [:]) == nil)
}

@Test func aClosedTabLeavesTheLayout() {
    let after = closeLayout(activity: [:]).removing(tab: "A1")
    #expect(after.worktrees.map(\.tabs) == [["A2"], ["B1", "B2"]])
    #expect(after.worktrees.map(\.focusedTab) == [nil, "B1"])
    #expect(after.focusedWorktree == "A")
    #expect(closeLayout(activity: [:]).removing(tab: "Z9") == closeLayout(activity: [:]))
}

@Test func aTapGoesToItsTabWithItsWorktreeWhenAnother() {
    let layout = Layout(worktrees: [Worktree(id: "a", tabs: ["A1", "A2"], focusedTab: "A1"),
                                    Worktree(id: "b", tabs: ["B1", "B2"], focusedTab: "B1")],
                        focusedWorktree: "a", claude: [:])
    #expect(goTo(layout, tab: "A2") == .go(NavTarget(worktree: "a", tab: "A2", focusTab: true)))
    #expect(goTo(layout, tab: "B2") == .go(NavTarget(worktree: "b", tab: "B2", focusTab: false)))
    #expect(goTo(layout, tab: "b2") == .go(NavTarget(worktree: "b", tab: "B2", focusTab: false)))   // the layout's spelling
    #expect(goTo(layout, tab: "A1") == .inFront)
    #expect(goTo(layout, tab: "Z9") == .unknown)
    // Another worktree's selected tab isn't the tab in front.
    #expect(goTo(layout, tab: "B1") == .go(NavTarget(worktree: "b", tab: "B1", focusTab: false)))
}
