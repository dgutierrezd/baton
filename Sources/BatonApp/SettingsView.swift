import BatonCore
import BatonUI
import SwiftUI

struct SettingsView: View {
    let model: BatonModel
    let ask: AskPanelController
    @AppStorage(Pref.githubSource) private var githubSource = "cli"
    @AppStorage(Pref.orgs) private var orgs = "quilthealth"
    @AppStorage(Pref.jiraSite) private var jiraSite = Pref.defaultJiraSite
    @AppStorage(Pref.jiraEmail) private var jiraEmail = ""
    @AppStorage(Pref.morningHour) private var morningHour = Pref.defaultMorningHour
    @AppStorage(Pref.startRepo) private var startRepo = Pref.defaultStartRepo
    @AppStorage(Pref.branchPrefix) private var branchPrefix = ""
    @AppStorage(Pref.claudePlanOnStart) private var claudePlanOnStart = true
    @AppStorage(Pref.launchSplash) private var launchSplash = true
    @AppStorage(Pref.localRepoPath) private var localRepoPath = ""
    @AppStorage(Pref.slackThresholdHours) private var slackHours = Pref.defaultSlackThresholdHours
    @AppStorage(Pref.slackLookbackDays) private var slackDays = Pref.defaultSlackLookbackDays
    @AppStorage(Pref.slackStandupChannel) private var slackChannel = ""
    @AppStorage(Pref.openTaskAfterStart) private var openTaskAfterStart = Pref.defaultOpenTaskAfterStart
    @AppStorage(Pref.taskHotKey) private var taskHotKey = Pref.defaultTaskHotKey
    @AppStorage(Pref.aiReply) private var aiReply = Pref.defaultAIFeature
    @AppStorage(Pref.aiNudge) private var aiNudge = Pref.defaultAIFeature
    @AppStorage(Pref.aiAsk) private var aiAsk = Pref.defaultAIFeature
    @AppStorage(Pref.aiPolish) private var aiPolish = Pref.defaultAIFeature
    @AppStorage(Pref.aiWhy) private var aiWhy = Pref.defaultAIFeature
    @AppStorage(Pref.aiTicketCheck) private var aiTicketCheck = Pref.defaultAIFeature
    @AppStorage(Pref.aiVoice) private var aiVoice = Pref.defaultAIFeature
    @AppStorage(Pref.aiClipboard) private var aiClipboard = Pref.defaultAIFeature
    @AppStorage(Pref.clipboardHotKey) private var clipboardHotKey = ClipboardHotKey.shiftCommandV.rawValue
    @AppStorage(Pref.askHotKey) private var askHotKey = Pref.defaultAskHotKey.rawValue
    @State private var githubToken = ""
    @State private var jiraToken = ""
    @State private var slackToken = ""
    @State private var hasJiraToken = Keychain.get(Pref.jiraTokenAccount) != nil
    @State private var hasGitHubToken = Keychain.get(Pref.githubTokenAccount) != nil
    @State private var hasSlackToken = Keychain.get(Pref.slackTokenAccount) != nil
    @State private var slackResult: (ok: Bool, message: String)?
    @State private var testingSlack = false
    @State private var saving = false
    @State private var result: (ok: Bool, message: String)?

    @AppStorage(Pref.settingsPane) private var pane = "accounts"
    @State private var githubLogin: String?
    @State private var githubChecked = false

    static let panes = [
        SettingsPane(id: "accounts", title: "Accounts", symbol: "person.crop.circle"),
        SettingsPane(id: "start", title: "Start work", symbol: "arrow.triangle.branch"),
        SettingsPane(id: "ai", title: "AI", symbol: "sparkles"),
        SettingsPane(id: "clipboard", title: "Clipboard", symbol: "doc.on.clipboard"),
        SettingsPane(id: "flow", title: "Flow", symbol: "leaf"),
        SettingsPane(id: "general", title: "General", symbol: "gearshape"),
    ]

    var body: some View {
        SettingsShell(panes: Self.panes, selection: $pane) {
            switch pane {
            case "start": startPane
            case "ai": aiPane
            case "clipboard": clipboardPane
            case "flow": flowPane
            case "general": generalPane
            default: accountsPane
            }
        } footer: {
            saveBar
        }
    }

    // MARK: Panes

    private var accountsPane: some View {
        VStack(spacing: 0) {
            SettingsPaneHeader("Accounts", subtitle: "Where Baton reads your reviews, tickets and messages. Read-only unless you confirm.")
            Form {
                Section {
                    ConnectionStatusRow(symbol: "chevron.left.forwardslash.chevron.right", title: "GitHub", status: githubStatus)
                    Picker("Sign-in", selection: $githubSource) {
                        Text("Use my GitHub CLI login (gh)").tag("cli")
                        Text("Personal access token").tag("token")
                    }
                    if githubSource == "token" {
                        SecureField(hasGitHubToken ? "Token saved — paste to replace" : "ghp_… / github_pat_…", text: $githubToken)
                    }
                    TextField("Only these orgs", text: $orgs, prompt: Text("comma-separated, empty = all"))
                }
                Section {
                    ConnectionStatusRow(symbol: "ticket", title: "Jira", status: jiraStatus)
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
                Section {
                    ConnectionStatusRow(symbol: "number", title: "Slack", status: slackStatus) {
                        HStack(spacing: 6) {
                            if hasSlackToken {
                                Button("Disconnect", role: .destructive, action: disconnectSlack)
                                    .buttonStyle(PillButtonStyle())
                            }
                            Button(action: testSlack) {
                                if testingSlack { ProgressView().controlSize(.mini) } else { Text("Test") }
                            }
                            .buttonStyle(PillButtonStyle())
                            .disabled(testingSlack || (!hasSlackToken && slackToken.trimmed.isEmpty))
                        }
                    }
                    SecureField("User token", text: $slackToken,
                                prompt: Text(hasSlackToken ? "Saved — paste a new one to replace" : "xoxp-…"))
                    Stepper("Unanswered after \(slackHours) hour\(slackHours == 1 ? "" : "s")", value: $slackHours, in: 1...24)
                    Stepper("Look back \(slackDays) day\(slackDays == 1 ? "" : "s")", value: $slackDays, in: 1...14)
                    TextField("Standup channel", text: $slackChannel, prompt: Text("#standup — leave empty to only copy"))
                    DisclosureGroup("How to connect Slack") {
                        Text(Self.slackHelp)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                        Link("Open api.slack.com/apps", destination: URL(string: "https://api.slack.com/apps")!)
                            .font(.caption)
                    }
                } footer: {
                    Text("Optional. Shows DMs and @-mentions you haven't answered. Read-only: Baton never sends, reacts or marks anything read. Posting a standup always asks first.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        }
        .task(id: githubSource) { await loadGitHubLogin() }
    }

    private var startPane: some View {
        VStack(spacing: 0) {
            SettingsPaneHeader("Start work", subtitle: "What “Start…” creates, and the task window it opens.")
            Form {
                Section {
                    TextField("Repository", text: $startRepo, prompt: Text(Pref.defaultStartRepo))
                    TextField("Branch prefix", text: $branchPrefix,
                              prompt: Text(model.inferredBranchPrefix.map { "\($0) (from your PRs)" } ?? "from your PR branches"))
                    Toggle("Plan with Claude Code after Start", isOn: $claudePlanOnStart)
                    if claudePlanOnStart {
                        TextField("Local folder", text: $localRepoPath,
                                  prompt: Text((Pref.defaultLocalRepoPath as NSString).abbreviatingWithTildeInPath))
                        if Pref.claudeFolder == nil {
                            ResultLine(ok: false, message: "No git repository at \((Pref.localRepoPathValue as NSString).abbreviatingWithTildeInPath)")
                        }
                    }
                } footer: {
                    Text("“Start…” on a ticket creates \(exampleBranch) from the repo's default branch, moves it to In Progress, and opens Terminal in your local folder with Claude Code in plan mode: it reads the ticket through the Atlassian MCP and the designs through the Figma MCP, and nothing changes until you approve its plan.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section {
                    Toggle("Open the task window after Start", isOn: $openTaskAfterStart)
                    Toggle("⌃⌥B opens your current task from anywhere", isOn: $taskHotKey)
                        .onChange(of: taskHotKey) { model.task?.applyHotKeyPreference() }
                    if taskHotKey, let error = model.task?.hotKeyError {
                        ResultLine(ok: false, message: error)
                    }
                } header: {
                    Text("Task window")
                } footer: {
                    Text("Click a ticket in the popover (or select it and press ⌘O) to open it with its description, PRs and Slack conversations. Checklist ticks and notes stay on this Mac.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        }
    }

    private var aiPane: some View {
        VStack(spacing: 0) {
            SettingsPaneHeader("AI", subtitle: "Apple Intelligence, on this Mac. Free, private, and nothing happens without your click.")
            Form {
                AISettingsSection(availability: model.ai?.availability ?? .needsNewerMacOS,
                                  hotKeys: AskHotKey.allCases.map { key in .init(id: key.rawValue, label: key.note.map { "\(key.label)  (\($0))" } ?? key.label) },
                                  hotKeyError: ask.hotKeyError,
                                  reply: $aiReply, nudge: $aiNudge, ask: $aiAsk, polish: $aiPolish, why: $aiWhy,
                                  ticketCheck: $aiTicketCheck, voice: $aiVoice, hotKey: $askHotKey,
                                  applyHotKey: { ask.applyHotKeyPreference() },
                                  openSystemSettings: {
                                      NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Siri-Settings.extension")!)
                                  })
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        }
    }

    private var clipboardPane: some View {
        VStack(spacing: 0) {
            SettingsPaneHeader("Clipboard", subtitle: "Your last 50 copies, searchable, with AI actions on your Mac.")
            Form {
                Section {
                    Toggle("Clipboard history with AI actions", isOn: $aiClipboard)
                        .onChange(of: aiClipboard) { model.ai?.clipboardPanel?.applyHotKeyPreference() }
                    if aiClipboard {
                        Picker("Shortcut", selection: $clipboardHotKey) {
                            ForEach(ClipboardHotKey.allCases) { key in
                                Text(key.note.map { "\(key.label)  (\($0))" } ?? key.label).tag(key.rawValue)
                            }
                        }
                        .onChange(of: clipboardHotKey) { model.ai?.clipboardPanel?.applyHotKeyPreference() }
                    }
                    if aiClipboard, let error = model.ai?.clipboardPanel?.hotKeyError {
                        ResultLine(ok: false, message: error)
                    }
                } footer: {
                    Text("Rewrite, summarize, to-dos, table, explain, reply and translate. Copies stay in memory only and are gone when Baton quits; password-manager copies and things that look like keys are skipped. Paste needs Accessibility permission; without it, the text goes to the clipboard for ⌘V.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        }
    }

    private var flowPane: some View {
        VStack(spacing: 0) {
            SettingsPaneHeader("Flow", subtitle: "Flow guard holds interruptions and plays lo-fi while you focus.")
            Form { FlowSettingsSection() }
                .formStyle(.grouped)
                .scrollContentBackground(.hidden)
        }
    }

    private var generalPane: some View {
        VStack(spacing: 0) {
            SettingsPaneHeader("General", subtitle: "Welcome, the morning brief and the setup checklist.")
            Form {
                Section {
                    LabeledContent {
                        Button("Open…") { SetupChecklistController.shared.show() }
                            .buttonStyle(PillButtonStyle())
                    } label: {
                        Text("Setup checklist")
                        Text(Pref.bool(Pref.setupDone, default: false) ? "Completed — open it to re-check anything."
                                                                         : "Connections and permissions, with live status.")
                    }
                    Toggle("Show the Baton splash when it starts", isOn: $launchSplash)
                    LabeledContent("Intro") {
                        Button("Play again") { IntroWindowController.shared.show(.full) }
                            .buttonStyle(PillButtonStyle())
                    }
                } header: {
                    Text("Welcome")
                }
                Section("Morning brief") {
                    Stepper("Notify me after \(morningHour):00", value: $morningHour, in: 5...12)
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        }
    }

    /// Always visible: Save persists pasted tokens and trimmed fields, then tests Jira and refreshes.
    private var saveBar: some View {
        VStack(spacing: 0) {
            Color.batonHairline.frame(height: 1)
            HStack(spacing: 12) {
                if let result {
                    ResultLine(ok: result.ok, message: result.message).lineLimit(2)
                } else {
                    Label("Tokens are stored in your macOS Keychain. Baton talks only to GitHub, Jira and Slack, from this Mac.",
                          systemImage: "lock")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
                Button(action: save) {
                    if saving { ProgressView().controlSize(.mini) } else { Text("Save & refresh") }
                }
                .buttonStyle(PillButtonStyle(prominent: true, large: true))
                .keyboardShortcut(.defaultAction)
                .disabled(saving)
            }
            .padding(.horizontal, 24)
            .frame(height: 56)
        }
    }

    // MARK: Status

    private var githubStatus: ConnectionStatus {
        if let error = model.githubError { return .problem(error) }
        if githubSource == "token" {
            return hasGitHubToken ? .connected("Personal access token saved") : .notConnected("Paste a personal access token below")
        }
        if let githubLogin { return .connected("Signed in as \(githubLogin) with the GitHub CLI") }
        if GitHubCLI.path == nil { return .notConnected("Install the GitHub CLI (brew install gh), then run gh auth login") }
        return githubChecked ? .notConnected("Not signed in — run gh auth login in Terminal") : .checking("Checking your gh login…")
    }

    private var jiraStatus: ConnectionStatus {
        if let result, !saving { return result.ok ? .connected(result.message) : .problem(result.message) }
        if saving { return .checking("Testing the connection…") }
        guard model.jiraConfigured else { return .notConnected("Add your site, email and API token, then Save & refresh") }
        if let error = model.jiraError { return .problem(error) }
        return .connected(jiraEmail.trimmed.isEmpty ? "Connected" : "Connected as \(jiraEmail.trimmed)")
    }

    private var slackStatus: ConnectionStatus {
        if testingSlack { return .checking("Testing…") }
        if let slackResult { return slackResult.ok ? .connected(slackResult.message) : .problem(slackResult.message) }
        guard hasSlackToken else { return .notConnected("Not connected — optional") }
        if let error = model.slackError { return .problem(error) }
        return .connected("Token saved")
    }

    private func loadGitHubLogin() async {
        guard githubSource == "cli" else { return }
        let login = await Task.detached { () -> String? in
            guard let out = GitHubCLI.run(["api", "user", "--jq", ".login"]), out.status == 0 else { return nil }
            let s = String(decoding: out.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return s.isEmpty ? nil : s
        }.value
        githubLogin = login
        githubChecked = true
    }

    /// Persists every field (including pasted tokens and the default site), then verifies Jira.
    private func save() {
        jiraSite = jiraSite.trimmed.isEmpty ? Pref.defaultJiraSite : jiraSite.trimmed
        jiraEmail = jiraEmail.trimmed
        orgs = orgs.trimmed
        startRepo = startRepo.trimmed.isEmpty ? Pref.defaultStartRepo : startRepo.trimmed
        branchPrefix = StartWork.cleanPrefix(branchPrefix)
        slackChannel = slackChannel.trimmed
        if !slackToken.trimmed.isEmpty {
            Keychain.set(slackToken.trimmed, for: Pref.slackTokenAccount)
            slackToken = ""
            hasSlackToken = true
        }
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

extension SettingsView {
    static let slackHelp = """
    1. At api.slack.com/apps choose Create New App → From scratch, name it “Baton”, pick your workspace. It stays an internal app — nothing is published.
    2. OAuth & Permissions → User Token Scopes, add: search:read, im:read, im:history, mpim:read, mpim:history, channels:history, groups:history, users:read, reactions:read — and chat:write only if you want to post your standup.
    3. Install to Workspace (an admin may need to approve), then copy the User OAuth Token (xoxp-…) and paste it above.
    """

    private var exampleBranch: String {
        StartWork.branchName(prefix: Pref.branchPrefixValue ?? model.inferredBranchPrefix ?? "you", key: "QL-123",
                             summary: "short summary")
    }

    private func testSlack() {
        let pasted = slackToken.trimmed.isEmpty ? nil : slackToken.trimmed
        testingSlack = true
        slackResult = nil
        Task {
            slackResult = await model.testSlack(token: pasted)
            testingSlack = false
        }
    }

    private func disconnectSlack() {
        Keychain.delete(Pref.slackTokenAccount)
        hasSlackToken = false
        slackResult = nil
        model.reconfigure()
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
                    Button("Use default") { apply(nil) }.buttonStyle(PillButtonStyle())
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
