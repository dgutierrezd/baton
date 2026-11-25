import Foundation

/// A plain-text standup written from what you actually did (no AI): yesterday, today, blocked.
public struct Standup: Sendable, Equatable {
    public struct Section: Sendable, Equatable {
        public let title: String
        public let lines: [String]
    }

    /// Only non-empty sections.
    public let sections: [Section]

    public static let nothing = "Nothing to report yet."

    public var text: String {
        guard !sections.isEmpty else { return Self.nothing }
        return sections.map { s in ([s.title + ":"] + s.lines.map { "• \($0)" }).joined(separator: "\n") }
            .joined(separator: "\n\n")
    }

    /// Your own PR waiting this long for review counts as blocked.
    public static let waitingTooLong: TimeInterval = 24 * 3_600
    static let titleLimit = 80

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
        func pr(_ pr: PullRequest) -> String {
            let keys = JiraKeys.find(in: pr, projects: projects)
            let title = cleanTitle(pr.title, keys: keys)
            return "\(pr.shortName) — \(title)" + (keys.isEmpty ? "" : " (\(keys.joined(separator: ", ")))")
        }

        var yesterday: [String] = []
        let merged = github.mergedRecently.filter { ($0.mergedAt ?? .distantPast) >= since }
            .sorted { ($0.mergedAt ?? .distantPast) < ($1.mergedAt ?? .distantPast) }
        yesterday += merged.map { "Merged \(pr($0))" }
        let reviewed = github.reviewedRecently.filter { $0.reviewedAt >= since && $0.pr.author != github.viewer }
            .sorted { $0.reviewedAt < $1.reviewedAt }
        yesterday += reviewed.map { "Reviewed \($0.pr.author)'s \(pr($0.pr))" }
        var seen = Set<String>()
        yesterday += moved.filter { seen.insert($0.key).inserted }.map { "Moved \($0.key) → \($0.status) — \(clip($0.summary))" }

        var today: [String] = []
        for item in plan.now {
            guard let p = item.pr else { continue }
            switch item.kind {
            case .merge: today.append("Merge \(pr(p))")
            case .review: today.append("Review \(p.author)'s \(pr(p))")
            case .reReview: today.append("Re-review \(p.author)'s \(pr(p))")
            default: break
            }
        }
        today += plan.later.compactMap(\.issue).filter { $0.category == .inProgress }
            .map { "\($0.key) — \(clip($0.summary))" }

        var blocked: [String] = []
        for item in plan.now {
            if case .fix("Checks failing") = item.kind, let p = item.pr { blocked.append("\(pr(p)) · checks failing") }
        }
        for item in plan.waiting where now.timeIntervalSince(item.since) > waitingTooLong {
            guard let p = item.pr else { continue }
            blocked.append("\(pr(p)) · waiting on review \(age(from: item.since, to: now))")
        }

        let sections = [
            Section(title: sinceLabel(since, now: now, calendar: calendar), lines: yesterday),
            Section(title: "Today", lines: today),
            Section(title: "Blocked / waiting", lines: blocked),
        ].filter { !$0.lines.isEmpty }
        return Standup(sections: sections)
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
    /// Nil while Baton gathers what you did.
    public var text: String?
    /// "Since Friday" / "Since yesterday".
    public var heading: String
    /// Where "Post to Slack…" posts, when Slack posting is set up.
    public var slackChannel: String?
    public var posting: Bool

    public init(text: String?, heading: String, slackChannel: String? = nil, posting: Bool = false) {
        self.text = text; self.heading = heading; self.slackChannel = slackChannel; self.posting = posting
    }
}
