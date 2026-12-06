import XCTest
@testable import PKSNotes

final class EmbeddedPKSCoreTests: XCTestCase {
    func testAvailabilityMatchesLinkedNativeModule() {
#if canImport(PKSCore)
        XCTAssertTrue(EmbeddedPKSCore.isAvailable)
#else
        XCTAssertFalse(EmbeddedPKSCore.isAvailable)
#endif
    }

#if canImport(PKSCore)
    func testIndexSearchAndFinalizeUseTheEmbeddedDatabase() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-EmbeddedPKS-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let core = try EmbeddedPKSCore(databaseURL: root.appendingPathComponent("knowledge.db"))
        let alpha = root.appendingPathComponent("Alpha.md").path
        let beta = root.appendingPathComponent("Beta.md").path

        let changed = try await core.index(EmbeddedPKSDocument(
            sourceId: "library",
            sourceName: "Library",
            rootURI: root.path,
            uri: alpha,
            title: "Alpha",
            text: "# Alpha\nNative Leafspan library search",
            documentType: "note"
        ))
        XCTAssertTrue(changed)
        _ = try await core.index(EmbeddedPKSDocument(
            sourceId: "library",
            sourceName: "Library",
            rootURI: root.path,
            uri: beta,
            title: "Beta",
            text: "# Beta\nOther library material",
            documentType: "note"
        ))

        let hits = try await core.search("Leafspan library", source: "library")
        XCTAssertEqual(hits.first?.title, "Alpha")
        XCTAssertTrue(hits.contains { $0.uri == alpha })

        let deleted = try await core.finalize(sourceId: "library", seenURIs: [alpha])
        XCTAssertEqual(deleted, 1)
        let betaHits = try await core.search("Beta", mode: "metadata", source: "library")
        XCTAssertTrue(betaHits.isEmpty)
    }

    func testFinalizeWithReportAndPurgeExpiredIndexData() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-EmbeddedPKS-Maint-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let core = try EmbeddedPKSCore(databaseURL: root.appendingPathComponent("knowledge.db"))
        let note = root.appendingPathComponent("Note.md").path

        _ = try await core.index(EmbeddedPKSDocument(
            sourceId: "library",
            sourceName: "Library",
            rootURI: root.path,
            uri: note,
            title: "Note",
            text: "# Note\nStorage maintenance check",
            documentType: "note"
        ))

        let report = try await core.finalizeWithReport(sourceId: "library", seenURIs: [note])
        XCTAssertEqual(report.deleted, 0)
        let maintenance = try XCTUnwrap(report.maintenance)
        XCTAssertGreaterThan(maintenance.pageSize, 0)
        XCTAssertGreaterThan(maintenance.pageCount, 0)
        XCTAssertEqual(maintenance.checkpoint, "below_threshold")
        XCTAssertEqual(maintenance.compaction, "below_threshold")

        let directMaintenance = try await core.maintainStorage()
        XCTAssertEqual(directMaintenance.checkpoint, "below_threshold")
        XCTAssertEqual(directMaintenance.compaction, "below_threshold")

        let purge = try await core.purgeExpiredIndexData(retentionDays: 30)
        XCTAssertEqual(purge.contractVersion, 1)
        XCTAssertEqual(purge.purgedDocuments, 0)
        XCTAssertEqual(purge.purgedChunks, 0)
        XCTAssertEqual(purge.purgedSyncStates, 0)
    }

    func testPurgeSourcePhysicallyRemovesSourceDocumentsAndIsIdempotent() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-EmbeddedPKS-PurgeSrc-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let core = try EmbeddedPKSCore(databaseURL: root.appendingPathComponent("knowledge.db"))
        let alpha = root.appendingPathComponent("Alpha.md").path
        let beta = root.appendingPathComponent("Beta.md").path

        _ = try await core.index(EmbeddedPKSDocument(
            sourceId: "lib_a",
            sourceName: "A",
            rootURI: root.path,
            uri: alpha,
            title: "Alpha",
            text: "# Alpha\nScoped purge target",
            documentType: "note"
        ))
        _ = try await core.index(EmbeddedPKSDocument(
            sourceId: "lib_b",
            sourceName: "B",
            rootURI: root.path,
            uri: beta,
            title: "Beta",
            text: "# Beta\nSurviving source",
            documentType: "note"
        ))

        let first = try await core.purgeSource(sourceId: "lib_a")
        XCTAssertEqual(first.purgedDocuments, 1)
        XCTAssertGreaterThanOrEqual(first.purgedChunks, 1)
        let aHits = try await core.search("Scoped purge target", source: "lib_a")
        let bHits = try await core.search("Surviving source", source: "lib_b")
        XCTAssertTrue(aHits.isEmpty)
        XCTAssertEqual(bHits.count, 1)

        let retry = try await core.purgeSource(sourceId: "lib_a")
        XCTAssertEqual(retry.purgedDocuments, 0)
        XCTAssertEqual(retry.purgedChunks, 0)
    }

    func testRecoverIfCorruptQuarantinesGarbageDatabaseAndRebuilds() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-EmbeddedPKS-Recover-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let dbURL = root.appendingPathComponent("knowledge.db")
        try Data("not a sqlite file".utf8).write(to: dbURL)

        let recovery = try EmbeddedPKSCore.recoverIfCorrupt(databaseURL: dbURL)
        XCTAssertTrue(recovery.recovered)
        let quarantined = try XCTUnwrap(recovery.quarantinedPath)
        XCTAssertTrue(FileManager.default.fileExists(atPath: quarantined))

        let core = try EmbeddedPKSCore(databaseURL: dbURL)
        let maint = try await core.maintainStorage()
        XCTAssertEqual(maint.checkpoint, "below_threshold")

        let second = try EmbeddedPKSCore.recoverIfCorrupt(databaseURL: dbURL)
        XCTAssertFalse(second.recovered)
        XCTAssertNil(second.quarantinedPath)
    }
#endif
}
