import AppKit
import SwiftUI

/// Sizes the MenuBarExtra window to its SwiftUI content and keeps the top pinned under the menu bar.
///
/// MenuBarExtra(.window) only grows its window: after a section collapses the window keeps its
/// old height and the shorter content sits at the bottom, leaving an empty band under the menu
/// bar. This view lives in the content's `.background`, so its bounds always equal the content's
/// size; whenever that size changes (or the popover opens) it resizes the window to match and
/// moves it so the top edge stays where the system first placed it under the status item.
///
/// The resize happens in the same layout pass as the content's (not on the next run-loop turn): a window one
/// frame behind its content shows the content centred in the old size, so every change, and every frame of an
/// animated one, jumped by half the difference.
struct TopAnchor: NSViewRepresentable {
    func makeNSView(context: Context) -> AnchorView { AnchorView() }
    func updateNSView(_ nsView: AnchorView, context: Context) { nsView.scheduleFit() }

    final class AnchorView: NSView {
        // Touched only on the main thread; deinit just unregisters.
        nonisolated(unsafe) private var observers: [NSObjectProtocol] = []
        /// Top edge (AppKit y) the system chose the first time the popover opened on this screen.
        private var anchorTop: CGFloat?
        private var anchorScreen: NSScreen?
        private var fitScheduled = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let window else { return }
            observers.append(NotificationCenter.default.addObserver(
                forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.scheduleFit() }
            })
            scheduleFit()
        }

        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            fit()   // same pass: the window never shows a frame at the old size
        }

        /// For changes that don't resize this view (opening, becoming key): fit once after SwiftUI's layout pass.
        func scheduleFit() {
            guard !fitScheduled else { return }
            fitScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.fitScheduled = false
                self.fit()
            }
        }

        private func fit() {
            guard let window, let screen = window.screen ?? NSScreen.main else { return }
            let content = bounds.size
            guard content.width > 1, content.height > 1 else { return }

            let menuBarBottom = screen.visibleFrame.maxY
            if anchorTop == nil || anchorScreen != screen {
                anchorTop = min(window.frame.maxY, menuBarBottom)
                anchorScreen = screen
            }
            guard let top = anchorTop else { return }

            // Window frame for exactly the content size (the MenuBarExtra panel is borderless,
            // but frameRect(forContentRect:) keeps this correct if that ever changes).
            let size = window.frameRect(forContentRect: NSRect(origin: .zero, size: content)).size
            let target = NSRect(x: window.frame.minX, y: top - size.height, width: size.width, height: size.height)
            guard abs(target.height - window.frame.height) > 0.5 || abs(target.maxY - window.frame.maxY) > 0.5
                    || abs(target.width - window.frame.width) > 0.5 else { return }
            window.setFrame(target, display: true, animate: false)
        }

        deinit { observers.forEach(NotificationCenter.default.removeObserver) }
    }
}
