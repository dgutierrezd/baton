import BatonCore
import SwiftUI

/// How a plan item looks and what clicking it does — shared by rows, the Up next card and keyboard actions.
extension PlanItem {
    var showsIssueFirst: Bool {
        switch kind { case .work, .move: true; default: false }
    }

    var displayTitle: String {
        if showsIssueFirst, let issue { return issue.summary }
        return pr?.title ?? title
    }

    var primaryURL: URL {
        if showsIssueFirst, let issue { return issue.url }
        return pr?.url ?? issue?.url ?? URL(string: "about:blank")!
    }

    var openTargetName: String {
        if showsIssueFirst, let issue { return "\(issue.key) in Jira" }
        if let pr { return "\(pr.shortName) on GitHub" }
        return issue.map { "\($0.key) in Jira" } ?? "item"
    }

    /// Where the primary action (⌘⏎) goes when it isn't a merge: the diff for reviews, otherwise the item.
    var primaryActionURL: URL {
        switch kind {
        case .review, .reReview: pr.map { $0.url.appendingPathComponent("files") } ?? primaryURL
        default: primaryURL
        }
    }

    var symbol: String {
        switch kind {
        case .merge: "checkmark.seal.fill"
        case .fix: "exclamationmark.octagon.fill"
        case .review: "eye.fill"
        case .reReview: "arrow.triangle.2.circlepath"
        case .work: issue?.category == .todo ? "circle" : "circle.lefthalf.filled"
        case .move: "arrow.right.circle.fill"
        case .waiting: pr?.review == .approved ? "checkmark.circle" : "clock"
        }
    }

    var tint: Color {
        switch kind {
        case .merge: .green
        case .fix: .red
        case .review, .reReview: .orange
        case .move: .blue
        case .work: issue?.category == .todo ? .secondary : .indigo
        case .waiting: .secondary
        }
    }

    /// The imperative line for the Up next card: "Merge web#1412", "Review ana's PR".
    var headline: String {
        let name = pr?.shortName ?? issue?.key ?? ""
        switch kind {
        case .merge: return "Merge \(name)"
        case .fix(let reason): return "\(reason) on \(name)"
        case .review: return "Review \(pr?.author ?? "a teammate")'s PR"
        case .reReview: return "Re-review \(pr?.author ?? "a teammate")'s PR"
        case .move(let target): return "Move \(issue?.key ?? name) to \(target == .done ? "Done" : "In Progress")"
        case .work: return "\(issue?.category == .todo ? "Start" : "Continue") \(issue?.key ?? name)"
        case .waiting: return "Waiting on reviewers for \(name)"
        }
    }

    /// Why it's next, after the headline: "waiting 2d", "new commits".
    func reason(now: Date) -> String? {
        let age = RelativeAge.compact(from: since, to: now)
        switch kind {
        case .review: return "waiting \(age)"
        case .reReview: return "new commits"
        case .merge: return "approved, checks passed"
        case .move: return pr.map { "\($0.shortName) merged" }
        case .work: return issue?.status
        case .fix, .waiting: return nil
        }
    }
}

extension JiraIssue {
    /// Status chip colour: in-flight statuses read as indigo, to-dos stay neutral.
    var statusTint: Color { category == .todo ? .secondary : .indigo }
}
