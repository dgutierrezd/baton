import AppKit
import BatonCore
import Foundation
import Observation

/// Settings keys (non-secret values live in UserDefaults, tokens in the Keychain).
enum Pref {
    static let orgs = "githubOrgs"                 // comma-separated; empty = all
    static let githubSource = "githubSource"       // "cli" | "token"
    static let jiraSite = "jiraSite"
    static let jiraEmail = "jiraEmail"
    static let jiraStatuses = "jiraStatuses"       // [String] of status names; absent = default rule
    static let morningHour = "morningHour"
    static let lastBriefDay = "lastBriefDay"
    static let githubTokenAccount = "github-token"
    static let jiraTokenAccount = "jira-token"

    static let defaultJiraSite = "https://quilthealth1.atlassian.net"

    static var defaults: UserDefaults { .standard }
    /// Read with the same default the Settings field shows (@AppStorage doesn't persist defaults).
    static var jiraSiteValue: String {
        let v = defaults.string(forKey: jiraSite)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return v.isEmpty ? defaultJiraSite : v
    }
    /// Statuses for "My tickets". Absent key = the default rule (To Do category + "In Progress"), the same
    /// default the Settings chips show; the key is only written once the user picks a set.
    static var jiraStatusFilter: JiraStatusFilter {
        defaults.stringArray(forKey: jiraStatuses).map { JiraStatusFilter.only($0) } ?? .default
    }
    static func setJiraStatuses(_ names: [String]?) {
        if let names { defaults.set(names, forKey: jiraStatuses) } else { defaults.removeObject(forKey: jiraStatuses) }
    }
    static var orgList: [String] {
        (defaults.string(forKey: orgs) ?? "quilthealth").split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}

@MainActor
@Observable
final class BatonModel {
    private(set) var plan = Plan()
    private(set) var lastRefresh: Date?
    private(set) var refreshing = false
    private(set) var githubError: String?
    private(set) var jiraError: String?
    private(set) var actionMessage: String?
    /// Jira transitions loaded for the ticket being moved.
    private(set) var transitions: [String: [JiraTransition]] = [:]
    /// Distinct statuses on your open issues from the last fetch (for the Settings picker).
    private(set) var jiraStatusOptions: [JiraStatusOption] = []
    private(set) var jiraStatusesAreDefault = Pref.jiraStatusFilter.isDefault

    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var projectKeys: Set<String> = []
    @ObservationIgnored private lazy var notifier = Notifier()
    /// Last fetch, kept so a status-filter change re-plans without hitting the network.
    @ObservationIgnored private var lastFetch: (github: GitHubSnapshot, mine: [JiraIssue], linked: [String: JiraIssue])?

    static let refreshEvery: Duration = .seconds(180)

    var jiraConfigured: Bool { jira != nil }

    func start() {
        guard timer == nil else { return }
        timer = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: Self.refreshEvery)
            }
        }
    }

    // MARK: - Clients

    private var github: GitHubClient? {
        let source = Pref.defaults.string(forKey: Pref.githubSource) ?? "cli"
        let token = source == "token" ? Keychain.get(Pref.githubTokenAccount) : GitHubCLI.token()
        return token.map { GitHubClient(token: $0) }
    }

    private var jira: JiraClient? {
        guard let site = URL(string: Pref.jiraSiteValue),
              let email = Pref.defaults.string(forKey: Pref.jiraEmail)?.trimmingCharacters(in: .whitespaces), !email.isEmpty,
              let token = Keychain.get(Pref.jiraTokenAccount) else { return nil }
        return JiraClient(site: site, email: email, apiToken: token)
    }

    // MARK: - Refresh

    func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }

        guard let github else {
            githubError = "Sign in with `gh auth login`, or paste a token in Settings."
            return
        }
        let snapshot: GitHubSnapshot
        do {
            snapshot = try await github.snapshot(orgs: Pref.orgList, mergedSince: Date().addingTimeInterval(-14 * 86_400))
            githubError = nil
        } catch {
            githubError = "\(error)"
            return
        }

        var myIssues: [JiraIssue] = []
        var linked: [String: JiraIssue] = [:]
        if let jira {
            do {
                if projectKeys.isEmpty { projectKeys = Set(try await jira.projectKeys()) }
                myIssues = try await jira.search(JiraClient.myOpenJQL)
                let keys = Planner.keysToLookUp(snapshot, projects: projectKeys)
                for issue in try await jira.issues(keys: keys) { linked[issue.key] = issue }
                jiraError = nil
            } catch {
                jiraError = "\(error)"
            }
        }

        lastFetch = (snapshot, myIssues, linked)
        if jira != nil && jiraError == nil { jiraStatusOptions = JiraStatusOption.collect(from: myIssues) }
        replan()
        lastRefresh = Date()
        maybeSendMorningBrief()
    }

    /// Rebuilds the plan from the last fetch (e.g. after the status filter changes).
    func replan() {
        let filter = Pref.jiraStatusFilter
        jiraStatusesAreDefault = filter.isDefault
        guard let f = lastFetch else { return }
        plan = Planner.build(github: f.github, myIssues: f.mine, linkedIssues: f.linked, projects: projectKeys,
                             jiraStatuses: filter)
    }

    /// Once a day, on the first refresh after the morning hour.
    private func maybeSendMorningBrief() {
        let hour = Pref.defaults.object(forKey: Pref.morningHour) as? Int ?? 9
        let now = Date()
        let today = now.formatted(.iso8601.year().month().day())
        guard Calendar.current.component(.hour, from: now) >= hour,
              Pref.defaults.string(forKey: Pref.lastBriefDay) != today else { return }
        Pref.defaults.set(today, forKey: Pref.lastBriefDay)
        notifier.morningBrief(plan)
    }

    // MARK: - Actions (always triggered by an explicit click + confirmation in the UI)

    func merge(_ pr: PullRequest) {
        guard let github else { return }
        actionMessage = "Merging \(pr.shortName)…"
        Task {
            do {
                try await github.merge(pr)
                actionMessage = "Merged \(pr.shortName) (\(pr.defaultMergeMethod.lowercased()))."
                await refresh()
            } catch {
                actionMessage = "Couldn't merge \(pr.shortName): \(error)"
            }
        }
    }

    func loadTransitions(_ issue: JiraIssue) {
        guard let jira, transitions[issue.key] == nil else { return }
        Task {
            do { transitions[issue.key] = try await jira.transitions(for: issue.key) }
            catch { actionMessage = "Couldn't load transitions for \(issue.key): \(error)" }
        }
    }

    func move(_ issue: JiraIssue, with transition: JiraTransition) {
        guard let jira else { return }
        actionMessage = "Moving \(issue.key) to \(transition.toStatus)…"
        Task {
            do {
                try await jira.transition(issue.key, to: transition)
                actionMessage = "\(issue.key) → \(transition.toStatus)"
                transitions[issue.key] = nil
                await refresh()
            } catch {
                actionMessage = "Couldn't move \(issue.key): \(error)"
            }
        }
    }

    func open(_ url: URL) { NSWorkspace.shared.open(url) }
    func clearMessage() { actionMessage = nil }

    /// What's missing for Jira, or nil when it's fully configured.
    var jiraMissing: String? {
        if Pref.defaults.string(forKey: Pref.jiraEmail)?.trimmingCharacters(in: .whitespaces).isEmpty ?? true { return "Enter your Jira email." }
        if Keychain.get(Pref.jiraTokenAccount) == nil { return "Paste your Jira API token." }
        if URL(string: Pref.jiraSiteValue) == nil { return "The Jira site isn't a valid URL." }
        return nil
    }

    /// Checks the saved Jira settings against the API. Returns a user-facing result line.
    func testJira() async -> (ok: Bool, message: String) {
        if let missing = jiraMissing { return (false, missing) }
        guard let jira else { return (false, "Jira isn't configured.") }
        do {
            let name = try await jira.myself()
            return (true, "Connected to Jira as \(name).")
        } catch {
            return (false, "\(error)")
        }
    }

    /// Called after settings change.
    func reconfigure() {
        projectKeys = []
        Task { await refresh() }
    }
}
