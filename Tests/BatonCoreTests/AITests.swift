import Foundation
import Testing
@testable import BatonCore

// Fake data only. The model is faked through `TextGenerating`; nothing here touches Apple Intelligence.

private let now = ISO8601DateFormatter().date(from: "2026-11-25T14:10:00Z")!
private var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = .gmt; return c }

private func pr(_ n: Int, _ title: String, repo: String = "acme/platform", author: String = "me", branch: String = "me/ql-2049-x",
                hours: Double = 30, review: PullRequest.Review = .reviewRequired, checks: PullRequest.Checks = .passing,
                reviewers: [String] = ["lee", "ana"], merged: Bool = false) -> PullRequest {
    PullRequest(id: "PR_\(n)", number: n, title: title, url: URL(string: "https://github.com/\(repo)/pull/\(n)")!, repo: repo,
                author: author, branch: branch, body: "", isDraft: false, createdAt: now.addingTimeInterval(-hours * 3_600),
                updatedAt: now.addingTimeInterval(-hours * 1_800), mergedAt: merged ? now : nil, review: review, checks: checks,
                mergeable: .mergeable, additions: 42, deletions: 7, defaultMergeMethod: "SQUASH", requestedReviewers: reviewers)
}

private func issue(_ key: String, _ summary: String, status: String = "In Progress", category: JiraIssue.Category = .inProgress,
                   type: String = "Story") -> JiraIssue {
    JiraIssue(key: key, summary: summary, status: status, category: category, priority: "Medium", type: type,
              url: URL(string: "https://example.atlassian.net/browse/\(key)")!, updated: now, due: nil)
}

private func slack(_ name: String, _ text: String) -> SlackItem {
    SlackItem(channelId: "D0001", ts: String(format: "%.6f", now.addingTimeInterval(-5 * 3_600).timeIntervalSince1970),
              teamId: "T1", place: .dm, from: "U\(name.uppercased())", fromName: name, text: text)
}

/// Streams fixed text in chunks; records prompts. Tools are called in order with the given arguments.
private final class FakeModel: TextGenerating, @unchecked Sendable {
    var reply: String
    var toolCalls: [(String, [String: String])] = []
    var prompts: [AIPrompt] = []
    init(_ reply: String) { self.reply = reply }
    var availability: AIAvailability { .available }
    func stream(_ prompt: AIPrompt) -> AsyncThrowingStream<String, Error> {
        prompts.append(prompt)
        let words = reply.split(separator: " ").map(String.init)
        return AsyncThrowingStream { c in
            var acc = ""
            for w in words { acc += (acc.isEmpty ? "" : " ") + w; c.yield(acc) }
            c.finish()
        }
    }
    func stream(_ prompt: AIPrompt, tools: [AIToolSpec]) -> AsyncThrowingStream<String, Error> {
        let calls = toolCalls
        let reply = reply
        return AsyncThrowingStream { c in
            Task {
                for (name, args) in calls { _ = await tools.first { $0.name == name }?.call(args) }
                c.yield(reply)
                c.finish()
            }
        }
    }
    func diagnose(_ prompt: AIPrompt) async throws -> FailureDiagnosis { FailureDiagnosis(cause: "x", location: "", fix: "y") }
    func questions(_ prompt: AIPrompt) async throws -> [String] { [] }
}

struct PromptBudgetTests {
    @Test func clipsAtAWordBoundary() {
        #expect(PromptBudget.clip("short", maxChars: 10) == "short")
        let c = PromptBudget.clip("the quick brown fox jumps over the lazy dog", maxChars: 20)
        #expect(c.count <= 20 && c.hasSuffix("…") && !c.contains("jum"))
    }

    @Test func keepsTheNewestLinesInOrder() {
        let lines = (1...50).map { "message \($0) " + String(repeating: "x", count: 80) }
        let (kept, dropped) = PromptBudget.newest(lines, maxChars: 1_000, perLine: 200)
        #expect(kept.last == lines.last && dropped > 0 && kept.count + dropped == 50)
        #expect(kept.joined(separator: "\n").count <= 1_000)
        #expect(kept == Array(lines.suffix(kept.count)))
    }

    @Test func aHugeThreadStillFitsTheContextWindow() {
        let thread = (1...80).map { ThreadLine(author: $0 % 2 == 0 ? "Priya" : "Me", text: "update \($0) " + String(repeating: "lorem ipsum ", count: 60), isMe: $0 % 2 == 1) }
        let facts = (1...20).map { ReplyFact(ref: "QL-\($0)", line: "QL-\($0) " + String(repeating: "detail ", count: 50)) }
        let p = ReplyAssist.prompt(thread: thread, replyingTo: "Priya", facts: facts)
        #expect(p.estimatedTokens < 2_200)                         // leaves room for the answer in ~4k
        #expect(p.prompt.contains("update 80"))                    // newest message kept
        #expect(!p.prompt.contains("update 1 "))                   // oldest dropped
        #expect(p.prompt.contains("earlier messages omitted"))
        #expect(p.instructions.contains("[time]") && p.instructions.contains("Never invent"))
    }
}

struct ReplyAssistTests {
    @Test func findsTicketAndPRFactsMentionedInTheThread() {
        let g = GitHubSnapshot(viewer: "me", mine: [pr(674, "fix: continue records request", review: .approved)])
        let facts = ReplyAssist.facts(in: ["is QL-2049 done? also platform#674 and acme/unknown#9"], github: g,
                                      issues: [issue("QL-2049", "Home empty state", status: "In Review")], projects: ["QL"], now: now)
        #expect(facts.map(\.ref) == ["platform#674", "QL-2049"])
        #expect(facts[0].line.contains("approved") && facts[0].line.contains("by the user"))
        #expect(facts[1].line == "QL-2049 “Home empty state”: status In Review.")
        let toAna = ReplyAssist.facts(in: ["platform#674"], github: g, issues: [], projects: ["QL"], recipient: "Ana Ruiz", now: now)
        #expect(toAna[0].line.contains("waiting on review from lee, you (the person the user is replying to)"))
        #expect(ReplyAssist.basedOn(threadCount: 3, facts: facts) == ["thread", "platform#674", "QL-2049"])
    }

    @Test func prRefsFromShortFormsAndURLs() {
        let refs = ReplyAssist.prRefs(in: "see https://github.com/acme/web/pull/12 and platform#674, not foo/bar#1 or a#b")
        #expect(refs.map { "\($0.repo)#\($0.number)" } == ["web#12", "platform#674"])
    }

    @Test func cleansWhatSmallModelsAdd() {
        #expect(ReplyAssist.clean("Reply: \"On it, will check.\"") == "On it, will check.")
        #expect(ReplyAssist.clean("  “Sure — QL-2049 is in review.”\n") == "Sure — QL-2049 is in review.")
        #expect(ReplyAssist.clean("\"a\" and \"b\"") == "\"a\" and \"b\"")
    }

    @Test func placeholdersBlockSending() {
        #expect(ReplyAssist.placeholders(in: "I'll have it by [time].") == ["[time]"])
        #expect(ReplyAssist.placeholders(in: "Done, see platform#674 [link]") == ["[link]"])
        #expect(ReplyAssist.placeholders(in: "All good, merged it.").isEmpty)
    }

    @Test func revisionsKeepFactsAndPlaceholders() {
        let p = ReplyAssist.revisionPrompt(.shorter, draft: "I'll get to it by [time].", facts: [])
        #expect(p.prompt.contains("[time]") && p.prompt.contains("shorter") && p.prompt.contains("Don't add details"))
        #expect(ReplyAssist.prompt(thread: [], replyingTo: "A", facts: [], regenerate: true).temperature == 0.9)
    }

    @Test func holdingReplyOptionsNeverInventATime() {
        // 14:10 UTC on a Wednesday.
        let options = HoldingReply.options(now: now, calendar: utc)
        #expect(options.map(\.id) == ["hour", "eod", "morning"])
        #expect(options[2].phrase == "tomorrow morning")
        #expect(HoldingReply.text(nil) == "On it — I'll get back to you by [time].")
        #expect(HoldingReply.text(options[1]) == "On it — I'll get back to you by end of day.")
        // Friday evening: no end of day, and the next workday is Monday.
        let friday = ISO8601DateFormatter().date(from: "2026-11-27T18:05:00Z")!
        let late = HoldingReply.options(now: friday, calendar: utc)
        #expect(late.map(\.id) == ["hour", "morning"] && late[1].phrase == "Monday morning")
        #expect(HoldingReply.roundUpToHalfHour(ISO8601DateFormatter().date(from: "2026-11-25T15:10:20Z")!, calendar: utc)
                == ISO8601DateFormatter().date(from: "2026-11-25T15:30:00Z")!)
    }

    @Test func streamsThroughTheFakeModel() async throws {
        let model = FakeModel("Yes — QL-2049 is in review, I'll ping you once it's merged.")
        let text = try await model.complete(ReplyAssist.prompt(thread: [ThreadLine(author: "Priya", text: "status?", isMe: false)],
                                                               replyingTo: "Priya", facts: []))
        #expect(text.hasPrefix("Yes — QL-2049") && model.prompts.count == 1)
    }

    @Test func friendlyFailureMessages() {
        #expect(AIFailure.message(describing: "exceededContextWindowSize(...)").contains("too much"))
        #expect(AIFailure.message(describing: "LanguageModelError.contextSizeExceeded").contains("too much"))
        #expect(AIFailure.message(describing: "guardrailViolation").contains("safety"))
        #expect(AIFailure.message(describing: "refusal(...)").contains("declined"))
        #expect(AIFailure.message(describing: "something odd") == "Couldn't generate this on your Mac. Try again.")
        #expect(AIFailure.message(for: UnavailableModel.Unavailable(description: AIAvailability.turnOn.message)).contains("System Settings"))
    }
}

struct NudgeTests {
    @Test func factsAreFilledInDeterministically() {
        let p = pr(675, "feat: add Share to the Quilt card", hours: 50, reviewers: ["lee", "ana", "Platform Team"])
        let f = NudgeFacts.build(pr: p, issue: issue("QL-2049", "Home empty state"), now: now)
        #expect(f.shortName == "platform#675" && f.waited == "2 days" && f.checks == "checks green")
        #expect(f.mentions == ["@lee", "@ana"])                        // teams can't be @-mentioned by name
        #expect(f.chips == ["platform#675", "+42 −7", "checks green", "QL-2049", "waiting 2 days"])
        #expect(f.fallback.hasPrefix("Hi @lee @ana — friendly nudge on platform#675 (+42 −7, checks green, QL-2049)"))
        let prompt = Nudge.prompt(f)
        #expect(prompt.prompt.contains("Start with exactly: @lee @ana") && prompt.prompt.contains("Waiting for review: 2 days"))
    }

    @Test func onlyLongWaitingUnapprovedPRsCanBeNudged() {
        let old = PlanItem(kind: .waiting, pr: pr(1, "a", hours: 30), issue: nil, since: now.addingTimeInterval(-30 * 3_600))
        let fresh = PlanItem(kind: .waiting, pr: pr(2, "b", hours: 3), issue: nil, since: now.addingTimeInterval(-3 * 3_600))
        let approved = PlanItem(kind: .waiting, pr: pr(3, "c", review: .approved), issue: nil, since: now.addingTimeInterval(-90 * 3_600))
        #expect(Nudge.isEligible(old, now: now) && !Nudge.isEligible(fresh, now: now) && !Nudge.isEligible(approved, now: now))
    }

    @Test func finalizeKeepsMentionsAndRejectsStrangers() {
        let f = NudgeFacts.build(pr: pr(675, "x"), issue: nil, now: now)
        #expect(Nudge.finalize("Could you take a look at platform#675 when you get a chance?", facts: f)
                == ("@lee @ana Could you take a look at platform#675 when you get a chance?", false))
        #expect(Nudge.finalize("@lee @bob please review", facts: f).usedFallback)
        #expect(Nudge.finalize("", facts: f) == (f.fallback, true))
        #expect(Nudge.finalize(String(repeating: "a ", count: 400), facts: f).usedFallback)
    }

    @Test func oneNudgePerPRPerDay() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("baton-nudge-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = NudgeStore(file: dir.appendingPathComponent("nudges.json"))
        #expect(store.canNudge("PR_1", now: now, calendar: utc))
        try store.record("PR_1", at: now)
        #expect(!store.canNudge("PR_1", now: now.addingTimeInterval(3_600), calendar: utc))
        #expect(store.canNudge("PR_2", now: now, calendar: utc))
        #expect(store.canNudge("PR_1", now: now.addingTimeInterval(86_400), calendar: utc))
        #expect(store.nudgedToday(now: now, calendar: utc) == ["PR_1"])
        // Old entries are pruned on the next write.
        try store.record("PR_2", at: now.addingTimeInterval(8 * 86_400))
        #expect(Set(store.load().keys) == ["PR_2"])
    }
}

struct StandupPolishTests {
    let source = "Yesterday I merged a fix to continue records request (platform#674, QL-2043).\n\nToday I'm working on Home empty state (QL-2049).\n\nNo blockers right now."

    @Test func findsEveryReference() {
        #expect(StandupPolish.refs(in: source) == ["platform#674", "QL-2043", "QL-2049"])
    }

    @Test func acceptsARewriteThatKeepsEveryRef() {
        let polished = "Yesterday I merged the records-request fix (platform#674, QL-2043), and today I'm on the Home empty state (QL-2049). No blockers!"
        #expect(StandupPolish.validate(source: source, polished: polished) == .polished(polished))
    }

    @Test func fallsBackWhenARefIsLostOrInvented() {
        #expect(StandupPolish.validate(source: source, polished: "I merged a fix (platform#674) and work on QL-2049.")
                == .keptOriginal(missing: ["QL-2043"], invented: []))
        #expect(StandupPolish.validate(source: source, polished: "platform#674 QL-2043 QL-2049 and web#9")
                == .keptOriginal(missing: [], invented: ["web#9"]))
        #expect(StandupPolish.validate(source: source, polished: "  ") == .keptOriginal(missing: ["platform#674", "QL-2043", "QL-2049"], invented: []))
    }

    @Test func promptListsTheRequiredRefs() {
        let p = StandupPolish.prompt(source)
        #expect(p.prompt.contains("still contains platform#674, QL-2043, QL-2049"))
        #expect(StandupPolish.strip("Today I ship QL-1.\nReferences that must all appear exactly: QL-1") == "Today I ship QL-1.")
        #expect(!StandupPolish.canPolish(Standup.nothing) && StandupPolish.canPolish(source))
    }
}

struct FailureLogTests {
    @Test func redactsSecrets() {
        let raw = """
        token=ghp_abcdefghijklmnopqrstuvwxyz0123456789 slack xoxb-1234567890-abcdefghij
        Authorization: Bearer eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.dozjgNryP4J3jVmNHl0w5N
        DATABASE_PASSWORD: "hunter2hunter2" AWS AKIAIOSFODNN7EXAMPLE url https://user:pa55@db.example.com/x
        commit 4f9c2b8e1d7a6f5e4d3c2b1a0f9e8d7c6b5a4f3e2 ok
        """
        let r = FailureLog.redact(raw)
        for secret in ["ghp_abc", "xoxb-1234", "eyJhbGci", "hunter2", "AKIAIOSFODNN7EXAMPLE", "pa55", "4f9c2b8e1d7a"] {
            #expect(!r.contains(secret), "leaked \(secret)")
        }
        #expect(r.contains("DATABASE_PASSWORD: [redacted]") && r.contains("db.example.com"))
    }

    @Test func cleansGhLogLinesAndKeepsTheTail() {
        let lines = (1...300).map { "build\tRun tests\t2026-11-25T10:00:00.1234567Z \u{1B}[31mline \($0)\u{1B}[0m" }
        let raw = (["build\tSet up job\t2026-11-25T09:59:00.0000000Z ##[group]Runner"] + lines
                   + ["build\tRun tests\t2026-11-25T10:01:00.0Z ##[error]Process completed with exit code 1."]).joined(separator: "\n")
        let cleaned = FailureLog.clean(raw)
        #expect(cleaned.first == "== Set up job ==" && cleaned.contains("== Run tests ==") && cleaned.contains("line 7"))
        #expect(cleaned.last == "ERROR: Process completed with exit code 1.")
        let tail = FailureLog.tail(raw)
        #expect(tail.hasSuffix("ERROR: Process completed with exit code 1.") && !tail.contains("line 100\n") && !tail.contains("\u{1B}"))
        #expect(tail.count <= FailureLog.budget)
        #expect(PromptBudget.tokens(FailureLog.prompt(pr: "web#1", title: "t", workflow: "CI", log: tail).prompt) < 1_500)
    }

    @Test func picksTheNewestFailedRun() {
        let json = """
        [{"databaseId":3,"url":"https://github.com/a/b/actions/runs/3","conclusion":"","status":"in_progress","workflowName":"CI"},
         {"databaseId":2,"url":"https://github.com/a/b/actions/runs/2","conclusion":"failure","status":"completed","workflowName":"Tests"},
         {"databaseId":1,"url":"https://github.com/a/b/actions/runs/1","conclusion":"failure","status":"completed","workflowName":"CI"}]
        """
        #expect(FailureLog.parseRunList(Data(json.utf8)) == FailedRun(id: 2, url: URL(string: "https://github.com/a/b/actions/runs/2")!, name: "Tests"))
        #expect(FailureLog.parseRunList(Data("[]".utf8)) == nil)
        #expect(FailureLog.runListArguments(repo: "a/b", branch: "me/x").contains("--branch"))
        #expect(FailureLog.logArguments(repo: "a/b", runId: 2) == ["run", "view", "2", "--repo", "a/b", "--log-failed"])
    }

    @Test func dropsLocationsTheLogDoesntContain() {
        let log = "FAIL src/home/Empty.test.tsx\nExpected 2 received 3"
        let d = FailureLog.checked(FailureDiagnosis(cause: " c ", location: "src/home/Empty.test.tsx:12", fix: "f"), log: log)
        #expect(d.location == "src/home/Empty.test.tsx:12" && d.cause == "c")
        #expect(FailureLog.checked(FailureDiagnosis(cause: "c", location: "src/other.ts", fix: "f"), log: log).location.isEmpty)
        #expect(FailureDiagnosis(cause: "c", location: "", fix: "f").text == "Cause: c\nSuggested fix: f")
    }
}

struct TicketCheckTests {
    @Test func flagsWhatsMissing() {
        #expect(TicketCheck.gaps(issue: issue("QL-1", "Fix it"), text: "") == [.description])
        let bug = issue("QL-2", "Crash on login", type: "Bug")
        #expect(TicketCheck.gaps(issue: bug, text: "The app crashes sometimes when people log in to it.") == [.reproSteps])
        #expect(TicketCheck.gaps(issue: bug, text: "Steps to reproduce: 1. open 2. tap login. Expected: works").isEmpty)
        let ui = issue("QL-3", "New empty state for the Home page")
        #expect(TicketCheck.gaps(issue: ui, text: "We want a friendlier message when there are no centers yet.")
                == [.acceptanceCriteria, .designLink])
        #expect(TicketCheck.gaps(issue: ui, text: "Acceptance criteria: the card should show an Add button.",
                                 links: ["https://www.figma.com/design/abc"]).isEmpty)
    }

    @Test func linksComeFromCardsAndMarks() {
        let doc = ADFNode(type: "doc", content: [
            ADFNode(type: "paragraph", content: [ADFNode(type: "inlineCard", attrs: ["url": "https://figma.com/x"]),
                                                 ADFNode(type: "text", text: "spec", marks: [.init(type: "link", attrs: ["href": "https://a.b/c"])])]),
        ])
        #expect(TicketCheck.links(in: doc) == ["https://figma.com/x", "https://a.b/c"])
    }
}

struct AskBatonTests {
    var ctx: AskContext {
        let ready = pr(680, "feat: export", review: .approved)
        let waiting = pr(675, "feat: add Share to the Quilt card", hours: 50)
        let g = GitHubSnapshot(viewer: "me", mine: [ready, waiting])
        let mine = [issue("QL-2049", "Home centers empty state"), issue("QL-2050", "Records search", status: "To Do", category: .todo)]
        let plan = Planner.build(github: g, myIssues: mine, linkedIssues: [:], projects: ["QL"],
                                 slack: [slack("Ana Ruiz", "is QL-2049 ready for review?")], now: now)
        return AskContext(plan: plan, myIssues: mine, github: g, projects: ["QL"], now: now)
    }

    @Test func lookupsAreForgiving() {
        #expect(AskTools.findTicket("ql 2049", ctx)?.key == "QL-2049")
        #expect(AskTools.findTicket("2050", ctx)?.key == "QL-2050")
        #expect(AskTools.findTicket("the empty state ticket", ctx)?.key == "QL-2049")
        #expect(AskTools.findTicket("billing", ctx) == nil)
        #expect(AskTools.findPR("platform#675", ctx)?.number == 675)
        #expect(AskTools.findPR("#680", ctx)?.number == 680)
        #expect(AskTools.findPR("share quilt card", ctx)?.number == 675)
        #expect(AskTools.findSlack("ana", ctx)?.fromName == "Ana Ruiz")
        #expect(AskTools.findSlack("bob", ctx) == nil)
    }

    @Test func toolsOnlyProposeChanges() async {
        let recorder = AskRecorder()
        let tools = AskTools.specs(ctx, recorder: recorder, standup: { "Yesterday I merged platform#1." })
        func call(_ name: String, _ args: [String: String] = [:]) async -> String { await tools.first { $0.name == name }!.call(args) }

        #expect(await call("listTodayPlan").contains("Next best action: merge platform#680"))
        #expect(await call("finishTicket", ["key": "QL-2049"]).contains("Waiting for the user to confirm"))
        #expect(await call("finishTicket", ["key": "QL-2050"]).contains("not In Progress"))
        #expect(await call("mergePR", ["pr": "platform#675"]).contains("isn't ready"))
        _ = await call("mergePR", ["pr": "platform#680"])
        #expect(await call("nudgeReviewers", ["pr": "675"]).contains("Hi @lee @ana"))
        _ = await call("messageTeammate", ["person": "Ana", "message": "\"QL-2049 is ready for review!\""])
        _ = await call("messageTeammate", ["person": "Sam", "message": "Demo moved."])
        _ = await call("draftStandup")
        #expect(recorder.proposals.map(\.id) == ["finish:QL-2049", "merge:PR_680", "nudge:PR_675",
                                                 "reply:D0001:\(ctx.slack[0].ts)", "message:sam", "standup"])
        if case .reply(_, let message) = recorder.proposals[3] { #expect(message == "QL-2049 is ready for review!") }
        #expect(recorder.touched.prefix(3) == ["your plan", "QL-2049", "QL-2050"])
    }

    @Test func alreadyNudgedTodayIsNotProposedAgain() async {
        var c = ctx
        c.nudgedToday = ["PR_675"]
        let recorder = AskRecorder()
        #expect(AskTools.proposeNudge("675", c, recorder: recorder).contains("already nudged"))
        #expect(recorder.proposals.isEmpty)
    }

    @Test func routerParsesObviousCommands() {
        let p = AskRouter.proposals(for: "finish QL-2049 and tell Ana it's ready for review", ctx)
        #expect(p.map(\.id) == ["finish:QL-2049", "reply:D0001:\(ctx.slack[0].ts)"])
        #expect(AskRouter.proposals(for: "nudge the reviewers of platform#675", ctx).map(\.id) == ["nudge:PR_675"])
        #expect(AskRouter.proposals(for: "merge pr 680, then start QL-2050", ctx).map(\.id) == ["merge:PR_680", "start:QL-2050"])
        #expect(AskRouter.proposals(for: "what should I do next?", ctx).isEmpty)
        #expect(AskRouter.proposals(for: "what's blocking me?", ctx).isEmpty)
    }

    @Test func confirmationModel() {
        var list = ProposalList([.finish(issue("QL-1", "a")), .copyStandup("s")])
        list.add(.finish(issue("QL-1", "a")))                           // duplicates are ignored
        #expect(list.entries.count == 2)
        #expect(list.confirm("nope") == nil)
        #expect(list.confirm("finish:QL-1") == .finish(issue("QL-1", "a")))
        #expect(list.confirm("finish:QL-1") == nil)                     // can't run twice
        list.finish("finish:QL-1", .success("QL-1 → In Review"))
        list.dismiss("standup")
        #expect(list.confirmAll().isEmpty && list.entries.map(\.status) == [.done("QL-1 → In Review"), .dismissed])

        var all = ProposalList([.merge(pr(1, "a")), .nudge(pr(2, "b"), message: "m"), .copyStandup("s")])
        all.dismiss("standup")
        #expect(all.confirmAll().map(\.id) == ["merge:PR_1", "nudge:PR_2"] && all.pending.isEmpty)
        all.finish("merge:PR_1", .failure(AskActionError("Base branch was modified")))
        #expect(all.entries[0].status == .failed("Base branch was modified"))
        #expect(ProposedAction.merge(pr(1, "a")).changesSomething && !ProposedAction.copyStandup("s").changesSomething)
        #expect(ProposedAction.reply(slack("A", "t"), message: nil).confirmTitle == "Draft")
    }

    @Test func anAskTurnWithAFakeModel() async throws {
        let model = FakeModel("I proposed moving QL-2049 to In Review and a reply to Ana.")
        model.toolCalls = [("finishTicket", ["key": "QL-2049"]), ("messageTeammate", ["person": "ana", "message": "It's ready!"])]
        let recorder = AskRecorder()
        var answer = ""
        for try await text in model.stream(AskTools.prompt("finish QL-2049 and tell Ana"), tools: AskTools.specs(ctx, recorder: recorder, standup: { "" })) {
            answer = text
        }
        var list = ProposalList(recorder.proposals)
        AskRouter.proposals(for: "finish QL-2049 and tell Ana", ctx).forEach { list.add($0) }
        #expect(answer.contains("QL-2049") && list.entries.count == 2)       // the router's duplicates merge in
        if case .reply(_, let m) = list.entries[1].action { #expect(m == "It's ready!") }   // the model's wording wins
    }
}

struct SlackWriteTests {
    @Test func scopesAndThreadedPosts() {
        #expect(SlackClient.parseScopes("search:read, chat:write,users:read") == ["search:read", "chat:write", "users:read"])
        #expect(SlackClient.parseScopes(nil).isEmpty)
        #expect(SlackClient.postBody(channel: "D0123456789", text: "hi", threadTs: "1.2") == ["channel": "D0123456789", "text": "hi", "thread_ts": "1.2"])
        #expect(SlackClient.postBody(channel: "standup", text: "hi", threadTs: nil) == ["channel": "#standup", "text": "hi"])
    }
}
