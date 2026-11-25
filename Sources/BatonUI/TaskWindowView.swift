import AppKit
import BatonCore
import SwiftUI

/// The Task window: one ticket with everything you'd otherwise keep in tabs — the description, a local
/// checklist and notes on the left; its PRs, who's waiting on whom and Slack conversations on the right.
/// Organized around the Jira ticket, so it works without a PR. Writes go through the shared `PlanActions`
/// (Merge, Move, Finish and Start keep their confirmations); checklist ticks and notes stay on this Mac.
public struct TaskWindowView: View {
    let state: TaskWindowState
    let actions: TaskActions
    let plan: PlanActions
    @State private var mergeCandidate: PullRequest?

    public init(state: TaskWindowState, actions: TaskActions, plan: PlanActions) {
        self.state = state
        self.actions = actions
        self.plan = plan
    }

    public var body: some View {
        Group {
            if !state.jiraConfigured {
                TaskEmptyState(symbol: "link", title: "Connect Jira",
                               message: "The task window is built around your Jira tickets. Add your Jira email and API token in Settings.",
                               actionTitle: "Open Settings…", action: plan.openSettings)
            } else if let key = state.key {
                ticket(key)
            } else {
                TaskPicker(tickets: state.tickets, select: actions.select)
            }
        }
        .frame(minWidth: 680, minHeight: 440)
        .background(Color(nsColor: .windowBackgroundColor))
        .toolbar {
            ToolbarItem(placement: .navigation) {
                TaskTicketSwitcher(selected: state.key, issue: state.issue, tickets: state.tickets, select: actions.select)
            }
            ToolbarItem(placement: .primaryAction) {
                Button(action: actions.reload) {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .disabled(state.key == nil || state.refreshing)
                .help("Reload this ticket, its PRs and Slack (⌘R)")
                .keyboardShortcut("r")
            }
        }
        .navigationTitle(state.key ?? "Task")   // hidden in the toolbar (the switcher names the ticket); used by VoiceOver
        .mergeConfirmation($mergeCandidate, merge: plan.merge)
        .sheet(isPresented: Binding(get: { startDraft != nil }, set: { if !$0 { plan.closePanel() } })) {
            if let draft = startDraft {
                StartWorkPanel(draft: draft, actions: plan)
                    .frame(width: 460)
            }
        }
    }

    /// The Start sheet, when it's for the ticket on screen.
    private var startDraft: StartWorkDraft? {
        state.startWork.flatMap { $0.issue.key == state.key ? $0 : nil }
    }

    private func ticket(_ key: String) -> some View {
        VStack(spacing: 0) {
            TaskHeader(key: key, state: state, plan: plan)
            if let message = state.actionMessage {
                ActionMessageBar(message: message, dismiss: plan.clearMessage)
            }
            Divider()
            HStack(spacing: 0) {
                ScrollView(.vertical) {
                    TaskMainColumn(key: key, state: state, actions: actions)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 24)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minWidth: 360, maxWidth: .infinity)
                Divider()
                ScrollView(.vertical) {
                    TaskSideColumn(key: key, state: state, actions: actions, plan: plan, requestMerge: { mergeCandidate = $0 })
                        .padding(.horizontal, 16)
                        .padding(.vertical, 24)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(width: 304)
                .background(Color.primary.opacity(0.025))
            }
        }
        .id(key)
    }
}

// MARK: - Toolbar

/// The ticket menu in the toolbar: your In Progress, then To Do tickets.
public struct TaskTicketSwitcher: View {
    let selected: String?
    let issue: JiraIssue?
    let tickets: [JiraIssue]
    let select: (String) -> Void

    public init(selected: String?, issue: JiraIssue?, tickets: [JiraIssue], select: @escaping (String) -> Void) {
        self.selected = selected; self.issue = issue; self.tickets = tickets; self.select = select
    }

    public var body: some View {
        Menu {
            let inProgress = tickets.filter { $0.category == .inProgress }
            let todo = tickets.filter { $0.category != .inProgress }
            if tickets.isEmpty {
                Text("No tickets in progress or to do")
            }
            if !inProgress.isEmpty {
                Section("In Progress") { ForEach(inProgress) { item($0) } }
            }
            if !todo.isEmpty {
                Section("To Do") { ForEach(todo) { item($0) } }
            }
        } label: {
            Label(title, systemImage: "ticket")
                .labelStyle(.titleAndIcon)
        }
        .menuIndicator(.visible)
        .fixedSize()
        .help("Switch ticket")
        .accessibilityLabel(selected.map { "Ticket \($0). Switch ticket" } ?? "Choose a ticket")
    }

    private var title: String {
        guard let selected else { return "Choose a ticket" }
        guard let summary = issue?.summary, !summary.isEmpty else { return selected }
        return "\(selected)  \(Self.clip(summary, 40))"
    }

    private func item(_ ticket: JiraIssue) -> some View {
        Button {
            select(ticket.key)
        } label: {
            if ticket.key == selected {
                Label("\(ticket.key)  \(Self.clip(ticket.summary, 60))", systemImage: "checkmark")
            } else {
                Text("\(ticket.key)  \(Self.clip(ticket.summary, 60))")
            }
        }
    }

    static func clip(_ s: String, _ n: Int) -> String {
        s.count > n ? String(s.prefix(n - 1)).trimmingCharacters(in: .whitespaces) + "…" : s
    }
}

// MARK: - Header

struct TaskHeader: View {
    let key: String
    let state: TaskWindowState
    let plan: PlanActions

    private var issue: JiraIssue? { state.issue }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                meta
                if let issue {
                    Text(issue.summary)
                        .font(.title2.weight(.semibold))
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                } else {
                    RoundedRectangle(cornerRadius: 4).fill(.quaternary).frame(width: 320, height: 20)
                        .padding(.vertical, 4)
                        .accessibilityLabel("Loading \(key)")
                }
                if let issue {
                    HStack(spacing: 8) {
                        StatusChip(issue: issue)
                        if let due = issue.due { DueLabel(due: due, now: state.now) }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if let issue {
                VStack(alignment: .trailing, spacing: 8) {
                    HStack(spacing: 8) { buttons(issue) }
                    Button { plan.open(issue.url) } label: {
                        Label("Open in Jira", systemImage: "arrow.up.right.square")
                    }
                    .buttonStyle(.link)
                    .font(.subheadline)
                    .help("Open \(issue.key) in Jira")
                }
                .fixedSize()
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 16)
        .padding(.bottom, 16)
    }

    private var meta: some View {
        HStack(spacing: 6) {
            Image(systemName: Self.typeSymbol(issue?.type))
                .foregroundStyle(Self.typeTint(issue?.type))
                .accessibilityHidden(true)
            Text(key)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .textSelection(.enabled)
            if let type = issue?.type {
                Text(verbatim: "·").foregroundStyle(.tertiary)
                Text(type)
            }
            if let priority = issue?.priority, let issue {
                Text(verbatim: "·").foregroundStyle(.tertiary)
                Label(priority, systemImage: issue.priorityRank < 2 ? "arrow.up" : issue.priorityRank > 2 ? "arrow.down" : "equal")
                    .labelStyle(PriorityLabelStyle(tint: issue.priorityRank < 2 ? .orange : .secondary))
                    .accessibilityLabel("\(priority) priority")
            }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
    }

    @ViewBuilder private func buttons(_ issue: JiraIssue) -> some View {
        MoveMenu(issue: issue, toward: issue.category == .todo ? .inProgress : .done, transitions: state.transitions, actions: plan)
        if issue.category == .todo, state.canStart {
            Button("Start…") { plan.prepareStart(issue) }
                .buttonStyle(.borderedProminent)
                .tint(.indigo)
                .controlSize(.small)
                .help("Create a branch for \(issue.key) and move it to In Progress (you confirm first)")
        } else if issue.category == .inProgress {
            if state.canStart {
                Button("Start…") { plan.prepareStart(issue) }
                    .controlSize(.small)
                    .help("Create a branch for \(issue.key) (you confirm first)")
            }
            FinishButton(issue: issue, actions: plan)
        }
    }

    static func typeSymbol(_ type: String?) -> String {
        switch type?.lowercased() {
        case "bug": "ladybug.fill"
        case "story": "bookmark.fill"
        case "epic": "bolt.fill"
        case "sub-task", "subtask": "square.split.bottomrightquarter"
        case "task": "checkmark.square.fill"
        default: "ticket.fill"
        }
    }

    static func typeTint(_ type: String?) -> Color {
        switch type?.lowercased() {
        case "bug": .red
        case "story": .green
        case "epic": .purple
        default: .blue
        }
    }
}

private struct PriorityLabelStyle: LabelStyle {
    let tint: Color
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 2) {
            configuration.icon.foregroundStyle(tint).imageScale(.small)
            configuration.title
        }
    }
}

struct DueLabel: View {
    let due: Date
    let now: Date
    private var overdue: Bool { due < Calendar.current.startOfDay(for: now) }

    var body: some View {
        let day = due.formatted(.dateTime.month(.abbreviated).day())
        Label(overdue ? "Overdue · \(day)" : "Due \(day)", systemImage: "calendar")
            .font(.subheadline.weight(overdue ? .semibold : .regular))
            .foregroundStyle(overdue ? Color.red : Color.secondary)
            .accessibilityLabel(overdue ? "Overdue, was due \(day)" : "Due \(day)")
    }
}

// MARK: - Left column

struct TaskMainColumn: View {
    let key: String
    let state: TaskWindowState
    let actions: TaskActions

    var body: some View {
        VStack(alignment: .leading, spacing: 32) {
            VStack(alignment: .leading, spacing: 12) {
                TaskSectionHeader(title: "Description", symbol: "text.alignleft")
                description
            }
            if !state.checklist.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    TaskSectionHeader(title: "Checklist", symbol: "checklist") {
                        Text("\(state.checkedCount) of \(state.checklist.count)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(state.checkedCount == state.checklist.count ? Color.green : Color.secondary)
                    }
                    TaskChecklist(key: key, items: state.checklist, notes: state.notes, setChecked: actions.setChecked)
                }
            }
            TaskNotesEditor(key: key, saved: state.notes.notes, savedAt: state.notesSavedAt, save: actions.saveNotes)
        }
        .frame(maxWidth: 680, alignment: .leading)
    }

    @ViewBuilder private var description: some View {
        switch state.detail {
        case .loading where state.description.isEmpty:
            DescriptionSkeleton()
        case .failed(let message) where state.description.isEmpty:
            InlineNotice(symbol: "exclamationmark.triangle.fill", tint: .red, title: "Couldn't load the description",
                         message: message, actionTitle: "Retry", action: actions.reload)
        default:
            if state.description.isEmpty {
                Text(state.checklist.isEmpty ? "No description in Jira." : "No description beyond the checklist.")
                    .foregroundStyle(.secondary)
            } else {
                ADFBlocksView(blocks: state.description)
                    .textSelection(.enabled)
            }
        }
    }
}

struct TaskSectionHeader<Trailing: View>: View {
    let title: String
    let symbol: String
    var count: Int? = nil
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.caption.weight(.semibold))
                .frame(width: 14)
                .accessibilityHidden(true)
            Text(title.uppercased())
                .font(.caption.weight(.semibold))
                .tracking(0.6)
            if let count {
                Text("\(count)").font(.caption.monospacedDigit()).foregroundStyle(.tertiary)
            }
            Spacer(minLength: 8)
            trailing
        }
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

extension TaskSectionHeader where Trailing == EmptyView {
    init(title: String, symbol: String, count: Int? = nil) {
        self.init(title: title, symbol: symbol, count: count) { EmptyView() }
    }
}

/// Renders description blocks. Lists nest; checklist items aren't here (they're in the Checklist).
struct ADFBlocksView: View {
    let blocks: [ADFBlock]
    var depth = 0

    var body: some View {
        VStack(alignment: .leading, spacing: depth == 0 ? 12 : 4) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                ADFBlockView(block: block, depth: depth)
            }
        }
    }
}

struct ADFBlockView: View {
    let block: ADFBlock
    let depth: Int

    var body: some View {
        switch block {
        case .paragraph(let text):
            Text(text)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
        case .heading(let level, let text):
            Text(text)
                .font(level <= 1 ? .title3.weight(.semibold) : level == 2 ? .headline : .subheadline.weight(.semibold))
                .padding(.top, depth == 0 ? 4 : 0)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        case .bulletList(let items):
            list(items) { _ in depth % 2 == 0 ? "•" : "◦" }
        case .orderedList(let start, let items):
            list(items) { "\(start + $0)." }
        case .code(_, let code):
            Text(code)
                .font(.system(.callout, design: .monospaced))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.05)))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
        case .quote(let inner):
            HStack(alignment: .top, spacing: 12) {
                RoundedRectangle(cornerRadius: 1.5).fill(.quaternary).frame(width: 3)
                ADFBlocksView(blocks: inner, depth: depth + 1).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        case .panel(let kind, let inner):
            let (symbol, tint) = Self.panelStyle(kind)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: symbol).foregroundStyle(tint).accessibilityLabel(kind.capitalized)
                ADFBlocksView(blocks: inner, depth: depth + 1)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(tint.opacity(0.08)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(tint.opacity(0.2)))
        case .rule:
            Divider().padding(.vertical, 4)
        }
    }

    private func list(_ items: [ADFListItem], marker: @escaping (Int) -> String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(marker(index))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 16, alignment: .trailing)
                        .accessibilityHidden(true)
                    ADFBlocksView(blocks: item.blocks, depth: depth + 1)
                }
            }
        }
    }

    static func panelStyle(_ kind: String) -> (String, Color) {
        switch kind {
        case "warning": ("exclamationmark.triangle.fill", .orange)
        case "error": ("xmark.octagon.fill", .red)
        case "success": ("checkmark.circle.fill", .green)
        case "note": ("note.text", .purple)
        default: ("info.circle.fill", .blue)
        }
    }
}

struct DescriptionSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach([1.0, 0.92, 0.97, 0.6], id: \.self) { fraction in
                RoundedRectangle(cornerRadius: 3).fill(.quaternary)
                    .frame(height: 10)
                    .frame(maxWidth: 520 * fraction, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading the description")
    }
}

struct TaskChecklist: View {
    let key: String
    let items: [ChecklistItem]
    let notes: TaskNotes
    let setChecked: (String, ChecklistItem, Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(items) { item in
                let on = notes.isChecked(item)
                Toggle(isOn: Binding(get: { on }, set: { setChecked(key, item, $0) })) {
                    Text(item.text)
                        .strikethrough(on, color: .secondary)
                        .foregroundStyle(on ? .secondary : .primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .toggleStyle(.checkbox)
                .accessibilityValue(on ? "Done" : "Not done")
            }
            Text("Ticks are kept on this Mac. Jira isn't changed.")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .padding(.top, 4)
        }
    }
}

/// Plain-text notes per ticket, saved locally a moment after you stop typing (and when you switch away).
struct TaskNotesEditor: View {
    let key: String
    let saved: String
    let savedAt: Date?
    let save: (String, String) -> Void
    @State private var text: String
    @Environment(\.planViewStaticList) private var staticRender

    init(key: String, saved: String, savedAt: Date?, save: @escaping (String, String) -> Void) {
        self.key = key; self.saved = saved; self.savedAt = savedAt; self.save = save
        _text = State(initialValue: saved)
    }

    private var dirty: Bool { text != saved }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TaskSectionHeader(title: "Notes", symbol: "note.text") {
                Group {
                    if dirty {
                        Text("Editing…")
                    } else if savedAt != nil {
                        Label("Saved", systemImage: "checkmark")
                    } else {
                        Label("Only on this Mac", systemImage: "lock")
                    }
                }
                .font(.caption)
                .foregroundStyle(.tertiary)
                .labelStyle(.titleAndIcon)
                .imageScale(.small)
            }
            ZStack(alignment: .topLeading) {
                TextEditor(text: $text)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 8)
                    .accessibilityLabel("Notes for \(key)")
                if text.isEmpty {
                    Text("Notes for yourself — decisions, questions, links…")
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 8)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .frame(minHeight: 144, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: .textBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
        }
        .task(id: text) {
            guard dirty else { return }
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled, dirty else { return }
            save(key, text)
        }
        .onDisappear { if dirty { save(key, text) } }
    }
}

// MARK: - Right column

struct TaskSideColumn: View {
    let key: String
    let state: TaskWindowState
    let actions: TaskActions
    let plan: PlanActions
    let requestMerge: (PullRequest) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 32) {
            VStack(alignment: .leading, spacing: 12) {
                TaskSectionHeader(title: "Pull requests", symbol: "arrow.triangle.pull", count: state.prs.isEmpty ? nil : state.prs.count)
                prs
            }
            VStack(alignment: .leading, spacing: 12) {
                TaskSectionHeader(title: "Waiting on", symbol: "hourglass")
                waiting
            }
            VStack(alignment: .leading, spacing: 12) {
                TaskSectionHeader(title: "Slack", symbol: "bubble.left.and.bubble.right")
                slack
            }
            if !state.links.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    TaskSectionHeader(title: "Linked issues", symbol: "link", count: state.links.count)
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(state.links) { link in TaskLinkRow(link: link, open: plan.open) }
                    }
                }
            }
        }
    }

    @ViewBuilder private var prs: some View {
        if !state.prs.isEmpty {
            VStack(spacing: 8) {
                ForEach(state.prs) { item in
                    TaskPRCard(item: item, now: state.now, plan: plan, copy: actions.copy, requestMerge: requestMerge)
                }
            }
        } else if !state.githubLoaded {
            QuietLine(symbol: "arrow.triangle.pull", text: "Loading pull requests…")
        } else {
            VStack(alignment: .leading, spacing: 8) {
                QuietLine(symbol: "arrow.triangle.pull", text: "No PR yet")
                if let issue = state.issue, state.canStart {
                    Button("Start…") { plan.prepareStart(issue) }
                        .controlSize(.small)
                        .help("Create a branch for \(issue.key) (you confirm first)")
                        .padding(.leading, 24)
                }
            }
        }
    }

    @ViewBuilder private var waiting: some View {
        if state.waiting.isEmpty && !state.githubLoaded {
            QuietLine(symbol: "hourglass", text: "Loading reviews…")
        } else if state.waiting.isEmpty {
            QuietLine(symbol: "checkmark.circle", text: state.prs.isEmpty ? "Nothing pending." : "Nobody is waiting on a review.")
        } else {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(state.waiting) { line in TaskWaitingRow(line: line, now: state.now, open: plan.open) }
            }
        }
    }

    @ViewBuilder private var slack: some View {
        switch state.slack {
        case .notConnected:
            VStack(alignment: .leading, spacing: 4) {
                QuietLine(symbol: "bubble.left", text: "Connect Slack in Settings to see conversations about this ticket.")
                Button("Open Settings…", action: plan.openSettings)
                    .buttonStyle(.link)
                    .font(.subheadline)
                    .padding(.leading, 24)
            }
        case .loading:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Searching Slack for \(key)…")
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        case .failed(let message):
            QuietLine(symbol: "exclamationmark.triangle", text: "Couldn't search Slack: \(message)", tint: .red)
        case .loaded(let items) where items.isEmpty:
            QuietLine(symbol: "bubble.left", text: "No recent messages mention \(key).")
        case .loaded(let items):
            VStack(alignment: .leading, spacing: 4) {
                ForEach(items) { item in TaskSlackRow(item: item, now: state.now, open: plan.openSlack) }
            }
        }
    }
}

/// A quiet one-liner for empty or not-set-up states.
struct QuietLine: View {
    let symbol: String
    let text: String
    var tint: Color = .secondary

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol)
                .frame(width: 16)
                .foregroundStyle(tint == .secondary ? Color.secondary.opacity(0.7) : tint)
                .accessibilityHidden(true)
            Text(text)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }
}

/// A PR linked to the ticket: what state it's in, and what you can do about it.
struct TaskPRCard: View {
    let item: TaskPR
    let now: Date
    let plan: PlanActions
    let copy: (String) -> Void
    let requestMerge: (PullRequest) -> Void

    private var pr: PullRequest { item.pr }
    private var merged: Bool { item.role == .merged || pr.mergedAt != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: merged ? "arrow.triangle.merge" : pr.isDraft ? "circle.dashed" : "arrow.triangle.pull")
                    .foregroundStyle(merged ? Color.purple : pr.isDraft ? Color.secondary : Color.green)
                    .accessibilityHidden(true)
                Text(pr.shortName).font(.subheadline.weight(.semibold))
                Text(verbatim: "·").foregroundStyle(.tertiary)
                Text(subtitle).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
            }
            .font(.subheadline)
            Text(pr.title)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(merged ? .secondary : .primary)
            if !merged {
                badges
                HStack(spacing: 8) {
                    Button("Open PR") { plan.open(pr.url) }
                        .help("Open \(pr.shortName) on GitHub")
                    if !pr.branch.isEmpty {
                        let command = StartWork.checkoutCommand(branch: pr.branch)
                        Button { copy(command) } label: {
                            Image(systemName: "doc.on.doc")
                        }
                        .help("Copy “\(command)”")
                        .accessibilityLabel("Copy git switch command for \(pr.branch)")
                    }
                    Spacer(minLength: 0)
                    if item.role == .mine, pr.isReadyToMerge {
                        Button("Merge…") { requestMerge(pr) }
                            .buttonStyle(.borderedProminent)
                            .tint(.green)
                            .help("Merge \(pr.shortName) after confirming")
                    }
                }
                .controlSize(.small)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(merged ? Color.clear : Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(merged ? 0.08 : 0.1)))
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onTapGesture { if merged { plan.open(pr.url) } }
        .help(merged ? "Open \(pr.shortName) on GitHub" : "")
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(pr.shortName), \(pr.title)")
    }

    private var subtitle: String {
        let age = RelativeAge.compact(from: pr.createdAt, to: now)
        switch item.role {
        case .merged: return "merged \(RelativeAge.compact(from: pr.mergedAt ?? pr.updatedAt, to: now)) ago"
        case .review: return "by \(pr.author) · \(age)"
        case .mine: return pr.isDraft ? "draft · \(age)" : age
        }
    }

    @ViewBuilder private var badges: some View {
        if merged {
            Badge(symbol: "checkmark.circle.fill", text: "Merged", tint: .purple)
        } else {
            HStack(spacing: 6) {
                switch pr.checks {
                case .passing: Badge(symbol: "checkmark.circle.fill", text: "Checks pass", tint: .green)
                case .failing: Badge(symbol: "xmark.circle.fill", text: "Checks fail", tint: .red)
                case .pending: Badge(symbol: "clock.fill", text: "Checks running", tint: .orange)
                case .none: EmptyView()
                }
                switch pr.review {
                case .approved: Badge(symbol: "hand.thumbsup.fill", text: "Approved", tint: .green)
                case .changesRequested: Badge(symbol: "exclamationmark.bubble.fill", text: "Changes", tint: .red)
                case .reviewRequired, .none: Badge(symbol: "eye", text: "In review", tint: .secondary)
                }
                if pr.mergeable == .conflicting {
                    Badge(symbol: "exclamationmark.triangle.fill", text: "Conflicts", tint: .red)
                }
            }
        }
    }
}

struct Badge: View {
    let symbol: String
    let text: String
    let tint: Color

    var body: some View {
        Label(text, systemImage: symbol)
            .labelStyle(BadgeLabelStyle())
            .font(.caption.weight(.medium))
            .foregroundStyle(tint)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background((tint == .secondary ? Color.primary : tint).opacity(0.1), in: Capsule())
    }
}

private struct BadgeLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.icon.imageScale(.small)
            configuration.title
        }
    }
}

/// A clickable row in the side column, highlighted on hover.
struct SideRow<Content: View>: View {
    let help: String
    let action: () -> Void
    @ViewBuilder var content: Content
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(hovering ? 0.06 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, -8)
        .onHover { hovering = $0 }
        .help(help)
    }
}

struct TaskWaitingRow: View {
    let line: TaskWaiting
    let now: Date
    let open: (URL) -> Void

    private var symbol: String {
        switch line.kind {
        case .onYou: "person.fill.badge.minus"
        case .ready: "checkmark.seal.fill"
        case .onOthers: "hourglass"
        }
    }
    private var tint: Color {
        switch line.kind {
        case .onYou: .orange
        case .ready: .green
        case .onOthers: .secondary
        }
    }

    var body: some View {
        SideRow(help: "Open the PR on GitHub", action: { open(line.url) }) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: symbol).foregroundStyle(tint).frame(width: 16).accessibilityHidden(true)
                Text("\(Text(line.text))\(Text(verbatim: " · \(RelativeAge.compact(from: line.since, to: now))").foregroundStyle(.secondary))")
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.subheadline)
        }
        .accessibilityLabel("\(line.text), \(RelativeAge.spoken(from: line.since, to: now))")
    }
}

struct TaskSlackRow: View {
    let item: SlackItem
    let now: Date
    let open: (SlackItem) -> Void

    var body: some View {
        SideRow(help: "Open in Slack", action: { open(item) }) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: item.place == .dm ? "bubble.left.fill" : item.place == .groupDM ? "bubble.left.and.bubble.right.fill" : "number")
                    .foregroundStyle(.purple)
                    .frame(width: 16)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(Text(item.fromName).fontWeight(.semibold))\(Text(verbatim: " · \(item.placeLabel) · \(RelativeAge.compact(from: item.date, to: now))").foregroundStyle(.secondary))")
                        .lineLimit(1)
                    Text(item.text)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .font(.subheadline)
        }
        .accessibilityLabel("\(item.fromName) in \(item.placeLabel), \(RelativeAge.spoken(from: item.date, to: now)) ago: \(item.text)")
        .accessibilityHint("Opens in Slack")
    }
}

struct TaskLinkRow: View {
    let link: JiraIssueLink
    let open: (URL) -> Void

    var body: some View {
        SideRow(help: "Open \(link.key) in Jira", action: { open(link.url) }) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(Text(link.relation.capitalizedFirst).foregroundStyle(.secondary)) \(Text(link.key).fontWeight(.semibold))\(Text(verbatim: " · \(link.status)").foregroundStyle(.secondary))")
                    .lineLimit(1)
                Text(link.summary)
                    .lineLimit(1)
                    .strikethrough(link.category == .done, color: .secondary)
                    .foregroundStyle(link.category == .done ? .secondary : .primary)
            }
            .font(.subheadline)
        }
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

// MARK: - Empty states

struct InlineNotice: View {
    let symbol: String
    let tint: Color
    let title: String
    let message: String
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        Banner(style: tint == .red ? .error : .info, symbol: symbol, title: title, message: message,
               actionTitle: actionTitle, action: action)
    }
}

struct TaskEmptyState: View {
    let symbol: String
    let title: String
    let message: String
    var actionTitle: String? = nil
    var action: () -> Void = {}

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 36, weight: .light))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            Text(title).font(.title3.weight(.semibold))
            Text(message)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
            if let actionTitle {
                Button(actionTitle, action: action).padding(.top, 4)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// No ticket chosen yet: your tickets, one click away.
struct TaskPicker: View {
    let tickets: [JiraIssue]
    let select: (String) -> Void

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 8) {
                Image(systemName: "ticket")
                    .font(.system(size: 36, weight: .light))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
                Text("Pick a ticket").font(.title3.weight(.semibold))
                Text("See its description, PRs and Slack conversations in one place.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            if tickets.isEmpty {
                Text("You have no tickets in progress or to do.")
                    .font(.subheadline)
                    .foregroundStyle(.tertiary)
            } else {
                VStack(spacing: 0) {
                    ForEach(tickets.prefix(8)) { ticket in
                        SideRow(help: "Open \(ticket.key)", action: { select(ticket.key) }) {
                            HStack(spacing: 8) {
                                Text(ticket.key).font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(.secondary)
                                Text(ticket.summary).lineLimit(1)
                                Spacer(minLength: 8)
                                StatusChip(issue: ticket)
                            }
                        }
                    }
                }
                .padding(.horizontal, 8)
                .frame(maxWidth: 460)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
