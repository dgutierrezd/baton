import BatonCore
import SwiftUI

/// How a plan item looks and what clicking it does — shared by rows, the Up next card and keyboard actions.
extension PlanItem {
    var showsIssueFirst: Bool {
        switch kind { case .work, .move: true; default: false }
    }

    /// For Slack items this is the message snippet (rows put "Maria · DM · 5h" above it).
    var displayTitle: String {
        if let slack { return slack.text }
        if let promise { return promise.title }
        if showsIssueFirst, let issue { return issue.summary }
        return pr?.title ?? title
    }

    var primaryURL: URL {
        if let slack { return slack.permalink ?? slack.deepLink }
        // The Slack app when it's installed, else the web permalink.
        if let promise {
            return NSWorkspace.shared.urlForApplication(toOpen: promise.deepLink) != nil ? promise.deepLink
                : (promise.permalink ?? promise.deepLink)
        }
        if showsIssueFirst, let issue { return issue.url }
        return pr?.url ?? issue?.url ?? URL(string: "about:blank")!
    }

    var openTargetName: String {
        if slack != nil || promise != nil { return "the message in Slack" }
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
        case .review: "eye"
        case .reReview: "arrow.triangle.2.circlepath"
        case .work: issue?.category == .todo ? "circle" : "circle.lefthalf.filled"
        case .move: "arrow.right.circle"
        case .waiting: pr?.review == .approved ? "checkmark.circle" : "clock"
        case .slack: slack?.place == .dm ? "bubble.left" : slack?.place == .groupDM ? "bubble.left.and.bubble.right" : "at"
        case .promise: "checklist"
        }
    }

    /// Restrained on purpose: only "ready to ship" and "broken" get a colour; everything else is neutral.
    var tint: Color {
        switch kind {
        case .merge: .batonPositive
        case .fix: .batonDanger
        // Action items: the due badge carries urgency, so the icon stays quiet.
        case .review, .reReview, .move, .work, .waiting, .slack, .promise: .secondary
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
        case .slack: return "Reply to \(slack?.fromName ?? "a teammate")"
        case .promise:
            if let asked = promise?.askedBy { return "Do what \(asked) asked" }
            return "Do what you told \(promise?.to ?? "a teammate")"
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
        case .slack: return slack.map { "\($0.placeLabel) · \(age)" }
        case .promise: return promise?.dueLabel(now: now)
        case .fix, .waiting: return nil
        }
    }

    /// "Maria · DM · 5h" — a Slack row's title line.
    func slackTitle(now: Date) -> String {
        guard let slack else { return displayTitle }
        return "\(slack.fromName) · \(slack.placeLabel) · \(RelativeAge.compact(from: slack.date, to: now))"
    }

    /// A ticket you can start a branch for from Baton.
    func canStart(in plan: Plan) -> Bool { kind == .work && issue.map { plan.startable.contains($0.key) } ?? false }

    /// Start is the row's main button for to-dos; for in-progress tickets it's a quieter hover action.
    func startIsPrimary(in plan: Plan) -> Bool { canStart(in: plan) && issue?.category == .todo }

    /// ⏎ (and rows without a ticket): Slack messages open in the Slack app, everything else in the browser.
    @MainActor func open(with actions: PlanActions) {
        if let slack { actions.openSlack(slack) } else { actions.open(primaryURL) }
    }

    /// The ticket a click (or ⌘O) opens in the Task window: the ticket itself, or a PR's linked ticket.
    var taskKey: String? { slack == nil ? issue?.key : nil }

    /// Clicking the row: the Task window when the row has a ticket and the app supports it, else `open`.
    @MainActor func click(with actions: PlanActions) {
        if let key = taskKey, let openTask = actions.openTask { openTask(key) } else { open(with: actions) }
    }

    @MainActor func clickTargetName(_ actions: PlanActions) -> String {
        if let key = taskKey, actions.openTask != nil { return "\(key) in the task window" }
        return openTargetName
    }
}

extension JiraIssue {
    /// Status chip colour: neutral — the status text says enough.
    var statusTint: Color { category == .todo ? .secondary : .primary }
}
