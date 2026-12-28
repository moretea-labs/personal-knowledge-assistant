import Foundation
import LeafspanShared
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

    func testDirectoryCopyRejectsNestedSymlinksAndEvictedPlaceholdersWithoutPartialCopy() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Folder-Copy-Safety-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Vault", isDirectory: true)
        let outside = base.appendingPathComponent("Outside", isDirectory: true)
        let copies = root.appendingPathComponent("Copies", isDirectory: true)
        let symlinkFolder = root.appendingPathComponent("SymlinkFolder", isDirectory: true)
        let nestedDir = symlinkFolder.appendingPathComponent("Nested", isDirectory: true)
        let evictedFolder = root.appendingPathComponent("EvictedFolder", isDirectory: true)
        let cleanFolder = root.appendingPathComponent("CleanFolder", isDirectory: true)
        let cleanBundle = cleanFolder.appendingPathComponent("Sketch.leafnote", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: copies, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: nestedDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: evictedFolder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: cleanBundle, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let externalSecret = outside.appendingPathComponent("External.pdf")
        try Data("%PDF-1.4\noutside\n".utf8).write(to: externalSecret)
        try "# Safe Note\n".write(to: symlinkFolder.appendingPathComponent("Safe.md"), atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(
            at: nestedDir.appendingPathComponent("Escape.pdf"),
            withDestinationURL: externalSecret
        )

        try "# Valid\n".write(to: evictedFolder.appendingPathComponent("Valid.md"), atomically: true, encoding: .utf8)
        try Data("stub".utf8).write(to: evictedFolder.appendingPathComponent(".Diagram.pdf.icloud"))

        try "# Clean\n".write(to: cleanFolder.appendingPathComponent("Note.md"), atomically: true, encoding: .utf8)
        try Data("%PDF-1.4\nclean\n".utf8).write(to: cleanFolder.appendingPathComponent("Guide.pdf"))
        try Data("{}".utf8).write(to: cleanBundle.appendingPathComponent("manifest.json"))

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

        let model = NotesModel(
            anonymousDraftStore: AnonymousDraftStore(
                directory: base.appendingPathComponent("Drafts", isDirectory: true)
            )
        )

        // Nested symlink inside a copied folder must abort before creating any destination copy.
        let rejectedSymlinkCopy = await model.copyItem(symlinkFolder, to: copies)
        XCTAssertNil(rejectedSymlinkCopy)
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: copies.appendingPathComponent("SymlinkFolder").path)
        )
        XCTAssertTrue(model.message?.contains(AppLanguage.current.text("Could not copy item")) == true)

        // Hidden .icloud placeholder for a non-Markdown file inside a copied folder must abort cleanly.
        model.message = nil
        let rejectedEvictedCopy = await model.copyItem(evictedFolder, to: copies)
        XCTAssertNil(rejectedEvictedCopy)
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: copies.appendingPathComponent("EvictedFolder").path)
        )
        XCTAssertTrue(model.message?.contains(AppLanguage.current.text("Could not copy item")) == true)

        // Valid folder containing Markdown, PDF, and .leafnote bundle copies cleanly.
        model.message = nil
        let copiedClean = await model.copyItem(cleanFolder, to: copies)
        let copiedCleanURL = try XCTUnwrap(copiedClean)
        XCTAssertEqual(
            try String(contentsOf: copiedCleanURL.appendingPathComponent("Note.md"), encoding: .utf8),
            "# Clean\n"
        )
        XCTAssertEqual(
            try Data(contentsOf: copiedCleanURL.appendingPathComponent("Guide.pdf")),
            Data("%PDF-1.4\nclean\n".utf8)
        )
        XCTAssertEqual(
            try Data(contentsOf: copiedCleanURL.appendingPathComponent("Sketch.leafnote/manifest.json")),
            Data("{}".utf8)
        )
    }

    func testCoordinatedWriteAndCanonicalPersistenceRejectSymlinksAndEvictedPlaceholders() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory
            .appendingPathComponent("Leafspan-Write-Safety-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Vault", isDirectory: true)
        let outside = base.appendingPathComponent("Outside", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }

        let outsideTarget = outside.appendingPathComponent("Secret.md")
        let sentinel = Data("# Keep untouched\n".utf8)
        try sentinel.write(to: outsideTarget)

        let symlinkInVault = root.appendingPathComponent("Linked.md")
        try fm.createSymbolicLink(at: symlinkInVault, withDestinationURL: outsideTarget)

        XCTAssertThrowsError(
            try LeafspanCoordinatedFileIO.coordinatedWrite(Data("overwrite".utf8), to: symlinkInVault)
        )
        XCTAssertEqual(try Data(contentsOf: outsideTarget), sentinel)

        let evictedNote = root.appendingPathComponent("Evicted.md")
        let placeholder = LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: evictedNote)
        try Data("placeholder".utf8).write(to: placeholder)
        XCTAssertThrowsError(
            try LeafspanCoordinatedFileIO.coordinatedWrite(Data("clobber".utf8), to: evictedNote)
        )
        XCTAssertFalse(fm.fileExists(atPath: evictedNote.path))
        XCTAssertEqual(try Data(contentsOf: placeholder), Data("placeholder".utf8))

        let writeOutcome = WorkspaceDocumentPersistenceCoordinator.performCanonicalMarkdownWrite(
            note: symlinkInVault,
            root: root,
            snapshot: "overwrite",
            expectedBaseline: "# Keep untouched\n",
            expectedStamp: WorkspaceFiles.fileStamp(symlinkInVault),
            lineEnding: .lf,
            cloudConflictChecker: { _ in false }
        )
        if case .conflict = writeOutcome {
            // expected
        } else {
            XCTFail("Expected .conflict when saving through a symlink, got \(writeOutcome)")
        }
        XCTAssertEqual(try Data(contentsOf: outsideTarget), sentinel)

        let directoryTarget = root.appendingPathComponent("DirectoryNote.md", isDirectory: true)
        try fm.createDirectory(at: directoryTarget, withIntermediateDirectories: true)
        let dirOutcome = WorkspaceDocumentPersistenceCoordinator.performCanonicalMarkdownWrite(
            note: directoryTarget,
            root: root,
            snapshot: "overwrite",
            expectedBaseline: "",
            expectedStamp: nil,
            lineEnding: .lf,
            cloudConflictChecker: { _ in false }
        )
        if case .conflict = dirOutcome {
            // expected
        } else {
            XCTFail("Expected .conflict when target is a directory, got \(dirOutcome)")
        }
    }
}
