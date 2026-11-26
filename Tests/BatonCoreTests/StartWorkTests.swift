import Foundation
import Testing
@testable import BatonCore

private let site = URL(string: "https://acme.atlassian.net/browse/")!
private let now = Date(timeIntervalSince1970: 1_795_000_000)

private func issue(_ key: String, _ status: String, _ category: JiraIssue.Category, summary: String = "Ticket") -> JiraIssue {
    JiraIssue(key: key, summary: summary, status: status, category: category, priority: "Medium", type: "Story",
              url: site.appendingPathComponent(key), updated: now, due: nil)
}

private func pr(_ n: Int, branch: String, title: String = "change", draft: Bool = false, hoursAgo: Double = 1) -> PullRequest {
    PullRequest(id: "PR_\(n)", number: n, title: title, url: URL(string: "https://github.com/acme/app/pull/\(n)")!,
                repo: "acme/app", author: "me", branch: branch, body: "", isDraft: draft,
                createdAt: now.addingTimeInterval(-hoursAgo * 3_600), updatedAt: now, mergedAt: nil,
                review: .reviewRequired, checks: .passing, mergeable: .mergeable, additions: 1, deletions: 1,
                defaultMergeMethod: "SQUASH")
}

struct BranchNameTests {
    @Test func slugIsLowercaseAlphanumericAndSingleDashes() {
        #expect(StartWork.slug("Continue records request — when the Center's “Journey” (v2)!") ==
                "continue-records-request-when-the-centers-journey-v2")
        #expect(StartWork.slug("Café  déjà-vu__2") == "cafe-deja-vu-2")
        #expect(StartWork.slug("  --  ") == "")
    }

    @Test func branchNameIsPrefixKeyAndSummaryCutAtAWordWithinFiftyChars() {
        let name = StartWork.branchName(prefix: "dgutierrez", key: "QL-2043",
                                        summary: "Continue records request when the center is already in the Journey")
        #expect(name == "dgutierrez/ql-2043-continue-records-request-when")
        #expect(name.count <= StartWork.maxBranchLength)
        #expect(StartWork.branchName(prefix: "", key: "QL-7", summary: "Fix it") == "ql-7-fix-it")
        #expect(StartWork.branchName(prefix: " ana/ ", key: "QL-7", summary: "") == "ana/ql-7")
        // A single over-long word is dropped rather than cut mid-word.
        #expect(StartWork.branchName(prefix: "ana", key: "QL-7", summary: String(repeating: "x", count: 60)) == "ana/ql-7")
    }

    @Test func flagsNamesGitWouldReject() {
        #expect(StartWork.branchNameProblem("dgutierrez/ql-1-fix") == nil)
        #expect(StartWork.branchNameProblem("") != nil)
        #expect(StartWork.branchNameProblem("has space") != nil)
        #expect(StartWork.branchNameProblem("a..b") != nil)
        #expect(StartWork.branchNameProblem("a/") != nil)
        #expect(StartWork.branchNameProblem("x.lock") != nil)
        #expect(StartWork.branchNameProblem("-x") != nil)
        #expect(StartWork.isValidRepo("quilthealth/platform"))
        #expect(!StartWork.isValidRepo("platform"))
        #expect(!StartWork.isValidRepo("a/b/c"))
    }
}

struct BranchPrefixTests {
    @Test func mostCommonSegmentBeforeTheSlashWins() {
        let branches = ["feature/x", "dgutierrez/ql-1", "dgutierrez/ql-2", "no-slash", "dgutierrezd/old"]
        #expect(StartWork.inferPrefix(branches: branches, fallback: "login") == "dgutierrez")
        #expect(StartWork.inferPrefix(branches: ["b/1", "a/1"], fallback: "login") == "b")      // tie: most recent first
        #expect(StartWork.inferPrefix(branches: ["main", ""], fallback: "login") == "login")
    }

    @Test func infersFromYourOpenAndMergedPRsElseYourLogin() {
        let gh = GitHubSnapshot(viewer: "dgutierrezd", mine: [pr(1, branch: "dgutierrez/ql-1-a")],
                                mergedRecently: [pr(2, branch: "dgutierrez/ql-2-b"), pr(3, branch: "hotfix/x")])
        #expect(StartWork.inferPrefix(gh) == "dgutierrez")
        #expect(StartWork.inferPrefix(GitHubSnapshot(viewer: "dgutierrezd")) == "dgutierrezd")
    }
}

struct InProgressTransitionTests {
    private func t(_ id: String, _ name: String, to: String, _ cat: JiraIssue.Category) -> JiraTransition {
        JiraTransition(id: id, name: name, toStatus: to, toCategory: cat)
    }

    @Test func prefersTheStatusNamedInProgressCaseInsensitively() {
        let ts = [t("1", "Review", to: "In Review", .inProgress), t("2", "Start", to: "in progress", .inProgress),
                  t("3", "Done", to: "Done", .done)]
        #expect(StartWork.inProgressTransition(ts)?.id == "2")
    }

    @Test func fallsBackToAnInFlightStatusThatIsntReview() {
        let ts = [t("1", "Send to review", to: "In Review", .inProgress), t("2", "Review", to: "Review", .inProgress),
                  t("3", "Begin", to: "Doing", .inProgress)]
        #expect(StartWork.inProgressTransition(ts)?.id == "3")
        #expect(StartWork.inProgressTransition(Array(ts.prefix(2))) == nil)
        #expect(StartWork.inProgressTransition([t("9", "Done", to: "Done", .done)]) == nil)
    }

    @Test func worksOnTheRealTransitionFixture() throws {
        let url = try #require(Bundle.module.url(forResource: "jira-transitions", withExtension: "json", subdirectory: "Fixtures"))
        let ts = try JiraClient.parseTransitions(try Data(contentsOf: url))
        #expect(StartWork.inProgressTransition(ts)?.id == "11")
    }

    @Test func onlyOffersTheMoveWhenNotAlreadyInProgress() {
        #expect(StartWork.offersMove(issue("QL-1", "To Do", .todo)))
        #expect(StartWork.offersMove(issue("QL-1", "Ready for Dev Review", .todo)))
        #expect(!StartWork.offersMove(issue("QL-1", "In Progress", .inProgress)))
        #expect(StartWork.checkoutCommand(branch: "a/b") == "git fetch origin && git switch a/b")
    }
}

struct StartablePlanTests {
    @Test func toDosAndInProgressTicketsWithoutAnOpenPRCanStart() {
        let mine = [issue("QL-1", "To Do", .todo), issue("QL-2", "In Progress", .inProgress),
                    issue("QL-3", "In Progress", .inProgress), issue("QL-4", "Ready for Dev Review", .todo)]
        // QL-3 has a draft PR (still open work), so it isn't offered.
        let gh = GitHubSnapshot(viewer: "me", mine: [pr(9, branch: "me/ql-3-x", draft: true)])
        let plan = Planner.build(github: gh, myIssues: mine, linkedIssues: [:], projects: ["QL"], now: now)
        // QL-4 ("Ready for Dev Review") isn't in My tickets by default, so it isn't offered either.
        #expect(plan.startable == ["QL-1", "QL-2"])
    }
}

struct GitHubRESTTests {
    @Test func parsesDefaultBranchAndRefSHA() throws {
        #expect(try GitHubREST.parseDefaultBranch(Data(#"{"name":"platform","default_branch":"main"}"#.utf8)) == "main")
        #expect(try GitHubREST.parseRefSHA(Data(#"{"ref":"refs/heads/main","object":{"sha":"abc123","type":"commit"}}"#.utf8)) == "abc123")
        #expect(throws: GitHubClient.Failure.malformed) { try GitHubREST.parseDefaultBranch(Data("{}".utf8)) }
    }

    @Test func existingBranchIsNotAFailure() throws {
        #expect(try GitHubREST.createResult(status: 201, data: Data("{}".utf8)) == .created)
        #expect(try GitHubREST.createResult(status: 422, data: Data(#"{"message":"Reference already exists"}"#.utf8)) == .alreadyExists)
        #expect(throws: GitHubClient.Failure.http(422, "Invalid request")) {
            try GitHubREST.createResult(status: 422, data: Data(#"{"message":"Invalid request"}"#.utf8))
        }
        #expect(throws: GitHubClient.Failure.http(404, "Not Found")) {
            try GitHubREST.createResult(status: 404, data: Data(#"{"message":"Not Found"}"#.utf8))
        }
    }
}

struct FinishTransitionTests {
    private func t(_ id: String, _ name: String, _ to: String, _ cat: JiraIssue.Category) -> JiraTransition {
        JiraTransition(id: id, name: name, toStatus: to, toCategory: cat)
    }

    @Test func prefersExactInReview() {
        let list = [t("1", "Ready for review", "Ready for Dev Review", .todo), t("2", "Send to review", "In Review", .inProgress),
                    t("3", "Done", "Done", .done)]
        #expect(StartWork.reviewTransition(list)?.id == "2")
    }

    @Test func caseInsensitiveAndFallsBackToReviewLikeStatus() {
        #expect(StartWork.reviewTransition([t("1", "x", "IN REVIEW", .inProgress)])?.id == "1")
        #expect(StartWork.reviewTransition([t("1", "Back", "To Do", .todo), t("2", "Code review", "Code Review", .inProgress)])?.id == "2")
    }

    @Test func neverPicksDoneOrUnrelated() {
        #expect(StartWork.reviewTransition([t("1", "Reviewed & done", "Done", .done), t("2", "Block", "Blocked", .inProgress)]) == nil)
    }
}
