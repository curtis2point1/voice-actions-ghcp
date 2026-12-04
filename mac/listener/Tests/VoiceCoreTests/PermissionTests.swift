import Foundation
import Testing
@testable import VoiceCore

// Permission requests that wait for a voice answer: one file per request, per tab (Permission.swift).

func request(_ nonce: String, _ session: String, at: Double, spoken: Bool = true,
             text: String = "voice-actions requests approval for: Run the tests. Hold B to allow, X to deny.") -> PermissionRequest {
    PermissionRequest(nonce: nonce, session: session, text: text, at: at, pid: 4242, spoken: spoken)
}

@Test func aRequestFileParses() throws {
    let data = Data(#"{"nonce":"n1","session":"supa-a","text":"asks","at":1794504484.25,"pid":4242,"spoken":false}"#.utf8)
    #expect(PermissionRequest.parse(data) == PermissionRequest(nonce: "n1", session: "supa-a", text: "asks",
                                                               at: 1794504484.25, pid: 4242, spoken: false))
    #expect(PermissionRequest.parse(Data(#"{"nonce":"n1","session":"supa-a","text":"asks"}"#.utf8)) == nil)   // no pid
    #expect(PermissionRequest.parse(Data(#"{"session":"supa-a","text":"asks","pid":42}"#.utf8)) == nil)      // no nonce
    #expect(PermissionRequest.parse(Data("not json".utf8)) == nil)
}

@Test func bAndXPickTheOldestSpokenRequestOfTheTabInFront() {
    let all = [request("late", "supa-a", at: 300), request("other", "supa-b", at: 100),
               request("early", "supa-a", at: 200), request("unheard", "supa-a", at: 150, spoken: false)]
    #expect(requestToAnswer(front: "supa-a", all)?.nonce == "early")   // the oldest spoken; not another tab's
    #expect(requestToAnswer(front: "supa-b", all)?.nonce == "other")
    #expect(requestToAnswer(front: "supa-c", all) == nil)              // none in front: the quick reply
    #expect(requestToAnswer(front: nil, all) == nil)
    #expect(requestToAnswer(front: "supa-a", [request("unheard", "supa-a", at: 1, spoken: false)]) == nil)
    // Two in the same instant: the same one on every read.
    #expect(requestToAnswer(front: "supa-a", [request("n2", "supa-a", at: 5), request("n1", "supa-a", at: 5)])?.nonce == "n1")
}

@Test func aTabsRequestsAreOldestFirst() {
    let all = [request("c", "supa-a", at: 3), request("x", "supa-b", at: 1), request("a", "supa-a", at: 1)]
    #expect(requests(in: "supa-a", all).map(\.nonce) == ["a", "c"])
    #expect(requests(in: nil, all).isEmpty)
}

@Test func theReminderIsTheOldestRequestAndHowManyMoreWait() {
    let asks = "voice-actions requests approval for: fetch bing.com. Hold B to allow, X to deny."
    #expect(requestReminder([]) == nil)
    #expect(requestReminder([request("a", "supa-a", at: 1, text: asks)]) == asks)
    #expect(requestReminder([request("a", "supa-a", at: 1, text: asks), request("b", "supa-a", at: 2, text: "other")])
            == "\(asks) 1 more request waits.")
    #expect(requestReminder((1...4).map { request("n\($0)", "supa-a", at: Double($0), text: $0 == 1 ? asks : "other") })
            == "\(asks) 3 more requests wait.")
    // A background agent's request: the hook's text, as it spoke it.
    let agent = "A subagent requests approval for: Run the tests. Hold B to allow, X to deny."
    #expect(requestReminder([request("a", "supa-a", at: 1, text: agent)]) == agent)
}

@Test func aRequestIsLiveWhileItsHookRunsAndUnderAnHourOld() {
    let r = request("a", "supa-a", at: 1_000_000)
    #expect(r.isLive(pidRuns: true, now: 1_000_000 + 3599))
    #expect(!r.isLive(pidRuns: false, now: 1_000_000 + 1))          // its hook has gone
    #expect(!r.isLive(pidRuns: true, now: 1_000_000 + 3600))        // a leftover whose pid came back
    #expect(PermissionRequest.maxAge == 3600)
}

@Test func replaceIfPresentNeverWritesBackARemovedFile() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("va-permission-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let path = dir.appendingPathComponent("n1.json").path
    FileManager.default.createFile(atPath: path, contents: Data("old".utf8))
    #expect(replaceIfPresent(path, with: Data("new".utf8)))
    #expect(FileManager.default.contents(atPath: path) == Data("new".utf8))
    try FileManager.default.removeItem(atPath: path)   // the hook ended
    #expect(!replaceIfPresent(path, with: Data("newer".utf8)))
    #expect(!FileManager.default.fileExists(atPath: path))
    #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)   // no temporary left
}

@Test func requestKeysAreEachTabsOldestRequest() {
    let keys = requestKeys([request("b", "supa-a", at: 3), request("a", "supa-a", at: 1), request("c", "supa-b", at: 2)])
    #expect(keys == ["supa-a": 1, "supa-b": 2])
    // The tab's key is the request its landing says and B and X answer.
    let all = [request("b", "supa-a", at: 3), request("a", "supa-a", at: 1)]
    #expect(requestKeys(all)["supa-a"] == requests(in: "supa-a", all).first?.at)
}

@Test func landingSaysTheNameThenTheRequestThenTheSummaries() {
    let asks = "voice-actions requests approval for: Run the tests. Hold B to allow, X to deny."
    #expect(arrivalSpeech(name: "Voice work", request: asks, waiting: []) == "Voice work. \(asks)")
    #expect(arrivalSpeech(name: "Voice work", request: asks, waiting: ["Done.\n"]) == "Voice work. \(asks) Done.")
    #expect(arrivalSpeech(name: "Voice work", request: nil, waiting: ["Done."]) == "Voice work. Done.")
    #expect(arrivalSpeech(name: "Voice work", waiting: []) == "Voice work")
}

@Test func landingSaysTheTitleOnceWhenTheRequestStartsWithIt() {
    let titled = "Coordinator spec requests approval for: Run the tests. Hold B to allow, X to deny."
    #expect(arrivalSpeech(name: "Coordinator spec", request: titled, waiting: []) == titled)
    #expect(arrivalSpeech(name: "Coordinator spec", request: titled, waiting: ["Done."]) == "\(titled) Done.")
    // A worktree move's name, "<folder>. <title>": the folder stays.
    #expect(arrivalSpeech(name: "voice actions. Coordinator spec", request: titled, waiting: [])
            == "voice actions. \(titled)")
    // A request with another subject (a subagent's, the folder's, an older title) keeps the name.
    let agent = "A subagent requests approval for: Run the tests. Hold B to allow, X to deny."
    #expect(arrivalSpeech(name: "Coordinator spec", request: agent, waiting: []) == "Coordinator spec. \(agent)")
    #expect(arrivalSpeech(name: "Coordinator", request: titled, waiting: []) == "Coordinator. \(titled)")
}

@Test func lGoesToWaitingRequestsFirstThenSummariesOldestFirstInEach() {
    // T2 in front. B2 has the oldest summary, but T1 and B1 have requests waiting. B1 is keyed by its
    // request, not its newer summary, so it comes before T1.
    let waiting = ["supa-b2": 50.0, "supa-t3": 400, "supa-b1": 500]
    let requests = ["supa-t1": 200.0, "supa-b1": 100]
    let candidates = jumpCandidates(jumpLayout, waiting: waiting, requests: requests)
    #expect(candidates.map(\.tab) == ["B1", "T1", "B2", "T3"])
    #expect(candidates.first == WaitingTab(worktree: "%2Fr%2Fai-ops%2F", tab: "B1", key: 100, request: true))
    // The tab in front isn't a target, even with a request.
    #expect(jumpCandidates(jumpLayout, waiting: [:], requests: ["supa-t2": 9]).isEmpty)

    var run = JumpRun()
    #expect(run.next(candidates)?.tab == "B1")
    #expect(run.next(jumpCandidates(jumpLayout.focusing(tab: "B1"), waiting: waiting, requests: requests))?.tab == "T1")
    // A request that comes during a run of presses is next, ahead of the summaries left, and starts no
    // new run: the press after it goes on to the oldest summary, not back to B1.
    let later = requests.merging(["supa-t3": 1001.5]) { $1 }
    #expect(run.next(jumpCandidates(jumpLayout.focusing(tab: "T1"), waiting: waiting, requests: later))?.tab == "T3")
    #expect(run.next(jumpCandidates(jumpLayout.focusing(tab: "T3"), waiting: waiting, requests: later))?.tab == "B2")
}
