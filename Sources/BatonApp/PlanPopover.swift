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
            state: state,
            actions: model.planActions(
                openSettings: {
                    openWindow(id: "settings")
                    NSApp.activate()
                },
                openTask: { model.task?.open($0) })
        )
        .environment(\.flowRow, FlowController.shared.row)
        .background(TopAnchor())
        .animatesPlanChanges(state)
    }

    private var state: PlanState {
        var s = PlanState(plan: model.plan, lastRefresh: model.lastRefresh, refreshing: model.refreshing,
                          githubError: model.githubError, jiraError: model.jiraError,
                          jiraConfigured: model.jiraConfigured, actionMessage: model.actionMessage,
                          transitions: model.transitions, jiraStatusesAreDefault: model.jiraStatusesAreDefault,
                          slackError: model.slackError, startWork: model.startDraft, standup: model.standupDraft)
        s.finish = model.finishDraft
        s.claude = ClaudeSessions.shared.byKey
        s.leaving = model.pending.acknowledged
        if let ai = model.ai {
            s.ai = ai.features
            // A reply drafted from Ask Baton shows there, not here.
            s.reply = ai.replyInAsk ? nil : ai.reply
            s.nudge = ai.nudge
            s.why = ai.why
        }
        return s
    }
}
