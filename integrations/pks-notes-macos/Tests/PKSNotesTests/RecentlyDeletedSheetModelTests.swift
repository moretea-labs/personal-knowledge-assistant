import Foundation
import LeafspanShared
import XCTest
@testable import PKSNotes

@MainActor
final class RecentlyDeletedSheetModelTests: XCTestCase {
    private var workspaceRoot: URL!

    override func setUpWithError() throws {
        workspaceRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafspanMacRecentlyDeletedTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workspaceRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let workspaceRoot {
            try? FileManager.default.removeItem(at: workspaceRoot)
        }
    }

    func testLoadPurgesExpiredItemsAndCountsEvictedCloudPlaceholders() async throws {
        let recentFile = workspaceRoot.appendingPathComponent("recent.md")
        let expiredFile = workspaceRoot.appendingPathComponent("expired.md")
        try "# Recent".write(to: recentFile, atomically: true, encoding: .utf8)
        try "# Expired".write(to: expiredFile, atomically: true, encoding: .utf8)

        _ = try LeafspanDocumentTrashManager.moveToTrash(itemURL: recentFile, kind: .markdown, workspaceRoot: workspaceRoot)
        let expiredTrashed = try LeafspanDocumentTrashManager.moveToTrash(itemURL: expiredFile, kind: .markdown, workspaceRoot: workspaceRoot)

        // Backdate expired manifest by 35 days
        let trashDir = LeafspanDocumentTrashManager.trashDirectoryURL(for: workspaceRoot)
        let expiredManifestURL = trashDir
            .appendingPathComponent(expiredTrashed.id, isDirectory: true)
            .appendingPathComponent("manifest.json")
        let oldRecord = LeafspanTrashedDocumentRecord(
            id: expiredTrashed.id,
            originalRelativePath: expiredTrashed.record.originalRelativePath,
            itemName: expiredTrashed.record.itemName,
            kind: .markdown,
            isDirectory: false,
            byteSize: expiredTrashed.record.byteSize,
            trashedAt: Date().addingTimeInterval(-35 * 86_400)
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(oldRecord).write(to: expiredManifestURL, options: .atomic)

        // Simulate evicted iCloud placeholder inside trash directory
        let cloudEntryDir = trashDir.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: cloudEntryDir, withIntermediateDirectories: true)
        try Data().write(to: cloudEntryDir.appendingPathComponent(".manifest.json.icloud"))

        let model = MacRecentlyDeletedSheetModel(workspaceRoot: workspaceRoot)
        await model.load()

        XCTAssertEqual(model.lastPurgedExpiredCount, 1)
        XCTAssertEqual(model.items.count, 1)
        XCTAssertEqual(model.items.first?.record.itemName, "recent.md")
        XCTAssertEqual(model.skippedCloudPlaceholderCount, 1)
    }

    func testRestorePermanentlyDeleteAndEmptyTrash() async throws {
        let noteA = workspaceRoot.appendingPathComponent("alpha.md")
        let noteB = workspaceRoot.appendingPathComponent("beta.md")
        let noteC = workspaceRoot.appendingPathComponent("gamma.md")
        try "# A".write(to: noteA, atomically: true, encoding: .utf8)
        try "# B".write(to: noteB, atomically: true, encoding: .utf8)
        try "# C".write(to: noteC, atomically: true, encoding: .utf8)

        _ = try LeafspanDocumentTrashManager.moveToTrash(itemURL: noteA, kind: .markdown, workspaceRoot: workspaceRoot)
        _ = try LeafspanDocumentTrashManager.moveToTrash(itemURL: noteB, kind: .markdown, workspaceRoot: workspaceRoot)
        _ = try LeafspanDocumentTrashManager.moveToTrash(itemURL: noteC, kind: .markdown, workspaceRoot: workspaceRoot)

        let model = MacRecentlyDeletedSheetModel(workspaceRoot: workspaceRoot)
        await model.load()
        XCTAssertEqual(model.items.count, 3)

        let alphaEntry = try XCTUnwrap(model.items.first { $0.record.itemName == "alpha.md" })
        let restoredURL = await model.restore(alphaEntry)
        XCTAssertEqual(restoredURL?.lastPathComponent, "alpha.md")
        XCTAssertTrue(FileManager.default.fileExists(atPath: noteA.path))
        XCTAssertEqual(model.items.count, 2)

        let betaEntry = try XCTUnwrap(model.items.first { $0.record.itemName == "beta.md" })
        let deleted = await model.permanentlyDelete(betaEntry)
        XCTAssertTrue(deleted)
        XCTAssertEqual(model.items.count, 1)

        let emptied = await model.emptyTrash()
        XCTAssertEqual(emptied, 1)
        XCTAssertTrue(model.items.isEmpty)
    }
}
