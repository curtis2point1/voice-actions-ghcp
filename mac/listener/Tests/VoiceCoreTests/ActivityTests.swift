import Foundation
import Testing
@testable import VoiceCore

// Made-up transcript lines in the formats Claude Code 2.1.325 writes (checked 2026-11-14).

/// One transcript line, as Claude Code writes it: its JSON leaves "/" unescaped ("</task-id>").
func jsonLine(_ object: Any) -> Substring {
    Substring(String(decoding: try! JSONSerialization.data(withJSONObject: object, options: .withoutEscapingSlashes), as: UTF8.self))
}

/// A user record holding one tool result, at `at`; `parts` gives its content as text parts, not a string.
func toolResult(_ text: String, at: String = "2026-11-14T20:00:00.000Z", parts: Bool = false) -> Substring {
    let content: Any = parts ? [["type": "text", "text": text]] : text
    return jsonLine(["type": "user", "timestamp": at,
                     "message": ["role": "user", "content": [["tool_use_id": "toolu_1", "type": "tool_result", "content": content]]]])
}

/// An assistant record with one Bash tool_use running `command`.
func bashUse(_ command: String) -> Substring {
    jsonLine(["type": "assistant", "timestamp": "2026-11-14T20:00:00.000Z",
              "message": ["role": "assistant", "content": [["type": "tool_use", "id": "toolu_2", "name": "Bash", "input": ["command": command]]]]])
}

func agentLaunch(_ id: String, at: String = "2026-11-14T20:00:00.000Z") -> Substring {
    toolResult("Async agent launched successfully. (This tool result is internal metadata.)\nagentId: \(id) (internal ID - do not mention to user.)\nThe agent is working in the background.",
               at: at, parts: true)
}

func scriptLaunch(_ id: String, at: String = "2026-11-14T20:00:00.000Z") -> Substring {
    toolResult("Command running in background with ID: \(id). Output is being written to: /tmp/tasks/\(id).output. You will be notified when it completes.", at: at)
}

/// A task's notice as its text, with `status` (an end) or a Monitor's `event` (none).
func notice(_ id: String, status: String? = "completed", event: String? = nil) -> String {
    "<task-notification>\n<task-id>\(id)</task-id>\n<output-file>/tmp/tasks/\(id).output</output-file>\n"
        + (status.map { "<status>\($0)</status>\n" } ?? "") + "<summary>Agent \"x\" finished</summary>\n"
        + (event.map { "<event>\($0)</event>\n" } ?? "") + "</task-notification>"
}

/// The same notice copied into the record types Claude Code writes it to.
/// An api-request-blob has no timestamp.
func noticeCopies(_ text: String, at: String = "2026-11-14T20:05:00.000Z") -> [Substring] {
    [queueCopy(text, at: at), attachmentCopy(text, at: at),
     jsonLine(["type": "api-request-blob", "message": ["role": "system", "content": [["type": "text", "text": "[SYSTEM NOTIFICATION]\n\n" + text]]]])]
}

func queueCopy(_ text: String, at: String) -> Substring {
    jsonLine(["type": "queue-operation", "operation": "enqueue", "timestamp": at, "content": text])
}

/// An attachment copy keeps the notice's own time, even when it is written later.
func attachmentCopy(_ text: String, at: String) -> Substring {
    jsonLine(["type": "attachment", "timestamp": at, "attachment": ["type": "queued_command", "prompt": text, "timestamp": at]])
}

/// 2026-11-14T19:50:00Z in milliseconds, the session's startedAt.
let sessionStart = 1794685800000.0

@Test func launchesWithNoEndAreRunning() {
    let lines = [agentLaunch("a97c7e10ed803e5b9"), scriptLaunch("b2uszme2m"), agentLaunch("a1"), scriptLaunch("b1")]
        + noticeCopies(notice("a1")) + noticeCopies(notice("b1", status: "failed"))
    #expect(backgroundTasks(lines, startedAt: sessionStart) == BackgroundTasks(running: ["a97c7e10ed803e5b9", "b2uszme2m"]))
}

@Test func aNoticeCopiedIntoThreeRecordTypesEndsItsTaskOnce() {
    let lines = [agentLaunch("a1"), agentLaunch("a2")] + noticeCopies(notice("a1"))
    #expect(backgroundTasks(lines, startedAt: sessionStart).running == ["a2"])
}

@Test func everyStatusEndsATask() {
    for status in ["completed", "failed", "killed", "stopped"] {
        #expect(backgroundTasks([scriptLaunch("b1")] + noticeCopies(notice("b1", status: status)), startedAt: sessionStart).running.isEmpty)
    }
}

@Test func aLaunchBeforeTheSessionStartedIsGone() {
    // Launched before a /restart or a resume: its process is gone, and it never ends in the transcript.
    let lines = [agentLaunch("old", at: "2026-11-14T19:49:59.999Z"), scriptLaunch("new", at: "2026-11-14T19:50:00.000Z")]
    #expect(backgroundTasks(lines, startedAt: sessionStart).running == ["new"])
    #expect(backgroundTasks(lines, startedAt: nil).running == ["old", "new"])
    #expect(backgroundTasks([scriptLaunch("b1", at: "2026-11-14T20:00:00Z")], startedAt: sessionStart).running == ["b1"])
}

@Test func anEndThatNeverLaunchedIsIgnored() {
    let lines = [scriptLaunch("b1")] + noticeCopies(notice("never-seen")) + noticeCopies(notice("other"))
    #expect(backgroundTasks(lines, startedAt: sessionStart).running == ["b1"])
    #expect(backgroundTasks(noticeCopies(notice("never-seen")), startedAt: sessionStart) == BackgroundTasks())
}

@Test func aCommandMovedToTheBackgroundIsAScript() {
    let moved = toolResult("Command was moved to the background (ID: b73bigd7b) so that a message that arrived while it was running can reach you; it was still running.")
    let timedOut = toolResult("Command did not complete within its 120s timeout and was moved to the background (ID: b9ssl3m3s). Output is being written to: /tmp/tasks/b9ssl3m3s.output.")
    #expect(backgroundTasks([moved, timedOut], startedAt: sessionStart).running == ["b73bigd7b", "b9ssl3m3s"])
    #expect(backgroundTasks([moved, timedOut] + noticeCopies(notice("b73bigd7b")), startedAt: sessionStart).running == ["b9ssl3m3s"])
}

@Test func aMonitorRunsUntilItsSourceEndsOrItExpires() {
    let monitor = toolResult("Monitor started (task bjyaf2hz6, expires in 30m unless the source ends first; you get one notice at expiry). You will be notified on each event.")
    // Its events are notices with no status: it is still running.
    let event = noticeCopies(notice("bjyaf2hz6", status: nil, event: "==&gt; listener.log &lt;==\n{\"at\":\"06:01:58\"}"))
    #expect(backgroundTasks([monitor] + event, startedAt: sessionStart).running == ["bjyaf2hz6"])
    // Its source ended: completed.
    #expect(backgroundTasks([monitor] + event + noticeCopies(notice("bjyaf2hz6")), startedAt: sessionStart).running.isEmpty)
    // It expired: an event with no status.
    let expired = noticeCopies(notice("bjyaf2hz6", status: nil, event: "[Monitor expired after 30m with 58 events delivered. Re-arm it if you still need the watch.]"))
    #expect(backgroundTasks([monitor] + event + expired, startedAt: sessionStart).running.isEmpty)
}

@Test func aQuotedLaunchStartsNothing() {
    // A grep's output or a file that mentions a launch is a tool result that doesn't start with one.
    let grep = toolResult(#"{"type":"user","content":"Command running in background with ID: b1. Output…"}"#)
    let file = toolResult("File created successfully at: /r/spec.md: Async agent launched successfully, then agentId: a1")
    let moved = toolResult("Done.\nCommand was moved to the background (ID: b2) so that …")
    let monitor = toolResult("   1 Monitor started (task <id>, expires in 10m …")
    #expect(backgroundTasks([grep, file, moved, monitor], startedAt: sessionStart) == BackgroundTasks())
}

@Test func workersAreTheNamesOfEachClaudeBgCommand() {
    let lines = [
        bashUse(#"claude --bg -n fable-date "$(cat /tmp/scratchpad/brief-fable-date.md)" 2>&1"#),
        bashUse(#"cd /r; claude --bg -n notice-keep -w notice-keep --model opus --effort high "$(cat /tmp/brief.md)" 2>&1"#),
        bashUse(#"claude --agent ops-researcher --bg --name "coord test b" "Reply OK.""#),
        bashUse("claude --bg -n 'sq-cases' --model sonnet \"$(cat $S/brief-sq-cases.md)\""),
    ]
    #expect(backgroundTasks(lines, startedAt: sessionStart).workers == ["fable-date", "notice-keep", "coord test b", "sq-cases"])
}

@Test func workerNamesNeedAClaudeBgCommandOfTheirOwn() {
    #expect(workerNames("claude -n plain \"Reply OK.\"") == [])                                  // not --bg
    #expect(workerNames("git commit -m \"Hooks exit in a worker (claude --bg -n x)\"") == [])   // quoted
    #expect(workerNames("echo claude; ls --bg -n x") == [])                                       // another command
    #expect(workerNames("claude --bg \"Reply OK.\"") == [])                                       // no name
    #expect(workerNames("ls && ~/.local/bin/claude --bg \\\n  -n two \"Go.\"; claude --bg -n three x") == ["two", "three"])
}

@Test func markedLinesAreTheLinesGrepWouldKeep() {
    let file = """
    {"type":"user","n":1}
    {"n":2,"x":"<task-notification> and --bg"}
    {"n":3,"x":"Monitor started (task b1, …"}
    {"n":4}
    {"n":5,"x":"claude --bg"}
    """
    #expect(markedLines(Data(file.utf8)) == [#"{"n":2,"x":"<task-notification> and --bg"}"#, #"{"n":3,"x":"Monitor started (task b1, …"}"#,
                                             #"{"n":5,"x":"claude --bg"}"#])
    #expect(markedLines(Data()) == [])
    #expect(markedLines(Data("--bg".utf8)) == ["--bg"])
    // The same tasks from the marked lines as from every line.
    let lines = [agentLaunch("a1"), bashUse("claude --bg -n w x"), scriptLaunch("b1")] + noticeCopies(notice("b1"))
    let transcript = Data(lines.joined(separator: "\n").utf8)
    #expect(backgroundTasks(markedLines(transcript), startedAt: sessionStart) == BackgroundTasks(running: ["a1"], workers: ["w"]))
}

/// A TaskStop result, as Claude Code writes it: a JSON object as the tool result's text.
func taskStop(_ id: String, type: String = "local_bash") -> Substring {
    toolResult(#"{"message":"Successfully stopped task: \#(id) (tail -f mac/run/listener.log)","task_id":"\#(id)","task_type":"\#(type)"}"#,
               at: "2026-11-14T20:10:00.000Z")
}

/// SendMessage's result for a background agent it resumes, as text parts.
func resume(_ id: String, at: String) -> Substring {
    toolResult(#"{"success":true,"message":"Resuming agent \#(id.prefix(7))","resumedAgentId":"\#(id)","pin":{"id":"\#(id)","name":"\#(id)","ref":"39531d"}}"#,
               at: at, parts: true)
}

@Test func aResumedAgentRunsUntilItsNextNotice() {
    let id = "ad2278dcb7b351630"
    let first = [agentLaunch(id, at: "2026-11-14T20:00:00.000Z")] + noticeCopies(notice(id), at: "2026-11-14T20:05:00.000Z")
    #expect(backgroundTasks(first, startedAt: sessionStart).running.isEmpty)
    let resumed = first + [resume(id, at: "2026-11-14T20:10:00.000Z")]
    #expect(backgroundTasks(resumed, startedAt: sessionStart).running == [id])
    let second = resumed + noticeCopies(notice(id), at: "2026-11-14T20:15:00.000Z")
    #expect(backgroundTasks(second, startedAt: sessionStart).running.isEmpty)
    // A resume of an agent launched before the session started counts: the resume is what runs.
    let early = [agentLaunch(id, at: "2026-11-14T19:00:00.000Z"), queueCopy(notice(id), at: "2026-11-14T19:05:00.000Z"),
                 resume(id, at: "2026-11-14T20:10:00.000Z")]
    #expect(backgroundTasks(early, startedAt: sessionStart).running == [id])
    // A resume before the session started is gone with its process.
    #expect(backgroundTasks([resume(id, at: "2026-11-14T19:10:00.000Z")], startedAt: sessionStart).running.isEmpty)
}

@Test func aNoticeCopyWrittenAfterAResumeKeepsItsOwnTime() {
    let id = "a594cf1028cbbb850"
    let lines = [agentLaunch(id, at: "2026-11-14T20:00:00.000Z"), queueCopy(notice(id), at: "2026-11-14T20:05:00.000Z"),
                 resume(id, at: "2026-11-14T20:10:00.000Z"),
                 attachmentCopy(notice(id), at: "2026-11-14T20:05:00.000Z")]   // written after the resume, timed before it
    #expect(backgroundTasks(lines, startedAt: sessionStart).running == [id])
}

@Test func aQuotedResumeStartsNothing() {
    let quoted = toolResult(#"   2 {"success":true,"message":"Resuming agent ad2278d","resumedAgentId":"ad2278dcb7b351630"}"#)
    #expect(backgroundTasks([quoted], startedAt: sessionStart).running.isEmpty)
}

@Test func aScriptStoppedWithTaskStopEnds() {
    // A stopped script gets no notice, only TaskStop's result.
    #expect(backgroundTasks([scriptLaunch("b73bigd7b"), scriptLaunch("b2"), taskStop("b73bigd7b")], startedAt: sessionStart).running == ["b2"])
}

@Test func aMonitorStoppedWithTaskStopEnds() {
    let monitor = toolResult("Monitor started (task buyfnqaoe, expires in 6m unless the source ends first). You will be notified on each event.")
    let event = noticeCopies(notice("buyfnqaoe", status: nil, event: "06:35:54 va-send refused"))
    #expect(backgroundTasks([monitor] + event + [taskStop("buyfnqaoe", type: "monitor")], startedAt: sessionStart).running.isEmpty)
}

@Test func aQuotedStopEndsNothing() {
    let quoted = toolResult(#"   3 Successfully stopped task: b1 (S=…"#)
    let file = toolResult(#"{"type":"user","content":"{\"message\":\"Successfully stopped task: b1 (…)\"}"}"#)
    #expect(backgroundTasks([scriptLaunch("b1"), quoted, file], startedAt: sessionStart).running == ["b1"])
}

/// A session file from ~/.claude/sessions, parsed.
func sessionFile(pid: Int, kind: String, name: String, status: String, jobId: String? = nil) -> (pid: Int, session: ClaudeSession) {
    let job = jobId.map { #","jobId":"\#($0)""# } ?? ""
    return parseSessionFile(Data(#"{"pid":\#(pid),"sessionId":"s\#(pid)","cwd":"/r","kind":"\#(kind)","name":"\#(name)","status":"\#(status)","startedAt":1\#(job)}"#.utf8))!
}

/// What `claude --bg -n <name>` prints for one worker (its job ID, then its name, then its commands).
func workerOutput(_ id: String, _ name: String) -> String {
    "backgrounded · \(id) · \(name)\n  claude agents             list sessions\n  claude attach \(id)    open in this terminal\n  claude stop \(id)      stop it"
}

@Test func aLoopsWorkersCountByTheJobIDsItsOutputPrinted() {
    // One Bash loop starting three workers: workerNames gets "$n", the output names each job ID.
    let loop = bashUse(#"for n in w-one w-two w-three; do claude --bg -n $n -w $n "Read brief-$n.md"; done"#)
    let output = toolResult(["a1b2c3d4", "e5f6a7b8", "c9d0e1f2"].map { workerOutput($0, "w") }.joined(separator: "\n"))
    let tasks = backgroundTasks(markedLines(Data(([loop, output].joined(separator: "\n") + "\n").utf8)), startedAt: sessionStart)
    #expect(tasks.workers == ["$n", "a1b2c3d4", "e5f6a7b8", "c9d0e1f2"])
    #expect(tasks.running.isEmpty)
    let files = [
        sessionFile(pid: 1, kind: "bg", name: "w-one", status: "busy", jobId: "a1b2c3d4"),
        sessionFile(pid: 2, kind: "bg", name: "w-two", status: "waiting", jobId: "e5f6a7b8"),
        sessionFile(pid: 3, kind: "bg", name: "w-three", status: "busy", jobId: "c9d0e1f2"),
        sessionFile(pid: 4, kind: "bg", name: "other", status: "busy", jobId: "99999999"),   // another tab's
    ]
    #expect(backgroundTotal(tasks, files: files, parents: [1: 9, 2: 9, 3: 9, 4: 9]) == 3)
}

@Test func aWorkerMatchedByNameAndJobIDCountsOnceAndANameOnlyLaunchStillCounts() {
    let files = [
        sessionFile(pid: 1, kind: "bg", name: "by-both", status: "busy", jobId: "a1b2c3d4"),
        sessionFile(pid: 2, kind: "bg", name: "by-name", status: "busy"),   // no jobId in its file
        sessionFile(pid: 3, kind: "bg", name: "done", status: "idle", jobId: "c9d0e1f2"),   // finished
        sessionFile(pid: 4, kind: "bg", name: "gone", status: "busy", jobId: "d3e4f5a6"),   // its process exited
    ]
    let parents = [1: 9, 2: 9, 3: 9]
    #expect(busyWorkers(files, parents: parents, names: ["by-both", "a1b2c3d4"]) == 1)
    #expect(busyWorkers(files, parents: parents, names: ["by-name"]) == 1)
    #expect(busyWorkers(files, parents: parents, names: ["done", "c9d0e1f2", "gone", "d3e4f5a6"]) == 0)
    let lines = [bashUse("claude --bg -n by-both -w by-both go"), toolResult(workerOutput("a1b2c3d4", "by-both")),
                 bashUse("claude --bg -n by-name go")]
    #expect(backgroundTotal(backgroundTasks(lines, startedAt: sessionStart), files: files, parents: parents) == 2)
}

@Test func aQuotedWorkerLaunchAddsNoJobID() {
    let grep = toolResult("log.txt:backgrounded · a1b2c3d4 · w\n  3 backgrounded · e5f6a7b8 · w")
    let parts = toolResult("note\n" + workerOutput("c9d0e1f2", "w"), parts: true)
    #expect(backgroundTasks([grep, parts], startedAt: sessionStart).workers == ["c9d0e1f2"])
}

@Test func busyAndWaitingWorkersWithARunningProcessCount() {
    let files = [
        sessionFile(pid: 1, kind: "bg", name: "notice-keep", status: "busy"),
        sessionFile(pid: 2, kind: "bg", name: "fable-date", status: "idle"),
        sessionFile(pid: 3, kind: "bg", name: "perm-probe", status: "waiting"),
        sessionFile(pid: 4, kind: "interactive", name: "Coordinator", status: "busy"),
        sessionFile(pid: 5, kind: "bg", name: "someone-elses", status: "busy"),
        sessionFile(pid: 6, kind: "bg", name: "crashed", status: "busy"),   // its process is gone: a stale file
    ]
    let running = [1: 99, 2: 99, 3: 99, 4: 99, 5: 99]
    #expect(busyWorkers(files, parents: running, names: ["notice-keep", "fable-date", "perm-probe", "Coordinator", "crashed"]) == 2)
    #expect(busyWorkers(files, parents: running, names: []) == 0)
    #expect(busyWorkers(files, parents: [:], names: ["notice-keep"]) == 0)
}

@Test func sessionFilesGiveTheStartInMillisecondsAndAWorkersKindNameAndJobID() throws {
    let file = Data(#"{"pid":3,"sessionId":"s","cwd":"/r","status":"idle","startedAt":1794664203228,"kind":"bg","name":"kb-docs","jobId":"a1b2c3d4"}"#.utf8)
    let session = try #require(parseSessionFile(file)).session
    #expect(session.startedAt == 1794664203228)
    #expect(session.kind == "bg")
    #expect(session.name == "kb-docs")
    #expect(session.jobId == "a1b2c3d4")
    let bare = try #require(parseSessionFile(Data(#"{"pid":3,"sessionId":"s","cwd":"/r"}"#.utf8))).session
    #expect(bare.startedAt == nil && bare.kind == nil && bare.name == nil && bare.jobId == nil)
}

// Decision 2's table (specs/archive/mac-tab-activity.md).

@Test func landingTailSaysWorkingAndTheBackgroundTotal() {
    #expect(withActivity("Coordinator", tail: activityTail(status: "busy", background: 0)) == "Coordinator. Working.")
    #expect(withActivity("Coordinator", tail: activityTail(status: "busy", background: 2)) == "Coordinator. Working, 2 in background.")
    #expect(withActivity("Coordinator", tail: activityTail(status: "idle", background: 3)) == "Coordinator. 3 in background.")
    #expect(withActivity("Coordinator", tail: activityTail(status: "idle", background: 0)) == "Coordinator")   // as before
    #expect(withActivity("Coordinator", tail: activityTail(status: "busy", background: 1)) == "Coordinator. Working, 1 in background.")
    // Only busy is working: a dialog has its own reminder.
    #expect(activityTail(status: "waiting", background: 0) == nil)
    #expect(activityTail(status: "waiting", background: 2) == "2 in background.")
    #expect(activityTail(status: nil, background: 0) == nil)
    #expect(withActivity("voice actions. Coordinator", tail: "Working.") == "voice actions. Coordinator. Working.")
    #expect(withActivity("Done.", tail: "Working.") == "Done. Working.")
}

@Test func theTailComesBeforeAWaitingRequestOrSummary() {
    let titled = "Coordinator\(approvalPhrase)Bash: ls."
    let name = withActivity("Coordinator", tail: "Working, 2 in background.")
    #expect(arrivalSpeech(name: name, request: titled, waiting: []) == "Coordinator. Working, 2 in background. \(titled)")
    #expect(arrivalSpeech(name: name, waiting: ["It passed."]) == "Coordinator. Working, 2 in background. It passed.")
    #expect(arrivalSpeech(name: withActivity("Coordinator", tail: nil), request: titled, waiting: []) == titled)   // as before
}

@Test func stateLineEndsWithTheBackgroundTotal() {
    let now = 1_000_000.0
    #expect(stateLine(status: "busy", activeAt: now - 4 * 60, now: now, background: 0) == "Working, for 4 minutes.")
    #expect(stateLine(status: "busy", activeAt: now - 4 * 60, now: now, background: 2) == "Working, for 4 minutes, 2 in background.")
    #expect(stateLine(status: "idle", activeAt: nil, now: now, background: 3) == "Idle, 3 in background.")
    #expect(stateLine(status: "idle", activeAt: nil, now: now) == "Idle.")
    #expect(stateLine(status: "idle", activeAt: now - 60, now: now, background: 1) == "Idle, for 1 minute, 1 in background.")
    #expect(stateLine(status: nil, activeAt: nil, now: now, background: 2) == "No status.")
}

@Test func statusSentenceIsFollowedByTheBackgroundTotal() {
    let state = "Idle, for 5 minutes, 2 in background."
    #expect(statusSpeech("Idle, for 5 minutes. It finished the tests.\n", state: state, background: 2)
            == "Idle, for 5 minutes. It finished the tests. 2 in background.")
    #expect(statusSpeech("It finished.", state: "Working, for 1 minute.", background: 0) == "It finished.")
    // With no sentence, the state line alone carries the count.
    #expect(statusSpeech(nil, state: state, background: 2) == state)
    #expect(statusSpeech("  ", state: state, background: 2) == state)
}

// run/tab-activity.json and the activity pass's cache (specs/archive/mac-tab-sidebar.md, step 4).

@Test func theActivityFilesJSON() throws {
    let data = tabActivityJSON(at: 1794700700.5, counts: ["supa-a": 2, "supa-b": 0])
    let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(object["at"] as? Double == 1794700700.5)
    let tabs = try #require(object["tabs"] as? [String: [String: Int]])
    #expect(tabs == ["supa-a": ["background": 2], "supa-b": ["background": 0]])
    #expect(String(decoding: tabActivityJSON(at: 5, counts: [:]), as: UTF8.self) == "{\"at\":5,\"tabs\":{}}")
}

@Test func anUnchangedTranscriptIsntReadAgainAChangedOneIs() {
    let cache = BackgroundCache()
    let transcript = Data((jsonLine(["x": 1]) + "\n" + agentLaunch("a1") + "\n" + scriptLaunch("b1") + "\n").utf8)
    var reads = 0
    func read() -> Data? { reads += 1; return transcript }
    let key = TranscriptKey(path: "/t/one.jsonl", size: transcript.count, modified: 100, startedAt: sessionStart)
    let first = cache.tasks(key, read: read)
    #expect(first.fresh && first.tasks.running == ["a1", "b1"])
    let again = cache.tasks(key, read: read)
    #expect(!again.fresh && again.tasks == first.tasks && reads == 1)
    // Grown, touched, or the session restarted: read again.
    for changed in [TranscriptKey(path: key.path, size: key.size + 1, modified: 100, startedAt: sessionStart),
                    TranscriptKey(path: key.path, size: key.size + 1, modified: 101, startedAt: sessionStart),
                    TranscriptKey(path: key.path, size: key.size + 1, modified: 101, startedAt: sessionStart + 1)] {
        #expect(cache.tasks(changed, read: read).fresh)
    }
    #expect(reads == 4)
    // A launch from before a restart's startedAt no longer counts once read with it.
    let restarted = TranscriptKey(path: key.path, size: 1, modified: 1, startedAt: 1_800_000_000_000)
    #expect(cache.tasks(restarted, read: read).tasks.running.isEmpty)
}

@Test func theCacheForgetsClosedTabsAndAnUnreadableFileIsEmpty() {
    let cache = BackgroundCache()
    var reads = 0
    let key = TranscriptKey(path: "/t/gone.jsonl", size: -1, modified: 0, startedAt: nil)
    #expect(cache.tasks(key) { reads += 1; return nil }.tasks == BackgroundTasks())
    cache.keepOnly(["/t/other.jsonl"])
    #expect(cache.tasks(key) { reads += 1; return nil }.fresh)
    cache.keepOnly([key.path])
    #expect(!cache.tasks(key) { reads += 1; return nil }.fresh)
    #expect(reads == 2)
}

// Copilot's background subagents (specs/archive/mac-tab-sidebar.md, step 9), in made-up events.jsonl lines in
// the shapes seen on this Mac (2026-11-16). Every message text holds a marker that must not be kept.

let copilotMarker = "PRIVATE-MARKER-4c1e"

func copilotEvent(_ type: String, _ data: [String: Any] = [:]) -> String {
    String(decoding: try! JSONSerialization.data(withJSONObject: ["type": type, "id": UUID().uuidString,
        "timestamp": "2026-11-16T19:00:00.000Z", "data": data], options: [.sortedKeys, .withoutEscapingSlashes]), as: UTF8.self)
}

func copilotStart(_ id: String, mode: String = "background") -> String {
    copilotEvent("subagent.started", ["toolCallId": id, "executionMode": mode, "agentName": "general-purpose",
                                      "agentDescription": "\(copilotMarker) task", "resumable": true])
}

func copilotLog(_ events: [String]) -> Data { Data((events.joined(separator: "\n") + "\n").utf8) }

@Test func copilotsBackgroundSubagentsRunUntilTheirCompletion() {
    let log = copilotLog([
        copilotEvent("session.start", ["context": ["cwd": "/a"]]),
        copilotEvent("user.message", ["content": "\(copilotMarker) start two in the background"]),
        copilotStart("call_a"), copilotStart("call_b"), copilotStart("call_sync", mode: "sync"),
        copilotEvent("assistant.message", ["content": "\(copilotMarker) \"type\":\"subagent.started\" quoted"]),
        copilotEvent("subagent.completed", ["toolCallId": "call_a", "durationMs": 1000, "totalTokens": 5]),
        copilotEvent("subagent.completed", ["toolCallId": "call_sync"]),
    ])
    let tasks = copilotBackgroundTasks(markedLines(log, markers: copilotActivityMarkers))
    #expect(tasks == BackgroundTasks(running: ["call_b"]))
    #expect(!String(describing: tasks).contains(copilotMarker))
}

@Test func aCopilotProcessStartOrResumeDropsTheLastOnesTasks() {
    let crashed = [copilotEvent("session.start"), copilotStart("old")]
    #expect(copilotBackgroundTasks(markedLines(copilotLog(crashed + [copilotEvent("session.start")]),
                                               markers: copilotActivityMarkers)).running.isEmpty)
    #expect(copilotBackgroundTasks(markedLines(copilotLog(crashed + [copilotEvent("session.resume"), copilotStart("new")]),
                                               markers: copilotActivityMarkers)).running == ["new"])
    #expect(copilotBackgroundTasks(markedLines(copilotLog(crashed), markers: copilotActivityMarkers)).running == ["old"])
}

@Test func copilotLinesThatArentEventsCountNothing() {
    let lines: [Substring] = ["{\"type\":\"subagent.started\",\"data\":{\"executionMode\":\"background\"}}",   // no toolCallId
                              "{\"type\":\"subagent.started\",\"data\":{\"toolCallId\":\"x\",\"executionMode\":\"bac",   // half written
                              "not json \"type\":\"subagent.started\""]
    #expect(copilotBackgroundTasks(lines).running.isEmpty)
}

@Test func theCacheCountsCopilotsEventLogWithItsAgent() {
    let cache = BackgroundCache()
    let log = copilotLog([copilotEvent("session.start"), copilotStart("c1")])
    let key = TranscriptKey(path: "/c/events.jsonl", size: log.count, modified: 1, startedAt: nil)
    let first = cache.tasks(key, agent: .copilot) { log }
    #expect(first.fresh && first.tasks.running == ["c1"])
    #expect(!cache.tasks(key, agent: .copilot) { log }.fresh)
}

@Test func theBackgroundTotalIsLandingsSum() {
    let files = [sessionFile(pid: 1, kind: "bg", name: "w1", status: "busy"), sessionFile(pid: 2, kind: "bg", name: "w2", status: "idle")]
    let parents = [1: 99, 2: 99]
    #expect(backgroundTotal(BackgroundTasks(running: ["a1", "b1"], workers: ["w1", "w2"]), files: files, parents: parents) == 3)
    #expect(backgroundTotal(BackgroundTasks(running: ["a1"]), files: files, parents: parents) == 1)
    #expect(backgroundTotal(BackgroundTasks(), files: files, parents: parents) == 0)
}
