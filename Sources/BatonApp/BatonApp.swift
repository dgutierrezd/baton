import AppKit
import BatonCore
import BatonUI
import ServiceManagement
import SwiftUI

@main
struct BatonApp: App {
    @NSApplicationDelegateAdaptor(BatonAppDelegate.self) private var delegate
    @State private var model: BatonModel
    @State private var task: TaskWindowModel
    @State private var ai: AIController
    @State private var ask: AskPanelController
    @State private var clipboard: ClipboardPanelController

    init() {
        NSApplication.shared.setActivationPolicy(.accessory)
        let model = BatonModel()
        let ai = AIController(app: model)
        _model = State(initialValue: model)
        _task = State(initialValue: TaskWindowModel(app: model))
        _ai = State(initialValue: ai)
        _ask = State(initialValue: AskPanelController(ai: ai, model: model))
        _clipboard = State(initialValue: ClipboardPanelController(ai: ai))
    }

    var body: some Scene {
        MenuBarExtra {
            PlanPopover(model: model)
        } label: {
            BatonMenuBarLabel(model: model, task: task, ask: ask, clipboard: clipboard)
        }
        .menuBarExtraStyle(.window)

        Window("Baton Settings", id: "settings") {
            SettingsView(model: model, ask: ask)
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)

        // One window, one ticket at a time; the switcher in its toolbar changes the ticket.
        Window("Task", id: TaskWindowScene.id) {
            TaskWindowScene(model: model, task: task)
        }
        .defaultSize(width: 820, height: 560)
        .windowResizability(.contentMinSize)
        .windowToolbarStyle(.unified(showsTitle: false))
    }
}

/// The menu-bar item. It's always on screen, so it also starts the model and hands the Task window model a
/// way to open its window (for the ⌃⌥B hot key and Start), then registers the hot key.
private struct BatonMenuBarLabel: View {
    let model: BatonModel
    let task: TaskWindowModel
    let ask: AskPanelController
    let clipboard: ClipboardPanelController
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        MenuBarLabel(attention: model.plan.attention(claude: Array(ClaudeSessions.shared.byKey.values)), loaded: model.lastRefresh != nil,
                     flow: FlowController.shared.menuBarText)
            .task {
                SetupChecklistController.shared.model = model
                SetupChecklistController.shared.openSettings = {
                    openWindow(id: "settings")
                    NSApp.activate()
                }
                IntroWindowController.shared.showOnLaunch()
                FlowController.shared.start()
                MorningBriefController.shared.model = model
                MorningBriefController.shared.start()
                ClaudeSessions.shared.start()
                task.showWindow = {
                    openWindow(id: TaskWindowScene.id)
                    NSApp.activate()
                }
                task.applyHotKeyPreference()
                ask.openSettings = {
                    openWindow(id: "settings")
                    NSApp.activate()
                }
                ask.applyHotKeyPreference()
                clipboard.applyHotKeyPreference()
                model.start()
            }
    }
}

/// Maps the live models into the value-driven `TaskWindowView`.
struct TaskWindowScene: View {
    static let id = "task"
    let model: BatonModel
    let task: TaskWindowModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        TaskWindowView(
            state: task.state(),
            actions: TaskActions(
                select: { task.select($0) },
                setChecked: { task.setChecked($0, $1, $2) },
                saveNotes: { task.saveNotes($0, $1) },
                reload: { task.reload() },
                copy: { model.copyToClipboard($0, announce: true) }),
            plan: model.planActions(
                openSettings: {
                    openWindow(id: "settings")
                    NSApp.activate()
                },
                openTask: { task.select($0) }))
        .background(WindowFrameAutosave(name: "BatonTaskWindow"))
        // Opened from the Window menu or restored with nothing chosen: start where you left off.
        .onAppear { task.selectWhereWasIIfEmpty() }
    }
}

/// Remembers the window's frame across launches.
private struct WindowFrameAutosave: NSViewRepresentable {
    let name: String
    func makeNSView(context: Context) -> NSView { AutosaveView(name: name) }
    func updateNSView(_ nsView: NSView, context: Context) {}

    final class AutosaveView: NSView {
        let name: String
        init(name: String) { self.name = name; super.init(frame: .zero) }
        required init?(coder: NSCoder) { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, window.frameAutosaveName != name else { return }
            window.setFrameUsingName(name)
            window.setFrameAutosaveName(name)
        }
    }
}

/// `baton://` links (Info.plist CFBundleURLTypes): `baton://demo` shows a sample "something new" card,
/// `baton://brief` today's morning brief, `baton://open` the popover.
final class BatonAppDelegate: NSObject, NSApplicationDelegate {
    func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated {
            for url in urls where url.scheme == "baton" {
                switch url.host() {
                case "demo": NewsPopup.shared.showDemo()
                case "brief": MorningBriefController.shared.show()
                case "login": try? SMAppService.mainApp.register()   // Open at login (Settings → General)
                case "open": StatusItem.click()
                default: break
                }
            }
        }
    }
}
