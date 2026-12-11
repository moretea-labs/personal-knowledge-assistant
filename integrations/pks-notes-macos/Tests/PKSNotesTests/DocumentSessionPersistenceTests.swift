import XCTest
@testable import PKSNotes

final class DocumentSessionPersistenceTests: XCTestCase {
    @MainActor
    func testFlushPersistsLatestDraftAndMarksSessionSaved() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Session-Save-\(UUID().uuidString)", isDirectory: true)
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
            .appendingPathComponent("Leafspan-Session-Removed-\(UUID().uuidString)", isDirectory: true)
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

    @MainActor
    func testFlushPreservesCRLFLineEndings() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Session-CRLF-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let note = base.appendingPathComponent("SecondaryCRLF.md")
        try "# Old\r\nBody\r\n".write(to: note, atomically: true, encoding: .utf8)
        let session = DocumentSession(
            fileURL: note,
            draft: "# Old\nBody\n",
            lineEnding: .crlf
        )
        session.updateDraft("# Latest\nBody\nLine 2\n")

        XCTAssertTrue(session.isDirty)
        let result = await DocumentSessionPersistence.flush(session)
        XCTAssertEqual(result, .saved)
        XCTAssertFalse(session.isDirty)
        XCTAssertEqual(try String(contentsOf: note, encoding: .utf8), "# Latest\r\nBody\r\nLine 2\r\n")
    }

    @MainActor
    func testFlushLoopsToPersistNewerEditArrivingDuringWrite() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Session-Race-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let note = base.appendingPathComponent("Race.md")
        try "# Initial".write(to: note, atomically: true, encoding: .utf8)
        let session = DocumentSession(fileURL: note, draft: "# Initial")
        session.updateDraft("# First Edit")

        let flushTask = Task { @MainActor in
            await DocumentSessionPersistence.flush(session)
        }
        // Mutate the session immediately before the detached write settles.
        session.updateDraft("# Second Edit")
        let result = await flushTask.value

        XCTAssertEqual(result, .saved)
        XCTAssertFalse(session.isDirty)
        XCTAssertEqual(try String(contentsOf: note, encoding: .utf8), "# Second Edit")
    }

    @MainActor
    func testFlushFollowsReboundPathWithoutMarkingOldPathSaved() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Session-Rebind-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let oldURL = base.appendingPathComponent("Old.md")
        let newURL = base.appendingPathComponent("New.md")
        try "# Baseline".write(to: oldURL, atomically: true, encoding: .utf8)
        try "# Baseline".write(to: newURL, atomically: true, encoding: .utf8)

        let session = DocumentSession(fileURL: oldURL, draft: "# Baseline")
        session.updateDraft("# Updated")

        let flushTask = Task { @MainActor in
            await DocumentSessionPersistence.flush(session)
        }
        session.replacePath(oldURL, with: newURL)
        let result = await flushTask.value

        XCTAssertEqual(result, .saved)
        XCTAssertFalse(session.isDirty)
        XCTAssertEqual(session.fileURL?.standardizedFileURL, newURL.standardizedFileURL)
        XCTAssertEqual(try String(contentsOf: newURL, encoding: .utf8), "# Updated")
    }
}
