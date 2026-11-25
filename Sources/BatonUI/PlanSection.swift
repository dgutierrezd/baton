import BatonCore
import SwiftUI

/// A titled, collapsible group of rows (optionally split into small sub-groups). Collapsed state is
/// remembered per section by the owner.
///
/// Collapsing changes the layout in one step, without animation: the `MenuBarExtra` window resizes to
/// the new height immediately, and an animated height would lag behind it (a blank band or a jumping
/// footer). Only the chevron turns, and revealed rows fade in — neither touches layout.
struct PlanSection: View {
    let spec: SectionSpec
    @Binding var collapsed: Bool
    let state: PlanState
    let actions: PlanActions
    let selection: String?
    let requestMerge: (PullRequest) -> Void
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if !collapsed {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(spec.groups) { group in
                        if let title = group.title {
                            GroupLabel(title: title, count: group.items.count)
                        }
                        ForEach(group.items) { item in
                            PlanRow(item: item, state: state, actions: actions, isSelected: item.id == selection,
                                    requestMerge: requestMerge)
                                .id(item.id)
                        }
                    }
                }
                .modifier(FadeInOnAppear())
            }
        }
    }

    private var header: some View {
        Button {
            collapsed.toggle()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(collapsed ? 0 : 90))
                    .animation(.snappy(duration: 0.18), value: collapsed)
                    .frame(width: 10)
                Image(systemName: spec.symbol)
                    .font(.subheadline)
                    .foregroundStyle(spec.tint)
                    .frame(width: 16)
                Text(spec.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                CountBadge(count: spec.items.count)
                Spacer(minLength: 8)
                Text(spec.subtitle)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(hovering ? 0.05 : 0))
            )
            .contentShape(Rectangle())
            .padding(.horizontal, 6)
            .padding(.top, 10)
            .padding(.bottom, 2)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(collapsed ? "Show \(spec.title)" : "Hide \(spec.title)")
        .accessibilityLabel("\(spec.title), \(spec.items.count) item\(spec.items.count == 1 ? "" : "s")")
        .accessibilityValue(collapsed ? "Collapsed" : "Expanded")
        .accessibilityHint(spec.subtitle)
        .accessibilityAddTraits(.isHeader)
    }
}

struct CountBadge: View {
    let count: Int
    var body: some View {
        Text("\(count)")
            .font(.caption.weight(.semibold).monospacedDigit())
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(Color.primary.opacity(0.08), in: Capsule())
    }
}

/// "IN PROGRESS 4" — a quiet sub-heading inside a section, aligned with the row titles.
private struct GroupLabel: View {
    let title: String
    let count: Int
    var body: some View {
        HStack(spacing: 6) {
            Text(title.uppercased()).font(.caption2.weight(.semibold)).tracking(0.5)
            Text("\(count)").font(.caption2.monospacedDigit())
        }
        .foregroundStyle(.secondary)
        .padding(.leading, 44)
        .padding(.top, 8)
        .padding(.bottom, 2)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// Opacity-only reveal: never affects layout, so it can't fight the window resize.
private struct FadeInOnAppear: ViewModifier {
    @State private var shown = false
    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .onAppear { withAnimation(.easeOut(duration: 0.16)) { shown = true } }
    }
}
