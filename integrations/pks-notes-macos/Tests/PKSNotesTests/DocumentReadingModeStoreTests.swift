import Foundation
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

        XCTAssertEqual(DocumentReadingModeStore.mode(for: noteA, defaults: defaults), .read)
        XCTAssertEqual(DocumentReadingModeStore.mode(for: noteB, defaults: defaults), .read)

        DocumentReadingModeStore.set(.edit, for: noteA, defaults: defaults)
        DocumentReadingModeStore.set(.split, for: noteB, defaults: defaults)

        XCTAssertEqual(DocumentReadingModeStore.mode(for: noteA, defaults: defaults), .edit)
        XCTAssertEqual(DocumentReadingModeStore.mode(for: noteB, defaults: defaults), .split)

        // UserDefaults is the process-relaunch boundary: a fresh read must restore
        // each document independently rather than inheriting the last active mode.
        XCTAssertEqual(DocumentReadingModeStore.mode(for: noteA, defaults: defaults), .edit)
        XCTAssertEqual(DocumentReadingModeStore.mode(for: noteB, defaults: defaults), .split)
    }

    func testReadIsDefaultAndClearsPersistedOverride() throws {
        let defaults = try makeDefaults()
        let note = "/tmp/Leafspan-Mode/Default.md"

        DocumentReadingModeStore.set(.edit, for: note, defaults: defaults)
        XCTAssertEqual(DocumentReadingModeStore.mode(for: note, defaults: defaults), .edit)

        DocumentReadingModeStore.set(.read, for: note, defaults: defaults)

        XCTAssertEqual(DocumentReadingModeStore.mode(for: note, defaults: defaults), .read)
        XCTAssertNil(defaults.dictionary(forKey: DocumentReadingModeStore.defaultsKey))
    }

    func testDraftAndFilesystemIdentitiesDoNotCollide() throws {
        let defaults = try makeDefaults()
        let draft = "draft:12345678-1234-1234-1234-123456789ABC"
        let note = "/tmp/Leafspan-Mode/12345678-1234-1234-1234-123456789ABC.md"

        DocumentReadingModeStore.set(.edit, for: draft, defaults: defaults)
        DocumentReadingModeStore.set(.split, for: note, defaults: defaults)

        XCTAssertEqual(DocumentReadingModeStore.mode(for: draft, defaults: defaults), .edit)
        XCTAssertEqual(DocumentReadingModeStore.mode(for: note, defaults: defaults), .split)
        XCTAssertEqual(DocumentReadingModeStore.mode(for: "", defaults: defaults), .read)
    }
}
