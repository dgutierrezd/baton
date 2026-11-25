import AppKit
import BatonCore
import BatonUI
import SwiftUI

// `swift run BatonPreview <dir> ai` — the on-device AI panels from fake data, natively rendered, light and dark.

@MainActor
func renderNativeView<V: View>(_ view: V, name: String, dark: Bool, width: CGFloat, clear: Bool = false) throws {
    let host = NSHostingView(rootView: view
        .environment(\.colorScheme, dark ? .dark : .light)
        .background(clear ? Color.clear : Color(nsColor: .windowBackgroundColor)))
    let window = NSWindow(contentRect: NSRect(x: -7_000, y: -7_000, width: width, height: 400),
                          styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.backgroundColor = clear ? (dark ? NSColor(white: 0.12, alpha: 1) : NSColor(white: 0.86, alpha: 1)) : .windowBackgroundColor
    window.contentView = host
    window.orderFrontRegardless()
    for _ in 0..<8 {
        host.layoutSubtreeIfNeeded()
        window.setContentSize(NSSize(width: width, height: host.fittingSize.height))
        RunLoop.main.run(until: Date().addingTimeInterval(0.12))
    }
    host.layoutSubtreeIfNeeded()
    guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw NSError(domain: "render", code: 6) }
    host.cacheDisplay(in: host.bounds, to: rep)
    window.orderOut(nil)
    let url = outDir.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png")
    try rep.representation(using: .png, properties: [:])!.write(to: url)
    print("\(url.path)  \(Int(host.bounds.width))x\(Int(host.bounds.height))pt")
}

@MainActor
func renderAIPreviews() {
    let roomy: CGFloat = 1_400
    func popover(_ change: (inout PlanState) -> Void) -> PlanState {
        var s = SampleData.aiPopover
        change(&s)
        return s
    }
    let popovers: [(String, PlanState)] = [
        ("ai-rows", SampleData.aiPopover),
        ("ai-rows-waiting", SampleData.aiPopover),
        ("ai-reply-streaming", popover { $0.reply = SampleData.replyStreaming }),
        ("ai-reply-done", popover { $0.reply = SampleData.replyDone }),
        ("ai-nudge", popover { $0.nudge = SampleData.nudgeDone }),
        ("ai-why", popover { $0.why = SampleData.whyDone }),
        ("ai-why-loading", popover { $0.why = SampleData.whyLoading }),
        ("ai-standup-polished", popover { $0.standup = SampleData.standupPolished }),
        ("ai-start-ticket-check", popover { $0.startWork = SampleData.startWithCheck }),
    ]
    let defaults = UserDefaults(suiteName: "baton.preview")!
    defaults.removePersistentDomain(forName: "baton.preview")
    for (name, state) in popovers {
        for dark in [false, true] {
            defaults.removePersistentDomain(forName: "baton.preview")
            if name == "ai-rows-waiting" { for id in ["later", "move"] { defaults.set(true, forKey: "section.collapsed.\(id)") } }
            do {
                try renderNativeView(PlanView(state: state, actions: .inert, screenHeight: roomy).defaultAppStorage(defaults),
                                     name: name, dark: dark, width: PopoverMetrics.width)
            } catch { print("failed \(name): \(error)") }
        }
    }
    let asks: [(String, AskState)] = [
        ("ask-idle", SampleData.askIdle),
        ("ask-streaming", SampleData.askStreaming),
        ("ask-proposals", SampleData.askProposals),
        ("ask-unavailable", SampleData.askUnavailable),
    ]
    for (name, state) in asks {
        for dark in [false, true] {
            do {
                try renderNativeView(AskBatonView(state: state, actions: .inert, plan: .inert).padding(24), name: name, dark: dark,
                                     width: AskBatonView.width + 48, clear: true)
            } catch { print("failed \(name): \(error)") }
        }
    }
    for dark in [false, true] {
        let settings = Form {
            AISettingsSection(availability: .available,
                              hotKeys: [.init(id: "a", label: "⌃⌥A"), .init(id: "s", label: "⌥Space  (Raycast, Alfred and ChatGPT often use this)")],
                              hotKeyError: nil, reply: .constant(true), nudge: .constant(true), ask: .constant(true),
                              polish: .constant(true), why: .constant(true), ticketCheck: .constant(true), voice: .constant(true),
                              hotKey: .constant("a"), applyHotKey: {}, openSystemSettings: {})
        }
        .formStyle(.grouped)
        .frame(width: 520)
        do { try renderNativeView(settings, name: "settings-ai", dark: dark, width: 520) } catch { print("failed settings: \(error)") }
    }
    defaults.removePersistentDomain(forName: "baton.preview")
}
