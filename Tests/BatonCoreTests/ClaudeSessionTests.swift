import Foundation
import Testing
@testable import BatonCore

struct ClaudeSessionTests {
    private let t0 = Date(timeIntervalSince1970: 1_000)
    private func e(_ name: String, _ s: Double, tool: String? = nil, message: String? = nil, plan: String? = nil) -> ClaudeEvent {
        ClaudeEvent(name: name, toolName: tool, message: message, plan: plan, date: t0.addingTimeInterval(s))
    }

    @Test func walksThroughPlanApprovalWorkAndFinish() {
        var events = [e("BatonLaunched", 0)]
        #expect(ClaudeSession.status(key: "QL-1", events: events)?.phase == .starting)
        events.append(e("SessionStart", 1))
        #expect(ClaudeSession.status(key: "QL-1", events: events)?.phase == .planning)
        events.append(e("PreToolUse", 60, tool: "ExitPlanMode", plan: "## Context\nFix it."))
        events.append(e("Notification", 61, message: "Claude needs your permission to use ExitPlanMode"))
        let ready = ClaudeSession.status(key: "QL-1", events: events)
        #expect(ready?.phase == .planReady && ready?.needsAttention == true && ready?.since == t0.addingTimeInterval(60))
        #expect(ready?.plan == "## Context\nFix it.")
        events.append(e("PostToolUse", 90, tool: "ExitPlanMode"))
        #expect(ClaudeSession.status(key: "QL-1", events: events)?.phase == .working)
        events.append(e("Notification", 120, message: "Claude needs your permission to use Bash"))
        #expect(ClaudeSession.status(key: "QL-1", events: events)?.phase == .needsYou("Claude needs your permission"))
        events.append(e("UserPromptSubmit", 130))
        events.append(e("Stop", 400))
        #expect(ClaudeSession.status(key: "QL-1", events: events)?.phase == .finished)
        events.append(e("BatonEnded", 500))
        #expect(ClaudeSession.status(key: "QL-1", events: events)?.phase == .ended)
    }

    @Test func stopWhilePlanningMeansItAskedSomething() {
        let s = ClaudeSession.status(key: "QL-1", events: [e("SessionStart", 0), e("Stop", 30)])
        #expect(s?.phase == .needsYou("Claude asked you something"))
        #expect(ClaudeSession.status(key: "QL-1", events: []) == nil)
    }

    @Test func parsesHookInput() throws {
        let json = #"{"session_id":"x","hook_event_name":"PreToolUse","tool_name":"ExitPlanMode","tool_input":{"plan":"Do it"}}"#
        let ev = try #require(ClaudeEvent.parse(Data(json.utf8), date: t0))
        #expect(ev.name == "PreToolUse" && ev.toolName == "ExitPlanMode" && ev.plan == "Do it")
        #expect(ClaudeEvent.parse(Data("nope".utf8), date: t0) == nil)
    }

    @Test func hooksSettingsAreValidJSONWithTheEvents() throws {
        let json = ClaudeSession.hooksSettings(statusRoot: "/tmp/s")
        let obj = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let hooks = try #require(obj["hooks"] as? [String: Any])
        #expect(Set(hooks.keys) == ["SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "Notification", "Stop", "SessionEnd"])
        #expect(json.contains("ExitPlanMode") && json.contains("BATON_TICKET"))
    }
}

struct FinishPRTests {
    private let issue = JiraIssue(key: "QL-2049", summary: "Home centers empty state", status: "In Progress", category: .inProgress,
                                  priority: nil, type: "Bug", url: URL(string: "https://acme.atlassian.net/browse/QL-2049")!,
                                  updated: nil, due: nil)

    @Test func titleFollowsTheTicket() {
        #expect(FinishPR.title(for: issue) == "fix: home centers empty state (QL-2049)")
    }

    @Test func bodyUsesThePlanCommitsAndTicket() {
        let plan = "# Plan\n\n## Context\nThe empty state on Home is outdated.\nMatch the new Figma.\n\n## Steps\n1. x"
        let body = FinishPR.body(issue: issue, commits: ["fix: new empty state", "test: cover it"], plan: plan)
        #expect(body.contains("## Summary\nThe empty state on Home is outdated. Match the new Figma."))
        #expect(body.contains("- fix: new empty state\n- test: cover it"))
        #expect(body.contains("[QL-2049](https://acme.atlassian.net/browse/QL-2049)"))
        #expect(FinishPR.body(issue: issue, commits: [], plan: nil).contains("## Summary\nHome centers empty state"))
    }

    @Test func findsTheTicketsBranch() {
        #expect(FinishPR.branch(for: "QL-2049", current: "dgutierrez/ql-2049-empty", local: ["main"]) == "dgutierrez/ql-2049-empty")
        #expect(FinishPR.branch(for: "QL-2049", current: "main", local: ["main", "dgutierrez/ql-2049-x"]) == "dgutierrez/ql-2049-x")
        #expect(FinishPR.branch(for: "QL-2049", current: "main", local: ["main"]) == nil)
    }
}

/// Opt-in, runs a real (tiny) Claude Code session: `BATON_LIVE_CLAUDE=1 swift test --filter LiveClaudeHooks`
struct LiveClaudeHooksTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["BATON_LIVE_CLAUDE"] != nil), .timeLimit(.minutes(3)))
    func hooksReportASession() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("baton-hooks-\(UUID().uuidString)")
        let status = tmp.appendingPathComponent("status")
        try FileManager.default.createDirectory(at: status, withIntermediateDirectories: true)
        let hooks = tmp.appendingPathComponent("hooks.json")
        try ClaudeSession.hooksSettings(statusRoot: status.path).write(to: hooks, atomically: true, encoding: .utf8)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-lc", "cd '\(tmp.path)' && BATON_TICKET=TEST-1 claude -p 'Reply with just: ok' --settings '\(hooks.path)'"]
        p.standardOutput = Pipe()
        try p.run()
        p.waitUntilExit()
        let dir = status.appendingPathComponent("TEST-1")
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])
        let events = files.compactMap { url in
            (try? Data(contentsOf: url)).flatMap {
                ClaudeEvent.parse($0, date: (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .now)
            }
        }.sorted { $0.date < $1.date }
        print("hook events:", events.map(\.name))
        #expect(events.map(\.name).contains("Stop"))
        print("status:", ClaudeSession.status(key: "TEST-1", events: events)?.label ?? "nil")
    }
}
