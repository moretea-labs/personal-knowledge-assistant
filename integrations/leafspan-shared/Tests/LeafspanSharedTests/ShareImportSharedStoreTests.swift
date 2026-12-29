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
            title: "SwiftUI: Guide/Notes?",
            urlString: "https://example.com/article",
            selectedText: "Key quote from the article.",
            clippedAt: date
        )
        XCTAssertTrue(md.contains("title: \"SwiftUI: Guide/Notes?\""))
        XCTAssertTrue(md.contains("# SwiftUI: Guide/Notes?"))
        XCTAssertTrue(md.contains("source_url: \"https://example.com/article\""))
        XCTAssertTrue(md.contains("- web-clip"))
        XCTAssertTrue(md.contains("[https://example.com/article](https://example.com/article)"))
        XCTAssertTrue(md.contains("Key quote from the article."))
    }

    func testSanitizedFilenamePreservesExtensionAndItemDirectoryIsDeterministic() throws {
        let longStem = String(repeating: "a", count: 130)
        let longPDF = LeafspanShareImportSharedStore.sanitizedFilename("\(longStem).pdf", fallback: "Shared PDF")
        XCTAssertEqual(longPDF.count, 120)
        XCTAssertTrue(longPDF.hasSuffix(".pdf"))

        let longMD = LeafspanShareImportSharedStore.sanitizedFilename("\(longStem).md", fallback: "Note")
        XCTAssertEqual(longMD.count, 120)
        XCTAssertTrue(longMD.hasSuffix(".md"))

        let container = try makeTempContainer()
        let dir1 = LeafspanShareImportSharedStore.itemDirectoryURL(for: "", in: container)
        let dir2 = LeafspanShareImportSharedStore.itemDirectoryURL(for: "///", in: container)
        XCTAssertEqual(dir1, dir2)
        XCTAssertEqual(dir1.lastPathComponent, "invalid-item")

        let invalidIDItem = LeafspanShareInboxItem(
            id: "///",
            kind: .markdown,
            displayName: "Bad",
            payloadFilename: "Bad.md"
        )
        XCTAssertThrowsError(try LeafspanShareImportSharedStore.enqueueItem(invalidIDItem, payloadData: Data("x".utf8), in: container))
    }

    func testEnqueueCleansUpOrphanDirectoryWhenManifestUpdateFails() throws {
        let container = try makeTempContainer()
        // Make manifest URL a directory so appendManifestItem fails after payload write.
        let manifestURL = container.appendingPathComponent(LeafspanShareImportSharedStore.inboxManifestFilename)
        try FileManager.default.createDirectory(at: manifestURL, withIntermediateDirectories: true)

        let item = LeafspanShareInboxItem(
            id: "orphan-check-1",
            kind: .markdown,
            displayName: "Note",
            payloadFilename: "Note.md"
        )
        XCTAssertThrowsError(try LeafspanShareImportSharedStore.enqueueItem(item, payloadData: Data("# Hello".utf8), in: container))
        let orphanDir = LeafspanShareImportSharedStore.itemDirectoryURL(for: item.id, in: container)
        XCTAssertFalse(FileManager.default.fileExists(atPath: orphanDir.path))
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

    func testCorruptManifestPreservedAndSymlinksRejected() throws {
        let container = try makeTempContainer()
        let manifestURL = container.appendingPathComponent(LeafspanShareImportSharedStore.inboxManifestFilename)

        // UTF-8 BOM + whitespace parses as empty
        try (Data([0xEF, 0xBB, 0xBF]) + Data(" \r\n\t ".utf8)).write(to: manifestURL)
        XCTAssertTrue(LeafspanShareImportSharedStore.loadInbox(from: container).isEmpty)

        // Corrupt manifest throws on removeItems without deleting payloads and backs up on enqueue
        let corruptRaw = Data("{not-valid-json".utf8)
        try corruptRaw.write(to: manifestURL)
        XCTAssertThrowsError(try LeafspanShareImportSharedStore.removeItems(ids: ["item-1"], in: container))

        let freshItem = LeafspanShareInboxItem(
            id: "fresh-1",
            kind: .markdown,
            displayName: "Clip",
            payloadFilename: "Clip.md"
        )
        try LeafspanShareImportSharedStore.enqueueItem(freshItem, payloadData: Data("# Clip".utf8), in: container)
        let files = try FileManager.default.contentsOfDirectory(atPath: container.path)
        XCTAssertTrue(files.contains { $0.hasPrefix("share-inbox-manifest.corrupt-") && $0.hasSuffix(".json") })
        XCTAssertEqual(LeafspanShareImportSharedStore.loadInbox(from: container).map(\.id), ["fresh-1"])

        // Symlinked container is rejected
        let symlinkContainer = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-share-symlink-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: symlinkContainer, withDestinationURL: container)
        defer { try? FileManager.default.removeItem(at: symlinkContainer) }
        XCTAssertThrowsError(try LeafspanShareImportSharedStore.enqueueItem(freshItem, payloadData: Data("x".utf8), in: symlinkContainer))
    }

    func testRecordFailedAttemptsRetriesThenQuarantines() throws {
        let container = try makeTempContainer()
        let transientItem = LeafspanShareInboxItem(
            id: "t-1",
            kind: .pdf,
            displayName: "Transient",
            payloadFilename: "Transient.pdf"
        )
        let permanentItem = LeafspanShareInboxItem(
            id: "p-1",
            kind: .markdown,
            displayName: "Permanent",
            payloadFilename: "Permanent.md"
        )
        try LeafspanShareImportSharedStore.enqueueItem(transientItem, payloadData: Data("%PDF-1.4".utf8), in: container)
        try LeafspanShareImportSharedStore.enqueueItem(permanentItem, payloadData: Data("# Bad".utf8), in: container)

        // Attempt 1: permanent quarantined immediately; transient stays with retryCount = 1
        let first = try LeafspanShareImportSharedStore.recordFailedAttempts(
            permanentIDs: ["p-1"],
            transientIDs: ["t-1"],
            maxAttempts: 3,
            in: container
        )
        XCTAssertEqual(first.quarantinedIDs, ["p-1"])
        XCTAssertEqual(first.retryingIDs, ["t-1"])
        XCTAssertEqual(LeafspanShareImportSharedStore.loadInbox(from: container).map(\.retryCount), [1])
        XCTAssertEqual(LeafspanShareImportSharedStore.loadFailedInbox(from: container).map(\.id), ["p-1"])

        // Attempt 2: transient still retrying (retryCount = 2)
        let second = try LeafspanShareImportSharedStore.recordFailedAttempts(
            permanentIDs: [],
            transientIDs: ["t-1"],
            maxAttempts: 3,
            in: container
        )
        XCTAssertEqual(second.retryingIDs, ["t-1"])
        XCTAssertTrue(second.quarantinedIDs.isEmpty)

        // Attempt 3: transient hits cap and moves to ShareInboxFailed
        let third = try LeafspanShareImportSharedStore.recordFailedAttempts(
            permanentIDs: [],
            transientIDs: ["t-1"],
            maxAttempts: 3,
            in: container
        )
        XCTAssertEqual(third.quarantinedIDs, ["t-1"])
        XCTAssertTrue(LeafspanShareImportSharedStore.loadInbox(from: container).isEmpty)
        let failedItems = LeafspanShareImportSharedStore.loadFailedInbox(from: container)
        XCTAssertEqual(Set(failedItems.map(\.id)), ["p-1", "t-1"])
        let quarantinedPayload = LeafspanShareImportSharedStore.failedDirectoryURL(in: container)
            .appendingPathComponent("t-1")
            .appendingPathComponent("Transient.pdf")
        XCTAssertTrue(FileManager.default.fileExists(atPath: quarantinedPayload.path))
    }

    func testQuarantineRefusesSymlinkedDestinationDirectory() throws {
        let container = try makeTempContainer()
        let externalDir = try makeTempContainer()
        let sentinelFile = externalDir.appendingPathComponent("keep.txt")
        try Data("do-not-delete".utf8).write(to: sentinelFile)

        let item = LeafspanShareInboxItem(
            id: "sym-dest-1",
            kind: .markdown,
            displayName: "Bad",
            payloadFilename: "Bad.md"
        )
        try LeafspanShareImportSharedStore.enqueueItem(item, payloadData: Data("# Bad".utf8), in: container)

        let failedDir = LeafspanShareImportSharedStore.failedDirectoryURL(in: container)
        try FileManager.default.createDirectory(at: failedDir, withIntermediateDirectories: true)
        let symlinkDest = failedDir.appendingPathComponent("sym-dest-1", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: symlinkDest, withDestinationURL: externalDir)

        let result = try LeafspanShareImportSharedStore.recordFailedAttempts(
            permanentIDs: ["sym-dest-1"],
            transientIDs: [],
            maxAttempts: 1,
            in: container
        )
        XCTAssertEqual(result.quarantinedIDs, ["sym-dest-1"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: sentinelFile.path))
        XCTAssertEqual(try Data(contentsOf: sentinelFile), Data("do-not-delete".utf8))
    }

    func testNormalizedBaseNameAndSharePayloadNamesPreventDoubleExtension() {
        XCTAssertEqual(
            LeafspanShareImportSharedStore.normalizedBaseName("foo.pdf", pathExtension: "pdf", fallback: "Shared PDF"),
            "foo"
        )
        XCTAssertEqual(
            LeafspanShareImportSharedStore.normalizedBaseName("foo.PDF", pathExtension: ".pdf", fallback: "Shared PDF"),
            "foo"
        )
        XCTAssertEqual(
            LeafspanShareImportSharedStore.normalizedBaseName("v1.2.pdf", pathExtension: "pdf", fallback: "Shared PDF"),
            "v1.2"
        )
        XCTAssertEqual(
            LeafspanShareImportSharedStore.normalizedBaseName("v1.2.pdf.PDF", pathExtension: "pdf", fallback: "Shared PDF"),
            "v1.2"
        )
        XCTAssertEqual(
            LeafspanShareImportSharedStore.normalizedBaseName("README", pathExtension: "", fallback: "Shared File"),
            "README"
        )
        XCTAssertEqual(
            LeafspanShareImportSharedStore.normalizedBaseName("Report.pdf", pathExtension: "md", fallback: "Note"),
            "Report.pdf"
        )
        XCTAssertEqual(
            LeafspanShareImportSharedStore.normalizedBaseName(".pdf", pathExtension: "pdf", fallback: "Shared PDF.pdf"),
            "Shared PDF"
        )

        let single = LeafspanShareImportSharedStore.normalizedSharePayloadNames(
            rawName: "报告.PDF",
            pathExtension: "pdf",
            fallback: "Shared PDF"
        )
        XCTAssertEqual(single.baseName, "报告")
        XCTAssertEqual(single.payloadFilename, "报告.pdf")

        let multiDot = LeafspanShareImportSharedStore.normalizedSharePayloadNames(
            rawName: "v1.2.pdf",
            pathExtension: "pdf",
            fallback: "Shared PDF"
        )
        XCTAssertEqual(multiDot.baseName, "v1.2")
        XCTAssertEqual(multiDot.payloadFilename, "v1.2.pdf")

        let markdown = LeafspanShareImportSharedStore.normalizedSharePayloadNames(
            rawName: "note.md",
            pathExtension: "md",
            fallback: "Web Clip"
        )
        XCTAssertEqual(markdown.baseName, "note")
        XCTAssertEqual(markdown.payloadFilename, "note.md")

        let batch = LeafspanShareImportSharedStore.normalizedSharePayloadNames(
            rawName: "Report.pdf",
            batchIndex: 1,
            pathExtension: "pdf",
            fallback: "Shared PDF"
        )
        XCTAssertEqual(batch.baseName, "Report 2")
        XCTAssertEqual(batch.payloadFilename, "Report 2.pdf")

        let extensionless = LeafspanShareImportSharedStore.normalizedSharePayloadNames(
            rawName: "README",
            pathExtension: "",
            fallback: "Shared File"
        )
        XCTAssertEqual(extensionless.baseName, "README")
        XCTAssertEqual(extensionless.payloadFilename, "README")
    }

    func testRecordFailedAttemptsPreservesInboxItemWhenQuarantineDirectoryFails() throws {
        let container = try makeTempContainer()
        let item = LeafspanShareInboxItem(
            id: "preserve-dir-fail",
            kind: .markdown,
            displayName: "Important Note",
            payloadFilename: "Important Note.md"
        )
        let payload = Data("# Important Note".utf8)
        try LeafspanShareImportSharedStore.enqueueItem(item, payloadData: payload, in: container)

        // Block ShareInboxFailed creation with a regular file so ensureSafeDirectory throws.
        let failedDirBlocker = LeafspanShareImportSharedStore.failedDirectoryURL(in: container)
        try Data("blocker".utf8).write(to: failedDirBlocker)

        XCTAssertThrowsError(
            try LeafspanShareImportSharedStore.recordFailedAttempts(
                permanentIDs: ["preserve-dir-fail"],
                transientIDs: [],
                maxAttempts: 1,
                in: container
            )
        )

        // Item and payload must remain intact in ShareInbox (zero silent data loss).
        XCTAssertEqual(LeafspanShareImportSharedStore.loadInbox(from: container).map(\.id), ["preserve-dir-fail"])
        let payloadURL = LeafspanShareImportSharedStore.payloadURL(for: item, in: container)
        XCTAssertEqual(try Data(contentsOf: payloadURL), payload)
        XCTAssertTrue(LeafspanShareImportSharedStore.loadFailedInbox(from: container).isEmpty)
    }

    func testRecordFailedAttemptsRollsBackMovedPayloadWhenFailedManifestWriteFails() throws {
        let container = try makeTempContainer()
        let item = LeafspanShareInboxItem(
            id: "preserve-manifest-fail",
            kind: .pdf,
            displayName: "Paper",
            payloadFilename: "Paper.pdf"
        )
        let payload = Data("%PDF-1.4\nKeepMe".utf8)
        try LeafspanShareImportSharedStore.enqueueItem(item, payloadData: payload, in: container)

        // Make share-inbox-failed.json a directory so appendManifestItem throws after moving payload.
        let failedManifestAsDir = container.appendingPathComponent(
            LeafspanShareImportSharedStore.failedManifestFilename,
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: failedManifestAsDir, withIntermediateDirectories: true)

        XCTAssertThrowsError(
            try LeafspanShareImportSharedStore.recordFailedAttempts(
                permanentIDs: ["preserve-manifest-fail"],
                transientIDs: [],
                maxAttempts: 1,
                in: container
            )
        )

        // Inbox manifest and payload must both remain intact via rollback.
        XCTAssertEqual(LeafspanShareImportSharedStore.loadInbox(from: container).map(\.id), ["preserve-manifest-fail"])
        let payloadURL = LeafspanShareImportSharedStore.payloadURL(for: item, in: container)
        XCTAssertEqual(try Data(contentsOf: payloadURL), payload)
        let quarantinedPayloadURL = LeafspanShareImportSharedStore.failedDirectoryURL(in: container)
            .appendingPathComponent("preserve-manifest-fail")
            .appendingPathComponent("Paper.pdf")
        XCTAssertFalse(FileManager.default.fileExists(atPath: quarantinedPayloadURL.path))
    }
}
