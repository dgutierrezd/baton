import AppKit
import BatonCore
import BatonUI
import SwiftUI

// `swift run BatonPreview <dir> clipboard` — the Clipboard AI panel from fake data.

@MainActor
func renderClipboardPreviews() {
    let notes = ClipSource(text: "Sync notes: Ana will send the pricing deck by Friday. Lee needs to fix the login bug. We'll revisit the Q3 budget ($1,240 over) next week.",
                           app: "Notes", language: "English")
    let spanish = ClipSource(text: "Hola! ¿Puedes revisar el plan de lanzamiento antes de las 3? Sobre todo el paso de rollback.",
                             app: "Mail", language: "Spanish")
    let now = Date()
    let history = [
        ClipEntry(text: notes.text, app: "Notes", date: now.addingTimeInterval(-40)),
        ClipEntry(text: "https://www.figma.com/design/abc123/Home-centers?node-id=12-345", app: "Slack", date: now.addingTimeInterval(-300)),
        ClipEntry(text: "TypeError: Cannot read properties of undefined (reading 'map')\n    at CenterList (CenterList.tsx:42)", app: "Chrome", date: now.addingTimeInterval(-1_500)),
        ClipEntry(text: spanish.text, app: "Mail", date: now.addingTimeInterval(-3_600)),
        ClipEntry(text: "ana@acme.com", app: "Mail", date: now.addingTimeInterval(-7_200)),
        ClipEntry(text: "$1,240", app: "Numbers", date: now.addingTimeInterval(-9_000)),
    ]
    func with(_ s: ClipboardState, selected: Int = 0) -> ClipboardState {
        var s = s
        s.history = history
        s.selectedID = history[selected].id
        return s
    }
    let scenarios: [(String, ClipboardState)] = [
        ("clip-idle", with(ClipboardState(source: notes, suggestions: ClipboardAI.suggestions(for: notes, userLanguage: "English"),
                                     canPaste: true, pasteTarget: "Notes"))),
        ("clip-todos", with(ClipboardState(source: notes, suggestions: [.todos], action: .todos, phase: .done,
                                      output: "- Send the pricing deck (Ana, Friday)\n- Fix the login bug (Lee)\n- Revisit the Q3 budget (next week)",
                                      canPaste: true, pasteTarget: "Notes"))),
        ("clip-translate", with(ClipboardState(source: spanish, suggestions: [.translate(to: "English"), .reply],
                                          action: .translate(to: "English"), phase: .done,
                                          output: "Hi! Can you review the launch plan before 3? Especially the rollback step.",
                                          canPaste: true, pasteTarget: "Mail"), selected: 3)),
        ("clip-table", with(ClipboardState(source: notes, action: .table, phase: .done,
                                      output: "| Owner | Task | Due |\n|---|---|---|\n| Ana | Send the pricing deck | Friday |\n| Lee | Fix the login bug | — |",
                                      pasteTarget: "Notes"))),
        ("clip-rewrite-warning", with(ClipboardState(source: notes, action: .rewrite(.shorter), phase: .done,
                                                output: "Ana sends the deck Friday; Lee fixes login; budget review next week.",
                                                missing: ["$1,240"], pasteTarget: "Notes"))),
        ("clip-blocked", ClipboardState(blocked: "That copy came from a password manager, so Baton doesn't read it.")),
    ]
    for (name, state) in scenarios {
        for dark in [false, true] {
            do { try renderNativeView(ClipboardAIView(state: state, actions: ClipboardActions()).padding(20), name: name, dark: dark,
                                      width: ClipboardAIView.width + 40, clear: true) }
            catch { print("failed \(name): \(error)") }
        }
    }
}
