import Foundation

/// The morning brief: once a day, after your morning hour, the first time you're actually at the Mac.
public enum MorningBrief {
    /// Using the Mac: some keyboard/mouse input within this long.
    public static let presentIdle: TimeInterval = 120

    /// "2026-11-27": the key `lastShownDay` is compared against.
    public static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Show it now? Only past the hour, not already shown today, and only when you'd see it: screen unlocked
    /// and recent input. (Sending it while you're asleep or away is how a brief gets lost.)
    public static func isDue(now: Date, hour: Int, lastShownDay: String?, idle: TimeInterval, screenLocked: Bool,
                             calendar: Calendar = .current) -> Bool {
        calendar.component(.hour, from: now) >= hour
            && lastShownDay != dayKey(now, calendar: calendar)
            && !screenLocked
            && idle < presentIdle
    }

    /// "Good morning", "Good afternoon" — the brief can arrive late if you start late.
    public static func greeting(_ date: Date, calendar: Calendar = .current) -> String {
        switch calendar.component(.hour, from: date) {
        case ..<12: "Good morning"
        case 12..<18: "Good afternoon"
        default: "Good evening"
        }
    }
}
