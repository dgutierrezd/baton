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
    static let slackTokenAccount = "slack-token"
    static let startRepo = "startRepo"                 // owner/name for Start work
    static let branchPrefix = "branchPrefix"           // empty = inferred from your PR branches
    static let slackThresholdHours = "slackThresholdHours"
    static let slackLookbackDays = "slackLookbackDays"
    static let slackStandupChannel = "slackStandupChannel"   // empty = no "Post to Slack…"
    static let slackHidden = "slackHidden"             // [message key: hidden-until seconds]; keys only, no text

    static let defaultJiraSite = "https://quilthealth1.atlassian.net"
    static let defaultStartRepo = "quilthealth/platform"
    static let defaultMorningHour = 9
    static let defaultSlackThresholdHours = 2
    static let defaultSlackLookbackDays = 3

    static var defaults: UserDefaults { .standard }

    /// The one way to read a non-secret setting: trimmed, with the same default the Settings field shows
    /// (@AppStorage defaults are never written, so reading the raw key would miss them).
    static func string(_ key: String, default fallback: String) -> String {
        let v = defaults.string(forKey: key)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return v.isEmpty ? fallback : v
    }
    /// For settings whose empty default means "off" / "infer it".
    static func optional(_ key: String) -> String? {
        let v = string(key, default: "")
        return v.isEmpty ? nil : v
    }
    static func int(_ key: String, default fallback: Int) -> Int {
        defaults.object(forKey: key) as? Int ?? fallback
    }

    static var startRepoValue: String { string(startRepo, default: defaultStartRepo) }
    /// Your override, or nil to infer it from your PR branches.
    static var branchPrefixValue: String? { optional(branchPrefix) }
    static var morningHourValue: Int { int(morningHour, default: defaultMorningHour) }
    static var slackRules: SlackRadar.Rules {
        SlackRadar.Rules(hours: int(slackThresholdHours, default: defaultSlackThresholdHours),
                         days: int(slackLookbackDays, default: defaultSlackLookbackDays))
    }
    static var slackStandupChannelValue: String? { optional(slackStandupChannel) }
    static var slackHiddenValue: [String: Date] {
        (defaults.dictionary(forKey: slackHidden) as? [String: Double] ?? [:]).mapValues { Date(timeIntervalSince1970: $0) }
    }
    static func setSlackHidden(_ hidden: [String: Date]) {
        defaults.set(hidden.mapValues(\.timeIntervalSince1970), forKey: slackHidden)
    }
    /// Read with the same default the Settings field shows (@AppStorage doesn't persist defaults).
    static var jiraSiteValue: String { string(jiraSite, default: defaultJiraSite) }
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
    private(set) var slackError: String?
    /// The Start sheet / Standup sheet, while open.
    private(set) var startDraft: StartWorkDraft?
    private(set) var standupDraft: StandupDraft?

    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var projectKeys: Set<String> = []
    @ObservationIgnored private lazy var notifier: Notifier = {
        let n = Notifier()
        n.onCopyStandup = { [weak self] in Task { await self?.copyStandupFromNotification() } }
        return n
    }()
    /// Last fetch, kept so a status-filter change re-plans without hitting the network.
    @ObservationIgnored private var lastFetch: (github: GitHubSnapshot, mine: [JiraIssue], linked: [String: JiraIssue])?

    // Slack: everything stays in memory except the snooze/handled keys (no message text is stored or logged).
    @ObservationIgnored private var slackItems: [SlackItem] = []
    @ObservationIgnored private var slackHidden = SlackRadar.pruned(Pref.slackHiddenValue, now: Date())
    @ObservationIgnored private var slackIdentity: SlackIdentity?
    @ObservationIgnored private var slackNames: [String: String] = [:]
    /// Mentions already found answered (reacted/replied): never re-checked.
    @ObservationIgnored private var slackAnswered: Set<String> = []
    @ObservationIgnored private var slackRunning = false
    @ObservationIgnored private var slackLastRun: Date?
    @ObservationIgnored private var slackRetryAfter: Date?

    static let refreshEvery: Duration = .seconds(180)
    /// Slack is checked at most this often (it's many small calls).
    static let slackEvery: TimeInterval = 300
    static let snooze: TimeInterval = 2 * 3_600
    /// "Mark handled" hides a message for longer than any look-back window.
    static let handledFor: TimeInterval = 30 * 86_400

    var jiraConfigured: Bool { jira != nil }

    func start() {
        guard timer == nil else { return }
        _ = notifier   // registers the morning brief's "Copy standup" action before any notification is clicked
        timer = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: Self.refreshEvery)
            }
        }
    }

    // MARK: - Clients

    private var githubToken: String? {
        let source = Pref.defaults.string(forKey: Pref.githubSource) ?? "cli"
        return source == "token" ? Keychain.get(Pref.githubTokenAccount) : GitHubCLI.token()
    }

    private var github: GitHubClient? { githubToken.map { GitHubClient(token: $0) } }

    private var slack: SlackClient? {
        Keychain.get(Pref.slackTokenAccount).map { SlackClient(token: $0) }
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
            snapshot = try await github.snapshot(orgs: Pref.orgList, mergedSince: Date().addingTimeInterval(-14 * 86_400),
                                                 reviewedSince: Standup.previousWorkdayStart(before: Date()))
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
        Task { await refreshSlack() }
    }

    /// Rebuilds the plan from the last fetch (e.g. after the status filter changes).
    func replan() {
        let filter = Pref.jiraStatusFilter
        jiraStatusesAreDefault = filter.isDefault
        guard let f = lastFetch else { return }
        var built = Planner.build(github: f.github, myIssues: f.mine, linkedIssues: f.linked, projects: projectKeys,
                                  jiraStatuses: filter, slack: SlackRadar.visible(slackItems, hidden: slackHidden, now: Date()))
        // Jira in the popover is only To Do + In Progress: no "Done — move it" section.
        built.move = []
        plan = built
    }

    // MARK: - Slack (read-only)

    /// One run at a time, at most every `slackEvery`, backing off when Slack rate-limits.
    func refreshSlack(force: Bool = false) async {
        guard let slack else {
            if !slackItems.isEmpty || slackError != nil { slackItems = []; slackError = nil; replan() }
            return
        }
        let now = Date()
        guard !slackRunning, (slackRetryAfter ?? .distantPast) <= now else { return }
        if !force, slackError == nil, let last = slackLastRun, now.timeIntervalSince(last) < Self.slackEvery { return }
        slackRunning = true
        slackLastRun = now
        defer { slackRunning = false }

        do {
            let me: SlackIdentity
            if let id = slackIdentity { me = id } else { me = try await slack.authTest(); slackIdentity = me }
            let rules = Pref.slackRules
            var found: [SlackItem] = []

            // 1. DMs and group DMs: is the latest message someone else's, and still unanswered?
            for c in SlackRadar.recent(try await slack.directConversations()) {
                let history = try await slack.history(channel: c.id, oldest: now.addingTimeInterval(-rules.lookBack))
                if let item = SlackRadar.unansweredDM(c, history: history, me: me.userId, teamId: me.teamId, now: now, rules: rules) {
                    found.append(item)
                }
            }

            // 2. @-mentions in channels: did you react or reply in the thread after it?
            let mentions = try await slack.searchMentions(of: me.userId, after: now.addingTimeInterval(-rules.lookBack))
            for m in mentions where !slackAnswered.contains(m.key) && !found.contains(where: { $0.id == m.key })
                && SlackRadar.needsThreadCheck(m, me: me.userId, now: now, rules: rules) {
                let thread = try await slack.replies(channel: m.channelId, thread: m.threadTs ?? m.ts, oldest: m.ts)
                if let item = SlackRadar.unansweredMention(m, thread: thread, me: me.userId, teamId: me.teamId, now: now, rules: rules) {
                    found.append(item)
                } else {
                    slackAnswered.insert(m.key)
                }
            }

            // Names for senders and inline mentions (cached for the session; a few lookups per run at most).
            let ids = Set(found.flatMap { [$0.from] + SlackRadar.mentionedUsers(in: $0.text) })
                .subtracting(slackNames.keys).subtracting([me.userId])
            for id in ids.sorted().prefix(15) {
                if let name = try? await slack.userName(id) { slackNames[id] = name }
            }
            var names = slackNames
            names[me.userId] = "you"
            slackItems = SlackRadar.finalize(found, names: names)
            slackError = nil
        } catch SlackClient.Failure.rateLimited(let seconds) {
            slackRetryAfter = Date().addingTimeInterval(max(seconds, 30))   // keep the last results; try again later
        } catch {
            slackError = "\(error)"
        }
        replan()
    }

    func openSlack(_ item: SlackItem) {
        if NSWorkspace.shared.urlForApplication(toOpen: item.deepLink) != nil {
            NSWorkspace.shared.open(item.deepLink)
        } else if let url = item.permalink {
            NSWorkspace.shared.open(url)
        } else if let slack {
            Task {
                do { NSWorkspace.shared.open(try await slack.permalink(channel: item.channelId, ts: item.ts)) }
                catch { actionMessage = "Couldn't open the message in Slack: \(error)" }
            }
        }
    }

    func snoozeSlack(_ item: SlackItem) { hideSlack(item, for: Self.snooze) }
    func markSlackHandled(_ item: SlackItem) { hideSlack(item, for: Self.handledFor) }

    private func hideSlack(_ item: SlackItem, for duration: TimeInterval) {
        slackHidden = SlackRadar.pruned(slackHidden, now: Date())
        slackHidden[item.id] = Date().addingTimeInterval(duration)
        Pref.setSlackHidden(slackHidden)
        replan()
    }

    /// Checks a Slack token (the pasted one, else the saved one). Returns a user-facing result line.
    func testSlack(token: String?) async -> (ok: Bool, message: String) {
        guard let token = token ?? Keychain.get(Pref.slackTokenAccount) else { return (false, "Paste a Slack user token first.") }
        guard token.hasPrefix("xoxp-") else { return (false, "That isn't a user token — it should start with xoxp-.") }
        do {
            let me = try await SlackClient(token: token).authTest()
            return (true, "Connected as \(me.user) in \(me.team).")
        } catch {
            return (false, "\(error)")
        }
    }

    // MARK: - Start work (nothing is created until you click Create branch in the sheet)

    /// The prefix Start uses: your Settings override, else the one in your PR branches, else your login.
    var inferredBranchPrefix: String? { lastFetch.map { StartWork.inferPrefix($0.github) } }

    func prepareStart(_ issue: JiraIssue) {
        guard let token = githubToken else {
            actionMessage = "Couldn't start \(issue.key): sign in to GitHub first."
            return
        }
        let repo = Pref.startRepoValue
        let prefix = Pref.branchPrefixValue ?? inferredBranchPrefix ?? ""
        standupDraft = nil
        startDraft = StartWorkDraft(issue: issue, branch: StartWork.branchName(prefix: prefix, key: issue.key, summary: issue.summary),
                                    repo: repo, offerMove: jira != nil && StartWork.offersMove(issue))
        guard StartWork.isValidRepo(repo) else {
            startDraft?.baseError = "“\(repo)” isn't owner/name — fix it in Settings → Start work."
            return
        }
        Task {
            do {
                let base = try await GitHubREST(token: token).defaultBranch(repo: repo)
                if startDraft?.issue.key == issue.key { startDraft?.base = base }
            } catch {
                if startDraft?.issue.key == issue.key { startDraft?.baseError = "Couldn't read \(repo): \(error)" }
            }
        }
    }

    func startWork(_ request: StartWorkRequest) {
        guard let token = githubToken else { return }
        startDraft = nil
        let key = request.issue.key
        actionMessage = "Creating \(request.branch)…"
        Task {
            let rest = GitHubREST(token: token)
            var parts: [String] = []
            do {
                let sha = try await rest.headSHA(repo: request.repo, branch: request.base)
                switch try await rest.createBranch(repo: request.repo, name: request.branch, sha: sha) {
                case .created: parts.append("Created \(request.branch) from \(request.base).")
                case .alreadyExists: parts.append("\(request.branch) already exists, so Baton used it.")
                }
            } catch {
                actionMessage = "Couldn't create \(request.branch): \(error)"
                return
            }
            if request.moveToInProgress, let jira {
                do {
                    if let t = StartWork.inProgressTransition(try await jira.transitions(for: key)) {
                        try await jira.transition(key, to: t)
                        parts.append("\(key) → \(t.toStatus).")
                    } else {
                        parts.append("\(key) has no In Progress transition; move it in Jira.")
                    }
                } catch {
                    parts.append("Couldn't move \(key): \(error).")
                }
            }
            copy(StartWork.checkoutCommand(branch: request.branch))
            parts.append("Copied the git switch command; paste it in Terminal.")
            actionMessage = parts.joined(separator: " ")
            await refresh()
        }
    }

    // MARK: - Standup (copy is local; posting needs a confirmation)

    func openStandup() {
        startDraft = nil
        let now = Date()
        let since = Standup.previousWorkdayStart(before: now)
        let label = Standup.sinceLabel(since, now: now)
        standupDraft = StandupDraft(text: nil, heading: label == "Yesterday" ? "Since yesterday" : "Since \(label)",
                                    slackChannel: slack != nil ? Pref.slackStandupChannelValue.map(SlackClient.channelParameter) : nil)
        Task {
            let standup = await buildStandup()
            if standupDraft != nil {
                standupDraft?.listText = standup?.text(.list) ?? Standup.nothing
                standupDraft?.text = standup?.text(.paragraph) ?? Standup.nothing
            }
        }
    }

    /// The standup text in the style chosen in the Standup sheet (for the notification's Copy action).
    func standupText() async -> String {
        let style = Standup.Style(rawValue: Pref.defaults.string(forKey: "standupStyle") ?? "") ?? .paragraph
        return await buildStandup()?.text(style) ?? Standup.nothing
    }

    /// Builds the standup from the last fetch plus the tickets you moved (one Jira search, if connected).
    func buildStandup() async -> Standup? {
        guard let f = lastFetch else { return nil }
        let now = Date()
        var moved: [JiraIssue] = []
        if let jira {
            moved = (try? await jira.search(Standup.movedJQL(since: Standup.previousWorkdayStart(before: now)), max: 30)) ?? []
        }
        return Standup.build(github: f.github, plan: plan, moved: moved, projects: projectKeys, now: now)
    }

    func copyStandup(_ text: String) {
        copy(text)
        standupDraft = nil
        actionMessage = "Copied your standup."
    }

    func postStandup(_ text: String) {
        guard let slack, let channel = standupDraft?.slackChannel else { return }
        standupDraft?.posting = true
        Task {
            do {
                try await slack.postMessage(channel: channel, text: text)
                standupDraft = nil
                actionMessage = "Posted your standup to \(channel)."
            } catch {
                standupDraft?.posting = false
                actionMessage = "Couldn't post to \(channel): \(error)"
            }
        }
    }

    /// From the morning brief's "Copy standup" button.
    func copyStandupFromNotification() async {
        copy(await standupText())
        actionMessage = "Copied your standup."
    }

    func closePanel() {
        startDraft = nil
        standupDraft = nil
    }

    private func copy(_ string: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
    }

    /// Once a day, on the first refresh after the morning hour.
    private func maybeSendMorningBrief() {
        let hour = Pref.morningHourValue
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

    /// "Finish": fetches the ticket's real transitions and moves it to In Review (confirmed in the row).
    func finish(_ issue: JiraIssue) {
        guard let jira else { actionMessage = "Connect Jira in Settings first."; return }
        actionMessage = "Finishing \(issue.key)…"
        Task {
            do {
                let available = try await jira.transitions(for: issue.key)
                guard let target = StartWork.reviewTransition(available) else {
                    actionMessage = "\(issue.key) has no In Review transition (available: \(available.map(\.toStatus).joined(separator: ", ")))."
                    return
                }
                move(issue, with: target)
            } catch {
                actionMessage = "Couldn't finish \(issue.key): \(error)"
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
        slackIdentity = nil
        slackAnswered = []
        slackLastRun = nil
        slackRetryAfter = nil
        Task { await refresh() }
    }
}
