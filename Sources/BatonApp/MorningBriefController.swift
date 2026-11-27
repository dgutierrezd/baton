import AppKit
import BatonCore
import BatonUI
import CoreGraphics
import SwiftUI

/// The morning brief. Due once a day after your morning hour, it waits until you're at the Mac (screen unlocked,
/// recent input; right after login counts), then opens in the middle of the screen and takes focus, even during
/// flow, until you close it (Esc, ✕ or Open Baton). It only counts as shown once it's on screen; a copy goes to
/// Notification Center at the same moment.
@MainActor
final class MorningBriefController {
    static let shared = MorningBriefController()
    weak var model: BatonModel?
    private var panel: AskWindow?
    private var observers: [NSObjectProtocol] = []

    /// Checks again whenever you come back: unlock, wake, switching back to your user.
    func start() {
        guard observers.isEmpty else { return }
        let check: @Sendable (Notification) -> Void = { _ in
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(3))   // let the desktop settle after unlocking
                MorningBriefController.shared.showIfDue()
            }
        }
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification,
                     NSWorkspace.screensDidWakeNotification] {
            observers.append(ws.addObserver(forName: name, object: nil, queue: .main, using: check))
        }
        observers.append(DistributedNotificationCenter.default()
            .addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main, using: check))
    }

    /// Called after each refresh and when you come back. Needs a loaded plan, so the brief is never empty by mistake.
    func showIfDue() {
        guard let model, model.lastRefresh != nil, panel?.isVisible != true else { return }
        let now = Date()
        guard MorningBrief.isDue(now: now, hour: Pref.morningHourValue,
                                 lastShownDay: Pref.defaults.string(forKey: Pref.lastBriefDay),
                                 idle: Self.idleSeconds, screenLocked: Self.screenLocked) else { return }
        Pref.defaults.set(MorningBrief.dayKey(now), forKey: Pref.lastBriefDay)
        show()
        model.sendMorningBriefNotification()
    }

    /// Shows it now, whatever the time (`baton://brief`, Settings → Show now). Gathers yesterday's standup first
    /// (one Jira search), so the brief opens complete rather than filling in.
    func show() {
        guard let model else { return }
        Task {
            let state = await Self.state(model)
            present(state, model: model)
        }
    }

    static func state(_ model: BatonModel) async -> MorningBriefState {
        let now = Date()
        let plan = model.plan
        let claude = Array(ClaudeSessions.shared.byKey.values).filter { $0.phase != .ended }.sorted { $0.key < $1.key }
        let since = Standup.previousWorkdayStart(before: now)
        let standup = await model.buildStandup()
        let flow = FlowController.shared.sessions
        return MorningBriefState(
            date: now, loaded: model.lastRefresh != nil, summary: plan.summary,
            groups: plan.attention(claude: claude).groups,
            sinceLabel: Standup.sinceLabel(since, now: now), yesterday: standup?.facts.recap ?? [],
            needsYou: plan.now, promises: plan.promises.compactMap(\.promise), claude: claude, tickets: plan.later, waiting: plan.waiting,
            focusMinutes: FlowStats.todayMinutes(flow, now: since),
            bestHours: FlowStats.bestHours(flow, now: now).map(FlowStats.hoursLabel), next: plan.next)
    }

    private func present(_ state: MorningBriefState, model: BatonModel) {
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let view = MorningBriefView(state: state, actions: MorningBriefActions(
            open: { [weak self] in
                self?.dismiss()
                StatusItem.click()
            },
            copyStandup: { Task { await model.copyStandupFromNotification() } },
            dismiss: { [weak self] in self?.dismiss() }),
            maxBodyHeight: visible.height * 0.78 - 200)
            .padding(12)   // room for the shadow
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        let panel = self.panel ?? makePanel()
        self.panel = panel
        panel.contentView = host
        // Centred on the screen you're using (the one with the mouse), a little above the middle.
        let end = NSRect(x: visible.midX - size.width / 2, y: min(visible.midY - size.height / 2 + visible.height * 0.04, visible.maxY - size.height),
                         width: size.width, height: size.height)
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.setFrame(reduceMotion ? end : end.insetBy(dx: size.width * 0.03, dy: size.height * 0.03), display: false)
        panel.alphaValue = 0
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.3
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
            panel.animator().setFrame(end, display: true)
            panel.animator().alphaValue = 1
        }
        NSAccessibility.post(element: panel, notification: .announcementRequested,
                             userInfo: [.announcement: "Morning brief. " + state.summary,
                                        .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    func dismiss() {
        guard let panel, panel.isVisible else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.2
            panel.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated { panel.orderOut(nil) }
        })
    }

    private func makePanel() -> AskWindow {
        // Takes the keyboard: Esc closes, ⏎ opens Baton.
        let panel = AskWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        panel.onCancel = { [weak self] in self?.dismiss() }
        panel.isFloatingPanel = true
        panel.level = .modalPanel
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.setAccessibilityLabel("Morning brief")
        return panel
    }

    // MARK: Are you here?

    static var idleSeconds: TimeInterval {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }

    static var screenLocked: Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return (session["CGSSessionScreenIsLocked"] as? Bool) == true || (session["kCGSSessionOnConsoleKey"] as? Bool) == false
    }
}
