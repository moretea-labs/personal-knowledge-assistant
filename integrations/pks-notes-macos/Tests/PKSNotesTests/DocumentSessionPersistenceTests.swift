import XCTest
@testable import PKSNotes

final class DocumentSessionPersistenceTests: XCTestCase {
    @MainActor
    func testFlushPersistsLatestDraftAndMarksSessionSaved() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Session-Save-(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let note = base.appendingPathComponent("Secondary.md")
        try "# Old".write(to: note, atomically: true, encoding: .utf8)
        let session = DocumentSession(fileURL: note, draft: "# Old")
        session.updateDraft("# Latest")

        XCTAssertTrue(session.isDirty)
        let result = await DocumentSessionPersistence.flush(session)
        XCTAssertEqual(result, .saved)
        XCTAssertFalse(session.isDirty)
        XCTAssertEqual(try String(contentsOf: note, encoding: .utf8), "# Latest")
    }

    @MainActor
    func testFlushDoesNotRecreateRemovedSecondaryNote() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Session-Removed-(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let note = base.appendingPathComponent("Removed.md")
        try "# Old".write(to: note, atomically: true, encoding: .utf8)
        let session = DocumentSession(fileURL: note, draft: "# Old")
        session.updateDraft("# Unsaved")
        try FileManager.default.removeItem(at: note)

        let result = await DocumentSessionPersistence.flush(session)
        XCTAssertEqual(result, .unavailable)
        XCTAssertTrue(session.isDirty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: note.path))
    }
}
