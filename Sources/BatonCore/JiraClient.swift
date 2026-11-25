import Foundation

/// Jira Cloud REST v3 with email + API token (Basic auth).
public struct JiraClient: Sendable {
    public enum Failure: Error, Equatable, CustomStringConvertible {
        case http(Int, String), malformed
        public var description: String {
            switch self {
            case .http(401, _): "Jira rejected the email/API token"
            case .http(let code, let msg): "Jira \(code): \(msg)"
            case .malformed: "Jira returned an unreadable response"
            }
        }
    }

    public let site: URL            // https://yourco.atlassian.net
    let authHeader: String
    let session: URLSession

    public init(site: URL, email: String, apiToken: String, session: URLSession = .shared) {
        self.site = site
        self.authHeader = "Basic " + Data("\(email):\(apiToken)".utf8).base64EncodedString()
        self.session = session
    }

    static let fields = ["summary", "status", "priority", "issuetype", "updated", "duedate"]

    /// Your unresolved issues, most urgent first.
    public static let myOpenJQL = "assignee = currentUser() AND statusCategory != Done ORDER BY priority DESC, updated DESC"

    public func search(_ jql: String, max: Int = 100) async throws -> [JiraIssue] {
        let body: [String: Any] = ["jql": jql, "fields": Self.fields, "maxResults": max]
        let data = try await request("POST", "/rest/api/3/search/jql", body: body)
        return try Self.parseIssues(data, site: site)
    }

    public func issues(keys: [String]) async throws -> [JiraIssue] {
        guard !keys.isEmpty else { return [] }
        return try await search("key in (\(keys.joined(separator: ",")))", max: keys.count)
    }

    /// Project keys visible to you (used to tell real ticket keys from things like UTF-8).
    public func projectKeys() async throws -> [String] {
        let data = try await request("GET", "/rest/api/3/project/search?maxResults=100", body: nil)
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let values = obj["values"] as? [[String: Any]] else { throw Failure.malformed }
        return values.compactMap { $0["key"] as? String }
    }

    /// The account the token belongs to (display name), to confirm a connection works.
    public func myself() async throws -> String {
        let data = try await request("GET", "/rest/api/3/myself", body: nil)
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Failure.malformed }
        return obj["displayName"] as? String ?? obj["emailAddress"] as? String ?? "your account"
    }

    /// The ticket with its description and links (a single-issue GET, so the list search stays small).
    public func issueDetail(_ key: String) async throws -> JiraIssueDetail {
        guard JiraKeys.isKey(key) else { throw Failure.malformed }
        let fields = (Self.fields + ["description", "issuelinks"]).joined(separator: ",")
        let data = try await request("GET", "/rest/api/3/issue/\(key)?fields=\(fields)", body: nil)
        return try Self.parseIssueDetail(data, site: site)
    }

    public func transitions(for key: String) async throws -> [JiraTransition] {
        let data = try await request("GET", "/rest/api/3/issue/\(key)/transitions", body: nil)
        return try Self.parseTransitions(data)
    }

    public func transition(_ key: String, to transition: JiraTransition) async throws {
        _ = try await request("POST", "/rest/api/3/issue/\(key)/transitions",
                              body: ["transition": ["id": transition.id]])
    }

    func request(_ method: String, _ path: String, body: [String: Any]?) async throws -> Data {
        guard let url = URL(string: path, relativeTo: site) else { throw Failure.malformed }
        var req = URLRequest(url: url, timeoutInterval: 30)
        req.httpMethod = method
        req.setValue(authHeader, forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await session.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let msg = (obj?["errorMessages"] as? [String])?.first ?? String(decoding: data.prefix(200), as: UTF8.self)
            throw Failure.http(status, msg)
        }
        return data
    }

    // MARK: - Parsing (pure)

    public static func parseIssues(_ data: Data, site: URL) throws -> [JiraIssue] {
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let issues = obj["issues"] as? [[String: Any]] else { throw Failure.malformed }
        return issues.compactMap { parseIssue($0, site: site) }
    }

    static func parseIssue(_ issue: [String: Any], site: URL) -> JiraIssue? {
        guard let key = issue["key"] as? String, let f = issue["fields"] as? [String: Any] else { return nil }
        let status = f["status"] as? [String: Any]
        return JiraIssue(
            key: key,
            summary: f["summary"] as? String ?? "",
            status: status?["name"] as? String ?? "",
            category: category(status),
            priority: (f["priority"] as? [String: Any])?["name"] as? String,
            type: (f["issuetype"] as? [String: Any])?["name"] as? String,
            url: site.appendingPathComponent("browse/\(key)"),
            updated: parseDate(f["updated"]),
            due: (f["duedate"] as? String).flatMap(parseDay))
    }

    static func category(_ status: [String: Any]?) -> JiraIssue.Category {
        let key = (status?["statusCategory"] as? [String: Any])?["key"] as? String
        return JiraIssue.Category(rawValue: key ?? "") ?? .todo
    }

    /// One issue with its description (ADF) and issue links.
    public static func parseIssueDetail(_ data: Data, site: URL) throws -> JiraIssueDetail {
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let issue = parseIssue(obj, site: site), let f = obj["fields"] as? [String: Any] else { throw Failure.malformed }
        let description = f["description"].flatMap(ADFNode.init(json:)).flatMap { $0.isBlank ? nil : $0 }
        let links: [JiraIssueLink] = (f["issuelinks"] as? [[String: Any]] ?? []).compactMap { link in
            let type = link["type"] as? [String: Any]
            let (other, relation): ([String: Any]?, String?) = link["outwardIssue"] != nil
                ? (link["outwardIssue"] as? [String: Any], type?["outward"] as? String)
                : (link["inwardIssue"] as? [String: Any], type?["inward"] as? String)
            guard let other, let key = other["key"] as? String else { return nil }
            let fields = other["fields"] as? [String: Any]
            let status = fields?["status"] as? [String: Any]
            return JiraIssueLink(relation: relation ?? "relates to", key: key, summary: fields?["summary"] as? String ?? "",
                                 status: status?["name"] as? String ?? "", category: category(status),
                                 url: site.appendingPathComponent("browse/\(key)"))
        }
        return JiraIssueDetail(issue: issue, description: description, links: links)
    }

    public static func parseTransitions(_ data: Data) throws -> [JiraTransition] {
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = obj["transitions"] as? [[String: Any]] else { throw Failure.malformed }
        return list.compactMap { t in
            guard let id = t["id"] as? String, let name = t["name"] as? String,
                  let to = t["to"] as? [String: Any] else { return nil }
            let cat = (to["statusCategory"] as? [String: Any])?["key"] as? String
            return JiraTransition(id: id, name: name, toStatus: to["name"] as? String ?? name,
                                  toCategory: JiraIssue.Category(rawValue: cat ?? "") ?? .todo)
        }
    }

    /// Jira timestamps look like 2026-11-24T17:02:11.123-0500.
    static func parseDate(_ value: Any?) -> Date? {
        guard let s = value as? String else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSSZ"
        return f.date(from: s)
    }

    static func parseDay(_ s: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: s)
    }
}
