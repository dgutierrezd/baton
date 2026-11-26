import SwiftUI

/// One step of the first-run setup checklist, as a value.
public struct SetupStep: Identifiable, Equatable, Sendable {
    public enum Status: Equatable, Sendable {
        case done
        case todo
        case checking
        /// Set up but not working (a failed connection test, a denied permission).
        case problem
    }

    public let id: String
    public var title: String
    /// Live status in one line: "Signed in as dgutierrez", "Run gh auth login in Terminal".
    public var detail: String
    public var optional: Bool
    public var status: Status
    /// The step's one action ("Copy command", "Open Settings…"); nil hides the button.
    public var actionTitle: String?

    public init(id: String, title: String, detail: String, optional: Bool = false,
                status: Status, actionTitle: String? = nil) {
        self.id = id; self.title = title; self.detail = detail
        self.optional = optional; self.status = status; self.actionTitle = actionTitle
    }
}

public struct SetupChecklistState: Equatable, Sendable {
    public var steps: [SetupStep]
    public init(steps: [SetupStep]) { self.steps = steps }

    public var required: [SetupStep] { steps.filter { !$0.optional } }
    public var doneCount: Int { steps.filter { $0.status == .done }.count }
    public var requiredDone: Bool { required.allSatisfy { $0.status == .done } }
    public var checking: Bool { steps.contains { $0.status == .checking } }
}

public struct SetupChecklistActions {
    public var perform: (String) -> Void
    public var recheck: () -> Void
    public var done: () -> Void
    public init(perform: @escaping (String) -> Void = { _ in }, recheck: @escaping () -> Void = {}, done: @escaping () -> Void = {}) {
        self.perform = perform; self.recheck = recheck; self.done = done
    }
}

/// "Set up Baton": every connection and permission with its live status and one action. Shown after the intro,
/// reachable from Settings.
public struct SetupChecklistView: View {
    let state: SetupChecklistState
    let actions: SetupChecklistActions
    /// Previews pass `false` to skip the entrance.
    var animated: Bool
    @State private var shown = false
    @Environment(\.colorScheme) private var scheme

    public static let width: CGFloat = 580

    public init(state: SetupChecklistState, actions: SetupChecklistActions, animated: Bool = true) {
        self.state = state
        self.actions = actions
        self.animated = animated
    }

    public var body: some View {
        let palette = IntroPalette(scheme)
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, 32)
                .padding(.top, 40)
                .padding(.bottom, 22)
            VStack(spacing: 0) {
                ForEach(Array(state.steps.enumerated()), id: \.element.id) { i, step in
                    if i > 0 { Color.batonHairline.frame(height: 1).padding(.leading, 60) }
                    SetupStepRow(step: step, perform: { actions.perform(step.id) })
                        .opacity(shown ? 1 : 0)
                        .offset(y: shown ? 0 : 8)
                        .animation(.spring(response: 0.5, dampingFraction: 0.85).delay(animated ? 0.05 + Double(i) * 0.04 : 0),
                                   value: shown)
                }
            }
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.batonWell))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.batonHairline))
            .padding(.horizontal, 24)
            footer
                .padding(.horizontal, 32)
                .padding(.vertical, 22)
        }
        .frame(width: Self.width)
        .background(palette.paper)
        .animation(.easeOut(duration: 0.2), value: state)
        .onAppear {
            if animated { shown = true } else { var t = Transaction(); t.disablesAnimations = true; withTransaction(t) { shown = true } }
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 16) {
            BatonMark(t: 10, size: 48, palette: IntroPalette(scheme))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("Set up Baton")
                    .font(.system(size: 22, weight: .semibold))
                Text("A few connections and permissions. Optional ones can wait.")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            progress
        }
        .accessibilityElement(children: .combine)
    }

    private var progress: some View {
        let total = max(state.steps.count, 1)
        let fraction = CGFloat(state.doneCount) / CGFloat(total)
        return VStack(alignment: .trailing, spacing: 6) {
            Text("\(state.doneCount) of \(state.steps.count)")
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .contentTransition(.numericText())
            ZStack(alignment: .leading) {
                Capsule().fill(Color.batonHairline)
                Capsule().fill(Color.batonAccent).frame(width: 72 * fraction)
            }
            .frame(width: 72, height: 4)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(state.doneCount) of \(state.steps.count) steps done")
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button(action: actions.recheck) {
                Label(state.checking ? "Checking…" : "Check again", systemImage: "arrow.clockwise")
            }
            .buttonStyle(PillButtonStyle(large: true))
            .disabled(state.checking)
            .keyboardShortcut("r", modifiers: .command)
            Spacer(minLength: 8)
            Text(state.requiredDone ? "You're set. Baton lives in your menu bar." : "You can come back to this from Settings.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Button("Done", action: actions.done)
                .buttonStyle(PillButtonStyle(prominent: true, large: true))
                .keyboardShortcut(.defaultAction)
        }
    }
}

private struct SetupStepRow: View {
    let step: SetupStep
    let perform: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            indicator
                .frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(step.title).font(.system(size: 13, weight: .semibold))
                    if step.optional {
                        Text("Optional")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .overlay(Capsule().strokeBorder(Color.batonHairline))
                    }
                }
                Text(step.detail)
                    .font(.system(size: 12))
                    .foregroundStyle(step.status == .problem ? Color.batonDanger : .secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .contentTransition(.opacity)
            }
            Spacer(minLength: 8)
            if let title = step.actionTitle, step.status != .checking {
                Button(title, action: perform)
                    .buttonStyle(PillButtonStyle(prominent: false))
                    .opacity(step.status == .done ? 0.7 : 1)
                    .accessibilityLabel("\(title) — \(step.title)")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(step.title), \(spokenStatus). \(step.detail)")
    }

    private var spokenStatus: String {
        switch step.status {
        case .done: "done"
        case .todo: step.optional ? "optional, not set up" : "not set up"
        case .checking: "checking"
        case .problem: "needs attention"
        }
    }

    @ViewBuilder private var indicator: some View {
        switch step.status {
        case .checking:
            ProgressView().controlSize(.small)
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 19))
                .foregroundStyle(Color.batonPositive)
                .transition(.scale(scale: 0.6).combined(with: .opacity))
        case .problem:
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 19))
                .foregroundStyle(Color.batonDanger)
        case .todo:
            Circle()
                .strokeBorder(Color.secondary.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, dash: step.optional ? [2.5, 2.5] : []))
                .frame(width: 18, height: 18)
        }
    }
}
