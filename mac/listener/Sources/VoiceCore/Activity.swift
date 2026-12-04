import Foundation

// Tab activity (specs/archive/mac-tab-activity.md): whether a Claude Code tab's main turn is working, and how
// many tasks run in the background, as a tail after the tab's name on landing (the D-pad, L) and on
// L's double tap, and in A's double-tap state line. A task is a background agent or script the
// session launched, or a worker (`claude --bg`) it started whose session file shows it at work.
// va-listen reads the transcript, the session files and `ps`; this file decides.

/// The tool result of an Agent call run in the background starts with this, and names the agent on
/// a later line ("agentId: a97c7e10ed803e5b9 (internal ID …)"; Claude Code 2.1.325).
public let agentLaunchMarker = "Async agent launched successfully"
/// The tool result of a Bash call run in the background starts with this, followed by its ID
/// ("Command running in background with ID: b2uszme2m. Output is being written to: …").
public let scriptLaunchMarker = "Command running in background with ID: "
/// A foreground Bash call moved to the background is a background script too. Its tool result starts
/// "Command " and its first line has this, followed by its ID: "Command was moved to the background
/// (ID: b73bigd7b) so that a message …", or "Command did not complete within its 120s timeout and was
/// moved to the background (ID: b9ssl3m3s). …" (seen 2026-11-14).
public let movedLaunchMarker = "moved to the background (ID: "
/// The Monitor tool's result starts with this, followed by its ID ("Monitor started (task bjyaf2hz6,
/// expires in 30m …").
public let monitorLaunchMarker = "Monitor started (task "
/// A background task's notice, as the session is told it: `<task-id><id></task-id>`, then a `<status>`
/// (completed, failed, killed or stopped) when it has ended, or a Monitor's `<event>` with none while
/// it runs. The same notice is copied into several record types (user, queue-operation, attachment,
/// api-request-blob), so ends are matched by ID, as a set.
public let taskNotificationMarker = "<task-notification>"
/// A Monitor that expires gets no `<status>`, only an event that starts with this ("[Monitor expired
/// after 30m with 58 events delivered. …]"); one whose source ends gets `<status>completed</status>`.
public let monitorExpiredEvent = "<event>[Monitor expired"
/// A task stopped with TaskStop. A script or Monitor stopped this way gets no notice, only this tool
/// result, a JSON object whose message starts with it ({"message":"Successfully stopped task:
/// b73bigd7b (…)","task_id":"b73bigd7b","task_type":"local_bash",…}; 14 of 14 seen on 2026-11-14); a
/// stopped agent gets `<status>killed</status>` too.
public let stoppedMarker = "Successfully stopped task: "
let stoppedResultStart = "{\"message\":\"" + stoppedMarker
/// A background agent resumed with SendMessage runs again under its first ID, after the notice that
/// ended its first run. Its tool result is a JSON object whose message starts with this:
/// {"success":true,"message":"Resuming agent ad2278d","resumedAgentId":"ad2278dcb7b351630",…}
/// (15 resumes in 12 transcripts by 2026-11-14).
public let resumedMarker = "Resuming agent "
let resumedResultStart = "{\"success\":true,\"message\":\"" + resumedMarker
/// Each worker `claude --bg` starts prints a line that starts with this, then its job ID (the session
/// file's `jobId`) and its name: "backgrounded · e09f4440 · desk-spec", then the commands for it
/// (seen 2026-11-22). A Bash loop that starts several gives one such line each in one tool result.
public let workerLaunchMarker = "backgrounded · "
/// The strings a transcript's lines are kept by (markedLines), so only those that can matter are
/// parsed: the launches and resumes, the notices, TaskStop's result, and a worker's start (`claude --bg`
/// in a command, and its output).
public let activityMarkers = [agentLaunchMarker, scriptLaunchMarker, movedLaunchMarker, monitorLaunchMarker, resumedMarker,
                              taskNotificationMarker, stoppedMarker, "--bg", workerLaunchMarker]
let launchMarkers = [agentLaunchMarker, scriptLaunchMarker, movedLaunchMarker, monitorLaunchMarker, resumedMarker]

/// The lines of a transcript that hold any of `markers`, in order and each once, as `grep -F` would
/// print them. Found with memmem over the whole file, one marker per thread: /usr/bin/grep -F with
/// six of these patterns took 670 ms on a 19 MB transcript (2026-11-14), memmem about 10 ms a
/// marker, and a line is only parsed once a marker is in it.
public func markedLines(_ data: Data, markers: [String] = activityMarkers) -> [Substring] {
    data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) -> [Substring] in
        guard let base = buffer.baseAddress, !buffer.isEmpty else { return [] }
        var found = [[(start: Int, end: Int)]](repeating: [], count: markers.count)
        found.withUnsafeMutableBufferPointer { results in
            DispatchQueue.concurrentPerform(iterations: markers.count) { index in
                let needle = Array(markers[index].utf8)
                var lines: [(start: Int, end: Int)] = []
                var offset = 0
                while offset < buffer.count, let hit = memmem(base + offset, buffer.count - offset, needle, needle.count) {
                    let at = base.distance(to: UnsafeRawPointer(hit))
                    var start = at
                    while start > 0 && buffer[start - 1] != 0x0A { start -= 1 }
                    let end = memchr(base + at, 0x0A, buffer.count - at).map { base.distance(to: UnsafeRawPointer($0)) } ?? buffer.count
                    lines.append((start, end))
                    offset = end + 1
                }
                results[index] = lines
            }
        }
        var lines: [Int: Int] = [:]   // a marked line's start → its end
        for line in found.joined() { lines[line.start] = line.end }
        return lines.keys.sorted().map { start in
            Substring(String(decoding: UnsafeRawBufferPointer(rebasing: buffer[start..<lines[start]!]), as: UTF8.self))
        }
    }
}

/// What a transcript says runs in the background: the IDs of the background agents and scripts that
/// are still running, and the workers the session started, by the names in its `claude --bg -n <name>`
/// commands and the job IDs their output printed, in one set, which their session files say are at
/// work or not (busyWorkers). The IDs count however the command was written: a loop's `-n $n` gives
/// the name "$n", which no session file has (2026-11-22).
public struct BackgroundTasks: Equatable, Sendable {
    public let running: Set<String>
    public let workers: Set<String>
    public init(running: Set<String> = [], workers: Set<String> = []) {
        self.running = running; self.workers = workers
    }
}

/// The background tasks in a transcript's lines (all of them, or only those holding activityMarkers).
/// Running: a task whose latest start (a launch, or an agent's resume) is later than its latest end
/// (a notice, endedTasks, or TaskStop's result, stoppedID), by each record's `timestamp`, not by the
/// lines' order: an attachment copy of a notice keeps the notice's time though it is written later.
/// Records with no timestamp (api-request-blob) are skipped. A start counts only at or after
/// `startedAt`, the session file's (milliseconds since 1970, as ClaudeSession has it; nil compares
/// nothing): one from before a /restart or a resume never ends in the transcript, but its process is
/// gone. An end with no start is ignored. A start or a stop counts only as the start of a tool
/// result's text, so a transcript that quotes one (a grep's output, a file that mentions it) adds
/// nothing. Workers: the names in each Bash tool_use's command (workerNames) and the job IDs in each
/// tool result's output (launchedWorkers), at any time, since a worker outlives its coordinator's restart.
public func backgroundTasks(_ lines: [Substring], startedAt: Double?) -> BackgroundTasks {
    var started: [String: Double] = [:]   // each task's latest start
    var ended: [String: Double] = [:]     // each task's latest end
    var workers = Set<String>()
    let since = startedAt.map { $0 / 1000 }
    let clock = RecordClock()
    // The quote: a launch starts a JSON string (the tool result's content or text part), and a
    // worker's command is a Bash tool_use's. Lines without them are never parsed.
    let launchStarts = launchMarkers.map { "\"" + ($0 == movedLaunchMarker ? "Command " : $0) }
    for var line in lines {
        let (notice, launch, stop, worker, spawned) = line.withUTF8 { bytes in
            (has(bytes, taskNotificationMarker), launchStarts.contains { has(bytes, $0) }, has(bytes, stoppedMarker),
             has(bytes, "--bg") && has(bytes, "\"name\":\"Bash\""), has(bytes, workerLaunchMarker))
        }
        guard notice || launch || stop || worker || spawned, !line.hasPrefix("{\"type\":\"api-request-blob\""),
              let record = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
        let time = clock.time(record)
        if notice, let time {
            for id in line.withUTF8(endedTasks) { ended[id] = max(ended[id] ?? time, time) }
        }
        guard let message = record["message"] as? [String: Any],
              let content = message["content"] as? [[String: Any]] else { continue }
        switch record["type"] as? String {
        case "user" where launch || stop || spawned:
            if spawned { for item in content { workers.formUnion(launchedWorkers(item)) } }
            guard launch || stop, let time else { continue }
            for id in content.compactMap(stoppedID) { ended[id] = max(ended[id] ?? time, time) }
            guard launch, since.map({ time >= $0 }) ?? true else { continue }
            for id in content.compactMap(launchedID) { started[id] = max(started[id] ?? time, time) }
        case "assistant" where worker:
            for use in content where use["type"] as? String == "tool_use" && use["name"] as? String == "Bash" {
                if let command = (use["input"] as? [String: Any])?["command"] as? String {
                    workers.formUnion(workerNames(command))
                }
            }
        default: continue
        }
    }
    let running = started.filter { id, at in ended[id].map { at > $0 } ?? true }.keys
    return BackgroundTasks(running: Set(running), workers: workers)
}

/// Where `needle` is in `bytes[from..<to]`, or nil (memmem: a long line's String search was the slow part).
func find(_ needle: String, in bytes: UnsafeBufferPointer<UInt8>, from: Int = 0, to: Int? = nil) -> Int? {
    let to = to ?? bytes.count
    guard let base = bytes.baseAddress, from < to else { return nil }
    return Array(needle.utf8).withUnsafeBytes { pattern in
        memmem(base + from, to - from, pattern.baseAddress!, pattern.count)
            .map { UnsafeRawPointer(base).distance(to: UnsafeRawPointer($0)) }
    }
}

func has(_ bytes: UnsafeBufferPointer<UInt8>, _ needle: String) -> Bool { find(needle, in: bytes) != nil }

/// The tasks a line's notices end: in each `<task-notification>`, up to its close (or the line's end),
/// the `<task-id>` when the notice has a `<status>`, or is a Monitor's expiry. A Monitor's other
/// events leave it running. Their text is escaped (`&lt;`), so a tag in it is never taken for one. The
/// line is read as text, with no JSON parse, in every record type: Claude Code's JSON leaves "/"
/// unescaped, so the closing tags are as written.
func endedTasks(_ bytes: UnsafeBufferPointer<UInt8>) -> [String] {
    var ids: [String] = []
    var offset = 0
    while let start = find(taskNotificationMarker, in: bytes, from: offset) {
        let end = find("</task-notification>", in: bytes, from: start) ?? bytes.count
        offset = end + 1
        guard find("<status>", in: bytes, from: start, to: end) != nil || find(monitorExpiredEvent, in: bytes, from: start, to: end) != nil,
              let open = find("<task-id>", in: bytes, from: start, to: end).map({ $0 + "<task-id>".utf8.count }),
              let close = find("</task-id>", in: bytes, from: open, to: end) else { continue }
        ids.append(String(decoding: UnsafeBufferPointer(rebasing: bytes[open..<close]), as: UTF8.self))
    }
    return ids
}

/// Records' `timestamp`s ("2026-11-13T22:45:27.338Z", or with no fraction) in seconds since 1970,
/// with one pair of formatters for a whole transcript.
final class RecordClock {
    private let fractional = ISO8601DateFormatter(), whole = ISO8601DateFormatter()
    init() {
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        whole.formatOptions = [.withInternetDateTime]
    }
    func time(_ record: [String: Any]) -> Double? {
        guard let text = record["timestamp"] as? String else { return nil }
        return (fractional.date(from: text) ?? whole.date(from: text))?.timeIntervalSince1970
    }
}

/// The ID a tool result started in the background, or nil when it started none: its text (a string,
/// or its text parts joined) starts with a launch (an agent, a script, a command moved to the
/// background, or a Monitor) or an agent's resume (its `resumedAgentId`).
func launchedID(_ item: [String: Any]) -> String? {
    guard let text = toolResultText(item) else { return nil }
    if text.hasPrefix(resumedResultStart) {
        let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
        return (object?["resumedAgentId"] as? String).flatMap { idWord($0[...]) }
    }
    for marker in [scriptLaunchMarker, monitorLaunchMarker] where text.hasPrefix(marker) {
        return idWord(text.dropFirst(marker.count))
    }
    if text.hasPrefix("Command "), let firstLine = text.split(separator: "\n").first,
       let label = firstLine.range(of: movedLaunchMarker) { return idWord(firstLine[label.upperBound...]) }
    if text.hasPrefix(agentLaunchMarker), let label = text.range(of: "agentId: ") { return idWord(text[label.upperBound...]) }
    return nil
}

/// The job IDs of the workers a tool result's output says `claude --bg` started: the ID after
/// workerLaunchMarker at the start of any of its text's lines, so a loop's several launches count,
/// and a line that only quotes one (a grep's `path:backgrounded · …`) adds nothing.
func launchedWorkers(_ item: [String: Any]) -> [String] {
    guard let text = toolResultText(item) else { return [] }
    return text.split(separator: "\n").compactMap { line in
        line.hasPrefix(workerLaunchMarker) ? idWord(line.dropFirst(workerLaunchMarker.count)) : nil
    }
}

/// The ID a tool result stopped (TaskStop), or nil: its text starts with stoppedResultStart.
func stoppedID(_ item: [String: Any]) -> String? {
    guard let text = toolResultText(item), text.hasPrefix(stoppedResultStart) else { return nil }
    return idWord(text.dropFirst(stoppedResultStart.count))
}

/// A tool result's text: its content as a string, or its text parts joined. Nil for anything else.
func toolResultText(_ item: [String: Any]) -> String? {
    guard item["type"] as? String == "tool_result" else { return nil }
    if let string = item["content"] as? String { return string }
    if let parts = item["content"] as? [[String: Any]] { return parts.compactMap { $0["text"] as? String }.joined(separator: "\n") }
    return nil
}

/// The ID at the start of `text`: its letters, digits, hyphens and underscores.
func idWord(_ text: Substring) -> String? {
    let id = text.prefix { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    return id.isEmpty ? nil : String(id)
}

/// The names of the workers a Bash command starts: the word after `-n` or `--name` in each `claude`
/// command with `--bg`. The command is split into words roughly as the shell would: quotes group a
/// word and are dropped, a backslash keeps the next character, and `;`, `&`, `|` and newlines end a
/// command, so a quoted mention ("… claude --bg -n x …" in a commit message) starts nothing.
public func workerNames(_ command: String) -> [String] {
    shellCommands(command).compactMap { words in
        guard let claude = words.firstIndex(where: { $0 == "claude" || $0.hasSuffix("/claude") }) else { return nil }
        let arguments = Array(words[(claude + 1)...])
        guard arguments.contains("--bg"),
              let flag = arguments.firstIndex(where: { $0 == "-n" || $0 == "--name" }),
              flag + 1 < arguments.count, !arguments[flag + 1].isEmpty else { return nil }
        return arguments[flag + 1]
    }
}

/// A shell command line as its simple commands, each as its words (workerNames).
func shellCommands(_ line: String) -> [[String]] {
    var commands: [[String]] = [], words: [String] = [], word = ""
    var inWord = false, escaped = false
    var quote: Character?
    func endWord() { if inWord { words.append(word) }; word = ""; inWord = false }
    func endCommand() { endWord(); if !words.isEmpty { commands.append(words) }; words = [] }
    for character in line {
        if escaped {
            escaped = false
            if character != "\n" { word.append(character); inWord = true }   // a backslash-newline joins lines
            continue
        }
        if let open = quote {
            if character == open { quote = nil }
            else if character == "\\" && open == "\"" { escaped = true }
            else { word.append(character) }
            continue
        }
        switch character {
        case "\\": escaped = true
        case "\"", "'": quote = character; inWord = true
        case " ", "\t": endWord()
        case "\n", ";", "&", "|": endCommand()
        default: word.append(character); inWord = true
        }
    }
    endCommand()
    return commands
}

/// How many of the session files (~/.claude/sessions/<pid>.json, parseSessionFile) are workers in
/// `names` (BackgroundTasks' workers: names and job IDs) at work: its `name` or its `jobId` in it, each
/// file counted once when both are, `kind` `bg`, `status` `busy` or `waiting` (on a dialog, which still
/// holds its work), and a process that is still running (in `parents`, `ps`'s, as claudeSessions
/// checks), so a crashed worker's stale file doesn't count. The same as `claude agents --json`'s
/// `background` entries (all ten matched on 2026-11-14), in about a millisecond instead of 150.
public func busyWorkers(_ files: [(pid: Int, session: ClaudeSession)], parents: [Int: Int], names: Set<String>) -> Int {
    files.filter { file in
        parents[file.pid] != nil && file.session.kind == "bg"
            && [file.session.name, file.session.jobId].contains { $0.map(names.contains) == true }
            && ["busy", "waiting"].contains(file.session.status ?? "")
    }.count
}

/// The background part of what is said: "2 in background." ("1 in background" stays singular, since
/// it reads the same either way).
public func backgroundSpeech(_ count: Int) -> String { "\(count) in background." }

/// What follows a tab's name on landing and on L's double tap (Curtis, 2026-11-14): "Working." for a
/// busy main turn, "Working, 2 in background.", "3 in background." with the turn not busy, and nil
/// with neither. Only `busy` is working: a dialog (`waiting`) has its own reminder on landing.
public func activityTail(status: String?, background: Int) -> String? {
    let working = status == "busy"
    switch (working, background > 0) {
    case (true, true): return "Working, \(backgroundSpeech(background))"
    case (true, false): return "Working."
    case (false, true): return backgroundSpeech(background)
    case (false, false): return nil
    }
}

/// Copilot's background subagents (specs/archive/mac-tab-sidebar.md, steps 8 and 9), from its events.jsonl:
/// these lines alone are kept (markedLines) and parsed, and of each only its type, `toolCallId` and
/// `executionMode`. Seen on this Mac (2026-11-16, Copilot CLI 1.0.109 to 1.0.112): a subagent starts
/// with `subagent.started` (`executionMode` `background` or `sync`) and ends with `subagent.completed`
/// with the same `toolCallId`; each process writes `session.start`, or `session.resume` when it
/// resumes a session. Not seen, so decide in use: how a failed or stopped subagent ends, and a
/// background `bash` (none was run in the background).
public let copilotActivityMarkers = ["\"type\":\"subagent.started\"", "\"type\":\"subagent.completed\"",
                                     "\"type\":\"session.start\"", "\"type\":\"session.resume\""]

/// The background subagents still running in Copilot's event log lines (all of them, or only those
/// holding copilotActivityMarkers), in the file's order (it is only appended to): each `subagent.started`
/// with `executionMode` `background` and no later `subagent.completed` of its `toolCallId`, since the
/// last `session.start` or `session.resume`, so a task of a process that has gone (a crash, an exit
/// mid-task, before a resume) isn't counted. Workers are Claude Code's alone: none here.
public func copilotBackgroundTasks(_ lines: [Substring]) -> BackgroundTasks {
    var running = Set<String>()
    for line in lines {
        guard let record = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
              let type = record["type"] as? String else { continue }
        let data = record["data"] as? [String: Any]
        let id = data?["toolCallId"] as? String
        switch type {
        case "session.start", "session.resume": running.removeAll()
        case "subagent.started" where data?["executionMode"] as? String == "background":
            if let id { running.insert(id) }
        case "subagent.completed":
            if let id { running.remove(id) }
        default: continue
        }
    }
    return BackgroundTasks(running: running)
}

/// run/tab-activity.json (specs/archive/mac-tab-sidebar.md, step 4), which the visual server's sidebar reads:
/// `{"at": <seconds since 1970>, "tabs": {"<zmx session>": {"background": <n>}}}`, written on every
/// pass so `at` shows the listener is alive (the server ignores a file more than 10 s old).
public func tabActivityJSON(at: Double, counts: [String: Int]) -> Data {
    let object: [String: Any] = ["at": at, "tabs": counts.mapValues { ["background": $0] }]
    return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
}

/// What a transcript's backgroundTasks were worked out from: its path, size and modification time,
/// and the session's startedAt, which they depend on too.
public struct TranscriptKey: Hashable, Sendable {
    public let path: String
    public let size: Int
    public let modified: Double
    public let startedAt: Double?
    public init(path: String, size: Int, modified: Double, startedAt: Double?) {
        self.path = path; self.size = size; self.modified = modified; self.startedAt = startedAt
    }
}

/// Each transcript's backgroundTasks, kept by its TranscriptKey, so the activity pass every 2 s reads
/// only the transcripts that changed. Used from one queue only (va-listen's activity pass).
public final class BackgroundCache: @unchecked Sendable {
    private var kept: [String: (key: TranscriptKey, tasks: BackgroundTasks)] = [:]
    public init() {}

    /// The tasks for `key`: kept ones while the key is unchanged, else `read`'s file worked out and
    /// kept: a Claude Code transcript (markedLines, backgroundTasks), or with `agent` copilot an
    /// events.jsonl (copilotActivityMarkers, copilotBackgroundTasks). `fresh` says whether it was read
    /// now. A file that can't be read counts as empty.
    public func tasks(_ key: TranscriptKey, agent: Agent = .claude, read: () -> Data?) -> (tasks: BackgroundTasks, fresh: Bool) {
        if let kept = kept[key.path], kept.key == key { return (kept.tasks, false) }
        let data = read() ?? Data()
        let tasks = agent == .copilot
            ? copilotBackgroundTasks(markedLines(data, markers: copilotActivityMarkers))
            : backgroundTasks(markedLines(data), startedAt: key.startedAt)
        kept[key.path] = (key, tasks)
        return (tasks, true)
    }

    /// Forgets the transcripts not in `paths` (tabs closed since).
    public func keepOnly(_ paths: Set<String>) {
        kept = kept.filter { paths.contains($0.key) }
    }
}

/// A tab's background total, as tabActivity counts it for the landing speech: its transcript's running
/// tasks, plus its workers at work (busyWorkers) when the transcript names any.
public func backgroundTotal(_ tasks: BackgroundTasks, files: [(pid: Int, session: ClaudeSession)], parents: [Int: Int]) -> Int {
    tasks.running.count + (tasks.workers.isEmpty ? 0 : busyWorkers(files, parents: parents, names: tasks.workers))
}

/// A tab's name with its activity tail after it, as a sentence of its own ("Coordinator. Working, 2 in
/// background."); the name exactly as before with no tail. Any waiting request or summary is said
/// after it (arrivalSpeech), so a request that starts with the tab's title no longer stands in for the
/// name: the name, the tail, then the request.
public func withActivity(_ name: String, tail: String?) -> String {
    guard let tail else { return name }
    guard !name.isEmpty else { return tail }
    return (name.hasSuffix(".") ? name : name + ".") + " " + tail
}
