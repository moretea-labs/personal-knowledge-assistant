import LeafspanShared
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

    func testSidebarShortNotesFilterSupportsPinnedVoiceCaseInsensitiveTagsAndMergeReset() {
        let now = Date()
        let entry1 = LeafspanShortNoteStore.Entry(
            url: URL(fileURLWithPath: "/tmp/vault/Short Notes/1.md"),
            note: LeafspanShortNote(
                id: "Short Notes/1.md",
                relativePath: "Short Notes/1.md",
                title: "Pinned Voice",
                body: "Pinned Voice",
                previewText: "Pinned Voice",
                tags: ["Work", "idea"],
                isPinned: true,
                createdAt: now,
                modifiedAt: now,
                source: "voice-macos"
            )
        )
        let entry2 = LeafspanShortNoteStore.Entry(
            url: URL(fileURLWithPath: "/tmp/vault/Short Notes/2.md"),
            note: LeafspanShortNote(
                id: "Short Notes/2.md",
                relativePath: "Short Notes/2.md",
                title: "Regular",
                body: "Regular",
                previewText: "Regular",
                tags: ["work"],
                isPinned: false,
                createdAt: now,
                modifiedAt: now,
                source: "macos"
            )
        )
        let entries = [entry1, entry2]

        XCTAssertEqual(SidebarShortNotesFilter.filter(entries, by: .all).count, 2)
        XCTAssertEqual(SidebarShortNotesFilter.filter(entries, by: .pinned).count, 1)
        XCTAssertEqual(SidebarShortNotesFilter.filter(entries, by: .voice).count, 1)
        XCTAssertEqual(SidebarShortNotesFilter.filter(entries, by: .tag("WORK")).count, 2)

        XCTAssertFalse(SidebarShortNotesFilter.canEnterMerge(itemCount: 0))
        XCTAssertFalse(SidebarShortNotesFilter.canEnterMerge(itemCount: 1))
        XCTAssertTrue(SidebarShortNotesFilter.canEnterMerge(itemCount: 2))

        // Entering merge mode from a filter with < 2 matches resets to .all
        XCTAssertEqual(
            SidebarShortNotesFilter.filterForEnteringMerge(current: .pinned, entries: entries),
            .all
        )
        XCTAssertEqual(
            SidebarShortNotesFilter.filterForEnteringMerge(current: .tag("work"), entries: entries),
            .tag("work")
        )

        // Reconciling drops stale filters
        XCTAssertEqual(SidebarShortNotesFilter.reconciled(.voice, for: [entry2]), .all)
        XCTAssertEqual(SidebarShortNotesFilter.reconciled(.tag("WORK"), for: [entry2]), .tag("WORK"))
    }
}
