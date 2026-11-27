import BatonCore
import SwiftUI

/// Everything the morning brief shows: yesterday, what needs you, Claude, your tickets, what you're waiting
/// on, focus, and where to start. A value, so previews render it.
public struct MorningBriefState: Equatable {
    public var date: Date
    public var loaded: Bool
    /// "6 to do now · 1 of your tickets · 1 waiting on others".
    public var summary: String
    /// What needs you, by kind (the chips at the top).
    public var groups: [AlertGroup]
    /// "Yesterday" / "Since Friday" and what you got done then.
    public var sinceLabel: String
    public var yesterday: [String]
    /// Every item that needs you now, most urgent first.
    public var needsYou: [PlanItem]
    /// Open action items from your Slack messages, soonest first.
    public var promises: [Promise]
    /// Claude Code sessions still open, by ticket.
    public var claude: [ClaudeSessionStatus]
    /// Your tickets (My tickets).
    public var tickets: [PlanItem]
    /// Your PRs waiting on reviewers.
    public var waiting: [PlanItem]
    /// Focus time on that day, and your usual best hours ("9–11 am").
    public var focusMinutes: Int?
    public var bestHours: String?
    /// The single best thing to start with.
    public var next: PlanItem?

    public init(date: Date, loaded: Bool = true, summary: String = "", groups: [AlertGroup] = [],
                sinceLabel: String = "Yesterday", yesterday: [String] = [], needsYou: [PlanItem] = [], promises: [Promise] = [],
                claude: [ClaudeSessionStatus] = [], tickets: [PlanItem] = [], waiting: [PlanItem] = [],
                focusMinutes: Int? = nil, bestHours: String? = nil, next: PlanItem? = nil) {
        self.date = date; self.loaded = loaded; self.summary = summary; self.groups = groups
        self.sinceLabel = sinceLabel; self.yesterday = yesterday; self.needsYou = needsYou; self.promises = promises; self.claude = claude
        self.tickets = tickets; self.waiting = waiting; self.focusMinutes = focusMinutes; self.bestHours = bestHours
        self.next = next
    }
}

public struct MorningBriefActions {
    public var open: () -> Void
    public var copyStandup: () -> Void
    public var dismiss: () -> Void
    public init(open: @escaping () -> Void = {}, copyStandup: @escaping () -> Void = {}, dismiss: @escaping () -> Void = {}) {
        self.open = open; self.copyStandup = copyStandup; self.dismiss = dismiss
    }
}

/// The morning brief: a card in the middle of the screen that stays until you close it. The day's details
/// scroll between a fixed header (greeting, summary, chips) and fixed buttons.
public struct MorningBriefView: View {
    let state: MorningBriefState
    let actions: MorningBriefActions
    /// Tallest the scrolling part may get (the controller passes most of the screen).
    let maxBodyHeight: CGFloat
    @State private var copied = false

    public static let width: CGFloat = 560

    public init(state: MorningBriefState, actions: MorningBriefActions, maxBodyHeight: CGFloat = 560) {
        self.state = state; self.actions = actions; self.maxBodyHeight = maxBodyHeight
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) { content }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: maxBodyHeight)
            .fixedSize(horizontal: false, vertical: true)
            Divider()
            footer
        }
        .frame(width: Self.width, alignment: .leading)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
    }

    // MARK: Regions

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                BatonLogo(size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(MorningBrief.greeting(state.date)) — here's your day")
                        .font(.system(size: 16, weight: .semibold))
                    Text(state.date, format: .dateTime.weekday(.wide).month(.wide).day())
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button(action: actions.dismiss) {
                    Image(systemName: "xmark").font(.system(size: 9.5, weight: .bold)).foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color.batonWell))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .help("Close until tomorrow (Esc)")
                .accessibilityLabel("Close")
            }
            if state.loaded {
                Text(state.summary).font(.system(size: 12.5)).foregroundStyle(.secondary)
                if !state.groups.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(state.groups) { g in
                            Label(g.short, systemImage: g.symbol)
                                .font(.system(size: 11.5, weight: .medium))
                                .padding(.horizontal, 8).frame(height: 22)
                                .background(Capsule().fill(Color.batonWell))
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 14)
    }

    @ViewBuilder private var content: some View {
        if !state.loaded {
            Text("Still loading your GitHub and Jira…").font(.system(size: 13)).foregroundStyle(.secondary)
        } else {
            if let next = state.next {
                VStack(alignment: .leading, spacing: 4) {
                    Text("START WITH").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Color.batonAccent)
                    Text(next.headline).font(.system(size: 14, weight: .semibold))
                    Text(next.displayTitle).font(.system(size: 12.5)).foregroundStyle(.secondary).lineLimit(2)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.batonAccent.opacity(0.09)))
            }

            section(state.sinceLabel, symbol: "clock.arrow.circlepath", count: nil) {
                if state.yesterday.isEmpty {
                    note("No merges, reviews or ticket moves found.")
                }
                ForEach(Array(state.yesterday.enumerated()), id: \.offset) { _, line in
                    bullet(line)
                }
                if let minutes = state.focusMinutes, minutes > 0 {
                    bullet("\(FlowStats.duration(minutes: minutes)) in flow")
                }
            }

            section("Needs you now", symbol: "exclamationmark.circle", count: state.needsYou.count) {
                if state.needsYou.isEmpty { note("Nothing — no reviews, broken PRs or unanswered messages.") }
                ForEach(state.needsYou) { item in
                    row(symbol: item.symbol, tint: item.tint, title: item.kind == .slack ? item.slackTitle(now: state.date) : item.headline,
                        detail: item.kind == .slack ? (item.slack?.text ?? "")
                            : [item.displayTitle, item.reason(now: state.date)].compactMap { $0 }.joined(separator: " · "))
                }
            }

            if !state.promises.isEmpty {
                section("Your action items", symbol: "checklist", count: state.promises.count) {
                    ForEach(state.promises) { p in
                        let badge = p.dueBadge(now: state.date)
                        row(symbol: "checklist", tint: .secondary, title: p.title,
                            detail: badge == nil ? "\(p.party) · \(p.dueLabel(now: state.date))" : p.party, badge: badge)
                    }
                }
            }

            if !state.claude.isEmpty {
                section("Claude Code", symbol: "sparkle", count: state.claude.count) {
                    ForEach(state.claude, id: \.key) { s in
                        row(symbol: s.needsAttention ? "exclamationmark.bubble.fill" : "sparkle",
                            tint: s.needsAttention ? .batonAccent : .secondary, title: s.key, detail: s.label)
                    }
                }
            }

            section("Your tickets", symbol: "ticket", count: state.tickets.count) {
                if state.tickets.isEmpty { note("No tickets in To Do or In Progress.") }
                ForEach(state.tickets) { item in
                    row(symbol: item.symbol, tint: .secondary, title: item.displayTitle, detail: ticketDetail(item),
                        badge: item.issue?.overdueBadge(now: state.date))
                }
            }

            if !state.waiting.isEmpty {
                section("Waiting on others", symbol: "clock", count: state.waiting.count) {
                    ForEach(state.waiting) { item in
                        row(symbol: item.symbol, tint: .secondary, title: item.displayTitle,
                            detail: "\(item.pr?.shortName ?? "") · waiting \(RelativeAge.compact(from: item.since, to: state.date))")
                    }
                }
            }

            if let best = state.bestHours {
                Label("Your best focus hours lately: \(best). Protect them.", systemImage: "leaf")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Button {
                actions.copyStandup()
                copied = true
            } label: {
                Label(copied ? "Copied" : "Copy standup", systemImage: copied ? "checkmark" : "doc.on.doc")
            }
            .buttonStyle(PillButtonStyle())
            Spacer(minLength: 8)
            Text("Esc to close").font(.system(size: 11)).foregroundStyle(.tertiary)
            Button("Open Baton", action: actions.open)
                .buttonStyle(PillButtonStyle(prominent: true))
                .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    // MARK: Pieces

    private func section<Content: View>(_ title: String, symbol: String, count: Int?,
                                        @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                Text(title.uppercased()).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary)
                if let count { Text("\(count)").font(.system(size: 10.5).monospacedDigit()).foregroundStyle(.tertiary) }
            }
            .accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private func row(symbol: String, tint: Color, title: String, detail: String, badge: DueBadge? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(tint).frame(width: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium)).lineLimit(2)
                if !detail.isEmpty || badge != nil {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if let badge { DueBadgeView(badge: badge, size: 11) }
                        Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Color.batonPositive).frame(width: 16)
            Text(text).font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 12.5)).foregroundStyle(.secondary).padding(.leading, 26)
    }

    private func ticketDetail(_ item: PlanItem) -> String {
        guard let issue = item.issue else { return "" }
        var parts = [issue.status]
        if let due = issue.due, !issue.isOverdue(now: state.date) {   // overdue shows as the badge
            parts.append("Due " + due.formatted(.dateTime.day().month(.abbreviated)))
        }
        if let claude = state.claude.first(where: { $0.key == issue.key }) { parts.append(claude.label) }
        return parts.joined(separator: " · ")
    }
}
