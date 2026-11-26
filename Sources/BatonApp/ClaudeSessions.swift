import AppKit
import BatonCore
import Foundation
import Observation
import UserNotifications

/// Watches the Claude Code sessions Baton opened (status/<TICKET>/ event files written by their hooks) and
/// publishes each ticket's status for the popover. Notifies when a session starts waiting on you.
@MainActor
@Observable
final class ClaudeSessions {
    static let shared = ClaudeSessions()

    private(set) var byKey: [String: ClaudeSessionStatus] = [:]
    @ObservationIgnored private var timer: Timer?

    static var root: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Baton/claude", isDirectory: true)
    }
    static var statusRoot: URL { root.appendingPathComponent("status", isDirectory: true) }
    /// The `--settings` file with Baton's hooks; rewritten at each Start.
    static var hooksFile: URL { root.appendingPathComponent("hooks.json") }

    /// Writes the hooks file Start passes to `claude --settings`.
    static func writeHooks() throws {
        try FileManager.default.createDirectory(at: statusRoot, withIntermediateDirectories: true)
        try ClaudeSession.hooksSettings(statusRoot: statusRoot.path).write(to: hooksFile, atomically: true, encoding: .utf8)
    }

    func start() {
        guard timer == nil else { return }
        poll()
        let t = Timer(timeInterval: 2, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.poll() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func poll() {
        let fm = FileManager.default
        guard let dirs = try? fm.contentsOfDirectory(at: Self.statusRoot, includingPropertiesForKeys: nil) else {
            if !byKey.isEmpty { byKey = [:] }
            return
        }
        var next: [String: ClaudeSessionStatus] = [:]
        for dir in dirs where dir.hasDirectoryPath {
            let key = dir.lastPathComponent
            let files = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            let events = files.compactMap { url -> ClaudeEvent? in
                guard let data = try? Data(contentsOf: url) else { return nil }
                let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return ClaudeEvent.parse(data, date: date)
            }
            .sorted { $0.date == $1.date ? $0.name == "BatonLaunched" : $0.date < $1.date }
            guard let status = ClaudeSession.status(key: key, events: events) else { continue }
            // A closed session stays visible for a few hours, then its folder goes.
            if status.phase == .ended, status.since < Date().addingTimeInterval(-6 * 3_600) {
                try? fm.removeItem(at: dir)
                continue
            }
            next[key] = status
        }
        for (key, status) in next where status.needsAttention && byKey[key]?.phase != status.phase && byKey[key] != nil {
            notify(status)
        }
        if next != byKey { byKey = next }
    }

    private func notify(_ status: ClaudeSessionStatus) {
        let content = UNMutableNotificationContent()
        content.title = "\(status.key) · Claude"
        content.body = status.label
        content.sound = .default
        let request = UNNotificationRequest(identifier: "claude-\(status.key)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    /// Brings Terminal forward (where the session runs).
    func openTerminal() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }
}
