import BatonCore
import BatonUI
import Foundation
import Testing

struct FlowRowTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func watchingExplainsWhenFlowStarts() {
        let s = FlowRowState(phase: .ready(.auto), now: now, startAfterMinutes: 15)
        #expect(s.title == "Flow guard: auto")
        #expect(s.subtitle == "Starts after 15 min of focused work")
        let today = FlowRowState(phase: .ready(.manual), now: now, todayMinutes: 102)
        #expect(today.title == "Flow guard: manual")
        #expect(today.subtitle == "Today: 1h 42m in flow")
    }

    @Test func inFlowShowsMinutesAndTimeLeft() {
        let s = FlowRowState(phase: .inFlow(start: now.addingTimeInterval(-8 * 60), plannedEnd: now.addingTimeInterval(17 * 60)),
                             now: now, todayMinutes: 8)
        #expect(s.title == "In flow · 8 min")
        #expect(s.subtitle == "17 min left · Notifications held")
        let open = FlowRowState(phase: .inFlow(start: now.addingTimeInterval(-23 * 60), plannedEnd: nil), now: now,
                                todayMinutes: 125, musicNote: "Radio unavailable — playing built-in lo-fi")
        #expect(open.subtitle == "Notifications held · Today: 2h 5m · Radio unavailable — playing built-in lo-fi")
    }

    @Test func endedShowsTheSummary() {
        let s = FlowRowState(phase: .ready(.auto), now: now, todayMinutes: 102, summary: "52 min in flow — your longest today")
        #expect(s.title == "52 min in flow — your longest today")
        #expect(s.subtitle == "Today: 1h 42m in flow")
        #expect(FlowRowState(phase: .off, now: now).title == "Flow guard: off")
    }
}
