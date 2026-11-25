import Foundation

/// One message of the thread being answered, already turned into readable text.
public struct ThreadLine: Sendable, Equatable {
    public let author: String
    public let text: String
    public let isMe: Bool
    public init(author: String, text: String, isMe: Bool) { self.author = author; self.text = text; self.isMe = isMe }
}

/// Something Baton knows for certain that the reply may use ("QL-2049 is In Review").
public struct ReplyFact: Sendable, Equatable {
    /// "QL-2049", "platform#674".
    public let ref: String
    /// One line for the prompt.
    public let line: String
    public let url: URL?
    public init(ref: String, line: String, url: URL? = nil) { self.ref = ref; self.line = line; self.url = url }
}

/// The on-device rewrites offered under a draft.
public enum ReplyRevision: String, Sendable, CaseIterable {
    case shorter, clearer, kinder, regenerate
    public var title: String {
        switch self {
        case .shorter: "Shorter"
        case .clearer: "Clearer"
        case .kinder: "Kinder"
        case .regenerate: "Regenerate"
        }
    }
    var instruction: String {
        switch self {
        case .shorter: "Make it shorter: one or two short sentences."
        case .clearer: "Make it clearer and more direct, in plain words."
        case .kinder: "Make it warmer and kinder, still brief and professional."
        case .regenerate: "Write a different version."
        }
    }
}

/// "Reply…" on an unanswered Slack message: what the model reads, and how its answer is checked.
public enum ReplyAssist {
    /// Characters of thread text sent to the model (newest messages win).
    public static let threadBudget = 2_800
    public static let perMessage = 500
    public static let factsBudget = 1_000

    static let instructions = """
    You draft Slack replies for the user. Write as the user, in first person, like a friendly, busy teammate: \
    casual, concise (1 to 3 short sentences), no greeting line, no sign-off, no hashtags.
    Rules:
    - Use ONLY what is in THREAD and FACTS. Never invent dates, times, deadlines, numbers, names, links, statuses or promises.
    - Only if the reply promises to do something by a time or date that FACTS don't give, write the placeholder [time] there. Otherwise never write [time].
    - If you don't know the answer, say you'll check, without saying when.
    - Output only the reply text, nothing else.
    """

    /// Thread lines → "Priya: …" (newest kept within budget), plus how many older messages were left out.
    public static func threadText(_ lines: [ThreadLine]) -> (text: String, dropped: Int) {
        let rendered = lines.map { "\($0.isMe ? "Me" : $0.author): \($0.text)" }
        let (kept, dropped) = PromptBudget.newest(rendered, maxChars: threadBudget, perLine: perMessage)
        let note = dropped > 0 ? ["(\(dropped) earlier message\(dropped == 1 ? "" : "s") omitted)"] : []
        return ((note + kept).joined(separator: "\n"), dropped)
    }

    public static func factsText(_ facts: [ReplyFact]) -> String {
        let (kept, _) = PromptBudget.newest(facts.map { "- \($0.line)" }.reversed(), maxChars: factsBudget, perLine: 260)
        return kept.reversed().joined(separator: "\n")
    }

    /// The first draft (or Regenerate, with more variety).
    public static func prompt(thread: [ThreadLine], replyingTo person: String, facts: [ReplyFact],
                              regenerate: Bool = false) -> AIPrompt {
        let (text, _) = threadText(thread)
        var p = "THREAD (oldest first; \"Me\" is the user):\n\(text)\n\n"
        p += facts.isEmpty ? "FACTS: none beyond the thread.\n\n" : "FACTS (from the user's GitHub and Jira):\n\(factsText(facts))\n\n"
        p += "Write the user's reply to \(person)'s latest message."
        if regenerate { p += " Use different wording from before." }
        return AIPrompt(instructions: instructions, prompt: p, temperature: regenerate ? 0.9 : 0.5)
    }

    /// Shorter / Clearer / Kinder rewrite of the current draft (Regenerate uses `prompt(…regenerate: true)`).
    public static func revisionPrompt(_ revision: ReplyRevision, draft: String, facts: [ReplyFact]) -> AIPrompt {
        let p = "REPLY:\n\(PromptBudget.clip(draft, maxChars: 1_200))\n\n\(revision.instruction) Keep its meaning, its ticket and PR "
            + "references and any [placeholders] exactly. Don't add details that aren't already in it. Output only the rewritten reply."
        return AIPrompt(instructions: revisionInstructions, prompt: p, temperature: 0.4)
    }

    static let revisionInstructions = """
    You edit a Slack reply the user is about to send. Keep it in first person and in their casual voice. \
    Never add facts, dates, times, names or promises. Output only the edited reply.
    """

    /// Strips what small models like to add: wrapping quotes, a "Reply:" label, surrounding whitespace.
    public static func clean(_ output: String) -> String {
        var s = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if let r = s.range(of: #"^(reply|draft|here'?s (a|the|my) (reply|draft))\s*:\s*"#, options: [.regularExpression, .caseInsensitive]) {
            s.removeSubrange(r)
        }
        for (open, close) in [("\"", "\""), ("“", "”"), ("'", "'")] where s.count > 2 && s.hasPrefix(open) && s.hasSuffix(close) {
            let inner = s.dropFirst().dropLast()
            if !inner.contains(open) && !inner.contains(close) { s = String(inner) }
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// "[time]", "[date]"… still in the text: Send stays disabled until they're filled in.
    public static func placeholders(in text: String) -> [String] {
        let ns = text as NSString
        return placeholderPattern.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) }
    }
    static let placeholderPattern = try! NSRegularExpression(pattern: #"\[(?:time|date|day|when|eta|link|name|[a-z ]{2,20})\]"#,
                                                             options: [.caseInsensitive])

    /// "thread · QL-2049 · platform#674" — what the draft was based on.
    public static func basedOn(threadCount: Int, facts: [ReplyFact]) -> [String] {
        (threadCount > 0 ? ["thread"] : []) + facts.map(\.ref)
    }

    // MARK: Facts

    /// PR references in text: "platform#674", "github.com/o/platform/pull/674".
    public static func prRefs(in text: String) -> [(repo: String, number: Int)] {
        var out: [(String, Int)] = []
        let ns = text as NSString
        for pattern in [urlPRPattern, shortPRPattern] {
            for m in pattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                let repo = ns.substring(with: m.range(at: 1)).lowercased()
                guard let n = Int(ns.substring(with: m.range(at: 2))), !out.contains(where: { $0.0 == repo && $0.1 == n }) else { continue }
                out.append((repo, n))
            }
        }
        return out
    }
    static let urlPRPattern = try! NSRegularExpression(pattern: #"github\.com/[\w.-]+/([\w.-]+)/pull/(\d+)"#)
    static let shortPRPattern = try! NSRegularExpression(pattern: #"(?<![\w/])([A-Za-z][\w.-]*)#(\d{1,6})\b"#)

    /// Tickets and PRs the thread mentions that Baton already knows about, as fact lines.
    /// `recipient` ("Ana Ruiz"): a requested reviewer whose login starts with their first name reads as "you".
    public static func facts(in texts: [String], github: GitHubSnapshot?, issues: [JiraIssue], projects: Set<String>,
                             recipient: String? = nil, now: Date = Date()) -> [ReplyFact] {
        var facts: [ReplyFact] = []
        let prs = github.map(allPRs) ?? []
        for ref in texts.flatMap(prRefs(in:)) {
            guard let pr = prs.first(where: { $0.number == ref.number && repoName($0.repo) == ref.repo }),
                  !facts.contains(where: { $0.ref == pr.shortName }) else { continue }
            facts.append(ReplyFact(ref: pr.shortName, line: prLine(pr, viewer: github?.viewer, recipient: recipient, now: now), url: pr.url))
        }
        for key in JiraKeys.find(in: texts, projects: projects) {
            guard let issue = issues.first(where: { $0.key == key }), !facts.contains(where: { $0.ref == key }) else { continue }
            facts.append(ReplyFact(ref: key, line: issueLine(issue), url: issue.url))
        }
        return facts
    }

    static func repoName(_ repo: String) -> String { String(repo.split(separator: "/").last ?? "").lowercased() }

    static func allPRs(_ g: GitHubSnapshot) -> [PullRequest] {
        var seen = Set<String>()
        return (g.mine + g.reviewRequested + g.reReview + g.mergedRecently + g.reviewedRecently.map(\.pr)).filter { seen.insert($0.id).inserted }
    }

    /// "platform#674 “fix: continue records request” by dgutierrez: open, approved, checks passing, waiting on review from lee."
    public static func prLine(_ pr: PullRequest, viewer: String?, recipient: String? = nil, now: Date) -> String {
        let first = recipient?.split(separator: " ").first.map { $0.lowercased() }
        func who(_ login: String) -> String {
            guard let first, first.count >= 2, login.lowercased().hasPrefix(first) else { return login }
            return "you (the person the user is replying to)"
        }
        var parts: [String] = []
        if pr.mergedAt != nil { parts.append("merged") } else { parts.append(pr.isDraft ? "draft" : "open") }
        if pr.mergedAt == nil {
            switch pr.review {
            case .approved: parts.append("approved")
            case .changesRequested: parts.append("changes requested")
            case .reviewRequired, .none: parts.append("not reviewed yet")
            }
            switch pr.checks {
            case .passing: parts.append("checks passing")
            case .failing: parts.append("checks failing")
            case .pending: parts.append("checks running")
            case .none: break
            }
            if pr.mergeable == .conflicting { parts.append("has merge conflicts") }
            if !pr.requestedReviewers.isEmpty { parts.append("waiting on review from \(pr.requestedReviewers.map(who).joined(separator: ", "))") }
        }
        let who = pr.author == viewer ? "the user" : pr.author
        return "\(pr.shortName) “\(Standup.clip(pr.title))” by \(who): \(parts.joined(separator: ", "))."
    }

    /// "QL-2049 “Home empty state”: status In Review, due Dec 3."
    public static func issueLine(_ issue: JiraIssue) -> String {
        var s = "\(issue.key) “\(Standup.clip(issue.summary))”: status \(issue.status)"
        if let due = issue.due { s += ", due \(due.formatted(.dateTime.month(.abbreviated).day()))" }
        return s + "."
    }
}

/// "On it — I'll get back to you by …": a reply that needs no AI.
public enum HoldingReply {
    public struct Option: Sendable, Equatable, Identifiable {
        public let id: String
        /// Menu label: "In an hour (4:30 PM)".
        public let label: String
        /// Goes after "by": "4:30 PM", "end of day", "tomorrow morning".
        public let phrase: String
    }

    /// Options that make sense now: within the hour (rounded up to :00/:30), end of day while it's working
    /// hours, and the next workday's morning.
    public static func options(now: Date, calendar: Calendar = .current) -> [Option] {
        var out: [Option] = []
        var time = Date.FormatStyle(date: .omitted, time: .shortened)
        time.timeZone = calendar.timeZone
        var weekday = Date.FormatStyle().weekday(.wide)
        weekday.timeZone = calendar.timeZone
        if let inHour = roundUpToHalfHour(now.addingTimeInterval(3_600), calendar: calendar) {
            out.append(Option(id: "hour", label: "In about an hour (\(inHour.formatted(time)))", phrase: inHour.formatted(time)))
        }
        let hour = calendar.component(.hour, from: now)
        if hour < 16 {
            out.append(Option(id: "eod", label: "End of day", phrase: "end of day"))
        }
        let next = nextWorkday(after: now, calendar: calendar)
        let isTomorrow = calendar.isDate(next, inSameDayAs: calendar.date(byAdding: .day, value: 1, to: now) ?? now)
        let day = isTomorrow ? "tomorrow" : next.formatted(weekday)
        out.append(Option(id: "morning", label: "\(day.capitalizedFirst) morning", phrase: "\(day) morning"))
        return out
    }

    /// With no option chosen the time stays a placeholder (and Send stays off until it's filled in).
    public static func text(_ option: Option?) -> String {
        "On it — I'll get back to you by \(option?.phrase ?? "[time]")."
    }

    static func roundUpToHalfHour(_ date: Date, calendar: Calendar) -> Date? {
        var c = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let minute = c.minute ?? 0
        let add = minute == 0 || minute == 30 ? 0 : (minute < 30 ? 30 - minute : 60 - minute)
        c.second = 0
        return calendar.date(from: c).flatMap { calendar.date(byAdding: .minute, value: add, to: $0) }
    }

    static func nextWorkday(after now: Date, calendar: Calendar) -> Date {
        var day = calendar.startOfDay(for: now)
        repeat { day = calendar.date(byAdding: .day, value: 1, to: day) ?? day } while calendar.isDateInWeekend(day)
        return day
    }
}
