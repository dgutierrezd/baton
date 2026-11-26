import AppKit
import ApplicationServices
import BatonCore
import BatonUI
import EventKit
import SwiftUI

extension Pref {
    /// The setup checklist was finished with "Done" once (it stays reachable from Settings).
    static let setupDone = "setupChecklistDone"
    /// The Settings pane on screen; the checklist sets it before opening Settings at Accounts.
    static let settingsPane = "settingsPane"
}

/// The first-run setup checklist: live status for each connection and permission, one action each.
/// Re-checks whenever its window becomes key, so a fix made in Terminal or System Settings shows up on return.
@MainActor
@Observable
final class SetupChecklistController {
    static let shared = SetupChecklistController()

    @ObservationIgnored weak var model: BatonModel?
    /// Opens the Settings window (set by the app, which owns `openWindow`).
    @ObservationIgnored var openSettings: (() -> Void)?

    private(set) var state = SetupChecklistState(steps: SetupChecklistController.initialSteps)
    @ObservationIgnored private var window: NSWindow?
    @ObservationIgnored private var keyObserver: NSObjectProtocol?
    @ObservationIgnored private var generation = 0
    /// Overrides a step's detail line after its action (e.g. "Copied — paste it in Terminal") until the next check.
    @ObservationIgnored private var notes: [String: String] = [:]

    static let atlassianMCP = "claude mcp add --transport sse atlassian https://mcp.atlassian.com/v1/sse"
    static let figmaMCP = "claude mcp add --transport http figma https://mcp.figma.com/mcp"

    static var initialSteps: [SetupStep] {
        [
            SetupStep(id: "github", title: "GitHub", detail: "Checking your gh login…", status: .checking),
            SetupStep(id: "jira", title: "Jira", detail: "Testing the connection…", status: .checking),
            SetupStep(id: "slack", title: "Slack", detail: "Checking…", optional: true, status: .checking),
            SetupStep(id: "accessibility", title: "Accessibility", detail: "Checking…", status: .checking),
            SetupStep(id: "reminders", title: "Reminders", detail: "Checking…", optional: true, status: .checking),
            SetupStep(id: "ai", title: "Apple Intelligence", detail: "Checking…", status: .checking),
            SetupStep(id: "folder", title: "Local repo folder", detail: "Checking…", status: .checking),
            SetupStep(id: "claude", title: "Claude Code + MCPs", detail: "Looking for claude…", status: .checking),
        ]
    }

    // MARK: Window

    func show() {
        if window == nil {
            let host = NSHostingView(rootView: SetupChecklistHost(controller: self))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: SetupChecklistView.width, height: 600),
                                  styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isMovableByWindowBackground = true
            window.isReleasedWhenClosed = false
            window.title = "Set up Baton"
            window.contentView = host
            window.setContentSize(host.fittingSize)
            window.center()
            keyObserver = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window,
                                                                 queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.recheck() }
            }
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
        recheck()
    }

    func done() {
        Pref.defaults.set(true, forKey: Pref.setupDone)
        window?.close()
    }

    // MARK: Checks

    func recheck() {
        generation += 1
        let gen = generation
        notes = [:]
        set("accessibility", AXIsProcessTrusted()
            ? .done("Allowed — Paste puts text straight into the app you were in", action: nil)
            : .todo("Lets Clipboard AI paste back where you were. Without it, text goes to the clipboard.", action: "Allow…"))
        set("reminders", remindersStep())
        let availability = model?.ai?.availability ?? .needsNewerMacOS
        set("ai", availability.isAvailable
            ? .done("On — Baton's AI runs on this Mac", action: nil)
            : .todo(availability.message, action: "Open Settings…"))
        if let folder = Pref.claudeFolder {
            set("folder", .done("\((folder as NSString).abbreviatingWithTildeInPath) — where Start opens Claude Code", action: "Change…"))
        } else {
            set("folder", .todo("Choose your clone of \(Pref.startRepoValue) so Start → plan can open it", action: "Choose…"))
        }

        set("github", .checking("Checking your gh login…"))
        set("jira", .checking("Testing the connection…"))
        set("slack", .checking("Checking…"))
        set("claude", .checking("Looking for claude on your PATH…"))

        Task { [weak self] in
            let step = await Self.githubStep()
            self?.apply(step, to: "github", gen: gen)
        }
        Task { [weak self] in
            guard let self else { return }
            let step = await jiraStep()
            apply(step, to: "jira", gen: gen)
        }
        Task { [weak self] in
            guard let self else { return }
            let step = await slackStep()
            apply(step, to: "slack", gen: gen)
        }
        let folder = Pref.claudeFolder
        Task { [weak self] in
            let found = await Self.claudeStep(folder: folder) { progress in
                await MainActor.run { self?.apply(.checking(progress), to: "claude", gen: gen) }
            }
            self?.apply(found, to: "claude", gen: gen)
        }
    }

    /// A step's new status, detail and action.
    enum Outcome: Sendable {
        case done(String, action: String?)
        case todo(String, action: String?)
        case problem(String, action: String?)
        case checking(String)
    }

    private func apply(_ outcome: Outcome, to id: String, gen: Int) {
        guard gen == generation else { return }
        set(id, outcome)
    }

    private func set(_ id: String, _ outcome: Outcome) {
        guard let i = state.steps.firstIndex(where: { $0.id == id }) else { return }
        var step = state.steps[i]
        switch outcome {
        case .done(let d, let a): step.status = .done; step.detail = d; step.actionTitle = a
        case .todo(let d, let a): step.status = .todo; step.detail = d; step.actionTitle = a
        case .problem(let d, let a): step.status = .problem; step.detail = d; step.actionTitle = a
        case .checking(let d): step.status = .checking; step.detail = d
        }
        if let note = notes[id], step.status != .checking { step.detail = note }
        state.steps[i] = step
    }

    private func note(_ id: String, _ text: String) {
        notes[id] = text
        guard let i = state.steps.firstIndex(where: { $0.id == id }) else { return }
        state.steps[i].detail = text
    }

    private nonisolated static func githubStep() async -> Outcome {
        await Task.detached {
            let source = Pref.defaults.string(forKey: Pref.githubSource) ?? "cli"
            if source == "token" {
                return Keychain.get(Pref.githubTokenAccount) != nil
                    ? .done("Signed in with a personal access token", action: nil)
                    : .todo("Paste a personal access token in Settings, or switch to the GitHub CLI", action: "Open Settings…")
            }
            guard GitHubCLI.path != nil else {
                return .todo("Install the GitHub CLI (brew install gh), then run gh auth login", action: "Copy command")
            }
            guard GitHubCLI.token() != nil else {
                return .todo("Not signed in. Run gh auth login in Terminal — Baton uses its login", action: "Copy command")
            }
            if let out = GitHubCLI.run(["api", "user", "--jq", ".login"]), out.status == 0 {
                let login = String(decoding: out.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                if !login.isEmpty { return .done("Signed in as \(login) with the GitHub CLI", action: nil) }
            }
            return .done("Signed in with the GitHub CLI", action: nil)
        }.value
    }

    private func jiraStep() async -> Outcome {
        guard let model else { return .todo("Add your site, email and API token", action: "Open Settings…") }
        guard model.jiraConfigured else { return .todo("Add your site, email and API token in Settings", action: "Open Settings…") }
        let result = await model.testJira()
        return result.ok ? .done(result.message, action: nil) : .problem(result.message, action: "Open Settings…")
    }

    private func slackStep() async -> Outcome {
        guard let model, Keychain.get(Pref.slackTokenAccount) != nil else {
            return .todo("Shows the DMs and mentions you owe. Needs a user token", action: "Open Settings…")
        }
        let result = await model.testSlack(token: nil)
        return result.ok ? .done(result.message, action: nil) : .problem(result.message, action: "Open Settings…")
    }

    private func remindersStep() -> Outcome {
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .fullAccess, .authorized:
            return .done("Allowed — to-dos from Clipboard AI go to Reminders", action: nil)
        case .notDetermined:
            return .todo("Lets Clipboard AI add to-dos to Reminders", action: "Allow…")
        case .denied, .restricted, .writeOnly:
            return .problem("Not allowed. Turn on Baton in Privacy & Security › Reminders", action: "Open Settings…")
        @unknown default:
            return .todo("Lets Clipboard AI add to-dos to Reminders", action: "Allow…")
        }
    }

    /// `claude` on the login-shell PATH, then `claude mcp list` in the repo folder (slow: it connects to each server).
    private nonisolated static func claudeStep(folder: String?, progress: @escaping @Sendable (String) async -> Void) async -> Outcome {
        let path = await Task.detached { Shell.run("command -v claude", timeout: 10) }.value
        guard let path, path.status == 0, !path.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .todo("Claude Code isn't installed (or not on your login shell's PATH)", action: "Copy install")
        }
        guard let folder else {
            return .todo("Found claude. Choose your repo folder above to check its MCP servers", action: nil)
        }
        await progress("Asking claude which MCP servers are connected…")
        let list = await Task.detached { Shell.run("claude mcp list", cwd: folder, timeout: 45) }.value
        guard let list else { return .problem("claude mcp list didn't finish. Try Check again", action: "Copy commands") }
        let lines = list.output.split(separator: "\n").map { $0.lowercased() }
        func connected(_ name: String) -> Bool {
            lines.contains { $0.contains(name) && $0.contains("✔") && $0.contains("connected") }
        }
        let missing = [("Atlassian", connected("atlassian")), ("Figma", connected("figma"))].filter { !$0.1 }.map(\.0)
        if missing.isEmpty { return .done("Atlassian and Figma MCP servers are connected", action: nil) }
        return .todo("\(missing.joined(separator: " and ")) MCP not connected. Add it, then run /mcp in Claude Code to sign in",
                     action: "Copy commands")
    }

    // MARK: Actions

    func perform(_ id: String) {
        switch id {
        case "github":
            if Pref.defaults.string(forKey: Pref.githubSource) == "token" { openAccounts(); return }
            let command = GitHubCLI.path == nil ? "brew install gh && gh auth login" : "gh auth login"
            copy(command)
            note(id, "Copied “\(command)” — paste it in Terminal, then come back")
        case "jira", "slack":
            openAccounts()
        case "accessibility":
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        case "reminders":
            if EKEventStore.authorizationStatus(for: .reminder) == .notDetermined {
                EKEventStore().requestFullAccessToReminders { _, _ in
                    Task { @MainActor in SetupChecklistController.shared.recheck() }
                }
            } else {
                open("x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders")
            }
        case "ai":
            open("x-apple.systempreferences:com.apple.Siri-Settings.extension")
        case "folder":
            chooseFolder()
        case "claude":
            let installed = state.steps.first { $0.id == "claude" }?.actionTitle != "Copy install"
            if installed {
                copy("\(Self.atlassianMCP)\n\(Self.figmaMCP)\n# then run: claude, and type /mcp to sign in to each")
                note(id, "Copied the two claude mcp add commands. Run them in your repo, then /mcp in Claude Code to sign in")
            } else {
                copy("curl -fsSL https://claude.ai/install.sh | bash")
                note(id, "Copied the install command — paste it in Terminal")
            }
        default:
            break
        }
    }

    private func openAccounts() {
        Pref.defaults.set("accounts", forKey: Pref.settingsPane)
        openSettings?()
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Choose your local clone of \(Pref.startRepoValue)"
        panel.directoryURL = URL(fileURLWithPath: Pref.localRepoPathValue).deletingLastPathComponent()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Pref.defaults.set((url.path as NSString).abbreviatingWithTildeInPath, forKey: Pref.localRepoPath)
        recheck()
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func open(_ url: String) {
        if let url = URL(string: url) { NSWorkspace.shared.open(url) }
    }
}

/// Observes the controller and feeds the value-driven view.
private struct SetupChecklistHost: View {
    let controller: SetupChecklistController

    var body: some View {
        SetupChecklistView(state: controller.state,
                           actions: SetupChecklistActions(perform: { controller.perform($0) },
                                                          recheck: { controller.recheck() },
                                                          done: { controller.done() }))
    }
}

/// Runs a command in the user's login shell (so PATH matches Terminal) with a timeout. Blocking: call off main.
enum Shell {
    static func run(_ command: String, cwd: String? = nil, timeout: TimeInterval) -> (status: Int32, output: String)? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-lc", command]
        if let cwd { p.currentDirectoryURL = URL(fileURLWithPath: cwd) }
        let out = Pipe()
        p.standardOutput = out
        p.standardError = out
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        // Drain the pipe while it runs, so a chatty command can't fill the buffer and stall.
        let box = OutputBox()
        let finished = DispatchSemaphore(value: 0)
        let reader = out.fileHandleForReading
        DispatchQueue.global(qos: .utility).async {
            box.set(reader.readDataToEndOfFile())
            finished.signal()
        }
        let deadline = Date().addingTimeInterval(timeout)
        while p.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.1)
        }
        if p.isRunning {
            p.terminate()
            return nil
        }
        _ = finished.wait(timeout: .now() + 2)
        let data = box.get()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}

private final class OutputBox: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    func set(_ d: Data) { lock.withLock { data = d } }
    func get() -> Data { lock.withLock { data } }
}
