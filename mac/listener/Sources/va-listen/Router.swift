import Foundation
import VoiceCore

// The Start router's call and its place in the Start path (specs/start-router.md, step 3): a Start
// take that misses the exact phrases gets the exact list-tabs phrases and the exact tab-name match
// (settled 6), then one model call, Opus 5.5 through Anthropic direct in Claude mode or a stripped
// `copilot -p` in Copilot mode, whose answer the listener checks against what it sent and runs
// itself. VoiceCore's Router.swift holds every pure part.

/// Read at the listener's start (bin/va-listen exports them), so a change takes a restart: the
/// provider and model (nil when VA_ROUTER_MODEL is set and empty: off), the speed and the whole wait.
let routerSettings = routerConfig(agent: agent, routerModel: env["VA_ROUTER_MODEL"], summaryModel: env["VA_SUMMARY_MODEL"])
let routerSpeed = RouterSpeed(environment: env["VA_ROUTER_SPEED"])
let routerWait = routerTimeout(env["VA_ROUTER_TIMEOUT_S"])

/// The Anthropic key, read at each routed take from `$HOME/.config/voice-actions/env`, as scribeKey
/// reads ElevenLabs'. Never logged, printed or put on a command line.
func anthropicKey() -> String? {
    guard let home = env["HOME"], !home.isEmpty,
          let text = try? String(contentsOfFile: "\(home)/.config/voice-actions/env", encoding: .utf8) else { return nil }
    return keysFileValue(text, name: "ANTHROPIC_API_KEY")
}

/// The first executable `name` on the listener's PATH, or nil.
func onPath(_ name: String) -> String? {
    for dir in (env["PATH"] ?? "").split(separator: ":") where !dir.isEmpty {
        let path = "\(dir)/\(name)"
        if FileManager.default.isExecutableFile(atPath: path) { return path }
    }
    return nil
}

/// Whether a routed take would make its call: routing on (VA_ROUTER_MODEL not empty) and, in Claude
/// mode, a key in the keys file, or in Copilot mode `copilot` on the PATH. Read at each take. With it
/// false, an "open <repo>" miss says the repos it knows, as before the router.
func routerOn() -> Bool {
    guard let settings = routerSettings else { return false }
    return settings.provider == .anthropic ? anthropicKey() != nil : onPath("copilot") != nil
}

/// The router's own session, ephemeral as Scribe's: no disk cache or cookie store for a keyed request.
let routerSession = URLSession(configuration: .ephemeral)

/// The call's metrics, kept by a per-task delegate (settled 7): they can arrive after the completion
/// handler, so `collected` is signalled when they do.
final class MetricsCollector: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var kept: URLSessionTaskMetrics?
    let collected = DispatchSemaphore(value: 0)
    var metrics: URLSessionTaskMetrics? { lock.lock(); defer { lock.unlock() }; return kept }
    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        lock.lock(); kept = metrics; lock.unlock()
        collected.signal()
    }
}

/// The last transaction's timings as the `net` object (VoiceCore's routerNetFields), or nil with none.
func netFields(_ metrics: URLSessionTaskMetrics?) -> [String: Any]? {
    guard let last = metrics?.transactionMetrics.last else { return nil }
    return routerNetFields(RouterNetTimes(
        domainLookupStart: last.domainLookupStartDate, domainLookupEnd: last.domainLookupEndDate,
        connectStart: last.connectStartDate, connectEnd: last.connectEndDate,
        secureConnectionStart: last.secureConnectionStartDate, secureConnectionEnd: last.secureConnectionEndDate,
        requestStart: last.requestStartDate, responseStart: last.responseStartDate, responseEnd: last.responseEndDate,
        reused: last.isReusedConnection, networkProtocol: last.networkProtocolName, proxy: last.isProxyConnection))
}

/// One POST to the Messages API, waiting at most until `deadline`: a 200's body, another status, a
/// failed connection, or a timeout (the task cancelled), with the call's `net` timings when they come
/// within routerMetricsWait of the reply (never waited for after a timeout or a cancel).
func postAnthropic(_ body: [String: Any], key: String, deadline: Date) -> (result: RouterCallResult, net: [String: Any]?) {
    let remaining = deadline.timeIntervalSinceNow
    guard remaining > 0 else { return (.timeout, nil) }
    guard let url = URL(string: anthropicMessagesURL),
          let data = try? JSONSerialization.data(withJSONObject: body) else { return (.connection, nil) }
    var request = URLRequest(url: url, timeoutInterval: remaining)
    request.httpMethod = "POST"
    request.httpBody = data
    request.setValue(key, forHTTPHeaderField: "x-api-key")
    request.setValue(anthropicVersion, forHTTPHeaderField: "anthropic-version")
    request.setValue("application/json", forHTTPHeaderField: "content-type")
    let done = DispatchSemaphore(value: 0)
    let box = Box<RouterCallResult>(.timeout)
    let collector = MetricsCollector()
    let task = routerSession.dataTask(with: request) { data, response, error in
        if let error = error as? URLError, error.code == .timedOut {
            box.value = .timeout
        } else if error != nil {
            box.value = .connection
        } else if let status = (response as? HTTPURLResponse)?.statusCode {
            box.value = status == 200 ? .reply(data ?? Data()) : .http(status)
        } else {
            box.value = .connection
        }
        done.signal()
    }
    task.delegate = collector
    task.resume()
    guard done.wait(timeout: .now() + remaining) == .success else {
        task.cancel()
        return (.timeout, nil)
    }
    if case .timeout = box.value { return (.timeout, netFields(collector.metrics)) }
    if collector.metrics == nil { _ = collector.collected.wait(timeout: .now() + routerMetricsWait) }
    return (box.value, netFields(collector.metrics))
}

/// A value a callback sets for the thread that waits on it.
final class Box<Value>: @unchecked Sendable {
    var value: Value
    init(_ value: Value) { self.value = value }
}

/// How a `copilot -p` run ended: its stdout after exit 0, another exit, or killed at the deadline.
enum CopilotRun {
    case output(String)
    case exit(Int32)
    case timeout
}

/// `copilot` with the argument list (no shell), stdin from /dev/null, in a fresh empty folder made
/// for the call under the temporary directory and removed after, killed at `deadline`.
func runCopilot(_ path: String, _ arguments: [String], environment: [String: String], deadline: Date) -> CopilotRun {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("va-router-\(UUID().uuidString)")
    guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)) != nil else {
        return .exit(127)
    }
    defer { try? FileManager.default.removeItem(at: folder) }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = arguments
    process.environment = environment
    process.currentDirectoryURL = folder
    process.standardInput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    let pipe = Pipe()
    process.standardOutput = pipe
    let exited = DispatchSemaphore(value: 0), read = DispatchSemaphore(value: 0)
    process.terminationHandler = { _ in exited.signal() }   // set before run(), so it can't be missed
    do { try process.run() } catch { return .exit(127) }
    let output = Box(Data())
    DispatchQueue.global().async {
        output.value = pipe.fileHandleForReading.readDataToEndOfFile()
        read.signal()
    }
    guard exited.wait(timeout: .now() + max(0, deadline.timeIntervalSinceNow)) == .success else {
        kill(process.processIdentifier, SIGKILL)
        return .timeout
    }
    guard process.terminationStatus == 0 else { return .exit(process.terminationStatus) }
    _ = read.wait(timeout: .now() + 1)   // stdout is complete once the last writer closes it
    return .output(String(decoding: output.value, as: UTF8.self))
}

/// What a routed take is checked against: the request sent, the layout and titles it was built
/// from (go_to_tab resolves on the same layout, settled 11), and how long reading them took.
struct RouterSnapshot {
    let request: RouterRequest
    let layout: Layout
    let titles: [String: String]
    let ms: Int
}

/// The live layout, every tab's title and the repos, read once for the take (read-only). A Mac chat
/// tab's title is its marker's (title(ofTab:)), so the router can go to it by that name ("switch to chat
/// voice actions"; a "go to …" take reaches here only when Start's "open <repo>" doesn't take it first).
func readRouterSnapshot() -> RouterSnapshot {
    let started = Date()
    let layout = currentLayout()
    let chats = liveChatSessions()
    var titles: [String: String] = [:]
    for worktree in layout.worktrees {
        for tab in worktree.tabs {
            if let name = title(ofTab: tab, session: layout.session(ofTab: tab), chats: chats) { titles[tab] = name }
        }
    }
    let list = sh(repoListArguments, capture: true)
    let repos = list.status == 0 ? parseWorktreeList(list.output) : []
    return RouterSnapshot(request: routerRequest(layout, titles: titles, repos: repos, agent: agent), layout: layout,
                          titles: titles, ms: milliseconds(since: started))
}

/// The router's answer, or why there is none, with the `router` log object's call fields.
struct RouterAnswer {
    let choice: RouterChoice?
    /// `timeout`, `http <code>`, `connection`, `exit <code>` or `unreadable`; nil with a choice.
    let failure: String?
}

/// Claude mode's call: the fast POST, then once at standard speed on an error (settled 8), within
/// one deadline. `reply`, a file standing in for every response (`--reply`), sends nothing: an
/// Anthropic error body stands for its status (anthropicErrorStatus).
func askAnthropic(_ snapshot: RouterSnapshot, words: String, model: String, key: String, deadline: Date,
                  reply: Data?, dry: Bool, _ router: inout [String: Any]) -> RouterAnswer {
    func call(_ speed: RouterSpeed) -> (result: RouterCallResult, net: [String: Any]?) {
        let body = anthropicRouterBody(snapshot.request, words: words, model: model, agent: agent, speed: speed)
        if dry {
            let size = (try? JSONSerialization.data(withJSONObject: body).count) ?? 0
            print("call: POST \(anthropicMessagesURL) \(model), \(speed == .fast ? "speed fast" : "standard speed"), "
                  + "\(size) bytes\(reply == nil ? "" : " (not sent: --reply)")")
        }
        guard let reply else { return postAnthropic(body, key: key, deadline: deadline) }
        return (anthropicErrorStatus(reply).map(RouterCallResult.http) ?? .reply(reply), nil)
    }
    var (result, net) = call(routerSpeed)
    if routerRetries(result, speed: routerSpeed) {
        router["retry"] = true
        router["first"] = result.logValue
        if let net { router["first_net"] = net }
        if dry { print("retry: standard speed (first: \(result.logValue))") }
        (result, net) = call(.standard)
    }
    if let net { router["net"] = net }
    guard case .reply(let body) = result else { return RouterAnswer(choice: nil, failure: result.logValue) }
    let parsed = parseAnthropicReply(body)
    if let speed = parsed.usage.speed { router["speed"] = speed }
    if let input = parsed.usage.input { router["input_tokens"] = input }
    if let output = parsed.usage.output { router["output_tokens"] = output }
    return RouterAnswer(choice: parsed.choice, failure: parsed.choice == nil ? "unreadable" : nil)
}

/// Copilot mode's call (Curtis's decision 11): one `copilot -p`, no retry. `--dry` prints the
/// command with the prompt's length in place of the prompt; `reply` stands in for its stdout, and
/// with either nothing starts.
func askCopilot(_ snapshot: RouterSnapshot, words: String, model: String, path: String, deadline: Date,
                reply: Data?, dry: Bool) -> RouterAnswer {
    let prompt = copilotRouterPrompt(snapshot.request, words: words)
    let arguments = copilotRouterArguments(prompt: prompt, model: model)
    if dry {
        let shown = arguments.map { $0 == prompt ? "<prompt: \(prompt.count) characters>" : $0 }
        print("call: \(path) \(shown.joined(separator: " "))")
        print("  in a fresh folder under \(FileManager.default.temporaryDirectory.path), stdin /dev/null, "
              + "VA_SUMMARY=1, without ZMX_SESSION, SUPACODE_*, CLAUDE_JOB_DIR and COPILOT_ALLOW_ALL"
              + (reply == nil ? "" : " (not started: --reply)"))
    }
    let run: CopilotRun
    if let reply {
        run = .output(String(decoding: reply, as: UTF8.self))
    } else if dry {
        print("not started: --dry")
        return RouterAnswer(choice: nil, failure: "dry")
    } else {
        run = runCopilot(path, arguments, environment: copilotRouterEnvironment(env), deadline: deadline)
    }
    switch run {
    case .timeout: return RouterAnswer(choice: nil, failure: "timeout")
    case .exit(let code): return RouterAnswer(choice: nil, failure: "exit \(code)")
    case .output(let text):
        let choice = parseCopilotReply(text)
        return RouterAnswer(choice: choice, failure: choice == nil ? "unreadable" : nil)
    }
}

/// A Start take none of the exact phrases took (or `--route`'s words): the list-tabs phrases and the
/// exact tab-name match, instant, then the router, whose outcome the listener runs. With `dry`, every
/// outcome prints what it would do and the line it would say, and nothing is focused, typed, said or
/// stopped. `replyFile` stands in for the model's reply. Fills `entry`, with the `router` object
/// (settled 10) when the router ran; the caller logs it.
func route(_ text: String, dry: Bool = false, replyFile: String? = nil, _ entry: inout [String: Any]) {
    func speak(_ speech: String) {
        entry["said"] = speech
        if dry { print("say: \(speech)") } else { say(speech) }
    }
    let snapshot = readRouterSnapshot()
    if dry {
        print("tabs (\(snapshot.ms) ms):")
        for tab in snapshot.request.tabs {
            print("  \(tab.id) \(tab.name), in \(tab.place)\(tab.inFront ? " (in front)" : "")   [\(tab.tab)]")
        }
        print("repos:")
        for repo in snapshot.request.repos { print("  \(repo.id) \(repo.name)") }
    }
    if isListTabsCommand(text) {
        entry["command"] = "list tabs"
        if dry { print("exact: list tabs") }
        return runRouted(.list(.all), text, snapshot, dry: dry, &entry)
    }
    if let words = goToWords(text), let outcome = exactTabOutcome(exactTabMatch(words, tabs: snapshot.request.tabs)) {
        entry["command"] = "go to tab"
        if dry { print("exact: tab name") }
        return runRouted(outcome, text, snapshot, dry: dry, &entry)
    }
    var router: [String: Any] = ["layout_ms": snapshot.ms, "tabs": snapshot.request.tabs.count,
                                 "repos": snapshot.request.repos.count]
    defer { entry["router"] = router; if dry { printRouterLog(router) } }
    guard let settings = routerSettings else {
        router["result"] = "off"
        if dry { print("router: off (VA_ROUTER_MODEL is empty)") }
        return speak(notACommandSpeech(text))
    }
    router["provider"] = settings.provider.rawValue
    router["model"] = settings.model
    var reply: Data?
    if let replyFile {
        guard let data = FileManager.default.contents(atPath: replyFile) else {
            FileHandle.standardError.write(Data("va-listen: can't read \(replyFile)\n".utf8))
            exit(1)
        }
        reply = data
        if dry { print("reply: \(replyFile)") }
    }
    let started = Date()
    let deadline = started.addingTimeInterval(routerWait)
    let answer: RouterAnswer
    switch settings.provider {
    case .anthropic:
        guard let key = anthropicKey() else {
            router["result"] = "no key"
            return speak(notACommandSpeech(text))
        }
        answer = askAnthropic(snapshot, words: text, model: settings.model, key: key, deadline: deadline, reply: reply,
                              dry: dry, &router)
    case .copilot:
        guard let path = onPath("copilot") else {
            router["result"] = "no copilot"
            return speak(notACommandSpeech(text))
        }
        answer = askCopilot(snapshot, words: text, model: settings.model, path: path, deadline: deadline, reply: reply, dry: dry)
    }
    router["ms"] = milliseconds(since: started)
    if answer.failure == "dry" { return }   // Copilot mode with --dry and no --reply: nothing started
    guard let choice = answer.choice else {
        router["result"] = answer.failure ?? "unreadable"
        return speak(routeFailedSpeech(text))
    }
    router["action"] = choice.action
    let outcome = routeOutcome(choice, request: snapshot.request)
    router.merge(routeLogFields(outcome)) { _, new in new }
    if dry { print("outcome: \(outcome)") }
    runRouted(outcome, text, snapshot, dry: dry, &entry)
}

/// The router object as a log line would hold it, for `--route --dry`.
func printRouterLog(_ router: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject: ["router": router], options: [.sortedKeys]) else { return }
    print("log: \(String(decoding: data, as: UTF8.self))")
}

/// Each zmx session's agent status (`busy`, `waiting`, …), from the live sessions, for the two lists.
func sessionStatuses() -> [String: String] { liveClaudeSessions().compactMapValues(\.status) }

/// The tabs waiting on Curtis (specs/start-router-actions.md, settled 8): what an L tap reads (the
/// waiting requests and summaries) and the dialogs, read now, after the answer (read-only).
func waitingTabs(_ snapshot: RouterSnapshot) -> [RouterTab] {
    waitingRouterTabs(snapshot.request.tabs, layout: snapshot.layout, waiting: waitingKeys(),
                      requests: requestKeys(waitingRequests()), statuses: sessionStatuses())
}

/// The busy tabs with the activity pass's background counts (run/tab-activity.json), read now.
func workingTabs(_ snapshot: RouterSnapshot) -> [WorkingTab] {
    let counts = FileManager.default.contents(atPath: tabActivityPath).map(tabActivityCounts) ?? [:]
    return workingRouterTabs(snapshot.request.tabs, statuses: sessionStatuses(), background: counts)
}

/// The router's new tab (settled 5): a request waiting in the tab in front is said instead and nothing
/// opens (remindInstead, checked first, so a new tab in another repo never leaves the request behind),
/// then Y's path from its rename on: va-new (with `--in <worktree>` for a named repo), the wait for the
/// session, `/rename <name>` and "Opened a new <name> tab." With `dry`, prints the reminder
/// (requestReminder), the va-new command and the rename, and opens, types and says nothing.
func openRoutedTab(name: String, repo: RouterRepo?, dry: Bool, _ entry: inout [String: Any]) {
    entry["command"] = "new tab"
    let command = "/rename \(name)"
    let front = aTarget(focusedTab: focusedTab())
    if dry {
        if let front, let reminder = requestReminder(requests(in: front, waitingRequests())) {
            entry["said"] = reminder
            return print("say: \(reminder)")
        }
        print("run: \((["\(mac)/bin/va-new"] + newTabArguments(repo)).joined(separator: " "))")
        print("type: \(command) into the new tab's session once it is up (up to \(Int(claudeStartTimeout)) s)")
        entry["said"] = newTabOpenedSpeech(name)
        return print("say: \(newTabOpenedSpeech(name))")
    }
    if let front, remindInstead(front, &entry) { return }
    guard let tab = openNewTab(arguments: newTabArguments(repo), &entry) else {
        entry["said"] = newSessionFailedSpeech
        return say(newSessionFailedSpeech)
    }
    nameNewTab(tab, command: command, said: newTabOpenedSpeech(name), &entry)
}

/// An outcome, run: the list (every tab, or those waiting or working), a tab (as L's landing, on the
/// layout the request was built from), a tie, a repo (as "open <repo>"), a new tab, the chat or a talk
/// tab (as their exact phrases), a command (as the exact one, through runCommand), or "Not a command".
func runRouted(_ outcome: RouteOutcome, _ text: String, _ snapshot: RouterSnapshot, dry: Bool, _ entry: inout [String: Any]) {
    func speak(_ speech: String) {
        entry["said"] = speech
        if dry { print("say: \(speech)") } else { say(speech) }
    }
    switch outcome {
    case .list(.all):
        speak(listTabsSpeech(snapshot.request.tabs))
    case .list(.waiting):
        speak(waitingTabsSpeech(waitingTabs(snapshot), among: snapshot.request.tabs))
    case .list(.working):
        speak(workingTabsSpeech(workingTabs(snapshot), among: snapshot.request.tabs))
    case .newTab(let name, let repo):
        openRoutedTab(name: name, repo: repo, dry: dry, &entry)
    case .openChat:
        openChat(dry: dry, &entry)
    case .openTalk:
        openTalk(dry: dry, &entry)
    case .inFront(let tab):
        speak(alreadyOnSpeech(tab))
    case .tie(let tabs):
        speak(tieSpeech(tabs))
    case .go(let tab):
        // goToPressed's body, on the snapshot's layout (settled 11), with the take's own log entry.
        switch goTo(snapshot.layout, tab: tab.tab) {
        case .inFront:
            speak(alreadyOnSpeech(tab))
        case .unknown:
            speak(notACommandSpeech(text))
        case .go(let target):
            guard let worktree = snapshot.layout.worktrees.first(where: { $0.id == target.worktree }) else {
                return speak(notACommandSpeech(text))
            }
            let name = navigationSpeech(worktree: worktree, target: target, title: snapshot.titles[target.tab])
            arrive(at: target, name: name, session: snapshot.layout.session(ofTab: target.tab), focus: focusCommands(target),
                   label: "go", dry: dry, &entry)
        }
    case .open(let repo):
        entry["command"] = "open"
        speak(focusRepo(repo.worktree, dry: dry, &entry))
    case .command(let command):
        runCommand(command, dry: dry, &entry)
    case .none, .invalid:
        speak(notACommandSpeech(text))
    }
}
