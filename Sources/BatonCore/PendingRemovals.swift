import Foundation

/// What a row says on its way out ("Snoozed for 2 hours"), shown for a moment before it leaves.
public struct RowExit: Sendable, Equatable {
    public var symbol: String
    public var label: String
    /// Green for "done" (merged, handled, moved); neutral for "later" (snoozed).
    public var positive: Bool

    public init(symbol: String, label: String, positive: Bool = true) {
        self.symbol = symbol; self.label = label; self.positive = positive
    }
}

/// Rows you just acted on (snoozed, merged, finished…) leave the list at once instead of waiting for the
/// network, and come back if the action fails.
///
/// Each row passes through two phases: `acknowledged` (still listed, showing its `RowExit`) and then
/// `hidden` (filtered out of the plan). A hidden row stays hidden until a fresh plan no longer has it (the
/// server caught up) or `expiry` passes, so a slow API can't make it blink back in the meantime.
public struct PendingRemovals: Sendable, Equatable {
    public enum Phase: Sendable, Equatable { case acknowledged, hidden }

    struct Entry: Sendable, Equatable {
        var exit: RowExit
        var phase: Phase
        var since: Date
    }

    /// After this long a hidden row the server still reports comes back.
    public static let expiry: TimeInterval = 120

    private(set) var entries: [String: Entry] = [:]

    public init() {}

    /// Rows showing their exit right now, by item id.
    public var acknowledged: [String: RowExit] {
        entries.filter { $0.value.phase == .acknowledged }.mapValues(\.exit)
    }

    public func phase(of id: String) -> Phase? { entries[id]?.phase }

    /// Step one: the row stays and shows `exit`.
    public mutating func acknowledge(_ id: String, _ exit: RowExit, now: Date = Date()) {
        entries[id] = Entry(exit: exit, phase: .acknowledged, since: now)
    }

    /// Step two: the row leaves. Ignored if it was restored (or settled) in between.
    public mutating func hide(_ id: String, now: Date = Date()) {
        guard entries[id]?.phase == .acknowledged else { return }
        entries[id]?.phase = .hidden
        entries[id]?.since = now
    }

    /// The action failed (or the row should stay after all): show it as it is again.
    public mutating func restore(_ id: String) { entries[id] = nil }

    /// The plan without hidden rows.
    public func apply(to plan: Plan) -> Plan {
        let hidden = Set(entries.filter { $0.value.phase == .hidden }.keys)
        guard !hidden.isEmpty else { return plan }
        var p = plan
        p.now.removeAll { hidden.contains($0.id) }
        p.later.removeAll { hidden.contains($0.id) }
        p.move.removeAll { hidden.contains($0.id) }
        p.waiting.removeAll { hidden.contains($0.id) }
        p.promises.removeAll { hidden.contains($0.id) }
        return p
    }

    /// Forgets rows a fresh plan no longer has (done: nothing to hide) and hidden rows past `expiry`.
    public mutating func settle(with fresh: Plan, now: Date = Date()) {
        let present = Set(fresh.items.map(\.id))
        entries = entries.filter { id, entry in
            present.contains(id) && !(entry.phase == .hidden && now.timeIntervalSince(entry.since) > Self.expiry)
        }
    }
}

extension Plan {
    /// Every row, section by section.
    public var items: [PlanItem] { now + later + move + waiting + promises }
}
