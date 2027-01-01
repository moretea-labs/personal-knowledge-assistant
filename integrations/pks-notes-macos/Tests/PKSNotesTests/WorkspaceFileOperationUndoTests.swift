import Foundation
import XCTest
@testable import PKSNotes

@MainActor
final class WorkspaceFileOperationUndoTests: XCTestCase {
    private var tempDirs: [URL] = []

    override func tearDown() async throws {
        for dir in tempDirs {
            try? FileManager.default.removeItem(at: dir)
        }
        tempDirs.removeAll()
        try await super.tearDown()
    }

    private func makeTempWorkspace() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafspanFileUndoTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        tempDirs.append(dir)
        return dir.standardizedFileURL
    }

    func testRenameUndoAndRedo() async throws {
        let root = try makeTempWorkspace()
        let original = root.appendingPathComponent("Alpha.md")
        try "# Alpha\n".write(to: original, atomically: true, encoding: .utf8)

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(root))
        XCTAssertFalse(model.fileOperationUndo.canUndo)

        let renamed = await model.renameItem(original, to: "Beta")
        let expectedRenamed = root.appendingPathComponent("Beta.md").standardizedFileURL
        XCTAssertEqual(renamed?.standardizedFileURL, expectedRenamed)
        XCTAssertTrue(FileManager.default.fileExists(atPath: expectedRenamed.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: original.path))
        XCTAssertTrue(model.fileOperationUndo.canUndo)
        XCTAssertFalse(model.fileOperationUndo.canRedo)
        XCTAssertEqual(model.fileOperationUndo.toast?.actionKind, .undo)

        let undone = await model.fileOperationUndo.undo(on: model, language: .english)
        XCTAssertTrue(undone)
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: expectedRenamed.path))
        XCTAssertFalse(model.fileOperationUndo.canUndo)
        XCTAssertTrue(model.fileOperationUndo.canRedo)
        XCTAssertEqual(model.fileOperationUndo.toast?.actionKind, .redo)

        let redone = await model.fileOperationUndo.redo(on: model, language: .english)
        XCTAssertTrue(redone)
        XCTAssertTrue(FileManager.default.fileExists(atPath: expectedRenamed.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: original.path))
        XCTAssertTrue(model.fileOperationUndo.canUndo)
        XCTAssertFalse(model.fileOperationUndo.canRedo)
    }

    func testMoveUndoAndRedo() async throws {
        let root = try makeTempWorkspace()
        let note = root.appendingPathComponent("MoveMe.md")
        let folder = root.appendingPathComponent("Archive", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "hello".write(to: note, atomically: true, encoding: .utf8)

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(root))

        let moved = await model.moveItem(note, to: folder)
        let expectedMoved = folder.appendingPathComponent("MoveMe.md").standardizedFileURL
        XCTAssertEqual(moved?.standardizedFileURL, expectedMoved)
        XCTAssertTrue(FileManager.default.fileExists(atPath: expectedMoved.path))
        XCTAssertTrue(model.fileOperationUndo.canUndo)

        let undone = await model.fileOperationUndo.undo(on: model, language: .english)
        XCTAssertTrue(undone)
        XCTAssertTrue(FileManager.default.fileExists(atPath: note.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: expectedMoved.path))
        XCTAssertTrue(model.fileOperationUndo.canRedo)

        let redone = await model.fileOperationUndo.redo(on: model, language: .english)
        XCTAssertTrue(redone)
        XCTAssertTrue(FileManager.default.fileExists(atPath: expectedMoved.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: note.path))
    }

    func testTrashUndoRedoAndUndoAgain() async throws {
        let root = try makeTempWorkspace()
        let note = root.appendingPathComponent("Trashable-\(UUID().uuidString.prefix(6)).md")
        try "keep me".write(to: note, atomically: true, encoding: .utf8)

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(root))

        let trashedURL = model.moveToTrash(note)
        XCTAssertNotNil(trashedURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: note.path))
        XCTAssertTrue(model.fileOperationUndo.canUndo)
        XCTAssertEqual(model.fileOperationUndo.toast?.iconName, "trash")

        let undone1 = await model.fileOperationUndo.undo(on: model, language: .english)
        XCTAssertTrue(undone1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: note.path))
        XCTAssertEqual(try String(contentsOf: note, encoding: .utf8), "keep me")
        XCTAssertTrue(model.fileOperationUndo.canRedo)

        let redone = await model.fileOperationUndo.redo(on: model, language: .english)
        XCTAssertTrue(redone)
        XCTAssertFalse(FileManager.default.fileExists(atPath: note.path))
        XCTAssertTrue(model.fileOperationUndo.canUndo)

        let undone2 = await model.fileOperationUndo.undo(on: model, language: .english)
        XCTAssertTrue(undone2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: note.path))
    }

    func testTrashUndoRefusesToOverwriteExistingConflict() async throws {
        let root = try makeTempWorkspace()
        let note = root.appendingPathComponent("Conflict-\(UUID().uuidString.prefix(6)).md")
        try "original".write(to: note, atomically: true, encoding: .utf8)

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(root))

        let trashedURL = try XCTUnwrap(model.moveToTrash(note))
        defer { try? FileManager.default.removeItem(at: trashedURL) }

        try "replacement".write(to: note, atomically: true, encoding: .utf8)

        let undone = await model.fileOperationUndo.undo(on: model, language: .english)
        XCTAssertFalse(undone)
        XCTAssertEqual(try String(contentsOf: note, encoding: .utf8), "replacement")
        XCTAssertNotNil(model.message)
    }

    func testWorkspaceSwitchClearsUndoHistoryAndToast() async throws {
        let rootA = try makeTempWorkspace()
        let rootB = try makeTempWorkspace()
        let note = rootA.appendingPathComponent("NoteA.md")
        try "a".write(to: note, atomically: true, encoding: .utf8)

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(rootA))
        _ = await model.renameItem(note, to: "NoteARenamed")
        XCTAssertTrue(model.fileOperationUndo.canUndo)
        XCTAssertNotNil(model.fileOperationUndo.toast)

        XCTAssertTrue(model.openWorkspace(rootB))
        XCTAssertFalse(model.fileOperationUndo.canUndo)
        XCTAssertFalse(model.fileOperationUndo.canRedo)
        XCTAssertNil(model.fileOperationUndo.toast)
    }

    func testTrilingualMenuAndToastCopy() {
        let root = URL(fileURLWithPath: "/tmp/ws", isDirectory: true)
        let from = root.appendingPathComponent("Old.md")
        let to = root.appendingPathComponent("New.md")
        let op = WorkspaceFileUndoOperation.rename(from: from, to: to, workspaceRoot: root)

        XCTAssertEqual(op.undoMenuTitle(language: .english), "Undo Rename")
        XCTAssertEqual(op.undoMenuTitle(language: .simplifiedChinese), "撤销重命名")
        XCTAssertEqual(op.undoMenuTitle(language: .japanese), "名前変更を取り消す")

        XCTAssertEqual(op.redoMenuTitle(language: .english), "Redo Rename")
        XCTAssertEqual(op.redoMenuTitle(language: .simplifiedChinese), "重做重命名")
        XCTAssertEqual(op.redoMenuTitle(language: .japanese), "名前変更をやり直す")

        XCTAssertTrue(op.performedToastMessage(language: .japanese).contains("New.md"))
        XCTAssertTrue(op.undoneToastMessage(language: .simplifiedChinese).contains("Old.md"))
    }
}
