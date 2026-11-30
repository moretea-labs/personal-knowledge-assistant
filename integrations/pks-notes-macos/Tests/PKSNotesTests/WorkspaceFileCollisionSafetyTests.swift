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
}
