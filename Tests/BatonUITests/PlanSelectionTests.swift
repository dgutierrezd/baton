@testable import BatonUI
import Testing

struct PlanSelectionTests {
    let rows = ["a", "b", "c", "d"]

    @Test func staysWhenTheRowIsStillThere() {
        #expect(PlanSelection.reconcile("b", old: rows, new: ["a", "b", "d"]) == "b")
        #expect(PlanSelection.reconcile(nil, old: rows, new: ["a"]) == nil)
    }

    @Test func movesToTheRowThatTakesItsPlace() {
        #expect(PlanSelection.reconcile("b", old: rows, new: ["a", "c", "d"]) == "c")
        #expect(PlanSelection.reconcile("b", old: rows, new: ["a", "d"]) == "d")
    }

    @Test func fallsBackToThePreviousRowAtTheEnd() {
        #expect(PlanSelection.reconcile("d", old: rows, new: ["a", "b", "c"]) == "c")
    }

    @Test func clearsWhenNothingIsLeft() {
        #expect(PlanSelection.reconcile("b", old: rows, new: []) == nil)
    }
}
