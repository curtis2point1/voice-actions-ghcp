import Foundation

// D-pad left and right go round every Supacode tab, in every worktree, in the order each was last in
// front (Curtis, 2026-11-14): right from the last tab in front toward the oldest, left the other way,
// each round every tab before any repeats, with no time limit, so a tab can be worked on between
// presses. Supacode records no last-focused time, so va-listen looks at the tab in front once a
// second (`TabHistory.observe`), keeps the list in run/recent-tabs.json, and focuses the tab a press
// returns (`TabHistory.press`). A walk's order is fixed at its first press and lasts until something
// other than the D-pad changes the tab in front; the next press starts a walk from the list as it is.
//
// Until 2026-11-14, 13:56 a walk also ended 3 s (then 10 s) after its last press, as letting go of
// Alt does. In Mac mode the tab's name finished on the phone 3 to 5 s after each press and Curtis
// pressed again 4 to 11 s after the last, so every press started a new walk and right only went back
// and forth between the last two tabs.

/// How often the listener looks at the tab in front (`supacode tab list --focused`, about 10 ms).
public let recentTabsPollInterval = 1.0

/// A tab and the worktree that holds it: one place in a walk.
public struct TabStop: Equatable, Sendable {
    public let worktree: String
    public let tab: String
    public init(worktree: String, tab: String) {
        self.worktree = worktree; self.tab = tab
    }
}

/// The order a walk steps through, frozen at its first press: the recent tabs still in the layout,
/// most recent first, then the layout's tabs never seen in front, in layout order (worktree list
/// order, then tab order), with the tab in front moved to the start. Tab IDs match by their session.
public func walkOrder(_ layout: Layout, recent: [String]) -> [TabStop] {
    var inLayout: [String: TabStop] = [:]
    var layoutOrder: [TabStop] = []
    for worktree in layout.worktrees {
        for tab in worktree.tabs where inLayout[zmxSession(tab: tab)] == nil {
            let stop = TabStop(worktree: worktree.id, tab: tab)
            inLayout[zmxSession(tab: tab)] = stop
            layoutOrder.append(stop)
        }
    }
    var placed = Set<String>()
    var order: [TabStop] = []
    for tab in recent {
        let session = zmxSession(tab: tab)
        if let stop = inLayout[session], placed.insert(session).inserted { order.append(stop) }
    }
    for stop in layoutOrder where placed.insert(zmxSession(tab: stop.tab)).inserted { order.append(stop) }
    if let front = layout.frontTab.map({ zmxSession(tab: $0) }),
       let index = order.firstIndex(where: { zmxSession(tab: $0.tab) == front }) {
        order.insert(order.remove(at: index), at: 0)
    }
    return order
}

/// A run of left and right presses: the order frozen at its first press, the position the last press
/// landed on, and how many presses it has had.
public struct TabWalk: Equatable, Sendable {
    public let order: [TabStop]
    public let position: Int
    public let presses: Int

    /// The tab the last press landed on.
    public var stop: TabStop { order[position] }

    /// Whether the next press continues this walk: Supacode's tab in front (`supacode tab list
    /// --focused`) is still the one the last press landed on, however long ago that was. Anything else
    /// moving the focus (the mouse, L, Y's new tab, a closed tab) ends it.
    public func continues(focusedTab: String?) -> Bool {
        guard let focusedTab else { return false }
        return zmxSession(tab: focusedTab) == zmxSession(tab: stop.tab)
    }
}

/// The tabs seen in front, most recent first (`recent`, run/recent-tabs.json), and the walk in
/// progress, if any. The listener keeps one, on its `navigation` queue.
public struct TabHistory: Equatable, Sendable {
    public var recent: [String]
    public private(set) var walk: TabWalk?

    public init(recent: [String] = []) {
        self.recent = recent
    }

    /// The once-a-second look at the tab in front: it moves to the front of `recent`. While a walk is
    /// in progress (its tab still in front) it records nothing, so the walk's own moves don't reorder
    /// the list; once something else has moved the focus, the tab the walk stopped on is recorded
    /// first, then this one.
    public mutating func observe(focusedTab: String) {
        if let walk {
            if walk.continues(focusedTab: focusedTab) { return }
            endWalk()
        }
        record(focusedTab)
    }

    /// A left or right press: where it goes, or nil with fewer than two tabs (nowhere to go). With a
    /// walk in progress it steps one place along the walk's order, right +1 and left −1, wrapping, so
    /// each direction goes round every tab before any repeats and the other goes back the way it came.
    /// Otherwise it starts a walk: the tab in front is recorded (the poll can lag a second behind) and
    /// the order frozen (`walkOrder`); right goes to position 1, the last tab in front before this
    /// one, and left to the last, the oldest. With no tab in front, right goes to position 0. The
    /// target focuses only its tab when it is in the worktree in front (`focusTab`), and its
    /// worktree first when it is in another.
    public mutating func press(_ direction: Direction, layout: Layout, focusedTab: String?) -> NavTarget? {
        guard direction == .left || direction == .right else { return nil }
        let delta = direction == .right ? 1 : -1
        if let walk, walk.continues(focusedTab: focusedTab) {
            let next = TabWalk(order: walk.order, position: wrapStep(count: walk.order.count, from: walk.position, by: delta),
                               presses: walk.presses + 1)
            self.walk = next
            return NavTarget(worktree: next.stop.worktree, tab: next.stop.tab, focusTab: next.stop.worktree == walk.stop.worktree)
        }
        endWalk()
        if let front = layout.frontTab { record(front) }
        let order = walkOrder(layout, recent: recent)
        guard order.count >= 2 else { return nil }
        let fromFront = layout.frontTab.map { zmxSession(tab: $0) } == zmxSession(tab: order[0].tab)
        let position = fromFront ? wrapStep(count: order.count, from: 0, by: delta) : (direction == .right ? 0 : order.count - 1)
        let started = TabWalk(order: order, position: position, presses: 1)
        walk = started
        return NavTarget(worktree: started.stop.worktree, tab: started.stop.tab,
                         focusTab: started.stop.worktree == layout.focusedWorktree)
    }

    /// Forgets the walk without recording where it stopped: for a press whose focus failed, so a tab
    /// that never came to the front isn't recorded.
    public mutating func dropWalk() {
        walk = nil
    }

    /// Drops the tabs no longer in `layout` (closed ones), from the list and from the walk's order,
    /// when a press has read it from Supacode, so a walk that lasts for hours skips a tab closed
    /// meanwhile. A walk whose own tab closed ends unrecorded, and one left with fewer than two tabs
    /// ends. A layout with no worktrees (Supacode not answering) drops nothing.
    public mutating func prune(to layout: Layout) {
        guard !layout.worktrees.isEmpty else { return }
        let open = Set(layout.worktrees.flatMap(\.tabs).map { zmxSession(tab: $0) })
        recent.removeAll { !open.contains(zmxSession(tab: $0)) }
        guard let walk else { return }
        let order = walk.order.filter { open.contains(zmxSession(tab: $0.tab)) }
        let stop = zmxSession(tab: walk.stop.tab)
        guard let position = order.firstIndex(where: { zmxSession(tab: $0.tab) == stop }) else { return dropWalk() }
        guard order.count >= 2 else { return endWalk() }
        self.walk = TabWalk(order: order, position: position, presses: walk.presses)
    }

    /// Moves `tab` to the front of `recent`.
    mutating func record(_ tab: String) {
        let session = zmxSession(tab: tab)
        recent.removeAll { zmxSession(tab: $0) == session }
        recent.insert(tab, at: 0)
    }

    /// Ends the walk, recording the tab it stopped on.
    private mutating func endWalk() {
        if let walk { record(walk.stop.tab) }
        walk = nil
    }
}

/// run/recent-tabs.json: the tab IDs, most recent first, as a JSON array.
public func recentTabsJSON(_ tabs: [String]) -> Data {
    ((try? JSONSerialization.data(withJSONObject: tabs)) ?? Data("[]".utf8)) + Data("\n".utf8)
}

/// The tab IDs in run/recent-tabs.json, or none when it is missing or isn't an array of strings.
public func parseRecentTabs(_ data: Data?) -> [String] {
    guard let data, let tabs = (try? JSONSerialization.jsonObject(with: data)) as? [String] else { return [] }
    return tabs.filter { !$0.isEmpty }
}
