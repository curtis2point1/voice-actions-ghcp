import Foundation
import Testing
@testable import VoiceCore

// Mac chat's tab, A's target (specs/archive/mac-chat.md, step 6).

@Test func aChatMarkerIsReadWithItsPidAndZmxSession() {
    let files = chatSessionFiles([
        Data(#"{"pid": 4321, "zmx": "supa-abc", "started": 1763400000}"#.utf8),
        Data(#"{"pid": 99, "zmx": "", "started": "2026-11-17T18:00:00Z"}"#.utf8),   // no ZMX_SESSION
        Data(#"{"zmx": "supa-abc"}"#.utf8),                                          // no pid
        Data(#"{"pid": "4321"}"#.utf8),                                              // not a number
        Data("not json".utf8),
        Data(),                                                                      // caught mid-write
    ])
    #expect(files.map(\.pid) == [4321, 99])
    #expect(files.map(\.session) == [ChatSession(pid: 4321, zmx: "supa-abc", started: 1763400000), ChatSession(pid: 99, zmx: "")])
}

@Test func aLiveChatMarkerUnderTheTabsZmxPidIsItsChat() {
    // supa-a: 100 → zsh 101 → va-chat 102 (the marker's pid) → java 103.
    let zmx = ["supa-a": 100]
    let parents = [100: 1, 101: 100, 102: 101, 103: 102]
    let chat = ChatSession(pid: 102, zmx: "supa-a")
    let chats = chatSessions(zmx: zmx, parents: parents, files: [(102, chat)])
    #expect(chats == ["supa-a": chat])
    #expect(aTakeTarget(session: "supa-a", agents: [:], chats: chats) == .chat(chat))
}

@Test func aChatMarkerWhosePidIsGoneIsIgnored() {
    // The wrapper was killed before its trap removed the marker.
    let zmx = ["supa-a": 100]
    let parents = [100: 1, 101: 100]
    let chats = chatSessions(zmx: zmx, parents: parents, files: [(102, ChatSession(pid: 102, zmx: "supa-a"))])
    #expect(chats.isEmpty)
    #expect(aTakeTarget(session: "supa-a", agents: [:], chats: chats) == .none)
}

@Test func aChatMarkerUnderAnotherTabIsNotThisTabs() {
    // The chat runs in supa-b; supa-a in front runs a shell. A chat outside zmx counts for no tab.
    let zmx = ["supa-a": 100, "supa-b": 200]
    let parents = [100: 1, 101: 100, 200: 1, 201: 200, 202: 201, 300: 299, 299: 1]
    let chat = ChatSession(pid: 202, zmx: "supa-b")
    let chats = chatSessions(zmx: zmx, parents: parents,
                             files: [(202, chat), (300, ChatSession(pid: 300, zmx: "supa-c"))])
    #expect(chats == ["supa-b": chat])
    #expect(aTakeTarget(session: "supa-a", agents: [:], chats: chats) == .none)
    #expect(aTakeTarget(session: "supa-b", agents: [:], chats: chats) == .chat(chat))
}

@Test func aLiveMarkerCountsOnlyForTheZmxSessionItNames() {
    // A wrapper SIGKILLed in supa-b left its marker; its pid 102 is now a process under supa-a's shell.
    let zmx = ["supa-a": 100, "supa-b": 200]
    let parents = [100: 1, 101: 100, 102: 101, 200: 1, 201: 200]
    for claim in ["supa-b", "", nil] as [String?] {
        let chats = chatSessions(zmx: zmx, parents: parents, files: [(102, ChatSession(pid: 102, zmx: claim))])
        #expect(chats.isEmpty, "zmx \(claim ?? "missing")")
        #expect(aTakeTarget(session: "supa-a", agents: [:], chats: chats) == .none)
    }
    // A stale claim nearer the zmx pid doesn't hide the tab's own live chat.
    let parents2 = [100: 1, 101: 100, 102: 101, 103: 102]
    let own = ChatSession(pid: 103, zmx: "supa-a")
    let chats = chatSessions(zmx: zmx, parents: parents2,
                             files: [(102, ChatSession(pid: 102, zmx: "supa-b")), (103, own)])
    #expect(chats == ["supa-a": own])
}

@Test func aTabWithBothAnAgentAndAChatSendsToTheAgent() {
    // claude 104 started from inside the chat's tab, or a chat started under claude's Bash tool.
    let zmx = ["supa-a": 100]
    let parents = [100: 1, 101: 100, 102: 101, 103: 102, 104: 101]
    let agent = ClaudeSession(sessionId: "s1", cwd: "/r", status: "idle")
    let agents = claudeSessions(zmx: zmx, parents: parents, files: [(104, agent)])
    let chats = chatSessions(zmx: zmx, parents: parents, files: [(102, ChatSession(pid: 102, zmx: "supa-a"))])
    #expect(aTakeTarget(session: "supa-a", agents: agents, chats: chats) == .agent(agent))
}

// The chat tab's name (specs/chat-enhancements.md, step 2, D8): the marker's "title", as bin/va-new gives it.

@Test func aChatMarkersTitleIsReadAndAnEmptyOrMissingOneIsNone() {
    let files = chatSessionFiles([
        Data(#"{"pid": 1, "zmx": "supa-a", "started": 1763400000, "title": "chat voice-actions"}"#.utf8),
        Data(#"{"pid": 2, "zmx": "supa-b", "started": 1763400000, "title": ""}"#.utf8),
        Data(#"{"pid": 3, "zmx": "supa-c", "started": 1763400000, "title": "  \n"}"#.utf8),   // blank
        Data(#"{"pid": 4, "zmx": "supa-d", "started": 1763400000}"#.utf8),                    // before step 1
        Data(#"{"pid": 5, "zmx": "supa-e", "title": 7}"#.utf8),                               // not a string
        Data(#"{"pid": 6, "zmx": "supa-f", "title": " chat voice-actions 2 "}"#.utf8),
    ])
    #expect(files.map(\.session.title) == ["chat voice-actions", nil, nil, nil, nil, "chat voice-actions 2"])
    #expect(files[0].session == ChatSession(pid: 1, zmx: "supa-a", title: "chat voice-actions", started: 1763400000))
}

@Test func aLiveChatKeepsItsMarkersTitle() {
    let zmx = ["supa-a": 100]
    let parents = [100: 1, 101: 100, 102: 101]
    let files = chatSessionFiles([Data(#"{"pid": 102, "zmx": "supa-a", "title": "chat voice-actions"}"#.utf8)])
    #expect(chatSessions(zmx: zmx, parents: parents, files: files)["supa-a"]?.title == "chat voice-actions")
}

@Test func aTabIsNamedByItsAgentTitleThenItsChatTitleThenItsPlace() {
    let worktree = Worktree(id: "%2FUsers%2Fc%2Fdev%2Fvoice-actions%2F", tabs: ["T1", "T2"], focusedTab: "T1")
    func name(_ agent: String?, _ chat: String?) -> String {
        spokenName(worktree: worktree, tab: "T2", title: tabTitle(agent: agent, chat: chat))
    }
    #expect(name("Coordinator", "chat voice-actions") == "Coordinator")
    #expect(name(nil, "chat voice-actions") == "chat voice-actions")
    #expect(name("", "chat voice-actions") == "chat voice-actions")
    #expect(name(nil, nil) == "voice actions, tab 2")
    #expect(name(nil, "") == "voice actions, tab 2")
    #expect(name("", "") == "voice actions, tab 2")
    // Landing from another worktree says the folder, then the chat's title.
    let target = NavTarget(worktree: worktree.id, tab: "T2", focusTab: false)
    #expect(navigationSpeech(worktree: worktree, target: target, title: tabTitle(agent: nil, chat: "chat voice-actions"))
            == "voice actions. chat voice-actions")
}

@Test func theRouterNamesAChatTabByItsTitle() {
    let worktree = Worktree(id: "%2FUsers%2Fc%2Fdev%2Fvoice-actions%2F", tabs: ["T1", "T2"], focusedTab: "T1")
    let layout = Layout(worktrees: [worktree], focusedWorktree: worktree.id, claude: [:])
    let request = routerRequest(layout, titles: ["T2": tabTitle(agent: nil, chat: "chat voice-actions")!],
                                repos: [], agent: .claude)
    #expect(request.tabs.map(\.name) == ["voice actions, tab 1", "chat voice-actions"])
}
