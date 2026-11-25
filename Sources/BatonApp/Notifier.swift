import BatonCore
import Foundation
import UserNotifications

/// Native notifications (needs the bundled app; a no-op under `swift run`).
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    private let center: UNUserNotificationCenter?
    /// The morning brief's "Copy standup" button (copies to the clipboard; nothing is sent).
    var onCopyStandup: (() -> Void)?

    /// Flow guard: while true, Baton's own notifications wait here and arrive together when flow ends.
    static var holding = false
    private static var held: [UNNotificationRequest] = []

    static func releaseHeld() {
        let requests = held
        held = []
        guard Bundle.main.bundleIdentifier != nil else { return }
        for request in requests { UNUserNotificationCenter.current().add(request) }
    }

    /// Delivers now, or holds it (latest per identifier) during flow.
    private func deliver(_ request: UNNotificationRequest) {
        guard Self.holding else { center?.add(request); return }
        Self.held.removeAll { $0.identifier == request.identifier }
        Self.held.append(request)
    }

    nonisolated static let briefCategory = "morning-brief"
    nonisolated static let copyStandupAction = "copy-standup"

    override init() {
        guard Bundle.main.bundleIdentifier != nil else { center = nil; super.init(); return }
        let c = UNUserNotificationCenter.current()
        center = c
        super.init()
        c.delegate = self
        c.setNotificationCategories([UNNotificationCategory(
            identifier: Self.briefCategory,
            actions: [UNNotificationAction(identifier: Self.copyStandupAction, title: "Copy standup")],
            intentIdentifiers: [])])
        c.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func morningBrief(_ plan: Plan) {
        guard center != nil else { return }
        let content = UNMutableNotificationContent()
        content.title = "Good morning — here's your day"
        var lines = [plan.summary]
        if let first = plan.now.first { lines.append("First: \(first.title)") }
        content.body = lines.joined(separator: "\n")
        content.sound = .default
        content.categoryIdentifier = Self.briefCategory
        deliver(UNNotificationRequest(identifier: "morning-brief", content: content, trigger: nil))
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == Self.copyStandupAction else { return }
        await MainActor.run { self.onCopyStandup?() }
    }
}
