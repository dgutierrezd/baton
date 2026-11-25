import Foundation
import Testing
@testable import BatonCore

/// Opt-in, read-only: `BATON_LIVE=1 swift test --filter LiveSmoke`
struct LiveSmokeTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["BATON_LIVE"] != nil))
    func githubSnapshot() async throws {
        let token = try #require(GitHubCLI.token(), "run `gh auth login` first")
        let orgs = ProcessInfo.processInfo.environment["BATON_ORGS"].map { $0.split(separator: ",").map(String.init) } ?? []
        let gh = try await GitHubClient(token: token).snapshot(orgs: orgs, mergedSince: Date().addingTimeInterval(-14 * 86_400))
        print("BATON viewer=\(gh.viewer) review=\(gh.reviewRequested.count) reReview=\(gh.reReview.count) mine=\(gh.mine.count) merged=\(gh.mergedRecently.count)")
        let plan = Planner.build(github: gh, myIssues: [], linkedIssues: [:], projects: ["QL"])
        print("BATON summary: \(plan.summary)")
        for i in plan.now + plan.waiting { print("BATON  \(i.kind) \(i.pr?.shortName ?? "") ready=\(i.pr?.isReadyToMerge ?? false) keys=\(i.pr.map { JiraKeys.find(in: $0, projects: ["QL"]) } ?? [])") }
        print("BATON merged keys: \(Planner.keysToLookUp(gh, projects: ["QL"]))")
    }
}
