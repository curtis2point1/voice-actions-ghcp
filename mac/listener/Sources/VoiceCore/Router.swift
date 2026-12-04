import Foundation

// The Start router's pure parts (specs/start-router.md, AO-16): a Start take that misses the exact
// phrases goes to one model call, which picks one listener action, and the listener runs it itself.
// In Claude mode the call is Opus 5.5 through Anthropic direct in fast mode, with one standard-speed
// retry (Curtis's decision 8); in Copilot mode a stripped `copilot -p` (decision 11). What is sent
// (the tabs, the repos, the menu and the words), the reply's parse, the outcome against the IDs sent
// and every line said are here; va-listen/Router.swift makes the call.

// MARK: - The provider and the model

/// Where a routed take's call goes: Anthropic direct in Claude mode, `copilot -p` in Copilot mode.
public enum RouterProvider: String, Sendable { case anthropic, copilot }

/// Fast mode or standard speed (VA_ROUTER_SPEED, Claude mode only): fast sends `speed` `"fast"` and
/// retries once at standard speed on an error; standard sends no `speed` and never retries.
public enum RouterSpeed: String, Sendable {
    case fast, standard
    /// VA_ROUTER_SPEED's value: `standard`, or anything else (unset included) fast.
    public init(environment value: String?) { self = value == "standard" ? .standard : .fast }
}

/// The router's provider and model, or nil when routing is off.
public struct RouterConfig: Equatable, Sendable {
    public let provider: RouterProvider
    public let model: String
    public init(provider: RouterProvider, model: String) { self.provider = provider; self.model = model }
}

/// Claude mode's model when VA_ROUTER_MODEL is absent (Curtis's decision 8).
public let routerDefaultModel = "claude-opus-5-5"

/// The provider follows the agent (Curtis's decision 11); the model is VA_ROUTER_MODEL's three cases
/// (decision 12): absent (nil) is the agent's default (Claude's `claude-opus-5-5`; Copilot's summary
/// model, VA_SUMMARY_MODEL, or `auto` when that is empty), empty turns routing off (nil), and a value
/// is that model.
public func routerConfig(agent: Agent, routerModel: String?, summaryModel: String?) -> RouterConfig? {
    let provider: RouterProvider = agent == .copilot ? .copilot : .anthropic
    if let routerModel {
        let model = routerModel.trimmingCharacters(in: .whitespaces)
        return model.isEmpty ? nil : RouterConfig(provider: provider, model: model)
    }
    if agent == .copilot {
        let summary = (summaryModel ?? "").trimmingCharacters(in: .whitespaces)
        return RouterConfig(provider: .copilot, model: summary.isEmpty ? "auto" : summary)
    }
    return RouterConfig(provider: .anthropic, model: routerDefaultModel)
}

/// The whole wait, the fast call and any retry together, in seconds (VA_ROUTER_TIMEOUT_S; Curtis's
/// decision 10): `10`, or a positive number from the environment.
public func routerTimeout(_ value: String?) -> Double {
    guard let value, let seconds = Double(value.trimmingCharacters(in: .whitespaces)), seconds > 0 else { return 10 }
    return seconds
}

// MARK: - What is sent

/// A tab as sent: its short ID (`t1`, …), its spoken name as the D-pad says it, its place (the repo's
/// spoken folder, with the worktree's when it isn't the main one) and whether it is in front, with
/// the Supacode IDs the listener resolves the answer to.
public struct RouterTab: Equatable, Sendable {
    public let id: String
    public let name: String
    public let place: String
    public let inFront: Bool
    public let worktree: String
    public let tab: String
    public init(id: String, name: String, place: String, inFront: Bool, worktree: String, tab: String) {
        self.id = id; self.name = name; self.place = place; self.inFront = inFront; self.worktree = worktree; self.tab = tab
    }
}

/// A repo as sent: `r1`, … and its spoken name, with its main worktree's ID.
public struct RouterRepo: Equatable, Sendable {
    public let id: String
    public let name: String
    public let worktree: String
    public init(id: String, name: String, worktree: String) { self.id = id; self.name = name; self.worktree = worktree }
}

/// One routed take's request: the tabs, the repos and the menu, built fresh at each take.
public struct RouterRequest: Equatable, Sendable {
    public let tabs: [RouterTab]
    public let repos: [RouterRepo]
    public let commands: [String]
    public init(tabs: [RouterTab], repos: [RouterRepo], commands: [String]) {
        self.tabs = tabs; self.repos = repos; self.commands = commands
    }
}

/// The router's command menu for the Mac's agent (settled 1): the plain commands less /clear
/// (Curtis's decision 9: a mishearing must never wipe a session), then /rename. Close tab and paste
/// aren't plain commands, so they are never on it either.
public func routerCommands(_ agent: Agent) -> [String] {
    plainCommands(agent).map(\.command).filter { $0 != "/clear" } + ["/rename"]
}

/// A worktree's place as said and sent: its repo's spoken folder (the main worktree whose path is the
/// longest prefix of its own), then " worktree <folder>" when it isn't that main one; with no repo
/// holding it, its own spoken folder.
public func routerPlace(worktree: String, repos: [String]) -> String {
    func path(_ id: String) -> String {
        let decoded = id.removingPercentEncoding ?? id
        return decoded.hasSuffix("/") ? decoded : decoded + "/"
    }
    let own = path(worktree)
    guard let owner = repos.filter({ own.hasPrefix(path($0)) }).max(by: { path($0).count < path($1).count }) else {
        return spokenFolder(worktree)
    }
    return path(owner) == own ? spokenFolder(owner) : "\(spokenFolder(owner)) worktree \(spokenFolder(worktree))"
}

/// The request for a take: every tab the D-pad visits, in Supacode's order (`layout`'s worktrees, then
/// each one's tabs, a zmx session once), each named as the D-pad names it (`titles`, the sessions'
/// titles by tab ID, else "<folder>, tab <n>"); the repos (`repos`, `supacode worktree list --status
/// main`); and the agent's menu.
public func routerRequest(_ layout: Layout, titles: [String: String], repos: [String], agent: Agent) -> RouterRequest {
    var tabs: [RouterTab] = [], seen = Set<String>()
    let front = layout.frontTab.map { zmxSession(tab: $0) }
    for worktree in layout.worktrees {
        for tab in worktree.tabs where seen.insert(zmxSession(tab: tab)).inserted {
            tabs.append(RouterTab(id: "t\(tabs.count + 1)", name: spokenName(worktree: worktree, tab: tab, title: titles[tab]),
                                  place: routerPlace(worktree: worktree.id, repos: repos),
                                  inFront: zmxSession(tab: tab) == front, worktree: worktree.id, tab: tab))
        }
    }
    let repoList = repos.enumerated().map { RouterRepo(id: "r\($0.offset + 1)", name: spokenFolder($0.element), worktree: $0.element) }
    return RouterRequest(tabs: tabs, repos: repoList, commands: routerCommands(agent))
}

/// The system prompt (specs/start-router-actions.md, settled 3; AO-16's settled 5 before it).
public let routerSystemPrompt = """
You route one spoken command from a voice controller to one action. The words come from speech to text and may be misheard ("Clod" is Claude, "tap" is tab, names can be mangled), and are ordinary sentences, not set phrases. Choose exactly one action:
- list_tabs: they ask which tabs are open. state: "waiting" when they ask which tabs are waiting on them or need them, "working" when they ask which are busy or working, else "".
- go_to_tab: they want to go to, switch to, open or bring up a tab in the list. targets: the id of the tab they mean; when several tabs fit equally well, every id that fits. Use the place in the words to choose between tabs of the same name.
- new_tab: they ask for a new tab with a name, or to go to or open a tab by a name that no tab and no repo in the lists fits. name: the tab's name as they said it, without the word "tab". targets: the repo's id when they name a repo for the new tab, else empty.
- open_repo: they want to open or go to a repo rather than a tab. targets: the repo's id.
- open_chat: they want to chat, or to open the chat.
- open_talk: they want to talk something through, or to open a talk tab.
- command: they ask for one of the session commands listed below. command: that command. For /rename, name: the new name as they said it.
- none: anything else, such as a question or prompt meant for the agent, chatter, or a request no action covers.
When unsure, choose none. Never choose an action the words don't ask for. Fields an action doesn't use are empty.
"""

/// The user message (settled 4 and 5): the tabs, the repos, the menu and the words.
public func routerUserMessage(_ request: RouterRequest, words: String) -> String {
    let tabs = request.tabs.map { "\($0.id) \($0.name), in \($0.place)\($0.inFront ? " (in front)" : "")" }
    let repos = request.repos.map { "\($0.id) \($0.name)" }
    return "Tabs:\n\(tabs.joined(separator: "\n"))\n\nRepos:\n\(repos.joined(separator: "\n"))\n\n"
        + "Commands: \(request.commands.joined(separator: ", "))\n\nWords: \(words)"
}

/// The answer's schema (settled 5): the same for every take on one agent, its command enum the menu,
/// with `state` for list_tabs (specs/start-router-actions.md, settled 1).
public func routerSchema(_ agent: Agent) -> [String: Any] {
    ["type": "object", "additionalProperties": false,
     "required": ["action", "targets", "command", "name", "state"],
     "properties": [
        "action": ["type": "string", "enum": RouterAction.allCases.map(\.rawValue)],
        "targets": ["type": "array", "items": ["type": "string"]],
        "command": ["type": "string", "enum": [""] + routerCommands(agent)],
        "name": ["type": "string"],
        "state": ["type": "string", "enum": RouterListState.allCases.map(\.rawValue)]]]
}

/// Anthropic's endpoint and version header.
public let anthropicMessagesURL = "https://api.anthropic.com/v1/messages"
public let anthropicVersion = "2023-06-01"

/// The Messages API body (Curtis's decision 8): the model, `max_tokens` 300, the system prompt, the
/// user message, `output_config` with effort `low` and the schema as structured output (forced tool
/// choice is a 400 on Opus 5.5), no `thinking` (it can't be turned off there), and `speed` `"fast"`
/// for the fast call only; the standard-speed retry is the same body less `speed`.
public func anthropicRouterBody(_ request: RouterRequest, words: String, model: String, agent: Agent,
                                speed: RouterSpeed) -> [String: Any] {
    var body: [String: Any] = [
        "model": model, "max_tokens": 300, "system": routerSystemPrompt,
        "messages": [["role": "user", "content": routerUserMessage(request, words: words)]],
        "output_config": ["effort": "low", "format": ["type": "json_schema", "schema": routerSchema(agent)]]]
    if speed == .fast { body["speed"] = "fast" }
    return body
}

/// `copilot -p` has no system prompt and no schema, so the prompt carries both (decision 11).
public let copilotRouterJSONLine = #"Reply with one JSON object and nothing else, no code fence: {"action": one of list_tabs, go_to_tab, new_tab, open_repo, open_chat, open_talk, command, none; "targets": an array of ids (empty unless go_to_tab, new_tab or open_repo); "command": one of the commands listed, or "" unless the action is command; "name": the name for new_tab or /rename, or ""; "state": "waiting", "working" or "", for list_tabs only.}"#

/// Copilot mode's prompt: the system prompt, the JSON line and the user message, a blank line between.
public func copilotRouterPrompt(_ request: RouterRequest, words: String) -> String {
    "\(routerSystemPrompt)\n\n\(copilotRouterJSONLine)\n\n\(routerUserMessage(request, words: words))"
}

/// `copilot`'s arguments, after the program (Curtis's decision 11, exactly): no tools
/// (`--available-tools=__none__`; `--available-tools ""` leaves all of them on), no ask_user, no
/// custom instructions, no built-in MCP servers, no history sync, no auto-update, effort low. Never
/// `--allow-all`, `--yolo` or `--trust-folder`.
public func copilotRouterArguments(prompt: String, model: String) -> [String] {
    ["-p", prompt, "-s", "--no-color", "--no-ask-user", "--no-custom-instructions", "--available-tools=__none__",
     "--disable-builtin-mcps", "--sync-session=off", "--no-auto-update", "--model", model, "--reasoning-effort", "low"]
}

/// The call's environment: the listener's, with `VA_SUMMARY=1` (every voice hook exits at once) and
/// without `ZMX_SESSION`, any `SUPACODE_*`, `CLAUDE_JOB_DIR` or `COPILOT_ALLOW_ALL` (which, set to
/// `true`, would trust the folder).
public func copilotRouterEnvironment(_ environment: [String: String]) -> [String: String] {
    var result = environment.filter { key, _ in
        !key.hasPrefix("SUPACODE_") && !["ZMX_SESSION", "CLAUDE_JOB_DIR", "COPILOT_ALLOW_ALL"].contains(key)
    }
    result["VA_SUMMARY"] = "1"
    return result
}

// MARK: - The call's result and the retry

/// How one call ended, before its reply is read: a 200's body, another status (with its body), a
/// connection that failed, or the overall wait running out.
public enum RouterCallResult: Equatable, Sendable {
    case reply(Data)
    case http(Int)
    case connection
    case timeout

    /// As logged (settled 10): `http 429`, `connection`, `timeout`; a reply is `ok`.
    public var logValue: String {
        switch self {
        case .reply: return "ok"
        case .http(let code): return "http \(code)"
        case .connection: return "connection"
        case .timeout: return "timeout"
        }
    }
}

/// Whether the fast call's result is retried at once at standard speed (settled 8, Curtis's decision
/// 8): a 429, any other HTTP error or a failed connection, at fast speed only. A timeout has used the
/// whole wait, and a 200 is read as it is, unreadable or not.
public func routerRetries(_ first: RouterCallResult, speed: RouterSpeed) -> Bool {
    guard speed == .fast else { return false }
    switch first {
    case .http, .connection: return true
    case .reply, .timeout: return false
    }
}

// MARK: - The call's network timings (specs/start-router-actions.md, settled 7)

/// One transaction's dates and flags, copied from `URLSessionTransactionMetrics` by va-listen, so
/// the dictionary logged is built and tested here. Every date may be absent (a reused connection has
/// no lookup, connect or TLS dates).
public struct RouterNetTimes: Equatable, Sendable {
    public var domainLookupStart: Date?, domainLookupEnd: Date?
    public var connectStart: Date?, connectEnd: Date?
    public var secureConnectionStart: Date?, secureConnectionEnd: Date?
    public var requestStart: Date?, responseStart: Date?, responseEnd: Date?
    public var reused: Bool
    public var networkProtocol: String?
    public var proxy: Bool
    public init(domainLookupStart: Date? = nil, domainLookupEnd: Date? = nil, connectStart: Date? = nil,
                connectEnd: Date? = nil, secureConnectionStart: Date? = nil, secureConnectionEnd: Date? = nil,
                requestStart: Date? = nil, responseStart: Date? = nil, responseEnd: Date? = nil, reused: Bool = false,
                networkProtocol: String? = nil, proxy: Bool = false) {
        self.domainLookupStart = domainLookupStart; self.domainLookupEnd = domainLookupEnd
        self.connectStart = connectStart; self.connectEnd = connectEnd
        self.secureConnectionStart = secureConnectionStart; self.secureConnectionEnd = secureConnectionEnd
        self.requestStart = requestStart; self.responseStart = responseStart; self.responseEnd = responseEnd
        self.reused = reused; self.networkProtocol = networkProtocol; self.proxy = proxy
    }
}

/// The `router` object's `net` (settled 7): `dns_ms`, `connect_ms` (TCP alone: connect start to the
/// TLS start, since URLSession's connect end comes after the handshake), `tls_ms`, `ttfb_ms`
/// (request start to response start, the server's time) and `body_ms`, each absent when its dates
/// are; `reused`, `protocol` (when known) and `proxy`. Numbers and flags only.
public func routerNetFields(_ times: RouterNetTimes) -> [String: Any] {
    func ms(_ from: Date?, _ to: Date?) -> Int? {
        guard let from, let to else { return nil }
        return Int((to.timeIntervalSince(from) * 1000).rounded())
    }
    var fields: [String: Any] = ["reused": times.reused, "proxy": times.proxy]
    fields["dns_ms"] = ms(times.domainLookupStart, times.domainLookupEnd)
    fields["connect_ms"] = ms(times.connectStart, times.secureConnectionStart ?? times.connectEnd)
    fields["tls_ms"] = ms(times.secureConnectionStart, times.secureConnectionEnd)
    fields["ttfb_ms"] = ms(times.requestStart, times.responseStart)
    fields["body_ms"] = ms(times.responseStart, times.responseEnd)
    if let name = times.networkProtocol, !name.isEmpty { fields["protocol"] = name }
    return fields
}

/// How long a call waits for its metrics after the reply (settled 7): they can come after the
/// completion handler, and the take's action is never held longer for them.
public let routerMetricsWait = 0.2

/// The HTTP status an Anthropic error body stands for (its `error.type`), for `--reply` with a
/// fixture in place of a real response: nil when the body isn't an error.
public func anthropicErrorStatus(_ body: Data) -> Int? {
    guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any], object["type"] as? String == "error"
    else { return nil }
    let statuses = ["invalid_request_error": 400, "authentication_error": 401, "billing_error": 402,
                    "permission_error": 403, "not_found_error": 404, "request_too_large": 413,
                    "rate_limit_error": 429, "api_error": 500, "timeout_error": 504, "overloaded_error": 529]
    return ((object["error"] as? [String: Any])?["type"] as? String).flatMap { statuses[$0] } ?? 500
}

// MARK: - The reply

/// The eight actions the router may choose (specs/start-router-actions.md, settled 1; AO-16's five,
/// with new_tab, open_chat and open_talk).
public enum RouterAction: String, CaseIterable, Sendable {
    case listTabs = "list_tabs", goToTab = "go_to_tab", newTab = "new_tab", openRepo = "open_repo",
         openChat = "open_chat", openTalk = "open_talk", command, none
}

/// list_tabs's `state` (settled 1): every tab, those waiting on Curtis, or those working.
public enum RouterListState: String, CaseIterable, Sendable {
    case all = "", waiting, working
}

/// A reply's `state` that wasn't a string (parseRouterChoice): no RouterListState.
let invalidRouterState = "(not a string)"

/// The model's answer as it came: the action's text and the fields, not yet checked.
public struct RouterChoice: Equatable, Sendable {
    public let action: String
    public let targets: [String]
    public let command: String
    public let name: String
    public let state: String
    public init(action: String, targets: [String] = [], command: String = "", name: String = "", state: String = "") {
        self.action = action; self.targets = targets; self.command = command; self.name = name; self.state = state
    }
}

/// A choice from a JSON object's text: `action` must be a string; a missing `targets`, `command`,
/// `name` or `state` is empty (Copilot's text replies have no schema behind them). Nil for anything
/// else, a `targets` that isn't a list among them. A `state` that isn't a string is kept as one no
/// list_tabs takes (`invalidRouterState`), so it is invalid there and ignored on any other action.
public func parseRouterChoice(_ text: String) -> RouterChoice? {
    guard let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
          let action = object["action"] as? String else { return nil }
    var targets: [String] = []
    if let raw = object["targets"], !(raw is NSNull) {
        guard let list = raw as? [Any] else { return nil }
        targets = list.compactMap { $0 as? String }
    }
    var state = ""
    if let raw = object["state"], !(raw is NSNull) { state = raw as? String ?? invalidRouterState }
    return RouterChoice(action: action, targets: targets, command: object["command"] as? String ?? "",
                        name: object["name"] as? String ?? "", state: state)
}

/// The token counts and the speed that answered, from an Anthropic reply's `usage`.
public struct RouterUsage: Equatable, Sendable {
    public let input: Int?
    public let output: Int?
    public let speed: String?
    public init(input: Int? = nil, output: Int? = nil, speed: String? = nil) {
        self.input = input; self.output = output; self.speed = speed
    }
}

/// An Anthropic 200's choice: the first `text` block in `content` (Opus 5.5 may put a `thinking`
/// block first, since its thinking can't be turned off), parsed as the choice; nil choice when it is
/// unreadable. The usage comes back either way.
public func parseAnthropicReply(_ body: Data) -> (choice: RouterChoice?, usage: RouterUsage) {
    guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { return (nil, RouterUsage()) }
    let usage = object["usage"] as? [String: Any]
    let counts = RouterUsage(input: usage?["input_tokens"] as? Int, output: usage?["output_tokens"] as? Int,
                             speed: usage?["speed"] as? String)
    let blocks = object["content"] as? [[String: Any]] ?? []
    guard let text = blocks.first(where: { $0["type"] as? String == "text" })?["text"] as? String else { return (nil, counts) }
    return (parseRouterChoice(text), counts)
}

/// A `copilot -p` reply's choice: the text from its first `{` to its last `}`, so prose or a code
/// fence around it doesn't matter; nil when there is none or it isn't a choice.
public func parseCopilotReply(_ stdout: String) -> RouterChoice? {
    guard let start = stdout.firstIndex(of: "{"), let end = stdout.lastIndex(of: "}"), start < end else { return nil }
    return parseRouterChoice(String(stdout[start...end]))
}

// MARK: - The outcome

/// What a checked choice comes to (settled 1 and 7; specs/start-router-actions.md, settled 4).
public enum RouteOutcome: Equatable, Sendable {
    /// The tabs, all of them or those waiting or working.
    case list(RouterListState)
    case go(RouterTab)
    case inFront(RouterTab)
    case tie([RouterTab])
    case open(RouterRepo)
    /// A new coordinator tab named `name` (cleaned as Y's take), in `repo` or where Y's would open.
    case newTab(name: String, repo: RouterRepo?)
    case openChat
    case openTalk
    /// A menu command, typed into the tab in front; a /rename with its cleaned name.
    case command(String)
    case none
    /// An ID, a command or an action that wasn't in the request (logged `invalid`, said as `none`).
    case invalid
}

/// Control characters (`\r`, `\n`, tabs, escapes) dropped from a model-given /rename name before it
/// is cleaned as Start's rename is, since it is typed into the tab.
func routerRenameName(_ raw: String) -> String {
    String(String.UnicodeScalarView(raw.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }))
}

/// The choice checked against what was sent: every target must be an ID in the request, a go_to_tab
/// one or more tabs (several a tie), an open_repo exactly one repo, a new_tab none or one repo, a
/// command one on the menu, a list_tabs's state one of the three; a /rename or a new tab with no name
/// left after cleaning is `none`. `state` is ignored on every other action.
public func routeOutcome(_ choice: RouterChoice, request: RouterRequest) -> RouteOutcome {
    guard let action = RouterAction(rawValue: choice.action) else { return .invalid }
    switch action {
    case .listTabs:
        return RouterListState(rawValue: choice.state).map(RouteOutcome.list) ?? .invalid
    case .none: return .none
    case .openChat: return .openChat
    case .openTalk: return .openTalk
    case .newTab:
        let ids = Array(Set(choice.targets))
        var repo: RouterRepo?
        if !ids.isEmpty {
            guard ids.count == 1, let found = request.repos.first(where: { $0.id == ids[0] }) else { return .invalid }
            repo = found
        }
        guard let command = newTabRename(routerRenameName(choice.name)) else { return .none }
        return .newTab(name: String(command.dropFirst("/rename ".count)), repo: repo)
    case .goToTab:
        var tabs: [RouterTab] = []
        for id in choice.targets where !tabs.contains(where: { $0.id == id }) {
            guard let tab = request.tabs.first(where: { $0.id == id }) else { return .invalid }
            tabs.append(tab)
        }
        guard let first = tabs.first else { return .invalid }
        if tabs.count > 1 { return .tie(tabs) }
        return first.inFront ? .inFront(first) : .go(first)
    case .openRepo:
        let ids = Array(Set(choice.targets))
        guard ids.count == 1, let repo = request.repos.first(where: { $0.id == ids[0] }) else { return .invalid }
        return .open(repo)
    case .command:
        guard request.commands.contains(choice.command) else { return .invalid }
        guard choice.command == "/rename" else { return .command(choice.command) }
        return renameCommand(name: routerRenameName(choice.name)).map(RouteOutcome.command) ?? .none
    }
}

/// The outcome's `result` and `target` as logged (settled 10; specs/start-router-actions.md, settled
/// 6: `new` with the repo's ID as `target` when one was named, `chat`, `talk`, and `list` with `state`
/// when it isn't every tab).
public func routeLogFields(_ outcome: RouteOutcome) -> [String: Any] {
    switch outcome {
    case .list(let state): return state == .all ? ["result": "list"] : ["result": "list", "state": state.rawValue]
    case .newTab(_, let repo): return repo.map { ["result": "new", "target": $0.id] } ?? ["result": "new"]
    case .openChat: return ["result": "chat"]
    case .openTalk: return ["result": "talk"]
    case .go(let tab): return ["result": "go", "target": tab.id]
    case .inFront(let tab): return ["result": "go", "target": tab.id, "in_front": true]
    case .tie(let tabs): return ["result": "tie", "target": "tie \(tabs.count)"]
    case .open(let repo): return ["result": "open", "target": repo.id]
    case .command(let command): return ["result": "typed", "command": command]
    case .none: return ["result": "none"]
    case .invalid: return ["result": "invalid"]
    }
}

// MARK: - The Start order (settled 3 and 9, and AO-25's "open chat")

/// What a Start take's words are, by the exact tables in order: the voice switch, "open chat" and
/// "open a new talk tab" (before "open <repo>", which would take them as repos), "open <repo>" / "go to <repo>",
/// paste, close tab, a command; anything else goes to the router (which then tries the list-tabs
/// phrases and the exact tab name first). An "open <repo>" whose repo misses goes on to the router
/// too, when routing is on (va-listen's openRepo): no later table takes an "open" or "go to" take.
public enum StartStep: Equatable, Sendable {
    case voiceSwitch(Bool)
    case openChat
    case openTalk
    case openRepo(String)
    case paste
    case closeTab
    case command(String)
    case route
}

public func startStep(_ text: String, agent: Agent) -> StartStep {
    if let on = voiceSwitch(text) { return .voiceSwitch(on) }
    if isOpenChatCommand(text) { return .openChat }
    if isOpenTalkCommand(text) { return .openTalk }
    if let name = openRepoName(text) { return .openRepo(name) }
    if isPasteCommand(text) { return .paste }
    if isCloseTabCommand(text) { return .closeTab }
    if let command = slashCommand(text, agent: agent) { return .command(command) }
    return .route
}

// MARK: - The exact additions (settled 6)

/// The list-tabs phrases, instant with no call. "open tabs" is left out: openRepoName takes every
/// take starting "open", earlier in the Start order.
let listTabsPhrases: Set<String> = ["tabs", "list tabs", "list the tabs", "what tabs are open", "which tabs are open",
                                    "what tabs do i have"]
public func isListTabsCommand(_ transcript: String) -> Bool { listTabsPhrases.contains(commandPhrase(transcript)) }

/// A "go to <words>" take's words as words (commandPhrase's, after "go to" or Whisper's "goto"), or
/// nil when the take doesn't start so.
public func goToWords(_ transcript: String) -> [String]? {
    let words = commandPhrase(transcript).split(separator: " ").map(String.init)
    if words.count > 2, words[0] == "go", words[1] == "to" { return Array(words.dropFirst(2)) }
    if words.count > 1, words[0] == "goto" { return Array(words.dropFirst()) }
    return nil
}

/// The tabs whose name equals the words, by `va-tabs`'s rule (bin/va-tabs, `match`): case, spaces
/// and punctuation ignored, and "X 2" counting for X; tried as said, then without "the", "tab" and
/// "tabs". Empty for none.
public func exactTabMatch(_ words: [String], tabs: [RouterTab]) -> [RouterTab] {
    func key(_ text: String) -> [String] { commandPhrase(text).split(separator: " ").map(String.init) }
    func named(_ name: String, _ target: String) -> Bool {
        let found = key(name)
        if found.joined() == target { return true }
        return found.count > 1 && found.last!.allSatisfy(\.isNumber) && found.dropLast().joined() == target
    }
    let wanted = words.flatMap(key)
    guard !wanted.isEmpty else { return [] }
    let exact = tabs.filter { named($0.name, wanted.joined()) }
    if !exact.isEmpty { return exact }
    let filler: Set<String> = ["the", "tab", "tabs"]
    let trimmed = wanted.filter { !filler.contains($0) }
    guard !trimmed.isEmpty else { return [] }
    return tabs.filter { named($0.name, trimmed.joined()) }
}

/// An exact match's outcome: one tab goes there (or is already in front), several are a tie.
public func exactTabOutcome(_ matches: [RouterTab]) -> RouteOutcome? {
    guard let first = matches.first else { return nil }
    if matches.count > 1 { return .tie(matches) }
    return first.inFront ? .inFront(first) : .go(first)
}

// MARK: - What is said (settled 7)

/// Each tab's name, with "in <place>" only where another tab has the same name (case ignored).
func namesWithPlaces(_ tabs: [RouterTab], among all: [RouterTab]) -> [String] {
    tabs.map { tab in
        all.filter { $0.name.lowercased() == tab.name.lowercased() }.count > 1 ? "\(tab.name) in \(tab.place)" : tab.name
    }
}

/// "a", "a and b", "a, b and c".
func spokenList(_ items: [String], last: String) -> String {
    guard items.count > 1 else { return items.first ?? "" }
    return items.dropLast().joined(separator: ", ") + " \(last) " + items.last!
}

/// list_tabs: "<n> tabs: <name>, … and <name>." in Supacode's order, with places where names repeat.
public func listTabsSpeech(_ tabs: [RouterTab]) -> String {
    switch tabs.count {
    case 0: return "No tabs open."
    case 1: return "One tab: \(tabs[0].name)."
    default: return "\(tabs.count) tabs: \(spokenList(namesWithPlaces(tabs, among: tabs), last: "and"))."
    }
}

/// A tie: "<name> in <place>, or <name> in <place>?", the place only where the names are the same.
public func tieSpeech(_ tabs: [RouterTab]) -> String {
    let names = namesWithPlaces(tabs, among: tabs)
    guard names.count > 1 else { return "\(names.first ?? "")?" }
    return names.dropLast().joined(separator: ", ") + ", or " + names.last! + "?"
}

/// go_to_tab to the tab already in front.
public func alreadyOnSpeech(_ tab: RouterTab) -> String { "Already on \(tab.name)." }

/// The call failed or timed out: a retake may work, where "Not a command" says it won't.
public func routeFailedSpeech(_ text: String) -> String { "Couldn't route: \(text)" }

// MARK: - The new tab and the two lists (specs/start-router-actions.md, settled 5 and 8)

/// new_tab's line once the rename is typed, one for "start an X tab", "take me to X" with no X open
/// and "a new tab in <repo> called X" (Y's own stays "Named X.").
public func newTabOpenedSpeech(_ name: String) -> String { "Opened a new \(name) tab." }

/// va-new's arguments for the router's new tab: none (Y's path, where Y's tab would open), or
/// `--in <the repo's main worktree>` for a named repo (settled 2).
public func newTabArguments(_ repo: RouterRepo?) -> [String] { repo.map { ["--in", $0.worktree] } ?? [] }

/// The tabs waiting on Curtis, the tab in front among them: L's order on the layout with no tab in
/// front (jumpCandidates leaves the tab in front out otherwise), a waiting permission request first,
/// then a waiting summary, oldest first in each; then any other tab whose session's status is
/// `waiting` (a dialog with no spoken request), in Supacode's order. `waiting` and `requests` are L's
/// keys (waitingKeys, requestKeys), `statuses` each zmx session's agent status.
public func waitingRouterTabs(_ tabs: [RouterTab], layout: Layout, waiting: [String: Double],
                              requests: [String: Double], statuses: [String: String]) -> [RouterTab] {
    let noFront = Layout(worktrees: layout.worktrees, focusedWorktree: nil, claude: layout.claude)
    var result: [RouterTab] = []
    for candidate in jumpCandidates(noFront, waiting: waiting, requests: requests) {
        if let tab = tabs.first(where: { zmxSession(tab: $0.tab) == candidate.session }),
           !result.contains(where: { $0.id == tab.id }) { result.append(tab) }
    }
    for tab in tabs where statuses[zmxSession(tab: tab.tab)] == "waiting" && !result.contains(where: { $0.id == tab.id }) {
        result.append(tab)
    }
    return result
}

/// A working tab and its background count, the activity pass's.
public struct WorkingTab: Equatable, Sendable {
    public let tab: RouterTab
    public let background: Int
    public init(tab: RouterTab, background: Int) { self.tab = tab; self.background = background }
}

/// The tabs whose session's status is `busy`, in Supacode's order, each with its background count
/// from run/tab-activity.json (`background`, by zmx session; zero when absent).
public func workingRouterTabs(_ tabs: [RouterTab], statuses: [String: String], background: [String: Int]) -> [WorkingTab] {
    tabs.filter { statuses[zmxSession(tab: $0.tab)] == "busy" }
        .map { WorkingTab(tab: $0, background: background[zmxSession(tab: $0.tab)] ?? 0) }
}

/// The counts in run/tab-activity.json (tabActivityJSON), by zmx session; empty when unreadable.
public func tabActivityCounts(_ data: Data) -> [String: Int] {
    guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let tabs = object["tabs"] as? [String: Any] else { return [:] }
    return tabs.compactMapValues { ($0 as? [String: Any])?["background"] as? Int }
}

/// list_tabs "waiting": "<n> tabs waiting: <name>, … and <name>.", "One tab waiting: <name>." or
/// "No tabs waiting.", a name with "in <place>" where another tab of all those open has the same name.
public func waitingTabsSpeech(_ tabs: [RouterTab], among all: [RouterTab]) -> String {
    let names = namesWithPlaces(tabs, among: all)
    switch names.count {
    case 0: return "No tabs waiting."
    case 1: return "One tab waiting: \(names[0])."
    default: return "\(names.count) tabs waiting: \(spokenList(names, last: "and"))."
    }
}

/// list_tabs "working": "<n> tabs working: <name>, <name> with 2 in background … and <name>.", "One
/// tab working: <name>." or "No tabs working.", names as waitingTabsSpeech's, each with its background
/// count when it isn't zero.
public func workingTabsSpeech(_ tabs: [WorkingTab], among all: [RouterTab]) -> String {
    let names = zip(namesWithPlaces(tabs.map(\.tab), among: all), tabs).map { name, working in
        working.background > 0 ? "\(name) with \(working.background) in background" : name
    }
    switch names.count {
    case 0: return "No tabs working."
    case 1: return "One tab working: \(names[0])."
    default: return "\(names.count) tabs working: \(spokenList(names, last: "and"))."
    }
}
