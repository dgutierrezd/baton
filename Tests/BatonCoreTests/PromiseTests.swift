import Foundation
import Testing
@testable import BatonCore

struct PromiseDetectorTests {
    private var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = .gmt; return c }
    /// Wednesday 25 Nov 2026, at `hour`:`minute` UTC.
    private func wed(_ hour: Int, _ minute: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 11, day: 25, hour: hour, minute: minute))!
    }
    private func on(_ day: Int, _ hour: Int) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour))!
    }
    private func find(_ text: String, at date: Date) -> PromiseDetector.Found? {
        PromiseDetector.find(in: text, sentAt: date, calendar: cal)
    }

    @Test func findsPromisesWithTheirDeadlines() throws {
        let lunch = try #require(find("Sure! I'll check QL-1937 after lunch.", at: wed(10)))
        #expect(lunch.sentence == "I'll check QL-1937 after lunch." && lunch.due == wed(14) && lunch.phrase == "after lunch")
        #expect(find("I'll send the deck tomorrow", at: wed(10))?.due == on(26, 17))
        #expect(find("Te aviso mañana", at: wed(10))?.due == on(26, 17))
        #expect(find("Lo reviso mañana temprano", at: wed(10))?.due == on(26, 11))
        #expect(find("let me look at it in 20 minutes", at: wed(10))?.due == wed(10, 20))
        #expect(find("I'll have it done by EOD", at: wed(10))?.due == wed(17))
        #expect(find("Voy a revisarlo el lunes", at: wed(10))?.due == on(30, 17))
        #expect(find("I'll get back to you next week", at: wed(10))?.due == on(30, 17))
        #expect(find("te confirmo esta tarde", at: wed(10))?.due == wed(17))
    }

    @Test func pastDeadlinesAreListedWithoutAReminder() throws {
        let found = try #require(find("ya te aviso", at: wed(10)))   // due ~14:00
        #expect(!PromiseDetector.isPastDue(found, now: wed(12)))
        #expect(PromiseDetector.isPastDue(found, now: on(27, 9)))
    }

    @Test func findsEveryKindOfActionItem() {
        #expect(find("I need to update the docs for this", at: wed(10)) != nil)
        #expect(find("Tengo que subir el fix hoy", at: wed(10))?.due == wed(17))
        #expect(find("sure, I'll take it", at: wed(10)) != nil)
        #expect(find("dale, lo reviso", at: wed(10)) != nil)
        #expect(find("TODO: rotate the staging key", at: wed(10)) != nil)
        #expect(find("I have to leave early today", at: wed(10)) == nil)
        #expect(find("I need you to review this", at: wed(10)) == nil)   // that's their action item
        #expect(find("todo bien, gracias", at: wed(10)) == nil)
        #expect(find("yo me voy temprano", at: wed(10)) == nil)
    }

    @Test func findsWhatTeammatesAskYou() throws {
        let review = try #require(PromiseDetector.findRequest(in: "Hey! Can you review platform#674 today?", sentAt: wed(10), calendar: cal))
        #expect(review.sentence == "Can you review platform#674 today?" && review.due == wed(17))
        #expect(PromiseDetector.findRequest(in: "Fijate por favor que los care centers se muestren", sentAt: wed(10), calendar: cal) != nil)
        #expect(PromiseDetector.findRequest(in: "¿Puedes revisar el QL-1937 mañana?", sentAt: wed(10), calendar: cal)?.due == on(26, 17))
        #expect(PromiseDetector.findRequest(in: "Don't forget to update the changelog", sentAt: wed(10), calendar: cal) != nil)
        #expect(PromiseDetector.findRequest(in: "Got it - closed the ticket", sentAt: wed(10), calendar: cal) == nil)
        #expect(PromiseDetector.findRequest(in: "can you hear me?", sentAt: wed(10), calendar: cal) == nil)
        #expect(PromiseDetector.findRequest(in: "Gracias!", sentAt: wed(10), calendar: cal) == nil)
    }

    @Test func asksComeFromDMsAndGroupMentionsOnly() {
        let since = wed(0)
        let dm = SlackConversation(id: "D1", isGroup: false, user: "UANA")
        let group = SlackConversation(id: "G1", isGroup: true, user: nil)
        let msgs = [SlackMessage(ts: "\(wed(9).timeIntervalSince1970)", user: "UANA", text: "can you check this?"),
                    SlackMessage(ts: "\(wed(9, 5).timeIntervalSince1970)", user: "UME", text: "sure"),
                    SlackMessage(ts: "\(wed(9, 10).timeIntervalSince1970)", user: "ULEE", text: "<@UME> please review")]
        #expect(SlackRadar.asksForYou(in: msgs, conversation: dm, me: "UME", since: since).count == 2)
        let inGroup = SlackRadar.asksForYou(in: msgs, conversation: group, me: "UME", since: since)
        #expect(inGroup.map(\.user) == ["ULEE"] && inGroup[0].place == .groupDM)
    }

    @Test func partyLabels() {
        var p = Promise(channelId: "D1", ts: "1", teamId: "T", to: "Ana", text: "x", made: wed(9), due: wed(14), duePhrase: "")
        #expect(p.party == "to Ana")
        p.askedBy = "Ana"
        #expect(p.party == "from Ana")
    }

    @Test func noTimeNamedMeansAFewHoursOrTomorrowMidday() {
        #expect(find("let me check", at: wed(10))?.due == wed(14))
        #expect(find("let me check", at: wed(16))?.due == on(26, 12))   // late in the day
    }

    @Test func ignoresQuestionsPlansAndOtherPeople() {
        #expect(find("Can you check it tomorrow?", at: wed(10)) == nil)
        #expect(find("I'll be out tomorrow", at: wed(10)) == nil)
        #expect(find("Voy a estar en una reunión", at: wed(10)) == nil)
        #expect(find("Ana will send the deck tomorrow", at: wed(10)) == nil)
        #expect(find("it's fixed", at: wed(10)) == nil)
        #expect(find("te lo dije", at: wed(10)) == nil)
        #expect(find("I'll check it tomorrow?", at: wed(10)) == nil)
    }

    @Test func spotsTheMessageThatKeepsIt() {
        #expect(PromiseDetector.looksDone("done ✅"))
        #expect(PromiseDetector.looksDone("Listo, ya quedó"))
        #expect(PromiseDetector.looksDone("here it is: https://acme.com/deck"))
        #expect(!PromiseDetector.looksDone("abandoned the idea"))
    }

    @Test func dueLabels() {
        let p = Promise(channelId: "D1", ts: "1", teamId: "T", to: "Ana", text: "x", made: wed(9), due: wed(14), duePhrase: "after lunch")
        #expect(p.dueLabel(now: wed(10), calendar: cal).hasPrefix("due "))
        #expect(p.isDueToday(now: wed(10), calendar: cal) && !p.isOverdue(now: wed(10)))
        #expect(p.isOverdue(now: wed(15)) && p.dueLabel(now: wed(15), calendar: cal).hasPrefix("overdue"))
    }

    @Test func overdueBadgeUsesCompactRelativeWording() {
        let p = Promise(channelId: "D1", ts: "1", teamId: "T", to: "Ana", text: "x", made: wed(9), due: wed(14), duePhrase: "")
        #expect(p.dueBadge(now: wed(10), calendar: cal)?.level == .today)
        #expect(p.dueBadge(now: wed(10), calendar: cal)?.text.hasPrefix("Today ") == true)
        let late = p.dueBadge(now: wed(14).addingTimeInterval(1_800), calendar: cal)
        #expect(late?.text == "30m overdue" && late?.spoken == "overdue by 30 minutes")
        #expect(p.dueBadge(now: wed(17), calendar: cal)?.text == "3h overdue")
        // Calendar days once the day has passed: due Wed 2 pm, now Sat 9 am.
        let sat = cal.date(byAdding: .day, value: 3, to: wed(9))!
        #expect(p.dueBadge(now: sat, calendar: cal) == DueBadge(level: .overdue, text: "3d overdue", spoken: "overdue by 3 days"))
        #expect(p.dueLabel(now: sat, calendar: cal) == "overdue by 3 days")
        #expect(Lateness.spoken(due: wed(14), now: cal.date(byAdding: .day, value: 1, to: wed(9))!, calendar: cal) == "1 day")
        #expect(Lateness.compact(due: wed(14), now: cal.date(byAdding: .day, value: 15, to: wed(9))!, calendar: cal) == "2w")
        // Due later than today: no badge, plain text. Done: no badge.
        #expect(p.dueBadge(now: cal.date(byAdding: .day, value: -1, to: wed(10))!, calendar: cal) == nil)
        var kept = p; kept.status = .kept
        #expect(kept.dueBadge(now: sat, calendar: cal) == nil)
    }

    @Test func storeRoundTripsAndForgetsOldClosedOnes() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = PromiseStore(file: dir.appendingPathComponent("p.json"))
        var c = PromiseStore.Contents()
        let open = Promise(channelId: "D1", ts: "1", teamId: "T", to: "Ana", text: "a", made: wed(9), due: wed(14), duePhrase: "")
        var kept = Promise(channelId: "D1", ts: "2", teamId: "T", to: "Ana", text: "b", made: on(1, 9), due: on(1, 14), duePhrase: "")
        kept.status = .kept
        c.promises = [open, kept]
        c.checked = ["D1:1": wed(9), "D1:old": on(1, 9)]
        try store.save(c, now: wed(15))
        let back = store.load()
        #expect(back.promises == [open])
        #expect(back.checked.keys.sorted() == ["D1:1"])
    }
}

struct PromisePlanTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func promise(_ ts: String, dueIn hours: Double, status: Promise.Status = .open, nudged: Bool = false) -> Promise {
        Promise(channelId: "D1", ts: ts, teamId: "T", to: "Harold Sipe", text: "I'll check QL-1937 after lunch",
                title: "Check QL-1937", made: now.addingTimeInterval(-3_600), due: now.addingTimeInterval(hours * 3_600),
                duePhrase: "after lunch", status: status, nudged: nudged)
    }

    @Test func openPromisesJoinThePlanSoonestFirst() {
        let plan = Planner.build(github: GitHubSnapshot(viewer: "me"), myIssues: [], linkedIssues: [:],
                                 promises: [promise("3", dueIn: 30), promise("1", dueIn: 2), promise("2", dueIn: -1),
                                            promise("4", dueIn: 1, status: .kept), promise("5", dueIn: 100)],
                                 now: now)
        #expect(plan.promises.map { $0.promise?.ts } == ["2", "1", "3"])   // kept and far-off ones stay out
        #expect(plan.promises.first?.id == "promise:D1:2")
        let a = plan.attention(now: now)
        let group = a.groups.first { $0.kind == .promises }
        #expect(group?.count == 2 || group?.count == 3)   // overdue + due today (depends on the clock's day)
        #expect(group?.detail.contains("1 overdue") == true)
    }

    @Test func remindsOnceAboutAnHourBefore() {
        let soon = promise("1", dueIn: 0.75), later = promise("2", dueIn: 5), done = promise("3", dueIn: 0.5, nudged: true)
        let news = PlanNewsDetector.promiseReminders([later, soon, done], now: now)
        #expect(news.map(\.id) == ["promise:D1:1"])
        #expect(news[0].headline == "Due in 45 min · you told Harold Sipe" && news[0].detail == "Check QL-1937")
        #expect(PlanNewsDetector.promiseReminders([promise("4", dueIn: -1)], now: now)[0].headline.hasPrefix("Overdue"))
    }

    @Test func readsTheModelsVerdict() {
        let sentence = "I'll check QL-1937 after lunch"
        #expect(PromiseAI.parse("NO", sentence: sentence).isPromise == false)
        #expect(PromiseAI.parse("No.", sentence: sentence).isPromise == false)
        let yes = PromiseAI.parse("\"check QL-1937\"", sentence: sentence)
        #expect(yes.isPromise && yes.title == "Check QL-1937")
        #expect(PromiseAI.parse(String(repeating: "word ", count: 30), sentence: sentence).title == nil)   // rambling
        // Echoing its own instructions instead of the message: keep the sentence.
        let echo = PromiseAI.parse("Fix ticket keys and names", sentence: "@you Mobile: recommendation note date shows the UTC date")
        #expect(echo.isPromise && echo.title == nil)
    }
}
