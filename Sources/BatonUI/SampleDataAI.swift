import BatonCore
import Foundation

// MARK: - On-device AI previews (fake people, fake text; nothing here came from a model run on real data)

extension SampleData {
    static var waitingPR: PullRequest {
        PullRequest(id: "PR_1371", number: 1371, title: "feat: bulk archive projects", url: URL(string: "https://github.com/acme/web/pull/1371")!,
                    repo: "acme/web", author: "me", branch: "me/acme-318-bulk-archive", body: "", isDraft: false, createdAt: ago(75),
                    updatedAt: ago(30), mergedAt: nil, review: .reviewRequired, checks: .passing, mergeable: .mergeable,
                    additions: 142, deletions: 31, defaultMergeMethod: "SQUASH", requestedReviewers: ["lee", "ana"])
    }

    static var failingPR: PullRequest {
        pr(1399, "refactor: split the billing service into smaller modules", key: 298, repo: "acme/api", hours: 18, checks: .failing)
    }

    /// The medium plan, with AI on (rows show Reply…, Nudge…, Why?).
    public static var aiPopover: PlanState {
        var s = PlanState(plan: medium, lastRefresh: now.addingTimeInterval(-90), now: now)
        s.ai = .on
        return s
    }

    static var priya: SlackItem { slack[0] }

    public static var replyStreaming: ReplyPanelState {
        ReplyPanelState(item: priya, basedOn: ["thread", "ACME-311", "web#1412"],
                        text: "Yes — I'll go through the rollout plan now, with a close look at the rollback",
                        phase: .streaming, now: now)
    }

    public static var replyDone: ReplyPanelState {
        ReplyPanelState(item: priya, basedOn: ["thread", "ACME-311", "web#1412"],
                        text: "Yes — I'll go through the rollout plan and look closely at the rollback step. I'll get back to you by [time].",
                        phase: .done, canSend: true, generation: 1, now: now)
    }

    public static var nudgeDone: NudgePanelState {
        let pr = waitingPR
        let facts = NudgeFacts.build(pr: pr, issue: issue(318, "Bulk archive for projects"), now: now)
        return NudgePanelState(pr: pr, facts: facts,
                               text: "@lee @ana when you get a moment, could you take a look at web#1371? It's a small one (+142 −31), checks are green and it closes ACME-318. Thanks!",
                               phase: .done, generation: 1)
    }

    public static var whyDone: WhyPanelState {
        WhyPanelState(pr: failingPR, phase: .done,
                      diagnosis: FailureDiagnosis(
                        cause: "The invoice service test expects the old BillingClient constructor, which the refactor now gives a required `ledger` argument.",
                        location: "src/billing/__tests__/invoice.service.test.ts:88",
                        fix: "Pass a fake ledger in the test's BillingClient setup (or give `ledger` a default) and re-run the billing tests."),
                      run: FailedRun(id: 9_876_543, url: URL(string: "https://github.com/acme/api/actions/runs/9876543")!, name: "CI"),
                      lines: 148)
    }

    public static var whyLoading: WhyPanelState {
        WhyPanelState(pr: failingPR, phase: .gathering("Reading the failed log (gh run view --log-failed)…"),
                      run: FailedRun(id: 9_876_543, url: URL(string: "https://github.com/acme/api/actions/runs/9876543")!, name: "CI"))
    }

    public static var standupPolished: StandupDraft {
        var d = standupDraft
        d.polished = "Yesterday I shipped dark mode for charts (web#1350, ACME-280), reviewed lee's onboarding checklist (web#1360) and closed out the pagination bug (ACME-276). Today I'm on the command palette shortcuts — merging web#1412 (ACME-311) — and reviewing ana's CSV export (web#1377, ACME-305). One blocker: checks are failing on my billing service split (api#1399, ACME-298)."
        d.polishNote = "Polished on your Mac — all 9 PR and ticket references kept."
        return d
    }

    public static var startWithCheck: StartWorkDraft {
        var d = startDraft
        d.check = .done(gaps: [.acceptanceCriteria, .designLink], questions: [
            "Which pages count as “slow” — is there a target load time we should hit?",
            "Should the fix cover the first launch after an update, or every cold start?",
            "Is there a design for the loading state while reports warm up?",
        ])
        return d
    }

    static var palette: JiraIssue { issue(311, "Command palette shortcuts", status: "In Progress", category: .inProgress, priority: "High") }

    public static var askIdle: AskState { AskState(canSendSlack: true, hotKey: "⌃⌥A") }

    public static var askStreaming: AskState {
        AskState(query: "what should I do next?", phase: .streaming,
                 answer: "Merge web#1412 first — it's approved and checks passed. Then ana has been waiting 2 days on your review of",
                 lookedAt: ["your plan"], canSendSlack: true, hotKey: "⌃⌥A")
    }

    public static var askProposals: AskState {
        var list = ProposalList([
            .finish(palette),
            .reply(priya, message: "ACME-311 is ready for review — the shortcuts PR is web#1412."),
            .nudge(waitingPR, message: NudgeFacts.build(pr: waitingPR, issue: nil, now: now).fallback),
        ])
        _ = list.confirm("finish:ACME-311")
        list.finish("finish:ACME-311", .success("ACME-311 → In Review"))
        return AskState(query: "finish ACME-311, tell Priya it's ready for review and nudge my waiting PR", phase: .done,
                        answer: "I've proposed moving ACME-311 to In Review, a reply to Priya, and a nudge on web#1371. Confirm each one below.",
                        lookedAt: ["ACME-311", "Slack · Priya", "web#1371"], proposals: list, canSendSlack: true, hotKey: "⌃⌥A")
    }

    public static var askUnavailable: AskState {
        AskState(availability: .turnOn, hotKey: "⌃⌥A")
    }
}
