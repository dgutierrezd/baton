import Foundation

/// Slack Web API with a user token (xoxp-…). Read-only except `postMessage`, which only runs after you confirm.
/// Never logs message text.
public struct SlackClient: Sendable {
    public enum Failure: Error, Equatable, CustomStringConvertible {
        case http(Int), api(String), rateLimited(TimeInterval), malformed
        public var description: String {
            switch self {
            case .api("invalid_auth"), .api("not_authed"), .api("token_revoked"), .api("account_inactive"):
                "Slack rejected the token"
            case .api("missing_scope"): "The Slack token is missing a scope (see Settings → Slack)"
            case .api("channel_not_found"): "Slack couldn't find that channel"
            case .api("not_in_channel"): "You aren't a member of that channel"
            case .api(let e): "Slack: \(e)"
            case .http(let code): "Slack \(code)"
            case .rateLimited(let s): "Slack asked Baton to slow down (retry in \(Int(s))s)"
            case .malformed: "Slack returned an unreadable response"
            }
        }
    }

    let token: String
    let session: URLSession
    static let base = URL(string: "https://slack.com/api/")!

    public init(token: String, session: URLSession = .shared) {
        self.token = token
        self.session = session
    }

    public func authTest() async throws -> SlackIdentity {
        try Self.parseAuthTest(try await call("auth.test"))
    }

    /// Your DMs and group DMs (one page, small enough to rank and trim).
    public func directConversations() async throws -> [SlackConversation] {
        try Self.parseConversations(try await call("users.conversations",
                                                    ["types": "im,mpim", "exclude_archived": "true", "limit": "200"]))
    }

    /// The newest top-level messages, keeping those since `oldest`. Slack is asked for the newest `limit` (no
    /// `oldest` parameter): given only `oldest`, conversations.history pages from the *oldest* end of the range,
    /// which hid your later replies and showed answered messages as unanswered.
    public func history(channel: String, oldest: Date, limit: Int = 15) async throws -> [SlackMessage] {
        try Self.parseMessages(try await call("conversations.history", ["channel": channel, "limit": "\(limit)"]))
            .filter { $0.date >= oldest }
    }

    /// A thread from `oldest` (inclusive) on: the message itself and the replies after it.
    public func replies(channel: String, thread: String, oldest: String, limit: Int = 100) async throws -> [SlackMessage] {
        try Self.parseMessages(try await call("conversations.replies",
                                               ["channel": channel, "ts": thread, "oldest": oldest, "inclusive": "true",
                                                "limit": "\(limit)"]))
    }

    /// Messages that @-mention `userId` since `after`, newest first.
    public func searchMentions(of userId: String, after: Date, count: Int = 30) async throws -> [SlackMatch] {
        try Self.parseSearch(try await call("search.messages", ["query": Self.mentionQuery(userId, after: after),
                                                                 "sort": "timestamp", "sort_dir": "desc", "count": "\(count)"]))
    }

    /// Messages *you* sent since `after`, newest first (for the promise tracker).
    public func searchOwnMessages(of userId: String, after: Date, count: Int = 50) async throws -> [SlackMatch] {
        try Self.parseSearch(try await call("search.messages", ["query": Self.ownQuery(userId, after: after),
                                                                 "sort": "timestamp", "sort_dir": "desc", "count": "\(count)"]))
    }

    /// `from:<@U123> after:2026-11-24` (search's `after:` is exclusive, so the day before).
    public static func ownQuery(_ userId: String, after: Date, calendar: Calendar = .current) -> String {
        mentionQuery(userId, after: after, calendar: calendar).replacingOccurrences(of: "<@\(userId)>", with: "from:<@\(userId)>")
    }

    /// Recent messages matching `query` (e.g. a ticket key), newest first.
    public func searchMessages(_ query: String, count: Int = 20) async throws -> [SlackMatch] {
        try Self.parseSearch(try await call("search.messages", ["query": query, "sort": "timestamp", "sort_dir": "desc",
                                                                 "count": "\(count)"]))
    }

    public func userName(_ id: String) async throws -> String {
        try Self.parseUserName(try await call("users.info", ["user": id]))
    }

    public func permalink(channel: String, ts: String) async throws -> URL {
        let obj = try Self.check(try await call("chat.getPermalink", ["channel": channel, "message_ts": ts]))
        guard let s = obj["permalink"] as? String, let url = URL(string: s) else { throw Failure.malformed }
        return url
    }

    /// Posts as you (in a thread when `threadTs` is set). Only called after an explicit confirmation in the UI.
    public func postMessage(channel: String, text: String, threadTs: String? = nil) async throws {
        var req = URLRequest(url: Self.base.appendingPathComponent("chat.postMessage"), timeoutInterval: 30)
        req.httpMethod = "POST"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: Self.postBody(channel: channel, text: text, threadTs: threadTs))
        _ = try Self.check(try await send(req))
    }

    /// The token's scopes, from the `x-oauth-scopes` header Slack returns on auth.test (read-only).
    public func grantedScopes() async throws -> Set<String> {
        var req = URLRequest(url: Self.base.appendingPathComponent("auth.test"), timeoutInterval: 30)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await session.data(for: req)
        _ = try Self.check(data)
        return Self.parseScopes((response as? HTTPURLResponse)?.value(forHTTPHeaderField: "x-oauth-scopes"))
    }

    public static func parseScopes(_ header: String?) -> Set<String> {
        Set((header ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
    }

    static func postBody(channel: String, text: String, threadTs: String?) -> [String: String] {
        var body = ["channel": channelParameter(channel), "text": text]
        if let threadTs { body["thread_ts"] = threadTs }
        return body
    }

    func call(_ method: String, _ params: [String: String] = [:]) async throws -> Data {
        var c = URLComponents(url: Self.base.appendingPathComponent(method), resolvingAgainstBaseURL: false)!
        if !params.isEmpty { c.queryItems = params.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        var req = URLRequest(url: c.url!, timeoutInterval: 30)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return try await send(req)
    }

    func send(_ req: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: req)
        let http = response as? HTTPURLResponse
        if http?.statusCode == 429 {
            throw Failure.rateLimited(Double(http?.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 60)
        }
        guard let status = http?.statusCode, (200..<300).contains(status) else { throw Failure.http(http?.statusCode ?? 0) }
        return data
    }

    // MARK: - Pure helpers (tested with fake fixtures)

    static func ts(_ date: Date) -> String { String(format: "%.6f", date.timeIntervalSince1970) }

    /// `<@U123> after:2026-11-21` (the day before `after`, since Slack's `after:` is exclusive).
    public static func mentionQuery(_ userId: String, after: Date, calendar: Calendar = .current) -> String {
        let day = calendar.date(byAdding: .day, value: -1, to: after) ?? after
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return "<@\(userId)> after:\(f.string(from: day))"
    }

    /// Channel ids (C…/G…/D…) pass through; names get a "#".
    public static func channelParameter(_ channel: String) -> String {
        let c = channel.trimmingCharacters(in: .whitespacesAndNewlines)
        let isID = c.count >= 9 && c.allSatisfy { $0.isUppercase || $0.isNumber } && ["C", "G", "D"].contains(c.first.map(String.init) ?? "")
        return isID || c.hasPrefix("#") ? c : "#" + c
    }

    /// Throws Slack's `error` when `ok` is false.
    static func check(_ data: Data) throws -> [String: Any] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Failure.malformed }
        guard obj["ok"] as? Bool == true else { throw Failure.api(obj["error"] as? String ?? "request failed") }
        return obj
    }

    public static func parseAuthTest(_ data: Data) throws -> SlackIdentity {
        let o = try check(data)
        guard let userId = o["user_id"] as? String, let teamId = o["team_id"] as? String else { throw Failure.malformed }
        return SlackIdentity(userId: userId, user: o["user"] as? String ?? userId, teamId: teamId, team: o["team"] as? String ?? teamId)
    }

    public static func parseConversations(_ data: Data) throws -> [SlackConversation] {
        let o = try check(data)
        guard let list = o["channels"] as? [[String: Any]] else { throw Failure.malformed }
        return list.compactMap { c in
            guard let id = c["id"] as? String, c["is_user_deleted"] as? Bool != true, c["is_archived"] as? Bool != true else { return nil }
            func seconds(_ v: Any?) -> Date? {
                guard let n = (v as? NSNumber)?.doubleValue, n > 0 else { return nil }
                return Date(timeIntervalSince1970: n > 10_000_000_000 ? n / 1_000 : n)   // `updated` is in ms
            }
            return SlackConversation(id: id, isGroup: c["is_mpim"] as? Bool ?? false, user: c["user"] as? String,
                                     updated: seconds(c["updated"]), created: seconds(c["created"]),
                                     priority: (c["priority"] as? NSNumber)?.doubleValue ?? 0)
        }
    }

    public static func parseMessages(_ data: Data) throws -> [SlackMessage] {
        let o = try check(data)
        guard let list = o["messages"] as? [[String: Any]] else { throw Failure.malformed }
        return list.compactMap { m in
            guard let ts = m["ts"] as? String else { return nil }
            let reactors = (m["reactions"] as? [[String: Any]] ?? []).flatMap { $0["users"] as? [String] ?? [] }
            return SlackMessage(ts: ts, user: m["user"] as? String, botId: m["bot_id"] as? String,
                                subtype: m["subtype"] as? String, text: m["text"] as? String ?? "",
                                threadTs: m["thread_ts"] as? String, replyUsers: m["reply_users"] as? [String] ?? [],
                                reactors: Set(reactors), latestReply: m["latest_reply"] as? String)
        }
    }

    public static func parseSearch(_ data: Data) throws -> [SlackMatch] {
        let o = try check(data)
        let matches = (o["messages"] as? [String: Any])?["matches"] as? [[String: Any]] ?? []
        return matches.compactMap { m in
            guard let ts = m["ts"] as? String, let channel = m["channel"] as? [String: Any],
                  let id = channel["id"] as? String else { return nil }
            let place: SlackMatch.Place = channel["is_im"] as? Bool == true ? .dm
                : channel["is_mpim"] as? Bool == true ? .groupDM
                : .channel(channel["name"] as? String ?? id)
            let permalink = (m["permalink"] as? String).flatMap(URL.init(string:))
            let threadTs = permalink.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems }?
                .first { $0.name == "thread_ts" }?.value
            return SlackMatch(channelId: id, place: place, ts: ts, threadTs: threadTs == ts ? nil : threadTs,
                              user: m["user"] as? String, text: m["text"] as? String ?? "", permalink: permalink,
                              userName: m["username"] as? String)
        }
    }

    public static func parseUserName(_ data: Data) throws -> String {
        let o = try check(data)
        guard let user = o["user"] as? [String: Any] else { throw Failure.malformed }
        let profile = user["profile"] as? [String: Any]
        for candidate in [profile?["display_name"], profile?["real_name"], user["real_name"], user["name"]] {
            if let s = candidate as? String, !s.trimmingCharacters(in: .whitespaces).isEmpty { return s }
        }
        throw Failure.malformed
    }
}
