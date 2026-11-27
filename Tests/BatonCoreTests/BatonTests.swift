import Foundation
import Testing
@testable import BatonCore

private func fixture(_ name: String) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
    return try Data(contentsOf: url)
}

private let site = URL(string: "https://acme.atlassian.net")!

private func plan() throws -> Plan {
    let gh = try GitHubClient.parseSnapshot(fixture("github"))
    let mine = try JiraClient.parseIssues(fixture("jira-search"), site: site)
    let linked = try JiraClient.parseIssues(fixture("jira-linked"), site: site)
    return Planner.build(github: gh, myIssues: mine, linkedIssues: Dictionary(uniqueKeysWithValues: (linked + mine).map { ($0.key, $0) }),
                         projects: ["QL"])
}

struct JiraKeysTests {
    @Test func findsKeysInLinksTitlesAndBranches() {
        #expect(JiraKeys.find(in: ["## Summary [QL-2043](https://x.atlassian.net/browse/QL-2043): fix"]) == ["QL-2043"])
        #expect(JiraKeys.find(in: ["fix: dates (QL-2036)", "DGUTIERREZ/QL-2050-FIX"]) == ["QL-2036", "QL-2050"])
    }

    @Test func ignoresLookAlikes() {
        #expect(JiraKeys.find(in: ["UTF-8 and SHA-256 and ISO-8601"]).isEmpty)
        #expect(JiraKeys.find(in: ["ABC-12 QL-9"], projects: ["QL"]) == ["QL-9"])
        #expect(JiraKeys.find(in: ["xQL-12", "QL-12a"]).isEmpty == false)   // trailing letter is fine, leading letter is not
        #expect(JiraKeys.find(in: ["xQL-12"]).isEmpty)
    }

    @Test func lowercaseBranchesAreMatched() throws {
        let gh = try GitHubClient.parseSnapshot(fixture("github"))
        let waiting = try #require(gh.mine.first { $0.number == 712 })
        #expect(JiraKeys.find(in: waiting, projects: ["QL"]) == ["QL-3200"])
    }
}

struct GitHubParsingTests {
    @Test func parsesSnapshot() throws {
        let gh = try GitHubClient.parseSnapshot(fixture("github"))
        #expect(gh.viewer == "me")
        #expect(gh.reviewRequested.map(\.number) == [701])          // empty node skipped
        #expect(gh.reReview.map(\.number) == [702])                 // new commit after my review; 703 has none
        #expect(gh.mine.map(\.number) == [710, 711, 712, 713])
        #expect(gh.mergedRecently.map(\.number) == [700, 699])
        let ready = try #require(gh.mine.first)
        #expect(ready.isReadyToMerge)
        #expect(ready.defaultMergeMethod == "SQUASH")
        #expect(ready.shortName == "app#710")
    }

    @Test func readinessNeedsApprovalChecksAndNoConflicts() throws {
        let gh = try GitHubClient.parseSnapshot(fixture("github"))
        let byNumber = Dictionary(uniqueKeysWithValues: gh.mine.map { ($0.number, $0) })
        #expect(byNumber[710]?.isReadyToMerge == true)
        #expect(byNumber[711]?.isReadyToMerge == false)   // approved but checks failing
        #expect(byNumber[712]?.isReadyToMerge == false)   // not approved
        #expect(byNumber[713]?.isReadyToMerge == false)   // draft
    }

    @Test func surfacesGraphQLErrors() {
        let data = Data(#"{"errors":[{"message":"Bad credentials"}]}"#.utf8)
        #expect(throws: GitHubClient.Failure.graphQL("Bad credentials")) { try GitHubClient.parseSnapshot(data) }
    }

    @Test func typoOrgsAreIgnored() {
        #expect(GitHubClient.parseOrgs("quilthealth").valid == ["quilthealth"])
        let mixed = GitHubClient.parseOrgs("Å, quilthealth , my org, acme-labs, -bad")
        #expect(mixed.valid == ["quilthealth", "acme-labs"])
        #expect(mixed.ignored == ["Å", "my org", "-bad"])
        #expect(GitHubClient.parseOrgs("").valid.isEmpty)
    }

    @Test func queryScopesToOrgs() {
        let q = GitHubClient.query(orgs: ["quilthealth"], mergedSince: Date(timeIntervalSince1970: 1_795_000_000))
        #expect(q.contains("review-requested:@me org:quilthealth"))
        #expect(q.contains("merged:>=2026-11-18"))
        #expect(!GitHubClient.query(orgs: [], mergedSince: Date()).contains("org:"))
    }
}

struct JiraParsingTests {
    @Test func parsesIssues() throws {
        let issues = try JiraClient.parseIssues(fixture("jira-search"), site: site)
        #expect(issues.count == 6)
        let first = try #require(issues.first)
        #expect(first.key == "QL-2036")
        #expect(first.category == .inProgress)
        #expect(first.url.absoluteString == "https://acme.atlassian.net/browse/QL-2036")
        #expect(first.updated != nil)
        #expect(issues.first { $0.key == "QL-3400" }?.due != nil)
    }

    @Test func parsesTransitionsAndSuggestsDone() throws {
        let t = try JiraClient.parseTransitions(fixture("jira-transitions"))
        #expect(t.map(\.name) == ["Back to progress", "Ready for QA", "Done"])
        #expect(Planner.suggestedTransition(t, toward: .done)?.id == "41")
        #expect(Planner.suggestedTransition(t, toward: .inProgress)?.id == "11")
    }
}

struct PlannerTests {
    @Test func nowShipsFirstThenFixesThenUnblocksOthers() throws {
        let p = try plan()
        #expect(p.now.map(\.kind) == [.merge, .fix("Checks failing"), .review, .reReview])
        #expect(p.now.map { $0.pr?.number } == [710, 711, 701, 702])
        #expect(p.now[0].issue?.key == "QL-2036")                 // linked via PR title
        #expect(p.blockingCount == 2)
    }

    @Test func waitingExcludesDrafts() throws {
        let p = try plan()
        #expect(p.waiting.map { $0.pr?.number } == [712])
        #expect(p.waiting.first?.issue?.key == "QL-3200")
    }

    @Test func laterIsInProgressThenTopTodosWithoutDuplicatingShippingWork() throws {
        let p = try plan()
        #expect(p.later.map { $0.issue?.key } == ["QL-3300", "QL-3400", "QL-3500"])
    }

    @Test func moveFindsTicketsBehindTheCode() throws {
        let p = try plan()
        #expect(p.move.map { $0.issue?.key } == ["QL-2043", "QL-3200"])
        #expect(p.move.map(\.kind) == [.move(to: .done), .move(to: .inProgress)])
        #expect(p.move.first?.pr?.number == 700)
    }

    @Test func summaryLine() throws {
        #expect(try plan().summary == "4 to do now · 3 of your tickets · 2 tickets to move · 1 waiting on others")
        #expect(Plan().summary == "Nothing needs you right now.")
    }

    @Test func keysToLookUpCoverAllPRs() throws {
        let gh = try GitHubClient.parseSnapshot(fixture("github"))
        let keys = Planner.keysToLookUp(gh, projects: ["QL"])
        #expect(Set(keys) == ["QL-2036", "QL-3100", "QL-3200", "QL-2043", "QL-2000", "QL-3001", "QL-3002"])
    }
}
