import AppKit
import BatonCore
import SwiftUI

@main
struct BatonApp: App {
    @State private var model = BatonModel()

    init() { NSApplication.shared.setActivationPolicy(.accessory) }

    var body: some Scene {
        MenuBarExtra {
            PlanView(model: model)
        } label: {
            let count = model.plan.now.count
            Label(count > 0 ? "\(count)" : "", systemImage: count > 0 ? "flag.checkered" : "checkmark.circle")
                .labelStyle(.titleAndIcon)
                .task { model.start() }
        }
        .menuBarExtraStyle(.window)

        Window("Baton Settings", id: "settings") {
            SettingsView(model: model)
        }
        .windowResizability(.contentSize)
    }
}
