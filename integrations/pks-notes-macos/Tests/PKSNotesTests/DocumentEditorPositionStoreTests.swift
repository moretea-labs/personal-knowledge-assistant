import Foundation
import XCTest
@testable import PKSNotes

final class DocumentEditorPositionStoreTests: XCTestCase {
    private func makeDefaults() throws -> UserDefaults {
        let suite = "Leafspan.DocumentEditorPositionStoreTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    func testPositionsAreIsolatedPerDocumentAndDraft() throws {
        let defaults = try makeDefaults()
        let noteA = "/tmp/Leafspan-Position/A.md"
        let noteB = "/tmp/Leafspan-Position/B.md"
        let draft = "draft:12345678-1234-1234-1234-123456789ABC"

        DocumentEditorPositionStore.set(
            .init(selectionLocation: 12, selectionLength: 3, scrollY: 240),
            for: noteA, defaults: defaults
        )
        DocumentEditorPositionStore.set(
            .init(selectionLocation: 4, selectionLength: 0, scrollY: 80),
            for: noteB, defaults: defaults
        )
        DocumentEditorPositionStore.set(
            .init(selectionLocation: 7, selectionLength: 1, scrollY: 30),
            for: draft, defaults: defaults
        )

        XCTAssertEqual(
            DocumentEditorPositionStore.position(for: noteA, defaults: defaults),
            .init(selectionLocation: 12, selectionLength: 3, scrollY: 240)
        )
        XCTAssertEqual(
            DocumentEditorPositionStore.position(for: noteB, defaults: defaults),
            .init(selectionLocation: 4, selectionLength: 0, scrollY: 80)
        )
        XCTAssertEqual(
            DocumentEditorPositionStore.position(for: draft, defaults: defaults),
            .init(selectionLocation: 7, selectionLength: 1, scrollY: 30)
        )
    }

    func testFolderPathReplacementRebasesDescendantEditorPositions() throws {
        let defaults = try makeDefaults()
        let oldFolder = URL(fileURLWithPath: "/tmp/Leafspan-Position/Old", isDirectory: true)
        let newFolder = URL(fileURLWithPath: "/tmp/Leafspan-Position/New", isDirectory: true)
        let oldNote = oldFolder.appendingPathComponent("Nested/Note.md")
        let newNote = newFolder.appendingPathComponent("Nested/Note.md")
        let position = DocumentEditorPosition(selectionLocation: 18, selectionLength: 2, scrollY: 360)

        DocumentEditorPositionStore.set(position, for: oldNote.path, defaults: defaults)
        DocumentEditorPositionStore.replacePath(oldFolder, with: newFolder, defaults: defaults)

        XCTAssertNil(DocumentEditorPositionStore.position(for: oldNote.path, defaults: defaults))
        XCTAssertEqual(DocumentEditorPositionStore.position(for: newNote.path, defaults: defaults), position)

        DocumentEditorPositionStore.removePath(newFolder, defaults: defaults)
        XCTAssertNil(DocumentEditorPositionStore.position(for: newNote.path, defaults: defaults))
    }

    func testSelectionClampsToCurrentUTF16LengthAfterExternalEdit() {
        let beyondEnd = DocumentEditorPosition(
            selectionLocation: 50, selectionLength: 4, scrollY: 0
        )
        XCTAssertEqual(
            beyondEnd.clampedSelection(utf16Length: 10),
            NSRange(location: 10, length: 0)
        )

        let overlappingEnd = DocumentEditorPosition(
            selectionLocation: 7, selectionLength: 20, scrollY: 0
        )
        XCTAssertEqual(
            overlappingEnd.clampedSelection(utf16Length: 10),
            NSRange(location: 7, length: 3)
        )
    }

    func testVisiblePositionSampleGateRequiresDistanceAndTime() {
        var gate = MarkdownVisiblePositionSampleGate()

        XCTAssertTrue(gate.shouldSample(scrollY: 0, now: 10))
        XCTAssertFalse(gate.shouldSample(scrollY: 47, now: 10.50))
        XCTAssertFalse(gate.shouldSample(scrollY: 60, now: 10.04))
        XCTAssertTrue(gate.shouldSample(scrollY: 60, now: 10.08))

        // Time alone is not enough when the viewport barely moved.
        XCTAssertFalse(gate.shouldSample(scrollY: 100, now: 11.0))
        XCTAssertTrue(gate.shouldSample(scrollY: 108, now: 11.0))

        // A forced restoration/reattach sample bypasses both thresholds.
        XCTAssertTrue(gate.shouldSample(scrollY: 109, now: 11.01, force: true))

        gate.reset()
        XCTAssertTrue(gate.shouldSample(scrollY: 12, now: 20))
    }

    func testNegativeAndMalformedValuesFailSafe() throws {
        let defaults = try makeDefaults()
        let note = "/tmp/Leafspan-Position/Safe.md"

        DocumentEditorPositionStore.set(
            .init(selectionLocation: -4, selectionLength: -2, scrollY: -90),
            for: note, defaults: defaults
        )
        XCTAssertEqual(
            DocumentEditorPositionStore.position(for: note, defaults: defaults),
            .init(selectionLocation: 0, selectionLength: 0, scrollY: 0)
        )

        defaults.set([note: ["selectionLocation": "bad"]], forKey: DocumentEditorPositionStore.defaultsKey)
        XCTAssertNil(DocumentEditorPositionStore.position(for: note, defaults: defaults))
        XCTAssertNil(DocumentEditorPositionStore.position(for: "", defaults: defaults))
    }
}
