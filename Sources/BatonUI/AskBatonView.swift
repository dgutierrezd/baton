import BatonCore
import SwiftUI

/// "Ask Baton": a Spotlight-like command bar. Type or speak; read-only answers stream in, and anything that
/// would change something comes back as a proposal you confirm (one by one, or "Do all" after one confirmation).
public struct AskBatonView: View {
    let state: AskState
    let actions: AskActions
    /// For a reply drafted from a proposal (the same panel as the popover's).
    let plan: PlanActions
    @State private var query: String
    @State private var confirmingAll = false
    @FocusState private var fieldFocused: Bool
    @Environment(\.planViewStaticList) private var staticList

    public static let width: CGFloat = 640

    public init(state: AskState, actions: AskActions, plan: PlanActions) {
        self.state = state
        self.actions = actions
        self.plan = plan
        _query = State(initialValue: state.query)
    }

    public var body: some View {
        VStack(spacing: 0) {
            field
            if !state.availability.isAvailable {
                Divider()
                unavailable
            } else if let reply = state.reply {
                Divider()
                ReplyPanel(state: reply, actions: plan, close: actions.close)
                    .id("ask-reply:\(reply.item.id)")
            } else if state.phase != nil || !state.proposals.isEmpty {
                Divider()
                results
            } else {
                Divider()
                suggestions
            }
            Divider()
            footer
        }
        .frame(width: Self.width)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
        .onChange(of: state.query) { query = state.query }
        .onAppear { fieldFocused = true }
        .onExitCommand(perform: actions.close)
        .animation(.easeOut(duration: 0.18), value: state.phase)
        .animation(.easeOut(duration: 0.18), value: state.proposals)
        .confirmationDialog("Do all \(state.proposals.pending.count) actions?", isPresented: $confirmingAll) {
            Button("Do all") { actions.confirmAll() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(state.proposals.pending.map { "• \($0.action.title)" }.joined(separator: "\n"))
        }
    }

    // MARK: Regions

    private var field: some View {
        HStack(spacing: 12) {
            Image(systemName: "sparkles")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(state.phase?.isWorking == true ? Color.batonAccent : Color.secondary)
                .frame(width: 32, height: 32)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.batonWell))
                .symbolEffect(.pulse, isActive: state.phase?.isWorking == true)
                .accessibilityHidden(true)
            Group {
                if staticList {
                    Text(query.isEmpty ? "Ask Baton…" : query)
                        .foregroundStyle(query.isEmpty ? .secondary : .primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    TextField("Ask Baton…", text: $query)
                        .textFieldStyle(.plain)
                        .focused($fieldFocused)
                        .onSubmit { submit() }
                        .onChange(of: query) { actions.setQuery(query) }
                        .accessibilityLabel("Ask Baton")
                }
            }
            .font(.system(size: 20))
            if state.voiceEnabled {
                Button(action: actions.toggleMic) {
                    Image(systemName: state.listening ? "waveform.circle.fill" : "mic.circle")
                        .font(.system(size: 22))
                        .foregroundStyle(state.listening ? Color.batonDanger : Color.secondary)
                        .symbolEffect(.variableColor.iterative, isActive: state.listening)
                }
                .buttonStyle(.plain)
                .help(state.listening ? "Stop listening" : "Speak (transcribed on your Mac)")
                .accessibilityLabel(state.listening ? "Stop listening" : "Speak your request")
            }
            if state.phase?.isWorking == true {
                ProgressView().controlSize(.small)
            } else {
                Text("⏎").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                    .frame(width: 24, height: 22)
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.batonHairline))
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }

    private var suggestions: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Try").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                ForEach(AskState.suggestions, id: \.self) { s in
                    Button {
                        query = s
                        actions.submit(s)
                    } label: {
                        Text(s)
                    }
                    .buttonStyle(PillButtonStyle())
                }
            }
            if let error = state.micError { AIErrorLine(message: error) }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var results: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !state.lookedAt.isEmpty {
                ChipRow(title: "Looked at", chips: state.lookedAt)
                    .transition(.opacity)
            }
            switch state.phase {
            case .gathering(let what)?:
                SkeletonLines(caption: what)
            case .streaming?:
                answerText(streaming: true)
            case .failed(let message)?:
                AIErrorLine(message: message)
            case .done?:
                if !state.answer.isEmpty { answerText(streaming: false) }
            case nil:
                EmptyView()
            }
            if let error = state.micError { AIErrorLine(message: error) }
            if !state.proposals.isEmpty { proposals }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func answerText(streaming: Bool) -> some View {
        Text("\(Text(state.answer.isEmpty ? "Thinking on your Mac…" : state.answer).foregroundStyle(state.answer.isEmpty ? .secondary : .primary))\(Text(verbatim: streaming ? " ▍" : "").foregroundStyle(Color.batonAccent))")
            .font(.system(size: 15))
            .lineSpacing(2)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .shimmer(streaming)
            .accessibilityLabel(state.answer)
    }

    private var proposals: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Proposed — nothing happens until you confirm").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                Spacer()
                if state.proposals.pending.count > 1 {
                    Button("Do all (\(state.proposals.pending.count))…") { confirmingAll = true }
                        .buttonStyle(PillButtonStyle())
                        .help("Confirm every proposed action at once (asks once more)")
                }
            }
            ForEach(state.proposals.entries) { entry in
                ProposalRow(entry: entry, canSend: state.canSendSlack, actions: actions)
            }
        }
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }

    private var unavailable: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "apple.intelligence").font(.title2).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 6) {
                Text(state.availability.message).fixedSize(horizontal: false, vertical: true)
                Button("Open System Settings…", action: actions.openSettings).buttonStyle(PillButtonStyle())
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            OnDeviceBadge()
            Text(verbatim: "· free · works offline").font(.caption).foregroundStyle(.secondary)
            Spacer()
            if !state.hotKey.isEmpty {
                Text(state.hotKey).font(.caption.monospaced()).foregroundStyle(.secondary)
            }
            Text("esc to close").font(.caption).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 9)
    }

    private func submit() {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        actions.submit(q)
    }
}

/// One proposed action: what it does, and its confirm button (or its result).
private struct ProposalRow: View {
    let entry: ProposalList.Entry
    let canSend: Bool
    let actions: AskActions

    private var tint: Color { entry.action.changesSomething ? .primary : .secondary }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: entry.action.symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.batonWell))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.action.title).font(.system(size: 13, weight: .semibold))
                Text(entry.action.detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing.fixedSize()
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(entry.status == .dismissed ? 0.02 : 0.045)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.batonHairline))
        .opacity(entry.status == .dismissed ? 0.5 : 1)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Proposed: \(entry.action.title). \(entry.action.detail)")
    }

    @ViewBuilder private var trailing: some View {
        switch entry.status {
        case .pending:
            HStack(spacing: 6) {
                Button {
                    actions.dismiss(entry.id)
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Dismiss")
                .accessibilityLabel("Dismiss \(entry.action.title)")
                if case .reply(_, let message?) = entry.action {
                    Button("Copy") { actions.copy(message); actions.dismiss(entry.id) }
                        .buttonStyle(PillButtonStyle())
                    if canSend {
                        Button("Send") { actions.send(entry.id) }
                            .buttonStyle(PillButtonStyle(prominent: true))
                            .help("Post this in their Slack thread as you")
                    }
                } else {
                    Button(entry.action.confirmTitle) { actions.confirm(entry.id) }
                        .buttonStyle(PillButtonStyle(prominent: entry.action.changesSomething))
                }
            }
        case .running:
            ProgressView().controlSize(.small)
        case .done(let message):
            Label(message, systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(Color.batonPositive)
                .lineLimit(2)
                .frame(maxWidth: 160, alignment: .trailing)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.circle.fill")
                .font(.caption)
                .foregroundStyle(Color.batonDanger)
                .lineLimit(3)
                .frame(maxWidth: 180, alignment: .trailing)
        case .dismissed:
            Text("Dismissed").font(.caption).foregroundStyle(.tertiary)
        }
    }
}
