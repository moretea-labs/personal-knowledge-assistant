import Foundation
import XCTest
@testable import LeafspanShared

final class DocumentTrashManagerTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafspanDocTrashTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
    }

    func testMoveToTrashAndRestoreMarkdownFile() throws {
        let folder = tempRoot.appendingPathComponent("Notes", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let noteURL = folder.appendingPathComponent("Draft.md")
        try Data("# Hello\nBody".utf8).write(to: noteURL)

        let trashed = try LeafspanDocumentTrashManager.moveToTrash(
            itemURL: noteURL,
            kind: .markdown,
            workspaceRoot: tempRoot
        )

        XCTAssertFalse(FileManager.default.fileExists(atPath: noteURL.path))
        XCTAssertEqual(trashed.record.originalRelativePath, "Notes/Draft.md")
        XCTAssertEqual(trashed.record.kind, .markdown)
        XCTAssertFalse(trashed.record.isDirectory)
        XCTAssertGreaterThan(trashed.record.byteSize, 0)

        let list = LeafspanDocumentTrashManager.listTrashed(workspaceRoot: tempRoot)
        XCTAssertEqual(list.map(\.id), [trashed.id])

        let restored = try LeafspanDocumentTrashManager.restore(trashed.id, workspaceRoot: tempRoot)
        XCTAssertFalse(restored.disambiguated)
        XCTAssertEqual(restored.restoredRelativePath, "Notes/Draft.md")
        XCTAssertEqual(try String(contentsOf: restored.restoredURL, encoding: .utf8), "# Hello\nBody")
        XCTAssertTrue(LeafspanDocumentTrashManager.listTrashed(workspaceRoot: tempRoot).isEmpty)
    }

    func testRestoreDisambiguatesWhenOriginalPathExists() throws {
        let noteURL = tempRoot.appendingPathComponent("Plan.md")
        try Data("Original".utf8).write(to: noteURL)

        let trashed = try LeafspanDocumentTrashManager.moveToTrash(
            itemURL: noteURL,
            kind: .markdown,
            workspaceRoot: tempRoot
        )
        try Data("New file".utf8).write(to: noteURL)

        let restored = try LeafspanDocumentTrashManager.restore(trashed.id, workspaceRoot: tempRoot)
        XCTAssertTrue(restored.disambiguated)
        XCTAssertEqual(restored.restoredRelativePath, "Plan-restored-1.md")
        XCTAssertEqual(try String(contentsOf: noteURL, encoding: .utf8), "New file")
        XCTAssertEqual(try String(contentsOf: restored.restoredURL, encoding: .utf8), "Original")
    }

    func testMoveToTrashAndRestoreLeafnotePackageDirectory() throws {
        let pkgURL = tempRoot.appendingPathComponent("Sketch.leafnote", isDirectory: true)
        try FileManager.default.createDirectory(at: pkgURL, withIntermediateDirectories: true)
        let manifest = pkgURL.appendingPathComponent("manifest.json")
        try Data("{\"pages\":[]}".utf8).write(to: manifest)

        let trashed = try LeafspanDocumentTrashManager.moveToTrash(
            itemURL: pkgURL,
            kind: .handwritten,
            workspaceRoot: tempRoot
        )
        XCTAssertTrue(trashed.record.isDirectory)
        XCTAssertEqual(trashed.record.kind, .handwritten)
        XCTAssertFalse(FileManager.default.fileExists(atPath: pkgURL.path))

        let restored = try LeafspanDocumentTrashManager.restore(trashed.id, workspaceRoot: tempRoot)
        XCTAssertEqual(restored.restoredRelativePath, "Sketch.leafnote")
        XCTAssertTrue(FileManager.default.fileExists(atPath: manifest.path))
    }

    func testPermanentlyDeleteAndEmptyTrash() throws {
        let a = tempRoot.appendingPathComponent("A.md")
        let b = tempRoot.appendingPathComponent("B.md")
        try Data("A".utf8).write(to: a)
        try Data("B".utf8).write(to: b)

        let ta = try LeafspanDocumentTrashManager.moveToTrash(itemURL: a, kind: .markdown, workspaceRoot: tempRoot)
        _ = try LeafspanDocumentTrashManager.moveToTrash(itemURL: b, kind: .markdown, workspaceRoot: tempRoot)

        try LeafspanDocumentTrashManager.permanentlyDelete(ta.id, workspaceRoot: tempRoot)
        XCTAssertEqual(LeafspanDocumentTrashManager.listTrashed(workspaceRoot: tempRoot).count, 1)

        let emptied = try LeafspanDocumentTrashManager.emptyTrash(workspaceRoot: tempRoot)
        XCTAssertEqual(emptied, 1)
        XCTAssertTrue(LeafspanDocumentTrashManager.listTrashed(workspaceRoot: tempRoot).isEmpty)
    }

    func testRejectsProtectedLeafspanPathAndSymlink() throws {
        let metaDir = tempRoot.appendingPathComponent(".leafspan", isDirectory: true)
        try FileManager.default.createDirectory(at: metaDir, withIntermediateDirectories: true)

        XCTAssertThrowsError(
            try LeafspanDocumentTrashManager.moveToTrash(
                itemURL: metaDir,
                kind: .folder,
                workspaceRoot: tempRoot
            )
        ) { error in
            XCTAssertEqual(error as? LeafspanDocumentTrashError, .protectedPath)
        }

        let target = tempRoot.appendingPathComponent("Real.md")
        try Data("real".utf8).write(to: target)
        let link = tempRoot.appendingPathComponent("Link.md")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        XCTAssertThrowsError(
            try LeafspanDocumentTrashManager.moveToTrash(
                itemURL: link,
                kind: .markdown,
                workspaceRoot: tempRoot
            )
        ) { error in
            XCTAssertEqual(error as? LeafspanDocumentTrashError, .symbolicLinkNotAllowed)
        }
    }
}
