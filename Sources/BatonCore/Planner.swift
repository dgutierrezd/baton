import Foundation

/// Finds Jira keys (QL-2043) in PR titles, bodies and branch names.
public enum JiraKeys {
    static let pattern = try! NSRegularExpression(pattern: #"(?<![A-Za-z0-9])([A-Z][A-Z0-9]{1,9})-(\d{1,7})(?![0-9])"#)
    /// Look-alikes that aren't tickets when project keys are unknown.
    static let notTickets: Set<String> = ["UTF", "ISO", "SHA", "RFC", "CVE", "HTTP", "TLS", "AES", "RSA", "GPT", "COVID", "IPV"]

    /// Unique keys in first-seen order. With `projects`, only keys of those projects count.
    public static func find(in texts: [String], projects: Set<String> = []) -> [String] {
        var seen: [String] = []
        for text in texts {
            let ns = text as NSString
            for m in pattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                let project = ns.substring(with: m.range(at: 1)).uppercased()
                let key = "\(project)-\(ns.substring(with: m.range(at: 2)))"
                let valid = projects.isEmpty ? !notTickets.contains(project) : projects.contains(project)
                if valid && !seen.contains(key) { seen.append(key) }
            }
        }
        return seen
    }

    static let exact = try! NSRegularExpression(pattern: #"^[A-Z][A-Z0-9]{1,9}-\d{1,7}$"#)

    /// "QL-2043" and nothing else (safe for URL paths and file names).
    public static func isKey(_ s: String) -> Bool {
        exact.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) != nil
    }

    /// Branches use lowercase (dgutierrez/ql-2043-fix); upper-case them before matching.
    public static func find(in pr: PullRequest, projects: Set<String> = []) -> [String] {
        find(in: [pr.title, pr.body, pr.branch.uppercased()], projects: projects)
    }
}

/// One thing on today's plan.
public struct PlanItem: Identifiable, Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case merge                      // your PR is ready: approved + all checks passed
        case fix(String)                // your PR needs you: changes requested / failing checks / conflicts
        case review                     // someone asked for your review
        case reReview                   // new commits since your review
        case work                       // a Jira issue assigned to you
        case move(to: JiraIssue.Category)  // ticket status is behind the code
        case waiting                    // your PR is waiting on reviewers
        case slack                      // a Slack message that looks unanswered
        case promise                    // something you told someone you'd do (Promises.swift)
    }

    public let kind: Kind
    public let pr: PullRequest?
    public let issue: JiraIssue?
    /// When the clock started (for "waiting 2d").
    public let since: Date
    public var slack: SlackItem? = nil
    public var promise: Promise? = nil

    public var id: String {
        switch kind {
        case .move: "move:\(issue?.key ?? "")"
        case .work: "work:\(issue?.key ?? "")"
        case .slack: "slack:\(slack?.id ?? "")"
        case .promise: "promise:\(promise?.id ?? "")"
        default: "\(kind):\(pr?.id ?? issue?.key ?? "")"
        }
    }

    public var title: String {
        if let slack { return "\(slack.fromName) · \(slack.placeLabel)" }
        if let promise { return promise.title }
        if let pr, !isIssueFirst { return pr.title }
        return issue.map { "\($0.key) \($0.summary)" } ?? pr?.title ?? ""
    }

    var isIssueFirst: Bool {
        switch kind { case .work, .move: true; default: false }
    }
}

/// The day, in the order you should spend it.
public struct Plan: Sendable, Equatable {
    /// Others are blocked on you, or you can ship now.
    public var now: [PlanItem] = []
    /// "My tickets": your Jira issues in the statuses you chose (default To Do + In Progress), in progress first.
    public var later: [PlanItem] = []
    /// Tickets whose status is behind the code (PR merged → ticket not Done, etc.).
    public var move: [PlanItem] = []
    /// Your PRs waiting on other people.
    public var waiting: [PlanItem] = []
    /// Promises you made in Slack that are still open: overdue first, then by deadline.
    public var promises: [PlanItem] = []
    /// Keys of tickets in "My tickets" you can start a branch for: To Do, or In Progress with no open PR.
    public var startable: Set<String> = []

    public init() {}

    /// People you're holding up: review requests, re-reviews and unanswered Slack messages.
    public var blockingCount: Int { now.filter { $0.kind == .review || $0.kind == .reReview || $0.kind == .slack }.count }

    public var summary: String {
        var parts: [String] = []
        if !now.isEmpty { parts.append("\(now.count) to do now") }
        if !later.isEmpty { parts.append("\(later.count) of your tickets") }
        if !move.isEmpty { parts.append("\(move.count) ticket\(move.count == 1 ? "" : "s") to move") }
        if !waiting.isEmpty { parts.append("\(waiting.count) waiting on others") }
        if !promises.isEmpty { parts.append("\(promises.count) action item\(promises.count == 1 ? "" : "s")") }
        return parts.isEmpty ? "Nothing needs you right now." : parts.joined(separator: " · ")
    }

    /// The single next best thing to do: ship or unblock first, then fix a ticket, then your own work.
    public var next: PlanItem? { now.first ?? move.first ?? later.first }

    /// A review request older than this turns the menu-bar icon orange.
    public static let staleReviewAfter: TimeInterval = 2 * 86_400

    /// What the menu-bar icon shows.
    public struct Attention: Sendable, Equatable {
        public enum Tone: Sendable, Equatable { case calm, ready, overdue }
        /// Everything that needs you now: the sum of `groups`.
        public let count: Int
        public let tone: Tone
        /// What kind of things they are (Claude, pull requests, reviews, Slack, Jira), in that order.
        public let groups: [AlertGroup]
        public init(count: Int, tone: Tone, groups: [AlertGroup] = []) {
            self.count = count; self.tone = tone; self.groups = groups
        }
    }

    /// Colour only when something can ship (ready) or has gone stale (overdue): a review waiting over two
    /// days, or one of your tickets past its due date. Overdue wins. `claude`: the live Claude Code sessions.
    public func attention(now date: Date = Date(), calendar: Calendar = .current,
                          claude: [ClaudeSessionStatus] = []) -> Attention {
        let startOfToday = calendar.startOfDay(for: date)
        let staleReview = self.now.contains {
            ($0.kind == .review || $0.kind == .reReview) && date.timeIntervalSince($0.since) > Self.staleReviewAfter
        }
        let pastDue = later.filter { ($0.issue?.due).map { $0 < startOfToday } ?? false }
        let tone: Attention.Tone = staleReview || !pastDue.isEmpty ? .overdue : self.now.contains { $0.kind == .merge } ? .ready : .calm
        let groups = alertGroups(claude: claude, pastDue: pastDue, now: date)
        return Attention(count: groups.reduce(0) { $0 + $1.count }, tone: tone, groups: groups)
    }

    private func alertGroups(claude: [ClaudeSessionStatus], pastDue: [PlanItem], now date: Date) -> [AlertGroup] {
        func phrase(_ n: Int, _ one: String, _ many: String) -> String? { n == 0 ? nil : "\(n) \(n == 1 ? one : many)" }
        func line(_ parts: [String?]) -> String { parts.compactMap { $0 }.joined(separator: " · ") }
        var groups: [AlertGroup] = []

        let sessions = claude.filter(\.needsAttention).sorted { $0.since < $1.since }
        if !sessions.isEmpty {
            groups.append(AlertGroup(kind: .claude, count: sessions.count,
                                     detail: sessions.map { "\($0.key): \($0.label)" }.joined(separator: "\n"),
                                     howTo: "Bring Terminal forward (the Claude button on the ticket) to approve the plan or answer Claude. When it says finished, review the changes and click Finish to open the PR."))
        }

        let merges = now.filter { $0.kind == .merge }.count
        var fixes: [String: Int] = [:]
        for item in now { if case .fix(let reason) = item.kind { fixes[reason, default: 0] += 1 } }
        let fixCount = fixes.values.reduce(0, +)
        if merges + fixCount > 0 {
            groups.append(AlertGroup(kind: .pullRequests, count: merges + fixCount,
                                     detail: line([phrase(merges, "ready to merge", "ready to merge")]
                                                  + fixes.sorted { $0.key < $1.key }.map { "\($0.value) with \($0.key.lowercased())" }),
                                     howTo: "Ready ones: click Merge. The others are blocked on you: open them to fix (Why? explains failing checks, conflicts need a rebase, requested changes need a new commit)."))
        }

        let reviews = now.filter { $0.kind == .review }.count, reReviews = now.filter { $0.kind == .reReview }.count
        if reviews + reReviews > 0 {
            groups.append(AlertGroup(kind: .reviews, count: reviews + reReviews,
                                     detail: line([phrase(reviews, "review request", "review requests"),
                                                   phrase(reReviews, "re-review (new commits)", "re-reviews (new commits)")]),
                                     howTo: "Teammates are waiting on you. Review oldest first: ⌘⏎ on the row opens the diff."))
        }

        let slack = now.filter { $0.kind == .slack }.count
        if slack > 0 {
            groups.append(AlertGroup(kind: .slack, count: slack,
                                     detail: phrase(slack, "message you haven't answered", "messages you haven't answered") ?? "",
                                     howTo: "Reply… drafts an answer; or mark it handled if you already replied elsewhere, or snooze it 2 hours."))
        }

        let due = promises.compactMap(\.promise).filter { $0.isDueToday(now: date) }
        if !due.isEmpty {
            let overdue = due.filter { $0.isOverdue(now: date) }.count
            groups.append(AlertGroup(kind: .promises, count: due.count,
                                     detail: line([phrase(overdue, "overdue", "overdue"),
                                                   phrase(due.count - overdue, "due today", "due today")]),
                                     howTo: "From your own Slack messages: things you said you'd do. Done it? Click Done. Need more time? Push it to tomorrow (and tell them). Not an action item? Remove it."))
        }

        if !move.isEmpty || !pastDue.isEmpty {
            groups.append(AlertGroup(kind: .jira, count: move.count + pastDue.count,
                                     detail: line([phrase(move.count, "ticket behind its code", "tickets behind their code"),
                                                   phrase(pastDue.count, "ticket past its due date", "tickets past their due date")]),
                                     howTo: "Behind its code: the PR moved but the ticket didn't, so click Move. Past due: finish it or update the due date in Jira."))
        }
        return groups
    }
}

/// One kind of thing that needs you, so a count says what it's made of and what to do about it.
public struct AlertGroup: Sendable, Equatable, Identifiable {
    public enum Kind: String, Sendable, CaseIterable {
        case claude, pullRequests, reviews, slack, promises, jira
    }
    public let kind: Kind
    public let count: Int
    /// What they are: "1 ready to merge · 1 failing checks".
    public let detail: String
    /// How to handle them.
    public let howTo: String
    public var id: Kind { kind }

    public init(kind: Kind, count: Int, detail: String, howTo: String) {
        self.kind = kind; self.count = count; self.detail = detail; self.howTo = howTo
    }

    public var title: String {
        switch kind {
        case .claude: "Claude Code"
        case .pullRequests: "Your pull requests"
        case .reviews: "Reviews"
        case .slack: "Slack"
        case .promises: "Action items"
        case .jira: "Jira"
        }
    }

    public var symbol: String {
        switch kind {
        case .claude: "sparkle"
        case .pullRequests: "arrow.triangle.pull"
        case .reviews: "eye"
        case .slack: "number"
        case .promises: "checklist"
        case .jira: "ticket"
        }
    }

    /// "2 reviews", "1 Claude session", for menus and VoiceOver.
    public var short: String {
        let noun: (String, String) = switch kind {
        case .claude: ("Claude session", "Claude sessions")
        case .pullRequests: ("PR", "PRs")
        case .reviews: ("review", "reviews")
        case .slack: ("Slack message", "Slack messages")
        case .promises: ("action item due", "action items due")
        case .jira: ("Jira ticket", "Jira tickets")
        }
        return "\(count) \(count == 1 ? noun.0 : noun.1)"
    }
}

public enum Planner {
    /// Max Jira to-dos shown under "later today" (in-progress issues are always shown).
    public static let todoLimit = 5

    public static func build(github: GitHubSnapshot, myIssues: [JiraIssue], linkedIssues: [String: JiraIssue],
                             projects: Set<String> = [], jiraStatuses: JiraStatusFilter = .default,
                             slack: [SlackItem] = [], promises: [Promise] = [], now: Date = Date()) -> Plan {
        var plan = Plan()
        // Open action items due in the next three days (or already overdue), newest first: the instruction you just
        // got is on top, not under days-old ones (each row's badge says what's overdue).
        plan.promises = promises
            .filter { $0.status == .open && $0.due.timeIntervalSince(now) < 3 * 86_400 }
            .sorted { $0.made > $1.made }
            .map { PlanItem(kind: .promise, pr: nil, issue: nil, since: $0.made, promise: $0) }
        func issue(for pr: PullRequest) -> JiraIssue? {
            JiraKeys.find(in: pr, projects: projects).lazy.compactMap { key in
                linkedIssues[key] ?? myIssues.first { $0.key == key }
            }.first
        }

        // Now: ship what's ready, unblock your own PRs, then unblock others (oldest wait first).
        let mine = github.mine.filter { !$0.isDraft }
        for pr in mine.filter(\.isReadyToMerge).sorted(by: { $0.updatedAt < $1.updatedAt }) {
            plan.now.append(PlanItem(kind: .merge, pr: pr, issue: issue(for: pr), since: pr.updatedAt))
        }
        for pr in mine where !pr.isReadyToMerge {
            if let reason = fixReason(pr) {
                plan.now.append(PlanItem(kind: .fix(reason), pr: pr, issue: issue(for: pr), since: pr.updatedAt))
            }
        }
        let reviews = github.reviewRequested.map { PlanItem(kind: .review, pr: $0, issue: issue(for: $0), since: $0.createdAt) }
            + github.reReview.map { PlanItem(kind: .reReview, pr: $0, issue: issue(for: $0), since: $0.updatedAt) }
        plan.now += reviews.sorted { $0.since < $1.since }
        // Then people waiting on a reply in Slack, oldest first.
        plan.now += slack.sorted { $0.date < $1.date }
            .map { PlanItem(kind: .slack, pr: nil, issue: nil, since: $0.date, slack: $0) }

        // Waiting on others: your non-draft PRs with no decision yet and nothing for you to fix.
        for pr in mine where !pr.isReadyToMerge && fixReason(pr) == nil {
            plan.waiting.append(PlanItem(kind: .waiting, pr: pr, issue: issue(for: pr), since: pr.createdAt))
        }
        plan.waiting.sort { $0.since < $1.since }

        // My tickets: your Jira work in the chosen statuses, in-progress first, then the top to-dos.
        // (Only this list is filtered; "move" below still sees every linked ticket.)
        let shippingKeys = Set(plan.now.compactMap { $0.issue?.key } + plan.waiting.compactMap { $0.issue?.key })
        let open = myIssues.filter { $0.category != .done && !shippingKeys.contains($0.key) && jiraStatuses.includes($0) }
        let inProgress = open.filter { $0.category == .inProgress }.sorted(by: rank)
        let todo = open.filter { $0.category == .todo }.sorted(by: rank).prefix(todoLimit)
        plan.later = (inProgress + todo).map { PlanItem(kind: .work, pr: nil, issue: $0, since: $0.updated ?? now) }
        // Start work: any to-do, or an In Progress ticket with no open PR yet (drafts count as open).
        let openPRKeys = Set(github.mine.flatMap { JiraKeys.find(in: $0, projects: projects) })
        plan.startable = Set((inProgress + todo).filter {
            $0.category == .todo || (!StartWork.offersMove($0) && !openPRKeys.contains($0.key))
        }.map(\.key))

        // Move: the code moved but the ticket didn't.
        var moved = Set<String>()
        for pr in github.mergedRecently.sorted(by: { ($0.mergedAt ?? .distantPast) > ($1.mergedAt ?? .distantPast) }) {
            for key in JiraKeys.find(in: pr, projects: projects) {
                guard let i = linkedIssues[key], i.category != .done, moved.insert(key).inserted else { continue }
                plan.move.append(PlanItem(kind: .move(to: .done), pr: pr, issue: i, since: pr.mergedAt ?? now))
            }
        }
        for pr in mine {
            for key in JiraKeys.find(in: pr, projects: projects) {
                guard let i = linkedIssues[key] ?? myIssues.first(where: { $0.key == key }),
                      i.category == .todo, moved.insert(key).inserted else { continue }
                plan.move.append(PlanItem(kind: .move(to: .inProgress), pr: pr, issue: i, since: pr.createdAt))
            }
        }
        return plan
    }

    /// Why your own PR needs you, or nil if it's just waiting on others.
    static func fixReason(_ pr: PullRequest) -> String? {
        if pr.isDraft { return nil }
        if pr.mergeable == .conflicting { return "Merge conflicts" }
        if pr.checks == .failing { return "Checks failing" }
        if pr.review == .changesRequested { return "Changes requested" }
        return nil
    }

    static func rank(_ a: JiraIssue, _ b: JiraIssue) -> Bool {
        if a.priorityRank != b.priorityRank { return a.priorityRank < b.priorityRank }
        if let da = a.due, let db = b.due, da != db { return da < db }
        if (a.due != nil) != (b.due != nil) { return a.due != nil }
        return (a.updated ?? .distantPast) > (b.updated ?? .distantPast)
    }

    /// Keys from PRs that Baton should look up in Jira (linked tickets that may not be assigned to you).
    public static func keysToLookUp(_ github: GitHubSnapshot, projects: Set<String>) -> [String] {
        let prs = github.mine + github.mergedRecently + github.reviewRequested + github.reReview
        var keys: [String] = []
        for pr in prs { for k in JiraKeys.find(in: pr, projects: projects) where !keys.contains(k) { keys.append(k) } }
        return keys
    }

    /// The transition to preselect when moving a ticket toward `category`.
    public static func suggestedTransition(_ transitions: [JiraTransition], toward category: JiraIssue.Category) -> JiraTransition? {
        transitions.first { $0.toCategory == category }
    }
}
