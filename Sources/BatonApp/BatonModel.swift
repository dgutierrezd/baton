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
    static let morningHour = "morningHour"
    static let lastBriefDay = "lastBriefDay"
    static let githubTokenAccount = "github-token"
    static let jiraTokenAccount = "jira-token"

    static var defaults: UserDefaults { .standard }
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

    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var projectKeys: Set<String> = []
    @ObservationIgnored private lazy var notifier = Notifier()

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
        guard let siteString = Pref.defaults.string(forKey: Pref.jiraSite), let site = URL(string: siteString),
              let email = Pref.defaults.string(forKey: Pref.jiraEmail), !email.isEmpty,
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

        plan = Planner.build(github: snapshot, myIssues: myIssues, linkedIssues: linked, projects: projectKeys)
        lastRefresh = Date()
        maybeSendMorningBrief()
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

    /// Called after settings change.
    func reconfigure() {
        projectKeys = []
        Task { await refresh() }
    }
}
