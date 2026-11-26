import Foundation
import Testing
@testable import BatonCore

struct ClaudePlanTests {
    private let issue = JiraIssue(key: "QL-2049", summary: "Home centers empty state", status: "To Do", category: .todo,
                                  priority: "High", type: "Story", url: URL(string: "https://acme.atlassian.net/browse/QL-2049")!,
                                  updated: nil, due: nil)

    @Test func promptAsksForTicketDesignsAndApproval() {
        let p = ClaudePlan.prompt(issue: issue, branch: "dgutierrez/ql-2049-empty-state", base: "main")
        #expect(p.contains("QL-2049") && p.contains("https://acme.atlassian.net/browse/QL-2049"))
        #expect(p.contains("Atlassian MCP") && p.contains("Figma MCP") && p.contains("get_design_context"))
        #expect(p.contains("Don't change any code until I approve the plan."))
    }

    @Test func scriptSwitchesBranchThenStartsClaudeInPlanModeWithHooks() {
        let s = ClaudePlan.script(folder: "/Users/me/My Repo", branch: "me/ql-1-it's", promptFile: "/tmp/p.md", name: "QL-1 plan",
                                  key: "QL-1", statusRoot: "/tmp/status", settingsFile: "/tmp/hooks.json")
        #expect(s.hasPrefix("#!/bin/zsh -l"))
        #expect(s.contains("export BATON_TICKET='QL-1'"))
        #expect(s.contains("cd '/Users/me/My Repo'"))
        #expect(s.contains(#"git switch 'me/ql-1-it'\''s'"#))
        #expect(s.contains(#"claude --permission-mode plan --name 'QL-1 plan' --settings '/tmp/hooks.json' "$(cat '/tmp/p.md')""#))
        #expect(s.contains("BatonEnded"))
    }
}
