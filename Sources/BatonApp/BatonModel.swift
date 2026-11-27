import AppKit
import BatonCore
import BatonUI
import Foundation
import Observation
import SwiftUI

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
    static let openTaskAfterStart = "openTaskAfterStart"
    static let taskHotKey = "taskHotKey"               // ⌃⌥B opens the Task window ("where was I?")
    static let introSeen = "introSeen"                 // the full intro ran once
    static let launchSplash = "launchSplash"           // short splash on every launch
    static let claudePlanOnStart = "claudePlanOnStart" // Start also opens Claude Code in plan mode
    static let localRepoPath = "localRepoPath"         // your clone of the Start repo; empty = ~/Documents/<name>
    // On-device AI (Apple Intelligence). Everything defaults to on: it's free and stays on this Mac.
    static let aiReply = "aiReply"
    static let aiNudge = "aiNudge"
    static let aiAsk = "aiAsk"
    static let aiPolish = "aiPolish"
    static let aiWhy = "aiWhy"
    static let aiTicketCheck = "aiTicketCheck"
    static let aiVoice = "aiVoice"
    static let aiClipboard = "aiClipboard"         // Clipboard history + AI
    static let clipboardHotKey = "clipboardHotKey" // ClipboardHotKey raw value
    static let askHotKey = "askHotKey"                 // AskHotKey raw value
    static let newsPopups = "newsPopups"               // a card under the menu-bar icon when something new arrives
    static let promises = "promises"                   // track the promises you make in Slack (Promises.swift)

    static let defaultJiraSite = "https://quilthealth1.atlassian.net"
    static let defaultStartRepo = "quilthealth/platform"
    static let defaultMorningHour = 9
    static let defaultSlackThresholdHours = 2
    static let defaultSlackLookbackDays = 3
    static let defaultOpenTaskAfterStart = true
    static let defaultTaskHotKey = true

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
    static func bool(_ key: String, default fallback: Bool) -> Bool {
        defaults.object(forKey: key) as? Bool ?? fallback
    }

    static let defaultAIFeature = true
    static let defaultAskHotKey = AskHotKey.controlOptionA
    static func aiEnabled(_ key: String) -> Bool { bool(key, default: defaultAIFeature) }
    static var clipboardHotKeyValue: ClipboardHotKey {
        ClipboardHotKey(rawValue: string(clipboardHotKey, default: ClipboardHotKey.shiftCommandV.rawValue)) ?? .shiftCommandV
    }
    static var askHotKeyValue: AskHotKey { AskHotKey(rawValue: string(askHotKey, default: defaultAskHotKey.rawValue)) ?? defaultAskHotKey }

    static var openTaskAfterStartValue: Bool { bool(openTaskAfterStart, default: defaultOpenTaskAfterStart) }
    static var taskHotKeyValue: Bool { bool(taskHotKey, default: defaultTaskHotKey) }
    static var claudePlanOnStartValue: Bool { bool(claudePlanOnStart, default: true) }
    /// ~/Documents/platform for quilthealth/platform, unless set.
    static var defaultLocalRepoPath: String {
        let name = startRepoValue.split(separator: "/").last.map(String.init) ?? ""
        return (NSHomeDirectory() as NSString).appendingPathComponent("Documents/\(name)")
    }
    static var localRepoPathValue: String {
        (string(localRepoPath, default: defaultLocalRepoPath) as NSString).expandingTildeInPath
    }
    /// The clone, when it exists and is a git repo.
    static var claudeFolder: String? {
        let path = localRepoPathValue
        return FileManager.default.fileExists(atPath: (path as NSString).appendingPathComponent(".git")) ? path : nil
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
    /// Valid org names only: a typo like "Å" is ignored (and flagged in Settings) instead of hiding every PR.
    static var orgList: [String] { GitHubClient.parseOrgs(defaults.string(forKey: orgs) ?? "quilthealth").valid }
}

@MainActor
@Observable
final class BatonModel {
    /// What the popover shows: the last built plan minus rows you just acted on (`pending`).
    private(set) var plan = Plan()
    /// Rows you just snoozed, merged or finished: they leave before the network confirms (PendingRemovals).
    private(set) var pending = PendingRemovals()
    private(set) var lastRefresh: Date?
    private(set) var refreshing = false
    private(set) var githubError: String?
    private(set) var jiraError: String?
    var actionMessage: String?
    /// Jira transitions loaded for the ticket being moved.
    private(set) var transitions: [String: [JiraTransition]] = [:]
    /// Distinct statuses on your open issues from the last fetch (for the Settings picker).
    private(set) var jiraStatusOptions: [JiraStatusOption] = []
    private(set) var jiraStatusesAreDefault = Pref.jiraStatusFilter.isDefault
    private(set) var slackError: String?
    /// The Start sheet / Standup sheet, while open.
    private(set) var startDraft: StartWorkDraft?
    private(set) var standupDraft: StandupDraft?
    /// The Finish sheet (FinishFlow.swift).
    var finishDraft: FinishDraft?

    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var projectKeys: Set<String> = []
    @ObservationIgnored private lazy var notifier: Notifier = {
        let n = Notifier()
        n.onCopyStandup = { [weak self] in Task { await self?.copyStandupFromNotification() } }
        return n
    }()
    /// The Task window's model (set by it); Start tells it which ticket you just started.
    @ObservationIgnored weak var task: TaskWindowModel?
    /// On-device AI panels and Ask Baton (set by it).
    @ObservationIgnored weak var ai: AIController?
    /// Whether the Slack token has chat:write (checked once per session, read-only).
    @ObservationIgnored private var slackCanPostCache: Bool?
    /// Last fetch, kept so a status-filter change re-plans without hitting the network.
    @ObservationIgnored private var lastFetch: (github: GitHubSnapshot, mine: [JiraIssue], linked: [String: JiraIssue])?
    /// The plan as fetched, before `pending` hides anything.
    @ObservationIgnored private var builtPlan = Plan()
    /// Plan items already on screen or announced this session (PlanNewsDetector).
    @ObservationIgnored private var seenItems: Set<String> = []
    /// Sources whose first load has happened: that load seeds `seenItems` instead of announcing everything.
    @ObservationIgnored private var seededNews: Set<NewsSource> = []
    enum NewsSource { case github, slack }

    // Slack: everything stays in memory except the snooze/handled keys (no message text is stored or logged).
    @ObservationIgnored private var slackItems: [SlackItem] = []
    /// Promise tracker: what you told people you'd do (saved on this Mac, PromiseStore).
    @ObservationIgnored private let promiseStore = PromiseStore(file: PromiseStore.defaultFile)
    @ObservationIgnored private lazy var promiseData = promiseStore.load()
    /// DM channel id → the other person's user id (to say who a promise is for).
    @ObservationIgnored private var dmPartners: [String: String] = [:]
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

    var githubToken: String? {
        let source = Pref.defaults.string(forKey: Pref.githubSource) ?? "cli"
        return source == "token" ? Keychain.get(Pref.githubTokenAccount) : GitHubCLI.token()
    }

    private var github: GitHubClient? { githubToken.map { GitHubClient(token: $0) } }

    private var slack: SlackClient? {
        Keychain.get(Pref.slackTokenAccount).map { SlackClient(token: $0) }
    }

    var jira: JiraClient? {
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
        replan(announcing: .github)
        lastRefresh = Date()
        maybeSendMorningBrief()
        Task { await refreshSlack() }
    }

    /// Rebuilds the plan from the last fetch (e.g. after the status filter changes). `announcing`: fresh data
    /// from that source, so anything new pops up under the menu-bar icon (NewsPopup).
    func replan(announcing source: NewsSource? = nil) {
        let filter = Pref.jiraStatusFilter
        jiraStatusesAreDefault = filter.isDefault
        guard let f = lastFetch else { return }
        var built = Planner.build(github: f.github, myIssues: f.mine, linkedIssues: f.linked, projects: projectKeys,
                                  jiraStatuses: filter, slack: SlackRadar.visible(slackItems, hidden: slackHidden, now: Date()),
                                  promises: Pref.bool(Pref.promises, default: true) ? promiseData.promises : [])
        // Jira in the popover is only To Do + In Progress: no "Done — move it" section.
        built.move = []
        builtPlan = built
        pending.settle(with: built)
        publish()
        noticeNews(in: built, from: source)
        remindPromises()
    }

    /// Only fresh fetches announce: a status-filter change or a snooze just marks what's visible as seen. Each
    /// source's first load (launch, or a newly connected account) is seeded silently.
    private func noticeNews(in built: Plan, from source: NewsSource?) {
        guard let source, seededNews.contains(source) else {
            if let source { seededNews.insert(source) }
            seenItems.formUnion(PlanNewsDetector.ids(in: built))
            return
        }
        let (news, seen) = PlanNewsDetector.news(in: built, seen: seenItems)
        seenItems = seen
        guard !news.isEmpty, Pref.bool(Pref.newsPopups, default: true) else { return }
        NewsPopup.shared.show(news)
    }

    // MARK: - Leaving rows

    /// How long a row shows what happened ("Snoozed for 2 hours") before it collapses.
    static let acknowledgeFor: Duration = .milliseconds(600)

    /// Every change to the rows goes through here, animated: leaving rows close up, new ones open, the popover
    /// follows. Reduce Motion: no movement (rows you act on fade in place first, PlanRow).
    private func publish() {
        let next = pending.apply(to: builtPlan)
        guard next != plan else { return }
        withAnimation(PlanMotion.list(reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)) { plan = next }
    }

    /// Optimistic removal: the rows show `exit` at once, then leave; `restore` brings them back if the action fails.
    func leave(_ ids: [String], _ exit: RowExit) {
        guard !ids.isEmpty else { return }
        for id in ids { pending.acknowledge(id, exit) }
        Task { [weak self] in
            try? await Task.sleep(for: Self.acknowledgeFor)
            guard let self else { return }
            for id in ids { self.pending.hide(id) }
            self.publish()
        }
    }

    func restore(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        for id in ids { pending.restore(id) }
        publish()
    }

    /// A ticket's rows, unless the status it's moving to still shows in My tickets (then it just regroups on refresh).
    func ticketRows(_ key: String, movingTo status: String? = nil, category: JiraIssue.Category = .inProgress) -> [String] {
        if let status, Pref.jiraStatusFilter.includes(status: status, category: category) { return [] }
        return builtPlan.items.filter { $0.issue?.key == key && ($0.kind == .work || $0.kind == .move(to: .done)
                                                                    || $0.kind == .move(to: .inProgress)) }.map(\.id)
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

            // 1. DMs and group DMs: is the latest message from someone else (top level or in a thread), with nothing
            //    from you after it anywhere in the conversation, and no reaction or thread reply from you?
            let direct = try await slack.directConversations()
            for c in direct { if let user = c.user { dmPartners[c.id] = user } }
            /// Teammates' messages that may ask you to do something, and whole DM exchanges (action items).
            var asks: [SlackMatch] = []
            var exchanges: [(conversation: SlackConversation, messages: [SlackMessage])] = []
            for c in SlackRadar.recent(direct) {
                let history = try await slack.history(channel: c.id, oldest: now.addingTimeInterval(-rules.lookBack))
                var threads: [SlackMessage] = []
                for ts in SlackRadar.threadsToRead(history, now: now, rules: rules) {
                    threads += try await slack.replies(channel: c.id, thread: ts, oldest: ts)
                }
                if let item = SlackRadar.unansweredDM(c, history: history, threads: threads, me: me.userId, teamId: me.teamId,
                                                      now: now, rules: rules) {
                    found.append(item)
                }
                asks += SlackRadar.asksForYou(in: history + threads, conversation: c, me: me.userId,
                                              since: now.addingTimeInterval(-PromiseDetector.lookBack))
                exchanges.append((c, history + threads))
            }

            // 2. @-mentions in channels: did you react or reply in the thread after it?
            let mentions = try await slack.searchMentions(of: me.userId, after: now.addingTimeInterval(-rules.lookBack))
            asks += mentions.filter { $0.user != me.userId }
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

            // 3. Action items: what you said you'd do (your sent messages) and what teammates asked of you.
            if Pref.bool(Pref.promises, default: true) {
                try await trackPromises(slack, me: me, asks: asks, exchanges: exchanges, now: now)
            }
        } catch SlackClient.Failure.rateLimited(let seconds) {
            slackRetryAfter = Date().addingTimeInterval(max(seconds, 30))   // keep the last results; try again later
        } catch {
            slackError = "\(error)"
        }
        replan(announcing: slackError == nil ? .slack : nil)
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

    // MARK: - Promises

    /// Reads the messages you sent in the last few days: new commitments are added (each message is checked once,
    /// confirmed by the on-device model when it's available), and a later "done" / "listo" in the same conversation
    /// marks an open promise kept.
    private func trackPromises(_ slack: SlackClient, me: SlackIdentity, asks: [SlackMatch],
                               exchanges: [(conversation: SlackConversation, messages: [SlackMessage])], now: Date) async throws {
        let mine = try await slack.searchOwnMessages(of: me.userId, after: now.addingTimeInterval(-PromiseDetector.lookBack))
            .filter { $0.user == nil || $0.user == me.userId }
            .sorted { $0.ts < $1.ts }
        var data = promiseData

        // Whole exchanges first ("Reunámonos en 30 mins? / ¿a las 11? / Sí / Listo"): the context makes the action
        // item. Their messages aren't read one by one afterwards. An exchange that's still going (last message under
        // `exchangeGap` ago) is left for a later refresh, so a "yes" that's still coming isn't missed.
        var covered = Set<String>()
        let since = now.addingTimeInterval(-PromiseDetector.lookBack)
        for (c, messages) in exchanges {
            let lines = messages.filter { $0.isHuman && $0.date >= since && $0.user != nil }
                .map { PromiseDetector.Line(ts: $0.ts, user: $0.user!, text: SlackRadar.snippet($0.text, names: slackNames, limit: 400)) }
            let agreements = PromiseDetector.agreements(in: lines, me: me.userId)
            for a in agreements {
                let keys = a.lines.map { "\(c.id):\($0.ts)" }
                covered.formUnion(keys)
                let id = "\(c.id):\(a.ts)"
                guard data.checked["exchange:\(id)"] == nil, !data.promises.contains(where: { $0.id == id }) else { continue }
                var title: String?
                if let model = ai?.model, model.availability.isAvailable {
                    for user in Set(a.lines.map(\.user)) where user != me.userId && slackNames[user] == nil {
                        if let name = try? await slack.userName(user) { slackNames[user] = name }
                    }
                    let transcript = a.lines.map { "\($0.user == me.userId ? "You" : slackNames[$0.user] ?? "Teammate"): \($0.text)" }
                        .joined(separator: "\n")
                    if let answer = try? await model.complete(PromiseAI.exchangePrompt(transcript)) {
                        let verdict = PromiseAI.parse(answer, sentence: transcript)
                        guard verdict.isPromise else {
                            data.checked["exchange:\(id)"] = now
                            continue
                        }
                        title = verdict.title
                    }
                }
                data.checked["exchange:\(id)"] = now
                data.promises.append(Promise(channelId: c.id, ts: a.ts, teamId: me.teamId,
                                             to: await promiseRecipient(SlackMatch(channelId: c.id, place: c.isGroup ? .groupDM : .dm,
                                                                                   ts: a.ts, threadTs: nil, user: nil, text: "",
                                                                                   permalink: nil), slack: slack),
                                             text: a.sentence, title: title,
                                             askedBy: nil, made: SlackRadar.date(a.ts), due: a.due, duePhrase: a.phrase,
                                             nudged: a.due <= now))
            }
            // A proposal still waiting for its yes: don't read those messages on their own yet.
            covered.formUnion(PromiseDetector.awaitingAgreement(in: lines, me: me.userId, now: now).map { "\(c.id):\($0)" })
        }

        for m in mine where !covered.contains(m.key) {
            let sent = SlackRadar.date(m.ts)
            let text = SlackRadar.snippet(m.text, names: slackNames.merging([me.userId: "you"]) { $1 }, limit: 400)
            if PromiseDetector.looksDone(text) {
                for i in data.promises.indices where data.promises[i].status == .open
                    && data.promises[i].channelId == m.channelId && data.promises[i].threadTs == m.threadTs
                    && SlackRadar.date(data.promises[i].ts) < sent {
                    data.promises[i].status = .kept
                }
            }
            guard data.checked[m.key] == nil else { continue }
            data.checked[m.key] = now
            // Already an action item (open, done or removed): never again, even when re-read under new rules.
            guard !data.promises.contains(where: { $0.id == m.key }),
                  let found = PromiseDetector.find(in: text, sentAt: sent) else { continue }
            var title: String?
            if let model = ai?.model, model.availability.isAvailable,
               let answer = try? await model.complete(PromiseAI.prompt(found.sentence)) {
                let verdict = PromiseAI.parse(answer, sentence: found.sentence)
                guard verdict.isPromise else { continue }
                title = verdict.title
            }
            data.promises.append(Promise(channelId: m.channelId, ts: m.ts, threadTs: m.threadTs, teamId: me.teamId,
                                         to: await promiseRecipient(m, slack: slack), text: found.sentence, title: title,
                                         made: sent, due: found.due, duePhrase: found.phrase,
                                         nudged: PromiseDetector.isPastDue(found, now: now), permalink: m.permalink))
        }
        // What teammates asked you (DMs, and mentions in channels and group DMs).
        for m in asks.sorted(by: { $0.ts < $1.ts }) where data.checked[m.key] == nil && !covered.contains(m.key)
            && !data.promises.contains(where: { $0.id == m.key }) {
            data.checked[m.key] = now
            let sent = SlackRadar.date(m.ts)
            guard now.timeIntervalSince(sent) <= PromiseDetector.lookBack, let from = m.user,
                  let found = PromiseDetector.findRequest(in: SlackRadar.snippet(m.text, names: slackNames.merging([me.userId: "you"]) { $1 }, limit: 400),
                                                          sentAt: sent)
            else { continue }
            var title: String?
            if let model = ai?.model, model.availability.isAvailable,
               let answer = try? await model.complete(PromiseAI.requestPrompt(found.sentence)) {
                let verdict = PromiseAI.parse(answer, sentence: found.sentence)
                guard verdict.isPromise else { continue }
                title = verdict.title
            }
            if slackNames[from] == nil, let name = try? await slack.userName(from) { slackNames[from] = name }
            let asker = slackNames[from] ?? m.userName ?? "A teammate"
            // You may have answered "listo" in the same conversation since: it's done.
            let done = mine.contains { $0.channelId == m.channelId && $0.threadTs == m.threadTs && $0.ts > m.ts
                && PromiseDetector.looksDone(SlackRadar.snippet($0.text, names: slackNames, limit: 400)) }
            // Sent twice (or edited and re-sent): one action item.
            if data.promises.contains(where: { $0.channelId == m.channelId && $0.text == found.sentence
                && abs($0.made.timeIntervalSince(sent)) < 3_600 }) { continue }
            data.promises.append(Promise(channelId: m.channelId, ts: m.ts, threadTs: m.threadTs, teamId: me.teamId,
                                         to: await promiseRecipient(m, slack: slack), text: found.sentence, title: title,
                                         askedBy: asker, made: sent, due: found.due, duePhrase: found.phrase,
                                         status: done ? .kept : .open, nudged: PromiseDetector.isPastDue(found, now: now),
                                         permalink: m.permalink))
        }
        guard data != promiseData else { return }
        promiseData = data
        try? promiseStore.save(data)
    }

    /// "Harold Sipe" for a DM, "#product" for a channel, "a group DM".
    private func promiseRecipient(_ m: SlackMatch, slack: SlackClient) async -> String {
        switch m.place {
        case .channel(let name): return "#\(name)"
        case .groupDM: return "a group DM"
        case .dm:
            guard let user = dmPartners[m.channelId] else { return "a DM" }
            if slackNames[user] == nil, let name = try? await slack.userName(user) { slackNames[user] = name }
            return slackNames[user] ?? "a DM"
        }
    }

    func keepPromise(_ p: Promise) {
        updatePromise(p.id) { $0.status = .kept }
        leave(["promise:\(p.id)"], RowExit(symbol: "checkmark.circle.fill", label: "Done — nice"))
    }

    func dropPromise(_ p: Promise) {
        updatePromise(p.id) { $0.status = .dropped }
        leave(["promise:\(p.id)"], RowExit(symbol: "xmark.circle", label: "Removed", positive: false))
    }

    /// Tomorrow at the same time (at least 11:00): the row stays, with its new deadline.
    func postponePromise(_ p: Promise) {
        let cal = Calendar.current
        let base = cal.date(byAdding: .day, value: 1, to: max(p.due, Date())) ?? p.due
        let hour = max(cal.component(.hour, from: p.due), 11)
        let due = cal.date(bySettingHour: hour, minute: 0, second: 0, of: base) ?? base
        updatePromise(p.id) { $0.due = due; $0.duePhrase = "pushed to tomorrow"; $0.nudged = false }
        actionMessage = "Pushed to \(due.formatted(.dateTime.weekday(.wide).hour().minute())). Tell \(p.to) if they're waiting on it."
        replan()
    }

    private func updatePromise(_ id: String, _ change: (inout Promise) -> Void) {
        guard let i = promiseData.promises.firstIndex(where: { $0.id == id }) else { return }
        change(&promiseData.promises[i])
        try? promiseStore.save(promiseData)
    }

    /// A card under the menu-bar icon about an hour before a promise is due (once per promise).
    private func remindPromises() {
        guard Pref.bool(Pref.promises, default: true) else { return }
        let open = promiseData.promises.filter { $0.status == .open }
        let news = PlanNewsDetector.promiseReminders(open, now: Date())
        guard !news.isEmpty else { return }
        for n in news { updatePromise(String(n.id.dropFirst("promise:".count))) { $0.nudged = true } }
        if Pref.bool(Pref.newsPopups, default: true) { NewsPopup.shared.show(news) }
    }

    func snoozeSlack(_ item: SlackItem) {
        hideSlack(item, for: Self.snooze, RowExit(symbol: "moon.zzz.fill", label: "Snoozed for 2 hours", positive: false))
    }
    func markSlackHandled(_ item: SlackItem) {
        hideSlack(item, for: Self.handledFor, RowExit(symbol: "checkmark.circle.fill", label: "Marked handled"))
    }

    /// Saved at once; the row shows `exit`, then leaves (the next replan drops it for good).
    private func hideSlack(_ item: SlackItem, for duration: TimeInterval, _ exit: RowExit) {
        slackHidden = SlackRadar.pruned(slackHidden, now: Date())
        slackHidden[item.id] = Date().addingTimeInterval(duration)
        Pref.setSlackHidden(slackHidden)
        let ids = builtPlan.items.filter { $0.slack?.id == item.id }.map(\.id)
        if ids.isEmpty { replan() } else { leave(ids, exit) }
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
        ai?.closePanels()
        startDraft = StartWorkDraft(issue: issue, branch: StartWork.branchName(prefix: prefix, key: issue.key, summary: issue.summary),
                                    repo: repo, offerMove: jira != nil && StartWork.offersMove(issue))
        startDraft?.claudeFolder = Pref.claudeFolder
        ai?.checkTicket(issue)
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
        guard githubToken != nil else { return }
        startDraft = nil
        actionMessage = "Creating \(request.branch)…"
        Task {
            do { actionMessage = try await performStart(request) } catch { actionMessage = error.localizedDescription }
        }
    }

    /// Creates the branch, moves the ticket (if asked), copies `git switch`. Returns the summary line.
    private func performStart(_ request: StartWorkRequest) async throws -> String {
        guard let token = githubToken else { throw AskActionError("Sign in to GitHub first.") }
        let key = request.issue.key
        let rest = GitHubREST(token: token)
        var parts: [String] = []
        do {
            let sha = try await rest.headSHA(repo: request.repo, branch: request.base)
            switch try await rest.createBranch(repo: request.repo, name: request.branch, sha: sha) {
            case .created: parts.append("Created \(request.branch) from \(request.base).")
            case .alreadyExists: parts.append("\(request.branch) already exists, so Baton used it.")
            }
        } catch {
            throw AskActionError("Couldn't create \(request.branch): \(error)")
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
        if let folder = request.planInFolder {
            do {
                try openClaudePlan(request, folder: folder)
                parts.append("Opened Claude Code to plan \(key) — approve the plan there.")
            } catch {
                parts.append("Couldn't open Claude Code: \(error.localizedDescription)")
            }
        } else {
            copy(StartWork.checkoutCommand(branch: request.branch))
            parts.append("Copied the git switch command; paste it in Terminal.")
        }
        task?.didStart(key, open: Pref.openTaskAfterStartValue)
        await refresh()
        return parts.joined(separator: " ")
    }

    /// Writes the prompt and a `.command` script, then opens it in Terminal: a new Claude Code session in plan mode.
    private func openClaudePlan(_ request: StartWorkRequest, folder: String) throws {
        let dir = ClaudeSessions.root
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try ClaudeSessions.writeHooks()
        let key = request.issue.key
        let promptFile = dir.appendingPathComponent("\(key)-plan.md")
        try ClaudePlan.prompt(issue: request.issue, branch: request.branch, base: request.base)
            .write(to: promptFile, atomically: true, encoding: .utf8)
        let script = dir.appendingPathComponent("\(key).command")
        try ClaudePlan.script(folder: folder, branch: request.branch, promptFile: promptFile.path, name: "\(key) plan", key: key,
                              statusRoot: ClaudeSessions.statusRoot.path, settingsFile: ClaudeSessions.hooksFile.path)
            .write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        guard let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else {
            throw AskActionError("Terminal isn't installed.")
        }
        NSWorkspace.shared.open([script], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration())
    }

    // MARK: - Standup (copy is local; posting needs a confirmation)

    func openStandup() {
        startDraft = nil
        ai?.closePanels()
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
        finishDraft = nil
        ai?.closePanels()
    }

    func copy(_ string: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
    }

    /// Once a day after the morning hour, when you're at the Mac (MorningBriefController).
    private func maybeSendMorningBrief() {
        MorningBriefController.shared.showIfDue()
    }

    /// The brief's copy in Notification Center (sent when the card shows, so it's never sent to an empty room).
    func sendMorningBriefNotification() {
        notifier.morningBrief(plan)
    }

    // MARK: - Actions (always triggered by an explicit click + confirmation in the UI)

    func merge(_ pr: PullRequest) {
        guard let github else { return }
        actionMessage = "Merging \(pr.shortName)…"
        // The PR's rows leave now; GitHub's search can lag a merge, so they stay hidden until it catches up.
        let ids = builtPlan.items.filter { $0.pr?.id == pr.id }.map(\.id)
        leave(ids, RowExit(symbol: "checkmark.circle.fill", label: "Merging…"))
        Task {
            do {
                try await github.merge(pr)
                actionMessage = "Merged \(pr.shortName) (\(pr.defaultMergeMethod.lowercased()))."
                await refresh()
            } catch {
                restore(ids)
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
        let ids = ticketRows(issue.key, movingTo: transition.toStatus, category: transition.toCategory)
        leave(ids, RowExit(symbol: "checkmark.circle.fill", label: "Moving to \(transition.toStatus)…"))
        Task {
            do {
                try await jira.transition(issue.key, to: transition)
                actionMessage = "\(issue.key) → \(transition.toStatus)"
                transitions[issue.key] = nil
                await refresh()
            } catch {
                restore(ids)
                actionMessage = "Couldn't move \(issue.key): \(error)"
            }
        }
    }

    /// "Finish": fetches the ticket's real transitions and moves it to In Review (confirmed in the row).
    func finish(_ issue: JiraIssue) {
        guard let jira else { actionMessage = "Connect Jira in Settings first."; return }
        actionMessage = "Finishing \(issue.key)…"
        let ids = ticketRows(issue.key)
        leave(ids, RowExit(symbol: "checkmark.circle.fill", label: "Moving to In Review…"))
        Task {
            do {
                let available = try await jira.transitions(for: issue.key)
                guard let target = StartWork.reviewTransition(available) else {
                    restore(ids)
                    actionMessage = "\(issue.key) has no In Review transition (available: \(available.map(\.toStatus).joined(separator: ", ")))."
                    return
                }
                // Still listed in that status? Then the row stays and regroups on refresh.
                if Pref.jiraStatusFilter.includes(status: target.toStatus, category: target.toCategory) { restore(ids) }
                actionMessage = "Moving \(issue.key) to \(target.toStatus)…"
                try await jira.transition(issue.key, to: target)
                actionMessage = "\(issue.key) → \(target.toStatus)"
                transitions[issue.key] = nil
                await refresh()
            } catch {
                restore(ids)
                actionMessage = "Couldn't finish \(issue.key): \(error)"
            }
        }
    }

    func open(_ url: URL) { NSWorkspace.shared.open(url) }

    // MARK: - Task window support (read-only fetches; actions reuse the ones above)

    var myIssues: [JiraIssue] { lastFetch?.mine ?? [] }
    var githubSnapshot: GitHubSnapshot? { lastFetch?.github }
    var projectKeySet: Set<String> { projectKeys }
    var slackConfigured: Bool { slack != nil }
    /// A ticket Baton already knows (yours, or linked from a PR).
    func knownIssue(_ key: String) -> JiraIssue? {
        lastFetch.flatMap { $0.mine.first { $0.key == key } ?? $0.linked[key] }
    }

    func issueDetail(_ key: String) async throws -> JiraIssueDetail {
        guard let jira else { throw JiraClient.Failure.http(401, "Connect Jira in Settings") }
        return try await jira.issueDetail(key)
    }

    /// Up to 5 recent Slack messages mentioning `key`, with sender names (cached for the session). Nil when
    /// Slack isn't connected. Read-only: one `search.messages` plus a few `users.info` lookups.
    func slackMentions(of key: String) async throws -> [SlackItem]? {
        guard let slack else { return nil }
        let me: SlackIdentity
        if let id = slackIdentity { me = id } else { me = try await slack.authTest(); slackIdentity = me }
        let matches = try await slack.searchMessages(TaskSlack.query(for: key))
        let ids = Set(matches.prefix(10).flatMap { [$0.user].compactMap { $0 } + SlackRadar.mentionedUsers(in: $0.text) })
            .subtracting(slackNames.keys).subtracting([me.userId])
        for id in ids.sorted().prefix(10) {
            if let name = try? await slack.userName(id) { slackNames[id] = name }
        }
        var names = slackNames
        names[me.userId] = "you"
        return TaskSlack.mentions(of: key, in: matches, teamId: me.teamId, names: names)
    }

    /// The popover's and the Task window's actions (one mapping, so both confirm the same way).
    func planActions(openSettings: @escaping () -> Void, openTask: ((String) -> Void)?) -> PlanActions {
        var actions = PlanActions(
            // The Refresh button also reads Slack right away (unanswered messages, action items), instead of
            // waiting out the 5-minute Slack interval the timer keeps to; even if GitHub is failing.
            refresh: {
                Task { await self.refreshSlack(force: true) }
                Task { await self.refresh() }
            },
            merge: { self.merge($0) },
            loadTransitions: { self.loadTransitions($0) },
            move: { self.move($0, with: $1) },
            open: { self.open($0) },
            clearMessage: { self.clearMessage() },
            openSettings: openSettings,
            quit: { NSApp.terminate(nil) },
            prepareStart: { self.prepareStart($0) },
            startWork: { self.startWork($0) },
            openStandup: { self.openStandup() },
            copyStandup: { self.copyStandup($0) },
            postStandup: { self.postStandup($0) },
            closePanel: { self.closePanel() },
            openSlack: { self.openSlack($0) },
            snoozeSlack: { self.snoozeSlack($0) },
            markSlackHandled: { self.markSlackHandled($0) },
            finish: { self.finish($0) },
            openTask: openTask)
        actions.prepareFinish = { self.prepareFinish($0) }
        actions.confirmFinish = { self.confirmFinish($0) }
        actions.openTerminal = { ClaudeSessions.shared.openTerminal() }
        actions.keepPromise = { self.keepPromise($0) }
        actions.postponePromise = { self.postponePromise($0) }
        actions.dropPromise = { self.dropPromise($0) }
        ai?.wire(&actions)
        return actions
    }

    func copyToClipboard(_ string: String, announce: Bool = false) {
        copy(string)
        if announce { actionMessage = "Copied \(string)" }
    }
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

    // MARK: - On-device AI support (reads; the writes below run only from a confirmed proposal or dialog)

    var linkedIssues: [String: JiraIssue] { lastFetch?.linked ?? [:] }
    var githubTokenForAI: String? { githubToken }
    var slackForAI: SlackClient? { slack }

    func announce(_ message: String?) { actionMessage = message }

    /// Lets the AI controller update the open sheets (Polish streams into the standup; Ticket check into Start).
    func updateStandup(_ change: (inout StandupDraft) -> Void) {
        guard var d = standupDraft else { return }
        change(&d)
        standupDraft = d
    }
    func updateStart(for key: String, _ change: (inout StartWorkDraft) -> Void) {
        guard var d = startDraft, d.issue.key == key else { return }
        change(&d)
        startDraft = d
    }

    /// Everything Ask Baton's tools may read.
    func askContext(nudgedToday: Set<String>) -> AskContext {
        AskContext(plan: plan, myIssues: myIssues, linked: linkedIssues, github: lastFetch?.github, projects: projectKeys,
                   nudgedToday: nudgedToday)
    }

    /// The deterministic standup text (paragraph), for Ask Baton.
    func standupParagraph() async -> String { await buildStandup()?.text(.paragraph) ?? Standup.nothing }

    /// Whether the Slack token may post (chat:write), from the scopes header of auth.test. Cached per session.
    func slackCanPost() async -> Bool {
        if let cached = slackCanPostCache { return cached }
        guard let slack, let scopes = try? await slack.grantedScopes() else { return false }
        slackCanPostCache = scopes.contains("chat:write")
        return slackCanPostCache ?? false
    }

    /// The conversation around an unanswered message, oldest first: the thread for mentions and threaded DMs, else
    /// the DM's recent history. Also returns the raw texts (with URLs) for finding linked PRs and tickets. Read-only.
    func slackThread(_ item: SlackItem) async throws -> (lines: [ThreadLine], raw: [String]) {
        guard let slack else { return ([], []) }
        let me: SlackIdentity
        if let id = slackIdentity { me = id } else { me = try await slack.authTest(); slackIdentity = me }
        var messages: [SlackMessage]
        if case .mention = item.place {
            let root = item.threadTs ?? item.ts
            messages = try await slack.replies(channel: item.channelId, thread: root, oldest: root, limit: 30)
        } else if let thread = item.threadTs {
            messages = try await slack.replies(channel: item.channelId, thread: thread, oldest: thread, limit: 30)
        } else {
            messages = try await slack.history(channel: item.channelId, oldest: item.date.addingTimeInterval(-3 * 86_400), limit: 15)
        }
        messages = messages.filter(\.isHuman).sorted { $0.date < $1.date }
        let ids = Set(messages.flatMap { [$0.user].compactMap { $0 } + SlackRadar.mentionedUsers(in: $0.text) })
            .subtracting(slackNames.keys).subtracting([me.userId])
        for id in ids.sorted().prefix(10) {
            if let name = try? await slack.userName(id) { slackNames[id] = name }
        }
        var names = slackNames
        names[me.userId] = "you"
        let lines = messages.map { m in
            ThreadLine(author: m.user.flatMap { names[$0] } ?? "Someone", text: SlackRadar.snippet(m.text, names: names, limit: 500),
                       isMe: m.user == me.userId)
        }
        return (lines, messages.map(\.text))
    }

    /// Replies in the message's thread (after the panel's confirmation), then marks it handled.
    func sendSlackReply(_ item: SlackItem, text: String) async throws {
        guard let slack else { throw AskActionError("Connect Slack in Settings first.") }
        try await slack.postMessage(channel: item.channelId, text: text, threadTs: item.threadTs ?? item.ts)
        markSlackHandled(item)
    }

    /// Ask Baton's "Move to In Review" (after the panel's confirm).
    func finishNow(_ issue: JiraIssue) async throws -> String {
        guard let jira else { throw AskActionError("Connect Jira in Settings first.") }
        let available = try await jira.transitions(for: issue.key)
        guard let target = StartWork.reviewTransition(available) else {
            throw AskActionError("\(issue.key) has no In Review transition.")
        }
        try await jira.transition(issue.key, to: target)
        await refresh()
        return "\(issue.key) → \(target.toStatus)"
    }

    /// Ask Baton's "Merge" (after the panel's confirm).
    func mergeNow(_ pr: PullRequest) async throws -> String {
        guard let github else { throw AskActionError("Sign in to GitHub first.") }
        try await github.merge(pr)
        await refresh()
        return "Merged \(pr.shortName)"
    }

    /// Ask Baton's "Start": the same branch name and repo the Start sheet would suggest, created after the confirm.
    func startNow(_ issue: JiraIssue) async throws -> String {
        guard let token = githubToken else { throw AskActionError("Sign in to GitHub first.") }
        let repo = Pref.startRepoValue
        guard StartWork.isValidRepo(repo) else { throw AskActionError("Fix the repository in Settings → Start work.") }
        let prefix = Pref.branchPrefixValue ?? inferredBranchPrefix ?? ""
        let base = try await GitHubREST(token: token).defaultBranch(repo: repo)
        let request = StartWorkRequest(issue: issue, branch: StartWork.branchName(prefix: prefix, key: issue.key, summary: issue.summary),
                                       repo: repo, base: base, moveToInProgress: jira != nil && StartWork.offersMove(issue),
                                       planInFolder: Pref.claudePlanOnStartValue ? Pref.claudeFolder : nil)
        return try await performStart(request)
    }

    /// Comments on a PR (after a confirmation).
    func commentOnPR(_ pr: PullRequest, body: String) async throws {
        guard let token = githubToken else { throw AskActionError("Sign in to GitHub first.") }
        try await GitHubREST(token: token).comment(repo: pr.repo, number: pr.number, body: body)
    }

    /// Called after settings change.
    func reconfigure() {
        slackCanPostCache = nil
        projectKeys = []
        slackIdentity = nil
        slackAnswered = []
        slackLastRun = nil
        slackRetryAfter = nil
        Task { await refresh() }
    }
}
