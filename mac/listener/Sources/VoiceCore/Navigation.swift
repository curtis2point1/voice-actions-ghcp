import Foundation

// The D-pad's left and right walk every Supacode tab in the order each was last in front
// (RecentTabs.swift), L jumps to the tabs with waiting requests and summaries, and A sends to the tab in
// front. This file decides; va-listen gathers what Supacode, zmx, ps and ~/.claude report and carries
// the result out.

public enum Direction: String, CaseIterable, Sendable {
    case up, down, left, right
}

/// The D-pad directions that do something, all four, which the remote layout offers: left and right,
/// the walk through the recent tabs, and up and down, the visual summary window's pages (pageStep;
/// specs/archive/mac-status-panel.md, 2026-11-15; unassigned from 2026-11-14 until then).
public let assignedDirections: [Direction] = [.left, .right, .up, .down]

/// The window's page step for a D-pad direction, the body of the visual server's POST /page: "up"
/// for up, "down" for down, nil for left and right.
public func pageStep(_ direction: Direction) -> String? {
    switch direction {
    case .up: return "up"
    case .down: return "down"
    case .left, .right: return nil
    }
}

/// Said when an up or down press finds no window: no visual server answers.
public let pageMissingSpeech = "No window."

/// The body of the visual server's POST /scroll for a D-pad direction, asked before a left or right
/// press walks the tabs (AO-12): "left" or "right", nil for up and down, which never scroll.
public func scrollPress(_ direction: Direction) -> String? {
    switch direction {
    case .left: return "left"
    case .right: return "right"
    case .up, .down: return nil
    }
}

/// curl's limit on POST /scroll, in seconds, so a server that hangs costs a left or right press
/// little before it walks the tabs. The server answers from memory, in a few milliseconds.
public let scrollTimeout = "0.3"

/// What POST /scroll's answer makes of a left or right press.
public enum ReplyScrollAnswer: Equatable, Sendable {
    /// The window's reply page scrolls ("up" or "down"): no sound, the window shows it.
    case scrolled
    /// The reply is already at its top or end that way ("top" or "end"): the nothing tone, and no
    /// page change or tab walk.
    case atEdge
    /// Not the reply page, no window, or no answer ("no", a failed call, a timeout): walk the tabs.
    case walk
}

/// The answer from curl's exit status and output (trimmed).
public func replyScrollAnswer(status: Int32, output: String) -> ReplyScrollAnswer {
    guard status == 0 else { return .walk }
    switch output.trimmingCharacters(in: .whitespacesAndNewlines) {
    case "up", "down": return .scrolled
    case "top", "end": return .atEdge
    default: return .walk
    }
}

/// Turns the D-pad's x and y (−1…1; up y=+1, right x=+1) into one direction per press. A direction
/// fires when one axis reaches ±0.5 and fires again only after both have come back under 0.5.
/// The D-pad's matching buttons are unreliable (a right press also reports "Up" from 0.0039 noise),
/// so only the values are read.
public struct DpadReader: Sendable {
    public static let threshold: Float = 0.5
    private var armed = true

    public init() {}

    public mutating func update(x: Float, y: Float) -> Direction? {
        let t = DpadReader.threshold
        if abs(x) < t && abs(y) < t {
            armed = true
            return nil
        }
        guard armed else { return nil }
        armed = false
        if abs(x) >= abs(y) { return x > 0 ? .right : .left }
        return y > 0 ? .up : .down
    }
}

/// The index `delta` steps from `index` in a list of `count`, wrapping at the ends.
public func wrapStep(count: Int, from index: Int, by delta: Int) -> Int {
    ((index + delta) % count + count) % count
}

/// A live Claude Code session: its transcript is ~/.claude/projects/<projectFolder(cwd)>/<id>.jsonl.
/// `status` is the session file's: "idle" between turns, "busy" during one, "waiting" on a dialog,
/// "shell" while a ! command runs (seen 2026-11-11, Claude Code 2.1.322). `activeAt` is when the
/// status last changed (the file's `statusUpdatedAt`, in seconds since 1970): a turn starting or ending.
/// `startedAt` is when its process started (the file's `startedAt`, kept in milliseconds since 1970 as
/// the file has it), for the background tasks still running (Activity.swift's backgroundTasks).
/// `kind` and `name` are the file's: `bg` and its `-n` name for a worker (`claude --bg`), which
/// Activity.swift's busyWorkers counts, by its name or its `jobId` (the short ID `claude --bg` prints).
/// Copilot's sessions have none of these.
public struct ClaudeSession: Equatable, Sendable {
    public let sessionId: String
    public let cwd: String
    public let status: String?
    public let activeAt: Double?
    public let startedAt: Double?
    public let kind: String?
    public let name: String?
    public let jobId: String?
    public init(sessionId: String, cwd: String, status: String? = nil, activeAt: Double? = nil, startedAt: Double? = nil,
                kind: String? = nil, name: String? = nil, jobId: String? = nil) {
        self.sessionId = sessionId; self.cwd = cwd; self.status = status; self.activeAt = activeAt; self.startedAt = startedAt
        self.kind = kind; self.name = name; self.jobId = jobId
    }
}

public struct Worktree: Equatable, Sendable {
    public let id: String
    public let tabs: [String]          // tab IDs, in `supacode tab list` order
    public let focusedTab: String?     // the tab selected in this worktree
    public init(id: String, tabs: [String], focusedTab: String?) {
        self.id = id; self.tabs = tabs; self.focusedTab = focusedTab
    }
}

/// What Supacode shows, with the live Claude Code sessions keyed by zmx session name.
public struct Layout: Equatable, Sendable {
    public let worktrees: [Worktree]   // `supacode worktree list --not-archived` order
    public let focusedWorktree: String?
    public let claude: [String: ClaudeSession]
    public init(worktrees: [Worktree], focusedWorktree: String?, claude: [String: ClaudeSession]) {
        self.worktrees = worktrees; self.focusedWorktree = focusedWorktree; self.claude = claude
    }

    public func session(ofTab tab: String) -> ClaudeSession? { claude[zmxSession(tab: tab)] }

    /// The tab in front: the focused worktree's selected tab.
    public var frontTab: String? { worktrees.first { $0.id == focusedWorktree }?.focusedTab }

    /// This layout with `tab` in front instead (va-listen's `--front`): its worktree becomes the
    /// focused one, with `tab` selected. Unchanged when no worktree holds the tab.
    public func focusing(tab: String) -> Layout {
        let session = zmxSession(tab: tab)
        guard let holder = worktrees.first(where: { $0.tabs.contains { zmxSession(tab: $0) == session } }),
              let match = holder.tabs.first(where: { zmxSession(tab: $0) == session }) else { return self }
        let trees = worktrees.map { $0.id == holder.id ? Worktree(id: $0.id, tabs: $0.tabs, focusedTab: match) : $0 }
        return Layout(worktrees: trees, focusedWorktree: holder.id, claude: claude)
    }

    /// This layout once a D-pad press has focused `target`: its worktree becomes the focused one,
    /// with its tab selected, in the worktree in front or another. Unchanged when no worktree has
    /// the target's ID.
    public func after(_ target: NavTarget) -> Layout {
        guard worktrees.contains(where: { $0.id == target.worktree }) else { return self }
        let trees = worktrees.map {
            $0.id == target.worktree ? Worktree(id: $0.id, tabs: $0.tabs, focusedTab: target.tab) : $0
        }
        return Layout(worktrees: trees, focusedWorktree: target.worktree, claude: claude)
    }

    /// This layout once `tab` is closed: it leaves its worktree's tabs, and stops being that
    /// worktree's selected tab. Unchanged when no worktree holds it.
    public func removing(tab: String) -> Layout {
        let trees = worktrees.map { tree in
            Worktree(id: tree.id, tabs: tree.tabs.filter { $0 != tab }, focusedTab: tree.focusedTab == tab ? nil : tree.focusedTab)
        }
        return Layout(worktrees: trees, focusedWorktree: focusedWorktree, claude: claude)
    }
}

/// Where a D-pad press, an L press or a close goes: `tab` in `worktree`. `focusTab` when the worktree
/// is the one in front, so only the tab is focused and its name said; otherwise the worktree is
/// focused first (va-listen's focusCommands) and its folder said before the name (navigationSpeech).
public struct NavTarget: Equatable, Sendable {
    public let worktree: String
    public let tab: String
    public let focusTab: Bool
    public init(worktree: String, tab: String, focusTab: Bool) {
        self.worktree = worktree; self.tab = tab; self.focusTab = focusTab
    }
}

/// How long after a D-pad press its tab's name waits to be spoken. A press within it moves on
/// without a word, so a run of quick presses says only the name of the tab it ends on.
public let landingQuietPeriod = 0.35

/// How long a D-pad press's layout is reused by the next press, in seconds from when it was read.
public let navLayoutMaxAge = 3.0

/// The last D-pad press's layout, with its target in front, and when it was read from Supacode
/// (seconds since 1970). The next press reuses it rather than reading every worktree's tabs again.
/// A walk's order (TabWalk) outlives it: a long walk of quick presses reads the layout again.
public struct NavCache: Equatable, Sendable {
    public let layout: Layout
    public let read: Double
    public init(layout: Layout, read: Double) {
        self.layout = layout; self.read = read
    }

    /// Whether the next press can navigate from it: Supacode's tab in front (`supacode tab list
    /// --focused`) is still the one it has in front, and it was read under `maxAge` seconds ago.
    /// A mismatch means something else moved the focus: the mouse, L, Y's new tab, a closed tab.
    public func reusable(focusedTab: String?, now: Double, maxAge: Double = navLayoutMaxAge) -> Bool {
        guard let focusedTab, let front = layout.frontTab, now >= read, now - read < maxAge else { return false }
        return zmxSession(tab: focusedTab) == zmxSession(tab: front)
    }
}

/// Where a tap on the visual window's sidebar row goes (specs/mac-visual-mobile.md): the tab, with its
/// worktree first when it is another (`focusTab` as the D-pad's), nowhere for the tab already in front,
/// or nowhere for a tab no worktree holds (a row drawn before the tab closed).
public enum GoTo: Equatable, Sendable {
    case go(NavTarget)
    case inFront
    case unknown
}

/// A tap's target in `layout`, the tab matched by its zmx session, so an ID's case doesn't matter.
public func goTo(_ layout: Layout, tab: String) -> GoTo {
    let session = zmxSession(tab: tab)
    if let front = layout.frontTab, zmxSession(tab: front) == session { return .inFront }
    guard let holder = layout.worktrees.first(where: { $0.tabs.contains { zmxSession(tab: $0) == session } }),
          let match = holder.tabs.first(where: { zmxSession(tab: $0) == session }) else { return .unknown }
    return .go(NavTarget(worktree: holder.id, tab: match, focusTab: holder.id == layout.focusedWorktree))
}

/// A tab's zmx session: `supa-` and its ID in lowercase.
public func zmxSession(tab: String) -> String {
    "supa-" + tab.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
}

/// The zmx session A sends to: the focused tab's, or nil when Supacode reports no focused tab.
public func aTarget(focusedTab: String?) -> String? {
    guard let tab = focusedTab?.trimmingCharacters(in: .whitespacesAndNewlines), !tab.isEmpty else { return nil }
    return zmxSession(tab: tab)
}

/// A worktree ID is its folder's path, percent-encoded; this is the folder's name.
public func worktreeFolder(_ id: String) -> String {
    let path = id.removingPercentEncoding ?? id
    return path.split(separator: "/").last.map(String.init) ?? path
}

/// A worktree's folder name as spoken: hyphens and underscores read as spaces ("ai ops").
public func spokenFolder(_ id: String) -> String {
    worktreeFolder(id).replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
}

/// The title a tab is named by: its agent session's, else its Mac chat's marker title (specs/chat-enhancements.md,
/// D8; va-listen's tabTitle reads the markers only for a tab with no agent session), else nil, for which
/// spokenName says "<folder>, tab <n>". An empty one counts as none.
public func tabTitle(agent: String?, chat: String?) -> String? {
    if let agent, !agent.isEmpty { return agent }
    if let chat, !chat.isEmpty { return chat }
    return nil
}

/// What a tab is called aloud: its Claude session's title (the tab's label in Supacode), or, with
/// no session or no title yet, "<folder>, tab <n>" with n its 1-based position.
public func spokenName(worktree: Worktree, tab: String, title: String?) -> String {
    if let title, !title.isEmpty { return title }
    let position = (worktree.tabs.firstIndex(of: tab) ?? 0) + 1
    return "\(spokenFolder(worktree.id)), tab \(position)"
}

/// What a D-pad or L press says. A move within the worktree in front (`focusTab`) says the tab's
/// name; a move to another worktree says the worktree's folder, a sentence break for the pause, then
/// the tab's title (or "Tab <n>").
public func navigationSpeech(worktree: Worktree, target: NavTarget, title: String?) -> String {
    if target.focusTab { return spokenName(worktree: worktree, tab: target.tab, title: title) }
    let folder = spokenFolder(worktree.id)
    if let title, !title.isEmpty { return "\(folder). \(title)" }
    return "\(folder). Tab \((worktree.tabs.firstIndex(of: target.tab) ?? 0) + 1)"
}

/// The summaries a background tab saved in run/waiting/<session>/, oldest first. Files are named
/// by the time they were saved (EPOCHREALTIME), so name order is time order.
public func waitingFiles(_ names: [String]) -> [String] {
    names.filter { $0.hasSuffix(".txt") }.sorted {
        (Double($0.dropLast(4)) ?? 0) < (Double($1.dropLast(4)) ?? 0)
    }
}

/// What a D-pad or L press says on landing: the name, then the tab's waiting request (its reminder,
/// `requestReminder`), if any, then any saved summaries in order. The request starts with the tab's
/// title ("Coordinator requests approval for: …", hooks/permission.sh), so a name that is or ends
/// with that title leaves it to the request: "Coordinator requests …", "voice actions. Coordinator
/// requests …".
public func arrivalSpeech(name: String, request: String? = nil, waiting: [String]) -> String {
    var name = name
    if let request {
        if request.hasPrefix(name + approvalPhrase) { name = "" }
        else if let dot = name.range(of: ". ", options: .backwards), request.hasPrefix(name[dot.upperBound...] + approvalPhrase) {
            name = String(name[..<dot.lowerBound])
        }
    }
    let after = (request.map { [$0] } ?? []) + arrivalSummaries(waiting)
    guard !after.isEmpty else { return name }
    guard !name.isEmpty else { return after.joined(separator: " ") }
    let lead = name.hasSuffix(".") ? name : name + "."
    return ([lead] + after).joined(separator: " ")
}

/// A landing's saved summaries, trimmed, without the empty ones. They are spoken as the summary, after
/// the name and the request as its intro, so the audio saved for a B tap's replay is the summaries alone.
public func arrivalSummaries(_ waiting: [String]) -> [String] {
    waiting.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
}

/// A session folder's key for L's order: the time of its newest summary, or nil with none.
public func waitingKey(_ names: [String]) -> Double? {
    waitingFiles(names).last.map { Double($0.dropLast(4)) ?? 0 }
}

/// A tab L can jump to: one in the layout, not in front, with a permission request or summaries
/// waiting. `request` marks a tab with a waiting request; its `key` is then its oldest request's
/// time (`requestKeys`), and otherwise its summary's (`waitingKey`). A newer summary replaces a tab's
/// old one, so a tab that finishes again goes to the back of the order.
public struct WaitingTab: Equatable, Sendable {
    public let worktree: String
    public let tab: String
    public let key: Double
    public let request: Bool
    public init(worktree: String, tab: String, key: Double, request: Bool = false) {
        self.worktree = worktree; self.tab = tab; self.key = key; self.request = request
    }
    public var session: String { zmxSession(tab: tab) }

    /// What waits there, as L's run counts it visited: the session with its key and whether it is a
    /// request. A new summary in the tab, or a request arriving in it, is another item.
    public var item: WaitingItem { WaitingItem(session: session, key: key, request: request) }

    /// L's order: tabs with a waiting request first, then the rest; oldest first within each (Curtis,
    /// 2026-11-14, 13:02: newest first until then, so a tab that kept finishing jumped the line); ties
    /// by session, so the order is the same on every press.
    static func jumpOrder(_ a: WaitingTab, _ b: WaitingTab) -> Bool {
        if a.request != b.request { return a.request }
        return a.key != b.key ? a.key < b.key : a.session < b.session
    }
}

/// One waiting item L has visited in its run (`WaitingTab.item`).
public struct WaitingItem: Hashable, Sendable {
    public let session: String
    public let key: Double
    public let request: Bool
}

/// L's candidates, in L's order (`WaitingTab.jumpOrder`): the tabs in the layout whose session has a
/// waiting permission request (`requests`, `requestKeys`: its oldest request's time) or a waiting
/// summary (`waiting`, its summary's time), apart from the tab in front. Folders whose session has no
/// tab are left out.
public func jumpCandidates(_ layout: Layout, waiting: [String: Double], requests: [String: Double] = [:]) -> [WaitingTab] {
    let front = layout.frontTab.map { zmxSession(tab: $0) }
    var seen = Set<String>()
    var result: [WaitingTab] = []
    for worktree in layout.worktrees {
        for tab in worktree.tabs {
            let session = zmxSession(tab: tab)
            guard session != front, let key = requests[session] ?? waiting[session], seen.insert(session).inserted else { continue }
            result.append(WaitingTab(worktree: worktree.id, tab: tab, key: key, request: requests[session] != nil))
        }
    }
    return result.sorted(by: WaitingTab.jumpOrder)
}

/// A run of L presses: the waiting items jumped to in it. The first press starts one.
public struct JumpRun: Equatable, Sendable {
    public private(set) var visited: Set<WaitingItem> = []
    public init() {}

    /// The next tab to jump to: the first candidate in L's order (requests first, then summaries,
    /// oldest first in each) whose item hasn't been visited in this run. One that arrives during the run
    /// takes its place in the order without starting a new run, which would send L back to the oldest
    /// tab, maybe the one just cut off; a new run starts only when every candidate has been visited.
    /// Nil only with no candidates.
    public mutating func next(_ candidates: [WaitingTab]) -> WaitingTab? {
        guard !candidates.isEmpty else { return nil }
        if candidates.allSatisfy({ visited.contains($0.item) }) { visited = [] }
        guard let target = candidates.sorted(by: WaitingTab.jumpOrder)
            .first(where: { !visited.contains($0.item) }) else { return nil }
        visited.insert(target.item)
        return target
    }
}

/// Where a close goes, from `layout` as read before the close (va-listen focuses the result first and
/// then closes in the background): the first tab in L's order (the oldest waiting request first, then
/// the oldest waiting summary); with none, the tab whose session's status changed last (`activeAt`).
/// Ties by session. The tab being closed, `closed`'s, is left out. Nil when no tab qualifies: the
/// close then goes ahead as before, and the tab Supacode puts in front stays.
public func afterClose(_ layout: Layout, closed: String, waiting: [String: Double],
                       requests: [String: Double] = [:]) -> NavTarget? {
    func target(_ worktree: String, _ tab: String) -> NavTarget {
        NavTarget(worktree: worktree, tab: tab, focusTab: worktree == layout.focusedWorktree)
    }
    let anyFront = Layout(worktrees: layout.worktrees, focusedWorktree: nil, claude: layout.claude)
    if let first = jumpCandidates(anyFront, waiting: waiting, requests: requests).first(where: { $0.session != closed }) {
        return target(first.worktree, first.tab)
    }
    var best: (worktree: String, tab: String, at: Double)?
    for worktree in layout.worktrees {
        for tab in worktree.tabs where zmxSession(tab: tab) != closed {
            guard let at = layout.session(ofTab: tab)?.activeAt else { continue }
            if best == nil || at > best!.at || (at == best!.at && zmxSession(tab: tab) < zmxSession(tab: best!.tab)) {
                best = (worktree.id, tab, at)
            }
        }
    }
    return best.map { target($0.worktree, $0.tab) }
}

/// The session's title: the last {"type":"custom-title","customTitle":…} line of its transcript
/// (set by /rename), or with none, the last {"type":"ai-title","aiTitle":…} line.
public func sessionTitle(_ lines: [Substring]) -> String? {
    lastTitle(lines, type: "custom-title", key: "customTitle") ?? lastTitle(lines, type: "ai-title", key: "aiTitle")
}

func lastTitle(_ lines: [Substring], type: String, key: String) -> String? {
    for line in lines.reversed() {
        guard line.contains("\"\(type)\""),
              let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
              object["type"] as? String == type,
              let title = object[key] as? String, !title.isEmpty
        else { continue }
        return title
    }
    return nil
}

/// Claude Code's folder under ~/.claude/projects for a working directory: every character that
/// isn't a letter or digit becomes "-" (/Users/c/voice-actions → -Users-c-voice-actions).
public func projectFolder(cwd: String) -> String {
    String(cwd.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
}

/// A Claude Code session's transcript, under `home`: ~/.claude/projects/<projectFolder(cwd)>/<id>.jsonl.
public func transcriptPath(home: String, session: ClaudeSession) -> String {
    "\(home)/.claude/projects/\(projectFolder(cwd: session.cwd))/\(session.sessionId).jsonl"
}

/// A Copilot CLI session's transcript, under `home`: ~/.copilot/session-state/<id>/events.jsonl,
/// for A's status sentence (bin/va-status with VA_AGENT=copilot; specs/archive/copilot-voice-parity.md, step 3).
public func copilotTranscriptPath(home: String, session: ClaudeSession) -> String {
    "\(home)/.copilot/session-state/\(session.sessionId)/events.jsonl"
}

/// `zmx list` lines ("  name=supa-… pid=82141 clients=1 …", the current one marked "→") as
/// session name → pid.
public func parseZmxList(_ output: String) -> [String: Int] {
    var sessions: [String: Int] = [:]
    for line in output.split(whereSeparator: \.isNewline) {
        var name: String?, pid: Int?
        for field in line.split(whereSeparator: { $0 == " " || $0 == "\t" }) {
            if field.hasPrefix("name=") { name = String(field.dropFirst(5)) }
            if field.hasPrefix("pid=") { pid = Int(field.dropFirst(4)) }
        }
        if let name, let pid { sessions[name] = pid }
    }
    return sessions
}

/// `ps -axo pid=,ppid=` as pid → parent pid.
public func parseParents(_ output: String) -> [Int: Int] {
    var parents: [Int: Int] = [:]
    for line in output.split(whereSeparator: \.isNewline) {
        let fields = line.split(separator: " ")
        if fields.count == 2, let pid = Int(fields[0]), let ppid = Int(fields[1]) { parents[pid] = ppid }
    }
    return parents
}

/// One ~/.claude/sessions/<pid>.json: the Claude Code process and its session.
public func parseSessionFile(_ data: Data) -> (pid: Int, session: ClaudeSession)? {
    guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let pid = object["pid"] as? Int,
          let id = object["sessionId"] as? String, !id.isEmpty,
          let cwd = object["cwd"] as? String, !cwd.isEmpty
    else { return nil }
    let activeAt = (object["statusUpdatedAt"] as? Double).map { $0 / 1000 }
    return (pid, ClaudeSession(sessionId: id, cwd: cwd, status: object["status"] as? String, activeAt: activeAt,
                               startedAt: object["startedAt"] as? Double, kind: object["kind"] as? String,
                               name: object["name"] as? String, jobId: object["jobId"] as? String))
}

/// The live Claude Code sessions by zmx session: each session file whose process is still running
/// (in `parents`) and descends from a zmx session's pid. A file whose pid isn't running is stale.
/// A `claude -p` run under the tab's own Claude (the Stop hook's summary call, a script the session
/// runs) has a session file too while it runs, with another folder and no title, so of several under
/// one zmx session the tab's is the one nearest the zmx pid (2026-11-13: a tab was named "voice
/// actions, tab 2" while such calls ran, when one of their files came after the tab's).
public func claudeSessions(zmx: [String: Int], parents: [Int: Int],
                           files: [(pid: Int, session: ClaudeSession)]) -> [String: ClaudeSession] {
    nearestUnderZmx(zmx: zmx, parents: parents, files: files.map { (pid: $0.pid, value: $0.session) })
}

/// claudeSessions' walk for any file keyed by a pid (Chat.swift's chatSessions too): each file whose
/// process is still running (in `parents`) under the zmx session its pid descends from, the one
/// nearest the zmx pid when several are under one session.
func nearestUnderZmx<T>(zmx: [String: Int], parents: [Int: Int], files: [(pid: Int, value: T)]) -> [String: T] {
    let byPid = Dictionary(zmx.map { ($0.value, $0.key) }, uniquingKeysWith: { first, _ in first })
    var result: [String: (value: T, hops: Int)] = [:]
    for file in files where parents[file.pid] != nil {
        var pid = file.pid
        for hops in 0..<64 {
            if let name = byPid[pid] {
                if result[name].map({ hops < $0.hops }) ?? true { result[name] = (file.value, hops) }
                break
            }
            guard let parent = parents[pid], parent > 1, parent != pid else { break }
            pid = parent
        }
    }
    return result.mapValues(\.value)
}

/// Copilot CLI's live sessions (VA_AGENT=copilot). A copilot process holds its session's folder,
/// ~/.copilot/session-state/<id>/, with an inuse.<pid>.lock file from launch (and from /clear, which
/// starts a new session) to exit; the hooks' run/copilot-sessions/<pid>.json adds the status, but only
/// from the session's first prompt, when Copilot first runs them (seen 2026-11-12, Copilot CLI 1.0.109).
/// The pid in a lock file's name, or nil when the name isn't one.
public func copilotLockPid(_ name: String) -> Int? {
    guard name.hasPrefix("inuse."), name.hasSuffix(".lock") else { return nil }
    return Int(name.dropFirst("inuse.".count).dropLast(".lock".count))
}

/// The session files claudeSessions reads, for Copilot: one per process with a lock, its session the
/// lock's folder (the current one, after a /clear) and its status from the hooks' file with the same
/// pid; then the hooks' files with no lock. Those with a status come last, so they win for their tab
/// over a process with none, such as the summary call's copilot -p, which runs under the session's hook.
/// The status file's `activeAt` (its `statusUpdatedAt`, which the hooks change only with the status)
/// comes along with the status, for A's state line ("Working, for 4 minutes.").
public func copilotSessionFiles(locks: [(pid: Int, sessionId: String)], statuses: [(pid: Int, session: ClaudeSession)])
    -> [(pid: Int, session: ClaudeSession)] {
    let status = Dictionary(statuses.map { ($0.pid, $0.session) }, uniquingKeysWith: { first, _ in first })
    let locked = Set(locks.map(\.pid))
    let fromLocks = locks.map { lock in
        (pid: lock.pid, session: ClaudeSession(sessionId: lock.sessionId, cwd: status[lock.pid]?.cwd ?? "",
                                               status: status[lock.pid]?.status, activeAt: status[lock.pid]?.activeAt))
    }
    let unlocked = statuses.filter { !locked.contains($0.pid) }
    return fromLocks.filter { $0.session.status == nil } + fromLocks.filter { $0.session.status != nil } + unlocked
}

/// A Copilot session's name, from its workspace.yaml's `name:` line (set from the first prompt, or by
/// /rename, which also sets `user_named: true`). Nil with no name.
public func copilotTitle(_ workspaceYAML: String) -> String? {
    for line in workspaceYAML.split(whereSeparator: \.isNewline) where line.hasPrefix("name:") {
        var name = line.dropFirst("name:".count).trimmingCharacters(in: .whitespaces)
        if name.count > 1, let first = name.first, first == "\"" || first == "'", name.last == first {
            name = String(name.dropFirst().dropLast())
            if first == "\"" { name = name.replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\") }
            else { name = name.replacingOccurrences(of: "''", with: "'") }
        }
        return name.isEmpty ? nil : name
    }
    return nil
}

public let noClaudeInTabSpeech = noSessionInTabSpeech(.claude)
/// What A, Start, R, B and X say when the tab in front runs no live agent session.
public func noSessionInTabSpeech(_ agent: Agent) -> String { "No \(agent.spokenName) session in this tab." }
public let nowhereToGoSpeech = "Nothing to switch to."
/// What an L double tap says when Supacode has no tab in front to name.
public let noFrontTabSpeech = "No tab in front."
