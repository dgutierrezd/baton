import Foundation

/// A pull request that mentions the ticket, and how it relates to you.
public struct TaskPR: Identifiable, Sendable, Equatable {
    public enum Role: Sendable, Equatable { case mine, review, merged }
    public let pr: PullRequest
    public let role: Role
    public init(pr: PullRequest, role: Role) { self.pr = pr; self.role = role }
    public var id: String { pr.id }
}

/// One "who's waiting on whom" line for the ticket.
public struct TaskWaiting: Identifiable, Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        /// Someone else holds it (a review).
        case onOthers
        /// You hold it: a review you owe, or a fix on your PR.
        case onYou
        /// Nobody: it can ship.
        case ready
    }
    public let kind: Kind
    /// "Waiting on ana's review", "You owe a review to lee".
    public let text: String
    public let since: Date
    public let url: URL
    public init(kind: Kind, text: String, since: Date, url: URL) {
        self.kind = kind; self.text = text; self.since = since; self.url = url
    }
    public var id: String { "\(url.absoluteString):\(text)" }
}

/// Everything the Task window derives from data Baton already has. Pure; tested.
public enum TaskContext {
    /// PRs whose title, description or branch contain `key`: your open ones (most recently updated first), then
    /// the ones you're asked to review, then your recently merged ones.
    public static func pullRequests(for key: String, in github: GitHubSnapshot, projects: Set<String> = []) -> [TaskPR] {
        func matches(_ pr: PullRequest) -> Bool { JiraKeys.find(in: pr, projects: projects).contains(key) }
        var seen = Set<String>()
        var out: [TaskPR] = []
        func add(_ prs: [PullRequest], _ role: TaskPR.Role) {
            for pr in prs where matches(pr) && seen.insert(pr.id).inserted { out.append(TaskPR(pr: pr, role: role)) }
        }
        add(github.mine.sorted { $0.updatedAt > $1.updatedAt }, .mine)
        add((github.reviewRequested + github.reReview).sorted { $0.updatedAt > $1.updatedAt }, .review)
        add(github.mergedRecently.sorted { ($0.mergedAt ?? .distantPast) > ($1.mergedAt ?? .distantPast) }, .merged)
        return out
    }

    /// Who's waiting on whom for this ticket, from the Planner's items: blocked-on-you first, then ready, then others.
    public static func waiting(for key: String, plan: Plan, projects: Set<String> = []) -> [TaskWaiting] {
        var out: [TaskWaiting] = []
        for item in plan.now + plan.waiting {
            guard let pr = item.pr, JiraKeys.find(in: pr, projects: projects).contains(key) else { continue }
            switch item.kind {
            case .review:
                out.append(TaskWaiting(kind: .onYou, text: "You owe a review to \(pr.author)", since: item.since, url: pr.url))
            case .reReview:
                out.append(TaskWaiting(kind: .onYou, text: "\(pr.author) pushed new commits — re-review", since: item.since, url: pr.url))
            case .fix(let reason):
                out.append(TaskWaiting(kind: .onYou, text: "\(reason) on \(pr.shortName)", since: item.since, url: pr.url))
            case .merge:
                out.append(TaskWaiting(kind: .ready, text: "\(pr.shortName) is ready to merge", since: item.since, url: pr.url))
            case .waiting:
                let text = pr.review == .approved && pr.checks == .pending
                    ? "Approved — waiting on checks for \(pr.shortName)"
                    : "Waiting on \(reviewPhrase(pr.requestedReviewers))"
                out.append(TaskWaiting(kind: .onOthers, text: text, since: item.since, url: pr.url))
            case .work, .move, .slack, .promise:
                break
            }
        }
        let order: [TaskWaiting.Kind: Int] = [.onYou: 0, .ready: 1, .onOthers: 2]
        return out.enumerated().sorted { a, b in
            let (oa, ob) = (order[a.element.kind] ?? 3, order[b.element.kind] ?? 3)
            return oa != ob ? oa < ob : a.offset < b.offset
        }.map(\.element)
    }

    /// "ana's review", "reviews from ana and lee", "reviews from ana, lee and 2 others", "a review".
    static func reviewPhrase(_ reviewers: [String]) -> String {
        switch reviewers.count {
        case 0: return "a review"
        case 1: return "\(reviewers[0])'s review"
        case 2: return "reviews from \(reviewers[0]) and \(reviewers[1])"
        default:
            let rest = reviewers.count - 2
            return "reviews from \(reviewers[0]), \(reviewers[1]) and \(rest) other\(rest == 1 ? "" : "s")"
        }
    }

    /// The tickets in the window's switcher: the statuses "My tickets" shows (default: To Do + In Progress),
    /// in progress first, then by priority and due date — without the popover's to-do limit.
    public static func tickets(_ myIssues: [JiraIssue], filter: JiraStatusFilter = .default) -> [JiraIssue] {
        let open = myIssues.filter { $0.category != .done && filter.includes($0) }
        return open.filter { $0.category == .inProgress }.sorted(by: Planner.rank)
            + open.filter { $0.category == .todo }.sorted(by: Planner.rank)
    }

    /// "Where was I?": the In Progress ticket you most recently opened or started; if you haven't opened any,
    /// the most recently updated one. Nil when nothing is in progress.
    public static func whereWasI(_ myIssues: [JiraIssue], recent: [String: Date], filter: JiraStatusFilter = .default) -> JiraIssue? {
        let candidates = myIssues.filter { $0.category == .inProgress && filter.includes($0) }
        if let opened = candidates.filter({ recent[$0.key] != nil }).max(by: { recent[$0.key]! < recent[$1.key]! }) {
            return opened
        }
        return candidates.max { ($0.updated ?? .distantPast) < ($1.updated ?? .distantPast) }
    }
}

/// Slack conversations about a ticket (read-only `search.messages`).
public enum TaskSlack {
    public static let limit = 5

    /// The key as a phrase, so Slack doesn't match "QL" and "2049" separately.
    public static func query(for key: String) -> String { "\"\(key)\"" }

    /// Up to `limit` messages that really mention `key` (not QL-20490), newest first, one per message, with
    /// sender names (from `names`, else the search handle) and one-line snippets.
    public static func mentions(of key: String, in matches: [SlackMatch], teamId: String, names: [String: String],
                                limit: Int = limit) -> [SlackItem] {
        let project = String(key.split(separator: "-").first ?? "")
        var seen = Set<String>()
        let items: [SlackItem] = matches.compactMap { m in
            guard JiraKeys.find(in: [m.text], projects: [project]).contains(key), seen.insert(m.key).inserted else { return nil }
            let place: SlackItem.Place = switch m.place {
                case .dm: .dm
                case .groupDM: .groupDM
                case .channel(let name): .mention(channel: name)
            }
            let from = m.user ?? ""
            return SlackItem(channelId: m.channelId, ts: m.ts, threadTs: m.threadTs, teamId: teamId, place: place, from: from,
                             fromName: names[from] ?? m.userName ?? "Someone", text: SlackRadar.snippet(m.text, names: names),
                             permalink: m.permalink)
        }
        return Array(items.sorted { $0.date > $1.date }.prefix(limit))
    }
}
