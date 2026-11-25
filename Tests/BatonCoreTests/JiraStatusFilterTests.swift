import Foundation
import Testing
@testable import BatonCore

private let site = URL(string: "https://acme.atlassian.net/browse/")!
private let now = Date(timeIntervalSince1970: 1_795_000_000)

private func issue(_ n: Int, _ status: String, _ category: JiraIssue.Category, due: Date? = nil) -> JiraIssue {
    JiraIssue(key: "ACME-\(n)", summary: "Ticket \(n)", status: status, category: category, priority: "Medium",
              type: "Story", url: site.appendingPathComponent("ACME-\(n)"), updated: now.addingTimeInterval(-Double(n)), due: due)
}

/// The real mix from the user's Jira: 17 In Review, 4 In Progress, 2 Ready for Dev Review (To Do category).
private let realMix: [JiraIssue] =
    (1...17).map { issue($0, "In Review", .inProgress) }
    + (20...23).map { issue($0, "In Progress", .inProgress) }
    + (30...31).map { issue($0, "Ready for Dev Review", .todo) }

private func build(_ mine: [JiraIssue], _ filter: JiraStatusFilter = .default,
                   github: GitHubSnapshot = GitHubSnapshot(viewer: "me"), linked: [JiraIssue] = []) -> Plan {
    Planner.build(github: github, myIssues: mine, linkedIssues: Dictionary(uniqueKeysWithValues: linked.map { ($0.key, $0) }),
                  projects: ["ACME"], jiraStatuses: filter, now: now)
}

struct JiraStatusFilterTests {
    @Test func defaultShowsToDoCategoryAndInProgressOnly() {
        let later = build(realMix).later.compactMap { $0.issue }
        #expect(later.filter { $0.status == "In Review" }.isEmpty)
        #expect(later.map(\.status) == Array(repeating: "In Progress", count: 4) + Array(repeating: "Ready for Dev Review", count: 2))
    }

    @Test func defaultRuleMatchesInProgressCaseInsensitively() {
        let f = JiraStatusFilter.default
        #expect(f.includes(status: "in progress", category: .inProgress))
        #expect(f.includes(status: " IN PROGRESS ", category: .inProgress))
        #expect(f.includes(status: "Backlog", category: .todo))
        #expect(!f.includes(status: "QA", category: .inProgress))
        #expect(!f.includes(status: "In Review", category: .inProgress))
    }

    @Test func customSetOverridesTheDefault() {
        let later = build(realMix, .only(["in review"])).later.compactMap { $0.issue }
        #expect(later.count == 17)
        #expect(Set(later.map(\.status)) == ["In Review"])
        #expect(build(realMix, .only([])).later.isEmpty)
        #expect(!JiraStatusFilter.only(["To Do"]).isDefault && JiraStatusFilter.default.isDefault)
    }

    @Test func customSetIsCaseInsensitive() {
        let later = build(realMix, .only(["IN PROGRESS", "ready for dev review "])).later
        #expect(later.count == 6)
    }

    @Test func moveStillSeesLinkedTicketsInAnyStatus() {
        let merged = PullRequest(id: "PR_1", number: 1, title: "fix: thing ACME-5", url: URL(string: "https://github.com/acme/web/pull/1")!,
                                 repo: "acme/web", author: "me", branch: "me/acme-5", body: "", isDraft: false,
                                 createdAt: now, updatedAt: now, mergedAt: now, review: .approved, checks: .passing,
                                 mergeable: .mergeable, additions: 1, deletions: 1, defaultMergeMethod: "SQUASH")
        let p = build(realMix, github: GitHubSnapshot(viewer: "me", mergedRecently: [merged]), linked: [issue(5, "In Review", .inProgress)])
        #expect(p.move.map { $0.issue?.key } == ["ACME-5"])
        #expect(p.later.allSatisfy { $0.issue?.status != "In Review" })
    }

    @Test func collectsDistinctStatusesInWorkflowOrder() {
        let options = JiraStatusOption.collect(from: realMix + [issue(40, "in review", .inProgress)])
        #expect(options.map(\.name) == ["Ready for Dev Review", "In Progress", "In Review"])
        #expect(options.map(\.count) == [2, 4, 18])
    }
}

struct NextAndAttentionTests {
    @Test func nextFallsBackFromNowToMoveToTickets() {
        let p = build(realMix)
        #expect(p.next?.issue?.status == "In Progress")
        #expect(Plan().next == nil)
    }

    @Test func attentionIsCalmUnlessSomethingShipsOrIsOverdue() {
        #expect(build(realMix).attention(now: now) == .init(count: 0, tone: .calm))
        let late = build([issue(1, "To Do", .todo, due: now.addingTimeInterval(-3 * 86_400))])
        #expect(late.attention(now: now).tone == .overdue)
    }
}

struct AttentionToneTests {
    private func pr(_ n: Int, hoursAgo: Double, review: PullRequest.Review = .reviewRequired) -> PullRequest {
        PullRequest(id: "PR_\(n)", number: n, title: "change \(n)", url: URL(string: "https://github.com/acme/web/pull/\(n)")!,
                    repo: "acme/web", author: "ana", branch: "ana/x", body: "", isDraft: false,
                    createdAt: now.addingTimeInterval(-hoursAgo * 3_600), updatedAt: now, mergedAt: nil, review: review,
                    checks: .passing, mergeable: .mergeable, additions: 1, deletions: 1, defaultMergeMethod: "SQUASH")
    }

    @Test func readyWhenSomethingCanMergeAndOverdueWins() {
        let ready = Planner.build(github: GitHubSnapshot(viewer: "me", mine: [pr(1, hoursAgo: 1, review: .approved)]),
                                  myIssues: [], linkedIssues: [:], now: now)
        #expect(ready.attention(now: now) == .init(count: 1, tone: .ready))
        let freshReview = Planner.build(github: GitHubSnapshot(viewer: "me", reviewRequested: [pr(2, hoursAgo: 30)]),
                                        myIssues: [], linkedIssues: [:], now: now)
        #expect(freshReview.attention(now: now).tone == .calm)
        let stale = Planner.build(github: GitHubSnapshot(viewer: "me", reviewRequested: [pr(2, hoursAgo: 50)],
                                                         mine: [pr(1, hoursAgo: 1, review: .approved)]),
                                  myIssues: [], linkedIssues: [:], now: now)
        #expect(stale.attention(now: now) == .init(count: 2, tone: .overdue))
    }
}
