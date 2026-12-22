import Foundation

extension AppStore {
    /// recentSessions returns up to `limit` recent terminal session ids in the navigation scope, newest first, for
    /// the `dashboard --mru` grid. Page sessions are dropped before the limit: counted, they would leave it short.
    public func recentSessions(limit: Int) -> [UUID] {
        let terminals = navigableSessions.filter { $0.content == .terminal }
        return sessionRecency.top(limit, in: Set(terminals.map(\.id)))
    }

    /// The recent-session navigation candidates shared by the title-bar popover and Dock menu: most-recent
    /// first, limited to the visible navigation scope, with the current session removed (selecting it would
    /// not navigate anywhere).
    public func navigableRecentSessions(limit: Int) -> [UUID] {
        var valid = Set(navigableSessions.map(\.id))
        if let activeID = activeSession?.id { valid.remove(activeID) }
        return sessionRecency.top(limit, in: valid)
    }

    /// Where the Ctrl-Tab switcher starts in a recency order: 1 when the order LEADS with the current
    /// session, 0 when it does not — the state a recency dwell creates, the current selection not yet
    /// recorded. Hardcoding 1 there skips the session the switcher exists to reach. Nil when the order holds
    /// nothing to switch to.
    public func switcherStartIndex(in order: [UUID]) -> Int? {
        let start = order.first == selectedSessionID ? 1 : 0
        return order.count > start ? start : nil
    }

    /// `navigableRecentSessions(limit:)` shaped for the control tree's `sessionRecency`. Passing the stack's
    /// own bound leaves the wire list UNCAPPED, unlike the popover's `SessionSwitcher.maxCandidates`, so a
    /// consumer picks its own count.
    func controlSessionRecency() -> [String]? {
        let ids = navigableRecentSessions(limit: sessionRecency.limit).map(\.uuidString)
        return ids.isEmpty ? nil : ids
    }
}
