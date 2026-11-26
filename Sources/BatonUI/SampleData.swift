import BatonCore
import Foundation

/// Fake but realistic plans for rendering the popover, built through the real `Planner`.
/// No real company content.
public enum SampleData {
    public static let now = Date()
    static let jira = URL(string: "https://example.atlassian.net/browse/")!

    static func ago(_ hours: Double) -> Date { now.addingTimeInterval(-hours * 3_600) }

    /// `key` links the PR to a ticket through its branch name.
    static func pr(_ n: Int, _ title: String, key: Int? = nil, repo: String = "acme/web", author: String = "me",
                   hours: Double = 20, review: PullRequest.Review = .reviewRequired, checks: PullRequest.Checks = .passing,
                   mergeable: PullRequest.Mergeable = .mergeable, add: Int = 42, del: Int = 7,
                   mergedHoursAgo: Double? = nil) -> PullRequest {
        PullRequest(id: "PR_\(n)", number: n, title: title, url: URL(string: "https://github.com/\(repo)/pull/\(n)")!,
                    repo: repo, author: author, branch: key.map { "\(author)/acme-\($0)-work" } ?? "\(author)/change-\(n)",
                    body: "", isDraft: false, createdAt: ago(hours), updatedAt: ago(hours / 2),
                    mergedAt: mergedHoursAgo.map(ago), review: review, checks: checks,
                    mergeable: mergeable, additions: add, deletions: del, defaultMergeMethod: "SQUASH")
    }

    static func issue(_ n: Int, _ summary: String, status: String = "To Do", category: JiraIssue.Category = .todo,
                      priority: String? = "Medium", hours: Double = 30, dueInDays: Double? = nil) -> JiraIssue {
        JiraIssue(key: "ACME-\(n)", summary: summary, status: status, category: category, priority: priority,
                  type: "Story", url: jira.appendingPathComponent("ACME-\(n)"), updated: ago(hours),
                  due: dueInDays.map { now.addingTimeInterval($0 * 86_400) })
    }

    public static func plan(_ github: GitHubSnapshot, mine: [JiraIssue], linked: [JiraIssue], slack: [SlackItem] = []) -> Plan {
        Planner.build(github: github, myIssues: mine, linkedIssues: Dictionary(uniqueKeysWithValues: linked.map { ($0.key, $0) }),
                      projects: ["ACME"], slack: slack, now: now)
    }

    static func message(_ channel: String, hours: Double, _ place: SlackItem.Place, from name: String, _ text: String) -> SlackItem {
        SlackItem(channelId: channel, ts: String(format: "%.6f", ago(hours).timeIntervalSince1970), teamId: "T0000ACME",
                  place: place, from: "U\(name.uppercased())", fromName: name, text: text)
    }

    /// Unanswered Slack messages (fake people, fake text).
    public static var slack: [SlackItem] {
        [
            message("D0000PRI", hours: 5, .dm, from: "Priya", "Could you look over the rollout plan before 3? Mostly the rollback step."),
            message("C0000DES", hours: 26, .mention(channel: "design-crit"), from: "Jonas",
                    "@you does the new empty state work on the small phone layout, or should we drop the illustration?"),
            message("G0000GRP", hours: 3, .groupDM, from: "Lee", "Are we still on for the demo tomorrow? I can drive if you share the build."),
        ]
    }

    /// ~25 items across all four sections.
    public static var long: Plan {
        let github = GitHubSnapshot(
            viewer: "me",
            reviewRequested: [
                pr(1377, "feat: export reports as CSV", key: 305, author: "ana", hours: 50, add: 318, del: 24),
                pr(1381, "fix: timezone offset in weekly digest emails", repo: "acme/mailer", author: "marco", hours: 30, add: 12, del: 3),
                pr(1402, "docs: document the deploy pipeline", repo: "acme/infra", author: "sam", hours: 3, add: 64, del: 0),
            ],
            reReview: [
                pr(1360, "feat: onboarding checklist with progress that persists across devices and sessions", author: "lee", hours: 8, add: 540, del: 88),
            ],
            mine: [
                pr(1412, "feat: add keyboard shortcuts to the command palette", key: 311, hours: 4, review: .approved),
                pr(1408, "fix: debounce search input on the dashboard", repo: "acme/api", hours: 10, review: .approved),
                pr(1399, "refactor: split the billing service into smaller modules with clearer boundaries and typed events", key: 298,
                   repo: "acme/api", hours: 18, checks: .failing),
                pr(1390, "chore: upgrade build tooling", hours: 52, mergeable: .conflicting),
                pr(1371, "feat: bulk archive projects", hours: 75),
                pr(1385, "fix: retry failed webhook deliveries with backoff", repo: "acme/api", hours: 30),
                pr(1395, "feat: avatar upload with cropping", key: 318, hours: 12, review: .approved, checks: .pending),
                pr(1404, "test: cover the permissions matrix", key: 299, hours: 6),
                pr(1406, "chore: tidy lint config", repo: "acme/infra", hours: 2),
                pr(1409, "feat: share links expire after 7 days", hours: 1),
            ],
            mergedRecently: [
                pr(1350, "feat: dark mode for charts", key: 280, mergedHoursAgo: 20),
                pr(1344, "fix: pagination off-by-one", key: 276, mergedHoursAgo: 44),
                pr(1339, "chore: rotate API keys", key: 270, mergedHoursAgo: 70),
            ])
        return plan(github, mine: realStatusMix, linked: longLinked, slack: slack)
    }

    /// The real shape of the user's open Jira issues (fake titles): 17 In Review, 4 In Progress and
    /// 2 Ready for Dev Review (To Do category). With the default filter only the last 6 show.
    public static var realStatusMix: [JiraIssue] {
        let inProgress = [
            issue(297, "Move invoice generation to a background job", status: "In Progress", category: .inProgress, priority: "High", hours: 3),
            issue(320, "Settings page: notification preferences", status: "In Progress", category: .inProgress, hours: 24),
            issue(322, "Rate-limit the public search endpoint", status: "In Progress", category: .inProgress, hours: 30, dueInDays: -2),
            issue(325, "Clean up unused feature-flag checks", status: "In Progress", category: .inProgress, priority: "Low", hours: 50),
        ]
        let ready = [
            issue(331, "Investigate slow cold start on the reports page", status: "Ready for Dev Review", priority: "Highest", hours: 48, dueInDays: 1),
            issue(334, "Add empty states to the projects list", status: "Ready for Dev Review", hours: 72),
        ]
        let inReview = (0..<17).map { i in
            issue(350 + i, "Reviewed change \(i + 1)", status: "In Review", category: .inProgress, hours: Double(10 + i))
        }
        return inProgress + ready + inReview
    }

    static var longLinked: [JiraIssue] {
        [
            issue(311, "Command palette shortcuts", status: "In Review", category: .inProgress),
            issue(298, "Billing refactor", status: "In Progress", category: .inProgress),
            issue(305, "CSV export", status: "In Review", category: .inProgress),
            issue(318, "Avatar upload", status: "In Review", category: .inProgress),
            issue(299, "Permissions matrix tests", status: "To Do"),
            issue(280, "Dark mode for charts", status: "In Review", category: .inProgress),
            issue(276, "Pagination skips the last row", status: "QA", category: .inProgress),
            issue(270, "Rotate third-party API keys", status: "In Progress", category: .inProgress),
        ]
    }

    /// About ten items: fits under the height cap on a normal screen.
    public static var medium: Plan {
        let github = GitHubSnapshot(
            viewer: "me",
            reviewRequested: [pr(1377, "feat: export reports as CSV", key: 305, author: "ana", hours: 50, add: 318, del: 24)],
            mine: [
                pr(1412, "feat: add keyboard shortcuts to the command palette", key: 311, hours: 4, review: .approved),
                pr(1399, "refactor: split the billing service into smaller modules", key: 298, repo: "acme/api", hours: 18, checks: .failing),
                pr(1371, "feat: bulk archive projects", hours: 75),
            ],
            mergedRecently: [pr(1350, "feat: dark mode for charts", key: 280, mergedHoursAgo: 20)])
        return plan(github, mine: realStatusMix, linked: longLinked, slack: Array(slack.prefix(2)))
    }

    /// Three items.
    public static var short: Plan {
        let github = GitHubSnapshot(
            viewer: "me",
            reviewRequested: [pr(1377, "feat: export reports as CSV", author: "ana", hours: 50, add: 318, del: 24)],
            mine: [pr(1412, "feat: add keyboard shortcuts to the command palette", key: 311, hours: 4, review: .approved)])
        let mine = [issue(320, "Settings page: notification preferences", status: "In Progress", category: .inProgress, hours: 24)]
        let linked = [issue(311, "Command palette shortcuts", status: "In Review", category: .inProgress)]
        return plan(github, mine: mine, linked: linked)
    }

    /// Only Slack and tickets: what a non-developer might see (no PRs).
    public static var slackOnly: Plan {
        let mine = [
            issue(331, "Draft the Q1 onboarding email sequence", status: "To Do", priority: "High", hours: 20),
            issue(320, "Update the help-center article on exports", status: "In Progress", category: .inProgress, hours: 24),
        ]
        return plan(GitHubSnapshot(viewer: "me"), mine: mine, linked: [], slack: slack)
    }

    /// The Start sheet for the first startable to-do.
    public static var startDraft: StartWorkDraft {
        let i = issue(331, "Investigate slow cold start on the reports page", status: "Ready for Dev Review", priority: "Highest")
        var d = StartWorkDraft(issue: i, branch: StartWork.branchName(prefix: "sam", key: i.key, summary: i.summary),
                               repo: "acme/web", base: "main", offerMove: true)
        d.claudeFolder = "/Users/sam/Documents/web"
        return d
    }

    /// The Standup sheet, built by the real `Standup.build` from fake activity.
    public static var standupDraft: StandupDraft {
        let github = GitHubSnapshot(
            viewer: "me",
            reviewRequested: [pr(1377, "feat: export reports as CSV", key: 305, author: "ana", hours: 50)],
            mine: [pr(1412, "feat: add keyboard shortcuts to the command palette", key: 311, hours: 4, review: .approved),
                   pr(1399, "refactor: split the billing service", key: 298, repo: "acme/api", hours: 18, checks: .failing),
                   pr(1371, "feat: bulk archive projects", hours: 75)],
            mergedRecently: [pr(1350, "feat: dark mode for charts", key: 280, mergedHoursAgo: 20)],
            reviewedRecently: [ReviewedPR(pr: pr(1360, "feat: onboarding checklist", author: "lee"), reviewedAt: ago(22))])
        let p = plan(github, mine: realStatusMix, linked: longLinked)
        let text = Standup.build(github: github, plan: p, moved: [issue(276, "Pagination skips the last row", status: "Done", category: .done)],
                                 projects: ["ACME"], now: now).text
        return StandupDraft(text: text, heading: "Since yesterday", slackChannel: "#standup")
    }
}

// MARK: - Task window (fake ticket, fake people, fake text)

extension SampleData {
    private static func text(_ s: String, _ marks: [String] = [], href: String? = nil) -> ADFNode {
        ADFNode(type: "text", text: s, marks: marks.map { ADFNode.Mark(type: $0) } + (href.map { [ADFNode.Mark(type: "link", attrs: ["href": $0])] } ?? []))
    }
    private static func para(_ inline: ADFNode...) -> ADFNode { ADFNode(type: "paragraph", content: inline) }
    private static func item(_ inline: ADFNode...) -> ADFNode { ADFNode(type: "listItem", content: [ADFNode(type: "paragraph", content: inline)]) }
    private static func task(_ id: String, _ s: String, done: Bool = false) -> ADFNode {
        ADFNode(type: "taskItem", attrs: ["localId": id, "state": done ? "DONE" : "TODO"], content: [text(s)])
    }

    /// A description with most ADF node types.
    public static var taskDescription: ADFNode {
        ADFNode(type: "doc", content: [
            para(text("Invoices for large accounts time out when they're generated during the request. Move generation to the "),
                 text("jobs", ["code"]), text(" queue and email a link when the PDF is ready. "),
                 text("Design notes", href: "https://example.com/design"), text(".")),
            ADFNode(type: "heading", attrs: ["level": "3"], content: [text("Acceptance criteria")]),
            ADFNode(type: "bulletList", content: [
                item(text("Requests return in under "), text("300 ms", ["strong"]), text(" regardless of invoice size")),
                item(text("Failed jobs retry 3 times, then alert "), ADFNode(type: "mention", attrs: ["text": "@Priya"])),
                item(text("The old synchronous path stays behind a flag for one release")),
            ]),
            ADFNode(type: "taskList", content: [
                task("t1", "Add the generate-invoice job", done: true),
                task("t2", "Email template with the download link"),
                task("t3", "Load test with the 5k-line fixture"),
            ]),
            ADFNode(type: "panel", attrs: ["panelType": "warning"], content: [
                para(text("Don't change the invoice numbering — finance reconciles on it.")),
            ]),
            ADFNode(type: "heading", attrs: ["level": "3"], content: [text("Rollout")]),
            ADFNode(type: "orderedList", content: [
                item(text("Ship behind "), text("invoices.async", ["code"])),
                item(text("Enable for internal accounts, watch the queue for a day")),
                item(text("Enable for everyone")),
            ]),
            ADFNode(type: "codeBlock", attrs: ["language": "sh"], content: [text("make load-test FIXTURE=invoices-5k")]),
        ])
    }

    static var taskIssue: JiraIssue {
        issue(297, "Move invoice generation to a background job", status: "In Progress", category: .inProgress,
              priority: "High", hours: 3, dueInDays: -1)
    }

    static var taskGitHub: GitHubSnapshot {
        GitHubSnapshot(
            viewer: "me",
            reviewRequested: [pr(1421, "feat: invoice email template", key: 297, author: "lee", hours: 26, add: 88, del: 4)],
            mine: [
                PullRequest(id: "PR_1418", number: 1418, title: "feat: generate invoices in a background job (ACME-297)",
                            url: URL(string: "https://github.com/acme/api/pull/1418")!, repo: "acme/api", author: "me",
                            branch: "sam/acme-297-invoice-jobs", body: "", isDraft: false, createdAt: ago(28),
                            updatedAt: ago(2), mergedAt: nil, review: .reviewRequired, checks: .passing, mergeable: .mergeable,
                            additions: 412, deletions: 96, defaultMergeMethod: "SQUASH", requestedReviewers: ["ana"]),
                pr(1415, "chore: add the jobs queue config", key: 297, repo: "acme/api", hours: 30, review: .approved),
            ],
            mergedRecently: [pr(1402, "refactor: extract the invoice renderer", key: 297, repo: "acme/api", mergedHoursAgo: 50)])
    }

    /// The Task window with everything: PRs, waiting, Slack, checklist (one ticked locally) and notes.
    public static var taskFull: TaskWindowState {
        let github = taskGitHub
        let plan = SampleData.plan(github, mine: [taskIssue] + realStatusMix.dropFirst(), linked: [])
        var state = TaskWindowState(
            key: taskIssue.key, issue: taskIssue, tickets: TaskContext.tickets(realStatusMix),
            prs: TaskContext.pullRequests(for: taskIssue.key, in: github, projects: ["ACME"]),
            waiting: TaskContext.waiting(for: taskIssue.key, plan: plan, projects: ["ACME"]),
            slack: .loaded([
                message("C0000ENG", hours: 2, .mention(channel: "eng-billing"), from: "Ana",
                        "Left two comments on ACME-297 — mostly about the retry backoff, looks good otherwise."),
                message("D0000PRI", hours: 7, .dm, from: "Priya", "Is ACME-297 going out this week? Finance asked about the large accounts."),
                message("C0000OPS", hours: 30, .mention(channel: "ops"), from: "Jonas", "Queue dashboards for ACME-297 are up, link in the thread."),
            ]),
            notes: TaskNotes(checked: ["task:t2": true],
                             notes: "Ana suggested exponential backoff capped at 10 min.\nAsk Priya which accounts to enable first."),
            notesSavedAt: now, canStart: false, now: now)
        state.apply(JiraIssueDetail(issue: taskIssue, description: taskDescription, links: [
            JiraIssueLink(relation: "blocks", key: "ACME-301", summary: "Monthly statements for enterprise plans", status: "To Do",
                          category: .todo, url: jira.appendingPathComponent("ACME-301")),
        ]))
        return state
    }

    /// A To Do ticket with no PR, Slack not connected, nothing local yet.
    public static var taskEmpty: TaskWindowState {
        let todo = issue(334, "Add empty states to the projects list", status: "Ready for Dev Review", priority: "Medium", hours: 72)
        var state = TaskWindowState(key: todo.key, issue: todo, tickets: TaskContext.tickets(realStatusMix),
                                    slack: .notConnected, canStart: true, now: now)
        state.apply(JiraIssueDetail(issue: todo, description: ADFNode(type: "doc", content: [
            para(text("When a workspace has no projects, the list is blank. Show a short explanation and a "),
                 text("New project", ["strong"]), text(" button instead.")),
        ])))
        return state
    }

    /// First open: description and Slack still loading.
    public static var taskLoading: TaskWindowState {
        TaskWindowState(key: "ACME-320", issue: nil, tickets: TaskContext.tickets(realStatusMix), detail: .loading,
                        slack: .loading, githubLoaded: false, now: now)
    }

    /// No ticket chosen yet.
    public static var taskPicker: TaskWindowState {
        TaskWindowState(tickets: TaskContext.tickets(realStatusMix), now: now)
    }
}
