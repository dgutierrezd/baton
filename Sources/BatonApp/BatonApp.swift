import AppKit
import BatonCore
import BatonUI
import SwiftUI

@main
struct BatonApp: App {
    @State private var model = BatonModel()

    init() { NSApplication.shared.setActivationPolicy(.accessory) }

    var body: some Scene {
        MenuBarExtra {
            PlanPopover(model: model)
        } label: {
            MenuBarLabel(attention: model.plan.attention(), loaded: model.lastRefresh != nil)
                .task { model.start() }
        }
        .menuBarExtraStyle(.window)

        Window("Baton Settings", id: "settings") {
            SettingsView(model: model)
        }
        .windowResizability(.contentSize)
    }
}
