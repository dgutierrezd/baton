import Foundation

/// Starting work on a ticket: the branch name, the branch prefix you use, and the Jira transition to In Progress.
public enum StartWork {
    /// Branch names are kept to about this many characters (the summary slug is cut at a word boundary).
    public static let maxBranchLength = 50

    /// "Fix: Center's “Journey” page (v2)" → "fix-centers-journey-page-v2". Only a–z, 0–9 and single dashes.
    public static func slug(_ text: String) -> String {
        let folded = text.replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "’", with: "")
            .folding(options: [.diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
        var out = ""
        var pendingDash = false
        for ch in folded.unicodeScalars {
            if ("a"..."z").contains(ch) || ("0"..."9").contains(ch) {
                if pendingDash && !out.isEmpty { out.append("-") }
                out.unicodeScalars.append(ch)
                pendingDash = false
            } else {
                pendingDash = true
            }
        }
        return out
    }

    /// `<prefix>/ql-2043-continue-records-request`, at most `maxLength` characters (whole words only).
    public static func branchName(prefix: String, key: String, summary: String, maxLength: Int = maxBranchLength) -> String {
        let p = cleanPrefix(prefix)
        var name = (p.isEmpty ? "" : p + "/") + slug(key)
        for word in slug(summary).split(separator: "-") {
            let candidate = name + "-" + word
            if candidate.count > maxLength { break }
            name = candidate
        }
        return name
    }

    /// A prefix as typed in Settings: no surrounding spaces or slashes, only characters git allows.
    public static func cleanPrefix(_ prefix: String) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
        let kept = String(String.UnicodeScalarView(prefix.unicodeScalars.filter(allowed.contains)))
        return kept.trimmingCharacters(in: CharacterSet(charactersIn: ".-"))
    }

    /// Why git would reject the name (a short, user-facing reason), or nil when it's fine.
    public static func branchNameProblem(_ name: String) -> String? {
        if name.isEmpty { return "Enter a branch name." }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._/-")
        if !name.unicodeScalars.allSatisfy(allowed.contains) { return "Use letters, numbers, dashes, dots and slashes only." }
        if name.contains("..") || name.contains("//") || name.contains("/.") { return "That isn't a valid git branch name." }
        if name.hasPrefix("/") || name.hasPrefix("-") || name.hasPrefix(".") || name.hasSuffix("/") || name.hasSuffix(".")
            || name.hasSuffix(".lock") { return "That isn't a valid git branch name." }
        if name.count > 200 { return "That name is too long." }
        return nil
    }

    /// "owner/name".
    public static func isValidRepo(_ repo: String) -> Bool {
        let parts = repo.split(separator: "/", omittingEmptySubsequences: false)
        return parts.count == 2 && parts.allSatisfy { !$0.isEmpty && !$0.contains(" ") }
    }

    /// The most common segment before "/" in your branch names (ties go to the most recent), else `fallback`.
    public static func inferPrefix(branches: [String], fallback: String) -> String {
        var counts: [String: Int] = [:]
        var order: [String] = []
        for branch in branches {
            let parts = branch.split(separator: "/", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let segment = String(parts[0])
            if counts[segment] == nil { order.append(segment) }
            counts[segment, default: 0] += 1
        }
        return order.max { counts[$0, default: 0] < counts[$1, default: 0] } ?? fallback
    }

    /// From your open and recently merged PRs; falls back to your GitHub login.
    public static func inferPrefix(_ github: GitHubSnapshot) -> String {
        let prs = (github.mine + github.mergedRecently).sorted { $0.createdAt > $1.createdAt }
        return inferPrefix(branches: prs.map(\.branch), fallback: github.viewer)
    }

    /// The transition into a status named "In Progress"; otherwise the first in-progress-category transition
    /// that isn't a review step. Nil when the workflow has neither.
    public static func inProgressTransition(_ transitions: [JiraTransition]) -> JiraTransition? {
        if let exact = transitions.first(where: { normalize($0.toStatus) == JiraStatusFilter.inProgressName }) { return exact }
        return transitions.first { t in
            t.toCategory == .inProgress && ![t.name, t.toStatus].contains { normalize($0).contains("review") }
        }
    }

    /// "Finish": the transition into a status named "In Review"; otherwise the first non-Done
    /// transition whose name or target mentions review (e.g. "Code Review", "Ready for Review").
    public static func reviewTransition(_ transitions: [JiraTransition]) -> JiraTransition? {
        if let exact = transitions.first(where: { normalize($0.toStatus) == "in review" }) { return exact }
        return transitions.first { t in
            t.toCategory != .done && [t.name, t.toStatus].contains { normalize($0).contains("review") }
        }
    }

    /// Already "In Progress": starting only creates the branch.
    public static func offersMove(_ issue: JiraIssue) -> Bool {
        normalize(issue.status) != JiraStatusFilter.inProgressName
    }

    public static func checkoutCommand(branch: String) -> String { "git fetch origin && git switch \(branch)" }

    static func normalize(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
}

/// What the Start sheet shows before you confirm.
public struct StartWorkDraft: Sendable, Equatable {
    public var issue: JiraIssue
    public var branch: String
    public var repo: String
    /// The repo's default branch, once fetched.
    public var base: String?
    public var baseError: String?
    /// Show "Move to In Progress" (Jira is connected and the ticket isn't already In Progress).
    public var offerMove: Bool
    /// On-device ticket check (missing acceptance criteria, repro steps, design link), when it's on.
    public var check: TicketCheckState?
    /// Your local clone, when "Plan with Claude Code" can run there (nil: not set up or not found).
    public var claudeFolder: String?

    public init(issue: JiraIssue, branch: String, repo: String, base: String? = nil, baseError: String? = nil, offerMove: Bool,
                check: TicketCheckState? = nil) {
        self.issue = issue; self.branch = branch; self.repo = repo; self.base = base; self.baseError = baseError
        self.offerMove = offerMove; self.check = check
    }
}

/// What you confirmed in the Start sheet.
public struct StartWorkRequest: Sendable, Equatable {
    public let issue: JiraIssue
    public let branch: String
    public let repo: String
    public let base: String
    public let moveToInProgress: Bool
    /// Open a Claude Code session in this folder, in plan mode, to plan the ticket.
    public let planInFolder: String?

    public init(issue: JiraIssue, branch: String, repo: String, base: String, moveToInProgress: Bool, planInFolder: String? = nil) {
        self.issue = issue; self.branch = branch; self.repo = repo; self.base = base; self.moveToInProgress = moveToInProgress
        self.planInFolder = planInFolder
    }
}

/// "Plan with Claude Code" on Start: a new Terminal session in your clone, on the new branch, with Claude Code in
/// plan mode and a prompt to read the whole ticket (Atlassian MCP) and every design (Figma MCP) before planning.
/// Plan mode means nothing is changed until you approve the plan in that session.
public enum ClaudePlan {
    public static func prompt(issue: JiraIssue, branch: String, base: String) -> String {
        """
        Plan the work for Jira ticket \(issue.key): "\(issue.summary)" (\(issue.url.absoluteString)).
        Branch \(branch) (from \(base)) is checked out for it.

        1. Read the whole ticket with the Atlassian MCP: description, acceptance criteria, comments, attachments, \
        subtasks and linked issues, plus any Confluence pages they link to.
        2. Find every Figma link in the ticket, its comments and linked issues. Open each one with the Figma MCP \
        (get_design_context and get_screenshot) and go through every frame and state: default, empty, loading, error, \
        and each screen size it shows.
        3. Explore the code this touches and follow the repo's CLAUDE.md conventions.
        4. Write a step-by-step implementation plan:
           - a requirements checklist mapped to the acceptance criteria;
           - the design details to match (components, copy, spacing, colors/tokens, states);
           - the files to change and what changes in each;
           - the tests to add or update;
           - open questions for the ticket's reporter or designer.

        If the Atlassian or Figma MCP isn't connected, say so at the top of the plan and list what you couldn't check. \
        Don't change any code until I approve the plan.
        """
    }

    /// Single-quotes a value for zsh.
    static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    /// The `.command` file Terminal runs: switch to the branch, then start Claude Code in plan mode with Baton's hooks
    /// (`--settings`), so the popover can show the session's status. Marks launch and exit for that status too.
    public static func script(folder: String, branch: String, promptFile: String, name: String, key: String,
                              statusRoot: String, settingsFile: String) -> String {
        let dir = "\(statusRoot)/\(key)"
        return """
        #!/bin/zsh -l
        # Opened by Baton's Start. Delete any time.
        export BATON_TICKET=\(quote(key))
        rm -rf \(quote(dir)) && mkdir -p \(quote(dir))
        print -r -- '{"hook_event_name":"BatonLaunched"}' > \(quote(dir))/0.launched
        cd \(quote(folder)) || { echo "Baton: can't open \(folder)"; exit 1; }
        clear
        echo "Baton → \(name): switching to \(branch)…"
        if ! { git fetch origin --quiet && git switch \(quote(branch)); }; then
          echo "⚠️  Couldn't switch to \(branch) (uncommitted changes?). Claude will plan from the current branch."
        fi
        claude --permission-mode plan --name \(quote(name)) --settings \(quote(settingsFile)) "$(cat \(quote(promptFile)))"
        print -r -- '{"hook_event_name":"BatonEnded"}' > "$(mktemp \(quote(dir))/$(date +%s).XXXXXX)"
        """
    }
}
