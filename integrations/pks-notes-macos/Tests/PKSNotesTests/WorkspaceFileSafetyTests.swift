import Foundation
import XCTest
@testable import PKSNotes

@MainActor
final class WorkspaceFileSafetyTests: XCTestCase {
    func testDirectAndParentSymlinksCannotBeOpenedPreviewedOrManaged() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-File-Safety-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Vault", isDirectory: true)
        let outside = base.appendingPathComponent("Outside", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let externalMarkdown = outside.appendingPathComponent("Secret.md")
        let externalPDF = outside.appendingPathComponent("Source.pdf")
        let markdownContents = "# External secret\n\nThis file must remain untouched.\n"
        let pdfContents = Data("%PDF-1.4\nexternal sentinel\n".utf8)
        try markdownContents.write(to: externalMarkdown, atomically: true, encoding: .utf8)
        try pdfContents.write(to: externalPDF)

        let directMarkdownLink = root.appendingPathComponent("Linked.md")
        let directPDFLink = root.appendingPathComponent("Linked.pdf")
        let parentLink = root.appendingPathComponent("LinkedFolder", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: directMarkdownLink, withDestinationURL: externalMarkdown)
        try FileManager.default.createSymbolicLink(at: directPDFLink, withDestinationURL: externalPDF)
        try FileManager.default.createSymbolicLink(at: parentLink, withDestinationURL: outside)
        let parentMarkdownLink = parentLink.appendingPathComponent("Secret.md")
        let parentPDFLink = parentLink.appendingPathComponent("Source.pdf")

        let defaults = UserDefaults.standard
        let previousWorkspace = defaults.object(forKey: "PKSNotesWorkspace")
        let previousBookmark = defaults.object(forKey: "PKSNotesWorkspaceBookmark")
        let previousLastOpened = defaults.object(forKey: "PKSNotesLastOpenedMarkdown")
        defer {
            if let previousWorkspace { defaults.set(previousWorkspace, forKey: "PKSNotesWorkspace") }
            else { defaults.removeObject(forKey: "PKSNotesWorkspace") }
            if let previousBookmark { defaults.set(previousBookmark, forKey: "PKSNotesWorkspaceBookmark") }
            else { defaults.removeObject(forKey: "PKSNotesWorkspaceBookmark") }
            if let previousLastOpened { defaults.set(previousLastOpened, forKey: "PKSNotesLastOpenedMarkdown") }
            else { defaults.removeObject(forKey: "PKSNotesLastOpenedMarkdown") }
        }

        defaults.set(root.path, forKey: "PKSNotesWorkspace")
        defaults.removeObject(forKey: "PKSNotesWorkspaceBookmark")
        defaults.removeObject(forKey: "PKSNotesLastOpenedMarkdown")

        do {
            let model = NotesModel(
                anonymousDraftStore: AnonymousDraftStore(
                    directory: base.appendingPathComponent("Drafts", isDirectory: true)
                )
            )
            XCTAssertEqual(model.root, root.standardizedFileURL.resolvingSymlinksInPath())

            let internalNote = root.appendingPathComponent("Safe.md")
            try "# Safe".write(to: internalNote, atomically: true, encoding: .utf8)
            XCTAssertTrue(model.canManage(internalNote))
            XCTAssertFalse(model.canManage(directMarkdownLink))
            XCTAssertFalse(model.canManage(directPDFLink))
            XCTAssertFalse(model.canManage(parentMarkdownLink))
            XCTAssertFalse(model.canManage(parentPDFLink))

            model.openNote(directMarkdownLink)
            XCTAssertNil(model.selected, "A direct Markdown symlink must not become the active note.")
            model.openNote(parentMarkdownLink)
            XCTAssertNil(model.selected, "A parent-directory symlink must not become the active note.")

            model.message = nil
            model.openFile(directPDFLink)
            XCTAssertNil(model.previewPDF, "A direct PDF symlink must not enter the in-app preview.")
            model.openFile(parentPDFLink)
            XCTAssertNil(model.previewPDF, "A PDF under a symlinked parent must not enter the in-app preview.")
            XCTAssertNotNil(model.message)

            XCTAssertNil(model.moveToTrash(directMarkdownLink))
            XCTAssertNil(model.moveToTrash(parentMarkdownLink))

            let renamed = await model.renameItem(directMarkdownLink, to: "Renamed")
            let moved = await model.moveItem(directMarkdownLink, to: root)
            let copied = await model.copyItem(directMarkdownLink, to: root)
            let renamedParent = await model.renameItem(parentMarkdownLink, to: "ParentRenamed")
            let movedParent = await model.moveItem(parentMarkdownLink, to: root)
            let copiedParent = await model.copyItem(parentMarkdownLink, to: root)
            XCTAssertNil(renamed)
            XCTAssertNil(moved)
            XCTAssertNil(copied)
            XCTAssertNil(renamedParent)
            XCTAssertNil(movedParent)
            XCTAssertNil(copiedParent)

            XCTAssertEqual(try String(contentsOf: externalMarkdown, encoding: .utf8), markdownContents)
            XCTAssertEqual(try Data(contentsOf: externalPDF), pdfContents)
            XCTAssertTrue(FileManager.default.fileExists(atPath: directMarkdownLink.path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: directPDFLink.path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: parentLink.path))
            XCTAssertFalse(FileManager.default.fileExists(
                atPath: outside.appendingPathComponent("Renamed.md").path
            ))
            XCTAssertFalse(FileManager.default.fileExists(
                atPath: outside.appendingPathComponent("ParentRenamed.md").path
            ))
        }
    }
}
