import Foundation

// Live status of the Claude Code sessions Baton opens from Start. The session is launched with
// `claude --settings <hooks.json>`, so only Baton's own sessions report, and the user's Claude settings are
// untouched. Each hook writes its JSON input to a file in status/<TICKET>/; Baton reads them in order.

/// One hook event (or one of Baton's own launch/exit markers).
public struct ClaudeEvent: Sendable, Equatable {
    public var name: String
    public var toolName: String?
    public var message: String?
    /// The plan Claude proposed (ExitPlanMode's input).
    public var plan: String?
    public var date: Date

    public init(name: String, toolName: String? = nil, message: String? = nil, plan: String? = nil, date: Date) {
        self.name = name; self.toolName = toolName; self.message = message; self.plan = plan; self.date = date
    }

    /// Parses a hook's JSON input. Nil when it isn't one.
    public static func parse(_ data: Data, date: Date) -> ClaudeEvent? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let name = obj["hook_event_name"] as? String else { return nil }
        let input = obj["tool_input"] as? [String: Any]
        return ClaudeEvent(name: name, toolName: obj["tool_name"] as? String, message: obj["message"] as? String,
                           plan: input?["plan"] as? String, date: date)
    }
}

public struct ClaudeSessionStatus: Sendable, Equatable {
    public enum Phase: Sendable, Equatable {
        case starting, planning, planReady, working
        case needsYou(String)
        case finished, ended
    }

    public var key: String
    public var phase: Phase
    public var since: Date
    /// The last plan Claude proposed, for the PR description.
    public var plan: String?

    public init(key: String, phase: Phase, since: Date, plan: String? = nil) {
        self.key = key; self.phase = phase; self.since = since; self.plan = plan
    }

    /// "Plan ready — approve it in Terminal".
    public var label: String {
        switch phase {
        case .starting: "Claude is starting…"
        case .planning: "Claude is planning…"
        case .planReady: "Plan ready — approve it in Terminal"
        case .working: "Claude is working…"
        case .needsYou(let message): message
        case .finished: "Claude finished — review, then Finish"
        case .ended: "Claude session closed"
        }
    }

    /// Phases that wait on you (they notify and stand out in the list).
    public var needsAttention: Bool {
        switch phase {
        case .planReady, .needsYou, .finished: true
        default: false
        }
    }

    public var isActive: Bool {
        switch phase {
        case .starting, .planning, .working: true
        default: false
        }
    }
}

public enum ClaudeSession {
    /// Folds a session's events (oldest first) into its current status.
    public static func status(key: String, events: [ClaudeEvent]) -> ClaudeSessionStatus? {
        guard let first = events.first else { return nil }
        var s = ClaudeSessionStatus(key: key, phase: .starting, since: first.date)
        var approved = false
        func set(_ phase: ClaudeSessionStatus.Phase, _ date: Date) {
            if phase != s.phase { s.phase = phase; s.since = date }
        }
        for e in events {
            switch e.name {
            case "BatonLaunched":
                approved = false
                s.plan = nil
                set(.starting, e.date)
            case "SessionStart":
                set(approved ? .working : .planning, e.date)
            case "UserPromptSubmit":
                set(approved ? .working : .planning, e.date)
            case "PreToolUse" where e.toolName == "ExitPlanMode":
                if let plan = e.plan, !plan.isEmpty { s.plan = plan }
                set(.planReady, e.date)
            case "PostToolUse" where e.toolName == "ExitPlanMode":
                approved = true
                set(.working, e.date)
            case "Notification":
                // The approval prompt itself notifies too; keep "Plan ready" then.
                if s.phase != .planReady { set(.needsYou(needsYouLabel(e.message)), e.date) }
            case "Stop":
                if approved { set(.finished, e.date) } else if s.phase != .planReady { set(.needsYou("Claude asked you something"), e.date) }
            case "SessionEnd", "BatonEnded":
                set(.ended, e.date)
            default:
                break
            }
        }
        return s
    }

    static func needsYouLabel(_ message: String?) -> String {
        guard let m = message?.trimmingCharacters(in: .whitespacesAndNewlines), !m.isEmpty else { return "Claude needs you" }
        if m.lowercased().contains("permission") { return "Claude needs your permission" }
        if m.lowercased().contains("waiting for your input") { return "Claude is waiting for you" }
        return PromptBudget.clip(m, maxChars: 60)
    }

    /// The `--settings` JSON for Baton's sessions: hooks that each save their input to status/$BATON_TICKET/.
    public static func hooksSettings(statusRoot: String) -> String {
        let dir = "\(statusRoot)/${BATON_TICKET:-unknown}"
        let command = "d=\"\(dir)\"; mkdir -p \"$d\" && cat > \"$(mktemp \"$d/$(date +%s).XXXXXX\")\"; exit 0"
        func entry(_ matcher: String? = nil) -> [String: Any] {
            var e: [String: Any] = ["hooks": [["type": "command", "command": command, "timeout": 5]]]
            if let matcher { e["matcher"] = matcher }
            return e
        }
        let hooks: [String: Any] = [
            "SessionStart": [entry()],
            "UserPromptSubmit": [entry()],
            "PreToolUse": [entry("ExitPlanMode")],
            "PostToolUse": [entry("ExitPlanMode")],
            "Notification": [entry()],
            "Stop": [entry()],
            "SessionEnd": [entry()],
        ]
        let data = (try? JSONSerialization.data(withJSONObject: ["hooks": hooks], options: [.sortedKeys, .prettyPrinted])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }
}

// MARK: - Finish → PR

/// What the Finish sheet shows before you confirm.
public struct FinishDraft: Sendable, Equatable {
    public var issue: JiraIssue
    public var repo: String
    /// A PR that's already open for this ticket: Finish then only moves the ticket.
    public var existingPR: PullRequest?
    public var branch: String?
    public var base: String?
    /// Commits on the branch that aren't on the base.
    public var commits: [String]
    /// Commits not on GitHub yet (nil when the branch isn't local).
    public var unpushed: Int?
    public var uncommittedChanges: Bool
    public var title: String
    public var body: String
    public var loading: Bool
    public var error: String?
    public var offerMove: Bool

    public init(issue: JiraIssue, repo: String, existingPR: PullRequest? = nil, branch: String? = nil, base: String? = nil,
                commits: [String] = [], unpushed: Int? = nil, uncommittedChanges: Bool = false, title: String = "",
                body: String = "", loading: Bool = true, error: String? = nil, offerMove: Bool = true) {
        self.issue = issue; self.repo = repo; self.existingPR = existingPR; self.branch = branch; self.base = base
        self.commits = commits; self.unpushed = unpushed; self.uncommittedChanges = uncommittedChanges
        self.title = title; self.body = body; self.loading = loading; self.error = error; self.offerMove = offerMove
    }

    public var canCreatePR: Bool { existingPR == nil && !loading && error == nil && branch != nil && base != nil && !commits.isEmpty }
}

/// What you confirmed in the Finish sheet.
public struct FinishRequest: Sendable, Equatable {
    public let issue: JiraIssue
    public let repo: String
    /// Nil: no PR to create (one is open already).
    public let pr: (branch: String, base: String, title: String, body: String, draft: Bool, push: Bool)?
    public let moveToReview: Bool

    public init(issue: JiraIssue, repo: String, branch: String?, base: String?, title: String, body: String,
                draft: Bool, push: Bool, moveToReview: Bool) {
        self.issue = issue; self.repo = repo
        if let branch, let base { pr = (branch, base, title, body, draft, push) } else { pr = nil }
        self.moveToReview = moveToReview
    }

    public static func == (a: FinishRequest, b: FinishRequest) -> Bool {
        a.issue == b.issue && a.repo == b.repo && a.moveToReview == b.moveToReview && a.pr?.branch == b.pr?.branch
            && a.pr?.title == b.pr?.title && a.pr?.body == b.pr?.body && a.pr?.draft == b.pr?.draft && a.pr?.push == b.pr?.push
    }
}

public enum FinishPR {
    /// "fix: retry uploads (QL-12)" — Bugs are fixes, everything else a feature.
    public static func title(for issue: JiraIssue) -> String {
        let type = (issue.type ?? "").lowercased().contains("bug") ? "fix" : "feat"
        let summary = issue.summary.trimmingCharacters(in: .whitespacesAndNewlines).lowercasedFirst
        return "\(type): \(summary) (\(issue.key))"
    }

    /// Summary (from the approved plan when there is one), the commits, and the ticket.
    public static func body(issue: JiraIssue, commits: [String], plan: String?) -> String {
        var parts: [String] = ["## Summary", summary(fromPlan: plan) ?? issue.summary]
        if !commits.isEmpty {
            parts += ["", "## Changes"] + commits.prefix(20).map { "- \($0)" }
            if commits.count > 20 { parts.append("- …and \(commits.count - 20) more") }
        }
        parts += ["", "## Jira", "[\(issue.key)](\(issue.url.absoluteString)) — \(issue.summary)"]
        return parts.joined(separator: "\n")
    }

    /// The plan's opening paragraph (its Context/Summary section when it has one), without headings.
    public static func summary(fromPlan plan: String?) -> String? {
        guard let plan, !plan.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let lines = plan.components(separatedBy: "\n")
        var start = 0
        if let i = lines.firstIndex(where: { l in
            let t = l.trimmingCharacters(in: .whitespaces).lowercased()
            return t.hasPrefix("#") && (t.contains("context") || t.contains("summary") || t.contains("goal"))
        }) { start = i + 1 }
        var paragraph: [String] = []
        for line in lines[start...] {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("#") { if paragraph.isEmpty { continue } else { break } }
            if t.isEmpty { if paragraph.isEmpty { continue } else { break } }
            paragraph.append(t)
        }
        let text = paragraph.joined(separator: " ")
        return text.isEmpty ? nil : PromptBudget.clip(text, maxChars: 700)
    }

    /// The local branch for a ticket: the current one when it's the ticket's, else the first with its key.
    public static func branch(for key: String, current: String?, local: [String]) -> String? {
        let k = key.lowercased()
        if let current, current.lowercased().contains(k) { return current }
        return local.first { $0.lowercased().contains(k) }
    }
}
