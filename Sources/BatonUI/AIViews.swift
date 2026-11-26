import BatonCore
import SwiftUI

// Shared pieces of the on-device AI panels: the private badge, chips, the streaming text box and its shimmer.

/// "On-device · private" — shown in every AI panel.
struct OnDeviceBadge: View {
    var long = false
    var body: some View {
        Label {
            Text(long ? "Runs on your Mac with Apple Intelligence — free, works offline, nothing is sent to any server."
                      : "On-device · private")
        } icon: {
            Image(systemName: "lock")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(long ? 2 : 1)
        .help("Runs on your Mac with Apple Intelligence — free, works offline, nothing is sent to any server.")
        .accessibilityLabel("On-device and private: runs on your Mac with Apple Intelligence, nothing is sent to any server")
    }
}

/// "Based on:  thread · QL-2049 · platform#674".
struct ChipRow: View {
    let title: String?
    let chips: [String]
    var tint: Color = .primary

    var body: some View {
        HStack(spacing: 6) {
            if let title {
                Text(title).font(.caption).foregroundStyle(.secondary)
            }
            ForEach(chips, id: \.self) { chip in
                Text(chip)
                    .font(.caption.weight(.medium).monospacedDigit())
                    .foregroundStyle(tint)
                    .lineLimit(1)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.batonWell, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.batonHairline, lineWidth: 1))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title ?? "") \(chips.joined(separator: ", "))")
    }
}

/// While the model writes, the content breathes: a slow, flat opacity pulse (no sweep, no gradient).
struct Shimmer: ViewModifier {
    var active: Bool
    @State private var dim = false

    func body(content: Content) -> some View {
        content
            .opacity(active && dim ? 0.55 : 1)
            .onAppear { start() }
            .onChange(of: active) { start() }
    }

    private func start() {
        guard active else { dim = false; return }
        withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { dim = true }
    }
}

extension View {
    func shimmer(_ active: Bool) -> some View { modifier(Shimmer(active: active)) }
}

/// The draft box: live text with a caret while streaming, an editor when done (or plain text in snapshots).
struct DraftBox: View {
    let streamed: String
    let phase: AIPhase
    @Binding var text: String
    var placeholder = "Writing on your Mac…"
    var minHeight: CGFloat = 96
    var accessibilityLabel = "Draft"
    @Environment(\.planViewStaticList) private var staticList
    @FocusState private var editing: Bool

    var body: some View {
        Group {
            switch phase {
            case .gathering(let what):
                SkeletonLines(caption: what)
            case .streaming:
                (Text(streamed.isEmpty ? placeholder : streamed)
                    .foregroundStyle(streamed.isEmpty ? .secondary : .primary)
                 + Text(verbatim: " ▍").foregroundStyle(Color.batonAccent))
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(10)
                    .animation(.easeOut(duration: 0.12), value: streamed)
                    .accessibilityLabel("\(accessibilityLabel), writing: \(streamed)")
            case .done, .failed:
                if staticList {
                    Text(text).frame(maxWidth: .infinity, alignment: .topLeading).padding(10)
                } else {
                    TextEditor(text: $text)
                        .font(.body)
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .focused($editing)
                        .accessibilityLabel(accessibilityLabel)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.batonWell))
        .overlay(
            // While the model writes, the box's edge takes the accent; otherwise a hairline.
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(phase.isWorking ? Color.batonAccent.opacity(0.7) : Color.batonHairline,
                              lineWidth: phase.isWorking ? 1.5 : 1)
        )
        .transition(.opacity)
    }
}

/// Placeholder lines while Baton gathers what the model will read.
struct SkeletonLines: View {
    let caption: String
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text(caption).font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach([0.92, 0.75, 0.55], id: \.self) { w in
                GeometryReader { geo in
                    RoundedRectangle(cornerRadius: 3).fill(.quaternary).frame(width: geo.size.width * w, height: 9)
                }
                .frame(height: 9)
            }
        }
        .padding(10)
        .shimmer(true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(caption)
    }
}

/// A calm inline error with what to do next.
struct AIErrorLine: View {
    let message: String
    var body: some View {
        Label {
            Text(message).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.bubble.fill").foregroundStyle(Color.batonDanger)
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .textSelection(.enabled)
    }
}

/// The ✦ mark used on AI buttons.
struct SparkleLabel: View {
    let title: String
    var body: some View {
        Label { Text(title) } icon: { Image(systemName: "sparkles") }
    }
}
