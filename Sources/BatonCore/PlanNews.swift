import Foundation

/// Something that just showed up on your plan: a PR became ready or broke, a review was requested, a ticket was
/// assigned, a Slack message is waiting. Shown briefly under the menu-bar icon.
public struct PlanNews: Identifiable, Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case readyToMerge, needsFix, review, reReview, assigned, slack, promiseDue
    }
    public let kind: Kind
    /// The plan item's id, so the same thing is announced once.
    public let id: String
    /// "Ready to merge", "Checks failing", "Review requested by ana", "Assigned to you", "Priya · DM".
    public let headline: String
    /// The PR title, ticket summary or message snippet.
    public let detail: String

    public init(kind: Kind, id: String, headline: String, detail: String) {
        self.kind = kind; self.id = id; self.headline = headline; self.detail = detail
    }

    public var symbol: String {
        switch kind {
        case .readyToMerge: "checkmark.seal.fill"
        case .needsFix: "exclamationmark.octagon.fill"
        case .review: "eye"
        case .reReview: "arrow.triangle.2.circlepath"
        case .assigned: "ticket"
        case .slack: "bubble.left"
        case .promiseDue: "checklist.unchecked"
        }
    }
}

/// Which plan items are new since you last looked. The caller keeps `seen` (every item id already shown or
/// announced this session), so a row that flickers out and back on a slow refresh isn't announced twice.
public enum PlanNewsDetector {
    /// Most cards shown at once; the rest are summed up as "and N more".
    public static let maxShown = 3

    /// News in `plan` that isn't in `seen`, most urgent first, and the updated `seen`.
    public static func news(in plan: Plan, seen: Set<String>) -> (news: [PlanNews], seen: Set<String>) {
        var seen = seen
        var out: [PlanNews] = []
        for item in plan.now + plan.later + plan.waiting {
            guard seen.insert(item.id).inserted, let news = news(for: item) else { continue }
            out.append(news)
        }
        return (out.sorted { rank($0.kind) < rank($1.kind) }, seen)
    }

    /// Every item id on the plan (for seeding `seen` on the first load, which is never announced).
    public static func ids(in plan: Plan) -> Set<String> {
        Set((plan.now + plan.later + plan.waiting + plan.move).map(\.id))
    }

    static func news(for item: PlanItem) -> PlanNews? {
        let title = item.pr?.title ?? item.issue.map { "\($0.key) \($0.summary)" } ?? ""
        switch item.kind {
        case .merge:
            return PlanNews(kind: .readyToMerge, id: item.id, headline: "Ready to merge", detail: title)
        case .fix(let reason):
            return PlanNews(kind: .needsFix, id: item.id, headline: reason, detail: title)
        case .review:
            return PlanNews(kind: .review, id: item.id,
                            headline: item.pr.map { "Review requested by \($0.author)" } ?? "Review requested", detail: title)
        case .reReview:
            return PlanNews(kind: .reReview, id: item.id, headline: "New commits to re-review", detail: title)
        case .work:
            return PlanNews(kind: .assigned, id: item.id, headline: "Assigned to you", detail: title)
        case .slack:
            guard let slack = item.slack else { return nil }
            return PlanNews(kind: .slack, id: item.id, headline: "\(slack.fromName) · \(slack.placeLabel)",
                            detail: slack.text.replacingOccurrences(of: "\n", with: " "))
        case .move, .waiting, .promise:   // promises remind by deadline instead (`promiseReminders`)
            return nil
        }
    }

    /// Open promises due within `ahead` (or overdue) that haven't been reminded yet: "Due in 45 min · to Harold".
    public static func promiseReminders(_ promises: [Promise], now: Date, ahead: TimeInterval = 3_600) -> [PlanNews] {
        promises.filter { $0.status == .open && !$0.nudged && $0.due.timeIntervalSince(now) <= ahead }
            .sorted { $0.due < $1.due }
            .map { p in
                let minutes = Int((p.due.timeIntervalSince(now) / 60).rounded())
                let when = minutes <= 0 ? "Overdue" : minutes < 60 ? "Due in \(minutes) min" : "Due in 1 hour"
                return PlanNews(kind: .promiseDue, id: "promise:\(p.id)", headline: "\(when) · " + (p.askedBy.map { "\($0) asked" } ?? "you told \(p.to)"), detail: p.title)
            }
    }

    private static func rank(_ kind: PlanNews.Kind) -> Int {
        switch kind {
        case .needsFix, .promiseDue: 0
        case .readyToMerge: 1
        case .review, .reReview: 2
        case .slack: 3
        case .assigned: 4
        }
    }
}
