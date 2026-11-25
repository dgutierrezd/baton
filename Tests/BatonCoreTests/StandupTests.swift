import Foundation
import Testing
@testable import BatonCore

private let utc: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = .gmt
    c.locale = Locale(identifier: "en_US_POSIX")
    return c
}()

private func day(_ s: String, hour: Int = 15) -> Date {
    var c = DateComponents()
    let p = s.split(separator: "-").map { Int($0)! }
    c.year = p[0]; c.month = p[1]; c.day = p[2]; c.hour = hour
    return utc.date(from: c)!
}

private let monday = day("2026-11-23")
private let tuesday = day("2026-11-24")
private let site = URL(string: "https://acme.atlassian.net/browse/")!

private func pr(_ n: Int, _ title: String, repo: String = "acme/platform", author: String = "me", branch: String = "",
                created: Date = monday, merged: Date? = nil, review: PullRequest.Review = .reviewRequired,
                checks: PullRequest.Checks = .passing) -> PullRequest {
    PullRequest(id: "PR_\(n)", number: n, title: title, url: URL(string: "https://github.com/\(repo)/pull/\(n)")!,
                repo: repo, author: author, branch: branch, body: "", isDraft: false, createdAt: created, updatedAt: created,
                mergedAt: merged, review: review, checks: checks, mergeable: .mergeable, additions: 1, deletions: 1,
                defaultMergeMethod: "SQUASH")
}

private func issue(_ key: String, _ summary: String, _ status: String, _ category: JiraIssue.Category) -> JiraIssue {
    JiraIssue(key: key, summary: summary, status: status, category: category, priority: "Medium", type: "Story",
              url: site.appendingPathComponent(key), updated: monday, due: nil)
}

struct StandupWorkdayTests {
    @Test func previousWorkdaySkipsTheWeekend() {
        #expect(Standup.previousWorkdayStart(before: monday, calendar: utc) == day("2026-11-20", hour: 0))   // Friday
        #expect(Standup.previousWorkdayStart(before: tuesday, calendar: utc) == day("2026-11-23", hour: 0))  // Monday
        #expect(Standup.previousWorkdayStart(before: day("2026-11-22"), calendar: utc) == day("2026-11-20", hour: 0)) // Sunday
    }

    @Test func labelSaysYesterdayOrTheWeekday() {
        #expect(Standup.sinceLabel(Standup.previousWorkdayStart(before: monday, calendar: utc), now: monday, calendar: utc) == "Friday")
        #expect(Standup.sinceLabel(Standup.previousWorkdayStart(before: tuesday, calendar: utc), now: tuesday, calendar: utc) == "Yesterday")
    }

    @Test func movedJQLUsesThePreviousWorkday() {
        #expect(Standup.movedJQL(since: day("2026-11-20", hour: 0), calendar: utc)
                == #"status CHANGED BY currentUser() AFTER "2026-11-20" ORDER BY updated DESC"#)
    }
}

struct StandupBuildTests {
    /// Monday morning: Friday's merge and review count, Thursday's don't.
    private func mondayStandup(moved: [JiraIssue] = []) -> Standup {
        let friday = day("2026-11-20", hour: 16)
        let thursday = day("2026-11-19", hour: 16)
        let gh = GitHubSnapshot(
            viewer: "me",
            reviewRequested: [pr(680, "feat: share card", author: "ana", created: day("2026-11-22"))],
            mine: [
                pr(690, "feat: export CSV (QL-3000)", branch: "me/ql-3000-csv", review: .approved),
                pr(691, "fix: retry uploads", checks: .failing),
                pr(692, "chore: bump deps", created: day("2026-11-21")),       // waiting 2d
                pr(693, "docs: tidy readme", created: day("2026-11-23", hour: 9)), // waiting 6h: not blocked
            ],
            mergedRecently: [
                pr(674, "fix: continue records request when the center is already in the Journey (QL-2043)",
                   merged: friday),
                pr(660, "feat: older work (QL-1999)", merged: thursday),
            ],
            reviewedRecently: [
                ReviewedPR(pr: pr(671, "feat(cards): add Share to the card header", author: "lee"), reviewedAt: friday),
                ReviewedPR(pr: pr(650, "fix: old review", author: "lee"), reviewedAt: thursday),
            ])
        let mine = [issue("QL-3300", "Settings page: notification preferences", "In Progress", .inProgress),
                    issue("QL-3400", "Empty states", "To Do", .todo)]
        let plan = Planner.build(github: gh, myIssues: mine, linkedIssues: [:], projects: ["QL"], now: monday)
        return Standup.build(github: gh, plan: plan, moved: moved, projects: ["QL"], now: monday, calendar: utc)
    }

    @Test func paragraphReadsNaturally() {
        let moved = [issue("QL-2043", "Continue records request", "Done", .done)]
        #expect(mondayStandup(moved: moved).text(.paragraph) == """
        On Friday I merged a fix to continue records request when the center is already in the Journey (platform#674, QL-2043), \
        reviewed lee's PR to add Share to the card header (platform#671), and moved Continue records request (QL-2043) to Done.

        Today I'm working on Settings page: notification preferences (QL-3300). \
        I'll also merge a feature to export CSV (platform#690, QL-3000) and review ana's PR to share card (platform#680).

        Blockers: my fix to retry uploads (platform#691) has failing checks and \
        my chore to bump deps (platform#692) has been waiting 2 days for a review.
        """)
    }

    @Test func listReadsNaturally() {
        let moved = [issue("QL-2043", "Continue records request", "Done", .done)]
        #expect(mondayStandup(moved: moved).text(.list) == """
        Friday
        • Merged a fix to continue records request when the center is already in the Journey (platform#674, QL-2043)
        • Reviewed lee's PR to add Share to the card header (platform#671)
        • Moved Continue records request (QL-2043) to Done

        Today
        • Working on Settings page: notification preferences (QL-3300)
        • Merging a feature to export CSV (platform#690, QL-3000)
        • Reviewing ana's PR to share card (platform#680)

        Blockers
        • My fix to retry uploads (platform#691) has failing checks
        • My chore to bump deps (platform#692) has been waiting 2 days for a review
        """)
    }

    @Test func alwaysSaysWhenThereAreNoBlockers() {
        let gh = GitHubSnapshot(viewer: "me", mergedRecently: [pr(1, "feat: thing", merged: day("2026-11-23", hour: 10))])
        let s = Standup.build(github: gh, plan: Planner.build(github: gh, myIssues: [], linkedIssues: [:], now: tuesday),
                              now: tuesday, calendar: utc)
        #expect(s.text(.paragraph) == "Yesterday I merged a feature to thing (platform#1).\n\nNo blockers right now.")
        #expect(s.text(.list) == "Yesterday\n• Merged a feature to thing (platform#1)\n\nBlockers\n• None right now")
        let empty = Standup.build(github: GitHubSnapshot(viewer: "me"), plan: Plan(), now: tuesday, calendar: utc)
        #expect(empty.text == Standup.nothing)
    }

    @Test func joinsListsLikeAPerson() {
        #expect(Standup.join(["a"]) == "a")
        #expect(Standup.join(["a", "b"]) == "a and b")
        #expect(Standup.join(["a", "b", "c"]) == "a, b and c")
        #expect(Standup.join(["a", "b", "c", "d", "e", "f"]) == "a, b, c and 3 more")
    }

    @Test func keepsAcronymsWhenLowercasing() {
        #expect("Add Share".lowercasedFirst == "add Share")
        #expect("CSV export".lowercasedFirst == "CSV export")
        #expect("iOS fix".lowercasedFirst == "iOS fix")
    }

    @Test func cleansConventionalPrefixesAndKeysFromTitles() {
        #expect(Standup.cleanTitle("fix(api)!: retry uploads [QL-12]", keys: ["QL-12"]) == "retry uploads")
        #expect(Standup.cleanTitle("QL-12: Retry uploads", keys: ["QL-12"]) == "Retry uploads")
        #expect(Standup.cleanTitle("QL-12", keys: ["QL-12"]) == "QL-12")
    }

    @Test func queryAsksForRecentReviewsOnlyWhenNeeded() throws {
        let q = GitHubClient.query(orgs: ["acme"], mergedSince: day("2026-11-10"), reviewedSince: day("2026-11-20", hour: 0))
        #expect(q.contains("reviewed: search(query: \"is:pr reviewed-by:@me -author:@me updated:>=2026-11-20 org:acme\""))
        #expect(!GitHubClient.query(orgs: [], mergedSince: Date()).contains("reviewed:"))
    }

    @Test func parsesRecentReviewsWithYourReviewTime() throws {
        let json = #"""
        {"data":{"viewer":{"login":"me"},"reviewRequested":{"nodes":[]},"reviewedByMe":{"nodes":[]},"mine":{"nodes":[]},"merged":{"nodes":[]},
         "reviewed":{"nodes":[
          {"id":"PR_1","number":5,"title":"feat: x","url":"https://github.com/acme/app/pull/5","isDraft":false,"createdAt":"2026-11-20T10:00:00Z","updatedAt":"2026-11-20T12:00:00Z","mergedAt":null,"body":"","headRefName":"ana/x","additions":1,"deletions":1,"reviewDecision":"APPROVED","mergeable":"MERGEABLE","author":{"login":"ana"},"repository":{"nameWithOwner":"acme/app","viewerDefaultMergeMethod":"SQUASH"},"commits":{"nodes":[]},"latestReviews":{"nodes":[{"author":{"login":"me"},"submittedAt":"2026-11-20T11:00:00Z"}]}},
          {"id":"PR_2","number":6,"title":"feat: y","url":"https://github.com/acme/app/pull/6","isDraft":false,"createdAt":"2026-11-20T10:00:00Z","updatedAt":"2026-11-20T12:00:00Z","mergedAt":null,"body":"","headRefName":"lee/y","additions":1,"deletions":1,"reviewDecision":null,"mergeable":"MERGEABLE","author":{"login":"lee"},"repository":{"nameWithOwner":"acme/app","viewerDefaultMergeMethod":"SQUASH"},"commits":{"nodes":[]},"latestReviews":{"nodes":[]}}
         ]}}}
        """#
        let gh = try GitHubClient.parseSnapshot(Data(json.utf8))
        #expect(gh.reviewedRecently.map(\.pr.number) == [5])            // no review of mine on #6
        #expect(gh.reviewedRecently.first?.reviewedAt == day("2026-11-20", hour: 11))
    }
}
