import AppKit
import BatonCore
import BatonUI
import Carbon.HIToolbox
import Observation
import SwiftUI

/// The Ask Baton shortcut. The default (⌃⌥A, "Ask", next to ⌃⌥B for the Task window) avoids Spotlight (⌘Space),
/// input-source switching (⌃Space, ⌃⌥Space) and the launchers that usually take ⌥Space.
enum AskHotKey: String, CaseIterable, Identifiable {
    case controlOptionA, optionSpace, shiftCommandSpace, controlOptionK, off
    var id: String { rawValue }

    var label: String {
        switch self {
        case .controlOptionA: "⌃⌥A"
        case .optionSpace: "⌥Space"
        case .shiftCommandSpace: "⇧⌘Space"
        case .controlOptionK: "⌃⌥K"
        case .off: "Off"
        }
    }

    /// What Settings shows next to the shortcut.
    var note: String? {
        switch self {
        case .optionSpace: "Raycast, Alfred and ChatGPT often use this"
        default: nil
        }
    }

    var key: (code: Int, modifiers: Int)? {
        switch self {
        case .controlOptionA: (kVK_ANSI_A, controlKey | optionKey)
        case .optionSpace: (kVK_Space, optionKey)
        case .shiftCommandSpace: (kVK_Space, shiftKey | cmdKey)
        case .controlOptionK: (kVK_ANSI_K, controlKey | optionKey)
        case .off: nil
        }
    }
}

/// A Spotlight-like floating panel: centered near the top of the screen with the mouse, keyboard-first,
/// gone on Esc or when you click elsewhere.
@MainActor
@Observable
final class AskPanelController: NSObject, NSWindowDelegate {
    @ObservationIgnored private let ai: AIController
    @ObservationIgnored private let model: BatonModel
    @ObservationIgnored private var panel: AskWindow?
    @ObservationIgnored private var hotKey: GlobalHotKey?
    private(set) var hotKeyError: String?
    /// Where the panel's top edge stays while its content grows and shrinks.
    @ObservationIgnored private var top: CGFloat?
    @ObservationIgnored var openSettings: () -> Void = {}

    init(ai: AIController, model: BatonModel) {
        self.ai = ai
        self.model = model
        super.init()
        ai.askPanel = self
    }

    var isVisible: Bool { panel?.isVisible ?? false }

    func toggle() { isVisible ? close() : show() }

    func show() {
        guard Pref.aiEnabled(Pref.aiAsk) else { return }
        ai.resetAsk()
        let panel = self.panel ?? makePanel()
        self.panel = panel
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        if let visible = screen?.visibleFrame {
            panel.layoutIfNeeded()
            let size = panel.frame.size
            let topY = visible.maxY - visible.height * 0.2
            top = topY
            panel.setFrame(NSRect(x: visible.midX - size.width / 2, y: topY - size.height, width: size.width, height: size.height), display: false)
        }
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { $0.duration = 0.14; panel.animator().alphaValue = 1 }
    }

    func close() {
        ai.stopListening()
        guard let panel, panel.isVisible else { return }
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.1; panel.animator().alphaValue = 0 }, completionHandler: {
            MainActor.assumeIsolated { panel.orderOut(nil) }
        })
    }

    private func makePanel() -> AskWindow {
        let host = NSHostingController(rootView: AskScene(ai: ai, model: model, controller: self))
        host.sizingOptions = [.preferredContentSize]
        let panel = AskWindow(contentRect: NSRect(x: 0, y: 0, width: AskBatonView.width, height: 160),
                              styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: false)
        panel.contentViewController = host
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.delegate = self
        panel.onCancel = { [weak self] in self?.close() }
        panel.setAccessibilityLabel("Ask Baton")
        return panel
    }

    // Keep the top edge put as the content changes height.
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

    // Click elsewhere: hide (but not while a confirmation sheet is up).
    nonisolated func windowDidResignKey(_ notification: Notification) {
        MainActor.assumeIsolated { () -> Void in
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(120))
                guard let self, let panel = self.panel, panel.isVisible, !panel.isKeyWindow, panel.attachedSheet == nil,
                      NSApp.keyWindow?.sheetParent !== panel else { return }
                self.close()
            }
        }
    }

    // MARK: Hot key

    /// Registers the shortcut from Settings (or none). Failures show in Settings.
    func applyHotKeyPreference() {
        hotKey = nil
        hotKeyError = nil
        let choice = Pref.askHotKeyValue
        guard Pref.aiEnabled(Pref.aiAsk), let key = choice.key else { return }
        let hk = GlobalHotKey { [weak self] in self?.toggle() }
        let status = hk.register(keyCode: key.code, modifiers: key.modifiers)
        if status == 0 { hotKey = hk } else { hotKeyError = "Couldn't register \(choice.label) (error \(status)). Another app may be using it — pick another." }
    }
}

/// A borderless panel that can still take the keyboard.
final class AskWindow: NSPanel {
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

/// Maps the live AI controller into the value-driven `AskBatonView`.
private struct AskScene: View {
    let ai: AIController
    let model: BatonModel
    let controller: AskPanelController

    var body: some View {
        AskBatonView(
            state: ai.askState,
            actions: AskActions(
                submit: { ai.submitAsk($0) },
                setQuery: { ai.setAskQuery($0) },
                toggleMic: { ai.toggleMic() },
                confirm: { ai.confirmProposal($0) },
                send: { ai.sendProposal($0) },
                confirmAll: { ai.confirmAllProposals() },
                dismiss: { ai.dismissProposal($0) },
                copy: { text in
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                },
                close: { controller.close() },
                openSettings: {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Siri-Settings.extension")!)
                }),
            plan: model.planActions(openSettings: controller.openSettings, openTask: { model.task?.open($0) }))
        .padding(1)
    }
}
