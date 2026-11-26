import Foundation
import Testing
@testable import BatonCore

struct PlanNewsTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func pr(_ n: Int, author: String = "ana", review: PullRequest.Review = .reviewRequired,
                    checks: PullRequest.Checks = .passing) -> PullRequest {
        PullRequest(id: "PR_\(n)", number: n, title: "change \(n)", url: URL(string: "https://github.com/acme/web/pull/\(n)")!,
                    repo: "acme/web", author: author, branch: "x", body: "", isDraft: false,
                    createdAt: now, updatedAt: now, mergedAt: nil, review: review,
                    checks: checks, mergeable: .mergeable, additions: 1, deletions: 1, defaultMergeMethod: "SQUASH")
    }

    private func plan(mine: [PullRequest] = [], reviews: [PullRequest] = []) -> Plan {
        Planner.build(github: GitHubSnapshot(viewer: "me", reviewRequested: reviews, mine: mine), myIssues: [],
                      linkedIssues: [:], now: now)
    }

    @Test func announcesOnlyWhatIsNewOnce() {
        let before = plan(mine: [pr(1, review: .approved, checks: .pending)])
        let seen = PlanNewsDetector.ids(in: before)
        // PR 1 became ready, PR 2 broke, someone asked for a review.
        let after = plan(mine: [pr(1, review: .approved), pr(2, checks: .failing)], reviews: [pr(3, author: "lee")])
        let (news, nextSeen) = PlanNewsDetector.news(in: after, seen: seen)
        #expect(news.map(\.kind) == [.needsFix, .readyToMerge, .review])
        #expect(news[0].headline == "Checks failing" && news[0].detail == "change 2")
        #expect(news[2].headline == "Review requested by lee")
        #expect(PlanNewsDetector.news(in: after, seen: nextSeen).news.isEmpty)
    }

    @Test func nothingNewNothingAnnounced() {
        let p = plan(mine: [pr(1, review: .approved)], reviews: [pr(2)])
        #expect(PlanNewsDetector.news(in: p, seen: PlanNewsDetector.ids(in: p)).news.isEmpty)
    }
}
