import Foundation

/// Who the Slack token belongs to (auth.test).
public struct SlackIdentity: Sendable, Equatable {
    public let userId: String
    public let user: String
    public let teamId: String
    public let team: String
    public init(userId: String, user: String, teamId: String, team: String) {
        self.userId = userId; self.user = user; self.teamId = teamId; self.team = team
    }
}

/// A DM or group DM you're in (users.conversations).
public struct SlackConversation: Sendable, Equatable {
    public let id: String
    public let isGroup: Bool
    /// For 1:1 DMs, the other person.
    public let user: String?
    /// Last activity, when Slack reports it.
    public let updated: Date?
    public let created: Date?
    /// Slack's own ranking of the conversation (higher = more active), when present.
    public let priority: Double
    public init(id: String, isGroup: Bool, user: String?, updated: Date? = nil, created: Date? = nil, priority: Double = 0) {
        self.id = id; self.isGroup = isGroup; self.user = user; self.updated = updated; self.created = created
        self.priority = priority
    }
}

/// A message from conversations.history / conversations.replies (only what the radar needs).
public struct SlackMessage: Sendable, Equatable {
    public let ts: String
    public let user: String?
    public let botId: String?
    public let subtype: String?
    public let text: String
    public let threadTs: String?
    /// People who replied in this message's thread.
    public let replyUsers: [String]
    /// Everyone who reacted, any emoji.
    public let reactors: Set<String>
    /// The newest reply in this message's thread (top-level messages with replies only).
    public let latestReply: String?
    public init(ts: String, user: String?, botId: String? = nil, subtype: String? = nil, text: String = "",
                threadTs: String? = nil, replyUsers: [String] = [], reactors: Set<String> = [], latestReply: String? = nil) {
        self.ts = ts; self.user = user; self.botId = botId; self.subtype = subtype; self.text = text
        self.threadTs = threadTs; self.replyUsers = replyUsers; self.reactors = reactors; self.latestReply = latestReply
    }

    /// Written by a person (not a bot, not a join/leave/system event).
    public var isHuman: Bool {
        guard botId == nil, user != nil, user != "USLACKBOT" else { return false }
        return subtype == nil || SlackRadar.humanSubtypes.contains(subtype!)
    }

    public var date: Date { SlackRadar.date(ts) }
}

/// A search.messages hit for a mention of you.
public struct SlackMatch: Sendable, Equatable {
    public enum Place: Sendable, Equatable { case dm, groupDM, channel(String) }
    public let channelId: String
    public let place: Place
    public let ts: String
    /// Set when the hit is a reply inside a thread (parsed from the permalink).
    public let threadTs: String?
    public let user: String?
    public let text: String
    public let permalink: URL?
    /// The sender's handle as search reports it (a fallback when there's no display name).
    public let userName: String?
    public init(channelId: String, place: Place, ts: String, threadTs: String?, user: String?, text: String, permalink: URL?,
                userName: String? = nil) {
        self.channelId = channelId; self.place = place; self.ts = ts; self.threadTs = threadTs; self.user = user
        self.text = text; self.permalink = permalink; self.userName = userName
    }

    public var key: String { SlackItem.key(channel: channelId, ts: ts) }
}

/// A message that looks like it's waiting on you.
public struct SlackItem: Identifiable, Sendable, Equatable {
    public enum Place: Sendable, Equatable { case dm, groupDM, mention(channel: String) }
    public let channelId: String
    public let ts: String
    public let threadTs: String?
    public let teamId: String
    public let place: Place
    /// Slack user id of the sender.
    public let from: String
    public var fromName: String
    /// One line, at most `SlackRadar.snippetLength` characters (raw text until `SlackRadar.finalize`).
    public var text: String
    public let date: Date
    public let permalink: URL?

    public init(channelId: String, ts: String, threadTs: String? = nil, teamId: String, place: Place, from: String,
                fromName: String? = nil, text: String, permalink: URL? = nil) {
        self.channelId = channelId; self.ts = ts; self.threadTs = threadTs; self.teamId = teamId; self.place = place
        self.from = from; self.fromName = fromName ?? from; self.text = text; self.date = SlackRadar.date(ts)
        self.permalink = permalink
    }

    /// "C123:1732550000.000100" — the key snoozes are stored under (no message text).
    public var id: String { Self.key(channel: channelId, ts: ts) }
    static func key(channel: String, ts: String) -> String { "\(channel):\(ts)" }

    /// "DM", "Group DM", "#design".
    public var placeLabel: String {
        switch place {
        case .dm: "DM"
        case .groupDM: "Group DM"
        case .mention(let channel): "#\(channel)"
        }
    }

    /// Opens the Slack app at the message.
    public var deepLink: URL {
        var c = URLComponents()
        c.scheme = "slack"
        c.host = "channel"
        c.queryItems = [URLQueryItem(name: "team", value: teamId), URLQueryItem(name: "id", value: channelId),
                        URLQueryItem(name: "message", value: ts)]
        return c.url!
    }
}

/// Finds messages you haven't answered. Read-only and conservative: when in doubt, it stays quiet.
public enum SlackRadar {
    public struct Rules: Sendable, Equatable {
        /// Only flag messages at least this old.
        public var threshold: TimeInterval
        /// Ignore anything older than this.
        public var lookBack: TimeInterval
        public init(threshold: TimeInterval, lookBack: TimeInterval) { self.threshold = threshold; self.lookBack = lookBack }
        public init(hours: Int, days: Int) { self.init(threshold: Double(hours) * 3_600, lookBack: Double(days) * 86_400) }

        func inWindow(_ date: Date, now: Date) -> Bool {
            let age = now.timeIntervalSince(date)
            return age >= threshold && age <= lookBack
        }
    }

    static let humanSubtypes: Set<String> = ["thread_broadcast", "file_share", "me_message"]
    /// How many DMs/group DMs to check per refresh.
    public static let conversationLimit = 25
    public static let snippetLength = 140

    public static func date(_ ts: String) -> Date { Date(timeIntervalSince1970: Double(ts) ?? 0) }

    /// The conversations most likely to have recent messages: by last activity, then Slack's priority, then newest.
    public static func recent(_ conversations: [SlackConversation], limit: Int = conversationLimit) -> [SlackConversation] {
        let people = conversations.filter { $0.user != "USLACKBOT" }
        return Array(people.sorted { a, b in
            if (a.updated ?? .distantPast) != (b.updated ?? .distantPast) { return (a.updated ?? .distantPast) > (b.updated ?? .distantPast) }
            if a.priority != b.priority { return a.priority > b.priority }
            return (a.created ?? .distantPast) > (b.created ?? .distantPast)
        }.prefix(limit))
    }

    /// Threads in a DM or group DM whose replies could change the answer, newest first: replied to inside the
    /// look-back and after the newest top-level message (older replies can't be the last word). Someone may
    /// answer you inside a thread, or you them. At most `limit` per conversation, to stay inside Slack's rate limits.
    public static func threadsToRead(_ history: [SlackMessage], now: Date, rules: Rules, limit: Int = 3) -> [String] {
        let newestTopLevel = history.filter(\.isHuman).map(\.date).max() ?? .distantPast
        return history.compactMap { m -> (ts: String, latest: Date)? in
            guard let latest = m.latestReply, m.threadTs == m.ts || m.threadTs == nil,
                  date(latest) > newestTopLevel, now.timeIntervalSince(date(latest)) <= rules.lookBack else { return nil }
            return (m.ts, date(latest))
        }
        .sorted { $0.latest > $1.latest }
        .prefix(limit)
        .map(\.ts)
    }

    /// A private message (DM) or group DM is unanswered when the latest message someone else wrote, anywhere in
    /// the conversation (top level or inside a thread), is old enough but inside the look-back, and since then you
    /// haven't written anything in the conversation (top level, or in a thread), reacted to it, or replied in its thread.
    /// `threads`: the replies of `threadsToRead` (conversations.replies), so answers inside threads count.
    public static func unansweredDM(_ conversation: SlackConversation, history: [SlackMessage], threads: [SlackMessage] = [],
                                    me: String, teamId: String, now: Date, rules: Rules) -> SlackItem? {
        var seen = Set<String>()
        let timeline = (history + threads).filter { $0.isHuman && seen.insert($0.ts).inserted }
        guard let theirs = timeline.filter({ $0.user != me }).max(by: { $0.date < $1.date }), let from = theirs.user,
              !timeline.contains(where: { $0.user == me && $0.date > theirs.date }),
              !closedWithThanks(timeline, me: me),
              !theirs.reactors.contains(me), !theirs.replyUsers.contains(me),
              rules.inWindow(theirs.date, now: now) else { return nil }
        let inThread = theirs.threadTs.flatMap { $0 == theirs.ts ? nil : $0 }
        return SlackItem(channelId: conversation.id, ts: theirs.ts, threadTs: inThread, teamId: teamId,
                         place: conversation.isGroup ? .groupDM : .dm, from: from, text: theirs.text)
    }

    /// "Gracias!", "Got it - closed the ticket", "ok perfecto 👍": a short message that closes a loop.
    static let acknowledgments = ["thanks", "thank you", "thx", "ty", "got it", "ok", "okay", "cool", "great", "perfect",
                                  "sounds good", "will do", "noted", "nice", "awesome", "makes sense", "all good", "done",
                                  "gracias", "perfecto", "listo", "dale", "vale", "entendido", "genial", "de una", "buenísimo",
                                  "bueno", "claro", "excelente", "súper", "super", "👍", "🙏", "🙌", "✅", ":+1:", ":pray:", ":raised_hands:"]

    static func isAcknowledgment(_ text: String) -> Bool {
        let t = text.lowercased()
        return !t.contains("?") && t.split(whereSeparator: \.isWhitespace).count <= 8
            && acknowledgments.contains { ack in
                t.range(of: ack.first!.isLetter ? #"(?<![\p{L}])"# + NSRegularExpression.escapedPattern(for: ack) + #"(?![\p{L}])"# : NSRegularExpression.escapedPattern(for: ack),
                        options: .regularExpression) != nil
            }
    }

    /// You answered, and all they wrote since is short and question-free, with a thanks / ok among it: the loop
    /// is closed, nothing's owed.
    static func closedWithThanks(_ timeline: [SlackMessage], me: String) -> Bool {
        guard let mine = timeline.filter({ $0.user == me }).map(\.date).max() else { return false }
        let after = timeline.filter { $0.user != me && $0.date > mine }
        return !after.isEmpty
            && after.allSatisfy { !$0.text.contains("?") && $0.text.split(whereSeparator: \.isWhitespace).count <= 8 }
            && after.contains { isAcknowledgment($0.text) }
    }

    /// Teammates' messages in a DM (or, in a group DM, ones that @-mention you) since `since`: candidates for things
    /// they asked you to do. Mentions in channels come from search instead.
    public static func asksForYou(in messages: [SlackMessage], conversation: SlackConversation, me: String,
                                  since: Date) -> [SlackMatch] {
        var seen = Set<String>()
        return messages.filter { m in
            m.isHuman && m.user != me && m.date >= since && seen.insert(m.ts).inserted
                && (!conversation.isGroup || m.text.contains("<@\(me)"))
        }
        .map { m in
            SlackMatch(channelId: conversation.id, place: conversation.isGroup ? .groupDM : .dm, ts: m.ts,
                       threadTs: m.threadTs == m.ts ? nil : m.threadTs, user: m.user, text: m.text, permalink: nil)
        }
    }

    /// Whether a mention is worth a conversations.replies call: not yours, not in a DM (DMs are covered above),
    /// and old enough to count.
    public static func needsThreadCheck(_ match: SlackMatch, me: String, now: Date, rules: Rules) -> Bool {
        guard let user = match.user, user != me else { return false }
        if case .channel = match.place {} else { return false }
        return rules.inWindow(date(match.ts), now: now)
    }

    /// A mention is unanswered unless you reacted to it or wrote in its thread after it. `thread` is the
    /// conversations.replies result for the mention's thread (or the mention itself when it's top-level).
    public static func unansweredMention(_ match: SlackMatch, thread: [SlackMessage], me: String, teamId: String,
                                         now: Date, rules: Rules) -> SlackItem? {
        guard needsThreadCheck(match, me: me, now: now, rules: rules), let from = match.user,
              let message = thread.first(where: { $0.ts == match.ts }),   // deleted or unreadable: stay quiet
              !message.reactors.contains(me),
              !thread.contains(where: { $0.user == me && $0.date > message.date }),
              !(match.threadTs == nil && message.replyUsers.contains(me)),
              case .channel(let name) = match.place else { return nil }
        return SlackItem(channelId: match.channelId, ts: match.ts, threadTs: match.threadTs, teamId: teamId,
                         place: .mention(channel: name), from: from, text: match.text, permalink: match.permalink)
    }

    /// User ids mentioned inline (`<@U123>`), for name lookups.
    public static func mentionedUsers(in text: String) -> [String] {
        let ns = text as NSString
        return mentionPattern.matches(in: text, range: NSRange(location: 0, length: ns.length))
            .map { ns.substring(with: $0.range(at: 1)) }
    }

    static let mentionPattern = try! NSRegularExpression(pattern: #"<@([A-Z0-9]+)(?:\|[^>]*)?>"#)
    static let linkPattern = try! NSRegularExpression(pattern: #"<([^>|]+)(?:\|([^>]*))?>"#)

    /// Slack markup → one readable line: `<@U1>` → "@Ana", `<#C1|design>` → "#design", `<url|label>` → "label".
    public static func snippet(_ text: String, names: [String: String], limit: Int = snippetLength) -> String {
        let ns = text as NSString
        var out = ""
        var cursor = 0
        for m in linkPattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
            let target = ns.substring(with: m.range(at: 1))
            let label = m.range(at: 2).location != NSNotFound
                ? ns.substring(with: m.range(at: 2)).trimmingCharacters(in: CharacterSet(charactersIn: "@#")) : nil
            if target.hasPrefix("@") {
                out += "@" + (names[String(target.dropFirst())] ?? label ?? "someone")
            } else if target.hasPrefix("#") {
                out += "#" + (label ?? "channel")
            } else if target.hasPrefix("!") {
                out += "@" + (label ?? String(target.dropFirst().split(separator: "^").first ?? "here"))
            } else {
                out += label ?? target
            }
            cursor = m.range.location + m.range.length
        }
        out += ns.substring(from: cursor)
        var s = out.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
        s = s.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
        if s.isEmpty { return "(attachment)" }
        return s.count > limit ? String(s.prefix(limit - 1)).trimmingCharacters(in: .whitespaces) + "…" : s
    }

    /// Fills in sender names and turns raw text into a snippet; oldest first.
    public static func finalize(_ items: [SlackItem], names: [String: String]) -> [SlackItem] {
        items.map { item in
            var i = item
            i.fromName = names[item.from] ?? "Someone"
            i.text = snippet(item.text, names: names)
            return i
        }
        .sorted { $0.date < $1.date }
    }

    /// Items that aren't snoozed or marked handled (`hidden`: message key → hidden until).
    public static func visible(_ items: [SlackItem], hidden: [String: Date], now: Date) -> [SlackItem] {
        items.filter { (hidden[$0.id] ?? .distantPast) <= now }
    }

    /// Drops expired snoozes so the stored list stays small.
    public static func pruned(_ hidden: [String: Date], now: Date) -> [String: Date] {
        hidden.filter { $0.value > now }
    }
}
