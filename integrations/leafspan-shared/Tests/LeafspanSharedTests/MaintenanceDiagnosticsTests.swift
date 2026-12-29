import Foundation
import XCTest
@testable import LeafspanShared

final class MaintenanceDiagnosticsTests: XCTestCase {
    func testStorageInventorySnapshotExcludesCanonicalAndSaturatesOnOverflow() {
        let normal = LeafspanStorageInventorySnapshot(
            canonicalDocumentsBytes: 1_000,
            canonicalDocumentCount: 3,
            indexBytes: 500,
            indexReclaimableBytes: 120,
            cacheBytes: 200,
            historyBytes: 300,
            tempFilesBytes: 80
        )
        XCTAssertEqual(normal.reclaimableBytes, 400)
        XCTAssertEqual(normal.totalDerivedAndTransientBytes, 1_080)

        let overflowing = LeafspanStorageInventorySnapshot(
            canonicalDocumentsBytes: 42,
            canonicalDocumentCount: 1,
            indexBytes: UInt64.max - 5,
            indexReclaimableBytes: 100,
            cacheBytes: UInt64.max - 10,
            historyBytes: 50,
            tempFilesBytes: 25
        )
        XCTAssertEqual(overflowing.reclaimableBytes, UInt64.max)
        XCTAssertEqual(overflowing.totalDerivedAndTransientBytes, UInt64.max)
    }

    func testMaintenanceStatusClampsNegativeDeferredCount() {
        let status = LeafspanMaintenanceStatus(deferredCount: -7)
        XCTAssertEqual(status.deferredCount, 0)
    }

    func testLocalDiagnosticsReportDeduplicatesWorkspacesAndFormatsBilingualSummaries() {
        let rootA = URL(fileURLWithPath: "/tmp/leafspan-diag-a")
        let rootB = URL(fileURLWithPath: "/tmp/leafspan-diag-b")
        let snapshot = LeafspanStorageInventorySnapshot(
            canonicalDocumentsBytes: 2048,
            canonicalDocumentCount: 2,
            indexBytes: 1024,
            indexReclaimableBytes: 256,
            cacheBytes: 512,
            historyBytes: 128,
            tempFilesBytes: 64
        )
        let status = LeafspanMaintenanceStatus(
            autoMaintenanceEnabled: false,
            lastErrorSummary: "Sample error",
            deferredCount: 4,
            lastIntegrityStatus: .healthy
        )
        let report = LeafspanLocalDiagnosticsReport(
            platform: "iPadOS",
            workspaceRoots: [rootA, rootA, rootB],
            inventory: snapshot,
            status: status
        )

        XCTAssertFalse(report.uploadsContent)
        XCTAssertFalse(report.includesDocumentBodies)
        XCTAssertEqual(report.workspaceCount, 2)
        XCTAssertEqual(report.workspaceFingerprints.count, 2)

        let zh = report.formattedSummary(chinese: true)
        XCTAssertTrue(zh.contains("完整性: 正常"))
        XCTAssertTrue(zh.contains("最近错误: Sample error"))

        let en = report.formattedSummary(chinese: false)
        XCTAssertTrue(en.contains("Integrity: Healthy"))
        XCTAssertTrue(en.contains("Last error: Sample error"))

        let ja = report.formattedSummary(language: .japanese)
        XCTAssertTrue(ja.contains("Leafspan ローカル診断"))
        XCTAssertTrue(ja.contains("整合性: 正常"))
        XCTAssertTrue(ja.contains("最近のエラー: Sample error"))
    }

    func testPrivacySafeDiagnosticsRedactsQuotedUnquotedAndFileURLPaths() {
        let raw = "Failed to open \"/Users/alice/Documents/Secret Note.md\" and /tmp/My Vault/draft.md or file:///Users/bob/private.pdf because disk full"
        let sanitized = LeafspanPrivacySafeDiagnostics.sanitizeText(raw)
        XCTAssertFalse(sanitized.contains("alice"))
        XCTAssertFalse(sanitized.contains("Secret Note"))
        XCTAssertFalse(sanitized.contains("My Vault"))
        XCTAssertFalse(sanitized.contains("bob"))
        XCTAssertTrue(sanitized.contains("\"<redacted-path>\""))
        XCTAssertTrue(sanitized.contains("<redacted-path>"))
        XCTAssertTrue(sanitized.contains("because disk full"))

        let truncated = LeafspanPrivacySafeDiagnostics.sanitizeText(String(repeating: "a", count: 220))
        XCTAssertEqual(truncated.count, 181)
        XCTAssertTrue(truncated.hasSuffix("…"))
    }

    func testScannerAndCleanerProtectCanonicalDocsAndHistoryWhileClearingTempFiles() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("LeafspanMaintTests-\(UUID().uuidString)", isDirectory: true)
        let workspace = base.appendingPathComponent("workspace", isDirectory: true)
        let trash = workspace.appendingPathComponent(".leafspan/attachment-trash", isDirectory: true)
        let wsTmp = workspace.appendingPathComponent(".leafspan/tmp", isDirectory: true)
        let cacheDir = base.appendingPathComponent("cache", isDirectory: true)
        let dbDir = base.appendingPathComponent("index", isDirectory: true)
        let dbURL = dbDir.appendingPathComponent("search.db")

        try fm.createDirectory(at: trash, withIntermediateDirectories: true)
        try fm.createDirectory(at: wsTmp, withIntermediateDirectories: true)
        try fm.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: dbDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }

        let noteURL = workspace.appendingPathComponent("note.md")
        let trashedURL = trash.appendingPathComponent("old.png")
        let tmpInsideDotURL = wsTmp.appendingPathComponent("stage.bin")
        let rootPartURL = workspace.appendingPathComponent("sync.partial")
        let cacheFileURL = cacheDir.appendingPathComponent("thumb.bin")
        let dbWalURL = URL(fileURLWithPath: dbURL.path + "-wal")
        let dbShadowURL = dbDir.appendingPathComponent("search.db.shadow-1")

        try Data(repeating: 1, count: 100).write(to: noteURL)
        try Data(repeating: 2, count: 40).write(to: trashedURL)
        try Data(repeating: 3, count: 30).write(to: tmpInsideDotURL)
        try Data(repeating: 4, count: 20).write(to: rootPartURL)
        try Data(repeating: 5, count: 50).write(to: cacheFileURL)
        try Data(repeating: 6, count: 70).write(to: dbURL)
        try Data(repeating: 7, count: 10).write(to: dbWalURL)
        try Data(repeating: 8, count: 15).write(to: dbShadowURL)

        let before = LeafspanStorageInventoryScanner.scan(
            workspaceRoots: [workspace, workspace],
            indexDatabaseURL: dbURL,
            cacheDirectories: [cacheDir]
        )
        XCTAssertEqual(before.canonicalDocumentCount, 1)
        XCTAssertEqual(before.canonicalDocumentsBytes, 100)
        XCTAssertEqual(before.historyBytes, 40)
        XCTAssertEqual(before.indexBytes, 80)
        XCTAssertEqual(before.cacheBytes, 50)
        XCTAssertEqual(before.tempFilesBytes, 65) // 30 + 20 + 15

        let reclaimed = LeafspanTempAndCacheCleaner.clearRebuildableCaches(
            cacheDirectories: [cacheDir],
            workspaceRoots: [workspace],
            indexDatabaseURL: dbURL
        )
        XCTAssertEqual(reclaimed, 115) // 50 + 30 + 20 + 15
        XCTAssertTrue(fm.fileExists(atPath: noteURL.path))
        XCTAssertTrue(fm.fileExists(atPath: trashedURL.path))
        XCTAssertTrue(fm.fileExists(atPath: dbURL.path))
        XCTAssertFalse(fm.fileExists(atPath: tmpInsideDotURL.path))
        XCTAssertFalse(fm.fileExists(atPath: rootPartURL.path))
        XCTAssertFalse(fm.fileExists(atPath: cacheFileURL.path))
        XCTAssertFalse(fm.fileExists(atPath: dbShadowURL.path))
    }

    func testFeatureGuideCatalogIncludesV16Highlights() {
        let v16Cards = LeafspanFeatureGuideCatalog.cards.filter { $0.badgeEN == "v1.6 New" }
        XCTAssertGreaterThanOrEqual(v16Cards.count, 2)
        XCTAssertTrue(v16Cards.allSatisfy { !$0.titleEN.isEmpty && !$0.titleZH.isEmpty && $0.badgeZH == "v1.6 新增" })
        XCTAssertEqual(LeafspanFeatureGuideCatalog.cards.first?.badgeEN, "v1.6 New")
    }
}
