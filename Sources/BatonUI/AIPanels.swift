import AppKit
import BatonCore
import SwiftUI

/// "Reply to Priya": an on-device draft in your voice, streamed in, with rewrites and a no-AI holding reply.
/// Nothing is sent unless the token can post *and* you confirm the preview.
struct ReplyPanel: View {
    let state: ReplyPanelState
    let actions: PlanActions
    /// The Ask panel hosts this too; it has its own close.
    var close: (() -> Void)?
    @State private var text: String
    @State private var confirmingSend = false
    @Environment(\.planViewStaticList) private var staticList

    init(state: ReplyPanelState, actions: PlanActions, close: (() -> Void)? = nil) {
        self.state = state
        self.actions = actions
        self.close = close
        _text = State(initialValue: state.text)
    }

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var placeholders: [String] { ReplyAssist.placeholders(in: text) }
    private var ready: Bool { !state.phase.isWorking && !trimmed.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PanelTitle(symbol: "arrowshape.turn.up.left", tint: .primary, title: "Reply to \(state.item.fromName)",
                       subtitle: "\(state.item.placeLabel) · \(RelativeAge.compact(from: state.item.date, to: state.now)) ago")

            Text(state.item.text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(3)
                .padding(.leading, 10)
                .overlay(alignment: .leading) { Capsule().fill(Color.primary.opacity(0.15)).frame(width: 3) }
                .accessibilityLabel("\(state.item.fromName) wrote: \(state.item.text)")

            HStack(spacing: 8) {
                if !state.basedOn.isEmpty { ChipRow(title: "Based on", chips: state.basedOn) }
                Spacer(minLength: 8)
                OnDeviceBadge()
            }

            DraftBox(streamed: state.text, phase: state.phase, text: $text, accessibilityLabel: "Reply draft")

            if case .failed(let message) = state.phase {
                AIErrorLine(message: message)
            } else if ready, let first = placeholders.first {
                Label("Fill in \(first) before sending — Baton won't guess a time for you.", systemImage: "pencil.line")
                    .font(.caption)
                    .foregroundStyle(.primary)
            }

            HStack(spacing: 6) {
                ForEach(ReplyRevision.allCases, id: \.self) { revision in
                    Button {
                        actions.reviseReply(revision, text)
                    } label: {
                        if state.revision == revision && state.phase.isWorking {
                            ProgressView().controlSize(.mini).frame(minWidth: 40)
                        } else if revision == .regenerate {
                            Label(revision.title, systemImage: "arrow.clockwise")
                        } else {
                            Text(revision.title)
                        }
                    }
                    .buttonStyle(PillButtonStyle())
                    .disabled(state.phase.isWorking || (revision != .regenerate && trimmed.isEmpty))
                    .keyboardShortcut(revision == .regenerate ? KeyboardShortcut("r") : nil)
                    .help(revision == .regenerate ? "Write a new draft (⌘R)" : "Rewrite it \(revision.title.lowercased()) on your Mac")
                }
                Spacer(minLength: 4)
                Menu {
                    ForEach(HoldingReply.options(now: state.now)) { option in
                        Button(option.label) { text = HoldingReply.text(option) }
                    }
                    Divider()
                    Button("Leave the time blank") { text = HoldingReply.text(nil) }
                } label: {
                    Text("Holding reply")
                }
                .menuStyle(.button)
                .buttonStyle(PillButtonStyle())
                .fixedSize()
                .help("“On it — I'll get back to you by …” (no AI)")
            }

            HStack(spacing: 8) {
                Button("Close") { (close ?? actions.closePanel)() }
                    .keyboardShortcut(.cancelAction)
                Spacer(minLength: 8)
                Button("Open in Slack") { actions.openSlack(state.item) }
                if state.canSend {
                    Button(state.sending ? "Sending…" : "Send in thread…") { confirmingSend = true }
                        .disabled(!ready || !placeholders.isEmpty || state.sending)
                        .help(placeholders.isEmpty ? "Post this reply in the thread as you, after a preview" : "Fill in \(placeholders[0]) first")
                }
                Button("Copy") { actions.copyText(trimmed) }
                    .buttonStyle(PillButtonStyle(prominent: true, large: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(!ready)
                    .help("Copy the reply (⏎)")
            }
        }
        .buttonStyle(PillButtonStyle(large: true))
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: state.generation) { text = state.text }
        .onChange(of: state.text) { if state.phase.isWorking { text = state.text } }
        .confirmationDialog("Send this reply to \(state.item.fromName) in Slack?", isPresented: $confirmingSend) {
            Button("Send") { actions.sendReply(state.item, trimmed) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(trimmed)\n\nPosts as you in the \(state.item.placeLabel) thread.")
        }
        .animation(.easeOut(duration: 0.2), value: state.phase)
    }
}

/// "Nudge reviewers": facts filled in by Baton, the wording by the on-device model. Post asks first.
struct NudgePanel: View {
    let state: NudgePanelState
    let actions: PlanActions
    @State private var text: String
    @State private var confirming = false

    init(state: NudgePanelState, actions: PlanActions) {
        self.state = state
        self.actions = actions
        _text = State(initialValue: state.text)
    }

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var ready: Bool { !state.phase.isWorking && !trimmed.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PanelTitle(symbol: "hand.wave", tint: .primary, title: "Nudge reviewers on \(state.facts.shortName)",
                       subtitle: state.pr.title)
            ChipRow(title: nil, chips: state.facts.chips)
            if !state.facts.reviewers.isEmpty {
                Text("To: \(state.facts.reviewers.joined(separator: ", "))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            DraftBox(streamed: state.text, phase: state.phase, text: $text, minHeight: 72, accessibilityLabel: "Nudge comment")

            if case .failed(let message) = state.phase {
                AIErrorLine(message: message)
            }
            if state.alreadyNudged {
                Label("You nudged this PR today — one a day keeps it friendly. Copy still works.", systemImage: "clock.badge.checkmark")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                OnDeviceBadge()
                Spacer(minLength: 8)
                Button {
                    actions.regenerateNudge()
                } label: {
                    Label("Regenerate", systemImage: "arrow.clockwise")
                }
                .keyboardShortcut("r")
                .disabled(state.phase.isWorking)
                .help("Write it again (⌘R)")
            }
            HStack(spacing: 8) {
                Button("Close", action: actions.closePanel)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Open PR") { actions.open(state.pr.url) }
                Button(state.posting ? "Posting…" : "Post comment…") { confirming = true }
                    .disabled(!ready || state.alreadyNudged || state.posting)
                    .help(state.alreadyNudged ? "Already nudged today" : "Comment on \(state.facts.shortName) as you, after a preview")
                Button("Copy") { actions.copyText(trimmed) }
                    .buttonStyle(PillButtonStyle(prominent: true, large: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(!ready)
            }
        }
        .buttonStyle(PillButtonStyle(large: true))
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: state.generation) { text = state.text }
        .onChange(of: state.text) { if state.phase.isWorking { text = state.text } }
        .confirmationDialog("Post this comment on \(state.facts.shortName)?", isPresented: $confirming) {
            Button("Post comment") { actions.postNudge(state.pr, trimmed) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(trimmed)\n\nGitHub notifies everyone @-mentioned. Baton allows one nudge per PR per day.")
        }
        .animation(.easeOut(duration: 0.2), value: state.phase)
    }
}

/// "Why did checks fail?": the failed run's log tail, read on-device, as cause / where / fix.
struct WhyPanel: View {
    let state: WhyPanelState
    let actions: PlanActions

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PanelTitle(symbol: "stethoscope", tint: .primary, title: "Why checks failed on \(state.pr.shortName)", subtitle: state.pr.title)

            switch state.phase {
            case .gathering(let what):
                SkeletonLines(caption: what)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.batonWell))
            case .streaming:
                SkeletonLines(caption: "Reading \(state.lines) log lines on your Mac…")
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.batonWell))
            case .failed(let message):
                AIErrorLine(message: message)
            case .done:
                if let d = state.diagnosis {
                    VStack(alignment: .leading, spacing: 10) {
                        DiagnosisRow(symbol: "exclamationmark.triangle.fill", tint: .batonDanger, title: "Cause", text: d.cause)
                        if !d.location.isEmpty {
                            DiagnosisRow(symbol: "doc.text.magnifyingglass", tint: .secondary, title: "Where", text: d.location, mono: true)
                        }
                        DiagnosisRow(symbol: "wrench.and.screwdriver", tint: .secondary, title: "Suggested fix", text: d.fix)
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.batonWell))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.batonHairline))
                    .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
                }
            }

            if let run = state.run {
                Text("From the last \(state.lines) lines of “\(run.name)” run #\(String(run.id)) · secrets redacted · read-only")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                OnDeviceBadge()
                Spacer()
                Button("Close", action: actions.closePanel)
                    .keyboardShortcut(.cancelAction)
                if let run = state.run {
                    Button("Open run") { actions.open(run.url) }
                }
                Button("Copy") { state.diagnosis.map { actions.copyText($0.text) } }
                    .buttonStyle(PillButtonStyle(prominent: true, large: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(state.diagnosis == nil)
            }
        }
        .buttonStyle(PillButtonStyle(large: true))
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.easeOut(duration: 0.25), value: state.phase)
    }
}

private struct DiagnosisRow: View {
    let symbol: String
    let tint: Color
    let title: String
    let text: String
    var mono = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(tint).frame(width: 18).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(text)
                    .font(mono ? .body.monospaced() : .body)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
