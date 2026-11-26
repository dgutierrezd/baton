import AppKit
import ApplicationServices
import BatonCore
import BatonUI
import Carbon.HIToolbox
import EventKit
import Observation
import SwiftUI

/// The Clipboard shortcut. ⇧⌘V is "Paste and Match Style" in Mail, Pages, Slack and Google Docs; Baton takes it
/// over while it's chosen, so ⌃⌥V is offered too.
enum ClipboardHotKey: String, CaseIterable, Identifiable {
    case shiftCommandV, controlOptionV, off
    var id: String { rawValue }
    var label: String {
        switch self {
        case .shiftCommandV: "⇧⌘V"
        case .controlOptionV: "⌃⌥V"
        case .off: "Off"
        }
    }
    var note: String? { self == .shiftCommandV ? "replaces Paste and Match Style in some apps" : nil }
    var key: (code: Int, modifiers: Int)? {
        switch self {
        case .shiftCommandV: (kVK_ANSI_V, shiftKey | cmdKey)
        case .controlOptionV: (kVK_ANSI_V, controlKey | optionKey)
        case .off: nil
        }
    }
}

/// Clipboard (⇧⌘V): your recent copies plus AI actions on any of them: reads what you just copied, offers rewrite / summarize / to-dos / table / explain / reply /
/// translate, streams the result from the on-device model, and pastes it back where you were. Copies are saved on
/// this Mac for 30 days (`ClipHistoryStore`); password-manager copies and things that look like secrets are skipped.
@MainActor
@Observable
final class ClipboardPanelController: NSObject, NSWindowDelegate {
    private(set) var state = ClipboardState()
    private(set) var hotKeyError: String?

    @ObservationIgnored private let ai: AIController
    @ObservationIgnored private var panel: AskWindow?
    @ObservationIgnored private var hotKey: GlobalHotKey?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var top: CGFloat?
    /// The app you were in, for "Paste into …".
    @ObservationIgnored private var previousApp: NSRunningApplication?
    @ObservationIgnored private let store = ClipHistoryStore(file: ClipHistoryStore.defaultFile)
    @ObservationIgnored private lazy var history = ClipHistory(entries: store.load())
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var watcher: Timer?
    @ObservationIgnored private var lastChangeCount = NSPasteboard.general.changeCount

    var hotKeyLabel: String { Pref.clipboardHotKeyValue.label }

    init(ai: AIController) {
        self.ai = ai
        super.init()
        ai.clipboardPanel = self
    }

    // MARK: Watching copies

    /// Polls the pasteboard's change count (cheap; contents are read only when it changes).
    func startWatching() {
        watcher?.invalidate()
        guard Pref.aiEnabled(Pref.aiClipboard) else {
            history.clear()
            store.delete()
            return
        }
        capture()
        let timer = Timer(timeInterval: 0.6, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.captureIfChanged() }
        }
        RunLoop.main.add(timer, forMode: .common)
        watcher = timer
    }

    private func captureIfChanged() {
        let count = NSPasteboard.general.changeCount
        guard count != lastChangeCount else { return }
        lastChangeCount = count
        capture()
    }

    /// Adds what's on the clipboard now, unless it's private.
    private func capture() {
        let pb = NSPasteboard.general
        lastChangeCount = pb.changeCount
        let front = NSWorkspace.shared.frontmostApplication
        guard !(pb.types ?? []).contains(where: Self.concealedTypes.contains),
              !ClipboardAI.isPrivateApp(front?.bundleIdentifier),
              let text = pb.string(forType: .string), !ClipboardAI.looksSecret(text) else { return }
        let app = front?.bundleIdentifier == Bundle.main.bundleIdentifier ? "Baton" : front?.localizedName
        let before = history.entries.first?.id
        history.add(text, app: app)
        if history.entries.first?.id != before { save() }
        if isVisible { refreshList(keepSelection: true) }
    }

    var isVisible: Bool { panel?.isVisible ?? false }

    func toggle() { isVisible ? close() : show() }

    func show() {
        guard Pref.aiEnabled(Pref.aiClipboard) else { return }
        let front = NSWorkspace.shared.frontmostApplication
        if front?.bundleIdentifier != Bundle.main.bundleIdentifier { previousApp = front }
        load()
        let panel = self.panel ?? makePanel()
        self.panel = panel
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        if let visible = screen?.visibleFrame {
            panel.layoutIfNeeded()
            let size = panel.frame.size
            let topY = visible.maxY - visible.height * 0.18
            top = topY
            panel.setFrame(NSRect(x: visible.midX - size.width / 2, y: topY - size.height, width: size.width, height: size.height),
                           display: false)
        }
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { $0.duration = 0.14; panel.animator().alphaValue = 1 }
        // A copy in another language: translating is almost always what you want, so start right away.
        if case .translate? = state.suggestions.first { run(state.suggestions[0]) }
    }

    func close() {
        task?.cancel()
        guard let panel, panel.isVisible else { return }
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.1; panel.animator().alphaValue = 0 }, completionHandler: {
            MainActor.assumeIsolated { panel.orderOut(nil) }
        })
    }

    // MARK: Reading the clipboard

    /// Password managers mark their copies with these (nspasteboard.org).
    private static let concealedTypes = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType",
                                         "com.agilebits.onepassword"].map { NSPasteboard.PasteboardType($0) }

    private func load() {
        task?.cancel()
        capture()
        state = ClipboardState(userLanguage: ClipboardAI.userLanguage, canPaste: AXIsProcessTrusted(),
                               pasteTarget: previousApp?.localizedName, availability: ai.availability)
        if (NSPasteboard.general.types ?? []).contains(where: Self.concealedTypes.contains) {
            state.blocked = "Your last copy came from a password manager, so Baton didn't keep it."
        }
        refreshList(keepSelection: false)
    }

    private func refreshList(keepSelection: Bool) {
        history.prune()
        state.history = history.entries
        if keepSelection, let id = state.selectedID, state.history.contains(where: { $0.id == id }) { return }
        if let first = state.history.first { select(first.id) } else { select(nil) }
    }

    func select(_ id: UUID?) {
        guard id != state.selectedID || state.source == nil else { return }
        task?.cancel()
        state.selectedID = id
        state.action = nil
        state.phase = .idle
        state.output = ""
        state.missing = []
        state.note = nil
        guard let entry = state.history.first(where: { $0.id == id }) else {
            state.source = nil
            state.suggestions = []
            return
        }
        let source = ClipSource(text: entry.text, app: entry.app, language: ClipboardAI.language(of: entry.text))
        state.source = source
        state.suggestions = ClipboardAI.suggestions(for: source, userLanguage: state.userLanguage)
        if entry.text.count > ClipboardAI.maxInputChars {
            state.note = "Long copy: the on-device model reads the first \(ClipboardAI.maxInputChars.formatted()) characters."
        }
    }

    func remove(_ id: UUID) {
        history.remove(id)
        save()
        refreshList(keepSelection: true)
    }

    func clearHistory() {
        history.clear()
        save()
        refreshList(keepSelection: false)
    }

    /// Writes the history off the main thread, coalescing bursts of copies into one write.
    private func save() {
        saveTask?.cancel()
        let entries = history.entries, store = store
        saveTask = Task.detached(priority: .utility) {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            try? store.save(entries)
        }
    }

    // MARK: Actions

    func run(_ action: ClipAction, temperature: Double? = nil) {
        guard let source = state.source else { return }
        task?.cancel()
        state.action = action
        state.phase = .streaming
        state.output = ""
        state.missing = []
        let model = ai.model, translator = ai.translator
        task = Task { [weak self] in
            do {
                var output: String?
                if case .translate(let lang) = action, temperature == nil, let translator, let target = ClipboardAI.languageCode(lang) {
                    // Apple Translation first: dedicated and reliable. Regenerate goes to the model for a different take.
                    let from = ClipboardAI.sourceCode(of: source.text, translatingTo: lang)
                    output = try? await translator.translate(source.text, from: from, to: target)
                }
                if output == nil {
                    output = try await self?.generate(action, source: source, model: model, temperature: temperature)
                }
                guard let self, !Task.isCancelled else { return }
                self.state.output = output ?? ""
                self.state.phase = .done
                if action.keepsFacts { self.state.missing = ClipboardAI.missingFacts(source: source.text, output: self.state.output) }
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.state.phase = .failed(AIFailure.message(for: error))
            }
        }
    }

    /// Streams the model's answer into the panel. A translation gets a second try when the first attempt
    /// fails or comes back untranslated, so one bad roll of the small model doesn't leave you with nothing.
    private func generate(_ action: ClipAction, source: ClipSource, model: any TextGenerating,
                          temperature: Double?) async throws -> String {
        let attempts = if case .translate = action { 2 } else { 1 }
        var last = ""
        for attempt in 1...attempts {
            let prompt = ClipboardAI.prompt(action, source: source, temperature: attempt == 1 ? temperature : 0.6)
            do {
                last = ""
                for try await text in model.stream(prompt) {
                    try Task.checkCancellation()
                    last = ClipboardAI.clean(text)
                    state.output = last
                }
                guard attempt < attempts, case .translate(let lang) = action,
                      last.isEmpty || ClipboardAI.notTranslated(last, into: lang) else { return last }
            } catch {
                if error is CancellationError || Task.isCancelled || attempt == attempts { throw error }
            }
        }
        return last
    }

    func regenerate() {
        if let action = state.action { run(action, temperature: 0.9) }
    }

    /// What Copy and Paste put on the clipboard: the AI result when there is one (tables as tab-separated
    /// cells), else the selected copy itself.
    private var resultText: String {
        guard state.phase == .done, !state.output.isEmpty else { return state.selected?.text ?? "" }
        if state.action == .table, let rows = ClipboardAI.tableRows(state.output) { return ClipboardAI.tsv(rows) }
        return state.output
    }

    func copy() {
        put(resultText)
        state.note = state.action == .table ? "Copied as cells — paste into Numbers, Sheets or Excel." : "Copied."
    }

    func paste() {
        let text = resultText
        guard isVisible, !text.isEmpty else { return }
        put(text)
        close()
        guard AXIsProcessTrusted() else {
            // Asks once; until it's allowed, Paste just fills the clipboard.
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
            return
        }
        previousApp?.activate()
        Task {
            try? await Task.sleep(for: .milliseconds(180))
            let source = CGEventSource(stateID: .combinedSessionState)
            for down in [true, false] {
                let e = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: down)
                e?.flags = .maskCommand
                e?.post(tap: .cghidEventTap)
            }
        }
    }

    func addReminders(_ items: [String]) {
        guard !items.isEmpty else { return }
        Task {
            let store = EKEventStore()
            do {
                guard try await store.requestFullAccessToReminders() else {
                    state.note = "Baton can't add reminders: allow it in System Settings → Privacy & Security → Reminders."
                    return
                }
                guard let list = store.defaultCalendarForNewReminders() else {
                    state.note = "There's no default Reminders list to add to."
                    return
                }
                for item in items {
                    let r = EKReminder(eventStore: store)
                    r.title = item
                    r.calendar = list
                    if let app = state.source?.app { r.notes = "From text copied in \(app), via Baton." }
                    try store.save(r, commit: false)
                }
                try store.commit()
                state.note = "Added \(items.count) to \(list.title)."
            } catch {
                state.note = "Couldn't add to Reminders: \(error.localizedDescription)"
            }
        }
    }

    private func put(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    // MARK: Panel

    private func makePanel() -> AskWindow {
        let host = NSHostingController(rootView: ClipboardScene(controller: self))
        host.sizingOptions = [.preferredContentSize]
        let panel = AskWindow(contentRect: NSRect(x: 0, y: 0, width: ClipboardAIView.width, height: 200),
                              styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: false)
        panel.contentViewController = host
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.delegate = self
        panel.onCancel = { [weak self] in self?.close() }
        panel.setAccessibilityLabel("Clipboard AI")
        return panel
    }

    nonisolated func windowDidResize(_ notification: Notification) {
        MainActor.assumeIsolated {
            guard let panel, let top, abs(panel.frame.maxY - top) > 0.5 else { return }
            panel.setFrameTopLeftPoint(NSPoint(x: panel.frame.minX, y: top))
        }
    }

    nonisolated func windowDidMove(_ notification: Notification) {
        MainActor.assumeIsolated { () -> Void in
            if let panel { top = panel.frame.maxY }
        }
    }

    nonisolated func windowDidResignKey(_ notification: Notification) {
        MainActor.assumeIsolated { () -> Void in
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(120))
                guard let self, let panel = self.panel, panel.isVisible, !panel.isKeyWindow,
                      NSApp.keyWindow?.sheetParent !== panel else { return }
                self.close()
            }
        }
    }

    // MARK: Hot key

    func applyHotKeyPreference() {
        hotKey = nil
        hotKeyError = nil
        startWatching()
        let choice = Pref.clipboardHotKeyValue
        guard Pref.aiEnabled(Pref.aiClipboard), let key = choice.key else { return }
        let hk = GlobalHotKey { [weak self] in self?.toggle() }
        let status = hk.register(keyCode: key.code, modifiers: key.modifiers)
        if status == 0 { hotKey = hk } else { hotKeyError = "Couldn't register \(choice.label) (error \(status)). Another app may be using it — pick another." }
    }
}

private struct ClipboardScene: View {
    let controller: ClipboardPanelController
    var body: some View {
        ClipboardAIView(
            state: controller.state,
            actions: ClipboardActions(
                select: { controller.select($0) },
                remove: { controller.remove($0) },
                clearHistory: { controller.clearHistory() },
                run: { controller.run($0) },
                regenerate: { controller.regenerate() },
                copy: { controller.copy() },
                paste: { controller.paste() },
                addReminders: { controller.addReminders($0) },
                close: { controller.close() }))
        .padding(1)
    }
}
