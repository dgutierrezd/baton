import AppKit
import BatonCore
@testable import BatonUI
import SwiftUI
import Testing

@MainActor
struct TaskWindowTests {
    @Test func ticketAndLinkedPRRowsOpenTheTaskWindowWhenSupported() {
        var opened: [String] = []
        var browsed: [URL] = []
        var actions = PlanActions.inert
        actions.open = { browsed.append($0) }

        let ticket = SampleData.medium.later[0]
        let review = SampleData.medium.now.first { $0.kind == .review }!   // ana's PR, linked to ACME-305
        let slack = SampleData.medium.now.first { $0.kind == .slack }!

        // Without the Task window (old behaviour): rows open in the browser.
        ticket.click(with: actions)
        #expect(browsed == [ticket.issue!.url] && opened.isEmpty)

        actions.openTask = { opened.append($0) }
        ticket.click(with: actions)
        review.click(with: actions)
        #expect(opened == [ticket.issue!.key, "ACME-305"])
        #expect(slack.taskKey == nil)                                     // Slack rows have no ticket
        // ⏎ keeps opening the browser.
        ticket.open(with: actions)
        #expect(browsed.count == 2)
        #expect(ticket.clickTargetName(actions) == "\(ticket.issue!.key) in the task window")
    }

    @Test func stateAppliesTheFetchedTicket() {
        let state = SampleData.taskFull
        #expect(state.detail == .loaded)
        #expect(state.checklist.map(\.id) == ["task:t1", "task:t2", "task:t3"])
        #expect(state.checkedCount == 2)                 // t1 done in Jira, t2 ticked locally
        #expect(!state.description.isEmpty)
        #expect(state.prs.first?.pr.number == 1418)
        #expect(state.waiting.first?.text == "You owe a review to lee")
        #expect(SampleData.taskEmpty.canStart && SampleData.taskEmpty.prs.isEmpty)
    }

    @Test func windowKeepsItsMinimumWidthInEveryState() {
        for state in [SampleData.taskFull, SampleData.taskEmpty, SampleData.taskLoading, SampleData.taskPicker] {
            let host = NSHostingView(rootView: TaskWindowView(state: state, actions: .inert, plan: .inert))
            host.frame = NSRect(x: 0, y: 0, width: 820, height: 560)
            host.layoutSubtreeIfNeeded()
            #expect(host.fittingSize.width >= 680)       // minWidth holds the two columns apart
        }
    }
}
