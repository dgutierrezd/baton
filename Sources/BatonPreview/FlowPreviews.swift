import AppKit
import BatonCore
import BatonUI
import SwiftUI

// `swift run BatonPreview <dir> flow` renders the popover with the Flow guard row in each state, plus the
// menu-bar label in flow, natively (real controls), light and dark.

@MainActor
let flowScenarios: [(String, FlowRowState)] = {
    let n = SampleData.now
    return [
        ("flow-auto", FlowRowState(phase: .ready(.auto), now: n, todayMinutes: 0)),
        ("flow-auto-today", FlowRowState(phase: .ready(.auto), now: n, todayMinutes: 102)),
        ("flow-in-flow", FlowRowState(phase: .inFlow(start: n.addingTimeInterval(-23 * 60), plannedEnd: nil),
                                      now: n, todayMinutes: 125, musicOn: true, volume: 0.35)),
        ("flow-timer-music-off", FlowRowState(phase: .inFlow(start: n.addingTimeInterval(-8 * 60),
                                                             plannedEnd: n.addingTimeInterval(17 * 60)),
                                              now: n, todayMinutes: 8, musicOn: false)),
        ("flow-ended", FlowRowState(phase: .ready(.auto), now: n, todayMinutes: 102,
                                    summary: "52 min in flow — your longest today")),
        ("flow-off", FlowRowState(phase: .off, now: n, musicOn: false)),
    ]
}()

@MainActor
func renderFlowPreviews() {
    for (name, flow) in flowScenarios {
        for dark in [false, true] {
            let view = PlanView(state: PlanState(plan: SampleData.short, lastRefresh: now.addingTimeInterval(-60), now: now),
                                actions: .inert, screenHeight: 1_400)
                .environment(\.flowRow, FlowRowModel(state: flow, actions: .inert))
                .defaultAppStorage(freshDefaults(Scenario(name: name, state: PlanState(now: now))))
                .background(Color(nsColor: .windowBackgroundColor))
            let host = NSHostingView(rootView: view)
            let window = NSWindow(contentRect: NSRect(x: -5_000, y: -5_000, width: PopoverMetrics.width, height: 400),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.contentView = host
            window.orderFrontRegardless()
            for _ in 0..<6 {
                host.layoutSubtreeIfNeeded()
                window.setContentSize(host.fittingSize)
                RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            }
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
            host.cacheDisplay(in: host.bounds, to: rep)
            window.orderOut(nil)
            let url = outDir.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png")
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
            print(url.path)
        }
    }
    for dark in [false, true] {
        app.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let strip = HStack(spacing: 24) {
            MenuBarLabel(attention: Plan.Attention(count: 3, tone: .calm), loaded: true, flow: "● 0:23")
            MenuBarLabel(attention: Plan.Attention(count: 0, tone: .calm), loaded: true, flow: "● 1:05")
        }
        .font(.system(size: 13))
        .padding(12)
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.colorScheme, dark ? .dark : .light)
        let renderer = ImageRenderer(content: strip)
        renderer.scale = 2
        if let cg = renderer.cgImage { try? write(cg, "flow-menubar-\(dark ? "dark" : "light").png") }
    }
}
