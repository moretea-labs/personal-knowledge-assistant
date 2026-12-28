import Foundation
import XCTest
@testable import PKSNotes

@MainActor
final class WorkspaceFileCollisionSafetyTests: XCTestCase {
    func testMoveAndCopyCollisionsPreserveBothFilesAndAllowRenameRetry() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-File-Collision-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Vault", isDirectory: true)
        let sourceFolder = root.appendingPathComponent("Source", isDirectory: true)
        let destinationFolder = root.appendingPathComponent("Destination", isDirectory: true)
        for folder in [sourceFolder, destinationFolder] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        defer { try? FileManager.default.removeItem(at: base) }

        let moveSource = sourceFolder.appendingPathComponent("Move.md")
        let moveCollision = destinationFolder.appendingPathComponent("Move.md")
        let copySource = sourceFolder.appendingPathComponent("Copy.md")
        let copyCollision = destinationFolder.appendingPathComponent("Copy.md")
        let moveContents = "# Source move content\n"
        let copyContents = "# Source copy content\n"
        let moveSentinel = "# Existing move destination\n"
        let copySentinel = "# Existing copy destination\n"
        try moveContents.write(to: moveSource, atomically: true, encoding: .utf8)
        try copyContents.write(to: copySource, atomically: true, encoding: .utf8)
        try moveSentinel.write(to: moveCollision, atomically: true, encoding: .utf8)
        try copySentinel.write(to: copyCollision, atomically: true, encoding: .utf8)

        let defaults = UserDefaults.standard
        let keys = ["PKSNotesWorkspace", "PKSNotesWorkspaceBookmark", "PKSNotesLastOpenedMarkdown"]
        let previous = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, previous) {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
        }

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(root))

        let rejectedMove = await model.moveItem(moveSource, to: destinationFolder)
        XCTAssertNil(rejectedMove)
        XCTAssertEqual(try String(contentsOf: moveSource, encoding: .utf8), moveContents)
        XCTAssertEqual(try String(contentsOf: moveCollision, encoding: .utf8), moveSentinel)

        let rejectedCopy = await model.copyItem(copySource, to: destinationFolder)
        XCTAssertNil(rejectedCopy)
        XCTAssertEqual(try String(contentsOf: copySource, encoding: .utf8), copyContents)
        XCTAssertEqual(try String(contentsOf: copyCollision, encoding: .utf8), copySentinel)

        let renamedMoveResult = await model.renameItem(moveSource, to: "Move - 2")
        let renamedMove = try XCTUnwrap(renamedMoveResult)
        let moved = await model.moveItem(renamedMove, to: destinationFolder)
        let movedDestination = destinationFolder.appendingPathComponent("Move - 2.md")
        XCTAssertEqual(moved, movedDestination)
        XCTAssertFalse(FileManager.default.fileExists(atPath: renamedMove.path))
        XCTAssertEqual(try String(contentsOf: movedDestination, encoding: .utf8), moveContents)
        XCTAssertEqual(try String(contentsOf: moveCollision, encoding: .utf8), moveSentinel)

        let renamedCopyResult = await model.renameItem(copySource, to: "Copy - 2")
        let renamedCopy = try XCTUnwrap(renamedCopyResult)
        let copied = await model.copyItem(renamedCopy, to: destinationFolder)
        let copiedDestination = destinationFolder.appendingPathComponent("Copy - 2.md")
        XCTAssertEqual(copied, copiedDestination)
        XCTAssertTrue(FileManager.default.fileExists(atPath: renamedCopy.path))
        XCTAssertEqual(try String(contentsOf: renamedCopy, encoding: .utf8), copyContents)
        XCTAssertEqual(try String(contentsOf: copiedDestination, encoding: .utf8), copyContents)
        XCTAssertEqual(try String(contentsOf: copyCollision, encoding: .utf8), copySentinel)
    }

    func testEvictedPlaceholdersAndSymlinksBlockCollisionsAndAdvanceUniqueNames() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Placeholder-Collision-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Vault", isDirectory: true)
        let sourceFolder = root.appendingPathComponent("Source", isDirectory: true)
        let destinationFolder = root.appendingPathComponent("Destination", isDirectory: true)
        for folder in [sourceFolder, destinationFolder] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        defer { try? FileManager.default.removeItem(at: base) }

        let note = sourceFolder.appendingPathComponent("Draft.md")
        try "# Draft\n".write(to: note, atomically: true, encoding: .utf8)

        let renameEvictedStub = sourceFolder.appendingPathComponent(".Taken.md.icloud")
        try Data("evicted-rename".utf8).write(to: renameEvictedStub)
        let moveEvictedStub = destinationFolder.appendingPathComponent(".Draft.md.icloud")
        try Data("evicted-move".utf8).write(to: moveEvictedStub)
        let symlinkTarget = base.appendingPathComponent("OutsideTarget.md")
        try Data("outside".utf8).write(to: symlinkTarget)
        let symlinkDestination = destinationFolder.appendingPathComponent("Linked.md")
        try FileManager.default.createSymbolicLink(at: symlinkDestination, withDestinationURL: symlinkTarget)
        let folderEvictedStub = root.appendingPathComponent(".ExistingFolder.icloud")
        try Data("evicted-folder".utf8).write(to: folderEvictedStub)
        let whiteboardEvictedStub = root.appendingPathComponent(".Board.leafnote.icloud")
        try Data("evicted-board".utf8).write(to: whiteboardEvictedStub)
        let captureEvictedStub = root.appendingPathComponent(".Book · p.4.md.icloud")
        try Data("evicted-capture".utf8).write(to: captureEvictedStub)

        let defaults = UserDefaults.standard
        let keys = ["PKSNotesWorkspace", "PKSNotesWorkspaceBookmark", "PKSNotesLastOpenedMarkdown"]
        let previous = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, previous) {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
        }

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(root))

        let rejectedRename = await model.renameItem(note, to: "Taken")
        XCTAssertNil(rejectedRename)
        XCTAssertTrue(FileManager.default.fileExists(atPath: note.path))
        XCTAssertEqual(try String(contentsOf: renameEvictedStub, encoding: .utf8), "evicted-rename")

        let rejectedMove = await model.moveItem(note, to: destinationFolder)
        XCTAssertNil(rejectedMove)
        XCTAssertTrue(FileManager.default.fileExists(atPath: note.path))
        XCTAssertEqual(try String(contentsOf: moveEvictedStub, encoding: .utf8), "evicted-move")

        let rejectedCopy = await model.copyItem(note, to: destinationFolder)
        XCTAssertNil(rejectedCopy)
        XCTAssertEqual(try String(contentsOf: moveEvictedStub, encoding: .utf8), "evicted-move")

        let renamedToSymlinkName = await model.renameItem(note, to: "Linked")
        let renamedLinked = try XCTUnwrap(renamedToSymlinkName)
        let rejectedSymlinkMove = await model.moveItem(renamedLinked, to: destinationFolder)
        XCTAssertNil(rejectedSymlinkMove)
        XCTAssertEqual(try String(contentsOf: symlinkTarget, encoding: .utf8), "outside")

        let rejectedFolder = model.newFolder(named: "ExistingFolder", in: root)
        XCTAssertNil(rejectedFolder)
        XCTAssertEqual(try String(contentsOf: folderEvictedStub, encoding: .utf8), "evicted-folder")

        let createdBoard = await model.createNewWhiteboard(named: "Board", in: root)
        XCTAssertEqual(createdBoard?.lastPathComponent, "Board 2.leafnote")
        XCTAssertEqual(try String(contentsOf: whiteboardEvictedStub, encoding: .utf8), "evicted-board")

        XCTAssertEqual(
            WorkspaceFiles.nextAvailableNoteName(basedOn: "Book · p.4", in: root),
            "Book · p.4 2.md"
        )
    }

    func testCaseOnlyRenameSucceedsForOpenNoteAndFolderWhileBlockingDistinctCollisions() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Case-Rename-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Vault", isDirectory: true)
        let folder = root.appendingPathComponent("notes", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let readme = root.appendingPathComponent("readme.md")
        let index = root.appendingPathComponent("Index.md")
        let other = root.appendingPathComponent("other.md")
        let child = folder.appendingPathComponent("child.md")
        try "# Readme\n".write(to: readme, atomically: true, encoding: .utf8)
        try "See [Readme](readme.md)\n".write(to: index, atomically: true, encoding: .utf8)
        try "# Other\n".write(to: other, atomically: true, encoding: .utf8)
        try "# Child\n".write(to: child, atomically: true, encoding: .utf8)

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
        model.openNote(readme)
        for _ in 0..<100 where model.selected == nil || model.loadingNote {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(model.selected?.standardizedFileURL, readme.standardizedFileURL)

        let renamedNote = await model.renameItem(readme, to: "README")
        let expectedReadme = root.appendingPathComponent("README.md")
        XCTAssertEqual(renamedNote, expectedReadme)
        XCTAssertEqual(model.message, AppLanguage.current.text("Path changed and related links were updated."))
        for _ in 0..<100 where model.loadingNote || model.selected?.standardizedFileURL != expectedReadme.standardizedFileURL {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(model.selected?.standardizedFileURL, expectedReadme.standardizedFileURL)
        XCTAssertEqual(try String(contentsOf: expectedReadme, encoding: .utf8), "# Readme\n")
        XCTAssertEqual(try String(contentsOf: index, encoding: .utf8), "See [Readme](/README)\n")
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: root.path).contains("README.md"))

        let renamedFolder = await model.renameItem(folder, to: "Notes")
        let expectedFolder = root.appendingPathComponent("Notes", isDirectory: true)
        XCTAssertEqual(renamedFolder, expectedFolder)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: root.path).contains("Notes"))
        XCTAssertEqual(
            try String(contentsOf: expectedFolder.appendingPathComponent("child.md"), encoding: .utf8),
            "# Child\n"
        )

        // Genuine collision with a distinct file must still be rejected.
        let blocked = await model.renameItem(other, to: "README")
        XCTAssertNil(blocked)
        XCTAssertEqual(model.message, AppLanguage.current.text("A file or folder with this name already exists."))
        XCTAssertEqual(try String(contentsOf: other, encoding: .utf8), "# Other\n")
        XCTAssertEqual(try String(contentsOf: expectedReadme, encoding: .utf8), "# Readme\n")
    }
}
