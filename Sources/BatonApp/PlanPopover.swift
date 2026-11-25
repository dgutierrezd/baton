import AppKit
import BatonCore
import BatonUI
import SwiftUI

/// Maps the live model into the value-driven `PlanView` (reading the model here keeps observation working).
struct PlanPopover: View {
    let model: BatonModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        PlanView(
            state: PlanState(plan: model.plan, lastRefresh: model.lastRefresh, refreshing: model.refreshing,
                             githubError: model.githubError, jiraError: model.jiraError,
                             jiraConfigured: model.jiraConfigured, actionMessage: model.actionMessage,
                             transitions: model.transitions, jiraStatusesAreDefault: model.jiraStatusesAreDefault),
            actions: PlanActions(
                refresh: { Task { await model.refresh() } },
                merge: { model.merge($0) },
                loadTransitions: { model.loadTransitions($0) },
                move: { model.move($0, with: $1) },
                open: { model.open($0) },
                clearMessage: { model.clearMessage() },
                openSettings: {
                    openWindow(id: "settings")
                    NSApp.activate()
                },
                quit: { NSApp.terminate(nil) }
            )
        )
    }
}
