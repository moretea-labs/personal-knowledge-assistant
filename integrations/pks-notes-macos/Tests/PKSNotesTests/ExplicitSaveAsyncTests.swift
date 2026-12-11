import XCTest
@testable import PKSNotes

final class ExplicitSaveAsyncTests: XCTestCase {
    @MainActor
    func testExplicitAsyncSavePersistsDraftAndClearsDirtyState() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Async-Save-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let note = root.appendingPathComponent("Note.md")
        try "baseline".write(to: note, atomically: true, encoding: .utf8)

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(root))
        model.openNote(note)
        await waitForNote(model, note)

        model.draft = "saved off main"
        let saved = await model.saveAsync()

        XCTAssertTrue(saved)
        XCTAssertFalse(model.isDirty)
        XCTAssertFalse(model.autoSavePending)
        XCTAssertEqual(try String(contentsOf: note, encoding: .utf8), "saved off main")
    }

    @MainActor
    func testExplicitAsyncSavePreservesDraftOnExternalConflict() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Async-Conflict-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let note = root.appendingPathComponent("Conflict.md")
        try "baseline".write(to: note, atomically: true, encoding: .utf8)

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(root))
        model.openNote(note)
        await waitForNote(model, note)

        model.draft = "local draft"
        try "external edit".write(to: note, atomically: true, encoding: .utf8)

        let saved = await model.saveAsync()

        XCTAssertFalse(saved)
        XCTAssertTrue(model.isDirty)
        XCTAssertFalse(model.autoSavePending)
        XCTAssertNotNil(model.message)
        XCTAssertEqual(try String(contentsOf: note, encoding: .utf8), "external edit")
        XCTAssertEqual(model.draft, "local draft")
    }

    @MainActor
    func testExplicitAsyncSaveAndSyncSavePreserveCRLFAndCRLineEndings() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-CRLF-Save-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let crlfNote = root.appendingPathComponent("Windows.md")
        try "line 1\r\nline 2\r\n".write(to: crlfNote, atomically: true, encoding: .utf8)

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(root))
        model.openNote(crlfNote)
        await waitForNote(model, crlfNote)

        XCTAssertEqual(model.draft, "line 1\nline 2\n")
        XCTAssertFalse(model.isDirty)
        XCTAssertEqual(model.savedLineEnding, .crlf)

        model.draft = "line 1\nline 2\nline 3\n"
        let saved = await model.saveAsync()
        XCTAssertTrue(saved)
        XCTAssertFalse(model.isDirty)
        XCTAssertEqual(try String(contentsOf: crlfNote, encoding: .utf8), "line 1\r\nline 2\r\nline 3\r\n")

        let crNote = root.appendingPathComponent("ClassicMac.md")
        try "alpha\rbeta\r".write(to: crNote, atomically: true, encoding: .utf8)
        model.openNote(crNote)
        await waitForNote(model, crNote)
        XCTAssertEqual(model.savedLineEnding, .cr)

        model.openNote(crlfNote)
        await waitForNote(model, crlfNote)
        XCTAssertEqual(model.savedLineEnding, .crlf)
        model.draft = "line 1\nline 2\nline 3\nline 4\n"
        model.save()
        XCTAssertFalse(model.isDirty)
        XCTAssertEqual(try String(contentsOf: crlfNote, encoding: .utf8), "line 1\r\nline 2\r\nline 3\r\nline 4\r\n")

        model.openNote(crNote)
        await waitForNote(model, crNote)
        model.draft = "alpha\rbeta\rgamma\r".replacingOccurrences(of: "\r", with: "\n")
        let savedCR = await model.saveAsync()
        XCTAssertTrue(savedCR)
        XCTAssertEqual(try String(contentsOf: crNote, encoding: .utf8), "alpha\rbeta\rgamma\r")
    }

    @MainActor
    private func waitForNote(_ model: NotesModel, _ url: URL) async {
        for _ in 0..<150 {
            if model.selected == url && !model.loadingNote { return }
            try? await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("Timed out waiting for Markdown to open: \(url.path)")
    }
}
