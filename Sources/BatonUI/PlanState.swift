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
    public var slackError: String?
    /// The Start sheet, while open.
    public var startWork: StartWorkDraft?
    /// The Standup sheet, while open.
    public var standup: StandupDraft?
    /// Reference time for ages (injectable for previews).
    public var now: Date
    /// On-device AI features that show (off when Apple Intelligence isn't available).
    public var ai: AIFeatures = .off
    /// AI panels, while open (each replaces the list like the Start and Standup sheets).
    public var reply: ReplyPanelState?
    public var nudge: NudgePanelState?
    public var why: WhyPanelState?
    /// The Finish sheet (open a PR + move to In Review), while open.
    public var finish: FinishDraft?
    /// Live status of the Claude Code sessions Start opened, by ticket key.
    public var claude: [String: ClaudeSessionStatus] = [:]
    /// Rows you just acted on, by item id: they show what happened for a moment, then leave the list.
    public var leaving: [String: RowExit] = [:]

    public init(plan: Plan = Plan(), lastRefresh: Date? = nil, refreshing: Bool = false, githubError: String? = nil,
                jiraError: String? = nil, jiraConfigured: Bool = true, actionMessage: String? = nil,
                transitions: [String: [JiraTransition]] = [:], jiraStatusesAreDefault: Bool = true,
                slackError: String? = nil, startWork: StartWorkDraft? = nil, standup: StandupDraft? = nil, now: Date = Date()) {
        self.plan = plan; self.lastRefresh = lastRefresh; self.refreshing = refreshing
        self.githubError = githubError; self.jiraError = jiraError; self.jiraConfigured = jiraConfigured
        self.actionMessage = actionMessage; self.transitions = transitions
        self.jiraStatusesAreDefault = jiraStatusesAreDefault; self.slackError = slackError
        self.startWork = startWork; self.standup = standup; self.now = now
    }

    /// Which sheet replaces the list (nil while the list shows).
    var panelKind: String? {
        startWork != nil ? "start" : finish != nil ? "finish" : standup != nil ? "standup"
            : reply != nil ? "reply" : nudge != nil ? "nudge" : why != nil ? "why" : nil
    }

    /// A sheet (Start or Standup) replaces the list while open.
    public var hasPanel: Bool { startWork != nil || standup != nil || reply != nil || nudge != nil || why != nil || finish != nil }

    /// Nothing loaded yet and nothing failed: show the skeleton.
    public var isFirstLoad: Bool { lastRefresh == nil && githubError == nil }
    var jiraStatusesSubtitle: String { jiraStatusesAreDefault ? "In progress and to do in Jira" : "Statuses you chose" }

    /// Loaded, healthy and empty: show the all-clear.
    public var isAllClear: Bool { lastRefresh != nil && githubError == nil && plan == Plan() }
}

/// What the popover can ask the app to do. Merge, move, start and post only fire after an explicit click
/// (and a confirmation: a dialog for merge and Slack posts, the sheet's button for Start) in the UI.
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
    /// Opens the Start sheet for a ticket (nothing is created yet).
    public var prepareStart: (JiraIssue) -> Void
    /// Creates the branch (and moves the ticket) as confirmed in the Start sheet.
    public var startWork: (StartWorkRequest) -> Void
    public var openStandup: () -> Void
    public var copyStandup: (String) -> Void
    /// Posts the (edited) standup to the Slack channel from Settings, after the confirmation dialog.
    public var postStandup: (String) -> Void
    /// Closes the Start / Standup sheet.
    public var closePanel: () -> Void
    public var openSlack: (SlackItem) -> Void
    public var snoozeSlack: (SlackItem) -> Void
    public var markSlackHandled: (SlackItem) -> Void
    /// Moves an In Progress ticket to In Review (after the row's confirmation).
    public var finish: (JiraIssue) -> Void
    /// Opens the Task window for a ticket key. Nil = rows open in the browser as before.
    public var openTask: ((String) -> Void)?

    /// Promises you made in Slack: kept it, push it to tomorrow, or drop it.
    public var keepPromise: (Promise) -> Void = { _ in }
    public var postponePromise: (Promise) -> Void = { _ in }
    public var dropPromise: (Promise) -> Void = { _ in }

    // On-device AI. Drafting is local; sending, posting and commenting only happen from a confirmation dialog.
    /// "Reply…": opens the panel and starts an on-device draft.
    public var openReply: (SlackItem) -> Void = { _ in }
    /// Shorter / Clearer / Kinder (rewrites the given text) or Regenerate.
    public var reviseReply: (ReplyRevision, String) -> Void = { _, _ in }
    /// Posts in the message's thread, after the panel's confirmation.
    public var sendReply: (SlackItem, String) -> Void = { _, _ in }
    /// Copies text and says so.
    public var copyText: (String) -> Void = { _ in }
    public var openNudge: (PullRequest) -> Void = { _ in }
    public var regenerateNudge: () -> Void = {}
    /// Comments on the PR, after the panel's confirmation.
    public var postNudge: (PullRequest, String) -> Void = { _, _ in }
    public var openWhy: (PullRequest) -> Void = { _ in }
    /// Rewrites the standup on-device (the panel keeps your text if a reference would be lost).
    public var polishStandup: (String) -> Void = { _ in }
    /// Opens the Finish sheet for an In Progress ticket.
    public var prepareFinish: (JiraIssue) -> Void = { _ in }
    /// Pushes, opens the PR and moves the ticket, as confirmed in the sheet.
    public var confirmFinish: (FinishRequest) -> Void = { _ in }
    /// Brings forward the Terminal where Claude runs.
    public var openTerminal: () -> Void = {}

    public init(refresh: @escaping () -> Void, merge: @escaping (PullRequest) -> Void,
                loadTransitions: @escaping (JiraIssue) -> Void, move: @escaping (JiraIssue, JiraTransition) -> Void,
                open: @escaping (URL) -> Void, clearMessage: @escaping () -> Void,
                openSettings: @escaping () -> Void, quit: @escaping () -> Void,
                prepareStart: @escaping (JiraIssue) -> Void = { _ in }, startWork: @escaping (StartWorkRequest) -> Void = { _ in },
                openStandup: @escaping () -> Void = {}, copyStandup: @escaping (String) -> Void = { _ in },
                postStandup: @escaping (String) -> Void = { _ in }, closePanel: @escaping () -> Void = {},
                openSlack: @escaping (SlackItem) -> Void = { _ in }, snoozeSlack: @escaping (SlackItem) -> Void = { _ in },
                markSlackHandled: @escaping (SlackItem) -> Void = { _ in },
                finish: @escaping (JiraIssue) -> Void = { _ in }, openTask: ((String) -> Void)? = nil) {
        self.refresh = refresh; self.merge = merge; self.loadTransitions = loadTransitions; self.move = move
        self.open = open; self.clearMessage = clearMessage; self.openSettings = openSettings; self.quit = quit
        self.prepareStart = prepareStart; self.startWork = startWork; self.openStandup = openStandup
        self.copyStandup = copyStandup; self.postStandup = postStandup; self.closePanel = closePanel
        self.openSlack = openSlack; self.snoozeSlack = snoozeSlack; self.markSlackHandled = markSlackHandled
        self.finish = finish; self.openTask = openTask
    }

    /// Does nothing; for previews.
    public static var inert: PlanActions {
        PlanActions(refresh: {}, merge: { _ in }, loadTransitions: { _ in }, move: { _, _ in }, open: { _ in },
                    clearMessage: {}, openSettings: {}, quit: {})
    }
}
