import AppKit
import BatonCore
import BatonUI
import SwiftUI

// `swift run BatonPreview <dir> setup` — the setup checklist (mixed statuses) and the Settings window chrome.

@MainActor
func renderSetupPreviews() {
    let mixed = SetupChecklistState(steps: [
        SetupStep(id: "github", title: "GitHub", detail: "Signed in as dgutierrez with the GitHub CLI", status: .done),
        SetupStep(id: "jira", title: "Jira", detail: "Jira returned 401 Unauthorized. Your API token may have expired.",
                  status: .problem, actionTitle: "Open Settings…"),
        SetupStep(id: "slack", title: "Slack", detail: "Shows the DMs and mentions you owe. Needs a user token",
                  optional: true, status: .todo, actionTitle: "Open Settings…"),
        SetupStep(id: "accessibility", title: "Accessibility",
                  detail: "Lets Clipboard AI paste back where you were. Without it, text goes to the clipboard.",
                  status: .todo, actionTitle: "Allow…"),
        SetupStep(id: "reminders", title: "Reminders", detail: "Allowed — to-dos from Clipboard AI go to Reminders",
                  optional: true, status: .done),
        SetupStep(id: "ai", title: "Apple Intelligence", detail: "On — Baton's AI runs on this Mac", status: .done),
        SetupStep(id: "folder", title: "Local repo folder", detail: "~/Documents/platform — where Start opens Claude Code",
                  status: .done, actionTitle: "Change…"),
        SetupStep(id: "claude", title: "Claude Code + MCPs", detail: "Asking claude which MCP servers are connected…",
                  status: .checking),
    ])
    var allDone = mixed
    for i in allDone.steps.indices {
        allDone.steps[i].status = .done
        if allDone.steps[i].id == "claude" { allDone.steps[i].detail = "Atlassian and Figma MCP servers are connected" }
        if allDone.steps[i].id == "jira" { allDone.steps[i].detail = "Connected to Jira as Daniel Gutierrez." }
        if allDone.steps[i].id == "slack" { allDone.steps[i].detail = "Connected as daniel in Quilt." }
        if allDone.steps[i].id == "accessibility" { allDone.steps[i].detail = "Allowed — Paste puts text straight into the app you were in" }
        if allDone.steps[i].status == .done, allDone.steps[i].id != "folder" { allDone.steps[i].actionTitle = nil }
    }
    for dark in [false, true] {
        for (name, state) in [("setup-mixed", mixed), ("setup-done", allDone)] {
            do {
                try renderNativeView(SetupChecklistView(state: state, actions: SetupChecklistActions(), animated: false),
                                     name: name, dark: dark, width: SetupChecklistView.width, clear: true)
            } catch { print("failed \(name): \(error)") }
        }
        for pane in ["accounts", "ai"] {
            do {
                try renderNativeView(SettingsMock(pane: pane), name: "settings-\(pane)", dark: dark,
                                     width: SettingsShell<EmptyView, EmptyView>.size.width)
            } catch { print("failed settings \(pane): \(error)") }
        }
    }
}

/// The Settings shell with representative panes (the real window lives in the app target).
private struct SettingsMock: View {
    @State var pane: String
    @State private var on = true
    @State private var text = ""
    @State private var key = "ctrlOptA"

    private let panes = [
        SettingsPane(id: "accounts", title: "Accounts", symbol: "person.crop.circle"),
        SettingsPane(id: "start", title: "Start work", symbol: "arrow.triangle.branch"),
        SettingsPane(id: "ai", title: "AI", symbol: "sparkles"),
        SettingsPane(id: "clipboard", title: "Clipboard", symbol: "doc.on.clipboard"),
        SettingsPane(id: "flow", title: "Flow", symbol: "leaf"),
        SettingsPane(id: "general", title: "General", symbol: "gearshape"),
    ]

    var body: some View {
        SettingsShell(panes: panes, selection: $pane) {
            if pane == "ai" {
                VStack(spacing: 0) {
                    SettingsPaneHeader("AI", subtitle: "Apple Intelligence, on this Mac. Free, private, and nothing happens without your click.")
                    Form {
                        AISettingsSection(availability: .available,
                                          hotKeys: [.init(id: "ctrlOptA", label: "⌃⌥A")], hotKeyError: nil,
                                          reply: $on, nudge: $on, ask: $on, polish: $on, why: $on, ticketCheck: $on,
                                          voice: $on, hotKey: $key, applyHotKey: {}, openSystemSettings: {})
                    }
                    .formStyle(.grouped)
                    .scrollContentBackground(.hidden)
                }
            } else {
                VStack(spacing: 0) {
                    SettingsPaneHeader("Accounts", subtitle: "Where Baton reads your reviews, tickets and messages. Read-only unless you confirm.")
                    Form {
                        Section {
                            ConnectionStatusRow(symbol: "chevron.left.forwardslash.chevron.right", title: "GitHub",
                                                status: .connected("Signed in as dgutierrez with the GitHub CLI"))
                            Picker("Sign-in", selection: .constant("cli")) {
                                Text("Use my GitHub CLI login (gh)").tag("cli")
                                Text("Personal access token").tag("token")
                            }
                            TextField("Only these orgs", text: .constant("quilthealth"))
                        }
                        Section {
                            ConnectionStatusRow(symbol: "ticket", title: "Jira",
                                                status: .problem("Jira returned 401 Unauthorized. Your API token may have expired."))
                            TextField("Site", text: .constant("https://quilthealth1.atlassian.net"))
                            TextField("Email", text: .constant("daniel@example.com"))
                            SecureField("API token", text: $text, prompt: Text("Saved — paste a new one to replace"))
                        }
                        Section {
                            ConnectionStatusRow(symbol: "number", title: "Slack", status: .notConnected("Not connected — optional")) {
                                Button("Test") {}.buttonStyle(PillButtonStyle()).disabled(true)
                            }
                            SecureField("User token", text: $text, prompt: Text("xoxp-…"))
                        }
                    }
                    .formStyle(.grouped)
                    .scrollContentBackground(.hidden)
                }
            }
        } footer: {
            VStack(spacing: 0) {
                Color.batonHairline.frame(height: 1)
                HStack {
                    Label("Tokens are stored in your macOS Keychain. Baton talks only to GitHub, Jira and Slack, from this Mac.",
                          systemImage: "lock")
                        .font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(2)
                    Spacer()
                    Button("Save & refresh") {}.buttonStyle(PillButtonStyle(prominent: true, large: true))
                }
                .padding(.horizontal, 24)
                .frame(height: 56)
            }
        }
    }
}
