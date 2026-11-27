import BatonCore
import SwiftUI

/// The header's breakdown of what needs you: one chip per kind (Claude, PRs, reviews, Slack, Jira) with its
/// count. Clicking one explains what they are and how to handle them.
struct AlertChips: View {
    let groups: [AlertGroup]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(groups) { AlertChip(group: $0) }
        }
        .animation(.easeOut(duration: 0.2), value: groups)
    }
}

private struct AlertChip: View {
    let group: AlertGroup
    @State private var open = false

    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 3) {
                Image(systemName: group.symbol).font(.system(size: 10, weight: .semibold))
                Text("\(group.count)").font(.system(size: 11.5, weight: .semibold)).monospacedDigit()
            }
            .padding(.horizontal, 7)
            .frame(height: 20)
            .background(Capsule().fill(tint.opacity(0.14)))
            .foregroundStyle(tint)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("\(group.short): \(group.detail.replacingOccurrences(of: "\n", with: ", "))")
        .accessibilityLabel("\(group.short). \(group.detail)")
        .accessibilityHint("Shows how to handle them")
        .transition(.scale(scale: 0.8).combined(with: .opacity))
        .popover(isPresented: $open, arrowEdge: .bottom) { AlertCard(group: group, tint: tint) }
    }

    /// Broken PRs and Claude waiting on you stand out; the rest stay calm.
    private var tint: Color {
        switch group.kind {
        case .claude: .batonAccent
        case .pullRequests: group.detail.contains(" with ") ? .batonDanger : .batonPositive
        case .promises: group.detail.contains("overdue") ? .batonDanger : .batonAccent
        case .reviews, .slack, .jira: .secondary
        }
    }
}

/// "Reviews · 2 review requests · Teammates are waiting on you…"
struct AlertCard: View {
    let group: AlertGroup
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: group.symbol).foregroundStyle(tint)
                Text(group.title).font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 0)
                Text("\(group.count)").font(.system(size: 13, weight: .semibold)).monospacedDigit().foregroundStyle(.secondary)
            }
            Text(group.detail)
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            Label {
                Text(group.howTo).fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "lightbulb")
            }
            .font(.system(size: 11.5))
            .foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(width: 280, alignment: .leading)
    }
}
