import BatonCore
import Foundation
import UserNotifications

/// Native notifications (needs the bundled app; a no-op under `swift run`).
@MainActor
final class Notifier {
    private let center: UNUserNotificationCenter?

    init() {
        guard Bundle.main.bundleIdentifier != nil else { center = nil; return }
        let c = UNUserNotificationCenter.current()
        c.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        center = c
    }

    func morningBrief(_ plan: Plan) {
        guard let center else { return }
        let content = UNMutableNotificationContent()
        content.title = "Good morning — here's your day"
        var lines = [plan.summary]
        if let first = plan.now.first { lines.append("First: \(first.title)") }
        content.body = lines.joined(separator: "\n")
        content.sound = .default
        center.add(UNNotificationRequest(identifier: "morning-brief", content: content, trigger: nil))
    }
}
