import BatonCore
import Foundation

/// Everything the Task window shows for one ticket, as plain values (the app maps its models into this).
public struct TaskWindowState {
    public enum Load: Equatable {
        case loading
        case loaded
        case failed(String)
    }

    public enum SlackState: Equatable {
        case notConnected
        case loading
        case loaded([SlackItem])
        case failed(String)
    }

    /// The selected ticket key, or nil before one is chosen.
    public var key: String?
    /// The ticket (from the single-issue fetch, else the list), once known.
    public var issue: JiraIssue?
    /// The switcher: your tickets in the statuses My tickets shows.
    public var tickets: [JiraIssue]
    /// The description fetch.
    public var detail: Load
    public var description: [ADFBlock]
    public var checklist: [ChecklistItem]
    public var links: [JiraIssueLink]
    public var prs: [TaskPR]
    public var waiting: [TaskWaiting]
    public var slack: SlackState
    /// Local checklist ticks and notes for this ticket.
    public var notes: TaskNotes
    /// When the notes were last written to disk in this session (for "Saved").
    public var notesSavedAt: Date?
    /// Start… is offered (To Do, or In Progress with no PR of yours yet).
    public var canStart: Bool
    public var jiraConfigured: Bool
    /// GitHub loaded at least once (so "No PR yet" means it).
    public var githubLoaded: Bool
    public var refreshing: Bool
    public var transitions: [JiraTransition]
    public var actionMessage: String?
    /// The Start sheet, while open for this ticket.
    public var startWork: StartWorkDraft?
    /// Reference time for ages (injectable for previews).
    public var now: Date

    public init(key: String? = nil, issue: JiraIssue? = nil, tickets: [JiraIssue] = [], detail: Load = .loading,
                description: [ADFBlock] = [], checklist: [ChecklistItem] = [], links: [JiraIssueLink] = [],
                prs: [TaskPR] = [], waiting: [TaskWaiting] = [], slack: SlackState = .notConnected,
                notes: TaskNotes = TaskNotes(), notesSavedAt: Date? = nil, canStart: Bool = false,
                jiraConfigured: Bool = true, githubLoaded: Bool = true, refreshing: Bool = false,
                transitions: [JiraTransition] = [], actionMessage: String? = nil, startWork: StartWorkDraft? = nil,
                now: Date = Date()) {
        self.key = key; self.issue = issue; self.tickets = tickets; self.detail = detail
        self.description = description; self.checklist = checklist; self.links = links; self.prs = prs
        self.waiting = waiting; self.slack = slack; self.notes = notes; self.notesSavedAt = notesSavedAt
        self.canStart = canStart; self.jiraConfigured = jiraConfigured; self.githubLoaded = githubLoaded
        self.refreshing = refreshing; self.transitions = transitions; self.actionMessage = actionMessage
        self.startWork = startWork; self.now = now
    }

    /// Fills description, checklist and links from a fetched ticket.
    public mutating func apply(_ detail: JiraIssueDetail) {
        issue = detail.issue
        description = detail.description.map(ADFRenderer.blocks) ?? []
        checklist = detail.description.map(Checklist.items) ?? []
        links = detail.links
        self.detail = .loaded
    }

    var checkedCount: Int { checklist.filter(notes.isChecked).count }
}

/// What the Task window can ask the app to do beyond the shared `PlanActions` (which carry Merge, Move,
/// Finish and Start with their confirmations). Everything here is local except `reload`, which only reads.
@MainActor
public struct TaskActions {
    public var select: (String) -> Void
    /// Ticks (or unticks) a checklist item for a ticket, locally.
    public var setChecked: (_ key: String, _ item: ChecklistItem, _ checked: Bool) -> Void
    /// Saves a ticket's notes locally.
    public var saveNotes: (_ key: String, _ text: String) -> Void
    public var reload: () -> Void
    public var copy: (String) -> Void

    public init(select: @escaping (String) -> Void, setChecked: @escaping (String, ChecklistItem, Bool) -> Void,
                saveNotes: @escaping (String, String) -> Void, reload: @escaping () -> Void, copy: @escaping (String) -> Void) {
        self.select = select; self.setChecked = setChecked; self.saveNotes = saveNotes; self.reload = reload; self.copy = copy
    }

    public static var inert: TaskActions {
        TaskActions(select: { _ in }, setChecked: { _, _, _ in }, saveNotes: { _, _ in }, reload: {}, copy: { _ in })
    }
}
