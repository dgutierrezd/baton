import BatonCore
import SwiftUI

/// What the popover's Flow row shows. A value, so previews can render it from fixtures.
public struct FlowRowState: Equatable {
    public enum Phase: Equatable {
        /// Flow guard is off (you can still start a session by hand).
        case off
        /// Watching (auto) or waiting for you (manual).
        case ready(FlowMode)
        case inFlow(start: Date, plannedEnd: Date?)
    }

    public var phase: Phase
    public var now: Date
    public var todayMinutes: Int
    public var startAfterMinutes: Int
    /// "52 min in flow — your longest today", shown for a while after a session ends.
    public var summary: String?
    public var musicOn: Bool
    public var volume: Double
    /// e.g. "Radio unavailable — playing built-in lo-fi".
    public var musicNote: String?

    public init(phase: Phase, now: Date = Date(), todayMinutes: Int = 0, startAfterMinutes: Int = 10,
                summary: String? = nil, musicOn: Bool = true, volume: Double = 0.35, musicNote: String? = nil) {
        self.phase = phase; self.now = now; self.todayMinutes = todayMinutes; self.startAfterMinutes = startAfterMinutes
        self.summary = summary; self.musicOn = musicOn; self.volume = volume; self.musicNote = musicNote
    }

    public var inFlow: Bool { if case .inFlow = phase { true } else { false } }

    public var title: String {
        switch phase {
        case .inFlow(let start, _):
            "In flow · \(FlowStats.duration(minutes: Int(now.timeIntervalSince(start) / 60)))"
        case .ready where summary != nil: summary!
        case .ready(.auto): "Flow guard: auto"
        case .ready: "Flow guard: manual"
        case .off: "Flow guard: off"
        }
    }

    public var subtitle: String {
        var parts: [String] = []
        switch phase {
        case .inFlow(let start, let end):
            if let end {
                parts.append("\(FlowStats.duration(minutes: Int((end.timeIntervalSince(now) / 60).rounded(.up)))) left")
            }
            parts.append("Notifications held")
            // Today's total only says something once earlier sessions add to this one.
            if todayMinutes > Int(now.timeIntervalSince(start) / 60) + 1 {
                parts.append("Today: \(FlowStats.duration(minutes: todayMinutes))")
            }
            if let musicNote { parts.append(musicNote) }
            return parts.joined(separator: " · ")
        case .ready(.auto) where todayMinutes == 0 && summary == nil:
            parts.append("Starts after \(startAfterMinutes) min of focused work")
        case .ready, .off:
            if todayMinutes == 0 { parts.append("Start a session when you're ready") }
        }
        if todayMinutes > 0 { parts.append("Today: \(FlowStats.duration(minutes: todayMinutes)) in flow") }
        if let musicNote { parts.append(musicNote) }
        return parts.joined(separator: " · ")
    }
}

public struct FlowActions {
    /// Start a session: 25 or 50 minutes (in seconds), or nil for "until I stop".
    public var start: (TimeInterval?) -> Void
    public var stop: () -> Void
    public var toggleMusic: () -> Void
    public var setVolume: (Double) -> Void
    public var dismissSummary: () -> Void

    public init(start: @escaping (TimeInterval?) -> Void, stop: @escaping () -> Void, toggleMusic: @escaping () -> Void,
                setVolume: @escaping (Double) -> Void, dismissSummary: @escaping () -> Void) {
        self.start = start; self.stop = stop; self.toggleMusic = toggleMusic; self.setVolume = setVolume
        self.dismissSummary = dismissSummary
    }

    public static var inert: FlowActions {
        FlowActions(start: { _ in }, stop: {}, toggleMusic: {}, setVolume: { _ in }, dismissSummary: {})
    }
}

/// Handed to `PlanView` through the environment so the popover gets the row without new init parameters.
public struct FlowRowModel {
    public var state: FlowRowState
    public var actions: FlowActions
    public init(state: FlowRowState, actions: FlowActions) { self.state = state; self.actions = actions }
}

extension EnvironmentValues {
    @Entry public var flowRow: FlowRowModel? = nil
}

/// Renders the Flow row when one is in the environment (nothing otherwise).
/// The full Flow row, only while a session runs or its summary is up; otherwise Flow is the header's leaf button.
struct FlowRowSlot: View {
    @Environment(\.flowRow) private var flow
    var body: some View {
        if let flow, flow.state.inFlow || flow.state.summary != nil {
            FlowStatusView(state: flow.state, actions: flow.actions)
        }
    }
}

/// The header's leaf: start a flow session, or toggle its music.
struct FlowHeaderButton: View {
    @Environment(\.flowRow) private var flow
    var body: some View {
        if let flow, !flow.state.inFlow, flow.state.summary == nil {
            Menu {
                Button("Flow for 25 minutes") { flow.actions.start(25 * 60) }
                Button("Flow for 50 minutes") { flow.actions.start(50 * 60) }
                Button("Flow until I stop") { flow.actions.start(nil) }
                Divider()
                Toggle("Lo-fi music", isOn: Binding(get: { flow.state.musicOn }, set: { _ in flow.actions.toggleMusic() }))
            } label: {
                Image(systemName: "leaf")
                    .font(.system(size: 12.5))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .foregroundStyle(.secondary)
            .help("\(flow.state.title) — \(flow.state.subtitle)")
            .accessibilityLabel("Start flow")
        }
    }
}

/// The compact Flow row under the popover header: state on the left, music and Start/Stop on the right.
public struct FlowStatusView: View {
    let state: FlowRowState
    let actions: FlowActions

    public init(state: FlowRowState, actions: FlowActions) { self.state = state; self.actions = actions }

    private let tint = Color.batonAccent

    public var body: some View {
        HStack(spacing: 10) {
            icon
            VStack(alignment: .leading, spacing: 1) {
                Text(state.title)
                    .font(.system(size: 13, weight: state.inFlow ? .semibold : .medium))
                    .foregroundStyle(state.inFlow ? AnyShapeStyle(.primary) : AnyShapeStyle(.primary.opacity(0.85)))
                    .monospacedDigit()
                    .lineLimit(1)
                Text(state.subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 6)
            controls
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(background)
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Flow")
    }

    private var icon: some View {
        let symbol = state.inFlow ? "leaf.fill" : state.summary != nil ? "checkmark" : "leaf"
        return Image(systemName: symbol)
            .font(.system(size: state.summary != nil && !state.inFlow ? 11 : 12.5, weight: .semibold))
            .foregroundStyle(state.inFlow || state.summary != nil ? tint
                             : state.phase == .off ? Color.secondary.opacity(0.6) : .secondary)
            .frame(width: 26, height: 26)
            .background(state.inFlow || state.summary != nil ? tint.opacity(0.12) : Color.batonWell,
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .accessibilityHidden(true)
    }

    @ViewBuilder private var controls: some View {
        HStack(spacing: 8) {
            Button(action: actions.toggleMusic) {
                Image(systemName: state.musicOn ? "music.note" : "speaker.slash")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(state.musicOn && state.inFlow ? tint : .secondary)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help(state.musicOn ? "Music during flow is on" : "Music during flow is off")
            .accessibilityLabel(state.musicOn ? "Music on" : "Music off")
            .accessibilityHint("Toggles lo-fi music during flow")

            if state.inFlow && state.musicOn {
                Slider(value: Binding(get: { state.volume }, set: { actions.setVolume($0) }), in: 0...1)
                    .controlSize(.mini)
                    .frame(width: 64)
                    .tint(tint)
                    .accessibilityLabel("Music volume")
                    .accessibilityValue("\(Int((state.volume * 100).rounded())) percent")
            }

            if state.inFlow {
                Button("Stop", action: actions.stop)
                    .buttonStyle(PillButtonStyle())
                    .accessibilityLabel("Stop flow")
            } else {
                if state.summary != nil {
                    Button(action: actions.dismissSummary) {
                        Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.borderless)
                    .help("Dismiss")
                    .accessibilityLabel("Dismiss flow summary")
                }
                Menu("Start flow") {
                    Button("25 minutes") { actions.start(25 * 60) }
                    Button("50 minutes") { actions.start(50 * 60) }
                    Divider()
                    Button("Until I stop") { actions.start(nil) }
                }
                .menuStyle(.button)
                .buttonStyle(PillButtonStyle())
                .fixedSize()
                .accessibilityLabel("Start flow")
            }
        }
    }

    private var background: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(Color.batonWell)
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.batonHairline, lineWidth: 1))
    }
}
