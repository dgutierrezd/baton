import AppKit
import BatonCore
import BatonUI
import Foundation
import Observation

/// The Task window: which ticket is shown, its fetched description and Slack conversations, and the local
/// checklist/notes. Everything it fetches is read-only; Merge, Move, Finish and Start go through `BatonModel`.
@MainActor
@Observable
final class TaskWindowModel {
    private(set) var selectedKey: String?
    private(set) var notes = TaskNotes()
    private(set) var notesSavedAt: Date?
    private(set) var hotKeyError: String?
    /// Fetched descriptions, kept for the session so switching back is instant (refetched on each visit).
    private var details: [String: JiraIssueDetail] = [:]
    private var detailState: [String: TaskWindowState.Load] = [:]
    private var slack: [String: TaskWindowState.SlackState] = [:]

    @ObservationIgnored private let app: BatonModel
    @ObservationIgnored private let store = TaskNotesStore(directory: TaskNotesStore.defaultDirectory)
    @ObservationIgnored private var slackFetchedAt: [String: Date] = [:]
    @ObservationIgnored private var hotKey: GlobalHotKey?
    /// Opens (and fronts) the window; registered by a view that has `openWindow`.
    @ObservationIgnored var showWindow: (() -> Void)?

    /// Slack search for a ticket runs at most this often (it's a rate-limited API).
    static let slackEvery: TimeInterval = 300

    init(app: BatonModel) {
        self.app = app
        app.task = self
    }

    // MARK: - Opening

    /// Selects the ticket and brings the window to the front.
    func open(_ key: String) {
        select(key)
        showWindow?()
    }

    /// From a successful Start: remember it for "where was I?", and open it if the preference says so.
    func didStart(_ key: String, open shouldOpen: Bool) {
        try? store.markOpened(key)
        if shouldOpen { open(key) }
    }

    /// ⌃⌥B: your most recently opened or started In Progress ticket (else the window as it was).
    func whereWasI() {
        if let issue = TaskContext.whereWasI(app.myIssues, recent: store.recent(), filter: Pref.jiraStatusFilter) {
            open(issue.key)
        } else {
            showWindow?()
        }
    }

    /// The window appeared with nothing chosen (e.g. restored at launch): pick "where was I?" without opening.
    func selectWhereWasIIfEmpty() {
        guard selectedKey == nil,
              let issue = TaskContext.whereWasI(app.myIssues, recent: store.recent(), filter: Pref.jiraStatusFilter) else { return }
        select(issue.key)
    }

    func select(_ key: String) {
        guard JiraKeys.isKey(key) else { return }
        if key != selectedKey {
            selectedKey = key
            notes = store.load(key)
            notesSavedAt = nil
        }
        try? store.markOpened(key)
        loadDetail(key)
        loadSlack(key)
    }

    func reload() {
        guard let key = selectedKey else { return }
        slackFetchedAt[key] = nil
        loadDetail(key)
        loadSlack(key)
        Task { await app.refresh() }
    }

    // MARK: - Fetching (read-only)

    private func loadDetail(_ key: String) {
        guard app.jiraConfigured else { return }
        if details[key] == nil { detailState[key] = .loading }
        Task {
            do {
                let detail = try await app.issueDetail(key)
                details[key] = detail
                detailState[key] = .loaded
            } catch {
                detailState[key] = .failed("\(error)")
            }
        }
    }

    private func loadSlack(_ key: String) {
        guard app.slackConfigured else { slack[key] = .notConnected; return }
        if let last = slackFetchedAt[key], Date().timeIntervalSince(last) < Self.slackEvery, slack[key] != nil { return }
        slackFetchedAt[key] = Date()
        if case .loaded = slack[key] {} else { slack[key] = .loading }
        Task {
            do {
                if let items = try await app.slackMentions(of: key) { slack[key] = .loaded(items) } else { slack[key] = .notConnected }
            } catch SlackClient.Failure.rateLimited {
                slackFetchedAt[key] = nil
                if case .loaded = slack[key] {} else { slack[key] = .failed("Slack asked Baton to slow down; try again in a minute.") }
            } catch {
                slackFetchedAt[key] = nil
                slack[key] = .failed("\(error)")
            }
        }
    }

    // MARK: - Local checklist and notes (never leave this Mac)

    func setChecked(_ key: String, _ item: ChecklistItem, _ checked: Bool) {
        var n = key == selectedKey ? notes : store.load(key)
        // Only differences from the description are kept.
        n.checked[item.id] = checked == item.checkedInJira ? nil : checked
        n.updated = Date()
        persist(n, key)
    }

    func saveNotes(_ key: String, _ text: String) {
        var n = key == selectedKey ? notes : store.load(key)
        guard n.notes != text else { return }
        n.notes = text
        n.updated = Date()
        if persist(n, key), key == selectedKey { notesSavedAt = Date() }
    }

    /// Writes to Application Support. On failure the change stays on screen (and "Saved" doesn't show).
    @discardableResult
    private func persist(_ n: TaskNotes, _ key: String) -> Bool {
        if key == selectedKey { notes = n }
        do {
            try store.save(n, for: key)
            return true
        } catch {
            if key == selectedKey { notesSavedAt = nil }
            return false
        }
    }

    // MARK: - Global hot key

    /// Registers ⌃⌥B when the preference is on (default), unregisters it when off. A failure is shown in Settings.
    func applyHotKeyPreference() {
        guard Pref.taskHotKeyValue else {
            hotKey = nil
            hotKeyError = nil
            return
        }
        guard hotKey == nil else { return }
        let key = GlobalHotKey { [weak self] in self?.whereWasI() }
        let status = key.register()
        if status == 0 {
            hotKey = key
            hotKeyError = nil
        } else {
            hotKeyError = "Couldn't register ⌃⌥B (error \(status)). Another app may be using it."
        }
    }

    // MARK: - State for the view

    func state(now: Date = Date()) -> TaskWindowState {
        let tickets = TaskContext.tickets(app.myIssues, filter: Pref.jiraStatusFilter)
        var state = TaskWindowState(tickets: tickets, jiraConfigured: app.jiraConfigured,
                                    githubLoaded: app.githubSnapshot != nil || app.githubError != nil,
                                    refreshing: app.refreshing, actionMessage: app.actionMessage, now: now)
        guard let key = selectedKey else { return state }
        state.key = key
        state.issue = app.knownIssue(key)
        state.detail = detailState[key] ?? .loading
        if let detail = details[key] {
            state.apply(detail)
            // The list refreshes more often than the detail; prefer its status after a Move/Finish.
            if let fresh = app.knownIssue(key) { state.issue = fresh }
            state.detail = detailState[key] ?? .loaded
        }
        let projects = app.projectKeySet
        state.prs = app.githubSnapshot.map { TaskContext.pullRequests(for: key, in: $0, projects: projects) } ?? []
        state.waiting = TaskContext.waiting(for: key, plan: app.plan, projects: projects)
        state.slack = slack[key] ?? (app.slackConfigured ? .loading : .notConnected)
        state.notes = notes
        state.notesSavedAt = notesSavedAt
        state.transitions = app.transitions[key] ?? []
        state.startWork = app.startDraft
        if let issue = state.issue {
            state.canStart = issue.category == .todo
                || (issue.category == .inProgress && !StartWork.offersMove(issue) && !state.prs.contains { $0.role == .mine })
        }
        return state
    }
}
