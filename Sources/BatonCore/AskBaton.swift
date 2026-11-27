import Foundation

/// What Ask Baton can see: the same data the popover shows, as of the last refresh.
public struct AskContext: Sendable {
    public var plan: Plan
    public var myIssues: [JiraIssue]
    public var linked: [String: JiraIssue]
    public var github: GitHubSnapshot?
    public var projects: Set<String>
    /// PR ids already nudged today (one nudge per PR per day).
    public var nudgedToday: Set<String>
    public var now: Date

    public init(plan: Plan, myIssues: [JiraIssue] = [], linked: [String: JiraIssue] = [:], github: GitHubSnapshot? = nil,
                projects: Set<String> = [], nudgedToday: Set<String> = [], now: Date = Date()) {
        self.plan = plan; self.myIssues = myIssues; self.linked = linked; self.github = github; self.projects = projects
        self.nudgedToday = nudgedToday; self.now = now
    }

    var issues: [JiraIssue] {
        var seen = Set<String>()
        let fromPlan = (plan.now + plan.later + plan.move + plan.waiting).compactMap(\.issue)
        return (myIssues + Array(linked.values) + fromPlan).filter { seen.insert($0.key).inserted }
    }

    var prs: [PullRequest] {
        var seen = Set<String>()
        let fromPlan = (plan.now + plan.waiting + plan.move).compactMap(\.pr)
        return (fromPlan + (github.map(ReplyAssist.allPRs) ?? [])).filter { seen.insert($0.id).inserted }
    }

    var slack: [SlackItem] { plan.now.compactMap(\.slack) }

    func issue(for pr: PullRequest) -> JiraIssue? {
        JiraKeys.find(in: pr, projects: projects).lazy.compactMap { key in self.issues.first { $0.key == key } }.first
    }
}

/// Something Ask Baton suggests doing. Nothing runs until you confirm it in the panel.
public enum ProposedAction: Sendable, Equatable, Identifiable {
    /// Move an In Progress ticket to In Review.
    case finish(JiraIssue)
    /// Create a branch (and move the ticket to In Progress).
    case start(JiraIssue)
    case merge(PullRequest)
    /// Post `message` as a comment on the PR.
    case nudge(PullRequest, message: String)
    /// Reply in a Slack thread (`message` nil = draft one with AI first).
    case reply(SlackItem, message: String?)
    /// A message for someone Baton has no thread with: copy it.
    case message(person: String, text: String)
    case copyStandup(String)

    public var id: String {
        switch self {
        case .finish(let i): "finish:\(i.key)"
        case .start(let i): "start:\(i.key)"
        case .merge(let p): "merge:\(p.id)"
        case .nudge(let p, _): "nudge:\(p.id)"
        case .reply(let s, _): "reply:\(s.id)"
        case .message(let person, _): "message:\(person.lowercased())"
        case .copyStandup: "standup"
        }
    }

    public var title: String {
        switch self {
        case .finish(let i): "Move \(i.key) to In Review"
        case .start(let i): "Start \(i.key)"
        case .merge(let p): "Merge \(p.shortName)"
        case .nudge(let p, _): "Nudge reviewers on \(p.shortName)"
        case .reply(let s, let m): m == nil ? "Draft a reply to \(s.fromName)" : "Reply to \(s.fromName) in Slack"
        case .message(let person, _): "Message for \(person)"
        case .copyStandup: "Copy your standup"
        }
    }

    /// What exactly will happen (shown under the title).
    public var detail: String {
        switch self {
        case .finish(let i): "\(i.summary) · \(i.status) → In Review in Jira"
        case .start(let i): "Creates a branch for “\(i.summary)” on GitHub\(StartWork.offersMove(i) ? " and moves it to In Progress" : "")"
        case .merge(let p): "\(p.title) · \(p.defaultMergeMethod.lowercased()) merge on GitHub"
        case .nudge(_, let m): m
        case .reply(let s, let m): m ?? "On-device draft for: “\(s.text)”"
        case .message(_, let t): t
        case .copyStandup(let t): t
        }
    }

    /// The confirm button.
    public var confirmTitle: String {
        switch self {
        case .finish: "Move"
        case .start: "Start"
        case .merge: "Merge"
        case .nudge: "Post comment"
        case .reply(_, let m): m == nil ? "Draft" : "Send"
        case .message, .copyStandup: "Copy"
        }
    }

    public var symbol: String {
        switch self {
        case .finish: "checkmark.circle"
        case .start: "arrow.triangle.branch"
        case .merge: "checkmark.seal"
        case .nudge: "hand.wave"
        case .reply: "arrowshape.turn.up.left"
        case .message: "bubble.left"
        case .copyStandup: "text.bubble"
        }
    }

    /// Changes something outside this Mac (vs. copying or drafting).
    public var changesSomething: Bool {
        switch self {
        case .finish, .start, .merge, .nudge: true
        case .reply(_, let m): m != nil
        case .message, .copyStandup: false
        }
    }
}

/// The proposals shown in the Ask panel, each confirmed (or dismissed) on its own, or all at once.
public struct ProposalList: Sendable, Equatable {
    public enum Status: Sendable, Equatable { case pending, running, done(String), failed(String), dismissed }
    public struct Entry: Sendable, Equatable, Identifiable {
        public let action: ProposedAction
        public var status: Status
        public var id: String { action.id }
    }

    public private(set) var entries: [Entry] = []
    public init(_ actions: [ProposedAction] = []) { actions.forEach { add($0) } }

    /// Adds unless the same action is already listed (the first wording wins).
    public mutating func add(_ action: ProposedAction) {
        guard !entries.contains(where: { $0.id == action.id }) else { return }
        entries.append(Entry(action: action, status: .pending))
    }

    public var pending: [Entry] { entries.filter { $0.status == .pending } }
    public var isEmpty: Bool { entries.isEmpty }

    /// Marks one pending action as running and returns it for the app to execute. Anything else: nil.
    public mutating func confirm(_ id: String) -> ProposedAction? {
        guard let i = entries.firstIndex(where: { $0.id == id }), entries[i].status == .pending else { return nil }
        entries[i].status = .running
        return entries[i].action
    }

    /// "Do all": every pending action, in order (after the panel's single confirmation).
    public mutating func confirmAll() -> [ProposedAction] { pending.compactMap { confirm($0.id) } }

    public mutating func dismiss(_ id: String) {
        guard let i = entries.firstIndex(where: { $0.id == id }), entries[i].status == .pending else { return }
        entries[i].status = .dismissed
    }

    public mutating func finish(_ id: String, _ result: Result<String, AskActionError>) {
        guard let i = entries.firstIndex(where: { $0.id == id }), entries[i].status == .running else { return }
        switch result {
        case .success(let message): entries[i].status = .done(message)
        case .failure(let error): entries[i].status = .failed(error.message)
        }
    }
}

public struct AskActionError: LocalizedError, Sendable, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// Collects what the tools looked at and proposed during one Ask turn (tools run off the main actor).
public final class AskRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var _touched: [String] = []
    private var _proposals: [ProposedAction] = []
    public init() {}

    public func touch(_ label: String) {
        lock.withLock { if !_touched.contains(label) { _touched.append(label) } }
    }
    public func propose(_ action: ProposedAction) {
        lock.withLock { if !_proposals.contains(where: { $0.id == action.id }) { _proposals.append(action) } }
    }
    /// "your plan", "QL-2049", "platform#675".
    public var touched: [String] { lock.withLock { _touched } }
    public var proposals: [ProposedAction] { lock.withLock { _proposals } }
}

/// Ask Baton's tools over `AskContext`. Read-only ones answer in a few lines; the others only propose.
public enum AskTools {
    public static let instructions = """
    You are Baton, a calm assistant in a developer's menu bar. You can see their GitHub PRs, Jira tickets and \
    unanswered Slack messages ONLY through your tools. Always call a tool before answering about their work, and use \
    only what tools return — never invent tickets, PRs, people, dates or statuses.
    Tools that change things (finishTicket, startTicket, mergePR, nudgeReviewers, messageTeammate) only PROPOSE the \
    action; the user confirms it in the panel. Say what you proposed, in one sentence.
    Answer in at most 3 short sentences, plain text, no lists unless asked.
    """

    public static func prompt(_ query: String) -> AIPrompt {
        AIPrompt(instructions: instructions, prompt: PromptBudget.clip(query, maxChars: 500), temperature: 0.3)
    }

    /// The tools for one turn. `standup` builds the deterministic standup when asked for it.
    public static func specs(_ ctx: AskContext, recorder: AskRecorder,
                             standup: @escaping @Sendable () async -> String) -> [AIToolSpec] {
        typealias Arg = AIToolSpec.Argument
        return [
            AIToolSpec(name: "listTodayPlan", description: "The user's prioritized plan for today: what to do next, reviews they owe, PRs to merge or fix, tickets, Slack messages waiting.") { _ in
                recorder.touch("your plan")
                return planSummary(ctx)
            },
            AIToolSpec(name: "whatsBlocking", description: "What is blocking the user or holding others up: failing checks, conflicts, PRs waiting on review, reviews owed.") { _ in
                recorder.touch("blockers")
                return blocking(ctx)
            },
            AIToolSpec(name: "findWork", description: "Look up a Jira ticket or pull request by key (QL-2049), PR (platform#675, #675) or words from its title.",
                       arguments: [Arg("query", "Ticket key, PR reference or a few title words")]) { args in
                describe(args["query"] ?? "", ctx, recorder: recorder)
            },
            AIToolSpec(name: "finishTicket", description: "Propose moving a Jira ticket to In Review (user confirms).",
                       arguments: [Arg("key", "Ticket key, e.g. QL-2049")]) { args in
                proposeFinish(args["key"] ?? "", ctx, recorder: recorder)
            },
            AIToolSpec(name: "startTicket", description: "Propose starting a ticket: create its branch and move it to In Progress (user confirms).",
                       arguments: [Arg("key", "Ticket key, e.g. QL-2049")]) { args in
                proposeStart(args["key"] ?? "", ctx, recorder: recorder)
            },
            AIToolSpec(name: "mergePR", description: "Propose merging one of the user's PRs that is ready (user confirms).",
                       arguments: [Arg("pr", "PR reference, e.g. platform#675")]) { args in
                proposeMerge(args["pr"] ?? "", ctx, recorder: recorder)
            },
            AIToolSpec(name: "nudgeReviewers", description: "Propose a polite comment asking reviewers to look at the user's waiting PR (user confirms).",
                       arguments: [Arg("pr", "PR reference, e.g. platform#675")]) { args in
                proposeNudge(args["pr"] ?? "", ctx, recorder: recorder)
            },
            AIToolSpec(name: "messageTeammate", description: "Propose a short Slack message or reply to a teammate (user confirms before anything is sent).",
                       arguments: [Arg("person", "Their first name"), Arg("message", "The message, written as the user, using only known facts")]) { args in
                proposeMessage(person: args["person"] ?? "", message: args["message"], ctx, recorder: recorder)
            },
            AIToolSpec(name: "draftStandup", description: "Write the user's standup from their GitHub and Jira activity.") { _ in
                recorder.touch("standup")
                let text = await standup()
                recorder.propose(.copyStandup(text))
                return "Standup drafted and shown to the user with a Copy button:\n" + PromptBudget.clip(text, maxChars: 900)
            },
        ]
    }

    // MARK: Read-only

    public static func planSummary(_ ctx: AskContext) -> String {
        var lines: [String] = []
        if let next = ctx.plan.next { lines.append("Next best action: \(line(next, ctx))") }
        let rest = ctx.plan.now.dropFirst(ctx.plan.next == ctx.plan.now.first ? 1 : 0)
        if !rest.isEmpty { lines.append("Also needs the user now:\n" + rest.prefix(6).map { "- \(line($0, ctx))" }.joined(separator: "\n")) }
        let tickets = ctx.plan.later.prefix(5)
        if !tickets.isEmpty { lines.append("Their tickets:\n" + tickets.map { "- \(line($0, ctx))" }.joined(separator: "\n")) }
        if !ctx.plan.waiting.isEmpty {
            lines.append("Their PRs waiting on others:\n" + ctx.plan.waiting.prefix(4).map { "- \(line($0, ctx))" }.joined(separator: "\n"))
        }
        return lines.isEmpty ? "Nothing needs the user right now." : PromptBudget.clip(lines.joined(separator: "\n"), maxChars: 1_600)
    }

    public static func blocking(_ ctx: AskContext) -> String {
        var lines: [String] = []
        for item in ctx.plan.now {
            if case .fix(let reason) = item.kind, let pr = item.pr { lines.append("- \(pr.shortName): \(reason.lowercased())") }
        }
        for item in ctx.plan.waiting where ctx.now.timeIntervalSince(item.since) > Nudge.after {
            guard let pr = item.pr else { continue }
            let who = pr.requestedReviewers.isEmpty ? "" : " from \(pr.requestedReviewers.joined(separator: ", "))"
            lines.append("- \(pr.shortName) has waited \(Standup.longAge(from: item.since, to: ctx.now)) for review\(who)")
        }
        let owed = ctx.plan.now.filter { $0.kind == .review || $0.kind == .reReview }
        if !owed.isEmpty {
            lines.append("- The user is holding up \(owed.count) review\(owed.count == 1 ? "" : "s"): "
                         + owed.prefix(4).compactMap { $0.pr.map { "\($0.author)'s \($0.shortName)" } }.joined(separator: ", "))
        }
        return lines.isEmpty ? "Nothing is blocking the user right now." : lines.joined(separator: "\n")
    }

    static func line(_ item: PlanItem, _ ctx: AskContext) -> String {
        let age = Standup.longAge(from: item.since, to: ctx.now)
        let pr = item.pr.map { "\($0.shortName) “\(Standup.clip($0.title))”" } ?? ""
        switch item.kind {
        case .merge: return "merge \(pr) (approved, checks passed)"
        case .fix(let reason): return "fix \(pr): \(reason.lowercased())"
        case .review: return "review \(item.pr?.author ?? "a teammate")'s \(pr), waiting \(age)"
        case .reReview: return "re-review \(item.pr?.author ?? "a teammate")'s \(pr) (new commits)"
        case .work, .move: return item.issue.map { "\($0.key) “\(Standup.clip($0.summary))” (\($0.status))" } ?? ""
        case .waiting:
            let who = item.pr?.requestedReviewers.isEmpty == false ? " on \(item.pr!.requestedReviewers.joined(separator: ", "))" : ""
            return "\(pr) waiting\(who) for \(age)"
        case .slack: return item.slack.map { "reply to \($0.fromName) (\($0.placeLabel), \(age)): “\(Standup.clip($0.text))”" } ?? ""
        case .promise: return item.promise.map { "action item \($0.party): “\(Standup.clip($0.title))” (\($0.dueLabel(now: Date())))" } ?? ""
        }
    }

    static func describe(_ query: String, _ ctx: AskContext, recorder: AskRecorder) -> String {
        if let issue = findTicket(query, ctx) {
            recorder.touch(issue.key)
            var s = ReplyAssist.issueLine(issue)
            let prs = ctx.prs.filter { JiraKeys.find(in: $0, projects: ctx.projects).contains(issue.key) }
            if !prs.isEmpty { s += " PRs: " + prs.map { ReplyAssist.prLine($0, viewer: ctx.github?.viewer, now: ctx.now) }.joined(separator: " ") }
            return s
        }
        if let pr = findPR(query, ctx) {
            recorder.touch(pr.shortName)
            return ReplyAssist.prLine(pr, viewer: ctx.github?.viewer, now: ctx.now)
        }
        return "No ticket or PR matches “\(query)”."
    }

    // MARK: Lookups

    /// "QL-2049", "ql 2049", "2049", or words from the summary.
    public static func findTicket(_ query: String, _ ctx: AskContext) -> JiraIssue? {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return nil }
        let normalized = q.uppercased().replacingOccurrences(of: #"([A-Z][A-Z0-9]{1,9})[\s_]+(\d+)"#, with: "$1-$2", options: .regularExpression)
        if let key = JiraKeys.find(in: [normalized]).first { return ctx.issues.first { $0.key == key } }
        if let n = Int(q.trimmingCharacters(in: CharacterSet(charactersIn: "#"))) {
            return ctx.issues.first { $0.key.hasSuffix("-\(n)") }
        }
        return bestMatch(q, ctx.issues.map { ($0, $0.summary) })
    }

    /// "platform#675", "#675", "675", a GitHub URL, or title words.
    public static func findPR(_ query: String, _ ctx: AskContext) -> PullRequest? {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return nil }
        if let ref = ReplyAssist.prRefs(in: q).first {
            return ctx.prs.first { $0.number == ref.number && ReplyAssist.repoName($0.repo) == ref.repo }
                ?? ctx.prs.first { $0.number == ref.number }
        }
        if let n = Int(q.trimmingCharacters(in: CharacterSet(charactersIn: "#"))) { return ctx.prs.first { $0.number == n } }
        if let key = JiraKeys.find(in: [q.uppercased()], projects: ctx.projects).first {
            return ctx.prs.first { JiraKeys.find(in: $0, projects: ctx.projects).contains(key) && $0.mergedAt == nil }
        }
        return bestMatch(q, ctx.prs.map { ($0, $0.title) })
    }

    /// An unanswered Slack message from someone whose name starts with `person` ("ana" → "Ana Ruiz").
    public static func findSlack(_ person: String, _ ctx: AskContext) -> SlackItem? {
        let p = person.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "@"))).lowercased()
        guard !p.isEmpty else { return nil }
        return ctx.slack.last { $0.fromName.lowercased() == p }
            ?? ctx.slack.last { $0.fromName.lowercased().split(separator: " ").contains { $0.hasPrefix(p) } }
    }

    /// The candidate sharing the most (3+ letter) words with the query; at least half of the query's words.
    static func bestMatch<T>(_ query: String, _ candidates: [(T, String)]) -> T? {
        let words = Set(query.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count >= 3 })
            .subtracting(["the", "and", "for", "ticket", "pr", "pull", "request"])
        guard !words.isEmpty else { return nil }
        let scored = candidates.map { c -> (T, Int) in
            let text = Set(c.1.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
            return (c.0, words.filter { w in text.contains { $0.hasPrefix(w) } }.count)
        }
        guard let best = scored.max(by: { $0.1 < $1.1 }), best.1 * 2 >= words.count, best.1 > 0 else { return nil }
        return best.0
    }

    // MARK: Proposals (nothing runs here)

    static func proposeFinish(_ key: String, _ ctx: AskContext, recorder: AskRecorder) -> String {
        guard let issue = findTicket(key, ctx) else { return "No ticket matches “\(key)”; nothing proposed." }
        recorder.touch(issue.key)
        guard issue.category == .inProgress else { return "\(issue.key) is \(issue.status), not In Progress; nothing proposed." }
        recorder.propose(.finish(issue))
        return "Proposed moving \(issue.key) “\(Standup.clip(issue.summary))” to In Review. Waiting for the user to confirm."
    }

    static func proposeStart(_ key: String, _ ctx: AskContext, recorder: AskRecorder) -> String {
        guard let issue = findTicket(key, ctx) else { return "No ticket matches “\(key)”; nothing proposed." }
        recorder.touch(issue.key)
        guard issue.category != .done else { return "\(issue.key) is already done." }
        recorder.propose(.start(issue))
        return "Proposed starting \(issue.key): a new branch, and moving it to In Progress. Waiting for the user to confirm."
    }

    static func proposeMerge(_ ref: String, _ ctx: AskContext, recorder: AskRecorder) -> String {
        guard let pr = findPR(ref, ctx) else { return "No PR matches “\(ref)”; nothing proposed." }
        recorder.touch(pr.shortName)
        guard pr.author == ctx.github?.viewer || ctx.plan.now.contains(where: { $0.kind == .merge && $0.pr?.id == pr.id }) else {
            return "\(pr.shortName) isn't the user's PR; nothing proposed."
        }
        guard pr.isReadyToMerge else { return "\(pr.shortName) isn't ready to merge: \(ReplyAssist.prLine(pr, viewer: nil, now: ctx.now))" }
        recorder.propose(.merge(pr))
        return "Proposed merging \(pr.shortName). Waiting for the user to confirm."
    }

    static func proposeNudge(_ ref: String, _ ctx: AskContext, recorder: AskRecorder) -> String {
        guard let pr = findPR(ref, ctx) else { return "No PR matches “\(ref)”; nothing proposed." }
        recorder.touch(pr.shortName)
        guard pr.mergedAt == nil, pr.review != .approved else { return "\(pr.shortName) doesn't need a nudge (approved or merged)." }
        guard !ctx.nudgedToday.contains(pr.id) else { return "The user already nudged \(pr.shortName) today; nothing proposed." }
        let facts = NudgeFacts.build(pr: pr, issue: ctx.issue(for: pr), now: ctx.now)
        recorder.propose(.nudge(pr, message: facts.fallback))
        return "Proposed this comment on \(pr.shortName): \(facts.fallback)"
    }

    static func proposeMessage(person: String, message: String?, _ ctx: AskContext, recorder: AskRecorder) -> String {
        let name = person.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return "Who should get the message?" }
        let text = message.map { ReplyAssist.clean(PromptBudget.clip($0, maxChars: 600)) }.flatMap { $0.isEmpty ? nil : $0 }
        if let item = findSlack(name, ctx) {
            recorder.touch("Slack · \(item.fromName)")
            recorder.propose(.reply(item, message: text))
            return "Proposed a reply to \(item.fromName) in their Slack thread. Waiting for the user to confirm."
        }
        guard let text else { return "Baton has no Slack thread with \(name); say what the message should be." }
        recorder.touch("Slack · \(name.capitalizedFirst)")
        recorder.propose(.message(person: name.capitalizedFirst, text: text))
        return "Proposed a message for \(name) the user can copy into Slack."
    }
}

/// Deterministic backup for Ask: obvious commands ("finish QL-2049", "merge platform#675", "nudge #675")
/// become proposals even if the model didn't call the tool. Nothing runs without confirmation either way.
public enum AskRouter {
    public static func proposals(for query: String, _ ctx: AskContext) -> [ProposedAction] {
        let recorder = AskRecorder()
        let q = query.lowercased()
        // Split "finish QL-2049 and tell Ana …" into clauses so each verb sees its own target.
        let clauses = q.components(separatedBy: CharacterSet(charactersIn: ",;.")).flatMap { $0.components(separatedBy: " and ") }
            .flatMap { $0.components(separatedBy: " then ") }
        for clause in clauses {
            let words = clause.split(separator: " ").map(String.init)
            guard let verb = words.first(where: { verbs[$0] != nil }).flatMap({ verbs[$0] }) else { continue }
            let target = clause
            switch verb {
            case .finish:
                if let key = JiraKeys.find(in: [target.uppercased()], projects: ctx.projects).first { _ = AskTools.proposeFinish(key, ctx, recorder: recorder) }
            case .start:
                if let key = JiraKeys.find(in: [target.uppercased()], projects: ctx.projects).first { _ = AskTools.proposeStart(key, ctx, recorder: recorder) }
            case .merge:
                if let ref = prReference(target) { _ = AskTools.proposeMerge(ref, ctx, recorder: recorder) }
            case .nudge:
                if let ref = prReference(target) { _ = AskTools.proposeNudge(ref, ctx, recorder: recorder) }
            case .reply:
                if let item = ctx.slack.first(where: { item in words.contains { $0.count >= 3 && item.fromName.lowercased().hasPrefix($0) } }) {
                    recorder.propose(.reply(item, message: nil))
                }
            case .standup:
                break   // needs the standup text; the model's draftStandup tool handles it
            }
        }
        return recorder.proposals
    }

    enum Verb { case finish, start, merge, nudge, reply, standup }
    static let verbs: [String: Verb] = [
        "finish": .finish, "finished": .finish, "done": .finish, "complete": .finish,
        "start": .start, "begin": .start,
        "merge": .merge, "ship": .merge,
        "nudge": .nudge, "ping": .nudge, "remind": .nudge, "chase": .nudge,
        "reply": .reply, "answer": .reply, "respond": .reply, "tell": .reply, "message": .reply, "dm": .reply,
        "standup": .standup,
    ]

    /// "platform#675", "#675", or "pr 675".
    static func prReference(_ text: String) -> String? {
        if let ref = ReplyAssist.prRefs(in: text).first { return "\(ref.repo)#\(ref.number)" }
        if let r = text.range(of: #"(?:#|\bpr\s*)(\d{1,6})\b"#, options: .regularExpression) {
            return String(text[r]).filter(\.isNumber)
        }
        return nil
    }
}
