import Foundation

/// An open or recently merged pull request, normalized from GitHub GraphQL.
public struct PullRequest: Identifiable, Sendable, Equatable, Codable {
    public enum Review: String, Sendable, Codable { case approved, changesRequested, reviewRequired, none }
    public enum Checks: String, Sendable, Codable { case passing, failing, pending, none }
    public enum Mergeable: String, Sendable, Codable { case mergeable, conflicting, unknown }

    public let id: String              // GraphQL node id (used for mutations)
    public let number: Int
    public let title: String
    public let url: URL
    public let repo: String            // owner/name
    public let author: String
    public let branch: String
    public let body: String
    public let isDraft: Bool
    public let createdAt: Date
    public let updatedAt: Date
    public let mergedAt: Date?
    public let review: Review
    public let checks: Checks
    public let mergeable: Mergeable
    public let additions: Int
    public let deletions: Int
    /// Repo's default merge method for this viewer: MERGE | SQUASH | REBASE.
    public let defaultMergeMethod: String
    /// Logins (or team names) whose review is still requested.
    public let requestedReviewers: [String]

    public init(id: String, number: Int, title: String, url: URL, repo: String, author: String, branch: String,
                body: String, isDraft: Bool, createdAt: Date, updatedAt: Date, mergedAt: Date?,
                review: Review, checks: Checks, mergeable: Mergeable, additions: Int, deletions: Int,
                defaultMergeMethod: String, requestedReviewers: [String] = []) {
        self.id = id; self.number = number; self.title = title; self.url = url; self.repo = repo
        self.author = author; self.branch = branch; self.body = body; self.isDraft = isDraft
        self.createdAt = createdAt; self.updatedAt = updatedAt; self.mergedAt = mergedAt
        self.review = review; self.checks = checks; self.mergeable = mergeable
        self.additions = additions; self.deletions = deletions; self.defaultMergeMethod = defaultMergeMethod
        self.requestedReviewers = requestedReviewers
    }

    /// Approved, every check passed (or the repo has none), no conflicts, not a draft.
    public var isReadyToMerge: Bool {
        !isDraft && review == .approved && (checks == .passing || checks == .none) && mergeable == .mergeable
    }

    public var shortName: String { "\(repo.split(separator: "/").last ?? "")#\(number)" }
    public var size: Int { additions + deletions }
}

/// A Jira issue, normalized from REST v3.
public struct JiraIssue: Identifiable, Sendable, Equatable, Codable {
    /// Jira's status categories: To Do, In Progress, Done.
    public enum Category: String, Sendable, Codable { case todo = "new", inProgress = "indeterminate", done }

    public var id: String { key }
    public let key: String
    public let summary: String
    public let status: String
    public let category: Category
    public let priority: String?
    public let type: String?
    public let url: URL
    public let updated: Date?
    public let due: Date?

    public init(key: String, summary: String, status: String, category: Category, priority: String?,
                type: String?, url: URL, updated: Date?, due: Date?) {
        self.key = key; self.summary = summary; self.status = status; self.category = category
        self.priority = priority; self.type = type; self.url = url; self.updated = updated; self.due = due
    }

    /// Lower is more urgent. Unknown priorities sort as Medium.
    public var priorityRank: Int {
        switch priority?.lowercased() {
        case "highest", "blocker", "critical": 0
        case "high", "major": 1
        case "medium", nil: 2
        case "low", "minor": 3
        default: 4
        }
    }

    /// Past its due day (due today isn't overdue yet).
    public func isOverdue(now: Date, calendar: Calendar = .current) -> Bool {
        due.map { $0 < calendar.startOfDay(for: now) } ?? false
    }

    /// "2d overdue", or nil when it isn't.
    public func overdueBadge(now: Date, calendar: Calendar = .current) -> DueBadge? {
        guard let due, isOverdue(now: now, calendar: calendar) else { return nil }
        return .overdue(due: due, now: now, calendar: calendar)
    }
}

public struct JiraTransition: Identifiable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let toStatus: String
    public let toCategory: JiraIssue.Category
    public init(id: String, name: String, toStatus: String, toCategory: JiraIssue.Category) {
        self.id = id; self.name = name; self.toStatus = toStatus; self.toCategory = toCategory
    }
}

/// One ticket with what the Task window shows beyond the list fields (GET /rest/api/3/issue/{key}).
public struct JiraIssueDetail: Sendable, Equatable {
    public let issue: JiraIssue
    /// The description as Atlassian Document Format, or nil when it's empty.
    public let description: ADFNode?
    public let links: [JiraIssueLink]
    public init(issue: JiraIssue, description: ADFNode?, links: [JiraIssueLink] = []) {
        self.issue = issue; self.description = description; self.links = links
    }
}

/// "blocks QL-12 (In Progress)" — an issue link, from the ticket's side.
public struct JiraIssueLink: Identifiable, Sendable, Equatable {
    /// "blocks", "is blocked by", "relates to".
    public let relation: String
    public let key: String
    public let summary: String
    public let status: String
    public let category: JiraIssue.Category
    public let url: URL
    public var id: String { "\(relation):\(key)" }
    public init(relation: String, key: String, summary: String, status: String, category: JiraIssue.Category, url: URL) {
        self.relation = relation; self.key = key; self.summary = summary; self.status = status; self.category = category
        self.url = url
    }
}
