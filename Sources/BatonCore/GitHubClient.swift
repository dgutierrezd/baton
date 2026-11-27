import Foundation

/// Everything Baton needs from GitHub, fetched in one GraphQL request.
public struct GitHubSnapshot: Sendable, Equatable {
    public var viewer: String
    /// Someone asked you to review.
    public var reviewRequested: [PullRequest]
    /// You reviewed before, and new commits landed since (GitHub drops these from review-requested).
    public var reReview: [PullRequest]
    /// Your open PRs.
    public var mine: [PullRequest]
    /// Your PRs merged recently (feeds "done → move the ticket").
    public var mergedRecently: [PullRequest]
    /// Others' PRs you reviewed since the previous workday (feeds the standup).
    public var reviewedRecently: [ReviewedPR]

    public init(viewer: String, reviewRequested: [PullRequest] = [], reReview: [PullRequest] = [],
                mine: [PullRequest] = [], mergedRecently: [PullRequest] = [], reviewedRecently: [ReviewedPR] = []) {
        self.viewer = viewer
        self.reviewRequested = reviewRequested
        self.reReview = reReview
        self.mine = mine
        self.mergedRecently = mergedRecently
        self.reviewedRecently = reviewedRecently
    }
}

/// A PR you reviewed, with when your latest review was submitted.
public struct ReviewedPR: Sendable, Equatable {
    public let pr: PullRequest
    public let reviewedAt: Date
    public init(pr: PullRequest, reviewedAt: Date) { self.pr = pr; self.reviewedAt = reviewedAt }
}

public struct GitHubClient: Sendable {
    public enum Failure: Error, Equatable, CustomStringConvertible {
        case http(Int, String), graphQL(String), malformed
        public var description: String {
            switch self {
            case .http(let code, let msg): "GitHub \(code): \(msg)"
            case .graphQL(let msg): "GitHub: \(msg)"
            case .malformed: "GitHub returned an unreadable response"
            }
        }
    }

    let token: String
    let session: URLSession
    static let endpoint = URL(string: "https://api.github.com/graphql")!

    public init(token: String, session: URLSession = .shared) {
        self.token = token
        self.session = session
    }

    /// `org:` qualifiers limit every search (repeated qualifiers are OR-ed by GitHub). Empty = everywhere.
    /// `reviewedSince` adds the PRs you reviewed since then (for the standup).
    /// "quilthealth" yes; "Å", "my org", "quilt/health" no. GitHub names are letters, digits and single dashes, up
    /// to 39 characters; anything else would scope the search to an org that can't exist and hide every PR.
    public static func isValidOrg(_ name: String) -> Bool {
        name.range(of: #"^[A-Za-z0-9](?:[A-Za-z0-9]|-(?=[A-Za-z0-9])){0,38}$"#, options: .regularExpression) != nil
    }

    /// The comma-separated "Only these orgs" setting → the valid names and the ones that were ignored.
    public static func parseOrgs(_ text: String) -> (valid: [String], ignored: [String]) {
        let names = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return (names.filter(isValidOrg), names.filter { !isValidOrg($0) })
    }

    public static func query(orgs: [String], mergedSince: Date, reviewedSince: Date? = nil) -> String {
        let scope = orgs.map { "org:\($0)" }.joined(separator: " ")
        func day(_ date: Date) -> String { ISO8601DateFormatter.string(from: date, timeZone: .gmt, formatOptions: [.withFullDate]) }
        func q(_ s: String) -> String { "\"\(s) \(scope)\"" }
        return """
        query {
          viewer { login }
          reviewRequested: search(query: \(q("is:pr is:open archived:false review-requested:@me")), type: ISSUE, first: 50) { nodes { ...pr } }
          reviewedByMe: search(query: \(q("is:pr is:open archived:false reviewed-by:@me -author:@me")), type: ISSUE, first: 50) { nodes { ...pr } }
          mine: search(query: \(q("is:pr is:open archived:false author:@me")), type: ISSUE, first: 50) { nodes { ...pr } }
          merged: search(query: \(q("is:pr is:merged author:@me merged:>=\(day(mergedSince))")), type: ISSUE, first: 50) { nodes { ...pr } }
          \(reviewedSince.map { "reviewed: search(query: \(q("is:pr reviewed-by:@me -author:@me updated:>=\(day($0))")), type: ISSUE, first: 30) { nodes { ...pr } }" } ?? "")
        }
        fragment pr on PullRequest {
          id number title url isDraft createdAt updatedAt mergedAt body headRefName additions deletions
          reviewDecision mergeable
          author { login }
          repository { nameWithOwner viewerDefaultMergeMethod }
          commits(last: 1) { nodes { commit { committedDate statusCheckRollup { state } } } }
          latestReviews(first: 30) { nodes { author { login } submittedAt } }
          reviewRequests(first: 10) { nodes { requestedReviewer { ... on User { login } ... on Team { name } ... on Mannequin { login } } } }
        }
        """
    }

    public func snapshot(orgs: [String], mergedSince: Date, reviewedSince: Date? = nil) async throws -> GitHubSnapshot {
        let data = try await post(["query": Self.query(orgs: orgs, mergedSince: mergedSince, reviewedSince: reviewedSince)])
        return try Self.parseSnapshot(data)
    }

    /// Merges with the repo's default method. Returns the PR URL.
    public func merge(_ pr: PullRequest) async throws {
        let mutation = """
        mutation($id: ID!, $method: PullRequestMergeMethod!) {
          mergePullRequest(input: { pullRequestId: $id, mergeMethod: $method }) { pullRequest { merged } }
        }
        """
        let data = try await post(["query": mutation, "variables": ["id": pr.id, "method": pr.defaultMergeMethod]])
        let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        if let errors = obj?["errors"] as? [[String: Any]], let first = errors.first {
            throw Failure.graphQL(first["message"] as? String ?? "merge failed")
        }
    }

    func post(_ body: [String: Any]) async throws -> Data {
        var req = URLRequest(url: Self.endpoint, timeoutInterval: 30)
        req.httpMethod = "POST"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await session.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let msg = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["message"] as? String
            throw Failure.http(status, msg ?? String(decoding: data.prefix(200), as: UTF8.self))
        }
        return data
    }

    // MARK: - Parsing (pure; tested with fixtures)

    public static func parseSnapshot(_ data: Data) throws -> GitHubSnapshot {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Failure.malformed }
        if let errors = obj["errors"] as? [[String: Any]], obj["data"] == nil {
            throw Failure.graphQL(errors.first?["message"] as? String ?? "query failed")
        }
        guard let d = obj["data"] as? [String: Any],
              let viewer = (d["viewer"] as? [String: Any])?["login"] as? String else { throw Failure.malformed }

        func list(_ key: String) -> [[String: Any]] {
            ((d[key] as? [String: Any])?["nodes"] as? [[String: Any]] ?? []).filter { !$0.isEmpty }
        }
        let requested = list("reviewRequested").compactMap(parsePR)
        let requestedIds = Set(requested.map(\.id))
        // Re-review: my latest review is older than the head commit, and it isn't already requested.
        let reReview = list("reviewedByMe").compactMap { node -> PullRequest? in
            guard let pr = parsePR(node), !requestedIds.contains(pr.id),
                  let mine = lastReview(by: viewer, in: node), let head = headCommitDate(node), head > mine else { return nil }
            return pr
        }
        let reviewed = list("reviewed").compactMap { node -> ReviewedPR? in
            guard let pr = parsePR(node), pr.author != viewer, let at = lastReview(by: viewer, in: node) else { return nil }
            return ReviewedPR(pr: pr, reviewedAt: at)
        }
        return GitHubSnapshot(viewer: viewer, reviewRequested: requested, reReview: reReview,
                              mine: list("mine").compactMap(parsePR), mergedRecently: list("merged").compactMap(parsePR),
                              reviewedRecently: reviewed)
    }

    static func parsePR(_ n: [String: Any]) -> PullRequest? {
        guard let id = n["id"] as? String, let number = n["number"] as? Int, let title = n["title"] as? String,
              let urlString = n["url"] as? String, let url = URL(string: urlString),
              let repo = (n["repository"] as? [String: Any])?["nameWithOwner"] as? String else { return nil }
        let commit = ((n["commits"] as? [String: Any])?["nodes"] as? [[String: Any]])?.first?["commit"] as? [String: Any]
        let rollup = (commit?["statusCheckRollup"] as? [String: Any])?["state"] as? String
        let checks: PullRequest.Checks = switch rollup {
            case "SUCCESS": .passing
            case "FAILURE", "ERROR": .failing
            case "PENDING", "EXPECTED": .pending
            default: .none
        }
        let review: PullRequest.Review = switch n["reviewDecision"] as? String {
            case "APPROVED": .approved
            case "CHANGES_REQUESTED": .changesRequested
            case "REVIEW_REQUIRED": .reviewRequired
            default: .none
        }
        let mergeable: PullRequest.Mergeable = switch n["mergeable"] as? String {
            case "MERGEABLE": .mergeable
            case "CONFLICTING": .conflicting
            default: .unknown
        }
        return PullRequest(
            id: id, number: number, title: title, url: url, repo: repo,
            author: (n["author"] as? [String: Any])?["login"] as? String ?? "ghost",
            branch: n["headRefName"] as? String ?? "", body: n["body"] as? String ?? "",
            isDraft: n["isDraft"] as? Bool ?? false,
            createdAt: date(n["createdAt"]) ?? .distantPast, updatedAt: date(n["updatedAt"]) ?? .distantPast,
            mergedAt: date(n["mergedAt"]), review: review, checks: checks, mergeable: mergeable,
            additions: n["additions"] as? Int ?? 0, deletions: n["deletions"] as? Int ?? 0,
            defaultMergeMethod: (n["repository"] as? [String: Any])?["viewerDefaultMergeMethod"] as? String ?? "MERGE",
            requestedReviewers: ((n["reviewRequests"] as? [String: Any])?["nodes"] as? [[String: Any]] ?? []).compactMap {
                let who = $0["requestedReviewer"] as? [String: Any]
                return who?["login"] as? String ?? who?["name"] as? String
            })
    }

    static func lastReview(by login: String, in n: [String: Any]) -> Date? {
        ((n["latestReviews"] as? [String: Any])?["nodes"] as? [[String: Any]] ?? [])
            .filter { ($0["author"] as? [String: Any])?["login"] as? String == login }
            .compactMap { date($0["submittedAt"]) }
            .max()
    }

    static func headCommitDate(_ n: [String: Any]) -> Date? {
        let commit = ((n["commits"] as? [String: Any])?["nodes"] as? [[String: Any]])?.first?["commit"] as? [String: Any]
        return date(commit?["committedDate"])
    }

    static func date(_ value: Any?) -> Date? {
        guard let s = value as? String else { return nil }
        return ISO8601DateFormatter().date(from: s)
    }
}
