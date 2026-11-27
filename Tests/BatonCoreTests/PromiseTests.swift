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

    private func line(_ user: String, _ hour: Int, _ minute: Int, _ text: String, sec second: Int = 0) -> PromiseDetector.Line {
        let date = cal.date(from: DateComponents(year: 2026, month: 11, day: 25, hour: hour, minute: minute, second: second))!
        return PromiseDetector.Line(ts: String(format: "%.6f", date.timeIntervalSince1970), user: user, text: text)
    }

    @Test func readsAnAgreementAcrossMessages() throws {
        // The real exchange: a proposal in two messages, a question, the time settled, and a "Listo".
        let chat = [line("UME", 10, 32, "Reunamonos en 30 mins si?", sec: 1), line("UME", 10, 32, "y lo revisamos", sec: 5),
                    line("UMANU", 10, 32, "Ósea a las 11?", sec: 20), line("UME", 10, 33, "Si, a las 11"),
                    line("UMANU", 10, 33, "Listo", sec: 30)]
        let found = PromiseDetector.agreements(in: chat, me: "UME", calendar: cal)
        let a = try #require(found.first)
        #expect(found.count == 1)
        #expect(a.sentence == "Reunamonos en 30 mins si? y lo revisamos")
        #expect(a.due == wed(11) && a.proposer == "UME" && a.lines.count == 5)
    }

    @Test func noAgreementWithoutAYesFromTheOtherPerson() {
        let unanswered = [line("UME", 10, 0, "let's sync at 3pm?"), line("UME", 10, 1, "about the release")]
        #expect(PromiseDetector.agreements(in: unanswered, me: "UME", calendar: cal).isEmpty)
        let theirs = [line("UANA", 10, 0, "Hablamos mañana a las 9?"), line("UME", 10, 2, "dale 👍")]
        #expect(PromiseDetector.agreements(in: theirs, me: "UME", calendar: cal).first?.due == on(26, 9))
        // A yes 2 hours later is a different exchange.
        let late = [line("UME", 10, 0, "let's review it together"), line("UANA", 12, 0, "ok")]
        #expect(PromiseDetector.agreements(in: late, me: "UME", calendar: cal).isEmpty)
        // Not your conversation.
        let others = [line("UANA", 10, 0, "let's meet at 4"), line("ULEE", 10, 1, "sure")]
        #expect(PromiseDetector.agreements(in: others, me: "UME", calendar: cal).isEmpty)
    }

    @Test func moreWaysToAsk() {
        for text in ["No se te olvide revisar los diseños de displayed records para patients",
                     "Por favor revisa los diseños de patients con el copy y status",
                     "me avisas cuando lo subas", "recuerda actualizar el changelog", "PTAL when you can"] {
            #expect(PromiseDetector.findRequest(in: text, sentAt: wed(10), calendar: cal) != nil, "\(text)")
        }
    }

    @Test func newerRulesReadMessagesAgainButKeepItems() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = PromiseStore(file: dir.appendingPathComponent("p.json"))
        var old = PromiseStore.Contents()
        old.rules = PromiseStore.rulesVersion - 1
        old.checked = ["D1:1": wed(9)]
        old.promises = [Promise(channelId: "D1", ts: "1", teamId: "T", to: "Ana", text: "x", made: wed(9), due: wed(14), duePhrase: "")]
        try store.save(old, now: wed(10))
        let back = store.load()
        #expect(back.checked.isEmpty && back.promises.count == 1 && back.rules == PromiseStore.rulesVersion)
    }

    @Test func onlyAnOpenProposalWaits() {
        // "please review the designs" a minute ago: a request, read right away.
        let ask = [line("UMANU", 11, 21, "Daniel please review the designs we just saw this morning")]
        #expect(PromiseDetector.awaitingAgreement(in: ask, me: "UME", now: wed(11, 23), calendar: cal).isEmpty)
        #expect(PromiseDetector.findRequest(in: ask[0].text, sentAt: ask[0].date, calendar: cal) != nil)
        // "let's meet at 3?" with no yes yet: wait for it.
        let open = [line("UME", 11, 20, "let's meet at 3?"), line("UME", 11, 21, "to go over the designs")]
        #expect(PromiseDetector.awaitingAgreement(in: open, me: "UME", now: wed(11, 23), calendar: cal).count == 2)
        // Accepted, or quiet for 15 minutes: nothing waits.
        #expect(PromiseDetector.awaitingAgreement(in: open + [line("UANA", 11, 22, "dale")], me: "UME", now: wed(11, 23), calendar: cal).isEmpty)
        #expect(PromiseDetector.awaitingAgreement(in: open, me: "UME", now: wed(11, 40), calendar: cal).isEmpty)
    }

    @Test func clockTimes() {
        func t(_ s: String, at d: Date) -> Date? { PromiseDetector.clockTime(in: s, sentAt: d, calendar: cal)?.0 }
        #expect(t("a las 11", at: wed(10)) == wed(11))
        #expect(t("at 3pm", at: wed(10)) == wed(15))
        #expect(t("at 3", at: wed(10)) == wed(15))            // work hours: afternoon
        #expect(t("11:30", at: wed(10)) == wed(11, 30))
        #expect(t("mañana a las 9", at: wed(10)) == on(26, 9))
        #expect(t("a las 9", at: wed(16)) == on(26, 9))       // already passed today: tomorrow
        #expect(t("el lunes a las 10am", at: wed(10)) == on(30, 10))
        #expect(t("we have 3 bugs", at: wed(10)) == nil)
        #expect(t("$1,240.50", at: wed(10)) == nil)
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
        c.rules = PromiseStore.rulesVersion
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
    private func promise(_ ts: String, dueIn hours: Double, status: Promise.Status = .open, nudged: Bool = false,
                         madeHoursAgo: Double = 1) -> Promise {
        Promise(channelId: "D1", ts: ts, teamId: "T", to: "Harold Sipe", text: "I'll check QL-1937 after lunch",
                title: "Check QL-1937", made: now.addingTimeInterval(-madeHoursAgo * 3_600), due: now.addingTimeInterval(hours * 3_600),
                duePhrase: "after lunch", status: status, nudged: nudged)
    }

    @Test func openItemsJoinThePlanNewestFirst() {
        // An instruction from a minute ago goes on top of a days-old overdue one.
        let plan = Planner.build(github: GitHubSnapshot(viewer: "me"), myIssues: [], linkedIssues: [:],
                                 promises: [promise("3", dueIn: 30, madeHoursAgo: 5), promise("1", dueIn: 2, madeHoursAgo: 0.02),
                                            promise("2", dueIn: -1, madeHoursAgo: 72),
                                            promise("4", dueIn: 1, status: .kept), promise("5", dueIn: 100)],
                                 now: now)
        #expect(plan.promises.map { $0.promise?.ts } == ["1", "3", "2"])   // kept and far-off ones stay out
        #expect(plan.promises.first?.id == "promise:D1:1")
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
