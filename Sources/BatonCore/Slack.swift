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
    public init(ts: String, user: String?, botId: String? = nil, subtype: String? = nil, text: String = "",
                threadTs: String? = nil, replyUsers: [String] = [], reactors: Set<String> = []) {
        self.ts = ts; self.user = user; self.botId = botId; self.subtype = subtype; self.text = text
        self.threadTs = threadTs; self.replyUsers = replyUsers; self.reactors = reactors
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

    /// A DM is unanswered when its latest human message is from someone else, is old enough (but inside the
    /// look-back), and you haven't reacted to it or replied in its thread.
    public static func unansweredDM(_ conversation: SlackConversation, history: [SlackMessage], me: String, teamId: String,
                                    now: Date, rules: Rules) -> SlackItem? {
        guard let last = history.filter({ $0.isHuman && ($0.threadTs == nil || $0.threadTs == $0.ts || $0.subtype == "thread_broadcast") })
            .max(by: { $0.date < $1.date }),
              let from = last.user, from != me,
              !last.reactors.contains(me), !last.replyUsers.contains(me),
              rules.inWindow(last.date, now: now) else { return nil }
        return SlackItem(channelId: conversation.id, ts: last.ts, teamId: teamId,
                         place: conversation.isGroup ? .groupDM : .dm, from: from, text: last.text)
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
