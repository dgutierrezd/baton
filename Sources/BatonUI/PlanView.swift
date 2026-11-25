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
    @AppStorage("section.collapsed.now") private var nowCollapsed = false
    @AppStorage("section.collapsed.later") private var laterCollapsed = false
    @AppStorage("section.collapsed.move") private var moveCollapsed = false
    @AppStorage("section.collapsed.waiting") private var waitingCollapsed = false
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
                list.layoutValue(key: PopoverStack.Scrolls.self, value: true)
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
            .onAppear { focused = true }
        }
        .mergeConfirmation($mergeCandidate, merge: actions.merge)
    }

    // MARK: Regions

    private var top: some View {
        VStack(spacing: 0) {
            PlanHeader(state: state)
            FlowRowSlot()   // the Flow guard row, when the app provides one (FlowViews.swift)
            if let message = state.actionMessage {
                ActionMessageBar(message: message, dismiss: actions.clearMessage)
            }
            if showsContent, !state.hasPanel, let next = state.plan.next {
                NextUpCard(item: next, state: state, actions: actions, requestMerge: { mergeCandidate = $0 })
                    .padding(.horizontal, 12)
                    .padding(.top, state.actionMessage == nil ? 0 : 12)
                    .padding(.bottom, 12)
            }
            Divider()
        }
    }

    @ViewBuilder private var list: some View {
        if let draft = state.startWork {
            StartWorkPanel(draft: draft, actions: actions)
                .id(draft.issue.key)
        } else if let draft = state.standup {
            StandupPanel(draft: draft, actions: actions, canPolish: state.ai.canPolish)
                .id(draft.text == nil ? "loading" : "ready")
        } else if let reply = state.reply {
            ReplyPanel(state: reply, actions: actions)
                .id("reply:\(reply.item.id)")
                .transition(.opacity)
        } else if let nudge = state.nudge {
            NudgePanel(state: nudge, actions: actions)
                .id("nudge:\(nudge.pr.id)")
                .transition(.opacity)
        } else if let why = state.why {
            WhyPanel(state: why, actions: actions)
                .id("why:\(why.pr.id)")
                .transition(.opacity)
        } else if staticList {
            // Snapshot rendering: ImageRenderer can't draw NSScrollView content.
            listContent
        } else {
            ScrollView(.vertical) { listContent }
                .scrollBounceBehavior(.basedOnSize)
        }
    }

    private var listContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            banners
            if state.isFirstLoad {
                LoadingSkeleton()
            } else if state.isAllClear {
                AllClearView()
            } else {
                ForEach(sections) { section in
                    PlanSection(spec: section, collapsed: collapsedBinding(section.id), state: state, actions: actions,
                                selection: selection, requestMerge: { mergeCandidate = $0 })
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
        let work = state.plan.now.filter { $0.kind != .slack }
        let slack = state.plan.now.filter { $0.kind == .slack }
        let nowGroups: [SectionSpec.Group] = [.init(items: work), .init(title: "Unanswered in Slack", items: slack)]
        return [
            SectionSpec(id: "now", title: "Do now", subtitle: "Others are waiting, or it's ready to ship",
                        symbol: "bolt.fill", tint: .orange, groups: nowGroups.filter { !$0.items.isEmpty }),
            SectionSpec(id: "later", title: "My tickets", subtitle: state.jiraStatusesSubtitle,
                        symbol: "ticket", tint: .indigo,
                        groups: split ? [.init(title: "In Progress", items: inFlight), .init(title: "To Do", items: todo)]
                                      : [.init(items: inFlight + todo)]),
            SectionSpec(id: "move", title: "Done — move it", subtitle: "The code moved, the ticket didn't",
                        symbol: "arrow.right.circle.fill", tint: .blue, groups: [.init(items: state.plan.move)]),
            SectionSpec(id: "waiting", title: "Waiting on others", subtitle: "Your PRs pending review",
                        symbol: "hourglass", tint: .secondary, groups: [.init(items: state.plan.waiting)]),
        ].filter { !$0.items.isEmpty }
    }

    private func collapsedBinding(_ id: String) -> Binding<Bool> {
        switch id {
        case "now": $nowCollapsed
        case "later": $laterCollapsed
        case "move": $moveCollapsed
        default: $waitingCollapsed
        }
    }

    // MARK: Keyboard

    /// Rows a keyboard user can reach, top to bottom (collapsed sections are skipped).
    private var visibleItems: [PlanItem] {
        guard showsContent else { return [] }
        return sections.filter { !collapsedBinding($0.id).wrappedValue }.flatMap(\.items)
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

/// The single next best action, with its button.
struct NextUpCard: View {
    let item: PlanItem
    let state: PlanState
    let actions: PlanActions
    let requestMerge: (PullRequest) -> Void
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: item.symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(item.tint)
                .frame(width: 32, height: 32)
                .background(Circle().fill(item.tint.opacity(0.14)))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Up next").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                headline.font(.headline).lineLimit(1)
                Text(item.displayTitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            action.fixedSize()
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(item.tint.opacity(hovering ? 0.12 : 0.08))
        )
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(item.tint.opacity(0.2)))
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onHover { hovering = $0 }
        .onTapGesture { item.open(with: actions) }
        .help("Open \(item.openTargetName) (⏎) · primary action ⌘⏎")
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Up next: \(item.headline). \(item.displayTitle)")
        .accessibilityAction { item.open(with: actions) }
    }

    private var headline: Text {
        guard let reason = item.reason(now: state.now) else { return Text(item.headline) }
        return Text("\(item.headline)\(Text(verbatim: "  ·  \(reason)").font(.subheadline).foregroundStyle(.secondary))")
    }

    @ViewBuilder private var action: some View {
        switch item.kind {
        case .merge:
            if let pr = item.pr {
                Button("Merge…") { requestMerge(pr) }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
                    .help("Merge \(pr.shortName) after confirming (⌘⏎)")
            }
        case .move(let category):
            if let issue = item.issue {
                MoveMenu(issue: issue, toward: category, transitions: state.transitions[issue.key] ?? [], actions: actions)
            }
        case .review, .reReview:
            Button("Review") { actions.open(item.primaryActionURL) }
                .help("Open the changes (⌘⏎)")
        case .slack:
            if let slack = item.slack {
                if state.ai.canReply {
                    Button { actions.openReply(slack) } label: { SparkleLabel(title: "Reply…") }
                        .buttonStyle(.borderedProminent)
                        .tint(.purple)
                        .help("Draft a reply on your Mac (nothing is sent without your confirmation)")
                } else {
                    Button("Open in Slack") { actions.openSlack(slack) }
                        .help("Open the message in Slack (⌘⏎)")
                }
            }
        case .work where item.startIsPrimary(in: state.plan):
            if let issue = item.issue {
                Button("Start…") { actions.prepareStart(issue) }
                    .buttonStyle(.borderedProminent)
                    .tint(.indigo)
                    .help("Create a branch for \(issue.key) (you confirm first, ⌘⏎)")
            }
        case .fix, .work, .waiting:
            Button("Open") { actions.open(item.primaryURL) }
                .help("Open \(item.openTargetName)")
        }
    }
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
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Today").font(.title3.weight(.semibold))
                Text(state.now, format: .dateTime.weekday(.wide).month(.abbreviated).day())
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                let blocking = state.plan.blockingCount
                if blocking > 0 {
                    Label("\(blocking) waiting on you", systemImage: "person.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .background(.orange.opacity(0.14), in: Capsule())
                        .help("Reviews and Slack messages holding up teammates")
                        .accessibilityLabel("\(blocking) review\(blocking == 1 ? "" : "s") or message\(blocking == 1 ? "" : "s") waiting on you")
                }
            }
            Text(state.isFirstLoad ? "Loading your day…" : state.isAllClear ? "All clear" : state.plan.summary)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct PlanFooter: View {
    let state: PlanState
    let actions: PlanActions

    var body: some View {
        HStack(spacing: 12) {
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
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .lineLimit(1)

            Spacer()

            FooterTextButton(symbol: "text.bubble", title: "Standup", label: "Write your standup from what you did",
                             action: actions.openStandup)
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
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}

private struct FooterTextButton: View {
    let symbol: String
    let title: String
    let label: String
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(hovering && enabled ? 0.08 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(enabled ? .secondary : .tertiary)
        .onHover { hovering = $0 }
        .help(label)
        .accessibilityLabel(label)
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
                .font(.system(size: 13, weight: .medium))
                .frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(hovering ? 0.08 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .onHover { hovering = $0 }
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

    private var tint: Color { style == .error ? .red : .accentColor }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(tint).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold))
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button(actionTitle, action: action).controlSize(.small)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(tint.opacity(0.09)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(tint.opacity(0.22)))
        .accessibilityElement(children: .combine)
    }
}

struct ActionMessageBar: View {
    let message: String
    let dismiss: () -> Void

    private var inProgress: Bool { message.hasSuffix("…") }
    private var failed: Bool { message.hasPrefix("Couldn't") }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Group {
                if inProgress {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: failed ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(failed ? Color.red : Color.green)
                }
            }
            .frame(width: 18)
            Text(message)
                .font(.subheadline)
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
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color.accentColor.opacity(0.07))
    }
}

struct AllClearView: View {
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 32))
                .foregroundStyle(.green)
            Text("You're all caught up").font(.headline)
            Text("No reviews, merges or tickets need you right now.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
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
                    Circle().fill(.quaternary).frame(width: 16, height: 16)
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
