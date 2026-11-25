import BatonAI
import Foundation
import Testing
@testable import BatonCore

/// Opt-in, on-device only, FAKE data: `BATON_LIVE_AI=1 swift test --filter LiveAISmoke`
/// Drafts a Slack reply and runs Ask Baton tool-calling turns against Apple Intelligence; prints outputs + latency.
struct LiveAISmokeTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["BATON_LIVE_AI"] != nil), .timeLimit(.minutes(3)))
    func draftReplyAndToolCallingTurn() async throws {
        let model = OnDeviceAI.make()
        print("AI availability: \(model.availability)")
        try #require(model.availability.isAvailable, "Apple Intelligence isn't available on this Mac")

        // Fake world.
        let now = Date()
        func pr(_ n: Int, _ title: String, review: PullRequest.Review, hours: Double, branch: String) -> PullRequest {
            PullRequest(id: "PR_\(n)", number: n, title: title, url: URL(string: "https://github.com/acme/platform/pull/\(n)")!,
                        repo: "acme/platform", author: "me", branch: branch, body: "", isDraft: false,
                        createdAt: now.addingTimeInterval(-hours * 3_600), updatedAt: now.addingTimeInterval(-hours * 1_800),
                        mergedAt: nil, review: review, checks: .passing, mergeable: .mergeable, additions: 120, deletions: 18,
                        defaultMergeMethod: "SQUASH", requestedReviewers: review == .approved ? [] : ["lee", "ana"])
        }
        let ready = pr(674, "fix: continue records request when the center is already in the Journey", review: .approved, hours: 6, branch: "me/ql-2043-records")
        let waiting = pr(675, "fix: Home centers empty state to latest design", review: .reviewRequired, hours: 50, branch: "me/ql-2049-empty-state")
        let g = GitHubSnapshot(viewer: "me", mine: [ready, waiting])
        let url = URL(string: "https://example.atlassian.net/browse/QL-2049")!
        let issues = [JiraIssue(key: "QL-2049", summary: "Home centers empty state", status: "In Progress", category: .inProgress,
                                priority: "High", type: "Story", url: url, updated: now, due: nil),
                      JiraIssue(key: "QL-2043", summary: "Records request continues for existing centers", status: "In Review",
                                category: .inProgress, priority: "Medium", type: "Bug", url: url, updated: now, due: nil)]
        let ana = SlackItem(channelId: "D0123456789", ts: String(format: "%.6f", now.addingTimeInterval(-3 * 3_600).timeIntervalSince1970),
                            teamId: "T1", place: .dm, from: "UANA", fromName: "Ana", text: "Hey! Is QL-2049 ready for me to review? I saw platform#675 is up.")
        let plan = Planner.build(github: g, myIssues: issues, linkedIssues: [:], projects: ["QL"], slack: [ana], now: now)

        // 1. Reply draft (streamed).
        let thread = [ThreadLine(author: "Ana", text: "Morning! How's the empty state going?", isMe: false),
                      ThreadLine(author: "Me", text: "Getting close, finishing the design tweaks.", isMe: true),
                      ThreadLine(author: "Ana", text: ana.text, isMe: false)]
        let facts = ReplyAssist.facts(in: thread.map(\.text), github: g, issues: issues, projects: ["QL"], recipient: "Ana", now: now)
        let prompt = ReplyAssist.prompt(thread: thread, replyingTo: "Ana", facts: facts)
        var t0 = Date()
        var first: TimeInterval?
        var snapshots = 0
        var draft = ""
        for try await text in model.stream(prompt) {
            if first == nil { first = Date().timeIntervalSince(t0) }
            snapshots += 1
            draft = text
        }
        let total = Date().timeIntervalSince(t0)
        print("REPLY based on: \(ReplyAssist.basedOn(threadCount: thread.count, facts: facts))  (~\(prompt.estimatedTokens) prompt tokens)")
        print("REPLY: \(ReplyAssist.clean(draft))")
        print(String(format: "REPLY latency: first text %.2fs, done %.2fs, %d snapshots", first ?? -1, total, snapshots))
        #expect(!ReplyAssist.clean(draft).isEmpty)

        // 2. Shorter rewrite.
        t0 = Date()
        let shorter = try await model.complete(ReplyAssist.revisionPrompt(.shorter, draft: draft, facts: facts))
        print(String(format: "SHORTER (%.2fs): %@", Date().timeIntervalSince(t0), ReplyAssist.clean(shorter)))

        // 3. Ask Baton: tool-calling turns over the fake plan.
        let ctx = AskContext(plan: plan, myIssues: issues, github: g, projects: ["QL"], now: now)
        for query in ["what should I do next?", "finish QL-2049 and tell Ana it's ready for review"] {
            let recorder = AskRecorder()
            t0 = Date()
            var answer = ""
            for try await text in model.stream(AskTools.prompt(query), tools: AskTools.specs(ctx, recorder: recorder, standup: { "" })) {
                answer = text
            }
            var proposals = ProposalList(recorder.proposals)
            AskRouter.proposals(for: query, ctx).forEach { proposals.add($0) }
            print("ASK “\(query)” (\(String(format: "%.2fs", Date().timeIntervalSince(t0))))")
            print("  answer: \(answer)")
            print("  looked at: \(recorder.touched.joined(separator: " · "))")
            print("  proposals (model): \(recorder.proposals.map(\.title))  + router → \(proposals.entries.map(\.action.title))")
            for case .reply(_, let message?) in proposals.entries.map(\.action) { print("  message: \(message)") }
            #expect(!answer.isEmpty)
        }

        // 4. Nudge wording.
        let nudgeFacts = NudgeFacts.build(pr: waiting, issue: issues[0], now: now)
        t0 = Date()
        let nudge = Nudge.finalize(try await model.complete(Nudge.prompt(nudgeFacts)), facts: nudgeFacts)
        print(String(format: "NUDGE (%.2fs, fallback=%@): %@", Date().timeIntervalSince(t0), "\(nudge.usedFallback)", nudge.text))

        // 5. Standup polish + validation.
        let source = "Yesterday I merged a fix to continue records request (platform#674, QL-2043).\n\nToday I'm working on Home centers empty state (QL-2049).\n\nBlockers: my fix to Home centers empty state (platform#675, QL-2049) has been waiting 2 days for a review."
        t0 = Date()
        let polished = try await model.complete(StandupPolish.prompt(source))
        print(String(format: "POLISH (%.2fs): %@", Date().timeIntervalSince(t0), "\(StandupPolish.validate(source: source, polished: polished))"))

        // 6. Why? (guided generation) on a fake log.
        let log = FailureLog.tail("""
        build\tRun tests\t2026-11-25T10:00:00.0Z PASS src/home/Card.test.tsx
        build\tRun tests\t2026-11-25T10:00:01.0Z FAIL src/home/EmptyState.test.tsx
        build\tRun tests\t2026-11-25T10:00:01.1Z   ● EmptyState › shows the Add button
        build\tRun tests\t2026-11-25T10:00:01.2Z     Unable to find an element with the text: Add Center
        build\tRun tests\t2026-11-25T10:00:01.3Z     at Object.<anonymous> (src/home/EmptyState.test.tsx:42:12)
        build\tRun tests\t2026-11-25T10:00:02.0Z Tests: 1 failed, 57 passed GITHUB_TOKEN=ghp_abcdefghijklmnopqrstuvwxyz0123456789
        build\tRun tests\t2026-11-25T10:00:02.1Z ##[error]Process completed with exit code 1.
        """)
        t0 = Date()
        let d = FailureLog.checked(try await model.diagnose(FailureLog.prompt(pr: "platform#675", title: waiting.title, workflow: "CI", log: log)), log: log)
        print(String(format: "WHY (%.2fs):\n%@", Date().timeIntervalSince(t0), d.text))
    }
}
