import BatonUI
import Foundation
import Testing

struct PopoverMetricsTests {
    @Test func shortListsAreAsTallAsTheirContent() {
        let cap = PopoverMetrics.listCap(visibleScreenHeight: 1000, chrome: 100)
        #expect(cap == 650)
        #expect(PopoverMetrics.listHeight(content: 180, cap: cap) == 180)
    }

    @Test func longListsStopAtTheCapAndScroll() {
        let cap = PopoverMetrics.listCap(visibleScreenHeight: 1000, chrome: 100)
        #expect(PopoverMetrics.listHeight(content: 2_400, cap: cap) == cap)
    }

    @Test func capNeverCollapsesOnSmallScreensOrEmptyContent() {
        #expect(PopoverMetrics.listCap(visibleScreenHeight: 300, chrome: 200) == PopoverMetrics.minListCap)
        #expect(PopoverMetrics.listHeight(content: -5, cap: 400) == 0)
    }

    @Test func compactAges() {
        let now = Date()
        #expect(RelativeAge.compact(from: now.addingTimeInterval(-20), to: now) == "now")
        #expect(RelativeAge.compact(from: now.addingTimeInterval(-12 * 60), to: now) == "12m")
        #expect(RelativeAge.compact(from: now.addingTimeInterval(-5 * 3_600), to: now) == "5h")
        #expect(RelativeAge.compact(from: now.addingTimeInterval(-3 * 86_400), to: now) == "3d")
        #expect(RelativeAge.compact(from: now.addingTimeInterval(-21 * 86_400), to: now) == "3w")
        #expect(RelativeAge.compact(from: now.addingTimeInterval(60), to: now) == "now")
    }
}
