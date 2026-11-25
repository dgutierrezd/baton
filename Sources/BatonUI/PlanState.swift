import BatonCore
import Foundation

/// Everything the popover shows, as plain values (the app maps its model into this).
public struct PlanState {
    public var plan: Plan
    public var lastRefresh: Date?
    public var refreshing: Bool
    public var githubError: String?
    public var jiraError: String?
    public var jiraConfigured: Bool
    public var actionMessage: String?
    /// Jira transitions loaded for tickets being moved.
    public var transitions: [String: [JiraTransition]]
    /// True when "My tickets" uses the default statuses (To Do + In Progress) rather than a chosen set.
    public var jiraStatusesAreDefault: Bool
    /// Reference time for ages (injectable for previews).
    public var now: Date

    public init(plan: Plan = Plan(), lastRefresh: Date? = nil, refreshing: Bool = false, githubError: String? = nil,
                jiraError: String? = nil, jiraConfigured: Bool = true, actionMessage: String? = nil,
                transitions: [String: [JiraTransition]] = [:], jiraStatusesAreDefault: Bool = true, now: Date = Date()) {
        self.plan = plan; self.lastRefresh = lastRefresh; self.refreshing = refreshing
        self.githubError = githubError; self.jiraError = jiraError; self.jiraConfigured = jiraConfigured
        self.actionMessage = actionMessage; self.transitions = transitions
        self.jiraStatusesAreDefault = jiraStatusesAreDefault; self.now = now
    }

    /// Nothing loaded yet and nothing failed: show the skeleton.
    public var isFirstLoad: Bool { lastRefresh == nil && githubError == nil }
    var jiraStatusesSubtitle: String { jiraStatusesAreDefault ? "In progress and to do in Jira" : "Statuses you chose" }

    /// Loaded, healthy and empty: show the all-clear.
    public var isAllClear: Bool { lastRefresh != nil && githubError == nil && plan == Plan() }
}

/// What the popover can ask the app to do. Merge and move only fire after an explicit click
/// (and, for merge, a confirmation dialog) in the UI.
@MainActor
public struct PlanActions {
    public var refresh: () -> Void
    public var merge: (PullRequest) -> Void
    public var loadTransitions: (JiraIssue) -> Void
    public var move: (JiraIssue, JiraTransition) -> Void
    public var open: (URL) -> Void
    public var clearMessage: () -> Void
    public var openSettings: () -> Void
    public var quit: () -> Void

    public init(refresh: @escaping () -> Void, merge: @escaping (PullRequest) -> Void,
                loadTransitions: @escaping (JiraIssue) -> Void, move: @escaping (JiraIssue, JiraTransition) -> Void,
                open: @escaping (URL) -> Void, clearMessage: @escaping () -> Void,
                openSettings: @escaping () -> Void, quit: @escaping () -> Void) {
        self.refresh = refresh; self.merge = merge; self.loadTransitions = loadTransitions; self.move = move
        self.open = open; self.clearMessage = clearMessage; self.openSettings = openSettings; self.quit = quit
    }

    /// Does nothing; for previews.
    public static var inert: PlanActions {
        PlanActions(refresh: {}, merge: { _ in }, loadTransitions: { _ in }, move: { _, _ in }, open: { _ in },
                    clearMessage: {}, openSettings: {}, quit: {})
    }
}
