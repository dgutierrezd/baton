import AppKit
import BatonCore
import BatonUI
import SwiftUI

/// Baton's menu-bar item, found through its window (MenuBarExtra doesn't expose its NSStatusItem).
enum StatusItem {
    /// Where the icon is on screen.
    static func frame() -> NSRect? { window()?.frame }

    /// Opens the popover, as if you clicked the icon.
    static func click() {
        guard let content = window()?.contentView else { return }
        func button(in view: NSView) -> NSButton? {
            if let b = view as? NSButton { return b }
            return view.subviews.lazy.compactMap(button(in:)).first
        }
        button(in: content)?.performClick(nil)
    }

    /// Where a card of `size` goes: centred under the icon, kept on screen.
    static func cardFrame(size: NSSize) -> NSRect? {
        let anchor = frame()
        let screen = NSScreen.screens.first { anchor.map(NSRect.intersects($0.frame)) ?? false } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return nil }
        let x = min(max((anchor?.midX ?? visible.maxX - size.width / 2) - size.width / 2, visible.minX + 4),
                    visible.maxX - size.width - 4)
        let top = (anchor?.minY ?? visible.maxY) - 2
        return NSRect(x: x, y: top - size.height, width: size.width, height: size.height)
    }

    private static func window() -> NSWindow? {
        NSApp.windows
            .filter { $0.className.contains("StatusBarWindow") && $0.isVisible && $0.frame.width < 400 }
            .max { $0.frame.maxY < $1.frame.maxY }
    }
}

/// "Something new": a card that slides down from the menu-bar icon for a few seconds when a refresh brings a
/// PR that's ready or broke, a review request, a ticket assigned to you or a Slack message. Never takes focus.
/// During flow the cards wait and arrive together when it ends (like Baton's notifications).
@MainActor
final class NewsPopup {
    static let shared = NewsPopup()

    private var panel: NSPanel?
    private var shown: [PlanNews] = []
    private var held: [PlanNews] = []
    private var hideTask: Task<Void, Never>?
    private var hovering = false
    static let visibleFor: Duration = .seconds(7)

    func show(_ news: [PlanNews]) {
        guard !news.isEmpty else { return }
        if Notifier.holding {
            held.append(contentsOf: news)
            return
        }
        // Still on screen: the new items go on top of what's there.
        let current = panel?.isVisible == true ? shown : []
        shown = news + current.filter { old in !news.contains { $0.id == old.id } }
        present()
    }

    /// A sample card (Settings → Show example, or `open baton://demo/news`): shows how it looks without waiting
    /// for real news. Ignores flow and the on/off setting.
    func showDemo() {
        shown = [
            PlanNews(kind: .needsFix, id: "demo:fix", headline: "Checks failing",
                     detail: "Example: refactor the billing service (a PR of yours broke)"),
            PlanNews(kind: .readyToMerge, id: "demo:merge", headline: "Ready to merge",
                     detail: "Example: approved and every check passed"),
            PlanNews(kind: .review, id: "demo:review", headline: "Review requested by ana",
                     detail: "Example: feat: export reports as CSV"),
            PlanNews(kind: .slack, id: "demo:slack", headline: "Priya · DM",
                     detail: "Example: Could you look at the rollout plan before 3?"),
            PlanNews(kind: .assigned, id: "demo:jira", headline: "Assigned to you",
                     detail: "Example: QL-1234 Paginate the audit log"),
        ]
        present()
    }

    /// Flow ended: everything that arrived meanwhile, in one card.
    func releaseHeld() {
        let news = held
        held = []
        show(news)
    }

    private func present() {
        let root = NewsPopupView(news: shown, open: { [weak self] in self?.openBaton() }, dismiss: { [weak self] in self?.hide() })
            .onHover { [weak self] in self?.hovering = $0; if !$0 { self?.scheduleHide(after: .seconds(2)) } }
            .padding(10)   // room for the shadow
        let host = NSHostingView(rootView: root)
        let size = host.fittingSize
        let panel = self.panel ?? makePanel()
        self.panel = panel
        panel.contentView = host

        guard let end = StatusItem.cardFrame(size: size) else { return }

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !panel.isVisible {
            panel.setFrame(reduceMotion ? end : end.offsetBy(dx: 0, dy: 10), display: false)
            panel.alphaValue = 0
            panel.orderFrontRegardless()
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.28
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
            panel.animator().setFrame(end, display: true)
            panel.animator().alphaValue = 1
        }
        NSAccessibility.post(element: panel, notification: .announcementRequested,
                             userInfo: [.announcement: shown.map { "\($0.headline): \($0.detail)" }.joined(separator: ". "),
                                        .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        scheduleHide(after: Self.visibleFor)
    }

    private func scheduleHide(after delay: Duration) {
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, !Task.isCancelled else { return }
            if self.hovering { return }   // leaving the card schedules it again
            self.hide()
        }
    }

    func hide() {
        hideTask?.cancel()
        guard let panel, panel.isVisible else { return }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.22
            panel.animator().alphaValue = 0
            if !reduceMotion { panel.animator().setFrame(panel.frame.offsetBy(dx: 0, dy: 6), display: true) }
        }, completionHandler: {
            MainActor.assumeIsolated {
                panel.orderOut(nil)
                self.shown = []
                self.hovering = false
            }
        })
    }

    private func openBaton() {
        hide()
        StatusItem.click()
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.setAccessibilityLabel("New in Baton")
        return panel
    }
}
