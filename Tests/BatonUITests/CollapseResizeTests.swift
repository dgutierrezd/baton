import AppKit
import BatonCore
@testable import BatonUI
import SwiftUI
import Testing

/// Hosts the real popover in an off-screen window (as the MenuBarExtra does) and checks that collapsing a
/// section shrinks the hosting view's fitting height at once, to exactly what a fresh layout gives.
@MainActor
struct CollapseResizeTests {
    @MainActor final class Harness {
        let defaults: UserDefaults
        let suite = "baton.test.\(UUID().uuidString)"
        let host: NSHostingView<AnyView>
        let window: NSWindow

        init(_ plan: Plan, screen: CGFloat, collapsed: [String] = []) {
            defaults = UserDefaults(suiteName: suite)!
            for id in collapsed { defaults.set(true, forKey: "section.collapsed.\(id)") }
            host = NSHostingView(rootView: AnyView(
                PlanView(state: PlanState(plan: plan, lastRefresh: SampleData.now, now: SampleData.now),
                         actions: .inert, screenHeight: screen)
                    .defaultAppStorage(defaults)))
            window = NSWindow(contentRect: NSRect(x: -5_000, y: -5_000, width: PopoverMetrics.width, height: 400),
                              styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = host
            settle()
        }

        var height: CGFloat { host.layoutSubtreeIfNeeded(); return host.fittingSize.height }

        func settle() {
            for _ in 0..<4 {
                host.layoutSubtreeIfNeeded()
                window.setContentSize(host.fittingSize)
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            }
        }

        /// Toggles sections and returns the height after the very first layout pass.
        func set(_ ids: [String], collapsed: Bool = true) -> CGFloat {
            for id in ids { defaults.set(collapsed, forKey: "section.collapsed.\(id)") }
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            let first = height
            settle()
            return first
        }

        isolated deinit { defaults.removePersistentDomain(forName: suite) }
    }

    static let roomyScreen: CGFloat = 2_000
    static let smallScreen: CGFloat = 900   // cap = 675pt for the whole popover

    @Test func collapsingBelowTheCapShrinksToTheFreshHeight() {
        let h = Harness(SampleData.medium, screen: Self.roomyScreen)
        let expanded = h.height
        let firstPass = h.set(["later"])
        let collapsed = h.height
        let fresh = Harness(SampleData.medium, screen: Self.roomyScreen, collapsed: ["later"]).height
        print("below cap: expanded \(expanded)pt → collapsed \(collapsed)pt (first pass \(firstPass)pt, fresh \(fresh)pt)")
        #expect(collapsed < expanded - 100)
        #expect(collapsed == fresh)          // no stale band left behind
        #expect(firstPass == collapsed)      // settles in one layout pass: the window can resize with it
        #expect(abs(h.window.frame.height - collapsed) < 1)   // windows snap to whole points
    }

    @Test func collapsingAboveTheCapKeepsTheCapThenShrinks() {
        let cap = Self.smallScreen * PopoverMetrics.screenFraction
        let h = Harness(SampleData.long, screen: Self.smallScreen)
        let expanded = h.height
        let stillLong = h.set(["now"])
        let short = h.set(["later", "move", "waiting"])
        let fresh = Harness(SampleData.long, screen: Self.smallScreen, collapsed: ["now", "later", "move", "waiting"]).height
        print("above cap (cap \(cap)pt): expanded \(expanded)pt → 'now' collapsed \(stillLong)pt → all collapsed \(short)pt (fresh \(fresh)pt)")
        #expect(expanded == cap)
        #expect(stillLong == cap)            // still more than fits: list scrolls, popover stays at the cap
        #expect(short < cap - 200)
        #expect(short == fresh)
    }

    @Test func expandingAgainRestoresTheHeight() {
        let h = Harness(SampleData.medium, screen: Self.roomyScreen)
        let expanded = h.height
        _ = h.set(["now", "later"])
        let firstPass = h.set(["now", "later"], collapsed: false)
        print("re-expand: \(expanded)pt → first pass \(firstPass)pt → \(h.height)pt")
        #expect(firstPass == expanded)
        #expect(h.height == expanded)
    }

    /// Live, the list and every sheet sit in a scroll view (so a closing one clips); it must still report its
    /// content's full height, so the popover is the chrome plus the sheet, nothing scrolled away.
    @Test func sheetsInTheirScrollViewKeepTheirHeight() {
        func fitting(_ view: some View) -> CGFloat {
            let host = NSHostingView(rootView: AnyView(view))
            host.layoutSubtreeIfNeeded()
            return host.fittingSize.height
        }
        func popover(_ state: PlanState) -> CGFloat {
            fitting(PlanView(state: state, actions: .inert, screenHeight: Self.roomyScreen))
        }
        let base = PlanState(plan: SampleData.short, lastRefresh: SampleData.now, now: SampleData.now)
        var allClear = base
        allClear.plan = Plan()
        // Header and footer: the all-clear popover minus its list (the view and the list's bottom padding).
        let chrome = popover(allClear) - fitting(AllClearView().padding(.bottom, 8).frame(width: PopoverMetrics.width))

        var start = base
        start.startWork = SampleData.startDraft
        var standup = base
        standup.standup = SampleData.standupDraft
        let sheets: [(String, PlanState, CGFloat)] = [
            ("start", start, fitting(StartWorkPanel(draft: SampleData.startDraft, actions: .inert).frame(width: PopoverMetrics.width))),
            ("standup", standup, fitting(StandupPanel(draft: SampleData.standupDraft, actions: .inert, canPolish: false)
                .frame(width: PopoverMetrics.width))),
        ]
        for (name, state, sheet) in sheets {
            print("\(name): popover \(popover(state))pt = chrome \(chrome)pt + sheet \(sheet)pt?")
            #expect(sheet > 150, "\(name)")
            #expect(abs(popover(state) - (chrome + sheet)) < 1, "\(name)")
        }
    }
}
