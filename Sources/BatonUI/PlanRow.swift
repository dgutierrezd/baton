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
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: item.symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(item.tint)
                .frame(width: 18)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                // Only the title shares its line with the actions; metadata gets the full width.
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(title)
                        .font(.body)
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityHint("Opens \(openTargetName)")
                        .accessibilityAction { actions.open(primaryURL) }
                    HStack(spacing: 2) {
                        secondaryActions
                            .opacity(hovering ? 1 : 0)
                        primaryAction
                    }
                    .fixedSize()
                    // Don't let the controls make the title line taller than the text; they overhang the row padding.
                    .frame(height: 16)
                }
                metadata
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(hovering ? 0.06 : 0))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(isSelected ? 0.35 : 0))
        )
        .contentShape(Rectangle())
        .padding(.horizontal, 6)
        .onHover { hovering = $0 }
        .onTapGesture { actions.open(primaryURL) }
        .help("Open \(openTargetName)")
        .contextMenu { contextMenu }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: Actions

    @ViewBuilder private var primaryAction: some View {
        switch item.kind {
        case .merge:
            Button("Merge…") { item.pr.map(requestMerge) }
                .buttonStyle(.borderedProminent)
                .tint(.green)
                .controlSize(.small)
                .help("Merge \(item.pr?.shortName ?? "") after confirming")
        case .move(let category):
            if let issue = item.issue {
                MoveMenu(issue: issue, toward: category, transitions: state.transitions[issue.key] ?? [], actions: actions)
            }
        case .review, .reReview:
            if let pr = item.pr {
                Button("Review") { actions.open(pr.url.appendingPathComponent("files")) }
                    .controlSize(.small)
                    .help("Open the changes in \(pr.shortName)")
            }
        case .work:
            if let issue = item.issue { StatusChip(issue: issue) }
        case .fix, .waiting:
            EmptyView()
        }
    }

    @ViewBuilder private var secondaryActions: some View {
        if let issue = item.issue, item.pr != nil {
            RowIconButton(symbol: "ticket", label: "Open \(issue.key) in Jira") { actions.open(issue.url) }
        }
        RowIconButton(symbol: "link", label: "Copy link") { copy(primaryURL.absoluteString) }
    }

    @ViewBuilder private var contextMenu: some View {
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
    private var title: String { item.displayTitle }
    private var primaryURL: URL { item.primaryURL }
    private var openTargetName: String { item.openTargetName }

    /// "Checks failing · app#702 · QL-3002 In Review · 3d"
    private var metadata: Text {
        var parts: [Text] = []
        let age = RelativeAge.compact(from: item.since, to: state.now)
        let pr = item.pr
        let issue = item.issue

        switch item.kind {
        case .merge:
            parts.append(Text("Ready to merge").fontWeight(.semibold).foregroundStyle(.green))
        case .fix(let reason):
            parts.append(Text(reason).fontWeight(.semibold).foregroundStyle(.red))
        case .reReview:
            parts.append(Text("New commits").fontWeight(.semibold).foregroundStyle(.orange))
        case .waiting:
            if pr?.review == .approved {
                parts.append(Text("Approved").foregroundStyle(.green))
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
                // The status itself is the chip on the right.
                if let p = issue.priority, issue.priorityRank < 2 { parts.append(Text(p)) }
                if let due = issue.due {
                    let label = Text("due \(due.formatted(.dateTime.month(.abbreviated).day()))")
                    parts.append(due < Calendar.current.startOfDay(for: state.now)
                                 ? Text("Overdue · \(label)").fontWeight(.semibold).foregroundStyle(.red) : label)
                }
            }
        } else if let pr {
            parts.append(Text(pr.shortName).fontWeight(.medium))
            if item.kind == .review || item.kind == .reReview {
                parts.append(Text(pr.author))
                parts.append(Text("\(Text("+\(pr.additions)").foregroundStyle(.green)) \(Text("−\(pr.deletions)").foregroundStyle(.red))"))
            }
            if let issue { parts.append(Text("\(issue.key) \(issue.status)")) }
        }

        switch item.kind {
        case .work: break
        case .waiting: parts.append(Text("waiting \(age)"))
        default: parts.append(Text(age))
        }

        return parts.dropFirst().reduce(parts.first ?? Text(verbatim: "")) { acc, next in
            Text("\(acc)\(Text(verbatim: "  ·  ").foregroundStyle(.tertiary))\(next)")
        }
    }
}

/// The ticket's Jira status as a small capsule ("In Progress", "Ready for Dev Review").
struct StatusChip: View {
    let issue: JiraIssue
    var body: some View {
        Text(issue.status)
            .font(.caption.weight(.medium))
            .foregroundStyle(issue.category == .todo ? Color.secondary : Color.indigo)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(issue.statusTint.opacity(issue.category == .todo ? 0.12 : 0.14), in: Capsule())
            .help("Status in Jira: \(issue.status)")
            .accessibilityLabel("Status \(issue.status)")
    }
}

private struct RowIconButton: View {
    let symbol: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .frame(width: 22, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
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
        .buttonStyle(.bordered)
        .controlSize(.small)
        .fixedSize()
        .help("Move \(issue.key) to a new status")
        .accessibilityLabel("Move \(issue.key)")
        .onAppear { actions.loadTransitions(issue) }
    }
}
