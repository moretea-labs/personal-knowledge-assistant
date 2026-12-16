import Foundation
import LeafspanShared
import XCTest
@testable import PKSNotes

final class DocumentReadingModeStoreTests: XCTestCase {
    private func makeDefaults() throws -> UserDefaults {
        let suite = "Leafspan.DocumentReadingModeStoreTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    func testModesAreIsolatedPerDocumentAndSurviveNewStoreReads() throws {
        let defaults = try makeDefaults()
        let noteA = "/tmp/Leafspan-Mode/A.md"
        let noteB = "/tmp/Leafspan-Mode/B.md"

        XCTAssertEqual(DocumentReadingModeStore.mode(for: noteA, defaults: defaults), .edit)
        XCTAssertEqual(DocumentReadingModeStore.mode(for: noteB, defaults: defaults), .edit)

        DocumentReadingModeStore.set(.read, for: noteA, defaults: defaults)
        DocumentReadingModeStore.set(.split, for: noteB, defaults: defaults)

        XCTAssertEqual(DocumentReadingModeStore.mode(for: noteA, defaults: defaults), .read)
        XCTAssertEqual(DocumentReadingModeStore.mode(for: noteB, defaults: defaults), .split)

        // UserDefaults is the process-relaunch boundary: a fresh read must restore
        // each document independently rather than inheriting the last active mode.
        XCTAssertEqual(DocumentReadingModeStore.mode(for: noteA, defaults: defaults), .read)
        XCTAssertEqual(DocumentReadingModeStore.mode(for: noteB, defaults: defaults), .split)
    }

    func testEditIsDefaultAndClearsPersistedOverride() throws {
        let defaults = try makeDefaults()
        let note = "/tmp/Leafspan-Mode/Default.md"

        DocumentReadingModeStore.set(.read, for: note, defaults: defaults)
        XCTAssertEqual(DocumentReadingModeStore.mode(for: note, defaults: defaults), .read)

        DocumentReadingModeStore.set(.edit, for: note, defaults: defaults)

        XCTAssertEqual(DocumentReadingModeStore.mode(for: note, defaults: defaults), .edit)
        XCTAssertNil(defaults.dictionary(forKey: DocumentReadingModeStore.defaultsKey))
    }

    func testFolderPathReplacementRebasesDescendantModes() throws {
        let defaults = try makeDefaults()
        let oldFolder = URL(fileURLWithPath: "/tmp/Leafspan-Mode/Old", isDirectory: true)
        let newFolder = URL(fileURLWithPath: "/tmp/Leafspan-Mode/New", isDirectory: true)
        let oldA = oldFolder.appendingPathComponent("A.md")
        let oldB = oldFolder.appendingPathComponent("Nested/B.md")
        let newA = newFolder.appendingPathComponent("A.md")
        let newB = newFolder.appendingPathComponent("Nested/B.md")

        DocumentReadingModeStore.set(.read, for: oldA.path, defaults: defaults)
        DocumentReadingModeStore.set(.split, for: oldB.path, defaults: defaults)

        DocumentReadingModeStore.replacePath(oldFolder, with: newFolder, defaults: defaults)

        XCTAssertEqual(DocumentReadingModeStore.mode(for: oldA.path, defaults: defaults), .edit)
        XCTAssertEqual(DocumentReadingModeStore.mode(for: oldB.path, defaults: defaults), .edit)
        XCTAssertEqual(DocumentReadingModeStore.mode(for: newA.path, defaults: defaults), .read)
        XCTAssertEqual(DocumentReadingModeStore.mode(for: newB.path, defaults: defaults), .split)

        DocumentReadingModeStore.removePath(newFolder, defaults: defaults)
        XCTAssertEqual(DocumentReadingModeStore.mode(for: newA.path, defaults: defaults), .edit)
        XCTAssertEqual(DocumentReadingModeStore.mode(for: newB.path, defaults: defaults), .edit)
    }

    func testDraftAndFilesystemIdentitiesDoNotCollide() throws {
        let defaults = try makeDefaults()
        let draft = "draft:12345678-1234-1234-1234-123456789ABC"
        let note = "/tmp/Leafspan-Mode/12345678-1234-1234-1234-123456789ABC.md"

        DocumentReadingModeStore.set(.read, for: draft, defaults: defaults)
        DocumentReadingModeStore.set(.split, for: note, defaults: defaults)

        XCTAssertEqual(DocumentReadingModeStore.mode(for: draft, defaults: defaults), .read)
        XCTAssertEqual(DocumentReadingModeStore.mode(for: note, defaults: defaults), .split)
        XCTAssertEqual(DocumentReadingModeStore.mode(for: "", defaults: defaults), .edit)
    }

    func testEffectiveModeForcesEditInLivePreviewAndRestoresStoredModeInClassic() throws {
        let defaults = try makeDefaults()
        let note = "/tmp/Leafspan-Mode/LivePreview.md"

        DocumentReadingModeStore.set(.read, for: note, defaults: defaults)
        defaults.set(LeafspanMarkdownEditorEngineMode.livePreview.rawValue, forKey: LeafspanMarkdownEditorEngineMode.userDefaultsKey)
        XCTAssertEqual(DocumentReadingModeStore.effectiveMode(for: note, defaults: defaults), .edit)

        defaults.set(LeafspanMarkdownEditorEngineMode.classicSource.rawValue, forKey: LeafspanMarkdownEditorEngineMode.userDefaultsKey)
        XCTAssertEqual(DocumentReadingModeStore.effectiveMode(for: note, defaults: defaults), .read)
    }
}
