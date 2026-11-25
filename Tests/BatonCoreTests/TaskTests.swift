import Foundation
import Testing
@testable import BatonCore

// Fake tickets, fake people, fake text.
private func fixture(_ name: String) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
    return try Data(contentsOf: url)
}

private let site = URL(string: "https://acme.atlassian.net")!
private let now = Date(timeIntervalSince1970: 1_795_000_000)

private func doc() throws -> ADFNode { try ADFNode.parse(fixture("adf-description")) }

private func text(_ block: ADFBlock) -> String? {
    switch block {
    case .paragraph(let s), .heading(_, let s): String(s.characters)
    default: nil
    }
}

struct ADFRenderingTests {
    @Test func rendersEveryBlockTypeInOrder() throws {
        let blocks = ADFRenderer.blocks(try doc())
        // heading, rich paragraph, two-line paragraph, bullets, ordered, ("- [ ]" lines dropped) "Not a checkbox line",
        // code, rule, quote, panel, unknown fallback, inline-nodes paragraph. Empty paragraph and task list are gone.
        #expect(blocks.count == 12)
        #expect(blocks[0] == .heading(level: 2, AttributedString("Goal")))
        #expect(text(blocks[2]) == "Line one\nLine two")
        guard case .bulletList(let bullets) = blocks[3] else { Issue.record("expected bullets"); return }
        #expect(bullets.count == 1)   // the "[ ] Check the date format" item moved to the checklist
        #expect(text(bullets[0].blocks[0]) == "CSV first")
        guard case .bulletList(let nested) = bullets[0].blocks[1] else { Issue.record("expected nested list"); return }
        #expect(text(nested[0].blocks[0]) == "nested")
        guard case .orderedList(let start, let steps) = blocks[4] else { Issue.record("expected ordered list"); return }
        #expect(start == 3 && steps.count == 2)
        #expect(text(blocks[5]) == "Not a checkbox line")
        #expect(blocks[6] == .code(language: "swift", "let csv = export(report)\nprint(csv)"))
        #expect(blocks[7] == .rule)
        #expect(blocks[8] == .quote([.paragraph(AttributedString("Quoted note"))]))
        #expect(blocks[9] == .panel(kind: "warning", [.paragraph(AttributedString("Careful with time zones"))]))
        #expect(text(blocks[10]) == "Fallback text")
    }

    @Test func inlineMarksBecomePresentationIntentsAndLinks() throws {
        guard case .paragraph(let s) = ADFRenderer.blocks(try doc())[1] else { Issue.record("expected paragraph"); return }
        #expect(String(s.characters) == "Let people export their weekly report as report.csv. See the spec — ask @Ana Example.")
        func run(_ word: String) -> AttributedString.Runs.Run? {
            s.runs.first { String(s[$0.range].characters) == word }
        }
        #expect(run("export")?.inlinePresentationIntent == .stronglyEmphasized)
        #expect(run("weekly")?.inlinePresentationIntent == .emphasized)
        #expect(run("report.csv")?.inlinePresentationIntent == .code)
        #expect(run("the spec")?.link == URL(string: "https://example.com/spec"))
        #expect(run("@Ana Example")?.inlinePresentationIntent == .stronglyEmphasized)
    }

    @Test func inlineNodesAndUnsafeLinks() throws {
        guard case .paragraph(let s) = ADFRenderer.blocks(try doc()).last else { Issue.record("expected paragraph"); return }
        #expect(String(s.characters) == "Due Nov 30, 2026 BLOCKED 🙂 https://example.com/card bad")
        #expect(s.runs.contains { $0.link == URL(string: "https://example.com/card") })
        #expect(!s.runs.contains { $0.link?.scheme == "javascript" })   // only http(s)/mailto are clickable
    }

    @Test func plainTextFallsBackForUnknownNodes() {
        let node = ADFNode(type: "table", content: [
            ADFNode(type: "tableRow", content: [
                ADFNode(type: "tableCell", content: [ADFNode(type: "paragraph", content: [ADFNode(type: "text", text: "A")])]),
                ADFNode(type: "tableCell", content: [ADFNode(type: "paragraph", content: [ADFNode(type: "text", text: "B")])]),
            ]),
        ])
        #expect(ADFRenderer.blocks(node) == [.paragraph(AttributedString("A\nB"))])
        #expect(ADFNode(json: ["no": "type"]) == nil)
    }

    @Test func parsesTheSingleIssueFetchWithLinks() throws {
        let detail = try JiraClient.parseIssueDetail(fixture("jira-issue"), site: site)
        #expect(detail.issue.key == "QL-3001")
        #expect(detail.issue.category == .inProgress && detail.issue.priority == "High")
        #expect(detail.issue.due != nil)
        #expect(ADFRenderer.blocks(try #require(detail.description)) == [.paragraph(AttributedString("Short description"))])
        #expect(detail.links.map(\.id) == ["blocks:QL-3002", "relates to:QL-2990"])
        #expect(detail.links[1].category == .done)
        #expect(detail.links[0].url.absoluteString == "https://acme.atlassian.net/browse/QL-3002")
    }

    @Test func blankDescriptionIsNil() throws {
        let detail = try JiraClient.parseIssueDetail(fixture("jira-issue-empty"), site: site)
        #expect(detail.description == nil)
        #expect(detail.links.isEmpty)
        #expect(throws: JiraClient.Failure.malformed) { try JiraClient.parseIssueDetail(Data("[]".utf8), site: site) }
    }
}

struct ChecklistTests {
    @Test func extractsTaskItemsAndCheckboxLinesInDocumentOrder() throws {
        let items = Checklist.items(in: try doc())
        #expect(items.map(\.text) == ["Check the date format", "Write the exporter", "Agree on columns with @Lee",
                                      "Add tests", "Update the docs"])
        #expect(items.map(\.checkedInJira) == [false, false, true, false, true])
        #expect(items.map(\.id) == ["text:check the date format", "task:t1", "task:t2", "text:add tests", "text:update the docs"])
    }

    @Test func parsesCheckboxLines() {
        #expect(Checklist.parseLine("- [ ] Add tests")! == (false, "Add tests"))
        #expect(Checklist.parseLine("[x] Done")! == (true, "Done"))
        #expect(Checklist.parseLine("  * [X] Shout")! == (true, "Shout"))
        #expect(Checklist.parseLine("[ ]") == nil)                 // nothing to do
        #expect(Checklist.parseLine("see [x] marks the spot") == nil)
        #expect(Checklist.parseLine("[link](url)") == nil)
    }

    @Test func repeatedLinesGetDistinctIds() {
        let para = ADFNode(type: "paragraph", content: [
            ADFNode(type: "text", text: "[ ] Ping QA"), ADFNode(type: "hardBreak"), ADFNode(type: "text", text: "[ ] ping qa"),
        ])
        #expect(Checklist.items(in: ADFNode(type: "doc", content: [para])).map(\.id) == ["text:ping qa", "text:ping qa#2"])
    }

    @Test func localTicksOverrideTheDescription() throws {
        let items = Checklist.items(in: try doc())
        var notes = TaskNotes()
        #expect(notes.isChecked(items[2]))          // DONE in Jira
        notes.checked[items[2].id] = false
        notes.checked[items[0].id] = true
        #expect(!notes.isChecked(items[2]))
        #expect(notes.isChecked(items[0]))
    }
}

struct TaskNotesStoreTests {
    private func tempStore() -> TaskNotesStore {
        TaskNotesStore(directory: FileManager.default.temporaryDirectory
            .appendingPathComponent("baton-tests-\(UUID().uuidString)", isDirectory: true))
    }

    @Test func roundTripsNotesAndTicksPerTicket() throws {
        let store = tempStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        #expect(store.load("QL-1") == TaskNotes())
        let saved = TaskNotes(checked: ["task:t1": true, "text:add tests": false], notes: "Ask Ana about the\ncolumn order",
                              updated: now)
        try store.save(saved, for: "QL-1")
        #expect(store.load("QL-1") == saved)
        #expect(store.load("QL-2") == TaskNotes())   // per ticket
        let file = store.directory.appendingPathComponent("QL-1.json")
        #expect(FileManager.default.fileExists(atPath: file.path))

        try store.save(TaskNotes(), for: "QL-1")      // nothing left to keep → file removed
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func rejectsKeysThatArentKeys() {
        let store = tempStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        #expect(throws: (any Error).self) { try store.save(TaskNotes(notes: "x"), for: "../../etc/QL-1") }
        #expect(store.load("../QL-1") == TaskNotes())
        #expect(JiraKeys.isKey("QL-2043") && !JiraKeys.isKey("ql-2043") && !JiraKeys.isKey("QL-1/x"))
    }

    @Test func remembersRecentlyOpenedTickets() throws {
        let store = tempStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        try store.markOpened("QL-1", at: now.addingTimeInterval(-60))
        try store.markOpened("QL-2", at: now)
        try store.markOpened("not a key", at: now)
        let recent = store.recent()
        #expect(recent.keys.sorted() == ["QL-1", "QL-2"])
        #expect(abs(recent["QL-2"]!.timeIntervalSince(now)) < 1)
        for i in 0..<(TaskNotesStore.recentLimit + 5) { try store.markOpened("QL-\(100 + i)", at: now.addingTimeInterval(Double(i))) }
        #expect(store.recent().count == TaskNotesStore.recentLimit)
        #expect(store.recent()["QL-1"] == nil)   // oldest pruned
    }
}

private func pr(_ n: Int, _ title: String, branch: String = "me/change", author: String = "me", hours: Double = 10,
                review: PullRequest.Review = .reviewRequired, checks: PullRequest.Checks = .passing,
                mergedHoursAgo: Double? = nil, reviewers: [String] = []) -> PullRequest {
    PullRequest(id: "PR_\(n)", number: n, title: title, url: URL(string: "https://github.com/acme/app/pull/\(n)")!,
                repo: "acme/app", author: author, branch: branch, body: "", isDraft: false,
                createdAt: now.addingTimeInterval(-hours * 3_600), updatedAt: now.addingTimeInterval(-hours * 1_800),
                mergedAt: mergedHoursAgo.map { now.addingTimeInterval(-$0 * 3_600) }, review: review, checks: checks,
                mergeable: .mergeable, additions: 1, deletions: 1, defaultMergeMethod: "SQUASH", requestedReviewers: reviewers)
}

private func issue(_ key: String, _ status: String, _ category: JiraIssue.Category, hours: Double = 10,
                   priority: String = "Medium") -> JiraIssue {
    JiraIssue(key: key, summary: "Ticket \(key)", status: status, category: category, priority: priority, type: "Story",
              url: site.appendingPathComponent("browse/\(key)"), updated: now.addingTimeInterval(-hours * 3_600), due: nil)
}

struct TaskContextTests {
    private let github = GitHubSnapshot(
        viewer: "me",
        reviewRequested: [pr(5, "feat: dashboard for QL-3001", author: "ana", hours: 30)],
        mine: [pr(1, "feat: exporter", branch: "me/ql-3001-exporter", hours: 24, reviewers: ["ana"]),
               pr(2, "fix: unrelated QL-30012", hours: 2),
               pr(3, "test: exporter edge cases (QL-3001)", hours: 3, review: .approved)],
        mergedRecently: [pr(4, "chore: prep QL-3001", mergedHoursAgo: 30)])

    @Test func matchesPRsToTheTicketByKey() {
        let linked = TaskContext.pullRequests(for: "QL-3001", in: github, projects: ["QL"])
        #expect(linked.map(\.pr.number) == [3, 1, 5, 4])   // mine (latest first), then reviews, then merged
        #expect(linked.map(\.role) == [.mine, .mine, .review, .merged])
        #expect(TaskContext.pullRequests(for: "QL-9999", in: github, projects: ["QL"]).isEmpty)
    }

    @Test func waitingLinesComeFromThePlan() {
        let plan = Planner.build(github: github, myIssues: [issue("QL-3001", "In Progress", .inProgress)], linkedIssues: [:],
                                 projects: ["QL"], now: now)
        let lines = TaskContext.waiting(for: "QL-3001", plan: plan, projects: ["QL"])
        #expect(lines.map(\.text) == ["You owe a review to ana", "app#3 is ready to merge", "Waiting on ana's review"])
        #expect(lines.map(\.kind) == [.onYou, .ready, .onOthers])
    }

    @Test func reviewPhrases() {
        #expect(TaskContext.reviewPhrase([]) == "a review")
        #expect(TaskContext.reviewPhrase(["lee", "ana"]) == "reviews from lee and ana")
        #expect(TaskContext.reviewPhrase(["a", "b", "c"]) == "reviews from a, b and 1 other")
    }

    @Test func switcherListsInProgressThenToDo() {
        let mine = [issue("QL-1", "To Do", .todo), issue("QL-2", "In Review", .inProgress),
                    issue("QL-3", "In Progress", .inProgress, priority: "Low"), issue("QL-4", "In Progress", .inProgress, priority: "High"),
                    issue("QL-5", "Done", .done)]
        #expect(TaskContext.tickets(mine).map(\.key) == ["QL-4", "QL-3", "QL-1"])
        #expect(TaskContext.tickets(mine, filter: .only(["In Review"])).map(\.key) == ["QL-2"])
    }

    @Test func whereWasIPrefersTheLastOpenedInProgressTicket() {
        let mine = [issue("QL-1", "In Progress", .inProgress, hours: 1), issue("QL-2", "In Progress", .inProgress, hours: 50),
                    issue("QL-3", "In Review", .inProgress), issue("QL-4", "To Do", .todo)]
        #expect(TaskContext.whereWasI(mine, recent: [:])?.key == "QL-1")                       // most recently updated
        #expect(TaskContext.whereWasI(mine, recent: ["QL-2": now, "QL-1": now.addingTimeInterval(-60)])?.key == "QL-2")
        #expect(TaskContext.whereWasI(mine, recent: ["QL-3": now, "QL-4": now])?.key == "QL-1")  // not in progress → ignored
        #expect(TaskContext.whereWasI([issue("QL-4", "To Do", .todo)], recent: [:]) == nil)
    }

    @Test func parsesRequestedReviewers() throws {
        let json = #"""
        {"data":{"viewer":{"login":"me"},"mine":{"nodes":[{"id":"PR_9","number":9,"title":"t","url":"https://github.com/acme/app/pull/9",
         "repository":{"nameWithOwner":"acme/app"},"reviewRequests":{"nodes":[{"requestedReviewer":{"login":"ana"}},
         {"requestedReviewer":{"name":"design-team"}},{"requestedReviewer":null}]}}]}}}
        """#
        let snapshot = try GitHubClient.parseSnapshot(Data(json.utf8))
        #expect(snapshot.mine.first?.requestedReviewers == ["ana", "design-team"])
    }
}

struct TaskSlackTests {
    @Test func findsRecentMessagesAboutTheKey() throws {
        let matches = try SlackClient.parseSearch(fixture("slack-search-key"))
        #expect(matches.first?.userName == "ana.example")
        let items = TaskSlack.mentions(of: "QL-3001", in: matches, teamId: "T0000ACME", names: ["UPRI": "Priya", "UANA": "Ana"])
        // QL-30012 isn't QL-3001; the duplicate hit is dropped; newest first.
        #expect(items.map(\.from) == ["UANA", "UPRI", "UJO"])
        #expect(items.map(\.fromName) == ["Ana", "Priya", "Someone"])
        #expect(items.map(\.placeLabel) == ["#eng", "DM", "Group DM"])
        #expect(items[0].text == "Pushed the exporter for QL-3001, can someone try QL-3001?")
        #expect(items[1].text == "@Ana is QL-3001 ready for QA?")
        #expect(items[0].permalink?.absoluteString == "https://acme-example.slack.com/archives/C0000ENG/p1794999000000800")
        #expect(TaskSlack.mentions(of: "QL-3001", in: matches, teamId: "T", names: [:], limit: 2).count == 2)
    }

    @Test func searchesForTheKeyAsAPhrase() {
        #expect(TaskSlack.query(for: "QL-3001") == "\"QL-3001\"")
    }
}
