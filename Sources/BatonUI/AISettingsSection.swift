import BatonCore
import SwiftUI

/// Settings → AI (on-device): status, per-feature toggles, the Ask Baton shortcut and voice input.
/// Value-driven so it renders in previews; the app passes its preferences as bindings.
public struct AISettingsSection: View {
    public struct HotKeyOption: Identifiable, Sendable {
        public let id: String
        public let label: String
        public init(id: String, label: String) { self.id = id; self.label = label }
    }

    let availability: AIAvailability
    let hotKeys: [HotKeyOption]
    let hotKeyError: String?
    @Binding var reply: Bool
    @Binding var nudge: Bool
    @Binding var ask: Bool
    @Binding var polish: Bool
    @Binding var why: Bool
    @Binding var ticketCheck: Bool
    @Binding var voice: Bool
    @Binding var hotKey: String
    let applyHotKey: () -> Void
    let openSystemSettings: () -> Void

    public init(availability: AIAvailability, hotKeys: [HotKeyOption], hotKeyError: String?, reply: Binding<Bool>,
                nudge: Binding<Bool>, ask: Binding<Bool>, polish: Binding<Bool>, why: Binding<Bool>, ticketCheck: Binding<Bool>,
                voice: Binding<Bool>, hotKey: Binding<String>, applyHotKey: @escaping () -> Void,
                openSystemSettings: @escaping () -> Void) {
        self.availability = availability; self.hotKeys = hotKeys; self.hotKeyError = hotKeyError
        _reply = reply; _nudge = nudge; _ask = ask; _polish = polish; _why = why; _ticketCheck = ticketCheck
        _voice = voice; _hotKey = hotKey
        self.applyHotKey = applyHotKey; self.openSystemSettings = openSystemSettings
    }

    public var body: some View {
        Section {
            HStack(spacing: 10) {
                Label {
                    Text(availability.isAvailable ? "Apple Intelligence is available" : availability.message)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: availability.isAvailable ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .foregroundStyle(availability.isAvailable ? .green : .orange)
                }
                Spacer()
                if !availability.isAvailable {
                    Button("Open Settings…", action: openSystemSettings).controlSize(.small)
                }
            }
            Toggle("Reply… drafts answers to unanswered Slack messages", isOn: $reply)
            Toggle("Nudge… drafts a polite comment on PRs waiting over a day", isOn: $nudge)
            Toggle("Why? explains failing checks from the CI log", isOn: $why)
            Toggle("Polish rewrites your standup, keeping every reference", isOn: $polish)
            Toggle("Ticket check on Start… flags gaps and drafts questions", isOn: $ticketCheck)
            Toggle("Ask Baton command bar", isOn: $ask)
                .onChange(of: ask) { applyHotKey() }
            if ask {
                Picker("Ask Baton shortcut", selection: $hotKey) {
                    ForEach(hotKeys) { Text($0.label).tag($0.id) }
                }
                .onChange(of: hotKey) { applyHotKey() }
                if let hotKeyError {
                    Label(hotKeyError, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).font(.callout)
                }
                Toggle("Voice input in Ask Baton (transcribed on this Mac)", isOn: $voice)
            }
        } header: {
            Text("AI (on-device)")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                OnDeviceBadge(long: true)
                Text("Drafts are never sent, posted or applied without your click and confirmation.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
