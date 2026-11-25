import Foundation

/// The facts in a reviewer nudge, filled in by Baton (never by the model).
public struct NudgeFacts: Sendable, Equatable {
    public let prId: String
    public let shortName: String
    public let title: String
    public let url: URL
    public let repo: String
    public let number: Int
    public let additions: Int
    public let deletions: Int
    /// "checks green", "checks running", "checks failing", or nil when the repo has none.
    public let checks: String?
    /// "QL-2049 Home empty state".
    public let ticket: String?
    /// "2 days", "30 hours".
    public let waited: String
    /// Requested reviewers (users and teams).
    public let reviewers: [String]

    public static func build(pr: PullRequest, issue: JiraIssue?, now: Date) -> NudgeFacts {
        let checks: String? = switch pr.checks {
            case .passing: "checks green"
            case .pending: "checks running"
            case .failing: "checks failing"
            case .none: nil
        }
        return NudgeFacts(prId: pr.id, shortName: pr.shortName, title: Standup.clip(pr.title), url: pr.url, repo: pr.repo,
                          number: pr.number, additions: pr.additions, deletions: pr.deletions, checks: checks,
                          ticket: issue.map { "\($0.key) \(Standup.clip($0.summary))" },
                          waited: Standup.longAge(from: pr.createdAt, to: now), reviewers: pr.requestedReviewers)
    }

    /// GitHub logins worth an @-mention (team display names can't be mentioned by name).
    public var mentions: [String] {
        reviewers.filter { $0.range(of: #"^[A-Za-z0-9](?:[A-Za-z0-9-]{0,38})$"#, options: .regularExpression) != nil }.map { "@\($0)" }
    }

    /// "platform#675 · +42 −7 · checks green · QL-2049 · waiting 2 days" — chips in the panel.
    public var chips: [String] {
        [shortName, "+\(additions) −\(deletions)"] + [checks, ticket?.split(separator: " ").first.map(String.init)].compactMap { $0 }
            + ["waiting \(waited)"]
    }

    var lines: [String] {
        var l = ["PR: \(shortName) “\(title)”", "Size: +\(additions) −\(deletions) lines", "Waiting for review: \(waited)"]
        if let checks { l.append("CI: \(checks)") }
        if let ticket { l.append("Ticket: \(ticket)") }
        l.append("Reviewers to mention: \(mentions.isEmpty ? "(none by name)" : mentions.joined(separator: " "))")
        return l
    }

    /// The message without AI (also the fallback when the model's draft doesn't pass `Nudge.finalize`).
    public var fallback: String {
        var details = ["+\(additions) −\(deletions)"]
        if let checks { details.append(checks) }
        if let ticket { details.append(String(ticket.split(separator: " ").first ?? "")) }
        let hello = mentions.isEmpty ? "Hi" : "Hi \(mentions.joined(separator: " "))"
        return "\(hello) — friendly nudge on \(shortName) (\(details.joined(separator: ", "))). It's been waiting \(waited); could you take a look when you have a moment? Thanks!"
    }
}

/// "Nudge…" on your PRs that have waited over a day for review.
public enum Nudge {
    /// Only PRs waiting longer than this can be nudged.
    public static let after: TimeInterval = 24 * 3_600
    public static let maxLength = 500

    /// A "Waiting on others" row with a PR that has waited long enough and still has reviewers to ask.
    public static func isEligible(_ item: PlanItem, now: Date) -> Bool {
        guard item.kind == .waiting, let pr = item.pr, pr.review != .approved else { return false }
        return now.timeIntervalSince(item.since) > after
    }

    public static func prompt(_ facts: NudgeFacts, regenerate: Bool = false) -> AIPrompt {
        let instructions = """
        You write short, polite GitHub pull-request comments that nudge reviewers. Warm, never pushy or guilt-tripping. \
        At most 2 sentences. Use ONLY the facts given; never invent dates, deadlines or reasons. No emoji. Output only the comment.
        """
        var p = "FACTS:\n" + facts.lines.map { "- \($0)" }.joined(separator: "\n")
        p += "\n\nExample of the tone (different facts): “@sam when you get a moment, could you take a look at web#12? "
            + "It's a small one (+30 −4), checks are green and it closes ACME-7. Thanks!”"
        p += "\n\nWrite the comment. "
        p += facts.mentions.isEmpty ? "Don't mention anyone by name." : "Start with exactly: \(facts.mentions.joined(separator: " "))"
        if regenerate { p += " Use different wording from before." }
        return AIPrompt(instructions: instructions, prompt: p, temperature: regenerate ? 0.9 : 0.5)
    }

    /// Accepts the model's draft only if it's sensible: not empty, not too long, keeps the @-mentions (prefixed if
    /// the model dropped them), and doesn't mention anyone who isn't a requested reviewer. Otherwise the fallback.
    public static func finalize(_ draft: String, facts: NudgeFacts) -> (text: String, usedFallback: Bool) {
        var text = ReplyAssist.clean(draft)
        guard !text.isEmpty, text.count <= maxLength else { return (facts.fallback, true) }
        let allowed = Set(facts.mentions.map { $0.lowercased() })
        let found = text.matches(of: #/@[A-Za-z0-9][A-Za-z0-9-]*/#).map { String(text[$0.range]).lowercased() }
        if found.contains(where: { !allowed.contains($0) }) { return (facts.fallback, true) }
        let missing = facts.mentions.filter { !found.contains($0.lowercased()) }
        if !missing.isEmpty { text = missing.joined(separator: " ") + " " + text }
        return (text, false)
    }
}

/// At most one nudge per PR per day, remembered locally (`~/Library/Application Support/Baton/nudges.json`).
public struct NudgeStore: Sendable {
    public let file: URL
    public init(file: URL) { self.file = file }

    public static var defaultFile: URL {
        TaskNotesStore.defaultDirectory.deletingLastPathComponent().appendingPathComponent("nudges.json")
    }

    /// PR id → when you last nudged it.
    public func load() -> [String: Date] {
        guard let data = try? Data(contentsOf: file),
              let log = try? TaskNotesStore.decoder.decode([String: Date].self, from: data) else { return [:] }
        return log
    }

    public func canNudge(_ prId: String, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard let last = load()[prId] else { return true }
        return !calendar.isDate(last, inSameDayAs: now) && last < now
    }

    /// PR ids already nudged today.
    public func nudgedToday(now: Date = Date(), calendar: Calendar = .current) -> Set<String> {
        Set(load().filter { calendar.isDate($0.value, inSameDayAs: now) }.keys)
    }

    /// Records a nudge; entries older than a week are dropped.
    public func record(_ prId: String, at date: Date = Date()) throws {
        var log = load().filter { date.timeIntervalSince($0.value) < 7 * 86_400 }
        log[prId] = date
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try TaskNotesStore.encoder.encode(log).write(to: file, options: .atomic)
    }
}

/// "Polish" on the standup: the on-device model rewrites it, and Baton checks nothing got lost or made up.
public enum StandupPolish {
    public static let maxSource = 2_400

    /// PR short names ("platform#674") and ticket keys ("QL-2043") in the text, in order.
    public static func refs(in text: String) -> [String] {
        var out: [String] = []
        let ns = text as NSString
        for m in prPattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let r = ns.substring(with: m.range)
            if !out.contains(r) { out.append(r) }
        }
        for key in JiraKeys.find(in: [text]) where !out.contains(key) { out.append(key) }
        return out
    }
    static let prPattern = try! NSRegularExpression(pattern: #"(?<![\w/])[A-Za-z][\w.-]*#\d+\b"#)

    public enum Outcome: Sendable, Equatable {
        case polished(String)
        /// Kept the original; `missing` refs were dropped (or `invented` ones appeared).
        case keptOriginal(missing: [String], invented: [String])
    }

    public static func validate(source: String, polished raw: String) -> Outcome {
        let polished = strip(ReplyAssist.clean(raw))
        let want = refs(in: source)
        let got = refs(in: polished)
        let missing = want.filter { !got.contains($0) }
        let invented = got.filter { !want.contains($0) }
        if polished.isEmpty || !missing.isEmpty || !invented.isEmpty {
            return .keptOriginal(missing: polished.isEmpty ? want : missing, invented: invented)
        }
        return .polished(polished)
    }

    /// Drops a reference checklist the model may echo back ("References: …").
    public static func strip(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("references") }
            .joined(separator: "\n")
            .replacingOccurrences(of: #"\s*References that must[^\n]*$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func canPolish(_ source: String) -> Bool {
        let t = source.trimmingCharacters(in: .whitespacesAndNewlines)
        return !t.isEmpty && t != Standup.nothing && t.count <= maxSource
    }

    public static func prompt(_ source: String) -> AIPrompt {
        let instructions = """
        You turn a developer's standup notes into one warm, natural paragraph in first person, the way they'd say it \
        out loud to their team: vary the wording, join related points, drop stiff phrases like "a fix to". \
        Keep EVERY fact, and copy every reference exactly as written (like platform#674 or QL-2043), in parentheses after \
        the thing it refers to. Never add facts, dates, reasons or plans. No greeting, no sign-off, no emoji, no lists. \
        Output only the paragraph.
        """
        let refs = refs(in: source)
        var p = "NOTES:\n\(source)\n\n"
        p += "Rewrite the notes as one paragraph\(refs.isEmpty ? "" : " that still contains \(refs.joined(separator: ", "))")."
        return AIPrompt(instructions: instructions, prompt: p, temperature: 0.4)
    }
}
