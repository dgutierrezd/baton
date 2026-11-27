import Foundation

/// A standup written from what you actually did (no AI), in natural language:
/// what you did since the last workday, what you're doing today, and what's blocking you.
public struct Standup: Sendable, Equatable {
    public enum Style: String, Sendable, CaseIterable { case paragraph, list }

    /// A PR or ticket described the way a person would say it.
    public struct Change: Sendable, Equatable {
        /// "fix", "feature", "chore"… from a conventional-commit prefix; nil for tickets and plain titles.
        public let noun: String?
        public let title: String
        /// "platform#674, QL-2043"
        public let refs: String
        /// Ticket summaries are shown as-is; un-prefixed PR titles are quoted.
        public let isTicket: Bool

        init(noun: String?, title: String, refs: String, isTicket: Bool = false) {
            self.noun = noun; self.title = title; self.refs = refs; self.isTicket = isTicket
        }

        private func withRefs(_ s: String) -> String { refs.isEmpty ? s : "\(s) (\(refs))" }

        /// "a fix to continue records request (platform#674, QL-2043)"; `owner: "my"` → "my fix to …".
        public func phrase(owner: String = "a") -> String {
            if isTicket { return withRefs(title) }
            if let noun { return withRefs("\(owner) \(noun) to \(title.lowercasedFirst)") }
            return withRefs(owner == "a" ? "“\(title)”" : "\(owner) PR “\(title)”")
        }

        /// "ana's PR to add Share to the card header (platform#671)".
        public func theirs(_ who: String) -> String {
            noun == nil ? withRefs("\(who)'s PR “\(title)”") : withRefs("\(who)'s PR to \(title.lowercasedFirst)")
        }

        public var phrase: String { phrase() }
    }

    public struct Facts: Sendable, Equatable {
        public var sinceLabel = "Yesterday"
        public var merged: [Change] = []
        public var reviewed: [(who: String, change: Change)] = []
        public var moved: [(change: Change, to: String)] = []
        public var working: [Change] = []
        public var toMerge: [Change] = []
        public var toReview: [(who: String, change: Change, again: Bool)] = []
        public var blockers: [(change: Change, reason: String)] = []

        public static func == (a: Facts, b: Facts) -> Bool {
            a.sinceLabel == b.sinceLabel && a.merged == b.merged && a.working == b.working && a.toMerge == b.toMerge
                && a.reviewed.map(\.change) == b.reviewed.map(\.change) && a.moved.map(\.change) == b.moved.map(\.change)
                && a.toReview.map(\.change) == b.toReview.map(\.change) && a.blockers.map(\.change) == b.blockers.map(\.change)
        }

        /// What you got done, one line each, for the morning brief: "Merged my fix to …", "Reviewed ana's PR …",
        /// "Moved QL-2043 … to Done".
        public var recap: [String] {
            merged.map { "Merged \($0.phrase(owner: "my"))" }
                + reviewed.map { "Reviewed \($0.change.theirs($0.who))" }
                + moved.map { "Moved \($0.change.phrase) to \($0.to)" }
        }

        var isEmpty: Bool {
            merged.isEmpty && reviewed.isEmpty && moved.isEmpty && working.isEmpty && toMerge.isEmpty && toReview.isEmpty
                && blockers.isEmpty
        }
    }

    public let facts: Facts

    public static let nothing = "Nothing to report yet."

    /// Paragraph style (the default).
    public var text: String { text(.paragraph) }

    public func text(_ style: Style) -> String {
        guard !facts.isEmpty else { return Self.nothing }
        return style == .paragraph ? paragraph : list
    }

    // MARK: Rendering

    var paragraph: String {
        let f = facts
        var parts: [String] = []

        var did: [String] = []
        if !f.merged.isEmpty { did.append("merged " + Self.join(f.merged.map(\.phrase))) }
        if !f.reviewed.isEmpty { did.append("reviewed " + Self.join(f.reviewed.map { $0.change.theirs($0.who) })) }
        if !f.moved.isEmpty { did.append("moved " + Self.join(f.moved.map { "\($0.change.phrase) to \($0.to)" })) }
        if !did.isEmpty {
            let lead = f.sinceLabel == "Yesterday" ? "Yesterday" : "On \(f.sinceLabel)"
            parts.append("\(lead) I \(Self.join(did, final: did.count > 2 ? ", and " : " and ")).")
        }

        var today: [String] = []
        if !f.working.isEmpty { today.append("Today I'm working on \(Self.join(f.working.map(\.phrase))).") }
        var also: [String] = []
        if !f.toMerge.isEmpty { also.append("merge " + Self.join(f.toMerge.map(\.phrase))) }
        if !f.toReview.isEmpty {
            also.append("review " + Self.join(f.toReview.map { $0.change.theirs($0.who) + ($0.again ? " again" : "") }))
        }
        if !also.isEmpty {
            today.append((f.working.isEmpty ? "Today I'll " : "I'll also ") + Self.join(also) + ".")
        }
        if !today.isEmpty { parts.append(today.joined(separator: " ")) }

        if f.blockers.isEmpty {
            parts.append("No blockers right now.")
        } else {
            parts.append("Blockers: " + Self.join(f.blockers.map { "\($0.change.phrase(owner: "my")) \($0.reason)" },
                                                  final: f.blockers.count > 2 ? ", and " : " and ") + ".")
        }
        return parts.joined(separator: "\n\n")
    }

    var list: String {
        let f = facts
        var sections: [String] = []
        var did = f.merged.map { "Merged \($0.phrase)" }
        did += f.reviewed.map { "Reviewed \($0.change.theirs($0.who))" }
        did += f.moved.map { "Moved \($0.change.phrase) to \($0.to)" }
        if !did.isEmpty { sections.append(Self.section(f.sinceLabel, did)) }

        var today = f.working.map { "Working on \($0.phrase)" }
        today += f.toMerge.map { "Merging \($0.phrase)" }
        today += f.toReview.map { "\($0.again ? "Re-reviewing" : "Reviewing") \($0.change.theirs($0.who))" }
        if !today.isEmpty { sections.append(Self.section("Today", today)) }

        let blockers = f.blockers.map { "\($0.change.phrase(owner: "my")) \($0.reason)".capitalizedFirst }
        sections.append(Self.section("Blockers", blockers.isEmpty ? ["None right now"] : blockers))
        return sections.joined(separator: "\n\n")
    }

    static func section(_ title: String, _ lines: [String]) -> String {
        ([title] + lines.map { "• \($0)" }).joined(separator: "\n")
    }

    /// "a", "a and b", "a, b and c"; long lists end with "and N more".
    static func join(_ items: [String], final: String = " and ", limit: Int = 4) -> String {
        var items = items
        if items.count > limit {
            let extra = items.count - (limit - 1)
            items = Array(items.prefix(limit - 1)) + ["\(extra) more"]
        }
        switch items.count {
        case 0: return ""
        case 1: return items[0]
        default: return items.dropLast().joined(separator: ", ") + final + items.last!
        }
    }

    /// Your own PR waiting this long for review counts as blocked.
    public static let waitingTooLong: TimeInterval = 24 * 3_600
    static let titleLimit = 90

    // MARK: Workdays

    /// Midnight of the previous workday (Mon → Friday, weekends → Friday).
    public static func previousWorkdayStart(before now: Date, calendar: Calendar = .current) -> Date {
        var day = calendar.startOfDay(for: now)
        repeat {
            day = calendar.date(byAdding: .day, value: -1, to: day) ?? day
        } while calendar.isDateInWeekend(day)
        return day
    }

    /// "Yesterday", or the weekday name when the previous workday wasn't yesterday ("Friday" on Monday).
    public static func sinceLabel(_ since: Date, now: Date, calendar: Calendar = .current) -> String {
        let yesterday = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: now)) ?? now
        if calendar.isDate(since, inSameDayAs: yesterday) { return "Yesterday" }
        let symbols = calendar.weekdaySymbols
        return symbols[(calendar.component(.weekday, from: since) - 1 + symbols.count) % symbols.count]
    }

    /// Issues whose status you changed since `since` (Jira's history search).
    public static func movedJQL(since: Date, calendar: Calendar = .current) -> String {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return "status CHANGED BY currentUser() AFTER \"\(f.string(from: since))\" ORDER BY updated DESC"
    }

    // MARK: Build

    /// - Parameters:
    ///   - moved: issues whose status you changed since the previous workday (from `movedJQL`), if available.
    public static func build(github: GitHubSnapshot, plan: Plan, moved: [JiraIssue] = [], projects: Set<String> = [],
                             now: Date, calendar: Calendar = .current) -> Standup {
        let since = previousWorkdayStart(before: now, calendar: calendar)
        var f = Facts()
        f.sinceLabel = sinceLabel(since, now: now, calendar: calendar)

        f.merged = github.mergedRecently.filter { ($0.mergedAt ?? .distantPast) >= since }
            .sorted { ($0.mergedAt ?? .distantPast) < ($1.mergedAt ?? .distantPast) }
            .map { change($0, projects: projects) }
        f.reviewed = github.reviewedRecently.filter { $0.reviewedAt >= since && $0.pr.author != github.viewer }
            .sorted { $0.reviewedAt < $1.reviewedAt }
            .map { (who: $0.pr.author, change: change($0.pr, projects: projects)) }
        var seen = Set<String>()
        f.moved = moved.filter { seen.insert($0.key).inserted }
            .map { (change: Change(noun: nil, title: clip($0.summary), refs: $0.key, isTicket: true), to: $0.status) }

        f.working = plan.later.compactMap(\.issue).filter { $0.category == .inProgress }
            .map { Change(noun: nil, title: clip($0.summary), refs: $0.key, isTicket: true) }
        for item in plan.now {
            guard let p = item.pr else { continue }
            switch item.kind {
            case .merge: f.toMerge.append(change(p, projects: projects))
            case .review: f.toReview.append((who: p.author, change: change(p, projects: projects), again: false))
            case .reReview: f.toReview.append((who: p.author, change: change(p, projects: projects), again: true))
            case .fix(let reason):
                let why = switch reason {
                    case "Checks failing": "has failing checks"
                    case "Merge conflicts": "has merge conflicts"
                    case "Changes requested": "needs the requested changes"
                    default: "needs attention (\(reason.lowercased()))"
                }
                f.blockers.append((change: change(p, projects: projects), reason: why))
            default: break
            }
        }
        for item in plan.waiting where now.timeIntervalSince(item.since) > waitingTooLong {
            guard let p = item.pr else { continue }
            f.blockers.append((change: change(p, projects: projects),
                               reason: "has been waiting \(longAge(from: item.since, to: now)) for a review"))
        }
        return Standup(facts: f)
    }

    /// "fix: continue records request (QL-2043)" → "a fix to continue records request" (platform#674, QL-2043).
    static func change(_ pr: PullRequest, projects: Set<String>) -> Change {
        let keys = JiraKeys.find(in: pr, projects: projects)
        let title = cleanTitle(pr.title, keys: keys)
        let noun: String? = switch conventionalType(pr.title) {
            case "fix": "fix"
            case "feat": "feature"
            case "chore", "build", "ci": "chore"
            case "refactor": "refactor"
            case "perf": "performance fix"
            case "docs": "docs update"
            case "test": "test update"
            default: nil
        }
        return Change(noun: noun, title: title, refs: ([pr.shortName] + keys).joined(separator: ", "))
    }

    static func conventionalType(_ title: String) -> String? {
        guard let r = title.range(of: #"^[a-zA-Z]+(?=(\([^)]*\))?!?:)"#, options: .regularExpression) else { return nil }
        return title[r].lowercased()
    }

    /// "6 hours", "2 days".
    static func longAge(from: Date, to: Date) -> String {
        let h = max(1, Int(to.timeIntervalSince(from) / 3_600))
        if h < 48 { return "\(h) hour\(h == 1 ? "" : "s")" }
        return "\(h / 24) days"
    }

    /// "fix(api): continue records request (QL-2043)" → "continue records request".
    static func cleanTitle(_ title: String, keys: [String]) -> String {
        var t = title
        if let r = t.range(of: #"^[a-zA-Z]+(\([^)]*\))?!?:\s*"#, options: .regularExpression) { t.removeSubrange(r) }
        for key in keys {
            let k = NSRegularExpression.escapedPattern(for: key)
            t = t.replacingOccurrences(of: #"[\[(]?\b\#(k)\b[\])]?:?"#, with: "", options: [.regularExpression, .caseInsensitive])
        }
        t = t.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: " -–—:|"))
        return clip(t.isEmpty ? title : t)
    }

    static func clip(_ s: String) -> String {
        s.count > titleLimit ? String(s.prefix(titleLimit - 1)).trimmingCharacters(in: .whitespaces) + "…" : s
    }

    /// "5h", "2d".
    static func age(from: Date, to: Date) -> String {
        let h = max(0, Int(to.timeIntervalSince(from) / 3_600))
        return h < 48 ? "\(h)h" : "\(h / 24)d"
    }
}

/// What the Standup sheet shows.
public struct StandupDraft: Sendable, Equatable {
    /// Paragraph version. Nil while Baton gathers what you did.
    public var text: String?
    /// Bullet-list version of the same standup.
    public var listText: String?
    /// "Since Friday" / "Since yesterday".
    public var heading: String
    /// Where "Post to Slack…" posts, when Slack posting is set up.
    public var slackChannel: String?
    public var posting: Bool
    /// On-device "Polish": the rewrite so far (streams in), whether it's still running, and a note when Baton
    /// kept your text instead (the rewrite lost or invented a reference).
    public var polished: String?
    public var polishing: Bool
    public var polishNote: String?

    public init(text: String?, listText: String? = nil, heading: String, slackChannel: String? = nil, posting: Bool = false,
                polished: String? = nil, polishing: Bool = false, polishNote: String? = nil) {
        self.text = text; self.listText = listText; self.heading = heading; self.slackChannel = slackChannel; self.posting = posting
        self.polished = polished; self.polishing = polishing; self.polishNote = polishNote
    }

    public func text(_ style: Standup.Style) -> String? { style == .list ? (listText ?? text) : text }
}

extension String {
    /// "Add Share" → "add Share", but keeps acronyms like "CSV export" or "iOS".
    public var lowercasedFirst: String {
        guard let first = first else { return self }
        let word = prefix { !$0.isWhitespace }
        if word.count > 1, word.dropFirst().contains(where: \.isUppercase) { return self }
        return first.lowercased() + dropFirst()
    }

    var capitalizedFirst: String {
        guard let first = first else { return self }
        return first.uppercased() + dropFirst()
    }
}
