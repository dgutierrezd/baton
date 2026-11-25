import Foundation

/// Totals and summaries over stored flow sessions. Pure; the calendar is injectable for tests.
public enum FlowStats {
    /// Minutes in flow on `now`'s day (sessions crossing midnight count only their part of today).
    public static func todayMinutes(_ sessions: [FlowSession], now: Date, calendar: Calendar = .current) -> Int {
        let start = calendar.startOfDay(for: now)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return 0 }
        let seconds = sessions.reduce(0.0) { total, s in
            total + max(0, min(s.end, end).timeIntervalSince(max(s.start, start)))
        }
        return Int((seconds / 60).rounded())
    }

    /// "52 min", "1h 42m", "2h".
    public static func duration(minutes: Int) -> String {
        let m = max(0, minutes)
        if m < 60 { return "\(m) min" }
        return m % 60 == 0 ? "\(m / 60)h" : "\(m / 60)h \(m % 60)m"
    }

    /// The line shown when a session ends: "52 min in flow — your longest today".
    /// `others` are today's earlier sessions (not including `session`).
    public static func summary(_ session: FlowSession, others: [FlowSession], now: Date,
                               calendar: Calendar = .current) -> String {
        let head = "\(duration(minutes: session.minutes)) in flow"
        let today = others.filter { calendar.isDate($0.start, inSameDayAs: now) || calendar.isDate($0.end, inSameDayAs: now) }
        if today.isEmpty { return "\(head) — your first today" }
        if session.minutes > today.map(\.minutes).max() ?? 0 { return "\(head) — your longest today" }
        let total = todayMinutes(today + [session], now: now, calendar: calendar)
        return "\(head) · \(duration(minutes: total)) today"
    }

    /// The `width`-hour window of the day with the most flow over the last `days` days, or nil when there
    /// isn't enough history (under an hour in total) to say.
    public static func bestHours(_ sessions: [FlowSession], now: Date, days: Int = 14, width: Int = 2,
                                 calendar: Calendar = .current) -> ClosedRange<Int>? {
        guard let from = calendar.date(byAdding: .day, value: -days, to: now) else { return nil }
        var perHour = [Double](repeating: 0, count: 24)
        for s in sessions where s.end > from && s.start < now {
            // Walk the session hour by hour so a 9:40–11:10 session splits across 9, 10 and 11.
            var t = max(s.start, from)
            let end = min(s.end, now)
            while t < end {
                let hour = calendar.component(.hour, from: t)
                let nextHour = calendar.dateInterval(of: .hour, for: t)?.end ?? end
                let slice = min(nextHour, end)
                perHour[hour] += slice.timeIntervalSince(t)
                t = slice
            }
        }
        guard perHour.reduce(0, +) >= 3_600 else { return nil }
        var best = 0, bestTotal = -1.0
        for start in 0...(24 - width) {
            let total = perHour[start..<(start + width)].reduce(0, +)
            if total > bestTotal { best = start; bestTotal = total }
        }
        return best...(best + width)
    }

    /// "9–11am", "11am–1pm", "2–4pm", "12–2pm".
    public static func hoursLabel(_ range: ClosedRange<Int>) -> String {
        func hour(_ h: Int) -> (Int, String) {
            let h24 = h % 24
            let h12 = h24 % 12 == 0 ? 12 : h24 % 12
            return (h12, h24 < 12 ? "am" : "pm")
        }
        let (a, aSuffix) = hour(range.lowerBound), (b, bSuffix) = hour(range.upperBound)
        return aSuffix == bSuffix ? "\(a)–\(b)\(bSuffix)" : "\(a)\(aSuffix)–\(b)\(bSuffix)"
    }

    /// "0:12": the menu-bar timer (hours:minutes).
    public static func clock(from start: Date, to now: Date) -> String {
        let m = max(0, Int(now.timeIntervalSince(start) / 60))
        return "\(m / 60):" + String(format: "%02d", m % 60)
    }
}

/// Sessions on disk: `~/Library/Application Support/Baton/Flow/sessions.json`. Only times, the app's
/// bundle id and minutes are stored.
public final class FlowSessionStore: @unchecked Sendable {
    public let url: URL
    /// Older sessions are dropped on save.
    public static let keepDays = 60
    /// Shorter sessions (a mis-click on Start) aren't worth keeping.
    public static let minimumMinutes = 1

    public init(directory: URL? = nil) {
        let dir = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Baton/Flow", isDirectory: true)
        url = dir.appendingPathComponent("sessions.json")
    }

    public func load() -> [FlowSession] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([FlowSession].self, from: data)) ?? []
    }

    /// Appends `session` (if long enough), prunes old ones, saves, and returns the new list.
    @discardableResult
    public func append(_ session: FlowSession, now: Date = Date()) -> [FlowSession] {
        var all = load()
        if session.minutes >= Self.minimumMinutes { all.append(session) }
        let cutoff = now.addingTimeInterval(-Double(Self.keepDays) * 86_400)
        all.removeAll { $0.end < cutoff }
        all.sort { $0.start < $1.start }
        save(all)
        return all
    }

    func save(_ sessions: [FlowSession]) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(sessions) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}
