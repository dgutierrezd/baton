import Foundation
import Testing
@testable import BatonCore

private let now = Date(timeIntervalSince1970: 1_795_000_000)
private let done = RowExit(symbol: "checkmark.circle.fill", label: "Moving to In Review…")

private func ticket(_ n: Int) -> PlanItem {
    let issue = JiraIssue(key: "ACME-\(n)", summary: "Ticket \(n)", status: "In Progress", category: .inProgress,
                          priority: "Medium", type: "Story", url: URL(string: "https://acme.atlassian.net/browse/ACME-\(n)")!,
                          updated: now, due: nil)
    return PlanItem(kind: .work, pr: nil, issue: issue, since: now)
}

private func plan(_ ns: [Int]) -> Plan {
    var p = Plan()
    p.later = ns.map(ticket)
    return p
}

struct PendingRemovalsTests {
    @Test func acknowledgedRowsStayUntilHidden() {
        var pending = PendingRemovals()
        pending.acknowledge("work:ACME-2", done, now: now)
        #expect(pending.acknowledged == ["work:ACME-2": done])
        #expect(pending.apply(to: plan([1, 2, 3])).later.map(\.id) == ["work:ACME-1", "work:ACME-2", "work:ACME-3"])

        pending.hide("work:ACME-2", now: now)
        #expect(pending.acknowledged.isEmpty)
        #expect(pending.apply(to: plan([1, 2, 3])).later.map(\.id) == ["work:ACME-1", "work:ACME-3"])
    }

    @Test func failedActionBringsTheRowBack() {
        var pending = PendingRemovals()
        pending.acknowledge("work:ACME-2", done, now: now)
        pending.hide("work:ACME-2", now: now)
        pending.restore("work:ACME-2")
        #expect(pending.apply(to: plan([1, 2])).later.count == 2)
    }

    @Test func restoredBeforeTheDelayIsNotHiddenLater() {
        var pending = PendingRemovals()
        pending.acknowledge("work:ACME-2", done, now: now)
        pending.restore("work:ACME-2")   // failed fast
        pending.hide("work:ACME-2", now: now)   // the delayed step runs anyway
        #expect(pending.phase(of: "work:ACME-2") == nil)
        #expect(pending.apply(to: plan([1, 2])).later.count == 2)
    }

    @Test func staysHiddenWhileTheServerLagsThenSettles() {
        var pending = PendingRemovals()
        pending.acknowledge("work:ACME-2", done, now: now)
        pending.hide("work:ACME-2", now: now)

        // A refresh that still has the row (search lag): still hidden.
        pending.settle(with: plan([1, 2]), now: now.addingTimeInterval(30))
        #expect(pending.phase(of: "work:ACME-2") == .hidden)

        // The server caught up: nothing left to hide.
        pending.settle(with: plan([1]), now: now.addingTimeInterval(60))
        #expect(pending.phase(of: "work:ACME-2") == nil)
    }

    @Test func hiddenRowsComeBackAfterExpiry() {
        var pending = PendingRemovals()
        pending.acknowledge("work:ACME-2", done, now: now)
        pending.hide("work:ACME-2", now: now)
        pending.settle(with: plan([1, 2]), now: now.addingTimeInterval(PendingRemovals.expiry + 1))
        #expect(pending.apply(to: plan([1, 2])).later.count == 2)
    }
}
