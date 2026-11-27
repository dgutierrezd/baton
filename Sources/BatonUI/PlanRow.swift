import AppKit
import BatonCore
import SwiftUI

/// One item: icon, a two-line title, a compact metadata line and a single primary action.
/// The whole row opens the PR (or ticket); secondary actions appear on hover and in the context menu.
struct PlanRow: View {
    let item: PlanItem
    let state: PlanState
    let actions: PlanActions
    /// Keyboard selection (↑/↓).
    var isSelected = false
    /// Asks the popover to confirm a merge (one confirmation dialog for the row, the card and ⌘⏎).
    var requestMerge: (PullRequest) -> Void = { _ in }
    /// Set for a moment after you act on the row ("Snoozed for 2 hours"), just before it leaves the list.
    var exit: RowExit? = nil
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: exit?.symbol ?? item.symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(exit.map(exitTint) ?? item.tint)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 16)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                titleText
                    .font(.system(size: 13))
                    .foregroundStyle(exit == nil ? .primary : .secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint("Opens \(item.clickTargetName(actions))")
                    .accessibilityAction { item.click(with: actions) }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    // Leading, so a long name never truncates it away.
                    if exit == nil, let badge { DueBadgeView(badge: badge) }
                    metadata
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .accessibilityElement(children: .combine)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        // Actions float over the right edge on hover (or keyboard selection), so titles get the full width.
        // They stay mounted while hidden: Finish's confirmation and Move's transitions live on them.
        .overlay(alignment: .trailing) {
            HStack(spacing: 4) {
                secondaryActions
                primaryAction
            }
            .fixedSize()
            .padding(.leading, 10)
            .padding(.trailing, 8)
            .frame(maxHeight: .infinity)
            // A flat tray the row's colour, so the title tucks under it cleanly.
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(nsColor: .windowBackgroundColor))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(rowTint))
            }
            .opacity(showsActions ? 1 : 0)
            .offset(x: showsActions ? 0 : 6)
            .animation(.spring(response: 0.28, dampingFraction: 0.85), value: showsActions)
            .allowsHitTesting(showsActions)
        }
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(rowTint))
        .overlay(alignment: .leading) {
            // Keyboard selection: a short accent bar, so the row reads as "here" without a loud fill.
            Capsule().fill(Color.batonAccent).frame(width: 3, height: 16).padding(.leading, 1)
                .opacity(isSelected ? 1 : 0)
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(Rectangle())
        .padding(.horizontal, 6)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .animation(.easeOut(duration: 0.2), value: exit)
        // Reduce Motion: the row fades where it is instead of collapsing (the list then closes up at once).
        .animation(.easeIn(duration: 0.2).delay(0.3)) { $0.opacity(reduceMotion && exit != nil ? 0 : 1) }
        .allowsHitTesting(exit == nil)
        .onChange(of: exit) { _, exit in
            if let exit { AccessibilityNotification.Announcement(exit.label).post() }
        }
        .onTapGesture { item.click(with: actions) }
        .help("Open \(item.clickTargetName(actions))")
        .contextMenu { contextMenu }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var showsActions: Bool { (hovering || isSelected) && exit == nil }
    private var rowTint: Color {
        if let exit { return exitTint(exit).opacity(0.09) }
        return isSelected ? Color.batonAccent.opacity(0.1) : Color.primary.opacity(hovering ? 0.05 : 0)
    }
    private func exitTint(_ exit: RowExit) -> Color { exit.positive ? .batonPositive : .secondary }

    // MARK: Actions

    @ViewBuilder private var primaryAction: some View {
        switch item.kind {
        case .merge:
            Button("Merge…") { item.pr.map(requestMerge) }
                .buttonStyle(PillButtonStyle(prominent: true))
                .help("Merge \(item.pr?.shortName ?? "") after confirming")
        case .move(let category):
            if let issue = item.issue {
                MoveMenu(issue: issue, toward: category, transitions: state.transitions[issue.key] ?? [], actions: actions)
            }
        case .review, .reReview:
            if let pr = item.pr {
                Button("Review") { actions.open(pr.url.appendingPathComponent("files")) }
                    .buttonStyle(PillButtonStyle())
                    .help("Open the changes in \(pr.shortName)")
            }
        case .work:
            if let issue = item.issue {
                if item.startIsPrimary(in: state.plan) {
                    Button("Start…") { actions.prepareStart(issue) }
                        .buttonStyle(PillButtonStyle())
                        .help("Create a branch for \(issue.key) and move it to In Progress (you confirm first)")
                } else if issue.category == .inProgress {
                    FinishButton(issue: issue, actions: actions)
                }
            }
        case .slack:
            if let slack = item.slack {
                if state.ai.canReply {
                    Button { actions.openReply(slack) } label: { SparkleLabel(title: "Reply…") }
                        .buttonStyle(PillButtonStyle())
                        .help("Draft a reply in your voice, on your Mac. Nothing is sent without your confirmation.")
                } else {
                    Button("Open in Slack") { actions.openSlack(slack) }
                        .buttonStyle(PillButtonStyle())
                        .help("Open the message in Slack")
                }
            }
        case .fix(let reason):
            if reason == "Checks failing", state.ai.canExplain, let pr = item.pr {
                Button { actions.openWhy(pr) } label: { SparkleLabel(title: "Why?") }
                    .buttonStyle(PillButtonStyle())
                    .help("Read the failed run's log on your Mac and explain it (read-only)")
            }
        case .promise:
            if let promise = item.promise {
                Button("Done") { actions.keepPromise(promise) }
                    .buttonStyle(PillButtonStyle())
                    .help("You did it: take it off the list")
            }
        case .waiting:
            if state.ai.canNudge, Nudge.isEligible(item, now: state.now), let pr = item.pr {
                Button { actions.openNudge(pr) } label: { SparkleLabel(title: "Nudge…") }
                    .buttonStyle(PillButtonStyle())
                    .help("Draft a polite nudge to the reviewers (you confirm before it's posted)")
            }
        }
    }

    @ViewBuilder private var secondaryActions: some View {
        if let promise = item.promise {
            RowIconButton(symbol: "arrow.up.right.square", label: "Open the message in Slack") { item.open(with: actions) }
            RowIconButton(symbol: "arrow.uturn.forward", label: "Push to tomorrow") { actions.postponePromise(promise) }
            RowIconButton(symbol: "xmark", label: "Remove (not an action item, or no longer needed)") { actions.dropPromise(promise) }
        } else if let slack = item.slack {
            if state.ai.canReply {
                RowIconButton(symbol: "arrow.up.right.square", label: "Open in Slack") { actions.openSlack(slack) }
            }
            RowIconButton(symbol: "moon.zzz", label: "Snooze 2 hours") { actions.snoozeSlack(slack) }
            RowIconButton(symbol: "checkmark", label: "Mark handled") { actions.markSlackHandled(slack) }
        } else {
            linkActions
        }
    }

    /// The Claude Code session Start opened for this row's ticket, when there is one.
    private var claudeStatus: ClaudeSessionStatus? {
        (item.issue?.key ?? item.taskKey).flatMap { state.claude[$0] }
    }

    @ViewBuilder private var linkActions: some View {
        if let claude = claudeStatus, claude.phase != .ended {
            RowIconButton(symbol: "terminal", label: "Open Terminal (Claude: \(claude.label))") { actions.openTerminal() }
        }
        if let issue = item.issue, item.canStart(in: state.plan), !item.startIsPrimary(in: state.plan) {
            RowIconButton(symbol: "arrow.triangle.branch", label: "Start a branch for \(issue.key)…") { actions.prepareStart(issue) }
        }
        if let issue = item.issue, item.pr != nil {
            RowIconButton(symbol: "ticket", label: "Open \(issue.key) in Jira") { actions.open(issue.url) }
        }
        RowIconButton(symbol: "link", label: "Copy link") { copy(primaryURL.absoluteString) }
        if opensTask {
            // The row opens the Task window; the old click target (browser) moves here.
            RowIconButton(symbol: "arrow.up.right.square", label: "Open \(openTargetName)") { item.open(with: actions) }
        }
    }

    @ViewBuilder private var contextMenu: some View {
        if let promise = item.promise {
            Button("Done") { actions.keepPromise(promise) }
            Button("Push to Tomorrow") { actions.postponePromise(promise) }
            Button("Open in Slack") { item.open(with: actions) }
            Divider()
            Button("Remove") { actions.dropPromise(promise) }
        } else if let slack = item.slack {
            if state.ai.canReply {
                Button("Reply…") { actions.openReply(slack) }
            }
            Button("Open in Slack") { actions.openSlack(slack) }
            Divider()
            Button("Snooze 2 Hours") { actions.snoozeSlack(slack) }
            Button("Mark Handled") { actions.markSlackHandled(slack) }
        } else {
            linkMenu
        }
    }

    private var opensTask: Bool { item.taskKey != nil && actions.openTask != nil }

    @ViewBuilder private var linkMenu: some View {
        if let key = item.taskKey, let openTask = actions.openTask {
            Button("Open \(key) in Task Window") { openTask(key) }
            Divider()
        }
        if let issue = item.issue, item.canStart(in: state.plan) {
            Button("Start \(issue.key)…") { actions.prepareStart(issue) }
            Divider()
        }
        if let pr = item.pr {
            Button("Open \(pr.shortName) on GitHub") { actions.open(pr.url) }
        }
        if let issue = item.issue {
            Button("Open \(issue.key) in Jira") { actions.open(issue.url) }
        }
        Divider()
        if let pr = item.pr {
            Button("Copy PR Link") { copy(pr.url.absoluteString) }
        }
        if let issue = item.issue {
            Button("Copy \(issue.key)") { copy(issue.key) }
        }
        if item.kind == .merge {
            Divider()
            Button("Merge…") { item.pr.map(requestMerge) }
        }
    }

    private func copy(_ string: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
    }

    // MARK: Content

    private var isIssueFirst: Bool { item.showsIssueFirst }
    private var title: String { item.slack != nil ? item.slackTitle(now: state.now) : item.displayTitle }

    /// Slack rows: the sender stands out, "· DM · 5h" stays quiet.
    private var titleText: Text {
        guard let slack = item.slack else { return Text(title) }
        let rest = " · \(slack.placeLabel) · \(RelativeAge.compact(from: slack.date, to: state.now))"
        return Text("\(Text(slack.fromName).fontWeight(.medium))\(Text(verbatim: rest).foregroundStyle(.secondary))")
    }
    private var primaryURL: URL { item.primaryURL }
    private var openTargetName: String { item.openTargetName }

    /// Overdue action items and tickets, and action items due today.
    private var badge: DueBadge? {
        if let promise = item.promise { return promise.dueBadge(now: state.now) }
        if isIssueFirst, let issue = item.issue { return issue.overdueBadge(now: state.now) }
        return nil
    }

    /// "Checks failing · app#702 · QL-3002 In Review · 3d"
    private var metadata: Text {
        if let exit { return Text(exit.label).fontWeight(.medium).foregroundStyle(exitTint(exit)) }
        if let slack = item.slack { return Text(slack.text) }
        if let promise = item.promise {
            // Overdue and due today show as the badge; only later deadlines stay in the text.
            return promise.dueBadge(now: state.now) == nil
                ? Text("\(promise.party)\(Text(verbatim: " · ").foregroundStyle(.tertiary))\(promise.dueLabel(now: state.now))")
                : Text(promise.party)
        }
        var parts: [Text] = []
        let age = RelativeAge.compact(from: item.since, to: state.now)
        let pr = item.pr
        let issue = item.issue

        if let claude = claudeStatus {
            parts.append(Text("\(Image(systemName: claude.needsAttention ? "exclamationmark.bubble.fill" : "sparkle")) \(claude.label)")
                .fontWeight(.semibold)
                .foregroundStyle(claude.needsAttention ? Color.batonAccent : Color.secondary))
        }
        switch item.kind {
        case .merge:
            parts.append(Text("Ready to merge").fontWeight(.semibold).foregroundStyle(Color.batonPositive))
        case .fix(let reason):
            parts.append(Text(reason).fontWeight(.semibold).foregroundStyle(Color.batonDanger))
        case .reReview:
            parts.append(Text("New commits").fontWeight(.semibold).foregroundStyle(.primary))
        case .waiting:
            if pr?.review == .approved {
                parts.append(Text("Approved").foregroundStyle(Color.batonPositive))
            }
        default:
            break
        }

        if isIssueFirst, let issue {
            parts.append(Text(issue.key).fontWeight(.medium))
            if case .move(let target) = item.kind {
                parts.append(Text("\(issue.status) → \(target == .done ? "Done" : "In Progress")"))
                if let pr { parts.append(Text("via \(pr.shortName)")) }
            } else {
                parts.append(Text(issue.status))
                if let p = issue.priority, issue.priorityRank < 2 { parts.append(Text(p)) }
                if let due = issue.due, !issue.isOverdue(now: state.now) {
                    parts.append(Text("due \(due.formatted(.dateTime.month(.abbreviated).day()))"))
                }
            }
        } else if let pr {
            parts.append(Text(pr.shortName).fontWeight(.medium))
            if item.kind == .review || item.kind == .reReview {
                parts.append(Text(pr.author))
                parts.append(Text("\(Text("+\(pr.additions)").foregroundStyle(Color.batonPositive)) \(Text("−\(pr.deletions)").foregroundStyle(Color.batonDanger))"))
            }
            if let issue { parts.append(Text("\(issue.key) \(issue.status)")) }
        }

        switch item.kind {
        case .work, .slack, .promise: break
        case .waiting: parts.append(Text("waiting \(age)"))
        default: parts.append(Text(age))
        }

        return parts.dropFirst().reduce(parts.first ?? Text(verbatim: "")) { acc, next in
            Text("\(acc)\(Text(verbatim: " · ").foregroundStyle(.tertiary))\(next)")
        }
    }
}

/// The ticket's Jira status as a small capsule ("In Progress", "Ready for Dev Review").
struct StatusChip: View {
    let issue: JiraIssue
    var body: some View {
        Text(issue.status)
            .font(.caption.weight(.medium))
            .foregroundStyle(issue.category == .todo ? Color.secondary : Color.primary)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(Color.batonWell, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.batonHairline, lineWidth: 1))
            .help("Status in Jira: \(issue.status)")
            .accessibilityLabel("Status \(issue.status)")
    }
}

/// "3d overdue" on a soft red wash, or "Today 5:00 PM" on a neutral one. Never truncates: the text beside it gives way.
struct DueBadgeView: View {
    let badge: DueBadge
    var size: CGFloat = 10.5

    var body: some View {
        let overdue = badge.level == .overdue
        Text(badge.text)
            .font(.system(size: size, weight: overdue ? .semibold : .medium).monospacedDigit())
            .foregroundStyle(overdue ? Color.batonDangerOnWash : Color.primary.opacity(0.8))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(Capsule().fill(overdue ? Color.batonDanger.opacity(0.13) : Color.primary.opacity(0.07)))
            .accessibilityLabel(badge.spoken)
    }
}

private struct RowIconButton: View {
    let symbol: String
    let label: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(hovering ? .primary : .secondary)
                .frame(width: 24, height: 22)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(hovering ? 0.07 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

/// Loads the ticket's real transitions and pre-selects the one that matches the code.
struct MoveMenu: View {
    let issue: JiraIssue
    let toward: JiraIssue.Category
    let transitions: [JiraTransition]
    let actions: PlanActions

    var body: some View {
        let suggested = Planner.suggestedTransition(transitions, toward: toward)
        Menu {
            if transitions.isEmpty {
                Text("Loading…")
            } else {
                if let suggested {
                    Button("\(suggested.toStatus) (suggested)") { actions.move(issue, suggested) }
                    Divider()
                }
                ForEach(transitions.filter { $0.id != suggested?.id }) { t in
                    Button(t.toStatus) { actions.move(issue, t) }
                }
            }
        } label: {
            Text("Move")
        }
        .menuStyle(.button)
        .buttonStyle(PillButtonStyle())
        .fixedSize()
        .help("Move \(issue.key) to a new status")
        .accessibilityLabel("Move \(issue.key)")
        .onAppear { actions.loadTransitions(issue) }
    }
}

/// "Finish" on an In Progress ticket: confirm, then move it to In Review.
struct FinishButton: View {
    let issue: JiraIssue
    let actions: PlanActions

    var body: some View {
        Button("Finish…") { actions.prepareFinish(issue) }
            .buttonStyle(PillButtonStyle())
            .help("Open a PR for \(issue.key) and move it to In Review (you confirm first)")
    }
}
