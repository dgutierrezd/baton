import AppKit
import BatonCore
import SwiftUI

/// The menu-bar popover: header with the next best action, the sections, and a footer.
///
/// Keyboard: ↑/↓ select a row, ⏎ opens it in the browser, ⌘O opens its ticket in the Task window (a click does
/// too), ⌘⏎ runs its primary action (Merge still asks to confirm;
/// Move only opens the ticket — a status change always needs a menu choice). With nothing selected,
/// ⏎ and ⌘⏎ act on the Up next card. Esc clears the selection. While a sheet (Start, Standup) is open it
/// replaces the list, and the keys belong to the sheet.
public struct PlanView: View {
    let state: PlanState
    let actions: PlanActions
    /// Visible height of the screen the popover opens on (injectable for previews).
    let screenHeight: CGFloat

    @Environment(\.planViewStaticList) private var staticList
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("section.collapsed.now") private var nowCollapsed = false
    @AppStorage("section.collapsed.later") private var laterCollapsed = false
    @AppStorage("section.collapsed.move") private var moveCollapsed = false
    @AppStorage("section.collapsed.waiting") private var waitingCollapsed = false
    @AppStorage("section.collapsed.promises") private var promisesCollapsed = false
    @AppStorage("section.collapsed.merge") private var mergeCollapsed = false
    /// Collapse state as toggled here, ahead of the stored value: an `@AppStorage` write reaches the view in a
    /// later update without the toggle's animation (the section snapped shut in one frame), `@State` keeps it.
    @State private var collapsedNow: [String: Bool] = [:]
    @State private var selection: String?
    @State private var mergeCandidate: PullRequest?
    @FocusState private var focused: Bool

    /// `selection` pre-selects a row (for previews); the keyboard drives it from there.
    public init(state: PlanState, actions: PlanActions, screenHeight: CGFloat = PopoverMetrics.visibleScreenHeight,
                selection: String? = nil) {
        self.state = state
        self.actions = actions
        self.screenHeight = screenHeight
        _selection = State(initialValue: selection)
    }

    public var body: some View {
        ScrollViewReader { proxy in
            PopoverStack(screenHeight: screenHeight) {
                top
                // One subview: a Layout leaves a view that's on its way out where it was (over its successor);
                // the VStack stacks the outgoing and incoming slot while they swap.
                VStack(spacing: 0) { list }
                    .layoutValue(key: PopoverStack.Scrolls.self, value: true)
                VStack(spacing: 0) {
                    Divider()
                    PlanFooter(state: state, actions: actions)
                }
                // Static snapshots overflow instead of scrolling; keep the footer on top of the overflow.
                .background(staticList ? Color(nsColor: .windowBackgroundColor) : .clear)
            }
            .frame(width: PopoverMetrics.width)
            .clipped()
            .focusable()
            .focusEffectDisabled()
            .focused($focused)
            .onKeyPress(.downArrow) { state.hasPanel ? .ignored : moveSelection(by: 1) }
            .onKeyPress(.upArrow) { state.hasPanel ? .ignored : moveSelection(by: -1) }
            .onKeyPress(keys: [.return]) { press in
                guard !state.hasPanel, let item = keyboardTarget else { return .ignored }
                if press.modifiers.contains(.command) { performPrimary(item) } else { item.open(with: actions) }
                return .handled
            }
            .onKeyPress(keys: ["o"]) { press in
                // ⌘O: the selected row's ticket (or Up next's) in the Task window.
                guard press.modifiers.contains(.command), !state.hasPanel, let key = keyboardTarget?.taskKey,
                      let openTask = actions.openTask else { return .ignored }
                openTask(key)
                return .handled
            }
            .onKeyPress(.escape) {
                guard !state.hasPanel, selection != nil else { return .ignored }
                selection = nil
                return .handled
            }
            .onChange(of: selection) { _, id in
                guard let id else { return }
                withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id) }
            }
            // A selected row that leaves hands the selection to the row that slides into its place.
            .onChange(of: visibleItems.map(\.id)) { old, new in
                selection = PlanSelection.reconcile(selection, old: old, new: new)
            }
            .onAppear { focused = true }
            .onChange(of: [nowCollapsed, laterCollapsed, moveCollapsed, waitingCollapsed, promisesCollapsed, mergeCollapsed]) { collapsedNow = [:] }
        }
        .mergeConfirmation($mergeCandidate, merge: actions.merge)
    }

    // MARK: Regions

    private var top: some View {
        VStack(spacing: 0) {
            PlanHeader(state: state)
            FlowRowSlot()   // only while a flow session runs, or just after (FlowViews.swift)
            if let message = state.actionMessage {
                ActionMessageBar(message: message, dismiss: actions.clearMessage)
            }
            Divider()
        }
    }

    /// The list, or the sheet that replaces it, each in its own scroll view (a sheet taller than the cap scrolls
    /// too). Each swap opens one and closes the other (`.planSlot`).
    @ViewBuilder private var list: some View {
        if let draft = state.startWork {
            slot(StartWorkPanel(draft: draft, actions: actions), id: draft.issue.key)
        } else if let draft = state.finish {
            slot(FinishPanel(draft: draft, actions: actions), id: "finish:\(draft.issue.key):\(draft.loading)")
        } else if let draft = state.standup {
            slot(StandupPanel(draft: draft, actions: actions, canPolish: state.ai.canPolish),
                 id: draft.text == nil ? "loading" : "ready")
        } else if let reply = state.reply {
            slot(ReplyPanel(state: reply, actions: actions), id: "reply:\(reply.item.id)")
        } else if let nudge = state.nudge {
            slot(NudgePanel(state: nudge, actions: actions), id: "nudge:\(nudge.pr.id)")
        } else if let why = state.why {
            slot(WhyPanel(state: why, actions: actions), id: "why:\(why.pr.id)")
        } else if staticList {
            // Snapshot rendering: ImageRenderer can't draw NSScrollView content.
            listContent
        } else {
            slot(listContent, id: "list")
        }
    }

    @ViewBuilder private func slot(_ content: some View, id: String) -> some View {
        if staticList {
            content.id(id)
        } else {
            ScrollView(.vertical) { content }
                .scrollBounceBehavior(.basedOnSize)
                .id(id)
                .transition(.planSlot(reduceMotion: reduceMotion))
        }
    }

    private var listContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            banners
            if state.isFirstLoad {
                LoadingSkeleton()
            } else if state.isAllClear {
                // Opens as the last section closes, so the popover's height moves one way only.
                AllClearView()
                    .transition(.planRow(reduceMotion: reduceMotion))
            } else {
                ForEach(sections) { section in
                    PlanSection(spec: section, collapsed: collapsedBinding(section.id), state: state, actions: actions,
                                selection: selection, requestMerge: { mergeCandidate = $0 })
                        .transition(.planRow(reduceMotion: reduceMotion))
                }
            }
        }
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var showsContent: Bool { !state.isFirstLoad && !state.isAllClear }

    var sections: [SectionSpec] {
        let tickets = state.plan.later
        let inFlight = tickets.filter { $0.issue?.category != .todo }
        let todo = tickets.filter { $0.issue?.category == .todo }
        let split = !inFlight.isEmpty && !todo.isEmpty
        // Every pull request in one place, by what it needs: ship it, fix it, review it, or wait.
        let now = state.plan.now
        let prGroups: [SectionSpec.Group] = [
            .init(title: "Ready to merge", items: now.filter { $0.kind == .merge }),
            .init(title: "Needs your fix", items: now.filter { if case .fix = $0.kind { true } else { false } }),
            .init(title: "To review", items: now.filter { $0.kind == .review || $0.kind == .reReview }),
            .init(title: "Waiting on reviewers", items: state.plan.waiting),
        ].filter { !$0.items.isEmpty }
        // Ghosted: people waiting on a reply from you in Slack.
        let slack = now.filter { $0.kind == .slack }
        return [
            SectionSpec(id: "prs", title: "Pull requests", subtitle: "Yours and the ones you review: ship, fix, review or wait",
                        symbol: "arrow.triangle.pull", tint: .primary,
                        groups: prGroups.count == 1 ? [.init(items: prGroups[0].items)] : prGroups),
            SectionSpec(id: "now", title: "Ghosted", subtitle: "People waiting on a reply from you in Slack",
                        symbol: "bubble.left", tint: .primary, groups: [.init(items: slack)]),
            SectionSpec(id: "promises", title: "Action items", subtitle: "From your own Slack messages: what you said you'd do, by deadline",
                        symbol: "checklist", tint: .primary, groups: [.init(items: state.plan.promises)]),
            SectionSpec(id: "later", title: "My tickets", subtitle: state.jiraStatusesSubtitle,
                        symbol: "ticket", tint: .primary,
                        groups: split ? [.init(title: "In Progress", items: inFlight), .init(title: "To Do", items: todo)]
                                      : [.init(items: inFlight + todo)]),
            SectionSpec(id: "move", title: "Done — move it", subtitle: "The code moved, the ticket didn't",
                        symbol: "arrow.right.circle", tint: .primary, groups: [.init(items: state.plan.move)]),
        ].filter { !$0.items.isEmpty }
    }

    private func storedCollapsed(_ id: String) -> Binding<Bool> {
        switch id {
        case "now": $nowCollapsed
        case "prs", "merge": $mergeCollapsed
        case "later": $laterCollapsed
        case "promises": $promisesCollapsed
        case "move": $moveCollapsed
        default: $waitingCollapsed
        }
    }

    /// Reads the toggled value while it's fresh (else the stored one); writes both, the state in the caller's
    /// transaction so the section opens and closes with it.
    private func collapsedBinding(_ id: String) -> Binding<Bool> {
        let stored = storedCollapsed(id)
        return Binding {
            collapsedNow[id] ?? stored.wrappedValue
        } set: { value in
            collapsedNow[id] = value
            stored.wrappedValue = value
        }
    }

    // MARK: Keyboard

    /// Rows a keyboard user can reach, top to bottom (collapsed sections and rows on their way out are skipped).
    private var visibleItems: [PlanItem] {
        guard showsContent else { return [] }
        return sections.filter { !collapsedBinding($0.id).wrappedValue }.flatMap(\.items)
            .filter { state.leaving[$0.id] == nil }
    }

    private var keyboardTarget: PlanItem? {
        if let selection, let item = visibleItems.first(where: { $0.id == selection }) { return item }
        return showsContent ? state.plan.next : nil
    }

    private func moveSelection(by step: Int) -> KeyPress.Result {
        let items = visibleItems
        guard !items.isEmpty else { return .ignored }
        let current = selection.flatMap { id in items.firstIndex { $0.id == id } }
        let next = current.map { min(max($0 + step, 0), items.count - 1) } ?? (step > 0 ? 0 : items.count - 1)
        selection = items[next].id
        return .handled
    }

    /// ⌘⏎: Merge asks to confirm; Start opens its sheet; reviews open the diff; Slack opens the message;
    /// everything else (including Move) just opens.
    private func performPrimary(_ item: PlanItem) {
        if item.kind == .merge, let pr = item.pr {
            mergeCandidate = pr
        } else if item.startIsPrimary(in: state.plan), let issue = item.issue {
            actions.prepareStart(issue)
        } else if let slack = item.slack {
            actions.openSlack(slack)
        } else {
            actions.open(item.primaryActionURL)
        }
    }

    @ViewBuilder private var banners: some View {
        let hasBanner = state.githubError != nil || state.jiraError != nil || !state.jiraConfigured || state.slackError != nil
        if hasBanner {
            VStack(spacing: 8) {
                if let e = state.githubError {
                    Banner(style: .error, symbol: "exclamationmark.triangle.fill", title: "GitHub didn't load",
                           message: e, actionTitle: "Retry", action: actions.refresh)
                }
                if let e = state.jiraError {
                    Banner(style: .error, symbol: "exclamationmark.triangle.fill", title: "Jira didn't load",
                           message: e, actionTitle: "Retry", action: actions.refresh)
                }
                if let e = state.slackError {
                    Banner(style: .error, symbol: "exclamationmark.triangle.fill", title: "Slack didn't load",
                           message: e, actionTitle: "Settings…", action: actions.openSettings)
                }
                if !state.jiraConfigured {
                    Banner(style: .info, symbol: "link", title: "Connect Jira",
                           message: "See your tickets and which ones to move.",
                           actionTitle: "Connect…", action: actions.openSettings)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)
        }
    }
}

extension View {
    /// Sheets and the message bar open and close like rows (the app sets them without an animation). Apply it
    /// outside whatever sizes the window to the popover (`TopAnchor`), so the window follows every frame;
    /// inside it, the content would animate while the window snapped.
    public func animatesPlanChanges(_ state: PlanState) -> some View {
        modifier(PlanChangeAnimation(key: .init(panel: state.panelKind, message: state.actionMessage != nil)))
    }
}

private struct PlanChangeAnimation: ViewModifier {
    struct Key: Equatable {
        var panel: String?
        var message: Bool
    }
    let key: Key
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        // Reduce Motion: a short crossfade, the height changes in one step.
        content.animation(PlanMotion.list(reduceMotion: reduceMotion) ?? .easeOut(duration: 0.15), value: key)
    }
}

/// One section's content, as values.
struct SectionSpec: Identifiable {
    struct Group: Identifiable {
        var title: String?
        var items: [PlanItem]
        var id: String { title ?? "all" }
    }
    let id: String
    let title: String
    let subtitle: String
    let symbol: String
    let tint: Color
    let groups: [Group]
    var items: [PlanItem] { groups.flatMap(\.items) }
}

extension View {
    /// The one Merge confirmation (popover rows, Up next, ⌘⏎ and the Task window): nothing merges without it.
    func mergeConfirmation(_ candidate: Binding<PullRequest?>, merge: @escaping (PullRequest) -> Void) -> some View {
        confirmationDialog("Merge \(candidate.wrappedValue?.shortName ?? "")?", isPresented: Binding(
            get: { candidate.wrappedValue != nil }, set: { if !$0 { candidate.wrappedValue = nil } }
        ), presenting: candidate.wrappedValue) { pr in
            Button("\(pr.defaultMergeMethod.capitalized) and merge") { merge(pr) }
            Button("Cancel", role: .cancel) {}
        } message: { pr in
            Text("\(pr.title)\n\nApproved and all checks passed. This merges into the base branch on GitHub.")
        }
    }
}

extension EnvironmentValues {
    /// Render the list without a ScrollView (for ImageRenderer snapshots); same height rules apply.
    @Entry public var planViewStaticList = false
}

// MARK: - Header & footer

struct PlanHeader: View {
    let state: PlanState

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Text(state.now, format: .dateTime.weekday(.wide).month(.abbreviated).day())
                .font(.system(size: 13, weight: .semibold))
            Spacer(minLength: 8)
            AlertChips(groups: state.plan.attention(now: state.now, claude: Array(state.claude.values)).groups)
            FlowHeaderButton()
        }
        .padding(.leading, 16)
        .padding(.trailing, 10)
        .frame(height: 40)
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(state.isFirstLoad ? "Loading your day…" : state.isAllClear ? "All clear" : state.plan.summary)
    }
}

struct PlanFooter: View {
    let state: PlanState
    let actions: PlanActions

    var body: some View {
        HStack(spacing: 4) {
            Group {
                if state.refreshing {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text("Refreshing…")
                    }
                } else if let last = state.lastRefresh {
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        Text(last < context.date.addingTimeInterval(-50)
                             ? "Updated \(last.formatted(.relative(presentation: .named, unitsStyle: .wide)))"
                             : "Updated just now")
                    }
                } else {
                    Text("Not updated yet")
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .contentTransition(.opacity)

            Spacer()

            FooterIconButton(symbol: "text.bubble", label: "Write your standup", action: actions.openStandup)
                .disabled(state.lastRefresh == nil || state.standup != nil)
            FooterIconButton(symbol: "arrow.clockwise", label: "Refresh", action: actions.refresh)
                // ⌘R is Regenerate while a draft panel is open.
                .keyboardShortcut(state.reply != nil || state.nudge != nil ? nil : KeyboardShortcut("r"))
                .disabled(state.refreshing)
            FooterIconButton(symbol: "gearshape", label: "Settings…", action: actions.openSettings)
                .keyboardShortcut(",")
            FooterIconButton(symbol: "power", label: "Quit Baton", action: actions.quit)
                .keyboardShortcut("q")
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 6)
    }
}

private struct FooterIconButton: View {
    let symbol: String
    let label: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12.5, weight: .regular))
                .foregroundStyle(hovering ? .primary : .secondary)
                .frame(width: 26, height: 24)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(hovering ? 0.07 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .help(label)
        .accessibilityLabel(label)
    }
}

// MARK: - Banners & states

struct Banner: View {
    enum Style { case error, info }
    let style: Style
    let symbol: String
    let title: String
    let message: String
    let actionTitle: String
    let action: () -> Void

    private var tint: Color { style == .error ? .batonDanger : .batonAccent }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(message)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button(actionTitle, action: action)
                .buttonStyle(PillButtonStyle())
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.batonWell))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.batonHairline))
        .accessibilityElement(children: .combine)
    }
}

struct ActionMessageBar: View {
    let message: String
    let dismiss: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var inProgress: Bool { message.hasSuffix("…") }
    private var failed: Bool { message.hasPrefix("Couldn't") }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Group {
                if inProgress {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: failed ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(failed ? Color.batonDanger : Color.batonPositive)
                }
            }
            .frame(width: 16)
            Text(message)
                .font(.system(size: 12))
                .lineLimit(3)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button(action: dismiss) {
                Image(systemName: "xmark").font(.caption.weight(.semibold))
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("Dismiss")
            .accessibilityLabel("Dismiss message")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.batonWell))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.batonHairline))
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
        // Opens like a row (an opacity-only change would hand the window its new height in one step).
        .transition(.planRow(reduceMotion: reduceMotion))
    }
}

struct AllClearView: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 0) {
            BatonMark(t: 10, size: 40, palette: IntroPalette(scheme))
                .accessibilityHidden(true)
            Text("You're all caught up")
                .font(.system(size: 15, weight: .semibold))
                .padding(.top, 14)
            Text("No reviews, merges or tickets need you right now.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .padding(.horizontal, 24)
        .accessibilityElement(children: .combine)
    }
}

/// Placeholder rows shown on the very first load.
struct LoadingSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            RoundedRectangle(cornerRadius: 3).fill(.quaternary).frame(width: 80, height: 10)
                .padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 8)
            ForEach(0..<4, id: \.self) { i in
                HStack(alignment: .top, spacing: 10) {
                    RoundedRectangle(cornerRadius: 4).fill(.quaternary).frame(width: 14, height: 14)
                    VStack(alignment: .leading, spacing: 6) {
                        RoundedRectangle(cornerRadius: 3).fill(.quaternary)
                            .frame(width: [300, 240, 330, 210][i], height: 11)
                        RoundedRectangle(cornerRadius: 3).fill(.quaternary.opacity(0.7))
                            .frame(width: [180, 150, 200, 130][i], height: 9)
                    }
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading your day")
    }
}
