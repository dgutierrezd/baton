import AppKit
import BatonCore
import BatonUI
import CoreGraphics
import Foundation
import Observation
import UserNotifications

/// Flow guard: feeds idle time, app switches and lock/sleep into `FlowDetector`, and on start/end fades
/// music, holds Baton's notifications, runs your Shortcuts and records the session. Needs no permissions.
@MainActor
@Observable
final class FlowController {
    static let shared = FlowController()

    private(set) var state = FlowState()
    private(set) var now = Date()
    private(set) var sessions: [FlowSession] = []
    private(set) var summary: (text: String, at: Date)?
    private(set) var musicNote: String?
    private(set) var shortcutError: String?
    /// Mirrors the settings so the row redraws when they change.
    private(set) var settings = FlowSettings.read(.standard)

    @ObservationIgnored private let store = FlowSessionStore()
    @ObservationIgnored private let music = FlowMusic()
    @ObservationIgnored private var poll: Task<Void, Never>?
    @ObservationIgnored private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    static let pollEvery: Duration = .seconds(15)
    /// The end-of-flow summary stays in the popover this long.
    static let summaryFor: TimeInterval = 20 * 60

    private init() {
        music.onNote = { [weak self] in self?.musicNote = $0 }
    }

    func start() {
        guard poll == nil else { return }
        sessions = store.load()
        if let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier { send(.appActivated(front)) }
        observe()
        poll = Task { [weak self] in
            while !Task.isCancelled {
                self?.tick()
                try? await Task.sleep(for: Self.pollEvery)
            }
        }
    }

    // MARK: Actions (popover + settings)

    func startFlow(_ duration: TimeInterval?) { send(.manualStart(duration: duration)) }
    func stopFlow() { send(.manualStop) }

    func toggleMusic() {
        Pref.defaults.set(!settings.musicOn, forKey: FlowSettings.Key.musicOn)
        settingsChanged()
    }

    func setVolume(_ volume: Double) {
        Pref.defaults.set(volume, forKey: FlowSettings.Key.volume)
        settings = FlowSettings.read(Pref.defaults)
        music.setVolume(settings.volume)
    }

    func dismissSummary() { summary = nil }

    /// Re-reads settings; called by the Settings section and the popover toggles.
    func settingsChanged() {
        settings = FlowSettings.read(Pref.defaults)
        if settings.mode == .off, state.inFlow, state.active?.manual == false { stopFlow() }
        guard state.inFlow else { return }
        if settings.musicOn { playMusic() } else { music.stop() }
    }

    // MARK: Popover / menu bar

    /// "● 0:12" next to Baton's icon while in flow.
    var menuBarText: String? {
        guard let flow = state.active else { return nil }
        return "● " + FlowStats.clock(from: flow.start, to: now)
    }

    var row: FlowRowModel {
        let phase: FlowRowState.Phase
        if let flow = state.active {
            phase = .inFlow(start: flow.start, plannedEnd: flow.plannedEnd)
        } else {
            phase = settings.mode == .off ? .off : .ready(settings.mode)
        }
        let recent = summary.flatMap { now.timeIntervalSince($0.at) < Self.summaryFor ? $0.text : nil }
        return FlowRowModel(
            state: FlowRowState(phase: phase, now: now, todayMinutes: todayMinutes,
                                startAfterMinutes: settings.startAfterMinutes, summary: state.inFlow ? nil : recent,
                                musicOn: settings.musicOn, volume: settings.volume,
                                musicNote: state.inFlow ? musicNote : nil),
            actions: FlowActions(start: { [weak self] in self?.startFlow($0) },
                                 stop: { [weak self] in self?.stopFlow() },
                                 toggleMusic: { [weak self] in self?.toggleMusic() },
                                 setVolume: { [weak self] in self?.setVolume($0) },
                                 dismissSummary: { [weak self] in self?.dismissSummary() }))
    }

    /// Finished sessions today plus the one in progress.
    var todayMinutes: Int {
        var all = sessions
        if let flow = state.active { all.append(FlowSession(start: flow.start, end: now, app: flow.app)) }
        return FlowStats.todayMinutes(all, now: now)
    }

    /// "9–11am" from the last 14 days, or nil without enough history.
    var bestHours: String? { FlowStats.bestHours(sessions, now: now).map(FlowStats.hoursLabel) }

    // MARK: Detection

    private func tick() {
        now = Date()
        settings = FlowSettings.read(Pref.defaults)
        // Seconds since the last keyboard/mouse/trackpad event in this login session (no permission needed).
        let anyInput = CGEventType(rawValue: ~0)!
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
        send(.tick(idle: idle))
    }

    private func send(_ event: FlowEvent) {
        now = Date()
        let (next, change) = FlowDetector.reduce(state, event, now: now, config: settings.detectorConfig)
        state = next
        switch change {
        case .started(let flow)?: didStart(flow)
        case .ended(let session, let reason)?: didEnd(session, reason)
        case nil: break
        }
    }

    private func didStart(_ flow: ActiveFlow) {
        summary = nil
        musicNote = nil
        Notifier.holding = true
        if settings.musicOn { playMusic() }
        runShortcut(settings.startShortcut)
    }

    private func didEnd(_ session: FlowSession, _ reason: FlowEndReason) {
        music.stop()
        let today = sessions.filter { Calendar.current.isDate($0.start, inSameDayAs: session.end) }
        sessions = store.append(session)
        Notifier.holding = false
        Notifier.releaseHeld()
        NewsPopup.shared.releaseHeld()
        runShortcut(settings.endShortcut)
        guard session.minutes >= FlowSessionStore.minimumMinutes else { return }
        let text = FlowStats.summary(session, others: today, now: session.end)
        summary = (text, now)
        if settings.notifyOnEnd, session.minutes >= 5 { notifyEnded(text, reason) }
    }

    private func playMusic() {
        music.play(settings.musicSource, radioURL: FlowSettings.validRadioURL(settings.radioURL), volume: settings.volume)
    }

    private func notifyEnded(_ text: String, _ reason: FlowEndReason) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let content = UNMutableNotificationContent()
        content.title = "Flow ended"
        content.body = text + (reason == .timerDone ? ". Time for a short break." : "")
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "flow-ended", content: content, trigger: nil))
    }

    /// Runs a macOS Shortcut by name (e.g. one that turns a Focus on or off). Fire-and-forget.
    private func runShortcut(_ name: String) {
        guard let args = FlowSettings.shortcutArguments(name) else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
        process.arguments = args
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { p in
            let status = p.terminationStatus
            Task { @MainActor in
                FlowController.shared.shortcutError = status == 0 ? nil : "The shortcut “\(name)” didn't run (exit \(status))."
            }
        }
        do { try process.run() } catch { shortcutError = "Couldn't run Shortcuts: \(error.localizedDescription)" }
    }

    // MARK: System events

    private func observe() {
        let ws = NSWorkspace.shared.notificationCenter
        add(ws, NSWorkspace.didActivateApplicationNotification) { note in
            (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier.map { .appActivated($0) }
        }
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification,
                     NSWorkspace.screensDidSleepNotification] {
            add(ws, name) { _ in .suspend }
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification,
                     NSWorkspace.screensDidWakeNotification] {
            add(ws, name) { _ in .resume }
        }
        let dist = DistributedNotificationCenter.default()
        add(dist, Notification.Name("com.apple.screenIsLocked")) { _ in .suspend }
        add(dist, Notification.Name("com.apple.screenIsUnlocked")) { _ in .resume }
    }

    private func add(_ center: NotificationCenter, _ name: Notification.Name,
                     _ event: @escaping @Sendable (Notification) -> FlowEvent?) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { note in
            guard let e = event(note) else { return }
            MainActor.assumeIsolated { FlowController.shared.send(e) }
        }
        observers.append((center, token))
    }
}
