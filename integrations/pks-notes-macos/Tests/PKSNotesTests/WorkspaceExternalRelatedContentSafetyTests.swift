import Foundation
import XCTest
@testable import PKSNotes

@MainActor
final class WorkspaceExternalRelatedContentSafetyTests: XCTestCase {
    func testExternalRelatedFilesRemainReadOnlyAndCannotBeManagedFromVault() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-External-Related-Safety-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Vault", isDirectory: true)
        let outside = base.appendingPathComponent("External", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let reference = root.appendingPathComponent("Reference.md")
        let externalNote = outside.appendingPathComponent("Shared.md")
        let externalPDF = outside.appendingPathComponent("Research.pdf")
        let referenceContents = "# Reference\n"
        let externalContents = "# External read-only note\nDo not modify.\n"
        let pdfContents = Data("%PDF-1.4\nexternal read-only sentinel\n".utf8)
        try referenceContents.write(to: reference, atomically: true, encoding: .utf8)
        try externalContents.write(to: externalNote, atomically: true, encoding: .utf8)
        try pdfContents.write(to: externalPDF)

        let defaults = UserDefaults.standard
        let keys = ["PKSNotesWorkspace", "PKSNotesWorkspaceBookmark", "PKSNotesLastOpenedMarkdown"]
        let previous = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, previous) {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
        }

        let model = NotesModel(
            anonymousDraftStore: AnonymousDraftStore(
                directory: base.appendingPathComponent("Drafts", isDirectory: true)
            )
        )
        XCTAssertTrue(model.openWorkspace(root))
        model.openNote(reference)
        for _ in 0..<100 where model.loadingNote {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(model.selected, reference)

        _ = model.openKnowledgeLink(externalNote.absoluteString)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(model.selected, reference,
                       "An external file URL must not become the active workspace note.")
        XCTAssertFalse(model.openInternalLink(externalNote),
                       "A file URL outside the active Vault must not resolve as an internal knowledge link.")
        model.openNote(externalNote)
        XCTAssertEqual(model.selected, reference)

        model.openFile(externalPDF)
        XCTAssertNil(model.previewPDF)
        XCTAssertEqual(model.selected, reference)
        XCTAssertFalse(model.canManage(externalNote))

        let renamed = await model.renameItem(externalNote, to: "Renamed")
        XCTAssertNil(renamed)
        let moved = await model.moveItem(externalNote, to: root)
        XCTAssertNil(moved)
        let copied = await model.copyItem(externalNote, to: root)
        XCTAssertNil(copied)
        let trashed = model.moveToTrash(externalNote)
        XCTAssertNil(trashed)

        XCTAssertEqual(try String(contentsOf: externalNote, encoding: .utf8), externalContents)
        XCTAssertEqual(try Data(contentsOf: externalPDF), pdfContents)
        XCTAssertEqual(try String(contentsOf: reference, encoding: .utf8), referenceContents)
        XCTAssertEqual(
            Set(try FileManager.default.contentsOfDirectory(atPath: root.path)),
            ["Reference.md"]
        )
    }
}
