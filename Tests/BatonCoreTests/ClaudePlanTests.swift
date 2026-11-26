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

    @Test func scriptSwitchesBranchThenStartsClaudeInPlanMode() {
        let s = ClaudePlan.script(folder: "/Users/me/My Repo", branch: "me/ql-1-it's", promptFile: "/tmp/p.md", name: "QL-1 plan")
        #expect(s.hasPrefix("#!/bin/zsh -l"))
        #expect(s.contains("cd '/Users/me/My Repo'"))
        #expect(s.contains(#"git switch 'me/ql-1-it'\''s'"#))
        #expect(s.contains(#"exec claude --permission-mode plan --name 'QL-1 plan' "$(cat '/tmp/p.md')""#))
    }
}
