import XCTest
@testable import PKSNotes

final class ImportedNoteAsyncTests: XCTestCase {
    @MainActor
    func testAsyncImportedNoteWritesAttachmentsReplacesMarkersAndLoadsDocument() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Async-Imported-Note-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let image = MindNodePackage.ImportedImage(
            marker: "{{IMAGE-MARKER}}",
            stem: "diagram",
            png: Data([0x89, 0x50, 0x4E, 0x47])
        )
        let pdf = MindNodePackage.ImportedPDF(
            marker: "{{PDF-MARKER}}",
            stem: "reference",
            data: Data("%PDF-1.7\n".utf8)
        )
        let markdown = """
        # Imported Map

        - Topic
          {{IMAGE-MARKER}}
          {{PDF-MARKER}}
        """

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(root))

        let note = await model.newImportedNoteAsync(
            named: "Imported Map",
            in: root,
            initialContent: markdown,
            importedImages: [image],
            importedPDFs: [pdf]
        )

        let created = try XCTUnwrap(note)
        await waitForNote(model, created)

        let saved = try String(contentsOf: created, encoding: .utf8)
        XCTAssertFalse(saved.contains(image.marker))
        XCTAssertFalse(saved.contains(pdf.marker))
        XCTAssertTrue(saved.contains("attachments/diagram.png"))
        XCTAssertTrue(saved.contains("attachments/reference.pdf"))
        XCTAssertEqual(
            try Data(contentsOf: root.appendingPathComponent("attachments/diagram.png")),
            image.png
        )
        XCTAssertEqual(
            try Data(contentsOf: root.appendingPathComponent("attachments/reference.pdf")),
            pdf.data
        )
        XCTAssertEqual(model.selected?.standardizedFileURL, created.standardizedFileURL)
        XCTAssertEqual(model.draft, saved)
    }

    @MainActor
    func testAsyncImportedNoteNeverOverwritesExistingDestination() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Async-Imported-Conflict-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let existing = root.appendingPathComponent("Existing.md")
        try "existing content".write(to: existing, atomically: true, encoding: .utf8)

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(root))

        let result = await model.newImportedNoteAsync(
            named: "Existing",
            in: root,
            initialContent: "# replacement"
        )

        XCTAssertNil(result)
        XCTAssertEqual(try String(contentsOf: existing, encoding: .utf8), "existing content")
        XCTAssertNotNil(model.message)
    }

    @MainActor
    private func waitForNote(_ model: NotesModel, _ url: URL) async {
        for _ in 0..<200 {
            if model.selected?.standardizedFileURL == url.standardizedFileURL,
               !model.loadingNote {
                return
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Timed out waiting for imported note to load: \(url.path)")
    }
}
