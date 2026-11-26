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
            HStack(spacing: 6) {
                Text(spec.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)
                CountBadge(count: spec.items.count)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(collapsed ? 0 : 90))
                    .animation(.spring(response: 0.3, dampingFraction: 0.75), value: collapsed)
                    .opacity(hovering || collapsed ? 1 : 0)
                    .animation(.easeOut(duration: 0.15), value: hovering)
                    .frame(width: 12)
            }
            .padding(.leading, 10)
            .padding(.trailing, 8)
            .frame(height: 26)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(hovering ? 0.045 : 0))
            )
            .contentShape(Rectangle())
            .padding(.horizontal, 6)
            .padding(.top, 8)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(spec.subtitle)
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
            .font(.system(size: 11, weight: .medium).monospacedDigit())
            .foregroundStyle(.secondary)
    }
}

/// "In progress 4" — a quiet sub-heading inside a section, aligned with the row titles.
private struct GroupLabel: View {
    let title: String
    let count: Int
    var body: some View {
        HStack(spacing: 5) {
            Text(title).font(.system(size: 11, weight: .medium))
            Text("\(count)").font(.system(size: 11).monospacedDigit()).foregroundStyle(.tertiary)
        }
        .foregroundStyle(.secondary)
        .padding(.leading, 44)
        .padding(.top, 6)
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
            .onAppear { withAnimation(.easeOut(duration: 0.22)) { shown = true } }
    }
}
