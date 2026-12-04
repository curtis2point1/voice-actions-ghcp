import Foundation
import Testing
@testable import VoiceCore

// The Start router's pure parts (specs/start-router.md, step 2), on a made-up layout and the canned
// replies in Fixtures/router/, with no network.

let aiOps = "%2FUsers%2Fc%2Fdev%2Fai-ops%2F"
let voiceActions = "%2FUsers%2Fc%2Fdev%2Fvoice-actions%2F"
let routerWorktree = "%2FUsers%2Fc%2Fdev%2Fvoice-actions%2F.claude%2Fworktrees%2Frouter-build%2F"

/// Two Coordinators in different repos, the one in voice actions in front; a worktree tab with no title.
let routerLayout = Layout(
    worktrees: [Worktree(id: aiOps, tabs: ["A1", "A2"], focusedTab: "A1"),
                Worktree(id: voiceActions, tabs: ["V1", "V2"], focusedTab: "V1"),
                Worktree(id: routerWorktree, tabs: ["W1"], focusedTab: "W1")],
    focusedWorktree: voiceActions, claude: [:])
let routerTitles = ["A1": "Coordinator", "A2": "Orchestrator", "V1": "Coordinator", "V2": "Start router"]

func sampleRequest(_ agent: Agent = .claude) -> RouterRequest {
    routerRequest(routerLayout, titles: routerTitles, repos: [aiOps, voiceActions], agent: agent)
}

func routerFixture(_ name: String) throws -> Data { Data(try fixture("router/\(name)").utf8) }

/// The outcome of an Anthropic fixture against the sample request.
func anthropicOutcome(_ name: String, _ agent: Agent = .claude) throws -> RouteOutcome? {
    try parseAnthropicReply(routerFixture(name)).choice.map { routeOutcome($0, request: sampleRequest(agent)) }
}

/// An Anthropic reply whose text block is this choice, for the menu's every command.
func anthropicBody(_ choice: [String: Any]) -> Data {
    let text = String(decoding: try! JSONSerialization.data(withJSONObject: choice), as: UTF8.self)
    return try! JSONSerialization.data(withJSONObject: ["content": [["type": "text", "text": text]]])
}

// MARK: The provider and the model

@Test func theModelFollowsTheAgentAndVA_ROUTER_MODEL() {
    // Absent: the agent's default.
    #expect(routerConfig(agent: .claude, routerModel: nil, summaryModel: "opus")
            == RouterConfig(provider: .anthropic, model: "claude-opus-5-5"))
    #expect(routerConfig(agent: .copilot, routerModel: nil, summaryModel: "gpt-6.1-terra")
            == RouterConfig(provider: .copilot, model: "gpt-6.1-terra"))
    #expect(routerConfig(agent: .copilot, routerModel: nil, summaryModel: "")
            == RouterConfig(provider: .copilot, model: "auto"))
    #expect(routerConfig(agent: .copilot, routerModel: nil, summaryModel: nil)
            == RouterConfig(provider: .copilot, model: "auto"))
    // Empty: off, in both modes.
    #expect(routerConfig(agent: .claude, routerModel: "", summaryModel: "opus") == nil)
    #expect(routerConfig(agent: .copilot, routerModel: "", summaryModel: "gpt-6.1-terra") == nil)
    // Set: that model, the provider still the agent's.
    #expect(routerConfig(agent: .claude, routerModel: "claude-sonnet-5-5", summaryModel: nil)
            == RouterConfig(provider: .anthropic, model: "claude-sonnet-5-5"))
    #expect(routerConfig(agent: .copilot, routerModel: "gpt-6.1-sol", summaryModel: "gpt-6.1-terra")
            == RouterConfig(provider: .copilot, model: "gpt-6.1-sol"))
}

@Test func theSpeedAndTheTimeoutHaveDefaults() {
    #expect(RouterSpeed(environment: nil) == .fast)
    #expect(RouterSpeed(environment: "fast") == .fast)
    #expect(RouterSpeed(environment: "standard") == .standard)
    #expect(routerTimeout(nil) == 10)
    #expect(routerTimeout("") == 10)
    #expect(routerTimeout("2.5") == 2.5)
    #expect(routerTimeout("0") == 10)
    #expect(routerTimeout("soon") == 10)
}

// MARK: What is sent

@Test func theMenuLeavesOutClearAndEndsWithRename() {
    let claude = routerCommands(.claude)
    #expect(claude == ["/copy", "/restart", "/model sonnet", "/model opus", "/model fable", "/effort low",
                       "/effort medium", "/effort high", "/effort xhigh", "/effort max", "/rename"])
    #expect(routerCommands(.copilot) == ["/copy", "/restart", "/model gpt-6.1-terra", "/model gpt-6.1-sol", "/rename"])
    for agent in Agent.allCases { #expect(!routerCommands(agent).contains("/clear")) }
}

@Test func theRequestHasEveryTabInSupacodesOrderWithItsPlace() {
    let request = sampleRequest()
    #expect(request.tabs.map(\.id) == ["t1", "t2", "t3", "t4", "t5"])
    #expect(request.tabs.map(\.name) == ["Coordinator", "Orchestrator", "Coordinator", "Start router", "router build, tab 1"])
    #expect(request.tabs.map(\.place) == ["ai ops", "ai ops", "voice actions", "voice actions",
                                          "voice actions worktree router build"])
    #expect(request.tabs.map(\.inFront) == [false, false, true, false, false])
    #expect(request.tabs[2].tab == "V1" && request.tabs[2].worktree == voiceActions)
    #expect(request.repos == [RouterRepo(id: "r1", name: "ai ops", worktree: aiOps),
                              RouterRepo(id: "r2", name: "voice actions", worktree: voiceActions)])
}

@Test func aWorktreeNoRepoHoldsIsItsOwnPlace() {
    #expect(routerPlace(worktree: "%2Ftmp%2Fscratch%2F", repos: [aiOps]) == "scratch")
    #expect(routerPlace(worktree: voiceActions, repos: [aiOps, voiceActions]) == "voice actions")
}

@Test func theUserMessageListsTabsReposCommandsAndWords() {
    let message = routerUserMessage(sampleRequest(), words: "Take me to the orchestrator.")
    #expect(message == """
    Tabs:
    t1 Coordinator, in ai ops
    t2 Orchestrator, in ai ops
    t3 Coordinator, in voice actions (in front)
    t4 Start router, in voice actions
    t5 router build, tab 1, in voice actions worktree router build

    Repos:
    r1 ai ops
    r2 voice actions

    Commands: /copy, /restart, /model sonnet, /model opus, /model fable, /effort low, /effort medium, /effort high, /effort xhigh, /effort max, /rename

    Words: Take me to the orchestrator.
    """)
}

@Test func theAnthropicBodyIsFastStructuredOutputWithNoThinking() throws {
    for agent in Agent.allCases {
        let body = anthropicRouterBody(sampleRequest(agent), words: "Go to the router.", model: "claude-opus-5-5",
                                       agent: agent, speed: .fast)
        #expect(body["model"] as? String == "claude-opus-5-5")
        #expect(body["max_tokens"] as? Int == 300)
        #expect(body["system"] as? String == routerSystemPrompt)
        #expect(body["speed"] as? String == "fast")
        #expect(body["thinking"] == nil)
        #expect(body["tools"] == nil && body["tool_choice"] == nil)
        let messages = try #require(body["messages"] as? [[String: String]])
        #expect(messages == [["role": "user", "content": routerUserMessage(sampleRequest(agent), words: "Go to the router.")]])
        let config = try #require(body["output_config"] as? [String: Any])
        #expect(config["effort"] as? String == "low")
        let format = try #require(config["format"] as? [String: Any])
        #expect(format["type"] as? String == "json_schema")
        let schema = try #require(format["schema"] as? [String: Any])
        #expect(schema["required"] as? [String] == ["action", "targets", "command", "name", "state"])
        #expect(schema["additionalProperties"] as? Bool == false)
        let properties = try #require(schema["properties"] as? [String: [String: Any]])
        #expect(properties["action"]?["enum"] as? [String] == ["list_tabs", "go_to_tab", "new_tab", "open_repo", "open_chat",
                                                               "open_talk", "command", "none"])
        #expect(properties["state"]?["type"] as? String == "string")
        #expect(properties["state"]?["enum"] as? [String] == ["", "waiting", "working"])
        #expect(properties["command"]?["enum"] as? [String] == [""] + routerCommands(agent))
        // It serializes, as the listener sends it.
        _ = try JSONSerialization.data(withJSONObject: body)
    }
}

@Test func theStandardRetryIsTheSameBodyLessSpeed() throws {
    let fast = anthropicRouterBody(sampleRequest(), words: "tabs please", model: "claude-opus-5-5", agent: .claude, speed: .fast)
    let standard = anthropicRouterBody(sampleRequest(), words: "tabs please", model: "claude-opus-5-5", agent: .claude,
                                       speed: .standard)
    #expect(standard["speed"] == nil)
    var less = fast
    less.removeValue(forKey: "speed")
    let a = try JSONSerialization.data(withJSONObject: less, options: [.sortedKeys])
    let b = try JSONSerialization.data(withJSONObject: standard, options: [.sortedKeys])
    #expect(a == b)
}

@Test func theCopilotCallIsDecisionElevensFlagsExactly() {
    let arguments = copilotRouterArguments(prompt: "PROMPT", model: "gpt-6.1-terra")
    #expect(arguments == ["-p", "PROMPT", "-s", "--no-color", "--no-ask-user", "--no-custom-instructions",
                          "--available-tools=__none__", "--disable-builtin-mcps", "--sync-session=off",
                          "--no-auto-update", "--model", "gpt-6.1-terra", "--reasoning-effort", "low"])
    for never in ["--allow-all", "--yolo", "--trust-folder", "--available-tools", "--allow-all-tools"] {
        #expect(!arguments.contains(never))
    }
    #expect(!zip(arguments, arguments.dropFirst()).contains { $0 == "--available-tools" && $1 == "" })
}

@Test func theCopilotEnvironmentDropsTheTabAndTrust() {
    let environment = copilotRouterEnvironment([
        "PATH": "/usr/bin", "HOME": "/Users/c", "ZMX_SESSION": "supa-x", "SUPACODE_TAB_ID": "T",
        "SUPACODE_WORKTREE_ID": "W", "CLAUDE_JOB_DIR": "/tmp/j", "COPILOT_ALLOW_ALL": "true", "VA_AGENT": "copilot"])
    #expect(environment == ["PATH": "/usr/bin", "HOME": "/Users/c", "VA_AGENT": "copilot", "VA_SUMMARY": "1"])
}

@Test func theCopilotPromptIsSystemThenJSONLineThenMessage() {
    let prompt = copilotRouterPrompt(sampleRequest(.copilot), words: "Go to the router.")
    #expect(prompt == routerSystemPrompt + "\n\n" + copilotRouterJSONLine + "\n\n"
            + routerUserMessage(sampleRequest(.copilot), words: "Go to the router."))
    #expect(copilotRouterJSONLine.hasPrefix("Reply with one JSON object and nothing else, no code fence: {\"action\":"))
    #expect(prompt.contains("Commands: /copy, /restart, /model gpt-6.1-terra, /model gpt-6.1-sol, /rename"))
}

// MARK: The retry

@Test func onlyAFastCallsErrorRetries() {
    #expect(routerRetries(.http(429), speed: .fast))
    #expect(routerRetries(.http(529), speed: .fast))
    #expect(routerRetries(.http(400), speed: .fast))
    #expect(routerRetries(.connection, speed: .fast))
    #expect(!routerRetries(.timeout, speed: .fast))
    #expect(!routerRetries(.reply(Data("not json".utf8)), speed: .fast))   // unreadable: no retry
    for result in [RouterCallResult.http(429), .connection, .timeout, .reply(Data())] {
        #expect(!routerRetries(result, speed: .standard))
    }
    #expect(RouterCallResult.http(429).logValue == "http 429")
}

// MARK: The call's network timings (specs/start-router-actions.md, settled 7)

@Test func aNewConnectionsTimingsSplitIntoPhases() {
    let t0 = Date(timeIntervalSince1970: 1_000)
    func at(_ ms: Double) -> Date { t0.addingTimeInterval(ms / 1000) }
    // URLSession's connect end comes after the TLS handshake: connect_ms is the TCP part alone.
    let times = RouterNetTimes(domainLookupStart: at(0), domainLookupEnd: at(1), connectStart: at(1), connectEnd: at(125),
                               secureConnectionStart: at(81), secureConnectionEnd: at(125), requestStart: at(126),
                               responseStart: at(2177), responseEnd: at(2192), reused: false, networkProtocol: "h2",
                               proxy: false)
    let fields = routerNetFields(times)
    #expect(fields["dns_ms"] as? Int == 1)
    #expect(fields["connect_ms"] as? Int == 80)
    #expect(fields["tls_ms"] as? Int == 44)
    #expect(fields["ttfb_ms"] as? Int == 2051)
    #expect(fields["body_ms"] as? Int == 15)
    #expect(fields["reused"] as? Bool == false)
    #expect(fields["protocol"] as? String == "h2")
    #expect(fields["proxy"] as? Bool == false)
    #expect(Set(fields.keys) == ["dns_ms", "connect_ms", "tls_ms", "ttfb_ms", "body_ms", "reused", "protocol", "proxy"])
}

@Test func aReusedConnectionHasOnlyTheServersTime() {
    let t0 = Date(timeIntervalSince1970: 1_000)
    let times = RouterNetTimes(requestStart: t0, responseStart: t0.addingTimeInterval(1.571),
                               responseEnd: t0.addingTimeInterval(1.576), reused: true, networkProtocol: "h2")
    let fields = routerNetFields(times)
    #expect(fields["dns_ms"] == nil && fields["connect_ms"] == nil && fields["tls_ms"] == nil)
    #expect(fields["ttfb_ms"] as? Int == 1571)
    #expect(fields["body_ms"] as? Int == 5)
    #expect(fields["reused"] as? Bool == true)
    // A plain connect (no TLS) counts to its end; no protocol name, no field.
    let plain = routerNetFields(RouterNetTimes(connectStart: t0, connectEnd: t0.addingTimeInterval(0.03)))
    #expect(plain["connect_ms"] as? Int == 30 && plain["tls_ms"] == nil && plain["protocol"] == nil)
    // It serializes, as the log line holds it.
    #expect((try? JSONSerialization.data(withJSONObject: fields)) != nil)
}

@Test func anErrorBodyStandsForItsStatus() throws {
    #expect(anthropicErrorStatus(try routerFixture("error-429.json")) == 429)
    #expect(anthropicErrorStatus(try routerFixture("tab.json")) == nil)
    #expect(anthropicErrorStatus(Data(#"{"type":"error","error":{"type":"overloaded_error"}}"#.utf8)) == 529)
    #expect(anthropicErrorStatus(Data(#"{"type":"error","error":{"type":"something_new"}}"#.utf8)) == 500)
    #expect(anthropicErrorStatus(Data("not json".utf8)) == nil)
}

// MARK: The replies

@Test func eachFixtureComesToItsOutcome() throws {
    let request = sampleRequest()
    #expect(try anthropicOutcome("tab.json") == .go(request.tabs[3]))   // after a thinking block
    #expect(try anthropicOutcome("tie.json") == .tie([request.tabs[0], request.tabs[1]]))
    #expect(try anthropicOutcome("in-front.json") == .inFront(request.tabs[2]))
    #expect(try anthropicOutcome("list.json") == .list(.all))
    #expect(try anthropicOutcome("repo.json") == .open(request.repos[0]))
    #expect(try anthropicOutcome("command.json") == .command("/model sonnet"))
    #expect(try anthropicOutcome("rename.json") == .command("/rename Router probe"))
    #expect(try anthropicOutcome("rename-empty.json") == RouteOutcome.none)
    #expect(try anthropicOutcome("none.json") == RouteOutcome.none)
    #expect(try anthropicOutcome("unknown-id.json") == .invalid)
    #expect(try anthropicOutcome("no-target.json") == .invalid)
    #expect(try anthropicOutcome("off-menu.json") == .invalid)
    #expect(try anthropicOutcome("malformed.json") == nil)
    #expect(try anthropicOutcome("error-429.json") == nil)
}

@Test func theTabInFrontIsAlreadyOn() {
    let choice = RouterChoice(action: "go_to_tab", targets: ["t3"])
    #expect(routeOutcome(choice, request: sampleRequest()) == .inFront(sampleRequest().tabs[2]))
}

@Test func theUsageComesBackWithTheChoice() throws {
    let parsed = parseAnthropicReply(try routerFixture("tab.json"))
    #expect(parsed.usage == RouterUsage(input: 1016, output: 34, speed: "fast"))
    #expect(parsed.choice == RouterChoice(action: "go_to_tab", targets: ["t4"]))
}

@Test func everyMenuCommandIsTypedAndAnyOtherIsInvalid() {
    for agent in Agent.allCases {
        for command in routerCommands(agent) where command != "/rename" {
            let body = anthropicBody(["action": "command", "targets": [String](), "command": command, "name": ""])
            let choice = parseAnthropicReply(body).choice
            #expect(choice.map { routeOutcome($0, request: sampleRequest(agent)) } == .command(command), "\(command)")
        }
    }
    // A command of the other agent's isn't on this one's menu.
    #expect(routeOutcome(RouterChoice(action: "command", command: "/effort low"), request: sampleRequest(.copilot)) == .invalid)
    #expect(routeOutcome(RouterChoice(action: "command", command: "close tab"), request: sampleRequest()) == .invalid)
    #expect(routeOutcome(RouterChoice(action: "command", command: ""), request: sampleRequest()) == .invalid)
    #expect(routeOutcome(RouterChoice(action: "switch_voice"), request: sampleRequest()) == .invalid)
}

@Test func aRenamesNameLosesControlCharacters() {
    let choice = RouterChoice(action: "command", command: "/rename", name: "Router\r\n probe\u{1B}[2J\t")
    #expect(routeOutcome(choice, request: sampleRequest()) == .command("/rename Router probe[2J"))
    #expect(routeOutcome(RouterChoice(action: "command", command: "/rename", name: "\n\r"), request: sampleRequest()) == .none)
}

@Test func aTieNeedsEveryTargetKnownAndARepoExactlyOne() {
    let request = sampleRequest()
    #expect(routeOutcome(RouterChoice(action: "go_to_tab", targets: ["t1", "t99"]), request: request) == .invalid)
    #expect(routeOutcome(RouterChoice(action: "go_to_tab", targets: ["t4", "t4"]), request: request) == .go(request.tabs[3]))
    #expect(routeOutcome(RouterChoice(action: "open_repo", targets: ["r1", "r2"]), request: request) == .invalid)
    #expect(routeOutcome(RouterChoice(action: "open_repo", targets: ["t1"]), request: request) == .invalid)
    #expect(routeOutcome(RouterChoice(action: "go_to_tab", targets: ["r1"]), request: request) == .invalid)
}

@Test func copilotTextRepliesAreReadFromBraceToBrace() throws {
    #expect(parseCopilotReply(try fixture("router/copilot-bare.txt")) == RouterChoice(action: "go_to_tab", targets: ["t4"]))
    #expect(parseCopilotReply(try fixture("router/copilot-fence.txt")) == RouterChoice(action: "open_repo", targets: ["r1"]))
    #expect(parseCopilotReply(try fixture("router/copilot-prose.txt"))
            == RouterChoice(action: "command", command: "/model gpt-6.1-terra"))
    #expect(parseCopilotReply(try fixture("router/copilot-no-json.txt")) == nil)
    #expect(parseCopilotReply(try fixture("router/copilot-empty.txt")) == nil)
    #expect(parseCopilotReply("}{") == nil)
    // Missing fields are empty; a targets that isn't a list is unreadable.
    #expect(parseCopilotReply(#"{"action":"list_tabs"}"#) == RouterChoice(action: "list_tabs"))
    #expect(parseCopilotReply(#"{"action":"go_to_tab","targets":"t1"}"#) == nil)
    let prose = try #require(parseCopilotReply(try fixture("router/copilot-prose.txt")))
    #expect(routeOutcome(prose, request: sampleRequest(.copilot)) == .command("/model gpt-6.1-terra"))
}

// MARK: The Start order

@Test func openTalkIsTakenBeforeOpenRepoAndNeverRouted() {
    // specs/talk-mode.md, step 9: "open a new talk tab" never reaches the repo match or the router.
    for agent in Agent.allCases {
        for phrase in ["Open a new talk tab.", "open talk tab", "OpenTalk tab.", "Start a talk tab.", "New talk tab."] {
            #expect(startStep(phrase, agent: agent) == .openTalk, "\(phrase)")
        }
        #expect(startStep("Open chat.", agent: agent) == .openChat)
        #expect(startStep("Open arch install.", agent: agent) == .openRepo("archinstall"))
        #expect(!routerCommands(agent).contains { $0.contains("talk") })
    }
}

@Test func openChatIsTakenFirstAndNeverRouted() {
    // Settled 11: AO-25's "open chat" is checked before "open <repo>", which would take it as the repo
    // "chat", so it never reaches the repo match or the router.
    for agent in Agent.allCases {
        for phrase in ["Open chat.", "open a new chat", "Open Mac chat", "OpenChat.", "Start a chat.", "new chat"]
        where isOpenChatCommand(phrase) {
            #expect(startStep(phrase, agent: agent) == .openChat, "\(phrase)")
        }
        #expect(startStep("Open chat.", agent: agent) == .openChat)
        // Nor is it on the router's menu, so a routed take can't type it into a tab.
        #expect(!routerCommands(agent).contains { $0.contains("chat") })
    }
    #expect(!isListTabsCommand("open chat") && goToWords("open chat") == nil)
    // "Go to chat" is still a repo's (AO-25), and a repo miss then goes on.
    #expect(startStep("Go to chat.", agent: .claude) == .openRepo("chat"))
}

@Test func theStartOrderKeepsTheExactTablesFirst() {
    #expect(startStep("Voice on.", agent: .claude) == .voiceSwitch(true))
    #expect(startStep("Open arch install.", agent: .claude) == .openRepo("archinstall"))
    #expect(startStep("Go to coordinator.", agent: .claude) == .openRepo("coordinator"))
    #expect(startStep("Paste that.", agent: .claude) == .paste)
    #expect(startStep("Close tab.", agent: .claude) == .closeTab)
    #expect(startStep("Clear.", agent: .claude) == .command("/clear"))
    #expect(startStep("Use Sonnet.", agent: .claude) == .command("/model sonnet"))
    #expect(startStep("Use terra.", agent: .copilot) == .command("/model gpt-6.1-terra"))
    for words in ["Take me to the orchestrator.", "What tabs are open?", "Close tap.", "What time is it?", ""] {
        #expect(startStep(words, agent: .claude) == .route, "\(words)")
    }
}

// MARK: The exact additions

@Test func theListTabsPhrasesAreExact() {
    for phrase in ["Tabs.", "List tabs.", "list the tabs", "What tabs are open?", "Which tabs are open?", "What tabs do I have?"] {
        #expect(isListTabsCommand(phrase), "\(phrase)")
    }
    for phrase in ["open tabs", "Which tabs have I got?", "tab", "list"] { #expect(!isListTabsCommand(phrase), "\(phrase)") }
    // No exact table claims them first.
    for phrase in ["tabs", "list tabs", "what tabs are open"] {
        #expect(slashCommand(phrase) == nil && openRepoName(phrase) == nil && voiceSwitch(phrase) == nil)
        #expect(!isPasteCommand(phrase) && !isCloseTabCommand(phrase))
    }
}

@Test func goToWordsAreTheTakeAfterGoTo() {
    #expect(goToWords("Go to the orchestrator.") == ["the", "orchestrator"])
    #expect(goToWords("Goto Start router") == ["start", "router"])
    #expect(goToWords("Go to.") == nil)
    #expect(goToWords("Open coordinator") == nil)
    #expect(goToWords("Take me to the orchestrator") == nil)
}

@Test func anExactTabNameGoesAtOnce() {
    let tabs = sampleRequest().tabs
    #expect(exactTabMatch(["orchestrator"], tabs: tabs) == [tabs[1]])
    #expect(exactTabMatch(["the", "orchestrator", "tab"], tabs: tabs) == [tabs[1]])
    #expect(exactTabMatch(["start", "router"], tabs: tabs) == [tabs[3]])
    #expect(exactTabMatch(["startrouter"], tabs: tabs) == [tabs[3]])
    #expect(exactTabMatch(["coordinator"], tabs: tabs) == [tabs[0], tabs[2]])   // a tie
    #expect(exactTabMatch(["router"], tabs: tabs).isEmpty)                      // holds a word, isn't equal: the router's
    #expect(exactTabMatch(["the"], tabs: tabs).isEmpty)
    // "X 2" counts for X.
    let numbered = [RouterTab(id: "t1", name: "Coordinator 2", place: "ai ops", inFront: false, worktree: aiOps, tab: "A1")]
    #expect(exactTabMatch(["coordinator"], tabs: numbered) == numbered)
    #expect(exactTabOutcome([tabs[1]]) == .go(tabs[1]))
    #expect(exactTabOutcome([tabs[2]]) == .inFront(tabs[2]))
    #expect(exactTabOutcome([tabs[0], tabs[2]]) == .tie([tabs[0], tabs[2]]))
    #expect(exactTabOutcome([]) == nil)
}

// MARK: What is said

@Test func everyOutcomeHasItsLine() {
    let tabs = sampleRequest().tabs
    #expect(listTabsSpeech(tabs) == "5 tabs: Coordinator in ai ops, Orchestrator, Coordinator in voice actions, "
            + "Start router and router build, tab 1.")
    #expect(listTabsSpeech([tabs[1]]) == "One tab: Orchestrator.")
    #expect(listTabsSpeech([]) == "No tabs open.")
    #expect(listTabsSpeech([tabs[1], tabs[3]]) == "2 tabs: Orchestrator and Start router.")
    #expect(tieSpeech([tabs[0], tabs[2]]) == "Coordinator in ai ops, or Coordinator in voice actions?")
    #expect(tieSpeech([tabs[3], tabs[4]]) == "Start router, or router build, tab 1?")
    #expect(tieSpeech([tabs[0], tabs[2], tabs[3]]) == "Coordinator in ai ops, Coordinator in voice actions, or Start router?")
    let second = RouterTab(id: "t9", name: "Coordinator 2", place: "ai ops", inFront: false, worktree: aiOps, tab: "A9")
    #expect(tieSpeech([tabs[0], second]) == "Coordinator, or Coordinator 2?")
    #expect(alreadyOnSpeech(tabs[2]) == "Already on Coordinator.")
    #expect(routeFailedSpeech("Take me home.") == "Couldn't route: Take me home.")
    #expect(notACommandSpeech("What time is it?") == "Not a command: What time is it?")
    #expect(slashCommandSpeech("/model sonnet") == "Model: Sonnet")
    #expect(slashCommandSpeech("/rename Router probe") == "Renamed to Router probe")
}

@Test func eachOutcomeLogsItsResult() {
    let tabs = sampleRequest().tabs
    #expect(routeLogFields(.list(.all))["result"] as? String == "list")
    #expect(routeLogFields(.list(.all))["state"] == nil)
    #expect(routeLogFields(.go(tabs[1]))["target"] as? String == "t2")
    #expect(routeLogFields(.tie([tabs[0], tabs[2]]))["target"] as? String == "tie 2")
    #expect(routeLogFields(.open(sampleRequest().repos[0]))["result"] as? String == "open")
    #expect(routeLogFields(.command("/copy"))["result"] as? String == "typed")
    #expect(routeLogFields(.none)["result"] as? String == "none")
    #expect(routeLogFields(.invalid)["result"] as? String == "invalid")
}

// MARK: The new actions (specs/start-router-actions.md)

@Test func thePromptAndJSONLineAreSettledThreesExactly() {
    #expect(routerSystemPrompt == """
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
    """)
    #expect(copilotRouterJSONLine == #"Reply with one JSON object and nothing else, no code fence: {"action": one of list_tabs, go_to_tab, new_tab, open_repo, open_chat, open_talk, command, none; "targets": an array of ids (empty unless go_to_tab, new_tab or open_repo); "command": one of the commands listed, or "" unless the action is command; "name": the name for new_tab or /rename, or ""; "state": "waiting", "working" or "", for list_tabs only.}"#)
    // Every action in the enum is in the prompt and the JSON line.
    for action in RouterAction.allCases {
        #expect(routerSystemPrompt.contains("- \(action.rawValue):") && copilotRouterJSONLine.contains(action.rawValue))
    }
}

@Test func eachNewFixtureComesToItsOutcome() throws {
    let request = sampleRequest()
    #expect(try anthropicOutcome("new-tab.json") == .newTab(name: "Orchestrator", repo: nil))
    #expect(try anthropicOutcome("new-tab-repo.json") == .newTab(name: "texts", repo: request.repos[0]))
    #expect(try anthropicOutcome("new-tab-empty.json") == RouteOutcome.none)
    #expect(try anthropicOutcome("new-tab-tab-target.json") == .invalid)
    #expect(try anthropicOutcome("new-tab-two-repos.json") == .invalid)
    #expect(try anthropicOutcome("open-chat.json") == .openChat)
    #expect(try anthropicOutcome("open-talk.json") == .openTalk)
    #expect(try anthropicOutcome("list-waiting.json") == .list(.waiting))
    #expect(try anthropicOutcome("list-working.json") == .list(.working))
    #expect(try anthropicOutcome("list-unknown-state.json") == .invalid)
    // The same in Copilot mode, from its text replies; one with no state is every tab.
    let copilot = sampleRequest(.copilot)
    func copilotOutcome(_ name: String) throws -> RouteOutcome? {
        parseCopilotReply(try fixture("router/\(name)")).map { routeOutcome($0, request: copilot) }
    }
    #expect(try copilotOutcome("copilot-new-tab.txt") == .newTab(name: "Orchestrator", repo: nil))
    #expect(try copilotOutcome("copilot-new-tab-repo.txt") == .newTab(name: "texts", repo: copilot.repos[0]))
    #expect(try copilotOutcome("copilot-open-chat.txt") == .openChat)
    #expect(try copilotOutcome("copilot-open-talk.txt") == .openTalk)
    #expect(try copilotOutcome("copilot-list-waiting.txt") == .list(.waiting))
    #expect(try copilotOutcome("copilot-list-working.txt") == .list(.working))
    #expect(try copilotOutcome("copilot-list-no-state.txt") == .list(.all))
    // An Anthropic body read as Copilot's text is no choice.
    #expect(parseCopilotReply(try fixture("router/new-tab.json")).map { routeOutcome($0, request: copilot) } != .newTab(name: "Orchestrator", repo: nil))
}

@Test func theStateIsReadAndOnlyListTabsUsesIt() throws {
    #expect(parseRouterChoice(#"{"action":"list_tabs","state":"waiting"}"#) == RouterChoice(action: "list_tabs", state: "waiting"))
    #expect(parseRouterChoice(#"{"action":"list_tabs","state":null}"#) == RouterChoice(action: "list_tabs"))
    let request = sampleRequest()
    // A state that isn't a string: invalid on list_tabs, ignored on any other action.
    let numbered = try #require(parseRouterChoice(#"{"action":"list_tabs","state":3}"#))
    #expect(routeOutcome(numbered, request: request) == .invalid)
    let chat = try #require(parseRouterChoice(#"{"action":"open_chat","state":["x"]}"#))
    #expect(routeOutcome(chat, request: request) == .openChat)
    #expect(routeOutcome(RouterChoice(action: "open_chat", state: "busy"), request: request) == .openChat)
    #expect(routeOutcome(RouterChoice(action: "go_to_tab", targets: ["t2"], state: "waiting"), request: request)
            == .go(request.tabs[1]))
    #expect(routeOutcome(RouterChoice(action: "list_tabs", state: "Waiting"), request: request) == .invalid)
}

@Test func aNewTabsNameIsCleanedAndItsTargetMustBeOneRepo() {
    let request = sampleRequest()
    #expect(routeOutcome(RouterChoice(action: "new_tab", name: "release notes."), request: request)
            == .newTab(name: "release notes", repo: nil))
    #expect(routeOutcome(RouterChoice(action: "new_tab", name: "Release\r\nnotes\u{1B}"), request: request)
            == .newTab(name: "Releasenotes", repo: nil))
    #expect(routeOutcome(RouterChoice(action: "new_tab", name: "\"Orchestrator\""), request: request)
            == .newTab(name: "Orchestrator", repo: nil))
    #expect(routeOutcome(RouterChoice(action: "new_tab", name: ""), request: request) == RouteOutcome.none)
    #expect(routeOutcome(RouterChoice(action: "new_tab", targets: ["r2", "r2"], name: "texts"), request: request)
            == .newTab(name: "texts", repo: request.repos[1]))
    #expect(routeOutcome(RouterChoice(action: "new_tab", targets: ["r9"], name: "texts"), request: request) == .invalid)
    // A bad target is invalid before an empty name is none.
    #expect(routeOutcome(RouterChoice(action: "new_tab", targets: ["t1"], name: ""), request: request) == .invalid)
}

@Test func theNewOutcomesLogTheirResults() {
    let repo = sampleRequest().repos[0]
    #expect(routeLogFields(.newTab(name: "texts", repo: repo)) as NSDictionary == ["result": "new", "target": "r1"])
    #expect(routeLogFields(.newTab(name: "Orchestrator", repo: nil)) as NSDictionary == ["result": "new"])
    #expect(routeLogFields(.openChat) as NSDictionary == ["result": "chat"])
    #expect(routeLogFields(.openTalk) as NSDictionary == ["result": "talk"])
    #expect(routeLogFields(.list(.waiting)) as NSDictionary == ["result": "list", "state": "waiting"])
    #expect(routeLogFields(.list(.working)) as NSDictionary == ["result": "list", "state": "working"])
}

@Test func theNewTabsLineNamesIt() {
    #expect(newTabOpenedSpeech("Orchestrator") == "Opened a new Orchestrator tab.")
    #expect(newTabOpenedSpeech("release notes") == "Opened a new release notes tab.")
    // va-new's arguments: Y's path, or --in the repo's main worktree.
    #expect(newTabArguments(nil) == [])
    #expect(newTabArguments(sampleRequest().repos[0]) == ["--in", aiOps])
}

/// The sample layout's sessions: V1 (t3) is in front.
let a1 = zmxSession(tab: "A1"), a2 = zmxSession(tab: "A2"), v1 = zmxSession(tab: "V1"), v2 = zmxSession(tab: "V2"),
    w1 = zmxSession(tab: "W1")

@Test func theWaitingListIsLsOrderWithTheTabInFrontThenDialogs() {
    let request = sampleRequest()
    let tabs = request.tabs
    // A request in the Start router (t4), summaries in ai ops' Orchestrator (t2, newer) and the tab in
    // front (t3, older), and a dialog with no spoken request in the worktree tab (t5).
    let waiting = [a2: 300.0, v1: 100.0]
    let requests = [v2: 200.0]
    let statuses = [w1: "waiting", a1: "busy", v1: "idle"]
    let listed = waitingRouterTabs(tabs, layout: routerLayout, waiting: waiting, requests: requests, statuses: statuses)
    #expect(listed.map(\.id) == ["t4", "t3", "t2", "t5"])
    // The tab in front is listed even when it is the only one.
    #expect(waitingRouterTabs(tabs, layout: routerLayout, waiting: [v1: 1], requests: [:], statuses: [:]).map(\.id) == ["t3"])
    // A tab both waiting and on a dialog is listed once.
    #expect(waitingRouterTabs(tabs, layout: routerLayout, waiting: [:], requests: [w1: 5], statuses: [w1: "waiting"])
            .map(\.id) == ["t5"])
    #expect(waitingRouterTabs(tabs, layout: routerLayout, waiting: [:], requests: [:], statuses: [a1: "busy"]).isEmpty)
}

@Test func theWorkingListIsBusyTabsWithTheirCounts() {
    let tabs = sampleRequest().tabs
    let working = workingRouterTabs(tabs, statuses: [a1: "busy", v2: "busy", w1: "waiting", v1: "idle"],
                                    background: [v2: 2, a2: 4])
    #expect(working == [WorkingTab(tab: tabs[0], background: 0), WorkingTab(tab: tabs[3], background: 2)])
    #expect(workingRouterTabs(tabs, statuses: [:], background: [v2: 2]).isEmpty)
}

@Test func theActivityFilesCountsAreRead() {
    let data = tabActivityJSON(at: 1_000, counts: [v2: 2, a1: 0])
    #expect(tabActivityCounts(data) == [v2: 2, a1: 0])
    #expect(tabActivityCounts(Data("not json".utf8)).isEmpty)
    #expect(tabActivityCounts(Data(#"{"at": 1}"#.utf8)).isEmpty)
}

@Test func theTwoListsAreSaid() {
    let tabs = sampleRequest().tabs
    #expect(waitingTabsSpeech([], among: tabs) == "No tabs waiting.")
    #expect(waitingTabsSpeech([tabs[1]], among: tabs) == "One tab waiting: Orchestrator.")
    #expect(waitingTabsSpeech([tabs[3], tabs[1]], among: tabs) == "2 tabs waiting: Start router and Orchestrator.")
    // A name another open tab shares has its place, even when only one of them is listed.
    #expect(waitingTabsSpeech([tabs[2]], among: tabs) == "One tab waiting: Coordinator in voice actions.")
    #expect(waitingTabsSpeech([tabs[3], tabs[0], tabs[2]], among: tabs)
            == "3 tabs waiting: Start router, Coordinator in ai ops and Coordinator in voice actions.")
    #expect(workingTabsSpeech([], among: tabs) == "No tabs working.")
    #expect(workingTabsSpeech([WorkingTab(tab: tabs[1], background: 0)], among: tabs) == "One tab working: Orchestrator.")
    #expect(workingTabsSpeech([WorkingTab(tab: tabs[3], background: 1)], among: tabs)
            == "One tab working: Start router with 1 in background.")
    #expect(workingTabsSpeech([WorkingTab(tab: tabs[0], background: 0), WorkingTab(tab: tabs[3], background: 2),
                               WorkingTab(tab: tabs[2], background: 0)], among: tabs)
            == "3 tabs working: Coordinator in ai ops, Start router with 2 in background and Coordinator in voice actions.")
}
