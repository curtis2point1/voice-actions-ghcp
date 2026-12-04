import Foundation
import VoiceCore

// Reads what Supacode, zmx, ps and ~/.claude report, for the D-pad, L and A. VoiceCore decides
// from it (Navigation.swift, RecentTabs.swift). Only read-only commands, except the D-pad's and L's
// focus.

let home = FileManager.default.homeDirectoryForCurrentUser.path

func lines(_ arguments: [String]) -> [String] {
    sh(arguments, capture: true).output.split(whereSeparator: \.isNewline)
        .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
}

/// The agent in the tabs (VA_AGENT, exported by bin/va-listen).
let agent = Agent(environment: env["VA_AGENT"])

/// The session files in a folder (~/.claude/sessions, or the Copilot hooks' run/copilot-sessions).
func sessionFiles(in dir: String) -> [(pid: Int, session: ClaudeSession)] {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
    return names.filter { $0.hasSuffix(".json") }
        .compactMap { FileManager.default.contents(atPath: "\(dir)/\($0)") }
        .compactMap(parseSessionFile)
}

/// Copilot's session folders that a process holds: (pid, session id) for each inuse.<pid>.lock.
func copilotLocks() -> [(pid: Int, sessionId: String)] {
    let dir = "\(home)/.copilot/session-state"
    let ids = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
    return ids.flatMap { id in
        ((try? FileManager.default.contentsOfDirectory(atPath: "\(dir)/\(id)")) ?? [])
            .compactMap(copilotLockPid).map { (pid: $0, sessionId: id) }
    }
}

/// The live agent sessions, by zmx session name: Claude Code's from ~/.claude/sessions; Copilot's
/// from its lock files and the hooks' status files (copilotSessionFiles).
func liveClaudeSessions() -> [String: ClaudeSession] {
    let files = agent == .copilot
        ? copilotSessionFiles(locks: copilotLocks(), statuses: sessionFiles(in: "\(run)/copilot-sessions"))
        : sessionFiles(in: "\(home)/.claude/sessions")
    return liveClaudeSessions(parents: parseParents(sh(["ps", "-axo", "pid=,ppid="], capture: true).output), files: files)
}

/// The same from `ps`'s parents and the session files already read, for the activity pass.
func liveClaudeSessions(parents: [Int: Int], files: [(pid: Int, session: ClaudeSession)]) -> [String: ClaudeSession] {
    claudeSessions(zmx: parseZmxList(sh(["zmx", "list"], capture: true).output), parents: parents, files: files)
}

/// The live Mac chat tabs, by zmx session, from bin/va-chat's run/chat/<pid>.json markers.
func liveChatSessions() -> [String: ChatSession] {
    let dir = "\(run)/chat"
    let names = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
    let files = chatSessionFiles(names.filter { $0.hasSuffix(".json") }
        .compactMap { FileManager.default.contents(atPath: "\(dir)/\($0)") })
    guard !files.isEmpty else { return [:] }
    return chatSessions(zmx: parseZmxList(sh(["zmx", "list"], capture: true).output),
                        parents: parseParents(sh(["ps", "-axo", "pid=,ppid="], capture: true).output), files: files)
}

func focusedTab() -> String? { lines(["supacode", "tab", "list", "--focused"]).first }

func currentLayout() -> Layout {
    let worktrees = lines(["supacode", "worktree", "list", "--not-archived"]).map { id in
        Worktree(id: id, tabs: lines(["supacode", "tab", "list", "-w", id]),
                 focusedTab: lines(["supacode", "tab", "list", "-w", id, "--focused"]).first)
    }
    return Layout(worktrees: worktrees,
                  focusedWorktree: lines(["supacode", "worktree", "list", "--focused"]).first,
                  claude: liveClaudeSessions())
}

/// The title of a tab's Claude session, from the custom-title (/rename) or ai-title lines of its
/// transcript; a Copilot session's, from its workspace.yaml.
func title(of session: ClaudeSession?) -> String? {
    guard let session else { return nil }
    if agent == .copilot {
        let yaml = "\(home)/.copilot/session-state/\(session.sessionId)/workspace.yaml"
        return (try? String(contentsOfFile: yaml, encoding: .utf8)).flatMap(copilotTitle)
    }
    let output = sh(["grep", "-F", "-e", "-title\"", transcriptPath(home: home, session: session)], capture: true).output
    return sessionTitle(output.split(whereSeparator: \.isNewline))
}

/// The title every name and route gives a tab: its agent session's (title(of:)), else, for a tab with no
/// agent session, its live Mac chat's marker title (specs/chat-enhancements.md, D8; VoiceCore's tabTitle).
/// `chats` is liveChatSessions(), read here when nil and only for a tab with no agent session; a caller
/// naming many tabs reads it once and passes it.
func title(ofTab tab: String, session: ClaudeSession?, chats: [String: ChatSession]? = nil) -> String? {
    let chat = session == nil ? (chats ?? liveChatSessions())[zmxSession(tab: tab)]?.title : nil
    return tabTitle(agent: title(of: session), chat: chat)
}

/// What a Claude Code tab is doing, for the tail after its name (VoiceCore's activityTail) and A's
/// state line: its background total, and how long the count took, for the log.
struct TabActivity {
    let tail: String?
    let background: Int
    let ms: Int
}

/// A tab's activity (nil with no session). Claude Code: the transcript's lines that hold the markers
/// (VoiceCore's markedLines), its backgroundTasks, and only when the transcript names a worker, the
/// session files and `ps` for the workers at work (busyWorkers). Copilot: "Working." from the hooks'
/// status file (specs/archive/copilot-voice-parity.md, step 2), and the background subagents still
/// running in its events.jsonl (copilotBackgroundTasks; specs/archive/mac-tab-sidebar.md, step 9).
func tabActivity(of session: ClaudeSession?) -> TabActivity? {
    guard let session else { return nil }
    let started = Date()
    if agent == .copilot {
        let log = FileManager.default.contents(atPath: copilotTranscriptPath(home: home, session: session)) ?? Data()
        let total = copilotBackgroundTasks(markedLines(log, markers: copilotActivityMarkers)).running.count
        return TabActivity(tail: activityTail(status: session.status, background: total), background: total,
                           ms: milliseconds(since: started))
    }
    let transcript = FileManager.default.contents(atPath: transcriptPath(home: home, session: session)) ?? Data()
    let tasks = backgroundTasks(markedLines(transcript), startedAt: session.startedAt)
    var total = tasks.running.count
    if !tasks.workers.isEmpty {
        total += busyWorkers(sessionFiles(in: "\(home)/.claude/sessions"),
                             parents: parseParents(sh(["ps", "-axo", "pid=,ppid="], capture: true).output), names: tasks.workers)
    }
    return TabActivity(tail: activityTail(status: session.status, background: total), background: total,
                       ms: milliseconds(since: started))
}

/// Each tab's background total for the visual window's sidebar (specs/archive/mac-tab-sidebar.md, step 4):
/// every `activityPollInterval`, on its own queue (never `navigation`, so no D-pad press waits for
/// it), one pass reads `ps` and the session files once, the live sessions, and each tab's transcript
/// only when it changed (BackgroundCache), and writes run/tab-activity.json atomically
/// (tabActivityJSON), the same sum as tabActivity's (backgroundTotal), so the sidebar shows the number
/// landing says. With Copilot (step 9), its live sessions and each one's events.jsonl, the same way.
/// A pass slower than `activityPassSlowMS` is logged, with the transcripts it read.
let activityQueue = DispatchQueue(label: "va-listen.activity")
let activityPollInterval = 2.0
let activityPassSlowMS = 200
let backgroundCache = BackgroundCache()
var activityPoll: DispatchSourceTimer?
var tabActivityPath: String { "\(run)/tab-activity.json" }

func startActivityPoll() {
    let timer = DispatchSource.makeTimerSource(queue: activityQueue)
    timer.schedule(deadline: .now(), repeating: activityPollInterval)
    timer.setEventHandler(handler: activityPass)
    timer.resume()
    activityPoll = timer
}

func activityPass() {
    let started = Date()
    var counts: [String: Int] = [:]
    var read = 0
    let parents = parseParents(sh(["ps", "-axo", "pid=,ppid="], capture: true).output)
    // Claude Code's session files, or Copilot's from its lock files and the hooks' status files.
    let files = agent == .copilot
        ? copilotSessionFiles(locks: copilotLocks(), statuses: sessionFiles(in: "\(run)/copilot-sessions"))
        : sessionFiles(in: "\(home)/.claude/sessions")
    let sessions = liveClaudeSessions(parents: parents, files: files)
    var paths = Set<String>()
    for (tab, session) in sessions {
        let path = agent == .copilot ? copilotTranscriptPath(home: home, session: session)
                                     : transcriptPath(home: home, session: session)
        paths.insert(path)
        let attributes = try? FileManager.default.attributesOfItem(atPath: path)
        let key = TranscriptKey(path: path, size: (attributes?[.size] as? NSNumber)?.intValue ?? -1,
                                modified: (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0,
                                startedAt: session.startedAt)
        let (tasks, fresh) = backgroundCache.tasks(key, agent: agent) { FileManager.default.contents(atPath: path) }
        if fresh { read += 1 }
        counts[tab] = backgroundTotal(tasks, files: files, parents: parents)
    }
    backgroundCache.keepOnly(paths)
    try? tabActivityJSON(at: Date().timeIntervalSince1970, counts: counts)
        .write(to: URL(fileURLWithPath: tabActivityPath), options: .atomic)
    let ms = milliseconds(since: started)
    if ms > activityPassSlowMS { log(["event": "tab activity", "pass_ms": ms, "read": read, "tabs": counts.count]) }
}

/// A line's `background` (the total) and `activity_ms` (how long the count took), with an activity.
func logActivity(_ entry: inout [String: Any], _ activity: TabActivity?) {
    guard let activity else { return }
    entry["background"] = activity.background
    entry["activity_ms"] = activity.ms
}

/// The same for a `--dry` run's printed line: "; background 2, activity_ms 31", or nothing.
func activityNote(_ activity: TabActivity?) -> String {
    activity.map { "; background \($0.background), activity_ms \($0.ms)" } ?? ""
}

/// The D-pad's landing speech, waiting out `landingQuietPeriod`, and A's status sentence while
/// va-status writes it (`statusSentence`, its own queue). stopSpeech cancels both, from main,
/// `work`, `navigation` and the X tap's queue, so a lock guards it. A landing starts its speech
/// under the lock: a cancel either comes first and stops it, or comes after, and its pkill catches it.
final class LandingSpeech: @unchecked Sendable {
    private let lock = NSLock()
    private var generation = 0
    private let queue: DispatchQueue
    private let pending = DispatchGroup()

    init(label: String = "va-listen.landing") { queue = DispatchQueue(label: label) }

    /// After `delay`, unless cancelled: `prepare` (off the lock: the title and waiting summaries)
    /// returns what starts the speech. `dropped` runs instead when a cancel came first.
    func schedule(after delay: Double, dropped: (() -> Void)? = nil, _ prepare: @escaping () -> () -> Void) {
        lock.lock()
        generation += 1
        let mine = generation
        lock.unlock()
        pending.enter()
        queue.asyncAfter(deadline: .now() + delay) { [self] in
            defer { pending.leave() }
            guard current(mine) else { dropped?(); return }
            let start = prepare()
            lock.lock()
            defer { lock.unlock() }
            if generation == mine { start() } else { dropped?() }
        }
    }

    func cancel() {
        lock.lock()
        generation += 1
        lock.unlock()
    }

    /// Waits until every scheduled landing has spoken or been cancelled, for `--nav`'s one press
    /// (and `--status`'s).
    func wait() { pending.wait() }

    private func current(_ mine: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return generation == mine
    }
}

let landing = LandingSpeech()
/// A's status sentence (main.swift's statusTapped): va-status's call takes seconds, so it runs on its
/// own queue, never `work` (a take's delivery and Y's new tab wait on that), and a press that stops
/// speech in the meantime drops it, as it does a landing's name, so it never plays into a take or
/// over the next tab.
let statusSentence = LandingSpeech(label: "va-listen.status")

/// The last D-pad press's layout, for the next press. Read and written only on `navigation`.
var navCache: NavCache?

/// The tabs seen in front, most recent first, and left and right's walk through them (VoiceCore's
/// TabHistory). Read and written only on `navigation`, or by `--nav`'s one press.
var tabHistory = TabHistory()
var recentTabsPath: String { "\(run)/recent-tabs.json" }
/// The once-a-second look at the tab in front (startTabPoll), kept for the listener's life.
var tabPoll: DispatchSourceTimer?

/// Reads run/recent-tabs.json as saved: at the listener's start, and for `--nav`.
func loadRecentTabs() {
    tabHistory = TabHistory(recent: parseRecentTabs(FileManager.default.contents(atPath: recentTabsPath)))
}

func saveRecentTabs() {
    try? recentTabsJSON(tabHistory.recent).write(to: URL(fileURLWithPath: recentTabsPath), options: .atomic)
}

/// The listener's look at the tab in front, every recentTabsPollInterval on `queue` (`navigation`,
/// with the D-pad), after reading run/recent-tabs.json there. The tab moves to the front of the list
/// (TabHistory.observe), and the file is written when the order changes. A tick where the command
/// fails or prints nothing (Supacode not running) is skipped. A tab reached by a click or the
/// keyboard that stays in front plays its waiting summary (ArrivalWatch, `arrived`).
func startTabPoll(on queue: DispatchQueue) {
    queue.async { loadRecentTabs() }
    let timer = DispatchSource.makeTimerSource(queue: queue)
    timer.schedule(deadline: .now() + recentTabsPollInterval, repeating: recentTabsPollInterval)
    timer.setEventHandler {
        // Desk chat mode whose chat has exited (specs/desk-chat-mode.md, decision 2): back to Mac
        // mode within a second, on chatControl, in order with the chat-mode presses.
        if desk.isChat, !chatMarkerAlive() { chatControl.async { chatExited() } }
        let listed = sh(["supacode", "tab", "list", "--focused"], capture: true)
        guard listed.status == 0,
              let tab = listed.output.split(whereSeparator: \.isNewline)
                  .map({ $0.trimmingCharacters(in: .whitespaces) }).first(where: { !$0.isEmpty }) else { return }
        let now = Date().timeIntervalSince1970
        // A D-pad walk still on this tab, or the listener's last move of the focus, brought it here.
        let moved = (tabHistory.walk?.continues(focusedTab: tab) ?? false)
            || (listenerMoves.last?.brought(tab, now: now) ?? false)
        let before = tabHistory.recent
        tabHistory.observe(focusedTab: tab)
        if tabHistory.recent != before { saveRecentTabs() }
        if let session = arrivals.observe(tab: tab, now: now, listenerMoved: moved) { arrived(at: session) }
    }
    timer.resume()
    tabPoll = timer
}

/// The listener's own moves of the focus (the D-pad, L, a close, Y's new tab, Start's "open <repo>"),
/// noted after their focus commands, from whichever queue they run on, so the tab poll leaves the tab
/// they bring to the front to their own speech (ListenerMove).
final class ListenerMoves: @unchecked Sendable {
    private let lock = NSLock()
    private var move: ListenerMove?

    func note(tab: String?) {
        lock.lock(); defer { lock.unlock() }
        move = ListenerMove(at: Date().timeIntervalSince1970, tab: tab)
    }

    var last: ListenerMove? {
        lock.lock(); defer { lock.unlock() }
        return move
    }
}

let listenerMoves = ListenerMoves()

/// Arrivals by a click or the keyboard (VoiceCore's ArrivalWatch). Read and written only on `navigation`.
var arrivals = ArrivalWatch()

/// A tab reached by a click or the keyboard has stayed in front (AO-13): in a voice tab with a waiting
/// summary, and no take, other speech, the speech queue's lock held or a press's hold, play its newest
/// one as a landing plays its summaries, by va-speak with its waiting files, which go once it has
/// played to the end, without the tab's name, which the click has shown; or with a request waiting
/// there, say the request instead, as landing does (arrivalAction). Logs one `"event":"arrived"` line,
/// only for a tab with a summary waiting.
func arrived(at session: String) {
    let dir = "\(run)/waiting/\(session)"
    let names = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
    guard !waitingFiles(names).isEmpty else { return }   // the common case: no lookups, no log
    let files = FileManager.default
    let voiceTab = files.fileExists(atPath: "\(run)/voice/\(session)")
        || (files.fileExists(atPath: "\(run)/voice-on") && session.hasPrefix("supa-"))
    let now = Date().timeIntervalSince1970
    let recording = files.contents(atPath: takeMarkerPath).flatMap(RecordingMarker.parse)?.pid == getpid()
    let held = files.contents(atPath: queueHoldPath).flatMap(QueueHold.parse)
        .map { $0.pid == getpid() && now < $0.until } ?? false
    // In chat mode an arrival plays nothing (specs/desk-chat-mode.md, decision 9), so it holds nothing;
    // with the phone's Mac mode on the desk's speech is the phone's, as the hooks read it (decision 4).
    let chatMode = agentSpeechWaits(mode: desk.mode, remoteActive: remoteActive())
    // Our own hold, read first, then written before the looks below, so the queue starts nothing
    // between them and this arrival's speech.
    if voiceTab && !recording && !held && !chatMode { writeQueueHold(seconds: queueHoldSeconds) }
    let speaking = held || files.fileExists(atPath: pausedFile) || queueLockHeld()
        || sh(["pgrep", "-f", speechProcessPattern], capture: true).status == 0
    let request = !requests(in: session, waitingRequests()).isEmpty
    let action = arrivalAction(session: session, waiting: names, voiceTab: voiceTab, request: request,
                               recording: recording, speaking: speaking, played: arrivals.played, chatMode: chatMode)
    var entry: [String: Any] = ["event": "arrived", "session": session]
    defer { log(entry) }
    switch action {
    case .nothing(let why):
        entry["skipped"] = why
    case .request:
        writeQueueHold(seconds: queueHoldSeconds)
        _ = remindInstead(session, &entry)
    case .play(let newest):
        let paths = waitingFiles(names).map { "\(dir)/\($0)" }
        let text = arrivalSummaries([(try? String(contentsOfFile: "\(dir)/\(newest)", encoding: .utf8)) ?? ""])
            .joined(separator: " ")
        guard !text.isEmpty else { entry["skipped"] = "empty"; return }
        // Not while the speaker guard holds it: va-speak plays nothing then, so a later arrival may.
        if !speakerGuardExists() { arrivals.markPlayed(arrivalKey(session: session, file: newest)) }
        writeQueueHold(seconds: queueHoldSeconds)   // so the queue starts nothing before it launches
        sh(speakArguments(mac: mac, text: text, kind: "summary", session: session, waiting: paths), wait: false)
        entry["waiting"] = paths.count
        entry["played"] = newest
    }
}

/// Whether the speech queue's lock (run/queue.lock, va-queue.sh's `zsystem flock`, an fcntl lock) is
/// held: an item is playing, a tone or a va-play sound among them, which speechProcessPattern doesn't
/// match. F_GETLK only asks, so the queue is never kept waiting by this look.
func queueLockHeld() -> Bool {
    let fd = open("\(run)/queue.lock", O_RDONLY)
    guard fd >= 0 else { return false }
    defer { close(fd) }
    var lock = flock()
    lock.l_type = Int16(F_WRLCK)
    lock.l_whence = Int16(SEEK_SET)
    guard fcntl(fd, F_GETLK, &lock) == 0 else { return false }
    return lock.l_type != Int16(F_UNLCK)
}

/// The layout a D-pad press navigates from, and when it was read from Supacode: the last press's,
/// when its tab is still Supacode's tab in front (`focusedTab`) and it is fresh, or a new one.
func navLayout(_ entry: inout [String: Any], focusedTab: String?) -> (layout: Layout, read: Double) {
    let now = Date().timeIntervalSince1970
    if let cache = navCache, cache.reusable(focusedTab: focusedTab, now: now) {
        entry["layout"] = "reused"
        return (cache.layout, cache.read)
    }
    entry["layout"] = "read"
    return (currentLayout(), now)
}

/// An up or down press: the visual summary window's next page, POSTed to the server whose port is in
/// run/visual/server.port (specs/archive/mac-status-panel.md). It ticks and logs the page the server answers
/// with, or says "No window." with no port file or a failed call. It stops no speech, writes no
/// run/hold, and leaves a left or right press's pending name alone. `dry` posts nothing and prints
/// what it would do.
func pagePressed(_ direction: Direction, dry: Bool = false) {
    guard let step = pageStep(direction) else { return }
    let started = Date()
    let url = visualServerURL("/page")
    if dry { return print(url.map { "page \(step): POST \($0)" } ?? "page \(step): no window") }
    var entry: [String: Any] = ["dpad": direction.rawValue]
    defer { log(entry) }
    if let url = url {
        let result = sh(["curl", "-s", "-m", "1", "--fail", "-X", "POST", "--data", step, url], capture: true)
        let page = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        if result.status == 0 {
            tick()
            entry["page"] = page
            entry["ms"] = Int(Date().timeIntervalSince(started) * 1000)
            return
        }
    }
    say(pageMissingSpeech)
    entry["page"] = "no window"
}

/// The visual server's URL for `path`, from the port in run/visual/server.port, or nil with no file.
func visualServerURL(_ path: String) -> String? {
    (try? String(contentsOfFile: "\(run)/visual/server.port", encoding: .utf8))
        .flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        .map { "http://127.0.0.1:\($0)\(path)" }
}

/// A left or right press, before it walks the tabs (AO-12): asks the visual server's POST /scroll
/// whether the window's reply page takes it. Returns true when it did: no sound at the desk when the
/// reply scrolls, since the window shows it, but in Mac mode a tick, sent to the phone, which may be
/// out of the window's sight (Curtis, 2026-11-17, 13:24 and 14:13); the nothing tone when it is
/// already at its top or end that way. False, so the press walks the tabs
/// as before, with no port file (no call made), on another page, with no window, or when the call
/// fails or takes over `scrollTimeout`. It cancels the last walk's pending name first, as the walk
/// does, so a slow answer can't let it start; like an up or down press, it stops no speech. `dry`
/// posts nothing, prints the call and returns false.
func scrollPressed(_ direction: Direction, dry: Bool = false) -> Bool {
    guard let press = scrollPress(direction) else { return false }
    if !dry { landing.cancel() }
    guard let url = visualServerURL("/scroll") else { return false }
    if dry {
        print("scroll \(press): POST \(url); on the reply page with a window open, a scroll instead of this walk")
        return false
    }
    let started = Date()
    let result = sh(["curl", "-s", "-m", scrollTimeout, "--fail", "-X", "POST", "--data", press, url], capture: true)
    let answer = replyScrollAnswer(status: result.status, output: result.output)
    guard answer != .walk else { return false }
    let said = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
    if answer == .atEdge { playTone(nothingSound(), cue: .nothing) } else if remoteActive() { tick() }
    log(["dpad": direction.rawValue, "scroll": said, "ms": milliseconds(since: started)])
    return true
}

/// A left or right press: focus the tab its walk through the recent tabs goes to (TabHistory.press),
/// with its worktree first when it is in another, stop the last speech, and after
/// `landingQuietPeriod` with no other press, speak its name. Up and down go to pagePressed and never
/// come here, nor does a left or right press the window's reply page took (scrollPressed). `dry` only prints the focus and speech, and leaves run/recent-tabs.json as it is.
func dpadPressed(_ direction: Direction, dry: Bool = false) {
    let started = Date()
    if !dry { landing.cancel() }   // the last press's name, before this press's lookups
    var entry: [String: Any] = ["dpad": direction.rawValue]
    defer { if !dry { log(entry) } }
    let before = tabHistory.recent
    defer { if !dry, tabHistory.recent != before { saveRecentTabs() } }
    let front = dry ? nil : focusedTab()
    let (layout, read) = dry ? (currentLayout(), 0.0) : navLayout(&entry, focusedTab: front)
    if dry || entry["layout"] as? String == "read" { tabHistory.prune(to: layout) }
    guard let target = tabHistory.press(direction, layout: layout, focusedTab: dry ? layout.frontTab : front),
          let walk = tabHistory.walk,
          let worktree = layout.worktrees.first(where: { $0.id == target.worktree }) else {
        navCache = nil
        tabHistory.dropWalk()
        entry["said"] = nowhereToGoSpeech
        if dry { print("\(direction.rawValue): nothing; say \"\(nowhereToGoSpeech)\"") } else { stopSpeech(); say(nowhereToGoSpeech) }
        return
    }
    let focus = focusCommands(target)
    let session = layout.session(ofTab: target.tab)
    func speech() -> Landing {
        landingSpeech(target, name: navigationSpeech(worktree: worktree, target: target,
                                                     title: title(ofTab: target.tab, session: session)), session: session)
    }
    entry["worktree"] = target.worktree
    entry["tab"] = target.tab
    let walked = walk.presses == 1 ? "started" : "continued"
    entry["walk"] = walked
    entry["position"] = walk.position   // 0 is the tab in front at the walk's start
    entry["walk_tabs"] = walk.order.count
    if dry {
        let said = speech()
        print("\(direction.rawValue): walk \(walked), position \(walk.position) of \(walk.order.count) (0 in front); "
              + "\(focus.map { $0.joined(separator: " ") }.joined(separator: "; ")); say \"\(said.speech)\"\(activityNote(said.activity))")
        return
    }
    var focused = true
    for command in focus {
        let status = sh(command).status
        if status != 0 { entry["focus_exit"] = Int(status); focused = false }
    }
    listenerMoves.note(tab: target.tab)
    navCache = focused ? NavCache(layout: layout.after(target), read: read) : nil
    if !focused { tabHistory.dropWalk() }
    // Stop the speech only now the new tab is in front, so the press that moves away is what cuts it
    // off. This also cancels a pause (run/paused.json); its summary still waits for its tab.
    stopSpeech()
    entry["nav_ms"] = milliseconds(since: started)
    landing.schedule(after: landingQuietPeriod) {
        let said = speech()
        return {
            speakLanding(target, said)
            var landed: [String: Any] = ["event": "landed", "worktree": target.worktree, "tab": target.tab, "said": said.speech]
            if !said.files.isEmpty { landed["waiting"] = said.files.count }
            if let request = said.request { landed["request"] = request.nonce }
            logActivity(&landed, said.activity)
            log(landed)
        }
    }
}

/// What landing on a tab says, and what it plays: the speech, the waiting summaries' files, and the
/// waiting request it names (marked spoken once said, so B and X answer it).
struct Landing {
    let speech: String
    let files: [String]
    let request: PermissionRequest?
    /// With summaries waiting, the speech in two parts: the name and the request, then the summaries.
    let intro: String
    let summaries: String
    /// The tab's session's activity, said after its name (Claude Code only), for the log.
    let activity: TabActivity?
}

/// What landing on a tab says: its name, with what its Claude session is doing when it is working or
/// has work in the background (`claude`'s tabActivity: "Coordinator. Working, 2 in background."), then
/// its oldest waiting permission request (with how many more wait), then any summaries it saved while
/// in the background (hooks/stop.sh).
func landingSpeech(_ target: NavTarget, name: String, session claude: ClaudeSession?) -> Landing {
    let session = zmxSession(tab: target.tab)
    let dir = "\(run)/waiting/\(session)"
    let files = waitingFiles((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).map { "\(dir)/\($0)" }
    let waiting = requests(in: session, waitingRequests())
    let reminder = requestReminder(waiting)
    let texts = files.compactMap { try? String(contentsOfFile: $0, encoding: .utf8) }
    let activity = tabActivity(of: claude)
    let name = withActivity(name, tail: activity?.tail)
    return Landing(speech: arrivalSpeech(name: name, request: reminder, waiting: texts), files: files, request: waiting.first,
                   intro: arrivalSpeech(name: name, request: reminder, waiting: []),
                   summaries: arrivalSummaries(texts).joined(separator: " "), activity: activity)
}

/// Speaks a landing without waiting: the name alone (with any request), or with summaries. The
/// summaries alone are saved as this tab's last summary, so a B tap replays them without the name
/// (Curtis, 2026-11-13: the name is said only when the tab changes); the name and the request are
/// va-speak's intro. va-speak deletes the waiting files once they have played to the end; cut off by
/// the next press, they stay for the next visit. A request it names is marked spoken by va-speak as
/// it plays it, or in Mac mode once the phone starts saying it (markSpokenWhenSaid).
func speakLanding(_ target: NavTarget, _ landing: Landing) {
    let mark = landing.request.flatMap(markSpokenWhenSaid)
    guard !landing.files.isEmpty, !landing.summaries.isEmpty else { return say(landing.speech, spokenMark: mark) }
    sh(speakArguments(mac: mac, text: landing.summaries, kind: "summary", session: zmxSession(tab: target.tab),
                      intro: landing.intro, waiting: landing.files, spokenMark: mark), wait: false)
}

/// Landing on a tab with L: focus it, then stop the last speech, then say its name and any summaries
/// it saved while in the background, at once, or `delay` seconds later (an L hold's close, after its
/// tick). `session` is the tab's, for what it is doing. `dry` only prints the focus and speech.
func arrive(at target: NavTarget, name: String, session: ClaudeSession?, focus: [[String]], label: String, dry: Bool,
            after delay: Double = 0, _ entry: inout [String: Any]) {
    let landed = landingSpeech(target, name: name, session: session)
    entry["worktree"] = target.worktree
    entry["tab"] = target.tab
    entry["said"] = landed.speech
    if !landed.files.isEmpty { entry["waiting"] = landed.files.count }
    if let request = landed.request { entry["request"] = request.nonce }
    logActivity(&entry, landed.activity)
    if dry {
        print("\(label): \(focus.map { $0.joined(separator: " ") }.joined(separator: "; ")); say \"\(landed.speech)\""
              + activityNote(landed.activity))
        return
    }
    for command in focus {
        let status = sh(command).status
        if status != 0 { entry["focus_exit"] = Int(status) }
    }
    listenerMoves.note(tab: target.tab)
    // As the D-pad's, once the new tab is in front. While the speaker guard is on (a sidebar click or
    // --jump, which aren't locked presses) the drop's pause is kept, so B resumes it after the unlock;
    // not in the phone's Mac mode, whose own D-pad lands here and stops the phone's speech as before.
    stopSpeech(keepingPause: speakerGuardExists() && !remoteActive())
    // An L hold's close waits for its tick (closeSpeechDelay); the next press cancels it, as a D-pad name.
    guard delay > 0 else { return speakLanding(target, landed) }
    landing.schedule(after: delay) { { speakLanding(target, landed) } }
}

/// Each run/waiting/<session> folder with a summary, keyed by its newest summary's time.
func waitingKeys() -> [String: Double] {
    let dir = "\(run)/waiting"
    var keys: [String: Double] = [:]
    for session in (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] {
        if let key = waitingKey((try? FileManager.default.contentsOfDirectory(atPath: "\(dir)/\(session)")) ?? []) {
            keys[session] = key
        }
    }
    return keys
}

/// The nothing tone (`VA_EMPTY_SOUND`, Bottle by default): an L tap with nothing waiting, a take
/// dropped by X (Controller's dropTake), and a Y tap's cancel of A's kept parts (cancelDraft).
func nothingSound() -> String {
    env["VA_EMPTY_SOUND"].flatMap { $0.isEmpty ? nil : $0 } ?? "/System/Library/Sounds/Bottle.aiff"
}

/// The sent tone (`VA_SENT_SOUND`, sounds/sent.wav by default): a tap that sends A's kept parts
/// (Controller's draftSendTapped, specs/multi-segment-prompts.md decision 32). Hold-to-send's release
/// tone stays sounds/done.wav.
func sentSound() -> String {
    env["VA_SENT_SOUND"].flatMap { $0.isEmpty ? nil : $0 } ?? "\(mac)/sounds/sent.wav"
}

/// An L press: jump to the next tab with a waiting permission request, then with a waiting summary,
/// oldest first in each (JumpRun: by a tab's oldest request, then by its summary, so a tab that
/// finishes again goes to the back), and play it as the D-pad does. With nothing waiting outside the
/// tab in front, only the soft tone plays; speech goes on, and a pause stays.
/// `front` stands in for Supacode's tab in front; `dry` only prints the focus and speech. `timing`, the
/// tap's (withTiming), goes on its log line.
func jumpPressed(_ jumps: inout JumpRun, dry: Bool = false, front: String? = nil, timing: TapTiming = TapTiming()) {
    var layout = currentLayout()
    if let front { layout = layout.focusing(tab: front) }
    var entry = withTiming(["button": Button.l.rawValue], timing)
    defer { if !dry { log(entry) } }
    let candidates = jumpCandidates(layout, waiting: waitingKeys(), requests: requestKeys(waitingRequests()))
    guard let target = jumps.next(candidates),
          let worktree = layout.worktrees.first(where: { $0.id == target.worktree }) else {
        let sound = nothingSound()
        entry["jump"] = "nothing waiting"
        if dry { print("L: nothing; tone \(sound)") } else { playTone(sound, cue: .nothing) }
        return
    }
    let nav = NavTarget(worktree: target.worktree, tab: target.tab, focusTab: target.worktree == layout.focusedWorktree)
    let session = layout.session(ofTab: target.tab)
    let name = navigationSpeech(worktree: worktree, target: nav, title: title(ofTab: nav.tab, session: session))
    arrive(at: nav, name: name, session: session, focus: focusCommands(nav), label: Button.l.rawValue, dry: dry, &entry)
}

/// A tap on the visual window's sidebar row (specs/mac-visual-mobile.md, from run/focus.sock): go to
/// that tab and land there as L does (`arrive`: focus, the move noted so the click-arrival watch
/// leaves it, the speech stopped, then the name, what it is doing, its waiting request and summaries,
/// at once; the tab poll moves it up the recent tabs). The tab already in front, or one no worktree
/// holds, does nothing but its log line. `dry` only prints the focus and speech.
func goToPressed(_ tab: String, dry: Bool = false) {
    let layout = currentLayout()
    var entry: [String: Any] = ["go": tab, "source": "visual"]
    defer { if !dry { log(entry) } }
    switch goTo(layout, tab: tab) {
    case .inFront:
        entry["ignored"] = "in front"
        if dry { print("go \(tab): already in front; nothing") }
    case .unknown:
        entry["ignored"] = "no such tab"
        if dry { print("go \(tab): no worktree has it; nothing") }
    case .go(let target):
        guard let worktree = layout.worktrees.first(where: { $0.id == target.worktree }) else { return }
        let session = layout.session(ofTab: target.tab)
        let name = navigationSpeech(worktree: worktree, target: target, title: title(ofTab: target.tab, session: session))
        arrive(at: target, name: name, session: session, focus: focusCommands(target), label: "go \(tab)", dry: dry, &entry)
    }
}

/// An L double tap: say the name of the tab in front, as a D-pad move to it would (spokenName), with
/// what its Claude session is doing as landing says it ("Coordinator. Working, 2 in background."), and
/// nothing else: nothing is focused, and its waiting summaries and requests stay as they are. It
/// stops other speech first, as every press that speaks does. `dry` only prints the speech. `timing`,
/// the double tap's (withTiming), goes on its log line.
func namePressed(dry: Bool = false, timing: TapTiming = TapTiming()) {
    let layout = currentLayout()
    var entry = withTiming(["button": Button.l.rawValue, "tap": "double"], timing)
    defer { if !dry { log(entry) } }
    var speech = noFrontTabSpeech
    var activity: TabActivity?
    if let worktree = layout.worktrees.first(where: { $0.id == layout.focusedWorktree }), let tab = worktree.focusedTab {
        entry["tab"] = tab
        let session = layout.session(ofTab: tab)
        activity = tabActivity(of: session)
        logActivity(&entry, activity)
        speech = withActivity(spokenName(worktree: worktree, tab: tab, title: title(ofTab: tab, session: session)),
                              tail: activity?.tail)
    }
    entry["said"] = speech
    if dry { return print("L double tap: say \"\(speech)\"\(activityNote(activity))") }
    stopSpeech()
    say(speech)
}

/// The Supacode commands that bring `target` to the front: its worktree first when it is another one.
func focusCommands(_ target: NavTarget) -> [[String]] {
    (target.focusTab ? [] : [["supacode", "worktree", "focus", "-w", target.worktree]])
        + [["supacode", "tab", "focus", "-w", target.worktree, "-t", target.tab]]
}

/// Where a close goes (main.swift's closeTab), and what landing there says first ("Closed." and its
/// name, as the layout will be without the closed tab), with its session, for what it is doing.
struct CloseLanding {
    let target: NavTarget
    let name: String
    let session: ClaudeSession?
}

/// The tab VoiceCore's afterClose picks for closing `tab`, read before the close, so closeTab can
/// bring it to the front first and close the tab in the background: Supacode never shows the closed
/// tab's neighbor on the way. Nil when it picks none.
func closeLanding(closing tab: String) -> CloseLanding? {
    let session = zmxSession(tab: tab)
    let layout = currentLayout()
    guard let target = afterClose(layout, closed: session, waiting: waitingKeys(), requests: requestKeys(waitingRequests())),
          let worktree = layout.removing(tab: tab).worktrees.first(where: { $0.id == target.worktree }) else { return nil }
    let next = layout.session(ofTab: target.tab)
    let name = navigationSpeech(worktree: worktree, target: target, title: title(ofTab: target.tab, session: next))
    return CloseLanding(target: target, name: closedTabSpeech(next: name), session: next)
}
