import Foundation

/// The few GitHub REST calls Start work needs (same token as the GraphQL client).
public struct GitHubREST: Sendable {
    public enum CreateResult: Sendable, Equatable { case created, alreadyExists }

    let token: String
    let session: URLSession
    static let api = URL(string: "https://api.github.com/")!

    public init(token: String, session: URLSession = .shared) {
        self.token = token
        self.session = session
    }

    /// The repo's default branch ("main").
    public func defaultBranch(repo: String) async throws -> String {
        let (status, data) = try await request("GET", "repos/\(repo)")
        try Self.check(status, data)
        return try Self.parseDefaultBranch(data)
    }

    /// The commit a branch points at.
    public func headSHA(repo: String, branch: String) async throws -> String {
        let (status, data) = try await request("GET", "repos/\(repo)/git/ref/heads/\(Self.encode(branch))")
        try Self.check(status, data)
        return try Self.parseRefSHA(data)
    }

    /// Creates `refs/heads/<name>` at `sha`. An existing branch isn't an error.
    public func createBranch(repo: String, name: String, sha: String) async throws -> CreateResult {
        let (status, data) = try await request("POST", "repos/\(repo)/git/refs", body: ["ref": "refs/heads/\(name)", "sha": sha])
        return try Self.createResult(status: status, data: data)
    }

    /// Comments on a PR (PRs are issues for comments). Only called after an explicit confirmation in the UI.
    public func comment(repo: String, number: Int, body: String) async throws {
        let (status, data) = try await request("POST", "repos/\(repo)/issues/\(number)/comments", body: ["body": body])
        try Self.check(status, data)
    }

    /// Opens a pull request. Returns its number and web URL.
    public func createPull(repo: String, head: String, base: String, title: String, body: String, draft: Bool) async throws -> (number: Int, url: URL) {
        let (status, data) = try await request("POST", "repos/\(repo)/pulls",
                                               body: ["title": title, "head": head, "base": base, "body": body, "draft": draft])
        try Self.check(status, data)
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any], let number = obj["number"] as? Int,
              let html = obj["html_url"] as? String, let url = URL(string: html) else { throw GitHubClient.Failure.malformed }
        return (number, url)
    }

    /// Commit subjects on `head` that aren't on `base` (GitHub's compare), oldest first.
    public func compareCommits(repo: String, base: String, head: String) async throws -> [String] {
        let (status, data) = try await request("GET", "repos/\(repo)/compare/\(Self.encode(base))...\(Self.encode(head))")
        try Self.check(status, data)
        let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let commits = obj?["commits"] as? [[String: Any]] ?? []
        return commits.compactMap { (($0["commit"] as? [String: Any])?["message"] as? String)?
            .split(separator: "\n", maxSplits: 1).first.map(String.init) }
    }

    func request(_ method: String, _ path: String, body: [String: Any]? = nil) async throws -> (Int, Data) {
        guard let url = URL(string: path, relativeTo: Self.api) else { throw GitHubClient.Failure.malformed }
        var req = URLRequest(url: url, timeoutInterval: 30)
        req.httpMethod = method
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await session.data(for: req)
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
    }

    static func encode(_ branch: String) -> String {
        branch.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? branch
    }

    // MARK: - Parsing (pure)

    static func message(_ data: Data) -> String {
        ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["message"] as? String
            ?? String(decoding: data.prefix(200), as: UTF8.self)
    }

    static func check(_ status: Int, _ data: Data) throws {
        guard (200..<300).contains(status) else { throw GitHubClient.Failure.http(status, message(data)) }
    }

    public static func parseDefaultBranch(_ data: Data) throws -> String {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let branch = obj["default_branch"] as? String, !branch.isEmpty else { throw GitHubClient.Failure.malformed }
        return branch
    }

    public static func parseRefSHA(_ data: Data) throws -> String {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sha = (obj["object"] as? [String: Any])?["sha"] as? String else { throw GitHubClient.Failure.malformed }
        return sha
    }

    /// 201 → created; 422 "Reference already exists" → already exists; anything else is an error.
    public static func createResult(status: Int, data: Data) throws -> CreateResult {
        if status == 201 { return .created }
        let msg = message(data)
        if status == 422 && msg.lowercased().contains("already exists") { return .alreadyExists }
        throw GitHubClient.Failure.http(status, msg)
    }
}
