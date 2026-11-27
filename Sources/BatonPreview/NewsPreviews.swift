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

// `swift run BatonPreview <dir> news` also renders the morning brief card.
@MainActor
func renderMorningBriefPreview() {
    let groups = [
        AlertGroup(kind: .pullRequests, count: 2, detail: "1 ready to merge · 1 with checks failing", howTo: ""),
        AlertGroup(kind: .reviews, count: 1, detail: "1 review request", howTo: ""),
        AlertGroup(kind: .slack, count: 2, detail: "2 messages you haven't answered", howTo: ""),
    ]
    let plan = SampleData.medium
    let state = MorningBriefState(
        date: Date(), summary: plan.summary, groups: groups,
        yesterday: ["Merged my fix to continue records request (platform#674, QL-2043)",
                    "Reviewed ana's PR to add Share to the card header (platform#671)",
                    "Moved QL-2040 Audit log export to Done"],
        needsYou: plan.now,
        promises: [
            Promise(channelId: "D3", ts: "3", teamId: "T", to: "Harold Sipe", text: "Can you look at the eligibility export?",
                    title: "Look at the eligibility export", askedBy: "Harold Sipe", made: Date().addingTimeInterval(-5 * 86_400),
                    due: Date().addingTimeInterval(-3 * 86_400), duePhrase: ""),
            Promise(channelId: "D1", ts: "1", teamId: "T", to: "Harold Sipe", text: "I'll check QL-1937 after lunch",
                    title: "Check QL-1937", made: Date().addingTimeInterval(-86_400), due: Date().addingTimeInterval(-3_600),
                    duePhrase: "after lunch"),
            Promise(channelId: "D2", ts: "2", teamId: "T", to: "Diego", text: "Te aviso mañana si los care centers se ven bien",
                    title: "Confirmar care centers en la Quilt Card", made: Date().addingTimeInterval(-7_200),
                    due: Date().addingTimeInterval(5 * 3_600), duePhrase: "mañana"),
        ],
        claude: [ClaudeSessionStatus(key: "ACME-297", phase: .planReady, since: Date())],
        tickets: plan.later, waiting: plan.waiting, focusMinutes: 104, bestHours: "9–11 am", next: plan.next)
    for dark in [false, true] {
        do { try renderNativeView(MorningBriefView(state: state, actions: MorningBriefActions(), maxBodyHeight: 1400).padding(20), name: "morning-brief",
                                  dark: dark, width: MorningBriefView.width + 40, clear: true) }
        catch { print("failed brief: \(error)") }
    }
}
