import Foundation
import Testing
@testable import BatonCore

struct MorningBriefTests {
    private var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = .gmt; return c }
    private func at(_ hour: Int, _ minute: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 11, day: 27, hour: hour, minute: minute))!
    }

    @Test func waitsUntilYouAreAtTheMac() {
        // 07:05, Mac locked overnight: not now (this is how yesterday's brief got lost).
        #expect(!MorningBrief.isDue(now: at(7, 5), hour: 7, lastShownDay: "2026-11-26", idle: 4_000, screenLocked: true, calendar: cal))
        // Unlocked but nobody's typed for an hour: still not.
        #expect(!MorningBrief.isDue(now: at(7, 5), hour: 7, lastShownDay: "2026-11-26", idle: 3_600, screenLocked: false, calendar: cal))
        // 08:12, you're back: now.
        #expect(MorningBrief.isDue(now: at(8, 12), hour: 7, lastShownDay: "2026-11-26", idle: 3, screenLocked: false, calendar: cal))
    }

    @Test func onceADayAfterTheHour() {
        #expect(!MorningBrief.isDue(now: at(6, 59), hour: 7, lastShownDay: nil, idle: 1, screenLocked: false, calendar: cal))
        #expect(!MorningBrief.isDue(now: at(10), hour: 7, lastShownDay: "2026-11-27", idle: 1, screenLocked: false, calendar: cal))
        #expect(MorningBrief.dayKey(at(10), calendar: cal) == "2026-11-27")
        #expect(MorningBrief.greeting(at(8), calendar: cal) == "Good morning")
        #expect(MorningBrief.greeting(at(14), calendar: cal) == "Good afternoon")
    }
}
