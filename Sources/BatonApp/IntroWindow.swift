import AppKit
import BatonUI
import SwiftUI

/// The launch window: the full intro the first time, a short splash after that (if on). It scales in at the
/// center of the screen, and when it's done it flies up into Baton's menu-bar icon, where the app lives.
@MainActor
final class IntroWindowController {
    static let shared = IntroWindowController()
    private var window: IntroWindow?

    /// At launch: the full intro until it's been seen once, then the splash (unless it's turned off).
    func showOnLaunch() {
        if !Pref.bool(Pref.introSeen, default: false) {
            show(.full)
        } else if Pref.bool(Pref.launchSplash, default: true) {
            show(.splash)
        }
    }

    func show(_ mode: IntroView.Mode) {
        window?.orderOut(nil)
        let size = mode == .full ? IntroView.size : IntroView.splashSize
        let host = NSHostingView(rootView: IntroView(mode: mode) { [weak self] in self?.finish(mode) })
        host.frame = NSRect(origin: .zero, size: size)
        let window = IntroWindow(contentRect: host.frame, styleMask: [.borderless, .fullSizeContentView], backing: .buffered, defer: false)
        window.contentView = host
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.level = .floating
        window.isMovableByWindowBackground = true
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.onCancel = { [weak self] in self?.finish(mode) }
        window.onClick = mode == .splash ? { [weak self] in self?.finish(mode) } : nil
        self.window = window

        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let target = NSRect(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2 + screen.height * 0.05,
                            width: size.width, height: size.height)
        window.setFrame(target.insetBy(dx: size.width * 0.04, dy: size.height * 0.04), display: false)
        window.alphaValue = 0
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.45
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
            window.animator().alphaValue = 1
            window.animator().setFrame(target, display: true)
        }
    }

    /// Shrinks the window into the menu-bar icon and fades it out.
    private func finish(_ mode: IntroView.Mode) {
        guard let window, window.isVisible else { return }
        self.window = nil
        if mode == .full { Pref.defaults.set(true, forKey: Pref.introSeen) }
        let icon = Self.statusItemFrame() ?? {
            let s = NSScreen.main?.frame ?? .zero
            return NSRect(x: s.maxX - 160, y: s.maxY - 24, width: 24, height: 22)
        }()
        let end = NSRect(x: icon.midX - 12, y: icon.midY - 8, width: 24, height: 16)
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.55
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.55, 0, 0.3, 1)
            window.animator().setFrame(end, display: true)
            window.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated {
                window.orderOut(nil)
                // First run: the intro hands off to the setup checklist (until it's been finished once).
                if mode == .full, !Pref.bool(Pref.setupDone, default: false) {
                    SetupChecklistController.shared.show()
                }
            }
        })
    }

    /// Where Baton's menu-bar item is on screen.
    private static func statusItemFrame() -> NSRect? {
        NSApp.windows
            .filter { $0.className.contains("StatusBarWindow") && $0.isVisible && $0.frame.width < 400 }
            .max { $0.frame.maxY < $1.frame.maxY }?
            .frame
    }
}

/// Borderless, but it takes the keyboard (⏎ for Get started, Esc to skip) and a click can skip the splash.
final class IntroWindow: NSWindow {
    var onCancel: (() -> Void)?
    var onClick: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        onClick?()
    }
}
