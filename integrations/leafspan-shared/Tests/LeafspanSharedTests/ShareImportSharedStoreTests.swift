import Foundation
import XCTest
@testable import LeafspanShared

final class ShareImportSharedStoreTests: XCTestCase {
    private func makeTempContainer() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-share-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: url)
        }
        return url
    }

    func testSanitizedRelativeFolderPath() {
        XCTAssertEqual(LeafspanShareImportSharedStore.sanitizedRelativeFolderPath(""), "")
        XCTAssertEqual(LeafspanShareImportSharedStore.sanitizedRelativeFolderPath("Short Notes"), "Short Notes")
        XCTAssertEqual(LeafspanShareImportSharedStore.sanitizedRelativeFolderPath("Papers/2026"), "Papers/2026")
        XCTAssertNil(LeafspanShareImportSharedStore.sanitizedRelativeFolderPath("../escape"))
        XCTAssertNil(LeafspanShareImportSharedStore.sanitizedRelativeFolderPath("/absolute"))
        XCTAssertNil(LeafspanShareImportSharedStore.sanitizedRelativeFolderPath(".hidden/folder"))
    }

    func testBuildWebClipMarkdown() {
        let date = ISO8601DateFormatter().date(from: "2026-12-27T06:00:00Z")!
        let md = LeafspanShareImportSharedStore.buildWebClipMarkdown(
            title: "SwiftUI: Guide/Notes",
            urlString: "https://example.com/article",
            selectedText: "Key quote from the article.",
            clippedAt: date
        )
        XCTAssertTrue(md.contains("title: \"SwiftUI  Guide Notes\""))
        XCTAssertTrue(md.contains("source_url: \"https://example.com/article\""))
        XCTAssertTrue(md.contains("- web-clip"))
        XCTAssertTrue(md.contains("[https://example.com/article](https://example.com/article)"))
        XCTAssertTrue(md.contains("Key quote from the article."))
    }

    func testFoldersSnapshotRoundTrip() throws {
        let container = try makeTempContainer()
        let snapshot = LeafspanShareFoldersSnapshot(
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000),
            workspaceName: "MyVault",
            folders: [
                LeafspanShareFolderOption(relativePath: "Short Notes", displayName: "Short Notes"),
                LeafspanShareFolderOption(relativePath: "Papers/ML", displayName: "Papers/ML")
            ]
        )
        try LeafspanShareImportSharedStore.saveFoldersSnapshot(snapshot, to: container)
        let loaded = LeafspanShareImportSharedStore.loadFoldersSnapshot(from: container)
        XCTAssertEqual(loaded?.workspaceName, "MyVault")
        XCTAssertEqual(loaded?.folders, snapshot.folders)
    }

    func testInboxEnqueueLoadAndRemove() throws {
        let container = try makeTempContainer()
        let item = LeafspanShareInboxItem(
            id: "item-1",
            kind: .pdf,
            displayName: "Lecture 1",
            payloadFilename: "Lecture 1.pdf",
            targetFolderRelativePath: "Papers",
            sourceURLString: nil,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let payload = Data("%PDF-1.4\n".utf8)
        try LeafspanShareImportSharedStore.enqueueItem(item, payloadData: payload, in: container)

        let loaded = LeafspanShareImportSharedStore.loadInbox(from: container)
        XCTAssertEqual(loaded.count, 1)
        XCTAssertEqual(loaded.first?.id, "item-1")
        XCTAssertEqual(loaded.first?.targetFolderRelativePath, "Papers")

        let payloadURL = LeafspanShareImportSharedStore.payloadURL(for: item, in: container)
        XCTAssertTrue(FileManager.default.fileExists(atPath: payloadURL.path))
        XCTAssertEqual(try Data(contentsOf: payloadURL), payload)

        try LeafspanShareImportSharedStore.removeItems(ids: ["item-1"], in: container)
        XCTAssertTrue(LeafspanShareImportSharedStore.loadInbox(from: container).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: payloadURL.path))
    }
}
