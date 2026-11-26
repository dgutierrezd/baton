import AppKit
import BatonCore
import Foundation

/// Finish → PR: reads the ticket's branch (in your clone when it's there, else on GitHub), drafts the PR, and on
/// confirm pushes, opens it and moves the ticket to In Review.
extension BatonModel {
    func prepareFinish(_ issue: JiraIssue) {
        closePanel()
        announce(nil)
        let repo = Pref.startRepoValue
        let existing = githubSnapshot?.mine.first { pr in
            pr.mergedAt == nil && JiraKeys.find(in: [pr.title, pr.branch, pr.body], projects: projectKeySet).contains(issue.key)
        }
        finishDraft = FinishDraft(issue: issue, repo: repo, existingPR: existing, loading: existing == nil,
                                  offerMove: jira != nil)
        guard existing == nil else { return }
        Task { await loadFinish(issue, repo: repo) }
    }

    private func loadFinish(_ issue: JiraIssue, repo: String) async {
        var d = FinishDraft(issue: issue, repo: repo, offerMove: jira != nil)
        defer {
            d.loading = false
            if finishDraft?.issue.key == issue.key { finishDraft = d }
        }
        guard let token = githubToken else { d.error = "Sign in to GitHub first (gh auth login)."; return }
        let rest = GitHubREST(token: token)
        do {
            let base = try await rest.defaultBranch(repo: repo)
            d.base = base
            if let folder = Pref.claudeFolder {
                _ = await Git.run(["fetch", "origin", "--quiet"], in: folder)
                let current = await Git.run(["rev-parse", "--abbrev-ref", "HEAD"], in: folder).out
                let local = await Git.run(["for-each-ref", "--format=%(refname:short)", "refs/heads"], in: folder).out
                    .split(separator: "\n").map(String.init)
                if let branch = FinishPR.branch(for: issue.key, current: current, local: local) {
                    d.branch = branch
                    d.commits = await Git.run(["log", "--reverse", "--format=%s", "origin/\(base)..\(branch)"], in: folder).out
                        .split(separator: "\n").map(String.init)
                    let upstream = await Git.run(["rev-list", "--count", "origin/\(branch)..\(branch)"], in: folder)
                    d.unpushed = upstream.ok ? Int(upstream.out) : d.commits.count
                    if branch == current {
                        d.uncommittedChanges = !(await Git.run(["status", "--porcelain"], in: folder).out.isEmpty)
                    }
                }
            }
            if d.branch == nil {
                let prefix = Pref.branchPrefixValue ?? inferredBranchPrefix ?? ""
                let guess = StartWork.branchName(prefix: prefix, key: issue.key, summary: issue.summary)
                if (try? await rest.headSHA(repo: repo, branch: guess)) != nil {
                    d.branch = guess
                    d.commits = try await rest.compareCommits(repo: repo, base: base, head: guess)
                    d.unpushed = 0
                }
            }
            guard let branch = d.branch else {
                d.error = "Couldn't find a branch for \(issue.key) in \(Pref.claudeFolder.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? repo). Start it from Baton, or name the branch with the key."
                return
            }
            _ = branch
            d.title = FinishPR.title(for: issue)
            d.body = FinishPR.body(issue: issue, commits: d.commits, plan: ClaudeSessions.shared.byKey[issue.key]?.plan)
        } catch {
            d.error = "Couldn't read \(repo): \(error)"
        }
    }

    func confirmFinish(_ request: FinishRequest) {
        finishDraft = nil
        let key = request.issue.key
        actionMessage = request.pr == nil ? "Finishing \(key)…" : "Opening the PR for \(key)…"
        // The ticket leaves My tickets right away (it's going to In Review); it comes back if anything fails.
        let ids = request.moveToReview && jira != nil ? ticketRows(key) : []
        leave(ids, RowExit(symbol: "checkmark.circle.fill", label: "Moving to In Review…"))
        Task {
            var parts: [String] = []
            do {
                if let pr = request.pr {
                    guard let token = githubToken else { throw AskActionError("Sign in to GitHub first.") }
                    if pr.push {
                        guard let folder = Pref.claudeFolder else { throw AskActionError("Set your local folder in Settings → Start work.") }
                        let pushed = await Git.run(["push", "-u", "origin", pr.branch], in: folder)
                        guard pushed.ok else { throw AskActionError("Couldn't push \(pr.branch): \(pushed.err)") }
                    }
                    let created = try await GitHubREST(token: token).createPull(repo: request.repo, head: pr.branch, base: pr.base,
                                                                               title: pr.title, body: pr.body, draft: pr.draft)
                    let name = "\(request.repo.split(separator: "/").last ?? "")#\(created.number)"
                    copy(created.url.absoluteString)
                    parts.append("Opened \(name)\(pr.draft ? " as a draft" : "") — link copied.")
                }
                if request.moveToReview, let jira {
                    let available = try await jira.transitions(for: key)
                    if let target = StartWork.reviewTransition(available) {
                        if Pref.jiraStatusFilter.includes(status: target.toStatus, category: target.toCategory) { restore(ids) }
                        try await jira.transition(key, to: target)
                        parts.append("\(key) → \(target.toStatus).")
                    } else {
                        restore(ids)
                        parts.append("\(key) has no In Review transition; move it in Jira.")
                    }
                }
                actionMessage = parts.joined(separator: " ")
            } catch {
                restore(ids)
                actionMessage = (parts + ["Couldn't finish \(key): \(error.localizedDescription)"]).joined(separator: " ")
            }
            await refresh()
        }
    }
}

/// Runs git in your clone through a login shell, so your SSH agent and credential helpers apply.
enum Git {
    struct Result: Sendable { var ok: Bool; var out: String; var err: String }

    static func run(_ args: [String], in folder: String) async -> Result {
        await Task.detached {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/zsh")
            let quoted = args.map { "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" }.joined(separator: " ")
            p.arguments = ["-lc", "git \(quoted)"]
            p.currentDirectoryURL = URL(fileURLWithPath: folder)
            let out = Pipe(), err = Pipe()
            p.standardOutput = out
            p.standardError = err
            do { try p.run() } catch { return Result(ok: false, out: "", err: error.localizedDescription) }
            let o = out.fileHandleForReading.readDataToEndOfFile()
            let e = err.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return Result(ok: p.terminationStatus == 0,
                          out: String(decoding: o, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines),
                          err: String(decoding: e, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
        }.value
    }
}
