import Foundation

// Mac chat's tab (specs/archive/mac-chat.md, step 6, F1): a Supacode tab running bin/va-chat rather than an
// agent. A's take goes to it as to an agent's tab, with no dialog to refuse on. The wrapper marks
// itself with run/chat/<its pid>.json, {"pid": …, "zmx": "$ZMX_SESSION", "started": …, "title": …}, while
// it runs. The title is its tab's, as bin/va-new gave it ("chat voice-actions", specs/chat-enhancements.md
// step 1), and names a tab with no agent session (tabTitle; D8).

/// One run/chat/<pid>.json: the chat wrapper's process, the zmx session it says it runs in, its
/// tab's title (nil when the marker has none, or an empty one), when it started (epoch seconds, for
/// chat mode's newest chat, chatModeChat) and its control socket's path (`sock`, decision 6 of
/// specs/desk-chat-mode.md; nil for a chat built before ChatControl, which then answers no control).
public struct ChatSession: Equatable, Sendable {
    public let pid: Int
    public let zmx: String?
    public let title: String?
    public let started: Double?
    public let sock: String?
    public init(pid: Int, zmx: String? = nil, title: String? = nil, started: Double? = nil, sock: String? = nil) {
        self.pid = pid; self.zmx = zmx; self.title = title; self.started = started; self.sock = sock
    }
}

/// The markers' contents, each read whole; one that isn't JSON or has no integer pid is skipped.
/// Keys it doesn't know are ignored; a `title` or `sock` that isn't a string, or is blank, counts as
/// none, and so does a `started` that isn't a number.
public func chatSessionFiles(_ contents: [Data]) -> [(pid: Int, session: ChatSession)] {
    func text(_ value: Any?) -> String? {
        let trimmed = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed?.isEmpty == false ? trimmed : nil
    }
    return contents.compactMap { data in
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pid = object["pid"] as? Int else { return nil }
        // JSONSerialization gives a JSON number as NSNumber, which a Bool also is: only a number counts.
        let started = (object["started"] as? NSNumber).flatMap { CFGetTypeID($0) == CFBooleanGetTypeID() ? nil : $0.doubleValue }
        return (pid, ChatSession(pid: pid, zmx: object["zmx"] as? String, title: text(object["title"]),
                                 started: started, sock: text(object["sock"])))
    }
}

/// The live chat tabs by zmx session: each marker whose pid still runs and descends from a zmx
/// session's pid, by claudeSessions' walk, and whose own `zmx` names that same session. A marker whose
/// pid is gone is stale and ignored. So is one whose pid now runs under another tab, or with no `zmx`:
/// a wrapper killed before its trap leaves its marker, and a reused pid must not make a shell's tab a
/// chat that A types into.
public func chatSessions(zmx: [String: Int], parents: [Int: Int],
                         files: [(pid: Int, session: ChatSession)]) -> [String: ChatSession] {
    var result: [String: ChatSession] = [:]
    for name in Set(files.compactMap(\.session.zmx)) where !name.isEmpty {
        let claimed = files.filter { $0.session.zmx == name }.map { (pid: $0.pid, value: $0.session) }
        if let chat = nearestUnderZmx(zmx: zmx, parents: parents, files: claimed)[name] { result[name] = chat }
    }
    return result
}

/// Where A's take goes in the tab in front: its agent session, which wins when the tab has both,
/// else its chat, else nowhere ("No Claude session in this tab.").
public enum ATakeTarget: Equatable, Sendable {
    case agent(ClaudeSession)
    case chat(ChatSession)
    case none
}

public func aTakeTarget(session: String, agents: [String: ClaudeSession],
                        chats: [String: ChatSession]) -> ATakeTarget {
    if let agent = agents[session] { return .agent(agent) }
    if let chat = chats[session] { return .chat(chat) }
    return .none
}
