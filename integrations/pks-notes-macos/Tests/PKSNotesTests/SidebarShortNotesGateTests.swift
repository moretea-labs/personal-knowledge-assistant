import XCTest
@testable import PKSNotes

final class SidebarShortNotesGateTests: XCTestCase {
    func testMutationGatePreventsDoubleSubmitForInlineSaveMergeMigrationAndPerItemActions() {
        var gate = SidebarShortNotesMutationGate()

        XCTAssertTrue(gate.beginInlineSave())
        XCTAssertFalse(gate.beginInlineSave(), "Concurrent inline short-note saves must be blocked.")
        gate.endInlineSave()
        XCTAssertTrue(gate.beginInlineSave())
        gate.endInlineSave()

        XCTAssertTrue(gate.beginMerge())
        XCTAssertFalse(gate.beginMerge(), "Concurrent merge-to-long-note taps must not duplicate merged files.")
        gate.endMerge()

        XCTAssertTrue(gate.beginLegacyMigration())
        XCTAssertFalse(gate.beginLegacyMigration())
        gate.endLegacyMigration()

        let noteA = URL(fileURLWithPath: "/tmp/vault/Short Notes/2026-12-26-a.md")
        let noteADot = URL(fileURLWithPath: "/tmp/vault/Short Notes/./2026-12-26-a.md")
        let noteB = URL(fileURLWithPath: "/tmp/vault/Short Notes/2026-12-26-b.md")
        XCTAssertTrue(gate.beginItemMutation(noteA))
        XCTAssertFalse(gate.beginItemMutation(noteADot), "Equivalent standardized URL must be blocked while in flight.")
        XCTAssertTrue(gate.beginItemMutation(noteB), "Different short-note URL remains allowed.")
        gate.endItemMutation(noteADot)
        XCTAssertTrue(gate.beginItemMutation(noteA))
        gate.endItemMutation(noteA)
        gate.endItemMutation(noteB)
    }
}
