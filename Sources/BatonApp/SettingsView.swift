import BatonCore
import SwiftUI

struct SettingsView: View {
    let model: BatonModel
    @AppStorage(Pref.githubSource) private var githubSource = "cli"
    @AppStorage(Pref.orgs) private var orgs = "quilthealth"
    @AppStorage(Pref.jiraSite) private var jiraSite = Pref.defaultJiraSite
    @AppStorage(Pref.jiraEmail) private var jiraEmail = ""
    @AppStorage(Pref.morningHour) private var morningHour = 9
    @State private var githubToken = ""
    @State private var jiraToken = ""
    @State private var hasJiraToken = Keychain.get(Pref.jiraTokenAccount) != nil
    @State private var hasGitHubToken = Keychain.get(Pref.githubTokenAccount) != nil
    @State private var saving = false
    @State private var result: (ok: Bool, message: String)?

    var body: some View {
        Form {
            Section("GitHub") {
                Picker("Sign-in", selection: $githubSource) {
                    Text("Use my GitHub CLI login (gh)").tag("cli")
                    Text("Personal access token").tag("token")
                }
                if githubSource == "token" {
                    SecureField(hasGitHubToken ? "Token saved — paste to replace" : "ghp_… / github_pat_…", text: $githubToken)
                }
                TextField("Only these orgs", text: $orgs, prompt: Text("comma-separated, empty = all"))
            }
            Section("Jira") {
                TextField("Site", text: $jiraSite, prompt: Text(Pref.defaultJiraSite))
                TextField("Email", text: $jiraEmail, prompt: Text("you@company.com"))
                SecureField("API token", text: $jiraToken,
                            prompt: Text(hasJiraToken ? "Saved — paste a new one to replace" : "Paste your API token"))
                Link("Create an API token", destination: URL(string: "https://id.atlassian.com/manage-profile/security/api-tokens")!)
                    .font(.caption)
            }
            Section {
                JiraStatusPicker(model: model)
            } header: {
                Text("Jira statuses to show")
            } footer: {
                Text("Only these appear under My tickets. Tickets to move are always shown.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Morning brief") {
                Stepper("Notify me after \(morningHour):00", value: $morningHour, in: 5...12)
            }
            Section {
                HStack(spacing: 10) {
                    Button(action: save) {
                        if saving { ProgressView().controlSize(.small) } else { Text("Save & refresh") }
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(saving)
                    if let result {
                        Label(result.message, systemImage: result.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(result.ok ? .green : .red)
                            .font(.callout)
                            .textSelection(.enabled)
                    }
                }
                Text("Tokens are stored in your macOS Keychain. Baton talks only to GitHub and Jira, from this Mac.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .padding()
    }

    /// Persists every field (including pasted tokens and the default site), then verifies Jira.
    private func save() {
        jiraSite = jiraSite.trimmed.isEmpty ? Pref.defaultJiraSite : jiraSite.trimmed
        jiraEmail = jiraEmail.trimmed
        orgs = orgs.trimmed
        if !jiraToken.trimmed.isEmpty {
            Keychain.set(jiraToken.trimmed, for: Pref.jiraTokenAccount)
            jiraToken = ""
            hasJiraToken = true
        }
        if !githubToken.trimmed.isEmpty {
            Keychain.set(githubToken.trimmed, for: Pref.githubTokenAccount)
            githubToken = ""
            hasGitHubToken = true
        }
        saving = true
        result = nil
        Task {
            let jira = await model.testJira()
            model.reconfigure()
            result = jira.ok ? (true, "Saved. \(jira.message)") : (false, "Saved, but Jira isn't working: \(jira.message)")
            saving = false
        }
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// Toggle chips for the statuses on your open issues. Writes through `Pref.setJiraStatuses` only once
/// you change something, so the default (To Do + In Progress) keeps tracking new To Do statuses.
private struct JiraStatusPicker: View {
    let model: BatonModel
    @State private var filter = Pref.jiraStatusFilter

    private struct Option: Identifiable {
        let name: String
        let category: JiraIssue.Category
        let count: Int?
        var id: String { name.lowercased() }
    }

    /// Seen statuses, plus any saved name not seen on the last fetch (so it can be turned off).
    private var options: [Option] {
        var list = model.jiraStatusOptions.map { Option(name: $0.name, category: $0.category, count: $0.count) }
        let seen = Set(list.map(\.id))
        for name in (filter.names ?? []).sorted() where !seen.contains(name) {
            list.append(Option(name: name.capitalized, category: .inProgress, count: nil))
        }
        return list
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if options.isEmpty {
                Text(model.jiraConfigured ? "Statuses appear here after Baton loads your Jira issues."
                                          : "Connect Jira to choose statuses.")
                    .foregroundStyle(.secondary)
            } else {
                ChipFlow(spacing: 6) {
                    ForEach(options) { option in
                        Toggle(isOn: binding(option)) {
                            Text(option.count.map { "\(option.name)  \($0)" } ?? option.name)
                        }
                        .toggleStyle(.button)
                        .help(option.category == .todo ? "Jira's To Do category" : "In-flight status")
                    }
                }
            }
            HStack {
                Text(filter.isDefault ? "Default: every To Do status, plus In Progress." : "Showing the statuses you picked.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                if !filter.isDefault {
                    Button("Use default") { apply(nil) }.controlSize(.small)
                }
            }
        }
    }

    private func binding(_ option: Option) -> Binding<Bool> {
        Binding(
            get: { filter.includes(status: option.name, category: option.category) },
            set: { on in
                var names = Set(options.filter { filter.includes(status: $0.name, category: $0.category) }.map(\.id))
                if on { names.insert(option.id) } else { names.remove(option.id) }
                apply(names.sorted())
            })
    }

    private func apply(_ names: [String]?) {
        Pref.setJiraStatuses(names)
        filter = Pref.jiraStatusFilter
        model.replan()
    }
}

/// Wraps chips onto as many lines as needed.
private struct ChipFlow: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0,
                      height: rows.last.map { $0.y + $0.height } ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for i in row.indices {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: bounds.minY + row.y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
        }
    }

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0; var y: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for i in subviews.indices {
            let size = subviews[i].sizeThatFits(.unspecified)
            if !rows[rows.count - 1].indices.isEmpty && rows[rows.count - 1].width + spacing + size.width > width {
                let last = rows[rows.count - 1]
                rows.append(Row(y: last.y + last.height + spacing))
            }
            let gap = rows[rows.count - 1].indices.isEmpty ? 0 : spacing
            rows[rows.count - 1].indices.append(i)
            rows[rows.count - 1].width += gap + size.width
            rows[rows.count - 1].height = max(rows[rows.count - 1].height, size.height)
        }
        return rows.filter { !$0.indices.isEmpty }
    }
}
