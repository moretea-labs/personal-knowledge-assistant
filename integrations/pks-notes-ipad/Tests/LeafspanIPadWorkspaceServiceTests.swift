import Foundation
import XCTest
@testable import Leafspan
@testable import LeafspanShared

final class LeafspanIPadWorkspaceServiceTests: XCTestCase {
    private func makeTempWorkspace() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-ipad-workspace-svc-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: dir)
        }
        return dir
    }

    func testDocumentTreeSummarizeInsertReplaceRemoveAndFind() throws {
        let root = try makeTempWorkspace()
        let folderURL = root.appendingPathComponent("Notes", isDirectory: true)
        let childURL = folderURL.appendingPathComponent("Alpha.md")
        let pdfURL = root.appendingPathComponent("Spec.pdf")
        let imgURL = root.appendingPathComponent("Diagram.png")
        let mindMapURL = root.appendingPathComponent("Map.mindnode")
        let inkURL = root.appendingPathComponent("Sketch.leafnote")

        let childDoc = LeafspanDocument(url: childURL, kind: .markdown, modifiedAt: Date(timeIntervalSince1970: 100))
        let folderDoc = LeafspanDocument(url: folderURL, kind: .folder, children: [childDoc])
        let pdfDoc = LeafspanDocument(url: pdfURL, kind: .pdf)
        let imgDoc = LeafspanDocument(url: imgURL, kind: .image)
        let mindMapDoc = LeafspanDocument(url: mindMapURL, kind: .mindMap)
        let inkDoc = LeafspanDocument(url: inkURL, kind: .handwritten)

        let summary = IPadWorkspaceDocumentTree.summarize([folderDoc, pdfDoc, imgDoc, mindMapDoc, inkDoc])
        XCTAssertEqual(summary.stats, IPadWorkspaceStats(notes: 2, pdfs: 1, mindMaps: 1, images: 1))
        XCTAssertEqual(summary.counts, IPadWorkspaceSectionCounts(all: 5, markdown: 1, handwritten: 1, pdfs: 1, mindMaps: 1))
        XCTAssertEqual(summary.folders.map(\.id), [folderDoc.id])
        XCTAssertNotNil(IPadWorkspaceDocumentTree.findDocument(path: childDoc.id, in: summary.scanned))

        // Insert into existing folder
        let betaURL = folderURL.appendingPathComponent("Beta.md")
        let betaDoc = LeafspanDocument(url: betaURL, kind: .markdown)
        let afterInsert = try XCTUnwrap(
            IPadWorkspaceDocumentTree.applyingInsert(betaDoc, into: summary.scanned, root: root)
        )
        XCTAssertNotNil(IPadWorkspaceDocumentTree.findDocument(path: betaDoc.id, in: afterInsert))

        // Insert into newly created first-level folder synthesizes folder node
        let newDirDoc = LeafspanDocument(
            url: root.appendingPathComponent("FreshFolder", isDirectory: true).appendingPathComponent("One.md"),
            kind: .markdown
        )
        let afterNewFolderInsert = try XCTUnwrap(
            IPadWorkspaceDocumentTree.applyingInsert(newDirDoc, into: afterInsert, root: root)
        )
        XCTAssertNotNil(IPadWorkspaceDocumentTree.findDocument(path: newDirDoc.id, in: afterNewFolderInsert))

        // Deep nested missing folder returns nil so caller performs full refresh
        let deepDoc = LeafspanDocument(
            url: root.appendingPathComponent("MissingA/MissingB/Deep.md"),
            kind: .markdown
        )
        XCTAssertNil(IPadWorkspaceDocumentTree.applyingInsert(deepDoc, into: afterNewFolderInsert, root: root))

        // Replace moves document cleanly across folders
        let movedBeta = LeafspanDocument(url: root.appendingPathComponent("BetaRenamed.md"), kind: .markdown)
        let afterReplace = try XCTUnwrap(
            IPadWorkspaceDocumentTree.applyingReplace(old: betaDoc, with: movedBeta, in: afterNewFolderInsert, root: root)
        )
        XCTAssertNil(IPadWorkspaceDocumentTree.findDocument(path: betaDoc.id, in: afterReplace))
        XCTAssertNotNil(IPadWorkspaceDocumentTree.findDocument(path: movedBeta.id, in: afterReplace))

        // Remove prunes from nested folder
        let afterRemove = IPadWorkspaceDocumentTree.removing(id: childDoc.id, from: afterReplace)
        XCTAssertNil(IPadWorkspaceDocumentTree.findDocument(path: childDoc.id, in: afterRemove))
    }

    func testRelocationHelperRebasesTabsRecentsAndFavorites() throws {
        let root = try makeTempWorkspace()
        let oldFolder = root.appendingPathComponent("OldDir", isDirectory: true)
        let newFolder = root.appendingPathComponent("NewDir", isDirectory: true)
        let oldNote = oldFolder.appendingPathComponent("Plan.md").standardizedFileURL
        let otherNote = root.appendingPathComponent("Keep.md").standardizedFileURL

        let tabs = [
            LeafspanDocument(url: oldNote, kind: .markdown),
            LeafspanDocument(url: otherNote, kind: .markdown)
        ]
        let recents = [oldNote.path, otherNote.path]
        let favorites: Set<String> = ["OldDir/Plan.md", "Keep.md"]

        let locatorFn: (URL) -> String? = { url in
            LeafspanWorkspacePathUtilities.relativeLocator(for: url, in: root)
        }

        let moved = IPadWorkspaceRelocationHelper.reconcileLocationCollections(
            oldURL: oldFolder,
            newURL: newFolder,
            openTabs: tabs,
            recentPaths: recents,
            favoriteLocators: favorites,
            relativeLocator: locatorFn
        )
        let expectedMovedNote = newFolder.appendingPathComponent("Plan.md").standardizedFileURL
        XCTAssertEqual(moved.openTabs.map { $0.url.standardizedFileURL.path }, [expectedMovedNote.path, otherNote.path])
        XCTAssertEqual(moved.recentPaths, [expectedMovedNote.path, otherNote.path])
        XCTAssertEqual(moved.favoriteLocators, Set(["NewDir/Plan.md", "Keep.md"]))

        let deleted = IPadWorkspaceRelocationHelper.reconcileLocationCollections(
            oldURL: oldFolder,
            newURL: nil,
            openTabs: tabs,
            recentPaths: recents,
            favoriteLocators: favorites,
            relativeLocator: locatorFn
        )
        XCTAssertEqual(deleted.openTabs.map { $0.url.standardizedFileURL.path }, [otherNote.path])
        XCTAssertEqual(deleted.recentPaths, [otherNote.path])
        XCTAssertEqual(deleted.favoriteLocators, Set(["Keep.md"]))
    }

    @MainActor
    func testDocumentFactoryGuardsUnsupportedImportAndSanitizesMindMap() throws {
        let root = try makeTempWorkspace()
        let unsupportedURL = root.appendingPathComponent("archive.zip")
        try Data("zip".utf8).write(to: unsupportedURL)

        XCTAssertThrowsError(
            try IPadWorkspaceDocumentFactory.importDocument(from: unsupportedURL, into: root, workspaceRoot: root)
        ) { error in
            XCTAssertEqual(error as? IPadWorkspaceFactoryError, .unsupportedDocumentType)
        }

        let mindMap = try IPadWorkspaceDocumentFactory.createMindMap(title: "..", in: root)
        XCTAssertEqual(mindMap.url.deletingLastPathComponent().standardizedFileURL, root.standardizedFileURL)
        XCTAssertEqual(mindMap.url.pathExtension, "md")
        let content = try String(contentsOf: mindMap.url, encoding: .utf8)
        XCTAssertFalse(content.hasPrefix("# .."))
    }

    @MainActor
    func testUpdateSearchIgnoresStaleResultsAfterWorkspaceSwitch() async throws {
        let rootA = try makeTempWorkspace()
        let rootB = try makeTempWorkspace()
        try "# Alpha unique keyword\n".write(
            to: rootA.appendingPathComponent("Alpha.md"),
            atomically: true,
            encoding: .utf8
        )
        try "# Beta note\n".write(
            to: rootB.appendingPathComponent("Beta.md"),
            atomically: true,
            encoding: .utf8
        )

        let coordinator = IPadWorkspaceCoordinator()
        coordinator.openWorkspaceForUITest(rootA)
        try await Task.sleep(for: .milliseconds(250))

        coordinator.updateSearch("Alpha")
        coordinator.openWorkspaceForUITest(rootB)
        try await Task.sleep(for: .milliseconds(450))

        XCTAssertEqual(coordinator.root?.standardizedFileURL, rootB.standardizedFileURL)
        XCTAssertTrue(coordinator.searchQuery.isEmpty)
        XCTAssertTrue(coordinator.searchResult.hits.isEmpty)
        coordinator.releaseAccess()
    }

    @MainActor
    func testPerformVersionRestoreInvalidatesCachePostsNotificationAndCreatesSafetySnapshot() async throws {
        let root = try makeTempWorkspace()
        let noteURL = root.appendingPathComponent("HistoryNote.md").standardizedFileURL
        try "v1 original content\n".write(to: noteURL, atomically: true, encoding: .utf8)

        let snapshot = try XCTUnwrap(
            LeafspanDocumentVersionHistory.recordSnapshot(
                for: noteURL,
                workspaceRoot: root,
                label: "Manual Snapshot"
            )
        )
        XCTAssertEqual(snapshot.label, "Manual Snapshot")

        try "v2 edited content\n".write(to: noteURL, atomically: true, encoding: .utf8)
        let staleState = LeafspanMarkdownDocumentState(
            draft: "v2 edited content\n",
            baseline: "v2 edited content\n"
        )
        IPadMarkdownMemoryCache.shared.store(staleState, for: noteURL)
        XCTAssertNotNil(IPadMarkdownMemoryCache.shared.cachedFast(for: noteURL))

        var notifiedURLs: [URL] = []
        let observer = NotificationCenter.default.addObserver(
            forName: .leafspanDocumentDidRestore,
            object: nil,
            queue: .main
        ) { notification in
            if let url = notification.object as? URL {
                notifiedURLs.append(url.standardizedFileURL)
            }
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        let document = LeafspanDocument(url: noteURL, kind: .markdown)
        let result = try await IPadWorkspaceSaveLifecycle.performVersionRestore(
            snapshot,
            for: document,
            workspaceRoot: root
        )

        XCTAssertEqual(try String(contentsOf: noteURL, encoding: .utf8), "v1 original content\n")
        XCTAssertEqual(result.safetySnapshot?.label, "Before Restore")
        XCTAssertNil(IPadMarkdownMemoryCache.shared.cachedFast(for: noteURL))
        XCTAssertEqual(notifiedURLs, [noteURL])
    }

    @MainActor
    func testPerformManualVersionSnapshotFlushesDirtyMarkdownBeforeRecording() async throws {
        let root = try makeTempWorkspace()
        let noteURL = root.appendingPathComponent("ManualSnapshotNote.md").standardizedFileURL
        let initialText = "Initial disk line\n"
        try initialText.write(to: noteURL, atomically: true, encoding: .utf8)
        let initialState = try IPadCoordinatedFileReader.loadMarkdown(from: noteURL)
        var dirtyState = initialState
        dirtyState.updateDraft("Initial disk line\nUnsaved buffered edit\n")
        XCTAssertTrue(dirtyState.isDirty)

        let flushObserver = NotificationCenter.default.addObserver(
            forName: .leafspanDocumentFlushPendingEdits,
            object: nil,
            queue: .main
        ) { notification in
            guard let target = notification.object as? URL,
                  target.standardizedFileURL.path == noteURL.path else {
                return
            }
            IPadMarkdownSaveCoordinator.shared.enqueueSave(dirtyState, for: noteURL)
        }
        defer { NotificationCenter.default.removeObserver(flushObserver) }

        let document = LeafspanDocument(url: noteURL, kind: .markdown)
        let entry = try await IPadWorkspaceSaveLifecycle.performManualVersionSnapshot(
            for: document,
            workspaceRoot: root
        )

        let unwrapped = try XCTUnwrap(entry)
        let snapData = try LeafspanDocumentVersionHistory.readVersionData(unwrapped, workspaceRoot: root)
        XCTAssertEqual(String(data: snapData, encoding: .utf8), "Initial disk line\nUnsaved buffered edit\n")
        XCTAssertEqual(
            try String(contentsOf: noteURL, encoding: .utf8),
            "Initial disk line\nUnsaved buffered edit\n"
        )
    }

    @MainActor
    func testFlushPendingEditsAndWaitWaitsForInFlightHandwrittenWrites() async throws {
        let root = try makeTempWorkspace()
        let noteURL = root.appendingPathComponent("HandwrittenFlush.leafnote", isDirectory: true).standardizedFileURL
        let store = LeafspanInkPackageStore(rootURL: noteURL)
        let pageID = LeafspanInkPageID(rawValue: "page-1")
        let layer = LeafspanInkLayerDescriptor(id: LeafspanInkLayerID(rawValue: "layer-page-1"), pageID: pageID)
        let descriptor = LeafspanInkDocumentDescriptor(
            paperPreset: .a4,
            orientation: .portrait,
            paperTemplate: .blank,
            pages: [LeafspanInkPageDescriptor(id: pageID, coordinateSpace: LeafspanInkCoordinateSpace(canvasSize: LeafspanInkCanvasSize(width: 400, height: 400)))],
            layers: [layer]
        )
        try await store.saveDocument(descriptor)

        var flushedURLs: [URL] = []
        let observer = NotificationCenter.default.addObserver(
            forName: .leafspanDocumentFlushPendingEdits,
            object: nil,
            queue: .main
        ) { notification in
            guard let target = notification.object as? URL,
                  target.standardizedFileURL.path == noteURL.path else {
                return
            }
            flushedURLs.append(target.standardizedFileURL)
            IPadInkPackageSaveCoordinator.shared.enqueueWrite(for: noteURL) { resolvedURL in
                try await Task.sleep(for: .milliseconds(50))
                try await LeafspanInkPackageStore(rootURL: resolvedURL).savePayload(Data("flushed-ink".utf8), for: layer)
            }
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        let doc = LeafspanDocument(url: noteURL, kind: .handwritten)
        await IPadWorkspaceSaveLifecycle.flushPendingEditsAndWait(for: doc)

        XCTAssertEqual(flushedURLs, [noteURL])
        let loaded = try await store.loadPayload(for: layer)
        XCTAssertEqual(String(data: try XCTUnwrap(loaded), encoding: .utf8), "flushed-ink")
    }

    @MainActor
    func testTrashLifecycleUpdatesTrashedItemCountAndTrashRevision() async throws {
        let root = try makeTempWorkspace()
        let firstURL = root.appendingPathComponent("Alpha.md")
        let secondURL = root.appendingPathComponent("Beta.md")
        try "alpha\n".write(to: firstURL, atomically: true, encoding: .utf8)
        try "beta\n".write(to: secondURL, atomically: true, encoding: .utf8)

        let coordinator = IPadWorkspaceCoordinator()
        coordinator.openWorkspaceForUITest(root)
        XCTAssertEqual(coordinator.trashedItemCount, 0)

        let baselineRevision = coordinator.trashRevision
        XCTAssertTrue(coordinator.deleteDocument(LeafspanDocument(url: firstURL, kind: .markdown)))
        XCTAssertEqual(coordinator.trashedItemCount, 1)
        XCTAssertGreaterThan(coordinator.trashRevision, baselineRevision)

        let revAfterFirst = coordinator.trashRevision
        XCTAssertTrue(coordinator.deleteDocument(LeafspanDocument(url: secondURL, kind: .markdown)))
        XCTAssertEqual(coordinator.trashedItemCount, 2)
        XCTAssertGreaterThan(coordinator.trashRevision, revAfterFirst)

        let trashed = coordinator.trashedDocuments()
        XCTAssertEqual(trashed.count, 2)
        let alphaEntry = try XCTUnwrap(trashed.first(where: { $0.record.itemName == "Alpha.md" }))
        let betaEntry = try XCTUnwrap(trashed.first(where: { $0.record.itemName == "Beta.md" }))

        let revBeforeRestore = coordinator.trashRevision
        let restored = try coordinator.restoreTrashedDocumentOrThrow(alphaEntry)
        XCTAssertEqual(restored.restoredURL.standardizedFileURL, firstURL.standardizedFileURL)
        XCTAssertEqual(coordinator.trashedItemCount, 1)
        XCTAssertGreaterThan(coordinator.trashRevision, revBeforeRestore)
        XCTAssertNil(coordinator.errorMessage)

        let revBeforeDelete = coordinator.trashRevision
        try coordinator.permanentlyDeleteTrashedDocumentOrThrow(betaEntry)
        XCTAssertEqual(coordinator.trashedItemCount, 0)
        XCTAssertGreaterThan(coordinator.trashRevision, revBeforeDelete)
        XCTAssertNil(coordinator.errorMessage)
    }

    @MainActor
    func testThrowingTrashOperationsSurfaceErrorsWithoutCorruptingWorkspaceErrorMessage() throws {
        let root = try makeTempWorkspace()
        let firstURL = root.appendingPathComponent("One.md")
        let secondURL = root.appendingPathComponent("Two.md")
        try "one\n".write(to: firstURL, atomically: true, encoding: .utf8)
        try "two\n".write(to: secondURL, atomically: true, encoding: .utf8)

        let coordinator = IPadWorkspaceCoordinator()
        coordinator.openWorkspaceForUITest(root)
        XCTAssertTrue(coordinator.deleteDocument(LeafspanDocument(url: firstURL, kind: .markdown)))
        XCTAssertTrue(coordinator.deleteDocument(LeafspanDocument(url: secondURL, kind: .markdown)))
        XCTAssertEqual(coordinator.trashedItemCount, 2)

        let trashed = coordinator.trashedDocuments()
        let oneEntry = try XCTUnwrap(trashed.first(where: { $0.record.itemName == "One.md" }))
        // Remove the trashed payload on disk so restore fails with missingTrashedItem.
        try FileManager.default.removeItem(at: oneEntry.trashedItemURL)

        XCTAssertThrowsError(try coordinator.restoreTrashedDocumentOrThrow(oneEntry)) { error in
            XCTAssertEqual(error as? LeafspanDocumentTrashError, .missingTrashedItem)
        }
        XCTAssertNil(coordinator.errorMessage)

        // Permanently delete the broken entry explicitly, then empty remaining valid entry.
        try coordinator.permanentlyDeleteTrashedDocumentOrThrow(oneEntry)
        XCTAssertEqual(coordinator.trashedItemCount, 1)
        let emptiedCount = try coordinator.emptyRecentlyDeletedOrThrow()
        XCTAssertEqual(emptiedCount, 1)
        XCTAssertEqual(coordinator.trashedItemCount, 0)
        XCTAssertNil(coordinator.errorMessage)
    }

    @MainActor
    func testResolveCloudConflictFlushesEditsSerializesReplacementInvalidatesCacheAndReconcilesCopyTabs() async throws {
        let root = try makeTempWorkspace()
        let origURL = root.appendingPathComponent("ConflictDoc.md").standardizedFileURL
        let copyURL = root.appendingPathComponent("ConflictDoc (Conflict 2026-12-29 12-00-00).md").standardizedFileURL
        try "original disk\n".write(to: origURL, atomically: true, encoding: .utf8)
        try "conflict copy\n".write(to: copyURL, atomically: true, encoding: .utf8)

        let staleState = LeafspanMarkdownDocumentState(draft: "stale cached\n", baseline: "stale cached\n")
        IPadMarkdownMemoryCache.shared.store(staleState, for: origURL)

        let coordinator = IPadWorkspaceCoordinator()
        coordinator.openWorkspaceForUITest(root)
        defer { coordinator.releaseAccess() }
        await coordinator.refreshCloudConflicts()
        let conflictItem = try XCTUnwrap(
            coordinator.unresolvedCloudConflicts.first(where: { $0.url.standardizedFileURL == copyURL })
        )

        // Simulate open conflict copy tab + pending buffered edit on original note.
        let copyDoc = LeafspanDocument(url: copyURL, kind: .markdown)
        coordinator.selectedDocument = copyDoc
        XCTAssertTrue(coordinator.openTabs.contains(where: { $0.url.standardizedFileURL == copyURL }))

        let initialOrigState = try IPadCoordinatedFileReader.loadMarkdown(from: origURL)
        var dirtyOrigState = initialOrigState
        dirtyOrigState.updateDraft("flushed unsaved edit\n")
        let flushObserver = NotificationCenter.default.addObserver(
            forName: .leafspanDocumentFlushPendingEdits,
            object: nil,
            queue: .main
        ) { notification in
            guard let target = notification.object as? URL,
                  target.standardizedFileURL.path == origURL.path else {
                return
            }
            IPadMarkdownSaveCoordinator.shared.enqueueSave(dirtyOrigState, for: origURL)
        }
        defer { NotificationCenter.default.removeObserver(flushObserver) }

        let archivedURL = try await coordinator.resolveCloudConflict(
            conflictItem,
            strategy: .keepConflictCopyAndArchiveCurrent(conflictCopyURL: copyURL)
        )

        let archived = try XCTUnwrap(archivedURL)
        XCTAssertEqual(try String(contentsOf: origURL, encoding: .utf8), "conflict copy\n")
        XCTAssertEqual(try String(contentsOf: archived, encoding: .utf8), "flushed unsaved edit\n")
        XCTAssertNil(IPadMarkdownMemoryCache.shared.cachedFast(for: origURL))
        XCTAssertFalse(FileManager.default.fileExists(atPath: copyURL.path))
        XCTAssertFalse(coordinator.openTabs.contains(where: { $0.url.standardizedFileURL == copyURL }))
        XCTAssertNil(coordinator.selectedDocument)
        XCTAssertTrue(coordinator.unresolvedCloudConflicts.isEmpty)
    }

    @MainActor
    func testResolveCloudConflictKeepBothReconcilesSelectedTabToKeptCopy() async throws {
        let root = try makeTempWorkspace()
        let origURL = root.appendingPathComponent("KeepBothDoc.md").standardizedFileURL
        let copyURL = root.appendingPathComponent("KeepBothDoc (Conflict 2026-12-29 12-00-00).md").standardizedFileURL
        try "original\n".write(to: origURL, atomically: true, encoding: .utf8)
        try "kept conflict\n".write(to: copyURL, atomically: true, encoding: .utf8)

        let coordinator = IPadWorkspaceCoordinator()
        coordinator.openWorkspaceForUITest(root)
        defer { coordinator.releaseAccess() }
        await coordinator.refreshCloudConflicts()
        let item = try XCTUnwrap(
            coordinator.unresolvedCloudConflicts.first(where: { $0.url.standardizedFileURL == copyURL })
        )

        coordinator.selectedDocument = LeafspanDocument(url: copyURL, kind: .markdown)
        let resolvedURL = try await coordinator.resolveCloudConflict(item, strategy: .keepBoth)
        let keptURL = try XCTUnwrap(resolvedURL?.standardizedFileURL)

        XCTAssertTrue(FileManager.default.fileExists(atPath: keptURL.path))
        XCTAssertEqual(coordinator.selectedDocument?.url.standardizedFileURL, keptURL)
        XCTAssertTrue(coordinator.openTabs.contains(where: { $0.url.standardizedFileURL == keptURL }))
        XCTAssertFalse(coordinator.openTabs.contains(where: { $0.url.standardizedFileURL == copyURL }))
        XCTAssertTrue(coordinator.unresolvedCloudConflicts.isEmpty)
    }

    @MainActor
    func testMarkdownSaveCoordinatorSerializedMutationInvalidatesSearchCacheAndTagEditorLocalizesErrors() async throws {
        let root = try makeTempWorkspace()
        let noteURL = root.appendingPathComponent("TagSyncNote.md").standardizedFileURL
        try "---\ntags: [alpha]\n---\n\n# TagSyncNote\n".write(to: noteURL, atomically: true, encoding: .utf8)

        let doc = LeafspanDocument(url: noteURL, kind: .markdown)
        let entries = LeafspanSearchEntry.entries(from: [doc])
        let initialHits = LeafspanPDFSearchNavigator.searchWorkspaceWithPDFs(
            entries: entries,
            root: root,
            query: "alpha",
            cache: LeafspanWorkspaceSearchCache.shared
        ).hits
        XCTAssertEqual(initialHits.count, 1)

        _ = try await IPadMarkdownSaveCoordinator.shared.performSerializedMutation(at: noteURL) { target in
            try LeafspanFrontmatterTagEditor.saveTags(["omega"], to: target)
        }

        let updatedEntries = LeafspanSearchEntry.entries(from: [doc])
        let staleAlphaHits = LeafspanPDFSearchNavigator.searchWorkspaceWithPDFs(
            entries: updatedEntries,
            root: root,
            query: "alpha",
            cache: LeafspanWorkspaceSearchCache.shared
        ).hits
        XCTAssertTrue(staleAlphaHits.isEmpty)
        let omegaHits = LeafspanPDFSearchNavigator.searchWorkspaceWithPDFs(
            entries: updatedEntries,
            root: root,
            query: "omega",
            cache: LeafspanWorkspaceSearchCache.shared
        ).hits
        XCTAssertEqual(omegaHits.count, 1)

        XCTAssertFalse(
            IPadFileTagEditorSheet.localizedTagErrorMessage(for: LeafspanFrontmatterTagError.evictedPlaceholder).isEmpty
        )
        XCTAssertFalse(
            IPadFileTagEditorSheet.localizedTagErrorMessage(for: LeafspanFrontmatterTagError.symbolicLinkNotAllowed).isEmpty
        )
    }

    @MainActor
    func testVersionRestoreFlushesEditsInvalidatesCachesAndRespectsCanMutateGuard() async throws {
        let root = try makeTempWorkspace()
        let noteURL = root.appendingPathComponent("VersionSync.md").standardizedFileURL
        let initialText = "---\ntags: [oldtag]\n---\n\nInitial version\n"
        try initialText.write(to: noteURL, atomically: true, encoding: .utf8)

        let doc = LeafspanDocument(url: noteURL, kind: .markdown)
        let firstSnap = try XCTUnwrap(
            LeafspanDocumentVersionHistory.recordSnapshot(
                for: noteURL,
                workspaceRoot: root,
                label: "Manual Snapshot"
            )
        )

        let editedText = "---\ntags: [newtag]\n---\n\nEdited version\n"
        try editedText.write(to: noteURL, atomically: true, encoding: .utf8)
        let cachedEditedState = LeafspanMarkdownDocumentState(draft: editedText, baseline: editedText)
        IPadMarkdownMemoryCache.shared.store(cachedEditedState, for: noteURL)
        let entries = LeafspanSearchEntry.entries(from: [doc])
        XCTAssertEqual(
            LeafspanPDFSearchNavigator.searchWorkspaceWithPDFs(
                entries: entries,
                root: root,
                query: "newtag",
                cache: LeafspanWorkspaceSearchCache.shared
            ).hits.count,
            1
        )

        // Pending unsaved edit flushed during restore should be preserved in the "Before Restore" snapshot.
        let flushedEdit = "---\ntags: [pendingtag]\n---\n\nUnsaved edit\n"
        var dirtyState = try IPadCoordinatedFileReader.loadMarkdown(from: noteURL)
        dirtyState.updateDraft(flushedEdit)
        let flushObserver = NotificationCenter.default.addObserver(
            forName: .leafspanDocumentFlushPendingEdits,
            object: nil,
            queue: .main
        ) { notification in
            guard let target = notification.object as? URL,
                  target.standardizedFileURL.path == noteURL.path else {
                return
            }
            IPadMarkdownSaveCoordinator.shared.enqueueSave(dirtyState, for: noteURL)
        }
        defer { NotificationCenter.default.removeObserver(flushObserver) }

        // AppLock / protection engaging during flush must abort snapshot, delete, and restore cleanly.
        do {
            _ = try await IPadWorkspaceSaveLifecycle.performVersionRestore(
                firstSnap,
                for: doc,
                workspaceRoot: root,
                canMutate: { false }
            )
            XCTFail("Expected CancellationError when canMutate returns false")
        } catch is CancellationError {
            // Expected abort after flush without overwriting file with old version.
        }
        XCTAssertEqual(try String(contentsOf: noteURL, encoding: .utf8), flushedEdit)

        do {
            _ = try await IPadWorkspaceSaveLifecycle.performManualVersionSnapshot(
                for: doc,
                workspaceRoot: root,
                canMutate: { false }
            )
            XCTFail("Expected CancellationError for protected manual snapshot")
        } catch is CancellationError {}

        do {
            try await IPadWorkspaceSaveLifecycle.performVersionDelete(
                firstSnap,
                for: doc,
                workspaceRoot: root,
                canMutate: { false }
            )
            XCTFail("Expected CancellationError for protected snapshot delete")
        } catch is CancellationError {}

        // Actual restore succeeds, invalidates caches, posts notification, and keeps safety snapshot.
        var didPostRestore = false
        let restoreObserver = NotificationCenter.default.addObserver(
            forName: .leafspanDocumentDidRestore,
            object: nil,
            queue: .main
        ) { notification in
            if let target = notification.object as? URL,
               target.standardizedFileURL.path == noteURL.path {
                didPostRestore = true
            }
        }
        defer { NotificationCenter.default.removeObserver(restoreObserver) }

        let result = try await IPadWorkspaceSaveLifecycle.performVersionRestore(
            firstSnap,
            for: doc,
            workspaceRoot: root
        )
        XCTAssertTrue(didPostRestore)
        XCTAssertEqual(try String(contentsOf: noteURL, encoding: .utf8), initialText)
        XCTAssertNil(IPadMarkdownMemoryCache.shared.cachedFast(for: noteURL))
        XCTAssertTrue(
            LeafspanPDFSearchNavigator.searchWorkspaceWithPDFs(
                entries: LeafspanSearchEntry.entries(from: [doc]),
                root: root,
                query: "newtag",
                cache: LeafspanWorkspaceSearchCache.shared
            ).hits.isEmpty
        )
        XCTAssertEqual(
            LeafspanPDFSearchNavigator.searchWorkspaceWithPDFs(
                entries: LeafspanSearchEntry.entries(from: [doc]),
                root: root,
                query: "oldtag",
                cache: LeafspanWorkspaceSearchCache.shared
            ).hits.count,
            1
        )
        let safetySnapshot = try XCTUnwrap(result.safetySnapshot)
        XCTAssertEqual(try String(contentsOf: safetySnapshot.versionURL, encoding: .utf8), flushedEdit)

        // Serialized delete removes only the targeted snapshot.
        try await IPadWorkspaceSaveLifecycle.performVersionDelete(
            firstSnap,
            for: doc,
            workspaceRoot: root
        )
        let remaining = LeafspanDocumentVersionHistory.listVersions(for: noteURL, workspaceRoot: root)
        XCTAssertFalse(remaining.contains(where: { $0.id == firstSnap.id }))
        XCTAssertTrue(remaining.contains(where: { $0.id == safetySnapshot.id }))
    }

    func testVersionHistoryActionPolicyGuardsWorkspaceSwitchProtectionAndBusyMutations() {
        let rootA = URL(fileURLWithPath: "/tmp/leafspan-root-a")
        let rootAEquivalent = URL(fileURLWithPath: "/tmp/leafspan-root-a/../leafspan-root-a")
        let rootB = URL(fileURLWithPath: "/tmp/leafspan-root-b")

        XCTAssertTrue(IPadVersionHistoryActionPolicy.isWorkspaceActive(currentRoot: rootA, expectedRoot: rootA))
        XCTAssertTrue(IPadVersionHistoryActionPolicy.isWorkspaceActive(currentRoot: rootAEquivalent, expectedRoot: rootA))
        XCTAssertFalse(IPadVersionHistoryActionPolicy.isWorkspaceActive(currentRoot: rootB, expectedRoot: rootA))
        XCTAssertFalse(IPadVersionHistoryActionPolicy.isWorkspaceActive(currentRoot: nil, expectedRoot: rootA))

        XCTAssertTrue(
            IPadVersionHistoryActionPolicy.canStartLoad(
                isContentProtected: false,
                isWorkspaceActive: true,
                isMutating: false
            )
        )
        XCTAssertFalse(
            IPadVersionHistoryActionPolicy.canStartLoad(
                isContentProtected: true,
                isWorkspaceActive: true,
                isMutating: false
            )
        )
        XCTAssertFalse(
            IPadVersionHistoryActionPolicy.canStartLoad(
                isContentProtected: false,
                isWorkspaceActive: false,
                isMutating: false
            )
        )
        XCTAssertFalse(
            IPadVersionHistoryActionPolicy.canStartLoad(
                isContentProtected: false,
                isWorkspaceActive: true,
                isMutating: true
            )
        )

        XCTAssertTrue(
            IPadVersionHistoryActionPolicy.canStartMutation(
                isContentProtected: false,
                isWorkspaceActive: true,
                isMutating: false
            )
        )
        XCTAssertFalse(
            IPadVersionHistoryActionPolicy.canStartMutation(
                isContentProtected: false,
                isWorkspaceActive: true,
                isMutating: true
            )
        )
        XCTAssertFalse(
            IPadVersionHistoryActionPolicy.canStartMutation(
                isContentProtected: false,
                isWorkspaceActive: false,
                isMutating: false
            )
        )
        XCTAssertFalse(
            IPadVersionHistoryActionPolicy.canStartMutation(
                isContentProtected: true,
                isWorkspaceActive: true,
                isMutating: false
            )
        )
    }

    func testRecentlyDeletedActionPolicyGuardsWorkspaceSwitchAndSerialization() {
        let rootA = URL(fileURLWithPath: "/tmp/ws-trash-a", isDirectory: true)
        let rootB = URL(fileURLWithPath: "/tmp/ws-trash-b", isDirectory: true)

        XCTAssertTrue(IPadRecentlyDeletedActionPolicy.isWorkspaceActive(currentRoot: rootA, expectedRoot: rootA))
        XCTAssertFalse(IPadRecentlyDeletedActionPolicy.isWorkspaceActive(currentRoot: rootB, expectedRoot: rootA))
        XCTAssertFalse(IPadRecentlyDeletedActionPolicy.isWorkspaceActive(currentRoot: nil, expectedRoot: rootA))
        XCTAssertFalse(IPadRecentlyDeletedActionPolicy.isWorkspaceActive(currentRoot: rootA, expectedRoot: nil))

        XCTAssertTrue(IPadRecentlyDeletedActionPolicy.canStartMutation(isWorkspaceActive: true, isMutating: false, isAuthenticating: false))
        XCTAssertFalse(IPadRecentlyDeletedActionPolicy.canStartMutation(isWorkspaceActive: false, isMutating: false, isAuthenticating: false))
        XCTAssertFalse(IPadRecentlyDeletedActionPolicy.canStartMutation(isWorkspaceActive: true, isMutating: true, isAuthenticating: false))
        XCTAssertFalse(IPadRecentlyDeletedActionPolicy.canStartMutation(isWorkspaceActive: true, isMutating: false, isAuthenticating: true))

        XCTAssertTrue(IPadRecentlyDeletedActionPolicy.canConfirmEmptyTrash(currentRoot: rootA, pendingRoot: rootA, isMutating: false, isAuthenticating: false))
        XCTAssertFalse(IPadRecentlyDeletedActionPolicy.canConfirmEmptyTrash(currentRoot: rootB, pendingRoot: rootA, isMutating: false, isAuthenticating: false))
        XCTAssertFalse(IPadRecentlyDeletedActionPolicy.canConfirmEmptyTrash(currentRoot: rootA, pendingRoot: nil, isMutating: false, isAuthenticating: false))
    }

    func testCloudConflictActionPolicyPreventsOverlappingAndProtectedActions() {
        XCTAssertTrue(IPadCloudConflictActionPolicy.canStartAction(isContentProtected: false, isResolving: false, isDownloading: false))
        XCTAssertFalse(IPadCloudConflictActionPolicy.canStartAction(isContentProtected: true, isResolving: false, isDownloading: false))
        XCTAssertFalse(IPadCloudConflictActionPolicy.canStartAction(isContentProtected: false, isResolving: true, isDownloading: false))
        XCTAssertFalse(IPadCloudConflictActionPolicy.canStartAction(isContentProtected: false, isResolving: false, isDownloading: true))
    }

    func testCloudBadgeInteractionPolicyRespectsSelectionAndRetryability() {
        XCTAssertTrue(IPadCloudBadgeInteractionPolicy.shouldAllowRetryTap(canRetry: true, allowsRetryTap: true))
        XCTAssertFalse(IPadCloudBadgeInteractionPolicy.shouldAllowRetryTap(canRetry: true, allowsRetryTap: false))
        XCTAssertFalse(IPadCloudBadgeInteractionPolicy.shouldAllowRetryTap(canRetry: false, allowsRetryTap: true))
        XCTAssertFalse(IPadCloudBadgeInteractionPolicy.shouldAllowRetryTap(canRetry: false, allowsRetryTap: false))
    }

    func testPDFLoadFailurePolicyAndEvictedPlaceholderDetection() throws {
        let generic = IPadPDFLoadFailurePolicy.resolve(isCloudEvicted: false, trackerState: nil)
        XCTAssertEqual(generic.title, String(localized: "Unable to Open Document"))
        XCTAssertEqual(generic.symbolName, "exclamationmark.triangle")
        XCTAssertNil(generic.description)
        XCTAssertFalse(generic.isDownloading)
        XCTAssertFalse(generic.showsDownloadButton)
        XCTAssertEqual(generic.refreshButtonTitle, String(localized: "Refresh"))

        let evicted = IPadPDFLoadFailurePolicy.resolve(isCloudEvicted: true, trackerState: nil)
        XCTAssertEqual(evicted.title, String(localized: "File Not Downloaded"))
        XCTAssertEqual(evicted.symbolName, "icloud.and.arrow.down")
        XCTAssertEqual(evicted.description, String(localized: "This file is stored in iCloud and has not finished downloading."))
        XCTAssertFalse(evicted.isDownloading)
        XCTAssertTrue(evicted.showsDownloadButton)
        XCTAssertEqual(evicted.refreshButtonTitle, String(localized: "Retry"))

        let downloading = IPadPDFLoadFailurePolicy.resolve(isCloudEvicted: true, trackerState: .downloading)
        XCTAssertTrue(downloading.isDownloading)
        XCTAssertFalse(downloading.showsDownloadButton)
        XCTAssertEqual(downloading.description, String(localized: "Downloading from iCloud…"))

        let failed = IPadPDFLoadFailurePolicy.resolve(isCloudEvicted: false, trackerState: .failed(message: "Network offline"))
        XCTAssertEqual(failed.title, String(localized: "File Not Downloaded"))
        XCTAssertEqual(failed.description, "Network offline")
        XCTAssertFalse(failed.isDownloading)
        XCTAssertTrue(failed.showsDownloadButton)

        let root = try makeTempWorkspace()
        let logicalPDF = root.appendingPathComponent("Paper.pdf")
        let evictedPlaceholder = root.appendingPathComponent(".Paper.pdf.icloud")
        try Data("bplist00".utf8).write(to: evictedPlaceholder)
        let evictedResult = IPadPDFLoadHelper.loadDocumentAndMetadata(
            url: logicalPDF,
            workspaceRoot: root,
            storedStudyNotePath: nil
        )
        XCTAssertNil(evictedResult.document)
        XCTAssertEqual(evictedResult.failureState, .cloudEvicted)

        let corruptPDF = root.appendingPathComponent("Corrupt.pdf")
        try Data("not-a-pdf".utf8).write(to: corruptPDF)
        let corruptResult = IPadPDFLoadHelper.loadDocumentAndMetadata(
            url: corruptPDF,
            workspaceRoot: root,
            storedStudyNotePath: nil
        )
        XCTAssertNil(corruptResult.document)
        XCTAssertEqual(corruptResult.failureState, .generic)
    }

    func testShareAfterFlushGuardRejectsLockedAppWorkspaceSwitchAndRelock() {
        let rootA = URL(fileURLWithPath: "/tmp/workspace-a", isDirectory: true)
        let rootB = URL(fileURLWithPath: "/tmp/workspace-b", isDirectory: true)

        XCTAssertTrue(
            IPadLockedNotePrivacyPolicy.canShareAfterFlush(
                isAppLocked: false,
                currentRoot: rootA,
                expectedRoot: rootA,
                currentProtectionEpoch: 2,
                expectedProtectionEpoch: 2,
                wasProtectedBeforeAuth: true,
                isContentProtectedNow: true,
                fileExists: true
            )
        )
        XCTAssertFalse(
            IPadLockedNotePrivacyPolicy.canShareAfterFlush(
                isAppLocked: true,
                currentRoot: rootA,
                expectedRoot: rootA,
                currentProtectionEpoch: 2,
                expectedProtectionEpoch: 2,
                wasProtectedBeforeAuth: false,
                isContentProtectedNow: false,
                fileExists: true
            )
        )
        XCTAssertFalse(
            IPadLockedNotePrivacyPolicy.canShareAfterFlush(
                isAppLocked: false,
                currentRoot: rootB,
                expectedRoot: rootA,
                currentProtectionEpoch: 2,
                expectedProtectionEpoch: 2,
                wasProtectedBeforeAuth: false,
                isContentProtectedNow: false,
                fileExists: true
            )
        )
        XCTAssertFalse(
            IPadLockedNotePrivacyPolicy.canShareAfterFlush(
                isAppLocked: false,
                currentRoot: rootA,
                expectedRoot: rootA,
                currentProtectionEpoch: 3,
                expectedProtectionEpoch: 2,
                wasProtectedBeforeAuth: false,
                isContentProtectedNow: true,
                fileExists: true
            )
        )
        XCTAssertFalse(
            IPadLockedNotePrivacyPolicy.canShareAfterFlush(
                isAppLocked: false,
                currentRoot: rootA,
                expectedRoot: rootA,
                currentProtectionEpoch: 2,
                expectedProtectionEpoch: 2,
                wasProtectedBeforeAuth: false,
                isContentProtectedNow: false,
                fileExists: false
            )
        )
    }

    @MainActor
    func testWorkspaceCoordinatorCreateHandwrittenAndStarterGuideGuardWorkspaceSwitch() async throws {
        let rootA = try makeTempWorkspace()
        let rootB = try makeTempWorkspace()
        let coordinator = IPadWorkspaceCoordinator()

        coordinator.openWorkspaceForUITest(rootA)
        let normalNote = await coordinator.createNewHandwrittenNote(
            title: "Active Workspace Sketch",
            inDirectory: rootA,
            selectImmediately: true
        )
        XCTAssertNotNil(normalNote)
        XCTAssertEqual(coordinator.selectedDocument?.url.standardizedFileURL, normalNote?.url.standardizedFileURL)

        // Start async handwritten creation in rootA, yield until it suspends on disk I/O, then switch to rootB.
        let asyncHandwritten = Task { @MainActor in
            await coordinator.createNewHandwrittenNote(
                title: "Stale Sketch",
                inDirectory: rootA,
                selectImmediately: true
            )
        }
        await Task.yield()
        coordinator.openWorkspaceForUITest(rootB)
        let staleHandwritten = await asyncHandwritten.value
        XCTAssertNil(staleHandwritten)
        XCTAssertEqual(coordinator.root?.standardizedFileURL, rootB.standardizedFileURL)
        XCTAssertNil(coordinator.selectedDocument)
        XCTAssertFalse(coordinator.handwrittenDocuments.contains { $0.name.contains("Stale Sketch") })

        // Start async starter guide creation in rootB, yield until it suspends on disk I/O, then switch to rootC.
        let rootC = try makeTempWorkspace()
        let asyncGuide = Task { @MainActor in
            await coordinator.createStarterGuide(inDirectory: rootB)
        }
        await Task.yield()
        coordinator.openWorkspaceForUITest(rootC)
        let staleGuide = await asyncGuide.value
        XCTAssertNil(staleGuide)
        XCTAssertEqual(coordinator.root?.standardizedFileURL, rootC.standardizedFileURL)
        XCTAssertNil(coordinator.selectedDocument)
        XCTAssertFalse(coordinator.documents.contains { $0.url.deletingLastPathComponent().standardizedFileURL == rootB.standardizedFileURL })
    }

    @MainActor
    func testSyncMindMapAnnotationsSafelyAbortsWhenCanMutateIsFalse() async throws {
        let root = try makeTempWorkspace()
        let mindMapURL = root.appendingPathComponent("Study-Map.md")
        let pdfURL = root.appendingPathComponent("Paper.pdf")
        let originalMarkdown = "# Study Map\n\nExisting content.\n"
        try originalMarkdown.write(to: mindMapURL, atomically: true, encoding: .utf8)
        try Data("%PDF-1.4\n".utf8).write(to: pdfURL)

        let record = LeafspanPDFStudyRecord(
            pdfKey: "Paper.pdf",
            page: 1,
            quote: "Important finding",
            note: "Review later",
            color: .yellow
        )

        var didThrowCancellation = false
        do {
            _ = try await IPadPDFMindMapSyncCoordinator.syncMindMapAnnotationsSafely(
                mindMapURL: mindMapURL,
                pdfURL: pdfURL,
                workspaceRoot: root,
                document: nil,
                sidecarRecords: [record],
                options: .init(),
                language: .english,
                canMutate: { false }
            )
        } catch is CancellationError {
            didThrowCancellation = true
        }

        XCTAssertTrue(didThrowCancellation)
        let afterMarkdown = try String(contentsOf: mindMapURL, encoding: .utf8)
        XCTAssertEqual(afterMarkdown, originalMarkdown)
    }

    @MainActor
    func testAllTagsReachabilityAndVaultTagMutationLifecycle() async throws {
        // 1. Header "All Tags & Properties" button remains reachable even for <=16 tags & 0 frontmatter keys.
        XCTAssertTrue(
            IPadLibraryCategoryRail.shouldShowAllTagsHeaderButton(
                hasTagsOrFrontmatter: true,
                hasAction: true
            )
        )
        XCTAssertFalse(
            IPadLibraryCategoryRail.shouldShowAllTagsFooterButton(
                tagCount: 3,
                hasFrontmatterKeys: false,
                hasAction: true
            )
        )
        XCTAssertTrue(
            IPadLibraryCategoryRail.shouldShowAllTagsFooterButton(
                tagCount: 17,
                hasFrontmatterKeys: false,
                hasAction: true
            )
        )

        let rootA = try makeTempWorkspace()
        let rootB = try makeTempWorkspace()
        let openNoteURL = rootA.appendingPathComponent("OpenNote.md").standardizedFileURL
        let lockedNoteURL = rootA.appendingPathComponent("LockedNote.md").standardizedFileURL
        let outsideNoteURL = rootB.appendingPathComponent("OutsideNote.md").standardizedFileURL

        try "---\ntags: [work/ios]\n---\n\nInitial body #work/ios\n".write(
            to: openNoteURL,
            atomically: true,
            encoding: .utf8
        )
        try "---\ntags: [work/ios]\n---\n\nSecret body #work/ios\n".write(
            to: lockedNoteURL,
            atomically: true,
            encoding: .utf8
        )
        try "---\ntags: [work/ios]\n---\n\nOutside body\n".write(
            to: outsideNoteURL,
            atomically: true,
            encoding: .utf8
        )

        // 2. Dirty buffer flush preserves unsaved body edits, skips protected notes & outside root,
        //    and emits restore notification for modified notes only.
        var activeRoot: URL? = rootA
        var protectedPaths: Set<String> = []
        var restoredURLs: [URL] = []
        let report = await IPadVaultTagMutationRunner.run(
            operation: .rename(from: "work", to: "studio", includeChildren: true),
            expectedRoot: rootA,
            candidateURLs: [openNoteURL, lockedNoteURL, outsideNoteURL],
            currentRoot: { activeRoot },
            isContentProtected: { protectedPaths.contains($0.standardizedFileURL.path) },
            flushPendingEdits: { url in
                if url == openNoteURL {
                    try? "---\ntags: [work/ios]\n---\n\nFlushed unsaved edit #work/ios\n"
                        .write(to: openNoteURL, atomically: true, encoding: .utf8)
                    // Simulate note becoming protected during flush.
                    protectedPaths.insert(lockedNoteURL.path)
                }
            },
            postDidRestore: { restoredURLs.append($0) }
        )

        XCTAssertEqual(report?.updatedPaths, [openNoteURL.path])
        XCTAssertTrue(report?.failedFiles.isEmpty == true)
        XCTAssertEqual(restoredURLs, [openNoteURL])
        let openContent = try String(contentsOf: openNoteURL, encoding: .utf8)
        XCTAssertTrue(openContent.contains("Flushed unsaved edit #studio/ios"))
        XCTAssertTrue(openContent.contains("studio/ios"))
        let lockedContent = try String(contentsOf: lockedNoteURL, encoding: .utf8)
        XCTAssertTrue(lockedContent.contains("work/ios"))
        let outsideContent = try String(contentsOf: outsideNoteURL, encoding: .utf8)
        XCTAssertTrue(outsideContent.contains("work/ios"))

        // 3. Workspace switch during flush aborts without mutating files or emitting restore notifications.
        restoredURLs.removeAll()
        protectedPaths.removeAll()
        let abortedReport = await IPadVaultTagMutationRunner.run(
            operation: .delete(tag: "studio", includeChildren: true),
            expectedRoot: rootA,
            candidateURLs: [openNoteURL],
            currentRoot: { activeRoot },
            isContentProtected: { _ in false },
            flushPendingEdits: { _ in activeRoot = rootB },
            postDidRestore: { restoredURLs.append($0) }
        )
        XCTAssertNil(abortedReport)
        XCTAssertTrue(restoredURLs.isEmpty)
        XCTAssertTrue(try String(contentsOf: openNoteURL, encoding: .utf8).contains("studio/ios"))
    }

    @MainActor
    func testIPadLinkRepairCoordinatorFlushesDirtyBufferInvalidatesMemoryCacheAndEmitsRestore() async throws {
        let fm = FileManager.default
        let rootA = fm.temporaryDirectory.appendingPathComponent("leafspan-ipad-link-a-\(UUID().uuidString)", isDirectory: true)
        let rootB = fm.temporaryDirectory.appendingPathComponent("leafspan-ipad-link-b-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: rootA, withIntermediateDirectories: true)
        try fm.createDirectory(at: rootB, withIntermediateDirectories: true)
        defer {
            try? fm.removeItem(at: rootA)
            try? fm.removeItem(at: rootB)
        }

        let sourceURL = rootA.appendingPathComponent("Source.md").standardizedFileURL
        let targetURL = rootA.appendingPathComponent("Target.md").standardizedFileURL
        try "Initial [[OldTarget]]\n".write(to: sourceURL, atomically: true, encoding: .utf8)
        try "# Target\n".write(to: targetURL, atomically: true, encoding: .utf8)

        let staleState = LeafspanMarkdownDocumentState(
            fileURL: sourceURL,
            draft: "Stale [[OldTarget]]\n",
            baseline: "Stale [[OldTarget]]\n"
        )
        IPadMarkdownMemoryCache.shared.store(staleState, for: sourceURL)
        XCTAssertNotNil(IPadMarkdownMemoryCache.shared.cachedFast(for: sourceURL))

        var activeRoot: URL? = rootA
        var appLocked = false
        var protectedPaths: Set<String> = []
        var restoredURLs: [URL] = []
        let index = LeafspanWorkspaceIndex.rebuild(workspaceRoot: rootA)

        let rewritten = try await IPadLinkRepairCoordinator.rewriteLinkInFile(
            sourceURL: sourceURL,
            targetURL: targetURL,
            workspaceRoot: rootA,
            rawTarget: "OldTarget",
            targetRelativePath: "Target.md",
            index: index,
            preferFolderQualified: false,
            currentWorkspaceRoot: { activeRoot },
            isAppLocked: { appLocked },
            isNoteProtected: { protectedPaths.contains($0.standardizedFileURL.path) },
            flushPendingEdits: { url in
                try? "Flushed [[OldTarget]]\n".write(to: url, atomically: true, encoding: .utf8)
            },
            postDidRestore: { restoredURLs.append($0) }
        )

        XCTAssertEqual(rewritten?.markdown, "Flushed [[Target]]\n")
        XCTAssertEqual(try String(contentsOf: sourceURL, encoding: .utf8), "Flushed [[Target]]\n")
        XCTAssertNil(IPadMarkdownMemoryCache.shared.cachedFast(for: sourceURL))
        XCTAssertEqual(restoredURLs, [sourceURL])

        // Workspace switch during flush must abort without rewriting disk or emitting restore.
        restoredURLs.removeAll()
        try "BeforeAbort [[OldTarget]]\n".write(to: sourceURL, atomically: true, encoding: .utf8)
        let abortedWorkspace = try await IPadLinkRepairCoordinator.rewriteLinkInFile(
            sourceURL: sourceURL,
            targetURL: targetURL,
            workspaceRoot: rootA,
            rawTarget: "OldTarget",
            targetRelativePath: "Target.md",
            index: index,
            preferFolderQualified: false,
            currentWorkspaceRoot: { activeRoot },
            isAppLocked: { appLocked },
            isNoteProtected: { protectedPaths.contains($0.standardizedFileURL.path) },
            flushPendingEdits: { _ in activeRoot = rootB },
            postDidRestore: { restoredURLs.append($0) }
        )
        XCTAssertNil(abortedWorkspace)
        XCTAssertTrue(restoredURLs.isEmpty)
        XCTAssertEqual(try String(contentsOf: sourceURL, encoding: .utf8), "BeforeAbort [[OldTarget]]\n")

        // AppLock activation during flush must abort without rewriting disk or emitting restore.
        activeRoot = rootA
        let abortedLock = try await IPadLinkRepairCoordinator.rewriteLinkInFile(
            sourceURL: sourceURL,
            targetURL: targetURL,
            workspaceRoot: rootA,
            rawTarget: "OldTarget",
            targetRelativePath: "Target.md",
            index: index,
            preferFolderQualified: false,
            currentWorkspaceRoot: { activeRoot },
            isAppLocked: { appLocked },
            isNoteProtected: { protectedPaths.contains($0.standardizedFileURL.path) },
            flushPendingEdits: { _ in appLocked = true },
            postDidRestore: { restoredURLs.append($0) }
        )
        XCTAssertNil(abortedLock)
        XCTAssertTrue(restoredURLs.isEmpty)
        XCTAssertEqual(try String(contentsOf: sourceURL, encoding: .utf8), "BeforeAbort [[OldTarget]]\n")
    }

    @MainActor
    func testIPadVaultLinkHealthCreatePolicyAndContainedDocumentURL() throws {
        let root = try makeTempWorkspace()
        let notesDir = root.appendingPathComponent("Folder", isDirectory: true)
        try FileManager.default.createDirectory(at: notesDir, withIntermediateDirectories: true)
        let sourceURL = notesDir.appendingPathComponent("Hub.md").standardizedFileURL
        try "[[NewTopic]] [[Canvas.leafnote]] [[Study.pdf]]\n".write(to: sourceURL, atomically: true, encoding: .utf8)

        XCTAssertNotNil(
            IPadLocalGraphIndexBuilder.containedDocumentURL(
                forRelativePath: "Folder/Hub.md",
                in: root
            )
        )
        XCTAssertNil(
            IPadLocalGraphIndexBuilder.containedDocumentURL(
                forRelativePath: "../Escape.md",
                in: root
            )
        )

        XCTAssertTrue(
            LeafspanBrokenLinkNoteCreator.canCreateMissingNote(
                for: "NewTopic",
                sourceRelativePath: "Folder/Hub.md",
                workspaceRoot: root
            )
        )
        XCTAssertFalse(
            LeafspanBrokenLinkNoteCreator.canCreateMissingNote(
                for: "Canvas.leafnote",
                sourceRelativePath: "Folder/Hub.md",
                workspaceRoot: root
            )
        )
        XCTAssertFalse(
            LeafspanBrokenLinkNoteCreator.canCreateMissingNote(
                for: "Study.pdf",
                sourceRelativePath: "Folder/Hub.md",
                workspaceRoot: root
            )
        )

        let lock = IPadAppLockController()
        let created = try IPadLocalGraphBrokenLinkPolicy.createMissingNote(
            rawTarget: "NewTopic",
            sourceURL: sourceURL,
            workspaceRoot: root,
            appLock: lock
        )
        XCTAssertEqual(
            created?.standardizedFileURL,
            notesDir.appendingPathComponent("NewTopic.md").standardizedFileURL
        )
    }

    @MainActor
    func testIPadVaultLinkHealthCreateTriageReturnsErrorWhenUncreatableOrLocked() throws {
        let root = try makeTempWorkspace()
        let notesDir = root.appendingPathComponent("Folder", isDirectory: true)
        try FileManager.default.createDirectory(at: notesDir, withIntermediateDirectories: true)
        let sourceURL = notesDir.appendingPathComponent("Hub.md").standardizedFileURL
        try "[[TopicA]] [[TopicB]]\n".write(to: sourceURL, atomically: true, encoding: .utf8)

        let suiteName = "leafspan.test.linkhealth.\(UUID().uuidString)"
        let isolatedDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { isolatedDefaults.removePersistentDomain(forName: suiteName) }
        isolatedDefaults.set(true, forKey: IPadAppLockController.enabledKey)
        isolatedDefaults.set([sourceURL.path], forKey: IPadAppLockController.lockedNotePathsKey)
        let lockedController = IPadAppLockController(defaults: isolatedDefaults)
        let unlockedController = IPadAppLockController(defaults: UserDefaults(suiteName: "\(suiteName).unlocked")!)
        defer { UserDefaults(suiteName: "\(suiteName).unlocked")?.removePersistentDomain(forName: "\(suiteName).unlocked") }

        // Uncontained path must fail explicitly (never return nil error as false-positive success).
        let escapedOutcome = IPadVaultLinkHealthView.createMissingNoteForHealthTriage(
            sourceRelativePath: "../Escape.md",
            rawTarget: "TopicA",
            workspaceRoot: root,
            appLock: unlockedController
        )
        XCTAssertNil(escapedOutcome.createdURL)
        XCTAssertNotNil(escapedOutcome.errorMessage)

        // Protected source note must fail explicitly when AppLock guards it.
        let lockedOutcome = IPadVaultLinkHealthView.createMissingNoteForHealthTriage(
            sourceRelativePath: "Folder/Hub.md",
            rawTarget: "TopicA",
            workspaceRoot: root,
            appLock: lockedController
        )
        XCTAssertNil(lockedOutcome.createdURL)
        XCTAssertNotNil(lockedOutcome.errorMessage)
        XCTAssertFalse(FileManager.default.fileExists(atPath: notesDir.appendingPathComponent("TopicA.md").path))

        // Unlocked valid target succeeds cleanly with nil errorMessage.
        let validOutcome = IPadVaultLinkHealthView.createMissingNoteForHealthTriage(
            sourceRelativePath: "Folder/Hub.md",
            rawTarget: "TopicB",
            workspaceRoot: root,
            appLock: unlockedController
        )
        XCTAssertEqual(
            validOutcome.createdURL?.standardizedFileURL,
            notesDir.appendingPathComponent("TopicB.md").standardizedFileURL
        )
        XCTAssertNil(validOutcome.errorMessage)

        let updatedIndex = LeafspanWorkspaceIndex.rebuild(workspaceRoot: root)
        let afterReport = LeafspanDocumentLinkGraphBuilder.vaultLinkHealth(from: updatedIndex)
        let topicALink = try XCTUnwrap(afterReport.brokenLinks.first(where: { $0.link.rawTarget == "TopicA" }))
        XCTAssertEqual(
            LeafspanDocumentLinkRepair.reconciledRelinkTarget(topicALink, in: afterReport.brokenLinks),
            topicALink
        )
        let resolvedAfter = afterReport.brokenLinks.filter { $0.link.rawTarget != "TopicA" }
        XCTAssertNil(LeafspanDocumentLinkRepair.reconciledRelinkTarget(topicALink, in: resolvedAfter))
    }

    func testIPadVaultLinkHealthTriageStateTogglesRelinkClearsStaleBannerAndReconciles() {
        let brokenA = LeafspanResolvedLink(
            sourceRelativePath: "Notes/Alpha.md",
            link: LeafspanIndexedLink(
                rawTarget: "Folder/MissingA#Heading",
                targetPathComponent: "Folder/MissingA",
                headingAnchor: "Heading",
                displayLabel: nil,
                lineNumber: 3,
                contextSnippet: "[[Folder/MissingA#Heading]]",
                sourceKind: .wikilink
            ),
            status: .broken(rawTarget: "Folder/MissingA#Heading")
        )
        let brokenB = LeafspanResolvedLink(
            sourceRelativePath: "Notes/Beta.md",
            link: LeafspanIndexedLink(
                rawTarget: "Board.leafnote",
                targetPathComponent: "Board.leafnote",
                headingAnchor: nil,
                displayLabel: nil,
                lineNumber: 8,
                contextSnippet: "[[Board.leafnote]]",
                sourceKind: .wikilink
            ),
            status: .broken(rawTarget: "Board.leafnote")
        )

        var triage = IPadVaultLinkHealthView.TriageState()
        triage.feedbackMessage = "Created missing note"

        // Tapping Relink opens the card with suggested stem query and clears stale feedback.
        triage.toggleRelink(for: brokenA)
        XCTAssertEqual(triage.relinkTarget, brokenA)
        XCTAssertEqual(triage.relinkQuery, "MissingA")
        XCTAssertNil(triage.feedbackMessage)

        // Tapping Relink on the active row toggles it closed and clears the query.
        triage.toggleRelink(for: brokenA)
        XCTAssertNil(triage.relinkTarget)
        XCTAssertEqual(triage.relinkQuery, "")

        // Switching tabs clears active relink target, query, and feedback banner.
        triage.toggleRelink(for: brokenA)
        triage.feedbackMessage = "Relinked link"
        triage.selectTab(.ambiguous)
        XCTAssertEqual(triage.selectedTab, .ambiguous)
        XCTAssertNil(triage.relinkTarget)
        XCTAssertEqual(triage.relinkQuery, "")
        XCTAssertNil(triage.feedbackMessage)

        // Create failure preserves active relink target, clears feedback, and records error.
        triage.selectTab(.broken)
        triage.toggleRelink(for: brokenA)
        triage.feedbackMessage = "Stale banner"
        triage.recordCreatedMissingNote(for: brokenB, error: "Locked note", successMessage: "Created missing note")
        XCTAssertEqual(triage.relinkTarget, brokenA)
        XCTAssertNil(triage.feedbackMessage)
        XCTAssertEqual(triage.errorMessage, "Locked note")

        // Create success on a different item leaves brokenA relink open and shows confirmation.
        triage.errorMessage = nil
        triage.recordCreatedMissingNote(for: brokenB, error: nil, successMessage: "Created missing note")
        XCTAssertEqual(triage.relinkTarget, brokenA)
        XCTAssertEqual(triage.feedbackMessage, "Created missing note")

        // Create success on the active relink item closes the relink card.
        triage.recordCreatedMissingNote(for: brokenA, error: nil, successMessage: "Created missing note")
        XCTAssertNil(triage.relinkTarget)
        XCTAssertEqual(triage.relinkQuery, "")

        // Rewrite failure keeps relink open; rewrite success closes relink and sets banner.
        triage.toggleRelink(for: brokenB)
        triage.recordRewriteOutcome(error: "Could not locate link", successMessage: "Relinked link", clearRelinkTarget: true)
        XCTAssertEqual(triage.relinkTarget, brokenB)
        XCTAssertEqual(triage.errorMessage, "Could not locate link")
        XCTAssertNil(triage.feedbackMessage)

        triage.errorMessage = nil
        triage.recordRewriteOutcome(error: nil, successMessage: "Relinked link", clearRelinkTarget: true)
        XCTAssertNil(triage.relinkTarget)
        XCTAssertEqual(triage.relinkQuery, "")
        XCTAssertEqual(triage.feedbackMessage, "Relinked link")

        // Reconciling broken links drops active target and query once resolved externally.
        triage.toggleRelink(for: brokenA)
        triage.reconcileBrokenLinks([brokenA, brokenB])
        XCTAssertEqual(triage.relinkTarget, brokenA)
        triage.reconcileBrokenLinks([brokenB])
        XCTAssertNil(triage.relinkTarget)
        XCTAssertEqual(triage.relinkQuery, "")
    }

    func testIPadVaultLinkHealthFilteringAndEmptyStateTitles() {
        let brokenA = LeafspanResolvedLink(
            sourceRelativePath: "Notes/Alpha.md",
            link: LeafspanIndexedLink(
                rawTarget: "MissingTarget",
                targetPathComponent: "MissingTarget",
                headingAnchor: nil,
                displayLabel: nil,
                lineNumber: 1,
                contextSnippet: "[[MissingTarget]]",
                sourceKind: .wikilink
            ),
            status: .broken(rawTarget: "MissingTarget")
        )
        let brokenB = LeafspanResolvedLink(
            sourceRelativePath: "Projects/Roadmap.md",
            link: LeafspanIndexedLink(
                rawTarget: "OtherGap",
                targetPathComponent: "OtherGap",
                headingAnchor: nil,
                displayLabel: nil,
                lineNumber: 3,
                contextSnippet: "[[OtherGap]]",
                sourceKind: .wikilink
            ),
            status: .broken(rawTarget: "OtherGap")
        )
        let ambig = LeafspanResolvedLink(
            sourceRelativePath: "Notes/Index.md",
            link: LeafspanIndexedLink(
                rawTarget: "Shared",
                targetPathComponent: "Shared",
                headingAnchor: nil,
                displayLabel: nil,
                lineNumber: 2,
                contextSnippet: "[[Shared]]",
                sourceKind: .wikilink
            ),
            status: .ambiguous(candidates: ["A/Shared.md", "B/Shared.md"])
        )
        let orphanA = LeafspanIndexedDocument(
            relativePath: "Archive/OldIdea.md",
            title: "Old Idea",
            kind: .markdown,
            fingerprint: LeafspanDocumentFingerprint(fileSize: 10, modifiedAt: 0)
        )
        let orphanB = LeafspanIndexedDocument(
            relativePath: "Notes/Fresh.md",
            title: "Fresh Note",
            kind: .markdown,
            fingerprint: LeafspanDocumentFingerprint(fileSize: 10, modifiedAt: 0)
        )

        XCTAssertEqual(IPadVaultLinkHealthView.filterBrokenLinks([brokenA, brokenB], query: "  "), [brokenA, brokenB])
        XCTAssertEqual(IPadVaultLinkHealthView.filterBrokenLinks([brokenA, brokenB], query: "roadmap"), [brokenB])
        XCTAssertEqual(IPadVaultLinkHealthView.filterBrokenLinks([brokenA, brokenB], query: "missingtarget"), [brokenA])
        XCTAssertEqual(IPadVaultLinkHealthView.filterAmbiguousLinks([ambig], query: "B/Shared"), [ambig])
        XCTAssertTrue(IPadVaultLinkHealthView.filterAmbiguousLinks([ambig], query: "nomatch").isEmpty)
        XCTAssertEqual(IPadVaultLinkHealthView.filterOrphans([orphanA, orphanB], query: "old idea"), [orphanA])
        XCTAssertEqual(IPadVaultLinkHealthView.filterOrphans([orphanA, orphanB], query: "notes/"), [orphanB])

        XCTAssertEqual(IPadVaultLinkHealthView.emptyStateTitle(for: .broken, isFiltered: false), String(localized: "No broken links"))
        XCTAssertEqual(IPadVaultLinkHealthView.emptyStateTitle(for: .broken, isFiltered: true), String(localized: "No matching broken links"))
        XCTAssertEqual(IPadVaultLinkHealthView.emptyStateTitle(for: .ambiguous, isFiltered: true), String(localized: "No matching ambiguous links"))
        XCTAssertEqual(IPadVaultLinkHealthView.emptyStateTitle(for: .orphans, isFiltered: true), String(localized: "No matching orphan notes"))
    }
}
