import BatonCore
import SwiftUI

/// A titled, collapsible group of rows (optionally split into small sub-groups). Collapsed state is
/// remembered per section by the owner.
///
/// Collapsing and expanding animate like rows arriving and leaving: the toggle happens inside
/// `PlanMotion.list`, the rows open or close with `.planRow`, and `TopAnchor` follows the animated height
/// frame by frame (a change outside `withAnimation` would jump the window, then fade — a visible flash).
struct PlanSection: View {
    let spec: SectionSpec
    @Binding var collapsed: Bool
    let state: PlanState
    let actions: PlanActions
    let selection: String?
    let requestMerge: (PullRequest) -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if !collapsed {
                Group {
                    if spec.items.count > Self.maxVisibleRows && !staticList {
                        // Long sections scroll inside themselves, so one busy section can't make the popover huge.
                        ScrollView { rows.padding(.bottom, Self.fade) }
                            .scrollIndicators(.automatic)
                            .frame(height: Self.scrollHeight)
                            // A soft fade at the bottom edge says "more below"; the padding above lets the last
                            // row scroll clear of it.
                            .mask(LinearGradient(stops: [.init(color: .black, location: 0),
                                                         .init(color: .black, location: 1 - Self.fade / Self.scrollHeight),
                                                         .init(color: .black.opacity(0.15), location: 1)],
                                                 startPoint: .top, endPoint: .bottom))
                    } else {
                        rows
                    }
                }
                .transition(.planRow(reduceMotion: reduceMotion))
            }
        }
    }

    /// Most rows a section shows at once; past that it scrolls.
    static let maxVisibleRows = 5
    /// About five rows, with half of the sixth peeking out so it reads as "more below".
    static let scrollHeight: CGFloat = 5.5 * 45
    static let fade: CGFloat = 22
    @Environment(\.planViewStaticList) private var staticList

    private var rows: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(spec.groups) { group in
                if let title = group.title {
                    GroupLabel(title: title, count: group.items.count)
                        .transition(.planRow(reduceMotion: reduceMotion))
                }
                ForEach(group.items) { item in
                    PlanRow(item: item, state: state, actions: actions, isSelected: item.id == selection,
                            requestMerge: requestMerge, exit: state.leaving[item.id])
                        .id(item.id)
                        .transition(.planRow(reduceMotion: reduceMotion))
                }
            }
        }
    }

    private var header: some View {
        Button {
            withAnimation(PlanMotion.list(reduceMotion: reduceMotion) ?? .easeOut(duration: 0.15)) { collapsed.toggle() }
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

// MARK: - Rows arriving and leaving

/// Keyboard selection across list changes.
enum PlanSelection {
    /// Keeps the selection if its row is still there; otherwise moves to the row that took its place (the next
    /// survivor, or the previous one at the end of the list); nil once nothing is left.
    static func reconcile(_ selection: String?, old: [String], new: [String]) -> String? {
        guard let selection, !new.contains(selection) else { return selection }
        let remaining = Set(new)
        guard let i = old.firstIndex(of: selection) else { return nil }
        return old[(i + 1)...].first(where: remaining.contains) ?? old[..<i].last(where: remaining.contains) ?? new.first
    }
}

/// How the list moves when rows come and go (refreshes, and rows you act on). Applied with `withAnimation`
/// around the change to the plan, so the whole popover (and `TopAnchor`'s window) moves in one transaction.
public enum PlanMotion {
    /// No bounce: rows settle like a list, not a toy. Nil with Reduce Motion (rows fade in place instead).
    public static func list(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .smooth(duration: 0.32)
    }
}

extension AnyTransition {
    /// A row's height opens or closes (neighbours glide, the popover follows) while its content fades.
    /// Reduce Motion: opacity only.
    static func planRow(reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .opacity : .modifier(active: Collapse(fraction: 0), identity: Collapse(fraction: 1))
    }
}

extension AnyTransition {
    /// What fills the list's slot (the list, or a sheet in its place) opens or closes like a row, so the
    /// popover's height moves through the swap instead of jumping to the new one. Reduce Motion: opacity only.
    /// The outgoing one is gone within a few frames: SwiftUI stops resizing a view's AppKit backing (the
    /// scroll view) once it's on its way out, so it can't be clipped to its closing height — only faded.
    static func planSlot(reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .opacity : .asymmetric(
            insertion: .modifier(active: SlotCollapse(fraction: 0, fade: 2), identity: SlotCollapse(fraction: 1, fade: 2)),
            removal: .modifier(active: SlotCollapse(fraction: 0, fade: 8), identity: SlotCollapse(fraction: 1, fade: 8)))
    }
}

private struct SlotCollapse: ViewModifier {
    var fraction: CGFloat
    /// Opacity is `fraction` to this power: higher fades sooner on the way out.
    var fade: Double
    func body(content: Content) -> some View {
        SlotCollapseLayout(fraction: fraction) { content }
            .opacity(pow(Double(min(max(fraction, 0), 1)), fade))
    }
}

/// `CollapseLayout` for the slot's scroll view: reports `fraction` of its ideal height (at most the proposed
/// height, the list's cap) and sizes the scroll view to exactly that. A scroll view clips its own content;
/// `.clipped()` doesn't clip AppKit-backed views, so a closing slot drew over its neighbour.
private struct SlotCollapseLayout: Layout {
    var fraction: CGFloat
    var animatableData: CGFloat {
        get { fraction }
        set { fraction = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let ideal = child.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: ideal.width, height: min(ideal.height * min(max(fraction, 0), 1), proposal.height ?? .infinity))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
    }
}

/// Shows the top `fraction` of its content, fading as it closes.
private struct Collapse: ViewModifier {
    var fraction: CGFloat
    func body(content: Content) -> some View {
        CollapseLayout(fraction: fraction) { content }
            // Fades ahead of the height (and appears after it), so text never squeezes against a neighbour.
            .opacity(Double(fraction * fraction))
            .clipped()
    }
}

/// Reports `fraction` of the child's height; animatable, so neighbours move with it every frame.
private struct CollapseLayout: Layout {
    var fraction: CGFloat
    var animatableData: CGFloat {
        get { fraction }
        set { fraction = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        // The child always gets its natural height (never squashed); only what we report shrinks.
        guard let size = subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) else { return .zero }
        return CGSize(width: size.width, height: size.height * min(max(fraction, 0), 1))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading,
                              proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}
