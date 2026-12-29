import LeafspanShared
import PDFKit
import XCTest
@testable import PKSNotes

final class EmbeddedPKSLibrarySettingsModelTests: XCTestCase {
    @MainActor
    func testOverlappingFolderDoesNotRegisterOrEnableIndexedLibrary() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Library-Overlap-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let suite = "Leafspan-Library-Settings-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let registry = EmbeddedPKSLibrarySourceRegistry(suiteName: suite)
        let model = EmbeddedPKSLibrarySettingsModel(registry: registry)

        let registered = await model.add(folder: root, excludingWorkspace: root)
        XCTAssertFalse(registered)
        XCTAssertTrue(model.sources.isEmpty)
        XCTAssertTrue(model.statusIsError)
        XCTAssertNotNil(model.statusMessage)
        let saved = await registry.sources()
        XCTAssertTrue(saved.isEmpty)
    }

    @MainActor
    func testStaleSourceCannotRefreshAfterRegistryRemoval() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Stale-Source-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "Leafspan-Library-Settings-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let registry = EmbeddedPKSLibrarySourceRegistry(suiteName: suite)
        let source = try await registry.add(folder: root, excludingWorkspace: nil)
        let model = EmbeddedPKSLibrarySettingsModel(registry: registry)
        try await registry.remove(id: source.id)
        do {
            _ = try await model.refresh(source)
            XCTFail("Removed source must not be indexed by a stale window")
        } catch EmbeddedPKSLibraryError.folderUnavailable {
            XCTAssertNil(model.workingSourceID)
        }
    }

    #if canImport(PKSCore)
    @MainActor
    func testRegisteredButUnreadableFolderShowsRetryInsteadOfAddFailure() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Library-Index-Failure-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Library", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        try Data([0xFF, 0xFE, 0xFD]).write(
            to: root.appendingPathComponent("Invalid.md"), options: .atomic
        )

        let suite = "Leafspan-Library-Settings-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let registry = EmbeddedPKSLibrarySourceRegistry(suiteName: suite)
        let core = try EmbeddedPKSCore(
            databaseURL: base.appendingPathComponent("Index/knowledge.db")
        )
        let model = EmbeddedPKSLibrarySettingsModel(registry: registry, core: core)

        let registered = await model.add(folder: root, excludingWorkspace: nil)
        XCTAssertTrue(registered, "Folder grant succeeded even when parsing failed.")
        XCTAssertEqual(model.sources.count, 1)
        XCTAssertTrue(model.statusIsError)
        let message = try XCTUnwrap(model.statusMessage)
        XCTAssertTrue(
            message.contains("索引失败")
                || message.contains("索引刷新失败")
                || message.localizedCaseInsensitiveContains("indexing failed")
                || message.localizedCaseInsensitiveContains("index refresh failed")
        )
        XCTAssertFalse(message.contains("无法添加") || message.contains("Unable to add"))
        let saved = await registry.sources()
        XCTAssertEqual(saved.count, 1)

        try "# Notes\nRecovered searchable paragraph.".write(
            to: root.appendingPathComponent("Invalid.md"),
            atomically: true, encoding: .utf8
        )
        let refreshed = try await model.refresh(try XCTUnwrap(saved.first))
        XCTAssertEqual(refreshed.indexedContentFiles, 1)
        XCTAssertFalse(model.statusIsError)
        XCTAssertNil(model.workingSourceID)
    }

    @MainActor
    func testSuccessfullyAddedFolderShowsIndexSummaryWithoutError() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Library-Added-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Library", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        try "# Notes\nSearch settings regression.".write(
            to: root.appendingPathComponent("Note.md"), atomically: true, encoding: .utf8
        )

        let suite = "Leafspan-Library-Settings-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let registry = EmbeddedPKSLibrarySourceRegistry(suiteName: suite)
        let core = try EmbeddedPKSCore(
            databaseURL: base.appendingPathComponent("Index/knowledge.db")
        )
        let model = EmbeddedPKSLibrarySettingsModel(registry: registry, core: core)

        let registered = await model.add(folder: root, excludingWorkspace: nil)
        XCTAssertTrue(registered)
        XCTAssertEqual(model.sources.count, 1)
        XCTAssertFalse(model.statusIsError)
        let message = try XCTUnwrap(model.statusMessage)
        XCTAssertTrue(message.contains("已扫描") || message.contains("Scanned"))
    }

    @MainActor
    func testRefreshAllCapturesMaintenanceAndRunsThrottledExpiredPurge() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Library-RefreshAll-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Library", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        try "# Notes\nMaintenance and purge integration.".write(
            to: root.appendingPathComponent("Doc.md"), atomically: true, encoding: .utf8
        )

        let suite = "Leafspan-Library-Settings-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let registry = EmbeddedPKSLibrarySourceRegistry(suiteName: suite)
        let core = try EmbeddedPKSCore(
            databaseURL: base.appendingPathComponent("Index/knowledge.db")
        )
        let model = EmbeddedPKSLibrarySettingsModel(registry: registry, core: core)

        let registered = await model.add(folder: root, excludingWorkspace: nil)
        XCTAssertTrue(registered)
        XCTAssertNotNil(model.lastMaintenanceReport)
        XCTAssertNil(model.lastExpiredPurgeAt)

        await model.refreshAll()
        XCTAssertFalse(model.statusIsError)
        let firstPurgeAt = try XCTUnwrap(model.lastExpiredPurgeAt)
        XCTAssertEqual(model.lastExpiredPurgeResult?.contractVersion, 1)

        await model.refreshAll()
        XCTAssertEqual(model.lastExpiredPurgeAt, firstPurgeAt)
    }

    @MainActor
    func testRemoveLibraryPurgesSourceScopeAndClearsRegistry() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Library-Remove-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Library", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        try "# Notes\nRemovable library content.".write(
            to: root.appendingPathComponent("Removable.md"), atomically: true, encoding: .utf8
        )

        let suite = "Leafspan-Library-Settings-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let registry = EmbeddedPKSLibrarySourceRegistry(suiteName: suite)
        let core = try EmbeddedPKSCore(
            databaseURL: base.appendingPathComponent("Index/knowledge.db")
        )
        let model = EmbeddedPKSLibrarySettingsModel(registry: registry, core: core)

        let registered = await model.add(folder: root, excludingWorkspace: nil)
        XCTAssertTrue(registered)
        let source = try XCTUnwrap(model.sources.first)
        let beforeHits = try await core.search("Removable library", source: source.id)
        XCTAssertFalse(beforeHits.isEmpty)

        await model.remove(source)
        XCTAssertFalse(model.statusIsError)
        XCTAssertTrue(model.sources.isEmpty)
        let afterHits = try await core.search("Removable library", source: source.id)
        XCTAssertTrue(afterHits.isEmpty)
    }

    @MainActor
    func testOptimizeIndexStorageUpdatesDiagnosticsAndPurgeResult() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Library-Optimize-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Library", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        try "# Notes\nDiagnostics check.".write(
            to: root.appendingPathComponent("Diag.md"), atomically: true, encoding: .utf8
        )

        let suite = "Leafspan-Library-Settings-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let registry = EmbeddedPKSLibrarySourceRegistry(suiteName: suite)
        let core = try EmbeddedPKSCore(
            databaseURL: base.appendingPathComponent("Index/knowledge.db")
        )
        let model = EmbeddedPKSLibrarySettingsModel(registry: registry, core: core)
        _ = await model.add(folder: root, excludingWorkspace: nil)

        await model.optimizeIndexStorage()
        XCTAssertFalse(model.statusIsError)
        XCTAssertGreaterThan(model.indexDatabaseBytes, 0)
        XCTAssertNotNil(model.lastMaintenanceReport)
        XCTAssertNotNil(model.lastExpiredPurgeResult)
    }

    @MainActor
    func testAuditOrphanedAttachmentsReportsUnreferencedAssetsReadOnly() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Library-Audit-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Library", isDirectory: true)
        let assets = root.appendingPathComponent("Assets", isDirectory: true)
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        try "![kept](Assets/kept.png)\n".write(
            to: root.appendingPathComponent("Note.md"), atomically: true, encoding: .utf8
        )
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: assets.appendingPathComponent("kept.png"))
        try Data(repeating: 0xAB, count: 64).write(to: assets.appendingPathComponent("orphan.png"))

        let suite = "Leafspan-Library-Settings-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let registry = EmbeddedPKSLibrarySourceRegistry(suiteName: suite)
        let core = try EmbeddedPKSCore(
            databaseURL: base.appendingPathComponent("Index/knowledge.db")
        )
        let model = EmbeddedPKSLibrarySettingsModel(registry: registry, core: core)
        _ = await model.add(folder: root, excludingWorkspace: nil)

        await model.auditOrphanedAttachments()
        XCTAssertFalse(model.statusIsError)
        let report = try XCTUnwrap(model.lastAttachmentAuditReport)
        XCTAssertEqual(report.scannedNotes, 1)
        XCTAssertEqual(report.scannedAttachments, 2)
        XCTAssertEqual(report.orphanedAttachments.map(\.relativePath), ["Assets/orphan.png"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: assets.appendingPathComponent("orphan.png").path))

        let orphanEntry = try XCTUnwrap(model.orphanedAttachmentEntries.first)
        await model.moveOrphanedAttachmentToTrash(orphanEntry)
        XCTAssertFalse(model.statusIsError)
        XCTAssertTrue(model.orphanedAttachmentEntries.isEmpty)
        XCTAssertEqual(model.trashedAttachmentEntries.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: assets.appendingPathComponent("orphan.png").path))

        let trashedEntry = try XCTUnwrap(model.trashedAttachmentEntries.first)
        await model.restoreTrashedAttachment(trashedEntry)
        XCTAssertFalse(model.statusIsError)
        XCTAssertTrue(model.trashedAttachmentEntries.isEmpty)
        XCTAssertEqual(model.orphanedAttachmentEntries.map(\.attachment.relativePath), ["Assets/orphan.png"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: assets.appendingPathComponent("orphan.png").path))
    }

    @MainActor
    func testAuditOrphanedAttachmentsPreservesIncompleteCountsAndAvoidsFalseCleanStatus() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Library-Audit-Incomplete-\(UUID().uuidString)", isDirectory: true)
        let cleanRoot = base.appendingPathComponent("CleanLibrary", isDirectory: true)
        let cloudRoot = base.appendingPathComponent("CloudLibrary", isDirectory: true)
        let cloudAssets = cloudRoot.appendingPathComponent("attachments", isDirectory: true)
        let corruptBundle = cloudRoot.appendingPathComponent("Broken.leafnote", isDirectory: true)
        try FileManager.default.createDirectory(at: cleanRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: cloudAssets, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: corruptBundle, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        try "# Clean\n".write(to: cleanRoot.appendingPathComponent("Clean.md"), atomically: true, encoding: .utf8)
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: cloudAssets.appendingPathComponent("maybe-used.png"))
        try Data("icloud-placeholder".utf8).write(to: cloudRoot.appendingPathComponent(".Evicted.md.icloud"))
        try Data("{corrupt-json".utf8).write(to: corruptBundle.appendingPathComponent("manifest.json"))

        let suite = "Leafspan-Library-Audit-Incomplete-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let registry = EmbeddedPKSLibrarySourceRegistry(suiteName: suite)
        let core = try EmbeddedPKSCore(
            databaseURL: base.appendingPathComponent("Index/knowledge.db")
        )
        let model = EmbeddedPKSLibrarySettingsModel(registry: registry, core: core)
        _ = await model.add(folder: cleanRoot, excludingWorkspace: nil)
        _ = await model.add(folder: cloudRoot, excludingWorkspace: nil)

        await model.auditOrphanedAttachments()
        XCTAssertFalse(model.statusIsError)
        let report = try XCTUnwrap(model.lastAttachmentAuditReport)
        XCTAssertEqual(report.skippedCloudPlaceholderCount, 1)
        XCTAssertEqual(report.unreadableSourceCount, 1)
        XCTAssertTrue(report.isCloudAuditIncomplete)
        XCTAssertTrue(report.hasUnreadableSources)
        XCTAssertTrue(report.isAuditIncomplete)
        XCTAssertEqual(report.auditIncompleteReason, .cloudPlaceholdersAndUnreadableSources)
        XCTAssertTrue(report.orphanedAttachments.isEmpty)

        let status = try XCTUnwrap(model.statusMessage)
        XCTAssertFalse(status.contains("no orphaned files found"))
        XCTAssertFalse(status.contains("未发现孤立附件"))
        XCTAssertFalse(status.contains("孤立した添付ファイルはありません"))

        let jaStatus = EmbeddedPKSLibrarySettingsModel.attachmentAuditStatusMessage(report: report, language: .japanese)
        XCTAssertTrue(jaStatus.contains("未完了"))
        XCTAssertTrue(jaStatus.contains("1"))

        let cloudOnlyReport = LeafspanAttachmentAuditReport(
            scannedNotes: 1,
            scannedAttachments: 1,
            orphanedAttachments: [],
            skippedCloudPlaceholderCount: 2
        )
        let enCloudOnly = EmbeddedPKSLibrarySettingsModel.attachmentAuditStatusMessage(report: cloudOnlyReport, language: .english)
        XCTAssertTrue(enCloudOnly.contains("2 cloud item(s)"))
        XCTAssertFalse(enCloudOnly.contains("no orphaned files found"))
    }

    @MainActor
    func testMaintenanceEntryDiagnosticsAndIntegrityCheck() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Settings-DL12-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let root = base.appendingPathComponent("Library", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try "# Local Note\n\nBody text".write(
            to: root.appendingPathComponent("Note.md"),
            atomically: true,
            encoding: .utf8
        )

        let suite = "Leafspan-Library-Settings-DL12-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let registry = EmbeddedPKSLibrarySourceRegistry(suiteName: suite)
        let core = try EmbeddedPKSCore(
            databaseURL: base.appendingPathComponent("Index/knowledge.db")
        )
        let model = EmbeddedPKSLibrarySettingsModel(
            registry: registry,
            core: core,
            userDefaults: defaults
        )
        XCTAssertTrue(model.maintenanceStatus.autoMaintenanceEnabled)
        _ = await model.add(folder: root, excludingWorkspace: nil)

        await model.refreshStorageInventory()
        let inventory = try XCTUnwrap(model.storageInventory)
        XCTAssertEqual(inventory.canonicalDocumentCount, 1)
        XCTAssertGreaterThan(inventory.canonicalDocumentsBytes, 0)
        XCTAssertGreaterThan(inventory.indexBytes, 0)

        await model.checkIndexIntegrity()
        XCTAssertFalse(model.statusIsError)
        XCTAssertEqual(model.maintenanceStatus.lastIntegrityStatus, .healthy)
        XCTAssertNotNil(model.maintenanceStatus.lastSuccessAt)

        let exportEN = model.buildDiagnosticsExportText(
            chinese: false,
            appVersion: "1.6 (1)",
            proActive: false
        )
        XCTAssertTrue(exportEN.contains("Leafspan Diagnostics (macOS)"))
        XCTAssertTrue(exportEN.contains("App Version: 1.6 (1)"))
        XCTAssertTrue(exportEN.contains("Uploads Content: false"))
        XCTAssertTrue(exportEN.contains("Includes Document Bodies: false"))
        XCTAssertFalse(exportEN.contains(root.path))

        let exportZH = model.buildDiagnosticsExportText(
            chinese: true,
            appVersion: "1.6 (1)",
            proActive: true
        )
        XCTAssertTrue(exportZH.contains("Pro Active: true"))
        XCTAssertFalse(exportZH.contains(root.path))

        await model.rebuildIndex()
        XCTAssertFalse(model.statusIsError)
        let report = try XCTUnwrap(model.diagnosticsReport)
        XCTAssertFalse(report.uploadsContent)
        XCTAssertFalse(report.includesDocumentBodies)
    }

    @MainActor
    func testRebuildIndexPreservesErrorStatusAndRemovePrunesInjectedDefaults() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Settings-DL12-Regression-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let root = base.appendingPathComponent("Library", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try "# Note".write(
            to: root.appendingPathComponent("Note.md"),
            atomically: true,
            encoding: .utf8
        )

        let suite = "Leafspan-Library-Settings-Regression-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let registry = EmbeddedPKSLibrarySourceRegistry(suiteName: suite)
        let core = try EmbeddedPKSCore(
            databaseURL: base.appendingPathComponent("Index/knowledge.db")
        )
        let model = EmbeddedPKSLibrarySettingsModel(
            registry: registry,
            core: core,
            userDefaults: defaults
        )
        let added = await model.add(folder: root, excludingWorkspace: nil)
        XCTAssertTrue(added)

        let canonicalRoot = root.standardizedFileURL.resolvingSymlinksInPath()
        let workspaceID = LeafspanWorkspaceIdentity.computeID(for: canonicalRoot)
        let scopedKey = "leafspan.session.\(workspaceID).testState"
        defaults.set("cached", forKey: scopedKey)

        try FileManager.default.removeItem(at: root)
        await model.rebuildIndex()
        XCTAssertTrue(model.statusIsError)
        XCTAssertNotEqual(model.statusMessage, "索引重建完成")
        XCTAssertNotEqual(model.statusMessage, "Index rebuild completed.")

        let source = try XCTUnwrap(model.sources.first)
        await model.remove(source)
        XCTAssertNil(defaults.object(forKey: scopedKey))
    }

    @MainActor
    func testPDFContentIndexingTogglePersistsAndIndexesNativePDFTextOnRefresh() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Settings-PDF-Index-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let root = base.appendingPathComponent("Library", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let pdfURL = root.appendingPathComponent("Guide.pdf")
        try Self.writeSinglePagePDF(at: pdfURL, text: "LeafspanPDFSearchToken unique body text")

        let suite = "Leafspan-Library-Settings-PDF-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let registry = EmbeddedPKSLibrarySourceRegistry(suiteName: suite)
        let core = try EmbeddedPKSCore(
            databaseURL: base.appendingPathComponent("Index/knowledge.db")
        )
        let model = EmbeddedPKSLibrarySettingsModel(
            registry: registry,
            core: core,
            userDefaults: defaults
        )
        XCTAssertFalse(model.pdfContentIndexingEnabled)

        let added = await model.add(folder: root, excludingWorkspace: nil)
        XCTAssertTrue(added)
        let source = try XCTUnwrap(model.sources.first)

        let hitsBefore = try await core.search(
            "LeafspanPDFSearchToken",
            mode: "fts",
            source: source.id,
            limit: 10
        )
        XCTAssertTrue(hitsBefore.isEmpty)

        model.setPDFContentIndexingEnabled(true)
        XCTAssertTrue(model.pdfContentIndexingEnabled)
        XCTAssertTrue(defaults.bool(forKey: EmbeddedPKSLibrarySettingsModel.pdfContentIndexingKey))

        let refreshed = try await model.refresh(source)
        XCTAssertEqual(refreshed.indexedContentFiles, 1)
        XCTAssertEqual(refreshed.metadataOnlyFiles, 0)

        let hitsAfter = try await core.search(
            "LeafspanPDFSearchToken",
            mode: "fts",
            source: source.id,
            limit: 10
        )
        XCTAssertEqual(hitsAfter.count, 1)
        XCTAssertEqual(hitsAfter.first?.title, "Guide.pdf")

        let reloaded = EmbeddedPKSLibrarySettingsModel(
            registry: registry,
            core: core,
            userDefaults: defaults
        )
        XCTAssertTrue(reloaded.pdfContentIndexingEnabled)
    }

    private static func writeSinglePagePDF(at url: URL, text: String) throws {
        var mediaBox = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let consumer = CGDataConsumer(url: url as CFURL),
              let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            throw NSError(domain: "PDFTest", code: 1)
        }
        context.beginPDFPage(nil)
        let attr = NSAttributedString(
            string: text,
            attributes: [.font: NSFont.systemFont(ofSize: 14)]
        )
        let line = CTLineCreateWithAttributedString(attr)
        context.textPosition = CGPoint(x: 72, y: 720)
        CTLineDraw(line, context)
        context.endPDFPage()
        context.closePDF()
    }
    #endif

    @MainActor
    func testStatusMessagesAndDiagnosticsExportFollowJapaneseLanguage() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Library-JA-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let suite = "Leafspan-Library-JA-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let registry = EmbeddedPKSLibrarySourceRegistry(suiteName: suite)
        let model = EmbeddedPKSLibrarySettingsModel(
            registry: registry,
            languageProvider: { .japanese }
        )

        let overlapAdded = await model.add(folder: root, excludingWorkspace: root)
        XCTAssertFalse(overlapAdded)
        XCTAssertEqual(
            model.statusMessage,
            "このフォルダは現在のワークスペースと重複しているため、重複インデックスは不要です。"
        )

        await model.auditOrphanedAttachments()
        XCTAssertEqual(
            model.statusMessage,
            "先にローカルのライブラリフォルダを1つ以上追加してください。"
        )

        let diagnostics = model.buildDiagnosticsExportText(
            language: .japanese,
            appVersion: "1.6 (1)",
            proActive: true
        )
        XCTAssertTrue(diagnostics.contains("Leafspan ローカル診断"))
        XCTAssertTrue(diagnostics.contains("整合性: 未チェック"))
    }

    @MainActor
    func testOrphanTrashAndRestoreRejectUnregisteredWorkspaceRootWithoutMutatingDisk() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Library-Unreg-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Library", isDirectory: true)
        let assets = root.appendingPathComponent("Assets", isDirectory: true)
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let orphanURL = assets.appendingPathComponent("orphan.png")
        try Data(repeating: 0xCD, count: 32).write(to: orphanURL)

        let suite = "Leafspan-Library-Unreg-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let registry = EmbeddedPKSLibrarySourceRegistry(suiteName: suite)
        let core = try EmbeddedPKSCore(databaseURL: base.appendingPathComponent("Index/knowledge.db"))
        let model = EmbeddedPKSLibrarySettingsModel(
            registry: registry,
            core: core,
            languageProvider: { .english }
        )
        _ = await model.add(folder: root, excludingWorkspace: nil)
        await model.auditOrphanedAttachments()
        let orphanEntry = try XCTUnwrap(model.orphanedAttachmentEntries.first)

        // Remove the source from registry before attempting trash.
        let registered = try XCTUnwrap(model.sources.first)
        await model.remove(registered)

        await model.moveOrphanedAttachmentToTrash(orphanEntry)
        XCTAssertTrue(model.statusIsError)
        XCTAssertEqual(model.statusMessage, EmbeddedLibraryStatusCopy.sourceNoLongerRegistered(.english))
        XCTAssertTrue(FileManager.default.fileExists(atPath: orphanURL.path))

        // Re-add, trash legitimately, remove source, then confirm restore is rejected.
        _ = await model.add(folder: root, excludingWorkspace: nil)
        await model.auditOrphanedAttachments()
        let freshOrphan = try XCTUnwrap(model.orphanedAttachmentEntries.first)
        await model.moveOrphanedAttachmentToTrash(freshOrphan)
        XCTAssertFalse(model.statusIsError)
        XCTAssertFalse(FileManager.default.fileExists(atPath: orphanURL.path))
        let trashedEntry = try XCTUnwrap(model.trashedAttachmentEntries.first)

        let readded = try XCTUnwrap(model.sources.first)
        await model.remove(readded)

        await model.restoreTrashedAttachment(trashedEntry)
        XCTAssertTrue(model.statusIsError)
        XCTAssertEqual(model.statusMessage, EmbeddedLibraryStatusCopy.sourceNoLongerRegistered(.english))
        XCTAssertFalse(FileManager.default.fileExists(atPath: orphanURL.path))
    }

    @MainActor
    func testReportStatusAndDiagnosticsExportCopy() {
        let suite = "Leafspan-Library-Status-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let model = EmbeddedPKSLibrarySettingsModel(
            registry: EmbeddedPKSLibrarySourceRegistry(suiteName: suite),
            languageProvider: { .english }
        )
        model.reportStatus("Exported local diagnostics to leafspan-diagnostics.txt.", isError: false)
        XCTAssertFalse(model.statusIsError)
        XCTAssertEqual(model.statusMessage, "Exported local diagnostics to leafspan-diagnostics.txt.")

        model.reportStatus(EmbeddedLibraryStatusCopy.diagnosticsExportFailed(.simplifiedChinese), isError: true)
        XCTAssertTrue(model.statusIsError)
        XCTAssertEqual(model.statusMessage, "导出本地诊断信息失败。")
    }
}
