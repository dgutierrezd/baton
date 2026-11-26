import BatonCore
import BatonUI
import SwiftUI

// `swift run BatonPreview <dir> news` — the "something new" card under the menu-bar icon.

@MainActor
func renderNewsPreviews() {
    let all = [
        PlanNews(kind: .needsFix, id: "1", headline: "Checks failing", detail: "refactor: split the billing service into smaller modules"),
        PlanNews(kind: .readyToMerge, id: "2", headline: "Ready to merge", detail: "feat: add keyboard shortcuts to the command palette"),
        PlanNews(kind: .review, id: "3", headline: "Review requested by ana", detail: "feat: export reports as CSV"),
        PlanNews(kind: .slack, id: "4", headline: "Priya · DM", detail: "Could you look over the rollout plan before 3? Mostly the rollback step."),
        PlanNews(kind: .assigned, id: "5", headline: "Assigned to you", detail: "ACME-330 Paginate the audit log"),
    ]
    for (name, news) in [("news-one", [all[3]]), ("news-many", all)] {
        for dark in [false, true] {
            do { try renderNativeView(NewsPopupView(news: news).padding(20), name: name, dark: dark,
                                      width: NewsPopupView.width + 40, clear: true) }
            catch { print("failed \(name): \(error)") }
        }
    }
}
