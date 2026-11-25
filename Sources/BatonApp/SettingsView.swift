import BatonCore
import SwiftUI

struct SettingsView: View {
    let model: BatonModel
    @AppStorage(Pref.githubSource) private var githubSource = "cli"
    @AppStorage(Pref.orgs) private var orgs = "quilthealth"
    @AppStorage(Pref.jiraSite) private var jiraSite = "https://quilthealth1.atlassian.net"
    @AppStorage(Pref.jiraEmail) private var jiraEmail = ""
    @AppStorage(Pref.morningHour) private var morningHour = 9
    @State private var githubToken = ""
    @State private var jiraToken = ""
    @State private var status: String?
    @State private var hasJiraToken = Keychain.get(Pref.jiraTokenAccount) != nil

    var body: some View {
        Form {
            Section("GitHub") {
                Picker("Sign-in", selection: $githubSource) {
                    Text("Use my GitHub CLI login (gh)").tag("cli")
                    Text("Personal access token").tag("token")
                }
                if githubSource == "token" {
                    HStack {
                        SecureField("ghp_… / github_pat_…", text: $githubToken)
                        Button("Save") { Keychain.set(githubToken.trimmed, for: Pref.githubTokenAccount); githubToken = ""; model.reconfigure() }
                            .disabled(githubToken.trimmed.isEmpty)
                    }
                }
                TextField("Only these orgs (comma-separated, empty = all)", text: $orgs)
                    .onSubmit { model.reconfigure() }
            }
            Section("Jira") {
                TextField("Site", text: $jiraSite)
                TextField("Email", text: $jiraEmail)
                HStack {
                    SecureField(hasJiraToken ? "API token saved — paste to replace" : "API token", text: $jiraToken)
                    Button("Save") {
                        Keychain.set(jiraToken.trimmed, for: Pref.jiraTokenAccount)
                        jiraToken = ""
                        hasJiraToken = true
                        model.reconfigure()
                    }
                    .disabled(jiraToken.trimmed.isEmpty)
                }
                Link("Create an API token", destination: URL(string: "https://id.atlassian.com/manage-profile/security/api-tokens")!)
                    .font(.caption)
            }
            Section("Morning brief") {
                Stepper("Notify me after \(morningHour):00", value: $morningHour, in: 5...12)
            }
            Section {
                HStack {
                    Button("Save & refresh") { model.reconfigure(); status = "Refreshing…" }
                    if let status { Text(status).font(.caption).foregroundStyle(.secondary) }
                }
                Text("Tokens are stored in your macOS Keychain. Baton talks only to GitHub and Jira, from this Mac.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .padding()
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
