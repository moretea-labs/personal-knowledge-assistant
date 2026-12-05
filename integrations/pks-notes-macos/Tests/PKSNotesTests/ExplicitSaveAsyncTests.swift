import XCTest
@testable import PKSNotes

final class ExplicitSaveAsyncTests: XCTestCase {
    @MainActor
    func testExplicitAsyncSavePersistsDraftAndClearsDirtyState() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Async-Save-(UUID().uuidString)", isDirectory: true)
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
            .appendingPathComponent("Leafspan-Async-Conflict-(UUID().uuidString)", isDirectory: true)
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
    private func waitForNote(_ model: NotesModel, _ url: URL) async {
        for _ in 0..<150 {
            if model.selected == url && !model.loadingNote { return }
            try? await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("Timed out waiting for Markdown to open: \(url.path)")
    }
}
