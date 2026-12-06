import Combine
import XCTest
@testable import PKSNotes

final class DocumentContentObservationIsolationTests: XCTestCase {
    @MainActor
    func testDraftMutationPublishesDocumentStateWithoutPublishingRootModel() {
        let model = NotesModel()
        var rootChanges = 0
        var documentChanges = 0
        let rootCancellable = model.objectWillChange.sink { rootChanges += 1 }
        let documentCancellable = model.documentContentState.objectWillChange.sink {
            documentChanges += 1
        }
        defer {
            rootCancellable.cancel()
            documentCancellable.cancel()
        }

        model.draft = "# First"

        XCTAssertEqual(rootChanges, 0)
        XCTAssertEqual(documentChanges, 1)
        XCTAssertEqual(model.draft, "# First")
        XCTAssertEqual(model.documentContentState.draft, "# First")
        XCTAssertEqual(model.documentContentState.revision, model.draftRevision)
        XCTAssertFalse(model.documentContentState.isDirty)

        rootChanges = 0
        documentChanges = 0
        model.draft = "# Second"

        XCTAssertEqual(rootChanges, 0)
        XCTAssertEqual(documentChanges, 1)
        XCTAssertEqual(model.documentContentState.revision, model.draftRevision)
    }

    @MainActor
    func testOpenedNoteKeepsSubsequentKeystrokesOffRootPublisherAndAutosavesDirtyState() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Document-Observation-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let note = root.appendingPathComponent("Note.md")
        try "baseline".write(to: note, atomically: true, encoding: .utf8)

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(root))
        model.openNote(note)
        await waitForNote(model, note)

        var rootChanges = 0
        var documentChanges = 0
        let rootCancellable = model.objectWillChange.sink { rootChanges += 1 }
        let documentCancellable = model.documentContentState.objectWillChange.sink {
            documentChanges += 1
        }
        defer {
            rootCancellable.cancel()
            documentCancellable.cancel()
        }

        model.draft = "first edit"
        XCTAssertEqual(rootChanges, 0)
        XCTAssertTrue(model.isDirty)
        XCTAssertTrue(model.documentContentState.isDirty)
        XCTAssertTrue(model.autoSavePending)
        XCTAssertTrue(model.documentContentState.autoSavePending)
        XCTAssertGreaterThanOrEqual(documentChanges, 1)

        // Save-cycle presentation is document-local too, so subsequent typing
        // remains off the root publisher.
        rootChanges = 0
        documentChanges = 0
        model.draft = "second edit"
        XCTAssertEqual(rootChanges, 0)
        XCTAssertEqual(documentChanges, 1)
        XCTAssertTrue(model.documentContentState.isDirty)

        for _ in 0..<160 {
            if !model.autoSavePending && !model.isDirty { break }
            try? await Task.sleep(for: .milliseconds(25))
        }

        XCTAssertFalse(model.autoSavePending)
        XCTAssertFalse(model.documentContentState.autoSavePending)
        XCTAssertFalse(model.isDirty)
        XCTAssertFalse(model.documentContentState.isDirty)
        XCTAssertEqual(try String(contentsOf: note, encoding: .utf8), "second edit")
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
