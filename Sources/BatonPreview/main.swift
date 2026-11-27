import AppKit
import BatonCore
import BatonUI
import SwiftUI

// Renders the popover from sample data to PNGs, in light and dark.
//   swift run BatonPreview <out-dir> [screen-height]
// Debug tool only; not part of the app bundle.

let args = CommandLine.arguments
let outDir = URL(fileURLWithPath: args.count > 1 ? args[1] : FileManager.default.currentDirectoryPath)
let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
let screenHeight = args.count > 2 ? CGFloat(Double(args[2]) ?? PopoverMetrics.visibleScreenHeight) : PopoverMetrics.visibleScreenHeight
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

struct Scenario {
    let name: String
    let state: PlanState
    var collapsed: [String] = []
    /// Overrides the screen height (to force the list under or over the cap).
    var screen: CGFloat? = nil
    var selection: String? = nil
}

let now = SampleData.now
func loaded(_ plan: Plan, ago: Double = 120) -> PlanState { PlanState(plan: plan, lastRefresh: now.addingTimeInterval(-ago), now: now) }
/// Roomy enough that the medium plan fits; small enough that the long one hits the cap.
let roomy: CGFloat = 1_400, small: CGFloat = 900

let scenarios: [Scenario] = [
    Scenario(name: "long", state: loaded(SampleData.long)),
    Scenario(name: "medium", state: loaded(SampleData.medium), screen: roomy),
    Scenario(name: "short", state: loaded(SampleData.short, ago: 40)),
    // Collapse below the cap: the popover shrinks to its content.
    Scenario(name: "below-cap-expanded", state: loaded(SampleData.medium), screen: roomy),
    Scenario(name: "below-cap-collapsed", state: loaded(SampleData.medium), collapsed: ["later"], screen: roomy),
    // Collapse above the cap: still more than fits (stays at the cap and scrolls), then less (shrinks).
    Scenario(name: "above-cap-expanded", state: loaded(SampleData.long), screen: small),
    Scenario(name: "above-cap-collapsed-one", state: loaded(SampleData.long), collapsed: ["now"], screen: small),
    Scenario(name: "above-cap-collapsed-most", state: loaded(SampleData.long), collapsed: ["now", "later", "waiting"], screen: small),
    Scenario(name: "keyboard-selection", state: loaded(SampleData.medium), screen: roomy,
             selection: SampleData.medium.later.first.map(\.id)),
    Scenario(name: "custom-statuses", state: {
        var s = loaded(SampleData.plan(GitHubSnapshot(viewer: "me"), mine: SampleData.realStatusMix, linked: []))
        s.jiraStatusesAreDefault = false
        return s
    }()),
    Scenario(name: "slack-only", state: loaded(SampleData.slackOnly)),
    Scenario(name: "promises", state: {
        var plan = SampleData.medium
        let promises = [
            Promise(channelId: "D3", ts: "4", teamId: "T", to: "Harold Sipe", text: "Can you check QL-1937 when you get a chance?",
                    title: "Check QL-1937 with the care-center team before the release", askedBy: "Harold Sipe",
                    made: now.addingTimeInterval(-4 * 86_400), due: now.addingTimeInterval(-3 * 86_400), duePhrase: ""),
            Promise(channelId: "D1", ts: "1", teamId: "T", to: "Priya", text: "I'll look over the rollout plan after lunch",
                    title: "Look over the rollout plan", made: now.addingTimeInterval(-14_400), due: now.addingTimeInterval(-1_800),
                    duePhrase: "after lunch"),
            Promise(channelId: "C1", ts: "2", teamId: "T", to: "#design-crit", text: "Let me check the empty state on small phones",
                    title: "Check the empty state on small phones", made: now.addingTimeInterval(-3_600),
                    due: now.addingTimeInterval(3 * 3_600), duePhrase: ""),
            Promise(channelId: "D2", ts: "3", teamId: "T", to: "Diego", text: "Te aviso mañana",
                    title: "Avisarle a Diego", made: now, due: now.addingTimeInterval(26 * 3_600), duePhrase: "mañana"),
        ]
        plan.promises = Planner.build(github: GitHubSnapshot(viewer: "me"), myIssues: [], linkedIssues: [:],
                                      promises: promises, now: now).promises
        return loaded(plan)
    }()),
    Scenario(name: "claude-status", state: {
        var s = loaded(SampleData.medium)
        let keys = SampleData.medium.later.compactMap(\.issue?.key)
        if keys.count > 2 {
            s.claude[keys[0]] = ClaudeSessionStatus(key: keys[0], phase: .planReady, since: now)
            s.claude[keys[1]] = ClaudeSessionStatus(key: keys[1], phase: .working, since: now)
            s.claude[keys[2]] = ClaudeSessionStatus(key: keys[2], phase: .finished, since: now)
        }
        return s
    }(), screen: roomy),
    Scenario(name: "finish-sheet", state: {
        var s = loaded(SampleData.medium)
        let issue = SampleData.medium.later.compactMap(\.issue).first!
        let commits = ["feat: move invoice generation to a queue", "test: cover the worker retries"]
        s.finish = FinishDraft(issue: issue, repo: "acme/web", branch: "sam/acme-297-invoice-job", base: "main", commits: commits,
                               unpushed: 1, title: FinishPR.title(for: issue),
                               body: FinishPR.body(issue: issue, commits: commits,
                                                   plan: "## Context\nInvoices are generated in the request, which times out for big accounts. Move generation to a background job."),
                               loading: false)
        return s
    }(), screen: roomy),
    Scenario(name: "start-sheet", state: {
        var s = loaded(SampleData.medium)
        s.startWork = SampleData.startDraft
        return s
    }(), screen: roomy),
    Scenario(name: "start-sheet-loading", state: {
        var s = loaded(SampleData.medium)
        s.startWork = SampleData.startDraft
        s.startWork?.base = nil
        s.startWork?.branch = "sam/acme 331"
        return s
    }(), screen: roomy),
    Scenario(name: "standup-sheet", state: {
        var s = loaded(SampleData.medium)
        s.standup = SampleData.standupDraft
        return s
    }(), screen: roomy),
    Scenario(name: "start-done", state: {
        var s = loaded(SampleData.medium)
        s.actionMessage = "Created sam/acme-331-investigate-slow-cold-start-on from main. ACME-331 → In Progress. Copied the git switch command; paste it in Terminal."
        return s
    }(), screen: roomy),
    // Rows you just acted on, a moment before they close up (merge, Slack snooze and handled).
    Scenario(name: "leaving", state: {
        var s = loaded(SampleData.medium)
        s.actionMessage = "Merging web#1412…"
        let rows = SampleData.medium.now
        if let merge = rows.first(where: { $0.kind == .merge }) {
            s.leaving[merge.id] = RowExit(symbol: "checkmark.circle.fill", label: "Merging…")
        }
        let slack = rows.filter { $0.kind == .slack }
        if let first = slack.first { s.leaving[first.id] = RowExit(symbol: "moon.zzz.fill", label: "Snoozed for 2 hours", positive: false) }
        if slack.count > 1 { s.leaving[slack[1].id] = RowExit(symbol: "checkmark.circle.fill", label: "Marked handled") }
        return s
    }(), screen: roomy),
    Scenario(name: "empty", state: PlanState(lastRefresh: now.addingTimeInterval(-300), now: now)),
    Scenario(name: "loading", state: PlanState(refreshing: true, now: now)),
    Scenario(name: "errors", state: PlanState(
        plan: SampleData.short, lastRefresh: now.addingTimeInterval(-900),
        githubError: "The request timed out. Check your connection and try again.",
        jiraConfigured: false, actionMessage: "Merging web#1412…", now: now)),
    Scenario(name: "jira-error", state: PlanState(
        plan: SampleData.short, lastRefresh: now.addingTimeInterval(-60),
        jiraError: "Jira returned 401 Unauthorized. Your API token may have expired.",
        actionMessage: "Couldn't merge web#1408: Base branch was modified.", now: now)),
]

func freshDefaults(_ scenario: Scenario) -> UserDefaults {
    let defaults = UserDefaults(suiteName: "baton.preview")!
    defaults.removePersistentDomain(forName: "baton.preview")
    for id in scenario.collapsed { defaults.set(true, forKey: "section.collapsed.\(id)") }
    return defaults
}

@MainActor
func planView(_ s: Scenario) -> PlanView {
    PlanView(state: s.state, actions: .inert, screenHeight: s.screen ?? screenHeight, selection: s.selection)
}

@MainActor
func write(_ cg: CGImage, _ name: String) throws {
    let url = outDir.appendingPathComponent(name)
    try NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])!.write(to: url)
    print("\(url.path)  \(cg.width / 2)x\(cg.height / 2)pt")
}

@MainActor
func render(_ scenario: Scenario, dark: Bool) throws {
    let defaults = freshDefaults(scenario)
    app.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    let view = planView(scenario)
        .defaultAppStorage(defaults)
        .environment(\.planViewStaticList, true)
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.colorScheme, dark ? .dark : .light)
    let renderer = ImageRenderer(content: view)
    renderer.scale = 2
    for _ in 0..<3 {
        _ = renderer.nsImage
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    }
    guard let cg = renderer.cgImage else { throw NSError(domain: "render", code: 1) }
    try write(cg, "baton-\(scenario.name)-\(dark ? "dark" : "light").png")
}

/// Real AppKit rendering (buttons, menus and the ScrollView included): host the view in an off-screen window.
@MainActor
func renderNative(_ scenario: Scenario, dark: Bool) throws {
    let defaults = freshDefaults(scenario)
    let host = NSHostingView(rootView: planView(scenario)
        .defaultAppStorage(defaults)
        .background(Color(nsColor: .windowBackgroundColor)))
    let window = NSWindow(contentRect: NSRect(x: -5_000, y: -5_000, width: PopoverMetrics.width, height: 400),
                          styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.backgroundColor = .windowBackgroundColor
    window.contentView = host
    window.orderFrontRegardless()
    for _ in 0..<6 {
        host.layoutSubtreeIfNeeded()
        window.setContentSize(host.fittingSize)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    }
    host.layoutSubtreeIfNeeded()
    guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw NSError(domain: "render", code: 2) }
    host.cacheDisplay(in: host.bounds, to: rep)
    window.orderOut(nil)
    let url = outDir.appendingPathComponent("baton-\(scenario.name)-\(dark ? "dark" : "light")-native.png")
    try rep.representation(using: .png, properties: [:])!.write(to: url)
    print("\(url.path)  \(Int(host.bounds.width))x\(Int(host.bounds.height))pt  (screen \(Int(scenario.screen ?? screenHeight))pt, cap \(Int((scenario.screen ?? screenHeight) * PopoverMetrics.screenFraction))pt)")
}

/// The menu-bar item in each state, on a light and a dark bar.
@MainActor
func renderMenuBar() throws {
    let overdue = SampleData.plan(GitHubSnapshot(viewer: "me"), mine: SampleData.realStatusMix, linked: [])
    let states: [(String, Plan.Attention, Bool)] = [
        ("loading", Plan.Attention(count: 0, tone: .calm), false),
        ("clear", Plan.Attention(count: 0, tone: .calm), true),
        ("calm", Plan.Attention(count: 3, tone: .calm), true),
        ("ready", Plan.Attention(count: 2, tone: .ready), true),
        ("overdue", overdue.attention(now: now), true),
    ]
    for dark in [false, true] {
        app.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let strip = HStack(spacing: 24) {
            ForEach(states, id: \.0) { name, attention, loaded in
                VStack(spacing: 6) {
                    MenuBarLabel(attention: attention, loaded: loaded).font(.system(size: 13))
                    Text(name).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .padding(12)
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.colorScheme, dark ? .dark : .light)
        let renderer = ImageRenderer(content: strip)
        renderer.scale = 2
        guard let cg = renderer.cgImage else { throw NSError(domain: "render", code: 3) }
        try write(cg, "baton-menubar-\(dark ? "dark" : "light").png")
    }
}

/// The Task window, natively in a real titled window (so the toolbar renders), light and dark.
@MainActor
func renderTask(_ name: String, _ state: TaskWindowState, dark: Bool, size: NSSize = NSSize(width: 820, height: 560)) throws {
    let controller = NSHostingController(rootView: TaskWindowView(state: state, actions: .inert, plan: .inert))
    let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -6_000, y: -6_000), size: size),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
    window.contentViewController = controller
    window.toolbarStyle = .unified
    window.titleVisibility = .hidden   // as the app's `.windowToolbarStyle(.unified(showsTitle: false))`
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.setContentSize(size)
    window.orderFrontRegardless()
    for _ in 0..<8 {
        window.setContentSize(size)
        window.contentView?.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    }
    guard let frame = window.contentView?.superview else { throw NSError(domain: "render", code: 4) }
    guard let rep = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) else { throw NSError(domain: "render", code: 5) }
    frame.cacheDisplay(in: frame.bounds, to: rep)
    window.orderOut(nil)
    let url = outDir.appendingPathComponent("task-\(name)-\(dark ? "dark" : "light").png")
    try rep.representation(using: .png, properties: [:])!.write(to: url)
    print("\(url.path)  \(Int(frame.bounds.width))x\(Int(frame.bounds.height))pt")
}

let taskScenarios: [(String, TaskWindowState)] = [
    ("full", SampleData.taskFull),
    ("empty", SampleData.taskEmpty),
    ("loading", SampleData.taskLoading),
    ("picker", SampleData.taskPicker),
]

MainActor.assumeIsolated {
    // `BatonPreview <dir> flow` renders only the Flow guard row (FlowPreviews.swift).
    if args.count > 2, args[2] == "flow" {
        renderFlowPreviews()
        exit(0)
    }
    if args.count > 2, args[2] == "appicon" {
        do { try renderAppIcon() } catch { print("failed: \(error)"); exit(1) }
        exit(0)
    }
    if args.count > 2, args[2] == "news" {
        renderNewsPreviews()
        renderMorningBriefPreview()
        exit(0)
    }
    if args.count > 2, args[2] == "intro" {
        renderIntroPreviews()
        exit(0)
    }
    if args.count > 2, args[2] == "setup" {
        renderSetupPreviews()
        exit(0)
    }
    if args.count > 2, args[2] == "clipboard" {
        renderClipboardPreviews()
        exit(0)
    }
    // `BatonPreview <dir> ai` renders only the on-device AI panels.
    if args.count > 2, args[2] == "ai" {
        renderAIPreviews()
        exit(0)
    }
    // `BatonPreview <dir> task` renders only the Task window.
    if args.count > 2, args[2] == "task" {
        for (name, state) in taskScenarios {
            for dark in [false, true] {
                do { try renderTask(name, state, dark: dark) } catch { print("failed task \(name): \(error)") }
            }
        }
        do { try renderTask("full-tall", SampleData.taskFull, dark: true, size: NSSize(width: 820, height: 1_240)) }
        catch { print("failed task tall: \(error)") }
        do { try renderTask("full-narrow", SampleData.taskFull, dark: false, size: NSSize(width: 700, height: 600)) }
        catch { print("failed task narrow: \(error)") }
        exit(0)
    }
    print("visible screen height: \(screenHeight)pt, popover cap ≈ \(Int(screenHeight * PopoverMetrics.screenFraction))pt")
    for s in scenarios {
        for dark in [false, true] {
            do {
                try render(s, dark: dark)
                try renderNative(s, dark: dark)
            } catch { print("failed \(s.name): \(error)") }
        }
    }
    do { try renderMenuBar() } catch { print("failed menu bar: \(error)") }
    UserDefaults(suiteName: "baton.preview")?.removePersistentDomain(forName: "baton.preview")
}
