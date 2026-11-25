import Foundation

/// The newest failed CI run for a PR's branch (from `gh run list --json`).
public struct FailedRun: Sendable, Equatable {
    public let id: Int
    public let url: URL
    public let name: String
    public init(id: Int, url: URL, name: String) { self.id = id; self.url = url; self.name = name }
}

/// "Why?" on a PR with failing checks: the failed run's log tail, cleaned and redacted, for the on-device model.
/// Read-only: Baton only runs `gh run list` and `gh run view --log-failed`.
public enum FailureLog {
    public static let maxLines = 150
    /// Characters of log the model reads (the newest win).
    public static let budget = 4_200

    public static func runListArguments(repo: String, branch: String) -> [String] {
        ["run", "list", "--repo", repo, "--branch", branch, "--limit", "10",
         "--json", "databaseId,url,conclusion,status,workflowName,createdAt"]
    }

    public static func logArguments(repo: String, runId: Int) -> [String] {
        ["run", "view", "\(runId)", "--repo", repo, "--log-failed"]
    }

    /// The newest completed run that failed (gh lists newest first).
    public static func parseRunList(_ data: Data) -> FailedRun? {
        guard let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        for run in list {
            guard let conclusion = run["conclusion"] as? String,
                  ["failure", "timed_out", "startup_failure"].contains(conclusion.lowercased()),
                  let id = run["databaseId"] as? Int, let s = run["url"] as? String, let url = URL(string: s) else { continue }
            return FailedRun(id: id, url: url, name: run["workflowName"] as? String ?? "CI")
        }
        return nil
    }

    /// `gh run view --log-failed` prints "job<TAB>step<TAB>2026-11-25T10:00:00.1234567Z line". Keeps
    /// "step | line" (the step only when it changes), drops timestamps and ANSI colours.
    public static func clean(_ raw: String) -> [String] {
        var out: [String] = []
        var lastStep: String?
        for rawLine in raw.split(separator: "\n", omittingEmptySubsequences: false) {
            var line = String(rawLine).replacingOccurrences(of: #"\x{1B}\[[0-9;]*[A-Za-z]"#, with: "", options: .regularExpression)
            let cols = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            if cols.count == 3 {
                let step = String(cols[1])
                line = String(cols[2])
                if step != lastStep { out.append("== \(step) =="); lastStep = step }
            }
            line = line.replacingOccurrences(of: #"^\d{4}-\d\d-\d\dT[\d:.]+Z ?"#, with: "", options: .regularExpression)
            line = line.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("##[group]") || line.hasPrefix("##[endgroup]") { continue }
            out.append(line.replacingOccurrences(of: "##[error]", with: "ERROR: "))
        }
        return out
    }

    /// Hides anything that looks like a credential before the text goes anywhere (the model included).
    public static func redact(_ text: String) -> String {
        var s = text
        for (pattern, replacement) in redactions {
            s = pattern.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length), withTemplate: replacement)
        }
        return s
    }

    static let redactions: [(NSRegularExpression, String)] = [
        (#"-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?(-----END [A-Z ]*PRIVATE KEY-----|$)"#, "[redacted private key]"),
        (#"\bgh[pousr]_[A-Za-z0-9]{20,}"#, "[redacted]"),
        (#"\bgithub_pat_[A-Za-z0-9_]{20,}"#, "[redacted]"),
        (#"\bxox[abposr]-[A-Za-z0-9-]{10,}"#, "[redacted]"),
        (#"\b(?:AKIA|ASIA)[0-9A-Z]{16}\b"#, "[redacted]"),
        (#"\bAIza[0-9A-Za-z_-]{35}\b"#, "[redacted]"),
        (#"\bsk-[A-Za-z0-9_-]{20,}"#, "[redacted]"),
        (#"\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}"#, "[redacted jwt]"),
        (#"(?i)\b(bearer|basic)\s+[A-Za-z0-9._~+/=-]{12,}"#, "$1 [redacted]"),
        (#"(?i)\b([A-Za-z0-9_]*(?:password|passwd|pwd|secret|token|api[_-]?key|access[_-]?key|private[_-]?key|client[_-]?secret|auth)[A-Za-z0-9_]*)(\s*[:=]\s*)("[^"]*"|'[^']*'|\S+)"#, "$1$2[redacted]"),
        (#"(?i)(://)[^/\s:@]+:[^/\s@]+@"#, "$1[redacted]@"),
        (#"\b[A-Fa-f0-9]{40,}\b"#, "[hash]"),
        (#"\b[A-Za-z0-9+/]{48,}={0,2}"#, "[redacted]"),
    ].map { (try! NSRegularExpression(pattern: $0.0), $0.1) }

    /// The last `maxLines` meaningful lines, redacted, trimmed to the model's budget (newest kept).
    public static func tail(_ raw: String, lines: Int = maxLines) -> String {
        let cleaned = Array(clean(raw).suffix(lines)).map(redact)
        return PromptBudget.newest(cleaned, maxChars: budget, perLine: 300).kept.joined(separator: "\n")
    }

    public static func prompt(pr: String, title: String, workflow: String, log: String) -> AIPrompt {
        let instructions = """
        You are a senior engineer reading the tail of a failed CI log. Find the first real error (not warnings or \
        follow-on noise). Be specific and brief. Only name files, tests or commands that appear in the log; if the \
        log doesn't show the location, leave it empty. Don't guess beyond the log.
        """
        let p = "PR \(pr) “\(Standup.clip(title))”, workflow “\(workflow)”. Failed log (newest last):\n\(log)\n\nWhat failed, where, and how to fix it?"
        return AIPrompt(instructions: instructions, prompt: p, temperature: 0.2)
    }

    /// A location the model gave that the log doesn't contain is dropped (it must not invent files).
    public static func checked(_ d: FailureDiagnosis, log: String) -> FailureDiagnosis {
        var d = d
        let loc = d.location.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "`\"'")))
        let core = loc.split(separator: ":").first.map(String.init) ?? loc
        if loc.isEmpty || core.isEmpty || !log.localizedCaseInsensitiveContains(core) { d.location = "" } else { d.location = loc }
        d.cause = d.cause.trimmingCharacters(in: .whitespacesAndNewlines)
        d.fix = d.fix.trimmingCharacters(in: .whitespacesAndNewlines)
        return d
    }
}

/// "Ticket check" on Start: what's missing from the ticket, found without AI, plus model-drafted questions.
public enum TicketCheck {
    public enum Gap: String, Sendable, CaseIterable {
        case description, acceptanceCriteria, reproSteps, designLink
        public var label: String {
            switch self {
            case .description: "No description"
            case .acceptanceCriteria: "No acceptance criteria"
            case .reproSteps: "No steps to reproduce"
            case .designLink: "No design link"
            }
        }
    }

    /// Gaps in the ticket. Bugs need repro steps; stories and tasks that read like UI work want a design link.
    public static func gaps(issue: JiraIssue, text: String, links: [String] = []) -> [Gap] {
        let t = text.lowercased()
        guard t.trimmingCharacters(in: .whitespacesAndNewlines).count >= 20 else { return [.description] }
        var gaps: [Gap] = []
        let isBug = (issue.type ?? "").lowercased().contains("bug")
        let ac = ["acceptance criteria", "acceptance", "definition of done", "given ", "should ", "must ", "expected"]
        if !isBug && !ac.contains(where: t.contains) { gaps.append(.acceptanceCriteria) }
        let repro = ["steps to reproduce", "repro", "1.", "expected", "actual", "to reproduce"]
        if isBug && !repro.contains(where: t.contains) { gaps.append(.reproSteps) }
        let ui = ["screen", "page", "button", "modal", "ui", "layout", "design", "card", "empty state", "view"]
        let all = (links + [t]).joined(separator: " ").lowercased()
        let hasDesign = ["figma.com", "sketch.cloud", "zeplin", "invisionapp", "design:", "mockup"].contains(where: all.contains)
        let summary = issue.summary.lowercased()
        if !isBug && ui.contains(where: { summary.contains($0) || t.contains($0) }) && !hasDesign { gaps.append(.designLink) }
        return gaps
    }

    public static func prompt(issue: JiraIssue, text: String, gaps: [Gap]) -> AIPrompt {
        let instructions = """
        You help a developer ask the ticket's reporter good clarifying questions before starting work. \
        Write at most 3 short, specific, friendly questions. Base them only on the ticket and the listed gaps. \
        Never assume answers or invent details.
        """
        var p = "TICKET \(issue.key) (\(issue.type ?? "Task")): \(Standup.clip(issue.summary))\n"
        p += "DESCRIPTION:\n\(text.isEmpty ? "(empty)" : PromptBudget.clip(text, maxChars: 2_400))\n\n"
        p += "GAPS: \(gaps.isEmpty ? "none found" : gaps.map(\.label).joined(separator: "; "))\n\nWrite the questions."
        return AIPrompt(instructions: instructions, prompt: p, temperature: 0.4)
    }

    /// URLs in a Jira description (inline cards and link marks), for the design-link check.
    public static func links(in node: ADFNode) -> [String] {
        var out: [String] = []
        if let url = node.attrs["url"] ?? node.attrs["href"] { out.append(url) }
        for mark in node.marks { if let href = mark.attrs["href"] { out.append(href) } }
        for child in node.content { out += links(in: child) }
        return out
    }
}

/// What the Start sheet shows under "Ticket check".
public enum TicketCheckState: Sendable, Equatable {
    case checking
    case done(gaps: [TicketCheck.Gap], questions: [String])
    case failed(String)
}
