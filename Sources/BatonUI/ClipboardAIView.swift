import BatonCore
import SwiftUI

/// What the Clipboard AI panel shows. A value, so previews can render it from fixtures.
public struct ClipboardState: Equatable {
    public enum Phase: Equatable {
        case idle, streaming, done
        case failed(String)
        var isWorking: Bool { self == .streaming }
    }

    /// Recent copies, newest first (already filtered by `query`).
    public var history: [ClipEntry]
    public var selectedID: UUID?
    public var query: String
    /// The selected copy, as the AI reads it. Nil when nothing is selected.
    public var source: ClipSource?
    /// Why Baton won't read this copy (a password manager, something that looks like a secret).
    public var blocked: String?
    public var suggestions: [ClipAction]
    public var userLanguage: String
    public var action: ClipAction?
    public var phase: Phase
    public var output: String
    /// Numbers, links or emails the rewrite/translation lost.
    public var missing: [String]
    /// Paste can type ⌘V into the app you came from (Accessibility allowed).
    public var canPaste: Bool
    /// "Mail", for "Paste into Mail".
    public var pasteTarget: String?
    public var availability: AIAvailability
    public var note: String?

    public init(history: [ClipEntry] = [], selectedID: UUID? = nil, query: String = "", source: ClipSource? = nil, blocked: String? = nil, suggestions: [ClipAction] = [],
                userLanguage: String = "English", action: ClipAction? = nil, phase: Phase = .idle, output: String = "",
                missing: [String] = [], canPaste: Bool = false, pasteTarget: String? = nil,
                availability: AIAvailability = .available, note: String? = nil) {
        self.history = history; self.selectedID = selectedID; self.query = query
        self.source = source; self.blocked = blocked; self.suggestions = suggestions; self.userLanguage = userLanguage
        self.action = action; self.phase = phase; self.output = output; self.missing = missing
        self.canPaste = canPaste; self.pasteTarget = pasteTarget; self.availability = availability; self.note = note
    }

    var todos: [String] { action == .todos && phase == .done ? ClipboardAI.todos(from: output) : [] }
    var table: [[String]]? { action == .table ? ClipboardAI.tableRows(output) : nil }
    var hasResult: Bool { phase == .done && !output.isEmpty }
    public var selected: ClipEntry? { history.first { $0.id == selectedID } }
}

public struct ClipboardActions {
    public var select: (UUID) -> Void
    public var setQuery: (String) -> Void
    public var remove: (UUID) -> Void
    public var clearHistory: () -> Void
    public var run: (ClipAction) -> Void
    public var regenerate: () -> Void
    /// Copies the result (a table as tab-separated cells).
    public var copy: () -> Void
    /// Copies the result, closes, and pastes it where you were.
    public var paste: () -> Void
    public var addReminders: ([String]) -> Void
    public var close: () -> Void
    public var openSettings: () -> Void
    public init(select: @escaping (UUID) -> Void = { _ in }, setQuery: @escaping (String) -> Void = { _ in },
                remove: @escaping (UUID) -> Void = { _ in }, clearHistory: @escaping () -> Void = {},
                run: @escaping (ClipAction) -> Void = { _ in }, regenerate: @escaping () -> Void = {},
                copy: @escaping () -> Void = {}, paste: @escaping () -> Void = {},
                addReminders: @escaping ([String]) -> Void = { _ in }, close: @escaping () -> Void = {},
                openSettings: @escaping () -> Void = {}) {
        self.select = select; self.setQuery = setQuery; self.remove = remove; self.clearHistory = clearHistory
        self.run = run; self.regenerate = regenerate; self.copy = copy; self.paste = paste
        self.addReminders = addReminders; self.close = close; self.openSettings = openSettings
    }
}

/// The Clipboard AI panel (⌃⌥V): what you copied, one row of actions, and the result streaming in.
public struct ClipboardAIView: View {
    let state: ClipboardState
    let actions: ClipboardActions
    @State private var unchecked: Set<Int> = []
    @State private var query: String
    @FocusState private var searchFocused: Bool

    public static let width: CGFloat = 600

    public init(state: ClipboardState, actions: ClipboardActions) {
        self.state = state
        self.actions = actions
        _query = State(initialValue: state.query)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            if state.history.isEmpty {
                Text(state.blocked ?? (state.query.isEmpty ? "Copy some text (⌘C) and it shows up here." : "No copies match “\(state.query)”."))
                    .font(.system(size: 12.5)).foregroundStyle(.secondary)
                    .padding(14)
            } else {
                historyList
                if state.source != nil {
                    Divider()
                    if state.availability.isAvailable {
                        actionBar
                        if state.action != nil {
                            Divider()
                            result
                        }
                    } else {
                        AIErrorLine(message: state.availability.message).padding(14)
                    }
                }
            }
            Divider()
            footer
        }
        .frame(width: Self.width)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
        .onExitCommand(perform: actions.close)
        .onChange(of: state.output) { unchecked = [] }
        .onChange(of: state.query) { query = state.query }
        .onAppear { searchFocused = true }
        .animation(.easeOut(duration: 0.16), value: state.phase)
    }

    // MARK: Regions

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "doc.on.clipboard")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.batonWell))
                .symbolEffect(.pulse, isActive: state.phase.isWorking)
                .accessibilityHidden(true)
            TextField("Search what you copied…", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 16))
                .focused($searchFocused)
                .onChange(of: query) { actions.setQuery(query) }
                .onSubmit(actions.paste)
                .onKeyPress(.downArrow) { move(1) }
                .onKeyPress(.upArrow) { move(-1) }
                .accessibilityLabel("Search clipboard history")
            OnDeviceBadge()
            Button(action: actions.close) {
                Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(Color.batonWell))
            }
            .buttonStyle(.plain)
            .help("Close (Esc)")
            .accessibilityLabel("Close")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private func move(_ step: Int) -> KeyPress.Result {
        guard !state.history.isEmpty else { return .ignored }
        let i = state.history.firstIndex { $0.id == state.selectedID } ?? -1
        let next = min(max(i + step, 0), state.history.count - 1)
        actions.select(state.history[next].id)
        return .handled
    }

    private var historyList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(state.history.prefix(50).enumerated()), id: \.element.id) { i, entry in
                        HistoryRow(entry: entry, index: i, selected: entry.id == state.selectedID, now: Date(),
                                   select: { actions.select(entry.id) }, paste: {
                                       actions.select(entry.id)
                                       actions.paste()
                                   }, remove: { actions.remove(entry.id) })
                            .id(entry.id)
                    }
                }
                .padding(6)
            }
            .frame(maxHeight: state.action == nil ? 300 : 150)
            .fixedSize(horizontal: false, vertical: true)
            .onChange(of: state.selectedID) { _, id in
                if let id { withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(id) } }
            }
        }
    }

    private var otherLanguages: [String] {
        ["English", "Spanish", "French", "German", "Portuguese", "Italian", "Japanese", "Chinese"]
            .filter { $0 != state.source?.language }
    }

    private var actionBar: some View {
        HStack(spacing: 6) {
            Menu {
                ForEach(ClipTone.allCases) { tone in
                    Button(tone.label) { actions.run(.rewrite(tone)) }
                }
            } label: {
                Label("Rewrite", systemImage: "pencil.line")
            }
            .menuStyle(.button)
            .buttonStyle(PillButtonStyle(suggested: isSuggested { if case .rewrite = $0 { true } else { false } }))
            .fixedSize()
            .help("Shorter, more formal, friendlier, or fix grammar")
            chip(.summarize, key: "1")
            chip(.todos, key: "2")
            chip(.table, key: "3")
            chip(.explain, key: "4")
            chip(.reply, key: "5")
            Menu {
                ForEach(otherLanguages, id: \.self) { lang in
                    Button(lang) { actions.run(.translate(to: lang)) }
                }
            } label: {
                Label("Translate", systemImage: "character.bubble")
            } primaryAction: {
                actions.run(.translate(to: state.source?.language == state.userLanguage ? "Spanish" : state.userLanguage))
            }
            .menuStyle(.button)
            .buttonStyle(PillButtonStyle())
            .fixedSize()
            .help(state.source?.language.map { $0 != state.userLanguage ? "Translate this \($0) to \(state.userLanguage)" : "Translate" }
                  ?? "Translate")
        }
        .disabled(state.phase.isWorking)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func isSuggested(_ match: (ClipAction) -> Bool) -> Bool { state.suggestions.contains(where: match) }

    private func chip(_ action: ClipAction, key: KeyEquivalent) -> some View {
        let suggested = state.suggestions.contains(action)
        let selected = state.action == action
        return Button { actions.run(action) } label: {
            Label(action.label, systemImage: action.symbol)
        }
        .buttonStyle(PillButtonStyle(selected: selected, suggested: suggested && !selected))
        .fixedSize()
        .keyboardShortcut(key, modifiers: .command)
        .help(suggested ? "Suggested for this text (⌘\(String(key.character)))" : "⌘\(String(key.character))")
    }

    @ViewBuilder private var result: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let action = state.action {
                HStack(spacing: 6) {
                    Image(systemName: action.symbol).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.secondary)
                    Text(action.label).font(.system(size: 12, weight: .semibold))
                    if state.phase.isWorking {
                        ProgressView().controlSize(.mini)
                    }
                }
            }
            switch state.phase {
            case .failed(let message):
                AIErrorLine(message: message)
            case .streaming where state.output.isEmpty:
                SkeletonLines(caption: "Writing on your Mac…")
            default:
                if let rows = state.table, state.phase == .done {
                    TablePreview(rows: rows)
                } else if !state.todos.isEmpty {
                    todoList
                } else {
                    ScrollView {
                        Text(state.output)
                            .font(.system(size: 13))
                            .lineSpacing(2)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 280)
                    .fixedSize(horizontal: false, vertical: true)
                    .shimmer(state.phase.isWorking)
                }
            }
            if !state.missing.isEmpty, state.phase == .done {
                Label("Check this: the result doesn't include \(state.missing.prefix(4).joined(separator: ", ")) from the original.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(Color.batonDanger)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var todoList: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(state.todos.enumerated()), id: \.offset) { i, todo in
                Toggle(isOn: Binding(get: { !unchecked.contains(i) },
                                     set: { if $0 { unchecked.remove(i) } else { unchecked.insert(i) } })) {
                    Text(todo).fixedSize(horizontal: false, vertical: true)
                }
                .toggleStyle(.checkbox)
            }
        }
        .textSelection(.enabled)
    }

    private var checkedTodos: [String] {
        state.todos.enumerated().filter { !unchecked.contains($0.offset) }.map(\.element)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Group {
                if let note = state.note {
                    Text(note)
                } else {
                    Text("\(state.history.count) cop\(state.history.count == 1 ? "y" : "ies") · kept in memory until Baton quits")
                }
            }
            .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
            if state.note == nil, !state.history.isEmpty {
                Button("Clear", action: actions.clearHistory)
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.batonAccent)
                    .help("Forget every copy Baton has kept")
            }
            Spacer()
            if state.hasResult {
                Button("Regenerate", action: actions.regenerate)
                    .keyboardShortcut("r", modifiers: .command)
                if !state.todos.isEmpty {
                    Button("Add \(checkedTodos.count) to Reminders") { actions.addReminders(checkedTodos) }
                        .disabled(checkedTodos.isEmpty)
                        .help("Adds the checked items to your Reminders list")
                }
                Button(state.table != nil ? "Copy as table" : "Copy", action: actions.copy)
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                    .help(state.table != nil ? "Copies tab-separated cells: paste into Numbers, Sheets or Excel (⇧⌘C)" : "⇧⌘C")
            }
            if state.selected != nil {
                Button(pasteTitle, action: actions.paste)
                    .buttonStyle(PillButtonStyle(prominent: true))
                    // ⏎ comes from the search field's onSubmit (it has focus), so no second shortcut here.
                    .help(state.canPaste ? "Paste where you were (⏎)" : "Put it on the clipboard; press ⌘V where you want it (⏎)")
            }
        }
        .buttonStyle(PillButtonStyle())
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var pasteTitle: String {
        let what = state.hasResult ? "Paste result" : "Paste"
        return state.pasteTarget.map { "\(what) into \($0)" } ?? what
    }
}

/// One copy in the list: kind icon, the text (3 lines when selected), app and age, and ⌘1–9 to paste it.
private struct HistoryRow: View {
    let entry: ClipEntry
    let index: Int
    let selected: Bool
    let now: Date
    let select: () -> Void
    let paste: () -> Void
    let remove: () -> Void
    @State private var hovering = false

    private var symbol: String {
        switch entry.kind {
        case .link: "link"
        case .email: "envelope"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .number: "number"
        case .text: "text.alignleft"
        }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(selected ? Color.batonAccent : .secondary)
                .frame(width: 16)
            Text(entry.text.trimmingCharacters(in: .whitespacesAndNewlines))
                .font(entry.kind == .code ? .system(size: 12.5).monospaced() : .system(size: 13))
                .lineLimit(selected ? 3 : 1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text([entry.app, RelativeAge.compact(from: entry.date, to: now)].compactMap { $0 }.joined(separator: " · "))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
            if hovering {
                Button(action: remove) { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                    .buttonStyle(.borderless)
                    .help("Forget this copy")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(selected ? Color.batonAccent.opacity(0.1) : Color.primary.opacity(hovering ? 0.05 : 0)))
        .animation(.easeOut(duration: 0.12), value: hovering)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(count: 2, perform: paste)
        .onTapGesture(perform: select)
        .help("Click to select · double-click to paste")
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
        .accessibilityAction(named: "Paste", paste)
    }
}

/// The table result, as a grid you can read before copying.
private struct TablePreview: View {
    let rows: [[String]]
    var body: some View {
        let columns = rows.map(\.count).max() ?? 0
        ScrollView([.vertical, .horizontal]) {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                ForEach(Array(rows.enumerated()), id: \.offset) { r, row in
                    GridRow {
                        ForEach(0..<columns, id: \.self) { c in
                            Text(c < row.count ? row[c] : "")
                                .font(.system(size: 12.5, weight: r == 0 ? .semibold : .regular))
                                .lineLimit(2)
                        }
                    }
                    if r == 0 { Divider() }
                }
            }
            .textSelection(.enabled)
            .padding(10)
        }
        .frame(maxHeight: 260)
        .fixedSize(horizontal: false, vertical: true)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.batonWell))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.batonHairline))
    }
}
