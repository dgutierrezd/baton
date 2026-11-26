import BatonAI
import Foundation
import Testing
@testable import BatonCore

struct ClipboardAITests {
    @Test func suggestsTranslateFirstForAnotherLanguage() {
        let s = ClipSource(text: "Hola, ¿puedes revisar el plan de lanzamiento antes de las 3?", language: "Spanish")
        let out = ClipboardAI.suggestions(for: s, userLanguage: "English")
        #expect(out.first == .translate(to: "English"))
        #expect(out.contains(.reply))
    }

    @Test func suggestsByShape() {
        #expect(ClipboardAI.suggestions(for: ClipSource(text: "TypeError: x is undefined\n  at foo (app.js:12)\n  at bar()"),
                                        userLanguage: "English").first == .explain)
        #expect(ClipboardAI.suggestions(for: ClipSource(text: "name,role\nAna,PM\nLee,Dev\nSam,QA"), userLanguage: "English")
                    .contains(.table))
        #expect(ClipboardAI.suggestions(for: ClipSource(text: "- Ana will send the deck\n- Lee to fix login\n- Sam: QA by Friday"),
                                        userLanguage: "English").contains(.todos))
    }

    @Test func promptKeepsFactsAndClipsLongInput() {
        let p = ClipboardAI.prompt(.rewrite(.shorter), source: ClipSource(text: String(repeating: "word ", count: 3_000), app: "Mail"))
        #expect(p.instructions.contains("Never invent"))
        #expect(p.prompt.contains("copied from Mail"))
        #expect(p.prompt.count < ClipboardAI.maxInputChars + 100)
    }

    @Test func cleansModelChatter() {
        #expect(ClipboardAI.clean("Here's the rewritten text:\nShip it Friday.") == "Ship it Friday.")
        #expect(ClipboardAI.clean("\"Ship it.\"") == "Ship it.")
        #expect(ClipboardAI.clean("```markdown\n| a | b |\n```") == "| a | b |")
    }

    @Test func parsesTodos() {
        #expect(ClipboardAI.todos(from: "- Send the deck (Ana, Friday)\n• Fix login\n3. Book room") ==
                ["Send the deck (Ana, Friday)", "Fix login", "Book room"])
        #expect(ClipboardAI.todos(from: "No action items.").isEmpty)
    }

    @Test func tableToTabSeparated() throws {
        let rows = try #require(ClipboardAI.tableRows("| Name | Role |\n|---|:---:|\n| Ana | PM |\n| Lee | Dev |"))
        #expect(rows == [["Name", "Role"], ["Ana", "PM"], ["Lee", "Dev"]])
        #expect(ClipboardAI.tsv(rows) == "Name\tRole\nAna\tPM\nLee\tDev")
        #expect(ClipboardAI.tableRows("just text") == nil)
    }

    @Test func flagsDroppedFacts() {
        let src = "Budget is $1,240 (15% over). Details: https://acme.com/q3 or ana@acme.com by 12/05."
        #expect(ClipboardAI.missingFacts(source: src, output: "Budget $1240, 15% over, https://acme.com/q3, ana@acme.com, 12/05").isEmpty)
        let missing = ClipboardAI.missingFacts(source: src, output: "Budget is a bit over, see the link.")
        #expect(missing.contains("$1,240") && missing.contains("https://acme.com/q3") && missing.contains("ana@acme.com"))
    }

    @Test func skipsSecrets() {
        #expect(ClipboardAI.looksSecret("ghp_a1B2c3D4e5F6g7H8i9J0kLmNoPqRsT"))
        #expect(ClipboardAI.looksSecret("Xk9#mP2$vL8!qR4%"))
        #expect(!ClipboardAI.looksSecret("Can you review the plan?"))
        #expect(!ClipboardAI.looksSecret("https://github.com/acme/web/pull/1412"))
        #expect(ClipboardAI.isPrivateApp("com.1password.1password"))
    }

    @Test func detectsLanguage() {
        #expect(ClipboardAI.language(of: "Hola, ¿puedes revisar el plan de lanzamiento antes de las tres?") == "Spanish")
        #expect(ClipboardAI.language(of: "ok") == nil)
    }

    /// Opt-in, on-device: `BATON_LIVE_AI=1 swift test --filter ClipboardAITests`
    @Test(.enabled(if: ProcessInfo.processInfo.environment["BATON_LIVE_AI"] != nil), .timeLimit(.minutes(3)))
    func liveSmoke() async throws {
        let model = OnDeviceAI.make()
        try #require(model.availability.isAvailable)
        let notes = "Sync notes: Ana will send the pricing deck by Friday. Lee needs to fix the login bug. We'll revisit Q3 budget ($1,240 over) next week."
        for action in [ClipAction.todos, .summarize, .rewrite(.formal), .translate(to: "Spanish"), .table] {
            let start = Date()
            let out = ClipboardAI.clean(try await model.complete(ClipboardAI.prompt(action, source: ClipSource(text: notes))))
            print("[\(action.label)] \(String(format: "%.1f", Date().timeIntervalSince(start)))s\n\(out)\n")
            #expect(!out.isEmpty)
        }
    }
}

struct ClipHistoryTests {
    @Test func newestFirstDedupedAndCapped() {
        var h = ClipHistory(limit: 3)
        h.add("a", app: "Notes"); h.add("b", app: nil); h.add("  ", app: nil); h.add("a", app: "Mail"); h.add("c", app: nil); h.add("d", app: nil)
        #expect(h.entries.map(\.text) == ["d", "c", "a"])
        #expect(h.entries[2].app == "Mail")
    }

    @Test func searchesAllWordsAnyCase() {
        var h = ClipHistory()
        h.add("Pricing deck for Ana", app: "Notes"); h.add("https://acme.com/q3", app: "Safari"); h.add("café menu", app: nil)
        #expect(h.matching("ana DECK").map(\.text) == ["Pricing deck for Ana"])
        #expect(h.matching("safari").count == 1)
        #expect(h.matching("cafe").count == 1)
        #expect(h.matching("").count == 3)
    }

    @Test func kinds() {
        #expect(ClipEntry(text: "https://acme.com", app: nil, date: .now).kind == .link)
        #expect(ClipEntry(text: "ana@acme.com", app: nil, date: .now).kind == .email)
        #expect(ClipEntry(text: "$1,240", app: nil, date: .now).kind == .number)
        #expect(ClipEntry(text: "Hello there", app: nil, date: .now).kind == .text)
    }
}
