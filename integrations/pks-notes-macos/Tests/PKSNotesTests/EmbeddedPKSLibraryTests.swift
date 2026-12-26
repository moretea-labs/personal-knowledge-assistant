import Darwin
import LeafspanShared
import XCTest
@testable import PKSNotes

final class EmbeddedPKSLibraryTests: XCTestCase {
    func testReselectingExistingFolderRenewsBookmarkWithoutDuplicateSource() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Regrant-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let suite = "EmbeddedPKSRegrant-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let createdAt = Date(timeIntervalSince1970: 1_700_000_000)
        let prior = EmbeddedPKSLibrarySource(
            id: "stable-library-id",
            name: folder.lastPathComponent,
            bookmark: Data([0x00, 0x01, 0x02]),
            lastKnownPath: folder.standardizedFileURL.resolvingSymlinksInPath().path,
            createdAt: createdAt
        )
        defaults.set(try PropertyListEncoder().encode([prior]),
                     forKey: EmbeddedPKSLibrarySourceRegistry.defaultsKey)

        let registry = EmbeddedPKSLibrarySourceRegistry(suiteName: suite)
        XCTAssertThrowsError(try EmbeddedPKSLibrarySourceRegistry.resolve(prior))
        let renewed = try await registry.add(folder: folder, excludingWorkspace: nil)
        XCTAssertEqual(renewed.id, prior.id)
        XCTAssertEqual(renewed.createdAt, createdAt)
        XCTAssertNotEqual(renewed.bookmark, prior.bookmark)
        XCTAssertEqual(try EmbeddedPKSLibrarySourceRegistry.resolve(renewed).path,
                       folder.standardizedFileURL.resolvingSymlinksInPath().path)

        let selectedAgain = try await registry.add(folder: folder, excludingWorkspace: nil)
        XCTAssertEqual(selectedAgain.id, prior.id)
        let saved = await registry.sources()
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(saved.first?.bookmark, selectedAgain.bookmark)
    }

    func testOverlapRejectsWorkspaceAndNestedDirectories() {
        let workspace = URL(fileURLWithPath: "/Users/test/Documents/Workspace")
        XCTAssertTrue(EmbeddedPKSLibrarySourceRegistry.overlaps(workspace, workspace))
        XCTAssertTrue(EmbeddedPKSLibrarySourceRegistry.overlaps(
            URL(fileURLWithPath: "/Users/test/Documents"),
            workspace
        ))
        XCTAssertTrue(EmbeddedPKSLibrarySourceRegistry.overlaps(
            workspace.appendingPathComponent("Notes"),
            workspace
        ))
        XCTAssertFalse(EmbeddedPKSLibrarySourceRegistry.overlaps(
            URL(fileURLWithPath: "/Users/test/Library"),
            workspace
        ))
    }

#if canImport(PKSCore)
    func testIndexDoesNotFollowSymlinkOutOfGrantedFolder() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Link-Safety-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Granted", isDirectory: true)
        let outside = base.appendingPathComponent("Outside", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let privateNote = outside.appendingPathComponent("Private.md")
        try "# Confidential\nDo not index outside a folder grant.".write(
            to: privateNote, atomically: true, encoding: .utf8
        )
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("Escape.md"), withDestinationURL: privateNote
        )
        let suite = "EmbeddedPKSLinks-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let registry = EmbeddedPKSLibrarySourceRegistry(suiteName: suite)
        let source = try await registry.add(folder: root, excludingWorkspace: nil)
        let core = try EmbeddedPKSCore(
            databaseURL: base.appendingPathComponent("Index/knowledge.db")
        )
        let summary = try await EmbeddedPKSLibraryIndexer(core: core).refresh(source)
        XCTAssertEqual(summary.scannedFiles, 0)
        let hits = try await core.search("Confidential", source: source.id)
        XCTAssertTrue(hits.isEmpty)
    }

    func testIncompleteEnumerationDoesNotPurgePreviouslyIndexedDocuments() async throws {
        guard geteuid() != 0 else { throw XCTSkip("Requires a non-root user") }
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Scan-Safety-\(UUID().uuidString)", isDirectory: true)
        let restricted = base.appendingPathComponent("Restricted", isDirectory: true)
        try FileManager.default.createDirectory(
            at: restricted, withIntermediateDirectories: true
        )
        defer {
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o700], ofItemAtPath: restricted.path
            )
            try? FileManager.default.removeItem(at: base)
        }
        try "# Secret\nPreviously indexed content.".write(
            to: restricted.appendingPathComponent("Secret.md"),
            atomically: true, encoding: .utf8
        )
        let suite = "EmbeddedPKSScan-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let registry = EmbeddedPKSLibrarySourceRegistry(suiteName: suite)
        let source = try await registry.add(folder: base, excludingWorkspace: nil)
        let core = try EmbeddedPKSCore(
            databaseURL: base.appendingPathComponent("Index/knowledge.db")
        )
        let indexer = EmbeddedPKSLibraryIndexer(core: core)
        let initial = try await indexer.refresh(source)
        XCTAssertEqual(initial.indexedContentFiles, 1)

        try FileManager.default.setAttributes(
            [.posixPermissions: 0], ofItemAtPath: restricted.path
        )
        do {
            _ = try await indexer.refresh(source)
            XCTFail("Incomplete enumeration must not finalize missing entries")
        } catch EmbeddedPKSLibraryError.enumerationFailed {
            // Expected: previous indexed files must remain searchable.
        }
        let preserved = try await core.search("Secret", mode: "metadata", source: source.id)
        XCTAssertEqual(preserved.first?.title, "Secret.md")
    }

    func testUnreadableTextPreservesPreviouslyIndexedBodyAndAllowsRecovery() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Decode-Safety-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Library", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let note = root.appendingPathComponent("Note.md")
        try "# Notes\nReliable indexed passage.".write(to: note, atomically: true, encoding: .utf8)
        let suite = "EmbeddedPKSDecode-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let registry = EmbeddedPKSLibrarySourceRegistry(suiteName: suite)
        let source = try await registry.add(folder: root, excludingWorkspace: nil)
        let core = try EmbeddedPKSCore(
            databaseURL: base.appendingPathComponent("Index/knowledge.db")
        )
        let indexer = EmbeddedPKSLibraryIndexer(core: core)
        let firstScan = try await indexer.refresh(source)
        XCTAssertEqual(firstScan.indexedContentFiles, 1)

        // A failed content read must not replace indexed chunks with metadata-only.
        try Data([0xFF, 0xFE, 0xFD]).write(to: note, options: .atomic)
        do {
            _ = try await indexer.refresh(source)
            XCTFail("A failed text read must not finalize a partial source scan")
        } catch EmbeddedPKSLibraryError.enumerationFailed {
            // Previously indexed content stays searchable.
        }
        let preserved = try await core.search("Reliable", mode: "fts", source: source.id)
        XCTAssertEqual(preserved.first?.title, "Note.md")

        try "# Notes\nUpdated indexed passage.".write(
            to: note, atomically: true, encoding: .utf8
        )
        let recoveryScan = try await indexer.refresh(source)
        XCTAssertEqual(recoveryScan.indexedContentFiles, 1)
        let refreshed = try await core.search("Updated", mode: "fts", source: source.id)
        XCTAssertEqual(refreshed.first?.title, "Note.md")
    }

    func testDatalessPlaceholdersAreDeferredWithoutReadingOrPurgingExistingIndex() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Dataless-Index-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Library", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let note = root.appendingPathComponent("Note.md")
        let cloudOnly = root.appendingPathComponent("CloudOnly.md")
        try "# Notes\nPreviously searchable passage.".write(
            to: note, atomically: true, encoding: .utf8
        )

        let suite = "EmbeddedPKSDataless-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let registry = EmbeddedPKSLibrarySourceRegistry(suiteName: suite)
        let source = try await registry.add(folder: root, excludingWorkspace: nil)
        let core = try EmbeddedPKSCore(
            databaseURL: base.appendingPathComponent("Index/knowledge.db")
        )
        let initial = try await EmbeddedPKSLibraryIndexer(core: core).refresh(source)
        XCTAssertEqual(initial.indexedContentFiles, 1)

        // Simulate File Provider replacing local bytes with a cloud-only placeholder.
        try "# Notes\nReplacement passage must stay deferred.".write(
            to: note, atomically: true, encoding: .utf8
        )
        try "# Cloud\nNew cloud-only document.".write(
            to: cloudOnly, atomically: true, encoding: .utf8
        )
        let deferredPaths = Set([note.path, cloudOnly.path])
        let indexer = EmbeddedPKSLibraryIndexer(core: core, isDataless: { url in
            deferredPaths.contains(url.standardizedFileURL.path)
        })
        let summary = try await indexer.refresh(source)

        XCTAssertEqual(summary.scannedFiles, 2)
        XCTAssertEqual(summary.deferredFiles, 2)
        XCTAssertEqual(summary.indexedContentFiles, 0)
        XCTAssertEqual(summary.metadataOnlyFiles, 0)
        XCTAssertEqual(summary.deletedDocuments, 0)

        let preserved = try await core.search("Previously searchable", mode: "fts", source: source.id)
        XCTAssertEqual(preserved.first?.uri, note.path)
        let replacement = try await core.search("Replacement passage", mode: "fts", source: source.id)
        XCTAssertTrue(replacement.isEmpty)
        let newDocument = try await core.search("New cloud-only", mode: "fts", source: source.id)
        XCTAssertTrue(newDocument.isEmpty)
    }

    func testDatalessRootDoesNotEnumerateOrFinalizeExistingIndex() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Dataless-Root-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Library", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let note = root.appendingPathComponent("Note.md")
        try "# Notes\nRoot placeholder safety.".write(to: note, atomically: true, encoding: .utf8)

        let suite = "EmbeddedPKSDatalessRoot-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let registry = EmbeddedPKSLibrarySourceRegistry(suiteName: suite)
        let source = try await registry.add(folder: root, excludingWorkspace: nil)
        let core = try EmbeddedPKSCore(
            databaseURL: base.appendingPathComponent("Index/knowledge.db")
        )
        _ = try await EmbeddedPKSLibraryIndexer(core: core).refresh(source)

        let indexer = EmbeddedPKSLibraryIndexer(core: core, isDataless: { url in
            url.standardizedFileURL == root.standardizedFileURL
        })
        do {
            _ = try await indexer.refresh(source)
            XCTFail("A dataless library root must not be enumerated or finalized")
        } catch EmbeddedPKSLibraryError.datalessPlaceholder {
            // Expected: prior rows remain searchable until the user downloads the root.
        }
        let preserved = try await core.search("Root placeholder", mode: "fts", source: source.id)
        XCTAssertEqual(preserved.first?.uri, note.path)
    }

    func testDatalessSubdirectoryAbortsRefreshWithoutPurgingIndexedChildren() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Dataless-Subdirectory-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Library", isDirectory: true)
        let cloudFolder = root.appendingPathComponent("CloudFolder", isDirectory: true)
        try FileManager.default.createDirectory(at: cloudFolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let note = cloudFolder.appendingPathComponent("Note.md")
        try "# Notes\nPreviously searchable nested content.".write(
            to: note, atomically: true, encoding: .utf8
        )

        let suite = "EmbeddedPKSDatalessSubdirectory-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let registry = EmbeddedPKSLibrarySourceRegistry(suiteName: suite)
        let source = try await registry.add(folder: root, excludingWorkspace: nil)
        let core = try EmbeddedPKSCore(
            databaseURL: base.appendingPathComponent("Index/knowledge.db")
        )
        _ = try await EmbeddedPKSLibraryIndexer(core: core).refresh(source)

        try "# Notes\nReplacement must remain deferred.".write(
            to: note, atomically: true, encoding: .utf8
        )
        let indexer = EmbeddedPKSLibraryIndexer(core: core, isDataless: { url in
            url.standardizedFileURL == cloudFolder.standardizedFileURL
        })
        do {
            _ = try await indexer.refresh(source)
            XCTFail("A dataless subdirectory must stop traversal and source finalization")
        } catch EmbeddedPKSLibraryError.datalessPlaceholder {
            // Expected: do not enumerate the folder or delete its old indexed children.
        }

        let preserved = try await core.search("Previously searchable nested", mode: "fts", source: source.id)
        XCTAssertEqual(preserved.first?.uri, note.path)
        let replacement = try await core.search("Replacement must remain", mode: "fts", source: source.id)
        XCTAssertTrue(replacement.isEmpty)
    }

    func testRegistryAndIndexerPersistGrantAndBuildOfflineIndex() async throws {
        let suite = "EmbeddedPKSLibraryTests-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Library-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        try "# Alpha\nOffline library phrase".write(
            to: root.appendingPathComponent("Alpha.md"),
            atomically: true,
            encoding: .utf8
        )
        try Data("%PDF-1.4 test".utf8).write(to: root.appendingPathComponent("Manual.pdf"))

        let registry = EmbeddedPKSLibrarySourceRegistry(suiteName: suite)
        let source = try await registry.add(folder: root, excludingWorkspace: nil)
        let persistedSources = await registry.sources()
        XCTAssertEqual(persistedSources.count, 1)
        XCTAssertEqual(try EmbeddedPKSLibrarySourceRegistry.resolve(source).path, root.path)

        let database = root.appendingPathComponent("Index/knowledge.db")
        let core = try EmbeddedPKSCore(databaseURL: database)
        let indexer = EmbeddedPKSLibraryIndexer(core: core)
        let summary = try await indexer.refresh(source)
        XCTAssertEqual(summary.scannedFiles, 2)
        XCTAssertEqual(summary.indexedContentFiles, 1)
        XCTAssertEqual(summary.metadataOnlyFiles, 1)

        let contentHits = try await core.search("Offline library", source: source.id)
        XCTAssertTrue(contentHits.contains { $0.title == "Alpha.md" })
        let pdfHits = try await core.search("Manual PDF", mode: "metadata", source: source.id)
        XCTAssertEqual(pdfHits.first?.title, "Manual.pdf")

        try FileManager.default.removeItem(at: root.appendingPathComponent("Alpha.md"))
        let refreshed = try await indexer.refresh(source)
        XCTAssertEqual(refreshed.deletedDocuments, 1)
        let deletedHits = try await core.search("Alpha", mode: "metadata", source: source.id)
        XCTAssertTrue(deletedHits.isEmpty)
    }

    func testReconcilerRespectsCooldownAndDetectsExternalChanges() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Reconciler-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Vault", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        try "# Note\nInitial reconciler text.".write(
            to: root.appendingPathComponent("Alpha.md"), atomically: true, encoding: .utf8
        )

        let suite = "Leafspan-Reconciler-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let registry = EmbeddedPKSLibrarySourceRegistry(suiteName: suite)
        _ = try await registry.add(folder: root, excludingWorkspace: nil)

        let core = try EmbeddedPKSCore(databaseURL: base.appendingPathComponent("Index/knowledge.db"))
        let reconciler = EmbeddedPKSLibraryReconciler(
            registry: registry,
            core: core,
            cooldown: 600
        )

        let first = await reconciler.reconcileIfNeeded()
        XCTAssertEqual(first?.scannedFiles, 1)
        let hits1 = try await core.search("Initial reconciler")
        XCTAssertEqual(hits1.count, 1)

        try "# Note\nExternal update added.".write(
            to: root.appendingPathComponent("Beta.md"), atomically: true, encoding: .utf8
        )
        let skipped = await reconciler.reconcileIfNeeded()
        XCTAssertNil(skipped)

        let forced = await reconciler.reconcileIfNeeded(force: true)
        XCTAssertEqual(forced?.scannedFiles, 2)
        let hits2 = try await core.search("External update")
        XCTAssertEqual(hits2.count, 1)
    }

    func testIndexerFastPathSkipsUnchangedFilesAndReindexesModifiedFiles() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-FastPath-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Vault", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let fileA = root.appendingPathComponent("A.md")
        let fileB = root.appendingPathComponent("B.md")
        try "# A\nInitial alpha".write(to: fileA, atomically: true, encoding: .utf8)
        try "# B\nInitial beta".write(to: fileB, atomically: true, encoding: .utf8)

        let suite = "Leafspan-FastPath-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let registry = EmbeddedPKSLibrarySourceRegistry(suiteName: suite)
        let source = try await registry.add(folder: root, excludingWorkspace: nil)
        let core = try EmbeddedPKSCore(databaseURL: base.appendingPathComponent("Index/knowledge.db"))
        let indexer = EmbeddedPKSLibraryIndexer(core: core)

        let first = try await indexer.refresh(source)
        XCTAssertEqual(first.scannedFiles, 2)
        XCTAssertEqual(first.skippedUnchangedFiles, 0)

        let second = try await indexer.refresh(source)
        XCTAssertEqual(second.scannedFiles, 2)
        XCTAssertEqual(second.skippedUnchangedFiles, 2)

        try "# A\nUpdated fastpath token".write(to: fileA, atomically: true, encoding: .utf8)
        let third = try await indexer.refresh(source)
        XCTAssertEqual(third.scannedFiles, 2)
        XCTAssertEqual(third.skippedUnchangedFiles, 1)
        let hits = try await core.search("Updated fastpath token", source: source.id)
        XCTAssertEqual(hits.count, 1)
    }

    func testReconcileSourceRefreshesSingleRegisteredSourceAndIgnoresRemovedSource() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-ReconcileSource-\(UUID().uuidString)", isDirectory: true)
        let rootA = base.appendingPathComponent("VaultA", isDirectory: true)
        let rootB = base.appendingPathComponent("VaultB", isDirectory: true)
        try FileManager.default.createDirectory(at: rootA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: rootB, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        try "# A\nAlpha source".write(to: rootA.appendingPathComponent("A.md"), atomically: true, encoding: .utf8)
        try "# B\nBeta source".write(to: rootB.appendingPathComponent("B.md"), atomically: true, encoding: .utf8)

        let suite = "Leafspan-ReconcileSource-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let registry = EmbeddedPKSLibrarySourceRegistry(suiteName: suite)
        let srcA = try await registry.add(folder: rootA, excludingWorkspace: nil)
        let srcB = try await registry.add(folder: rootB, excludingWorkspace: nil)

        let core = try EmbeddedPKSCore(databaseURL: base.appendingPathComponent("Index/knowledge.db"))
        let reconciler = EmbeddedPKSLibraryReconciler(registry: registry, core: core, cooldown: 600)

        let summaryA = await reconciler.reconcileSource(id: srcA.id)
        XCTAssertEqual(summaryA?.scannedFiles, 1)
        let hitsA = try await core.search("Alpha source")
        let hitsB = try await core.search("Beta source")
        XCTAssertEqual(hitsA.count, 1)
        XCTAssertTrue(hitsB.isEmpty)

        try await registry.remove(id: srcB.id)
        let removedSummary = await reconciler.reconcileSource(id: srcB.id)
        XCTAssertNil(removedSummary)
    }

    func testIndexerDetectsAtomicReplacementWithSameSizeAndModificationDate() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-InodeFastPath-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Vault", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let noteURL = root.appendingPathComponent("SameStamp.md")
        let fixedDate = Date(timeIntervalSince1970: 1_760_000_000)
        try "alpha token 1111".write(to: noteURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: fixedDate], ofItemAtPath: noteURL.path)

        let suite = "Leafspan-InodeFastPath-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let registry = EmbeddedPKSLibrarySourceRegistry(suiteName: suite)
        let source = try await registry.add(folder: root, excludingWorkspace: nil)
        let core = try EmbeddedPKSCore(databaseURL: base.appendingPathComponent("Index/knowledge.db"))
        let indexer = EmbeddedPKSLibraryIndexer(core: core)

        let first = try await indexer.refresh(source)
        XCTAssertEqual(first.scannedFiles, 1)
        XCTAssertEqual(first.skippedUnchangedFiles, 0)

        let replacementURL = base.appendingPathComponent("Replacement.md")
        try "omega token 2222".write(to: replacementURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: fixedDate], ofItemAtPath: replacementURL.path)
        _ = try FileManager.default.replaceItemAt(noteURL, withItemAt: replacementURL)
        try FileManager.default.setAttributes([.modificationDate: fixedDate], ofItemAtPath: noteURL.path)

        let second = try await indexer.refresh(source)
        XCTAssertEqual(second.scannedFiles, 1)
        XCTAssertEqual(second.skippedUnchangedFiles, 0)
        let hits = try await core.search("omega token 2222", source: source.id)
        XCTAssertEqual(hits.count, 1)
    }

    func testReconcilerReusesIndexerFastPathAcrossConsecutiveReconciles() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-ReconcilerFastPath-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Vault", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        try "# One\nPersistent stamp body".write(
            to: root.appendingPathComponent("One.md"), atomically: true, encoding: .utf8
        )

        let suite = "Leafspan-ReconcilerFastPath-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let registry = EmbeddedPKSLibrarySourceRegistry(suiteName: suite)
        let source = try await registry.add(folder: root, excludingWorkspace: nil)
        let core = try EmbeddedPKSCore(databaseURL: base.appendingPathComponent("Index/knowledge.db"))
        let reconciler = EmbeddedPKSLibraryReconciler(registry: registry, core: core, cooldown: 600)

        let first = await reconciler.reconcileIfNeeded(force: true)
        XCTAssertEqual(first?.scannedFiles, 1)
        XCTAssertEqual(first?.skippedUnchangedFiles, 0)

        let second = await reconciler.reconcileSource(id: source.id)
        XCTAssertEqual(second?.scannedFiles, 1)
        XCTAssertEqual(second?.skippedUnchangedFiles, 1)

        await reconciler.invalidateSource(id: source.id)
        let third = await reconciler.reconcileSource(id: source.id)
        XCTAssertEqual(third?.scannedFiles, 1)
        XCTAssertEqual(third?.skippedUnchangedFiles, 0)
    }

    func testIndexerFencesOutRemovedSourceBeforeWritingOrFinalizing() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-FenceRemoved-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Vault", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        try "# Ghost\nMust never be resurrected".write(
            to: root.appendingPathComponent("Ghost.md"), atomically: true, encoding: .utf8
        )

        let suite = "Leafspan-FenceRemoved-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let registry = EmbeddedPKSLibrarySourceRegistry(suiteName: suite)
        let source = try await registry.add(folder: root, excludingWorkspace: nil)
        let core = try EmbeddedPKSCore(databaseURL: base.appendingPathComponent("Index/knowledge.db"))
        let indexer = EmbeddedPKSLibraryIndexer(core: core)

        var didCancel = false
        do {
            _ = try await indexer.refresh(source, shouldContinue: { false })
            XCTFail("Expected fenced refresh to cancel before indexing")
        } catch is CancellationError {
            didCancel = true
        }
        XCTAssertTrue(didCancel)

        let hits = try await core.search("Must never be resurrected", source: source.id)
        XCTAssertTrue(hits.isEmpty)
    }

    func testPendingPurgePersistsAcrossRegistryAndDrainsDuringReconcile() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-PendingPurge-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Vault", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        try "# Orphan\nPersisted removal intent token".write(
            to: root.appendingPathComponent("Orphan.md"), atomically: true, encoding: .utf8
        )

        let suite = "Leafspan-PendingPurge-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let registry = EmbeddedPKSLibrarySourceRegistry(suiteName: suite)
        let source = try await registry.add(folder: root, excludingWorkspace: nil)
        let core = try EmbeddedPKSCore(databaseURL: base.appendingPathComponent("Index/knowledge.db"))
        let reconciler = EmbeddedPKSLibraryReconciler(registry: registry, core: core, cooldown: 600)

        let indexed = await reconciler.reconcileIfNeeded(force: true)
        XCTAssertEqual(indexed?.scannedFiles, 1)
        let beforeHits = try await core.search("Persisted removal intent token", source: source.id)
        XCTAssertEqual(beforeHits.count, 1)

        await registry.markPendingPurge(id: source.id)
        let pendingBefore = await registry.pendingPurgeSourceIDs()
        XCTAssertEqual(pendingBefore, [source.id])

        let drainedSummary = await reconciler.reconcileIfNeeded()
        XCTAssertNotNil(drainedSummary)
        let pendingAfter = await registry.pendingPurgeSourceIDs()
        XCTAssertTrue(pendingAfter.isEmpty)
        let remainingSources = await registry.sources()
        XCTAssertTrue(remainingSources.isEmpty)
        let afterHits = try await core.search("Persisted removal intent token", source: source.id)
        XCTAssertTrue(afterHits.isEmpty)
    }

    func testPendingPurgeFencesOutSingleSourceReconcile() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-PendingFence-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Vault", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        try "# Pending\nShould not reconcile while marked".write(
            to: root.appendingPathComponent("Pending.md"), atomically: true, encoding: .utf8
        )

        let suite = "Leafspan-PendingFence-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let registry = EmbeddedPKSLibrarySourceRegistry(suiteName: suite)
        let source = try await registry.add(folder: root, excludingWorkspace: nil)
        let core = try EmbeddedPKSCore(databaseURL: base.appendingPathComponent("Index/knowledge.db"))
        let reconciler = EmbeddedPKSLibraryReconciler(registry: registry, core: core, cooldown: 600)

        await registry.markPendingPurge(id: source.id)
        let skipped = await reconciler.reconcileSource(id: source.id)
        XCTAssertNil(skipped)
        let hits = try await core.search("Should not reconcile while marked", source: source.id)
        XCTAssertTrue(hits.isEmpty)
    }

    func testReaddingFolderWithPendingPurgeAllocatesFreshSourceID() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-ReaddPending-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Vault", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let suite = "Leafspan-ReaddPending-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let registry = EmbeddedPKSLibrarySourceRegistry(suiteName: suite)
        let original = try await registry.add(folder: root, excludingWorkspace: nil)
        await registry.markPendingPurge(id: original.id)

        let readded = try await registry.add(folder: root, excludingWorkspace: nil)
        XCTAssertNotEqual(readded.id, original.id)
        let pending = await registry.pendingPurgeSourceIDs()
        XCTAssertEqual(pending, [original.id])
    }

    func testIndexerDecodesUTF16BOMAndNormalizesCRLFInLibraryFolder() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Encoding-Index-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Library", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let leNote = root.appendingPathComponent("WindowsLE.md")
        let beText = root.appendingPathComponent("ArchiveBE.txt")
        let bomNote = root.appendingPathComponent("BomHeader.md")
        let plainNote = root.appendingPathComponent("PlainUTF8.md")

        try LeafspanTextEncodingPolicy.encode(
            "# LE Heading\nUniqueTokenUTF16LE line two",
            preservingLineEnding: .crlf,
            encoding: .utf16LittleEndian
        ).write(to: leNote, options: .atomic)
        try LeafspanTextEncodingPolicy.encode(
            "BE Title\nUniqueTokenUTF16BE second line",
            preservingLineEnding: .crlf,
            encoding: .utf16BigEndian
        ).write(to: beText, options: .atomic)
        try LeafspanTextEncodingPolicy.encode(
            "UniqueTokenBOMStart\nBody line",
            preservingLineEnding: .crlf,
            encoding: .utf8BOM
        ).write(to: bomNote, options: .atomic)
        try "# Plain\nUniqueTokenPlainUTF8 body".write(to: plainNote, atomically: true, encoding: .utf8)

        let suite = "EmbeddedPKSEncoding-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let registry = EmbeddedPKSLibrarySourceRegistry(suiteName: suite)
        let source = try await registry.add(folder: root, excludingWorkspace: nil)
        let core = try EmbeddedPKSCore(databaseURL: base.appendingPathComponent("Index/knowledge.db"))
        let indexer = EmbeddedPKSLibraryIndexer(core: core)

        let summary = try await indexer.refresh(source)
        XCTAssertEqual(summary.scannedFiles, 4)
        XCTAssertEqual(summary.indexedContentFiles, 4)
        XCTAssertEqual(summary.metadataOnlyFiles, 0)

        let leHits = try await core.search("UniqueTokenUTF16LE", mode: "fts", source: source.id)
        XCTAssertEqual(leHits.map(\.title), ["WindowsLE.md"])
        XCTAssertFalse(leHits.first?.snippet?.contains("\r") ?? false)

        let beHits = try await core.search("UniqueTokenUTF16BE", mode: "fts", source: source.id)
        XCTAssertEqual(beHits.map(\.title), ["ArchiveBE.txt"])
        XCTAssertFalse(beHits.first?.snippet?.contains("\r") ?? false)

        let bomHits = try await core.search("UniqueTokenBOMStart", mode: "fts", source: source.id)
        XCTAssertEqual(bomHits.map(\.title), ["BomHeader.md"])
        XCTAssertFalse(bomHits.first?.snippet?.contains("\u{FEFF}") ?? false)

        let plainHits = try await core.search("UniqueTokenPlainUTF8", mode: "fts", source: source.id)
        XCTAssertEqual(plainHits.map(\.title), ["PlainUTF8.md"])
    }
#endif
}
