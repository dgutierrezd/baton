import Foundation
import Testing
@testable import BatonCore

// Fake workspace, fake people, fake messages. "now" is 2026-11-18 11:06 UTC.
private let now = Date(timeIntervalSince1970: 1_795_000_000)
private let rules = SlackRadar.Rules(hours: 2, days: 3)
private let me = "UME"
private let team = "T0000ACME"

private func fixture(_ name: String) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
    return try Data(contentsOf: url)
}

private func ts(hoursAgo: Double) -> String { String(format: "%.6f", now.timeIntervalSince1970 - hoursAgo * 3_600) }
private let dm = SlackConversation(id: "D0000ANA", isGroup: false, user: "UANA")

struct SlackParsingTests {
    @Test func parsesAuthTest() throws {
        let id = try SlackClient.parseAuthTest(fixture("slack-auth"))
        #expect(id == SlackIdentity(userId: "UME", user: "me", teamId: "T0000ACME", team: "Acme Example"))
    }

    @Test func surfacesSlackErrors() {
        let data = Data(#"{"ok":false,"error":"missing_scope","needed":"search:read"}"#.utf8)
        #expect(throws: SlackClient.Failure.api("missing_scope")) { try SlackClient.parseSearch(data) }
        #expect(SlackClient.Failure.api("invalid_auth").description == "Slack rejected the token")
        #expect(throws: SlackClient.Failure.malformed) { try SlackClient.parseMessages(Data("<html>".utf8)) }
    }

    @Test func parsesConversationsAndRanksTheRecentOnes() throws {
        let all = try SlackClient.parseConversations(fixture("slack-conversations"))
        #expect(all.map(\.id) == ["D0000ANA", "D0000BOT", "G0000GRP", "D0000LEE"])        // deleted user dropped
        #expect(all[0].updated == Date(timeIntervalSince1970: 1_794_990_000))                // ms → s
        #expect(all[2].isGroup)
        // Slackbot is skipped; by last activity, then Slack's priority.
        #expect(SlackRadar.recent(all).map(\.id) == ["D0000ANA", "G0000GRP", "D0000LEE"])
        #expect(SlackRadar.recent(all, limit: 1).map(\.id) == ["D0000ANA"])
    }

    @Test func parsesMessagesWithReactionsAndThreads() throws {
        let messages = try SlackClient.parseMessages(fixture("slack-history"))
        #expect(messages.count == 4)
        #expect(!messages[0].isHuman)                         // bot
        #expect(messages[1].isHuman)
        #expect(messages[1].reactors == ["ULEE"])
        #expect(!messages[2].isHuman)                         // channel_join
        let thread = try SlackClient.parseMessages(fixture("slack-replies-thread"))
        #expect(thread.map(\.threadTs) == ["1794970000.000100", "1794970000.000100"])
    }

    @Test func parsesSearchMatchesAndThreadFromPermalink() throws {
        let matches = try SlackClient.parseSearch(fixture("slack-search"))
        #expect(matches.count == 5)
        #expect(matches[1].place == .dm)
        #expect(matches[2].place == .channel("design-crit"))
        #expect(matches[2].threadTs == nil)
        #expect(matches[3].threadTs == "1794970000.000100")
        #expect(matches[3].key == "C0000REL:1794975000.000600")
    }

    @Test func parsesUserNamePreferringDisplayThenRealName() throws {
        #expect(try SlackClient.parseUserName(fixture("slack-user")) == "Ana Ruiz")
        let display = Data(#"{"ok":true,"user":{"name":"lee","profile":{"display_name":"Lee P","real_name":"Lee Park"}}}"#.utf8)
        #expect(try SlackClient.parseUserName(display) == "Lee P")
    }

    @Test func requestHelpers() {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        #expect(SlackClient.mentionQuery("UME", after: now.addingTimeInterval(-3 * 86_400), calendar: utc) == "<@UME> after:2026-11-14")
        #expect(SlackClient.channelParameter("standup") == "#standup")
        #expect(SlackClient.channelParameter(" #standup ") == "#standup")
        #expect(SlackClient.channelParameter("C0123ABCD9") == "C0123ABCD9")
        let item = SlackItem(channelId: "C1", ts: "1794978000.000500", teamId: "T1", place: .dm, from: "U1", text: "")
        #expect(item.deepLink.absoluteString == "slack://channel?team=T1&id=C1&message=1794978000.000500")
    }
}

struct SlackRadarDMTests {
    @Test func latestHumanMessageFromSomeoneElseIsUnanswered() throws {
        let history = try SlackClient.parseMessages(fixture("slack-history"))   // newest is a bot reminder; skipped
        let item = try #require(SlackRadar.unansweredDM(dm, history: history, me: me, teamId: team, now: now, rules: rules))
        #expect(item.from == "UANA")
        #expect(item.ts == "1794982000.000100")
        #expect(item.place == .dm)
        #expect(item.id == "D0000ANA:1794982000.000100")
    }

    @Test func answeredIfYouWroteLastReactedOrRepliedInThread() {
        let theirs = SlackMessage(ts: ts(hoursAgo: 5), user: "UANA", text: "ping")
        let mineAfter = SlackMessage(ts: ts(hoursAgo: 4), user: me, text: "on it")
        #expect(SlackRadar.unansweredDM(dm, history: [mineAfter, theirs], me: me, teamId: team, now: now, rules: rules) == nil)
        let reacted = SlackMessage(ts: ts(hoursAgo: 5), user: "UANA", reactors: [me])
        #expect(SlackRadar.unansweredDM(dm, history: [reacted], me: me, teamId: team, now: now, rules: rules) == nil)
        let threaded = SlackMessage(ts: ts(hoursAgo: 5), user: "UANA", threadTs: ts(hoursAgo: 5), replyUsers: [me])
        #expect(SlackRadar.unansweredDM(dm, history: [threaded], me: me, teamId: team, now: now, rules: rules) == nil)
    }

    @Test func onlyInsideTheThresholdAndLookBack() {
        let fresh = SlackMessage(ts: ts(hoursAgo: 1), user: "UANA")
        #expect(SlackRadar.unansweredDM(dm, history: [fresh], me: me, teamId: team, now: now, rules: rules) == nil)
        let stale = SlackMessage(ts: ts(hoursAgo: 80), user: "UANA")
        #expect(SlackRadar.unansweredDM(dm, history: [stale], me: me, teamId: team, now: now, rules: rules) == nil)
        let due = SlackMessage(ts: ts(hoursAgo: 2.5), user: "UANA")
        #expect(SlackRadar.unansweredDM(dm, history: [due], me: me, teamId: team, now: now, rules: rules) != nil)
        #expect(SlackRadar.unansweredDM(dm, history: [], me: me, teamId: team, now: now, rules: rules) == nil)
    }

    @Test func repliesInsideThreadsAreTheRestOfTheConversation() throws {
        // You wrote at the top level; Ana answered inside your message's thread, and you haven't replied: unanswered.
        let mine = SlackMessage(ts: ts(hoursAgo: 10), user: me, text: "can you check the deploy?", threadTs: ts(hoursAgo: 10),
                                replyUsers: ["UANA"], latestReply: ts(hoursAgo: 5))
        let anaInThread = SlackMessage(ts: ts(hoursAgo: 5), user: "UANA", text: "deployed — which env did you mean?", threadTs: ts(hoursAgo: 10))
        #expect(SlackRadar.threadsToRead([mine], now: now, rules: rules) == [mine.ts])
        let item = try #require(SlackRadar.unansweredDM(dm, history: [mine], threads: [mine, anaInThread], me: me, teamId: team,
                                                         now: now, rules: rules))
        #expect(item.ts == anaInThread.ts && item.threadTs == mine.ts)

        // You answered her in the thread: answered.
        let meInThread = SlackMessage(ts: ts(hoursAgo: 4), user: me, text: "thanks", threadTs: ts(hoursAgo: 10))
        #expect(SlackRadar.unansweredDM(dm, history: [mine], threads: [mine, anaInThread, meInThread], me: me, teamId: team,
                                        now: now, rules: rules) == nil)
        // ...or anywhere later in the conversation, e.g. at the top level.
        let meTop = SlackMessage(ts: ts(hoursAgo: 3), user: me, text: "replied above")
        #expect(SlackRadar.unansweredDM(dm, history: [meTop, mine], threads: [mine, anaInThread], me: me, teamId: team,
                                        now: now, rules: rules) == nil)
    }

    @Test func thanksAfterYourReplyClosesTheLoop() {
        // They asked, you answered, they said thanks: nothing owed.
        let ask = SlackMessage(ts: ts(hoursAgo: 30), user: "UANA", text: "Fijate por favor que los care centers se muestren")
        let reply = SlackMessage(ts: ts(hoursAgo: 29.9), user: me, text: "sii, se estaban mostrando bien")
        let ok = SlackMessage(ts: ts(hoursAgo: 29.8), user: "UANA", text: "Ahhh ok perfecto.")
        let aside = SlackMessage(ts: ts(hoursAgo: 29.8 - 0.01), user: "UANA", text: "no dije nada")
        let thanks = SlackMessage(ts: ts(hoursAgo: 29.7), user: "UANA", text: "Gracias!")
        #expect(SlackRadar.unansweredDM(dm, history: [thanks, aside, ok, reply, ask], me: me, teamId: team, now: now, rules: rules) == nil)
        let closed = SlackMessage(ts: ts(hoursAgo: 29.7), user: "UANA", text: "Got it - closed the ticket")
        #expect(SlackRadar.unansweredDM(dm, history: [closed, reply, ask], me: me, teamId: team, now: now, rules: rules) == nil)

        // A new question after your reply still needs you, thanks or not.
        let followUp = SlackMessage(ts: ts(hoursAgo: 29.6), user: "UANA", text: "gracias! and can you also check staging?")
        #expect(SlackRadar.unansweredDM(dm, history: [followUp, thanks, reply, ask], me: me, teamId: team, now: now, rules: rules) != nil)
        // So does a short message with no thanks in it ("can you look now").
        let nudge = SlackMessage(ts: ts(hoursAgo: 29.6), user: "UANA", text: "can you look now")
        #expect(SlackRadar.unansweredDM(dm, history: [nudge, reply, ask], me: me, teamId: team, now: now, rules: rules) != nil)
        // Thanks with no reply from you first isn't "closed" (they thanked someone else, or it's a new topic).
        #expect(SlackRadar.unansweredDM(dm, history: [thanks], me: me, teamId: team, now: now, rules: rules) != nil)
    }

    @Test func acknowledgmentsAreWholeWords() {
        #expect(SlackRadar.isAcknowledgment("ok perfecto 👍"))
        #expect(SlackRadar.isAcknowledgment("Thanks!"))
        #expect(!SlackRadar.isAcknowledgment("look at the token"))      // "ok" inside "token"
        #expect(!SlackRadar.isAcknowledgment("ok, but why?"))
    }

    @Test func onlyThreadsThatCouldBeTheLastWordAreRead() {
        // A thread whose last reply is older than the newest top-level message can't change the answer.
        let old = SlackMessage(ts: ts(hoursAgo: 20), user: "UANA", threadTs: ts(hoursAgo: 20), latestReply: ts(hoursAgo: 15))
        let newer = SlackMessage(ts: ts(hoursAgo: 6), user: "UANA")
        #expect(SlackRadar.threadsToRead([newer, old], now: now, rules: rules).isEmpty)
    }

    @Test func groupDMsAreLabelled() throws {
        let group = SlackConversation(id: "G0000GRP", isGroup: true, user: nil)
        let item = try #require(SlackRadar.unansweredDM(group, history: [SlackMessage(ts: ts(hoursAgo: 3), user: "ULEE")],
                                                         me: me, teamId: team, now: now, rules: rules))
        #expect(item.placeLabel == "Group DM")
    }
}

struct SlackRadarMentionTests {
    @Test func onlyChannelMentionsFromOthersInTheWindowAreChecked() throws {
        let matches = try SlackClient.parseSearch(fixture("slack-search"))
        let checked = matches.filter { SlackRadar.needsThreadCheck($0, me: me, now: now, rules: rules) }
        // 16-minute-old one is too fresh, the DM is covered by DM detection, the last one is yours.
        #expect(checked.map(\.ts) == ["1794978000.000500", "1794975000.000600"])
    }

    @Test func topLevelMentionWithoutYourReactionOrReplyIsUnanswered() throws {
        let match = try #require(try SlackClient.parseSearch(fixture("slack-search")).first { $0.ts == "1794978000.000500" })
        let thread = try SlackClient.parseMessages(fixture("slack-replies-top"))
        let item = try #require(SlackRadar.unansweredMention(match, thread: thread, me: me, teamId: team, now: now, rules: rules))
        #expect(item.placeLabel == "#design-crit")
        #expect(item.permalink?.absoluteString.hasPrefix("https://acme-example.slack.com/archives/C0000DES") == true)
    }

    @Test func threadReplyAfterTheMentionAnswersIt() throws {
        let match = try #require(try SlackClient.parseSearch(fixture("slack-search")).first { $0.ts == "1794975000.000600" })
        let thread = try SlackClient.parseMessages(fixture("slack-replies-thread"))
        #expect(SlackRadar.unansweredMention(match, thread: thread, me: me, teamId: team, now: now, rules: rules) == nil)
        // Without your reply it would count.
        #expect(SlackRadar.unansweredMention(match, thread: thread.filter { $0.user != me }, me: me, teamId: team,
                                             now: now, rules: rules)?.threadTs == "1794970000.000100")
    }

    @Test func reactionsAndMissingMessagesStayQuiet() throws {
        let match = try #require(try SlackClient.parseSearch(fixture("slack-search")).first { $0.ts == "1794978000.000500" })
        let reacted = [SlackMessage(ts: match.ts, user: "UJO", reactors: [me])]
        #expect(SlackRadar.unansweredMention(match, thread: reacted, me: me, teamId: team, now: now, rules: rules) == nil)
        #expect(SlackRadar.unansweredMention(match, thread: [], me: me, teamId: team, now: now, rules: rules) == nil)
        let repliedInThread = [SlackMessage(ts: match.ts, user: "UJO", threadTs: match.ts, replyUsers: ["ULEE", me])]
        #expect(SlackRadar.unansweredMention(match, thread: repliedInThread, me: me, teamId: team, now: now, rules: rules) == nil)
    }
}

struct SlackDisplayTests {
    @Test func snippetTurnsMarkupIntoOneReadableLine() {
        let names = ["ULEE": "Lee", "UME": "you"]
        let text = "Can you review <https://example.com/doc|the rollout plan> before Friday?\ncc <@ULEE> &amp; <!here> in <#C1|releases> <https://x.io>"
        #expect(SlackRadar.snippet(text, names: names) == "Can you review the rollout plan before Friday? cc @Lee & @here in #releases https://x.io")
        #expect(SlackRadar.snippet("hi <@UZZZ>", names: [:]) == "hi @someone")
        #expect(SlackRadar.snippet("   ", names: [:]) == "(attachment)")
        #expect(SlackRadar.snippet(String(repeating: "a", count: 300), names: [:]).count == SlackRadar.snippetLength)
        #expect(SlackRadar.mentionedUsers(in: "<@UA> and <@UB|bee>") == ["UA", "UB"])
    }

    @Test func finalizeNamesSendersAndSortsOldestFirst() {
        let newer = SlackItem(channelId: "D1", ts: ts(hoursAgo: 3), teamId: team, place: .dm, from: "UANA", text: "hi <@UME>")
        let older = SlackItem(channelId: "C1", ts: ts(hoursAgo: 9), teamId: team, place: .mention(channel: "eng"), from: "UX", text: "yo")
        let out = SlackRadar.finalize([newer, older], names: ["UANA": "Ana", "UME": "you"])
        #expect(out.map(\.fromName) == ["Someone", "Ana"])
        #expect(out[1].text == "hi @you")
    }

    @Test func snoozedAndHandledItemsAreHiddenUntilTheyExpire() {
        let a = SlackItem(channelId: "D1", ts: ts(hoursAgo: 3), teamId: team, place: .dm, from: "UANA", text: "")
        let b = SlackItem(channelId: "D2", ts: ts(hoursAgo: 4), teamId: team, place: .dm, from: "ULEE", text: "")
        let hidden = [a.id: now.addingTimeInterval(3_600), b.id: now.addingTimeInterval(-60)]
        #expect(SlackRadar.visible([a, b], hidden: hidden, now: now).map(\.id) == [b.id])
        #expect(SlackRadar.pruned(hidden, now: now).keys.sorted() == [a.id])
    }

    @Test func slackItemsJoinDoNowAfterReviewsAndCountAsWaitingOnYou() {
        let older = SlackItem(channelId: "D1", ts: ts(hoursAgo: 9), teamId: team, place: .dm, from: "UANA", fromName: "Ana", text: "")
        let newer = SlackItem(channelId: "C1", ts: ts(hoursAgo: 3), teamId: team, place: .mention(channel: "eng"), from: "UJO", text: "")
        let plan = Planner.build(github: GitHubSnapshot(viewer: "me"), myIssues: [], linkedIssues: [:], slack: [newer, older], now: now)
        #expect(plan.now.map(\.kind) == [.slack, .slack])
        #expect(plan.now.map { $0.slack?.id } == [older.id, newer.id])
        #expect(plan.next?.slack == older)
        #expect(plan.next?.title == "Ana · DM")
        #expect(plan.blockingCount == 2)
        #expect(plan.attention(now: now).count == 2)
        #expect(plan.summary == "2 to do now")
    }
}
