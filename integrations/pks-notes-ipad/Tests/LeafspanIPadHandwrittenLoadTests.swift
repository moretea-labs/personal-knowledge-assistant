import Foundation
import LeafspanShared
import PDFKit
import UIKit
import XCTest
@testable import Leafspan

final class LeafspanIPadHandwrittenLoadTests: XCTestCase {
    func testReconcileIntegrityReportAfterPageLoadClearsWhenReverifiedComplete() async {
        let incompleteReport = LeafspanInkPackageIntegrityReport(
            manifestPresent: true,
            missingLayerIDs: [],
            evictedLayerIDs: [LeafspanInkLayerID(rawValue: "layer-2")],
            hasUnresolvedConflicts: false
        )
        let completeReport = LeafspanInkPackageIntegrityReport(
            manifestPresent: true,
            missingLayerIDs: [],
            evictedLayerIDs: [],
            hasUnresolvedConflicts: false
        )

        let cleared = await IPadInkPagePayloadLoader.reconcileIntegrityReportAfterPageLoad(
            currentReport: incompleteReport
        ) {
            completeReport
        }
        XCTAssertNil(cleared)

        let retainedOnStillIncomplete = await IPadInkPagePayloadLoader.reconcileIntegrityReportAfterPageLoad(
            currentReport: incompleteReport
        ) {
            incompleteReport
        }
        XCTAssertEqual(retainedOnStillIncomplete, incompleteReport)

        struct ProbeError: Error {}
        let retainedOnThrow = await IPadInkPagePayloadLoader.reconcileIntegrityReportAfterPageLoad(
            currentReport: incompleteReport
        ) {
            throw ProbeError()
        }
        XCTAssertEqual(retainedOnThrow, incompleteReport)

        let noOpWhenNil = await IPadInkPagePayloadLoader.reconcileIntegrityReportAfterPageLoad(
            currentReport: nil
        ) {
            XCTFail("Should not verify integrity when no integrity report is active")
            return completeReport
        }
        XCTAssertNil(noOpWhenNil)
    }

    func testReconcileIntegrityReportAfterPageLoadWithRealPackageStoreRecovery() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-handwritten-load-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let packageURL = root.appendingPathComponent("Recovery.leafnote", isDirectory: true)
        let store = LeafspanInkPackageStore(rootURL: packageURL)
        let seed = IPadHandwrittenPageNavigationPolicy.makeDefaultDocumentDescriptor()
        try await store.saveDocument(seed.descriptor)

        // Initially missing layer payload yields an incomplete report.
        let initialReport = try await store.verifyPackageIntegrity()
        XCTAssertFalse(initialReport.isComplete)
        XCTAssertEqual(initialReport.missingLayerIDs, [seed.initialLayer.id])

        // Once the payload is materialized on disk, reconciliation clears the stale report.
        try await store.savePayload(Data("ink-bytes".utf8), for: seed.initialLayer)
        let resolved = await IPadInkPagePayloadLoader.reconcileIntegrityReportAfterPageLoad(
            currentReport: initialReport
        ) {
            try await store.verifyPackageIntegrity()
        }
        XCTAssertNil(resolved)
    }

    func testPagePayloadCacheLRUEvictionAndTouchOrdering() {
        var cache = IPadInkPagePayloadCache(maxEntries: 2)
        let l1 = LeafspanInkLayerID(rawValue: "layer-1")
        let l2 = LeafspanInkLayerID(rawValue: "layer-2")
        let l3 = LeafspanInkLayerID(rawValue: "layer-3")

        cache.set(Data([1]), for: l1)
        cache.set(Data([2]), for: l2)
        XCTAssertTrue(cache.contains(layerID: l1))
        XCTAssertTrue(cache.contains(layerID: l2))

        // Touch l1 so l2 becomes least recently used before inserting l3.
        XCTAssertEqual(cache.payload(for: l1), Data([1]))
        cache.set(Data([3]), for: l3)
        XCTAssertTrue(cache.contains(layerID: l1))
        XCTAssertFalse(cache.contains(layerID: l2))
        XCTAssertTrue(cache.contains(layerID: l3))

        cache.remove(layerID: l1)
        XCTAssertFalse(cache.contains(layerID: l1))
        cache.removeAll()
        XCTAssertFalse(cache.contains(layerID: l3))
        XCTAssertEqual(IPadInkPagePayloadCache.neighborIndices(around: 0, pageCount: 3), [1])
        XCTAssertEqual(IPadInkPagePayloadCache.neighborIndices(around: 1, pageCount: 3), [0, 2])
    }

    func testPageTurnPolicyResolvesSwipeAndPullToAddSafely() {
        XCTAssertEqual(
            IPadHandwrittenPageTurnPolicy.resolveHorizontalSwipe(
                translationX: 90,
                translationY: 10,
                predictedTranslationX: 120,
                currentIndex: 1,
                pageCount: 3,
                canAppendPage: true,
                isInfiniteCanvas: false
            ),
            .previousPage(targetIndex: 0)
        )
        XCTAssertEqual(
            IPadHandwrittenPageTurnPolicy.resolveHorizontalSwipe(
                translationX: -80,
                translationY: 5,
                predictedTranslationX: -90,
                currentIndex: 0,
                pageCount: 3,
                canAppendPage: true,
                isInfiniteCanvas: false
            ),
            .nextPage(targetIndex: 1)
        )
        XCTAssertEqual(
            IPadHandwrittenPageTurnPolicy.resolveHorizontalSwipe(
                translationX: -110,
                translationY: 10,
                predictedTranslationX: -160,
                currentIndex: 2,
                pageCount: 3,
                canAppendPage: true,
                isInfiniteCanvas: false
            ),
            .appendNewPage
        )
        XCTAssertEqual(
            IPadHandwrittenPageTurnPolicy.resolveHorizontalSwipe(
                translationX: -110,
                translationY: 10,
                predictedTranslationX: -160,
                currentIndex: 2,
                pageCount: 3,
                canAppendPage: false,
                isInfiniteCanvas: false
            ),
            .none
        )
        XCTAssertEqual(
            IPadHandwrittenPageTurnPolicy.resolveHorizontalSwipe(
                translationX: -110,
                translationY: 10,
                predictedTranslationX: -160,
                currentIndex: 0,
                pageCount: 1,
                canAppendPage: true,
                isInfiniteCanvas: true
            ),
            .none
        )
        XCTAssertEqual(
            IPadHandwrittenPageTurnPolicy.edgePullProgress(
                translationX: -48,
                translationY: 0,
                currentIndex: 2,
                pageCount: 3,
                canAppendPage: true,
                isInfiniteCanvas: false
            ),
            0.5,
            accuracy: 0.001
        )
    }

    func testToolStyleHelperPaperSizeAndPresetLabels() {
        var paged = IPadHandwrittenPageNavigationPolicy.makeDefaultDocumentDescriptor().descriptor
        paged.paperPreset = .a4
        paged.orientation = .landscape
        XCTAssertEqual(IPadHandwrittenToolStyleHelper.paperSizeLabel(for: paged, isCompact: true), "A4")
        XCTAssertTrue(IPadHandwrittenToolStyleHelper.paperSizeLabel(for: paged, isCompact: false).hasPrefix("A4 · "))

        var infinite = paged
        infinite.canvasMode = .infinite
        XCTAssertEqual(
            IPadHandwrittenToolStyleHelper.paperSizeLabel(for: infinite, isCompact: false),
            String(localized: "Infinite")
        )

        let swatches = IPadHandwrittenToolStyleHelper.inkSwatches(for: .light)
        XCTAssertEqual(swatches.count, 6)
        let label = IPadHandwrittenToolStyleHelper.brushPresetLabel(
            for: LeafspanInkBrushPreset(id: "p1", kind: .pen, brushStyle: .fountainPen, swatchIndex: 1, widthTier: 1),
            swatches: swatches
        )
        XCTAssertTrue(label.contains("·"))
    }

    func testCustomPDFTemplateLoaderGuardsSymlinksEvictedPlaceholdersLockedPDFsAndOversizedFiles() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-custom-tpl-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        func makeValidPDFData() -> Data {
            let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 200, height: 280))
            return renderer.pdfData { ctx in
                ctx.beginPage()
            }
        }

        let pdfData = makeValidPDFData()
        let validURL = root.appendingPathComponent("GridPaper.pdf", isDirectory: false)
        try pdfData.write(to: validURL)

        // 1. Valid local PDF loads cleanly.
        let loaded = try IPadCustomPDFTemplateLoader.loadTemplate(from: validURL)
        XCTAssertEqual(loaded.name, "GridPaper.pdf")
        XCTAssertEqual(loaded.data, pdfData)

        // 2. Symlink source is rejected.
        let symlinkURL = root.appendingPathComponent("Link.pdf", isDirectory: false)
        try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: validURL)
        XCTAssertThrowsError(try IPadCustomPDFTemplateLoader.loadTemplate(from: symlinkURL)) { error in
            XCTAssertEqual(error as? LeafspanInkPackageStore.Failure, .invalidTemplatePDF)
        }

        // 3. Direct .icloud stub URL without materialized target surfaces cloudPlaceholderEvicted.
        let stubURL = root.appendingPathComponent(".CloudOnly.pdf.icloud", isDirectory: false)
        try Data("stub".utf8).write(to: stubURL)
        XCTAssertThrowsError(try IPadCustomPDFTemplateLoader.loadTemplate(from: stubURL)) { error in
            XCTAssertEqual(error as? LeafspanInkPackageStore.Failure, .cloudPlaceholderEvicted)
        }

        // 3b. Logical URL with only an evicted .icloud sibling surfaces cloudPlaceholderEvicted when offline.
        let evictedLogicalURL = root.appendingPathComponent("CloudOnly.pdf", isDirectory: false)
        XCTAssertThrowsError(
            try IPadCustomPDFTemplateLoader.loadTemplate(
                from: evictedLogicalURL,
                readData: { _ in throw CocoaError(.fileReadNoSuchFile) }
            )
        ) { error in
            XCTAssertEqual(error as? LeafspanInkPackageStore.Failure, .cloudPlaceholderEvicted)
        }
        XCTAssertEqual(
            IPadCustomPDFTemplateLoader.localizedErrorMessage(for: LeafspanInkPackageStore.Failure.cloudPlaceholderEvicted),
            String(localized: "This file is stored in iCloud and has not finished downloading.")
        )

        // 4. Evicted stub URL whose logical sibling materialized resolves clean filename without `.icloud`.
        let materializedFromStub = root.appendingPathComponent("Synced.pdf", isDirectory: false)
        let materializedStub = root.appendingPathComponent(".Synced.pdf.icloud", isDirectory: false)
        try pdfData.write(to: materializedFromStub)
        try Data("stub".utf8).write(to: materializedStub)
        let loadedFromStub = try IPadCustomPDFTemplateLoader.loadTemplate(from: materializedStub)
        XCTAssertEqual(loadedFromStub.name, "Synced.pdf")

        // 5. Oversized data is rejected before PDF parsing.
        let oversizedData = Data("%PDF-1.4".utf8) + Data(count: LeafspanInkPackageStore.maxBackgroundTemplateBytes)
        XCTAssertThrowsError(
            try IPadCustomPDFTemplateLoader.loadTemplate(from: validURL, readData: { _ in oversizedData })
        ) { error in
            XCTAssertEqual(error as? LeafspanInkPackageStore.Failure, .templateTooLarge)
        }

        // 6. Password-locked PDF is rejected cleanly.
        guard let doc = PDFDocument(data: pdfData) else {
            return XCTFail("Expected valid PDFDocument")
        }
        let lockedData = doc.dataRepresentation(options: [
            PDFDocumentWriteOption.ownerPasswordOption: "owner",
            PDFDocumentWriteOption.userPasswordOption: "user",
        ])!
        let lockedURL = root.appendingPathComponent("Locked.pdf", isDirectory: false)
        try lockedData.write(to: lockedURL)
        XCTAssertThrowsError(try IPadCustomPDFTemplateLoader.loadTemplate(from: lockedURL)) { error in
            XCTAssertEqual(error as? LeafspanInkPackageStore.Failure, .invalidTemplatePDF)
        }
    }

    @MainActor
    func testHandwrittenOCRLinkedNoteInheritsAppLockAndGuardsMidFlightLockAndWorkspaceSwitch() async throws {
        let fm = FileManager.default
        let rootA = fm.temporaryDirectory.appendingPathComponent("leafspan-ocr-a-\(UUID().uuidString)", isDirectory: true)
        let rootB = fm.temporaryDirectory.appendingPathComponent("leafspan-ocr-b-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: rootA, withIntermediateDirectories: true)
        try fm.createDirectory(at: rootB, withIntermediateDirectories: true)
        let suiteName = "leafspan.tests.handwritten-ocr.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? fm.removeItem(at: rootA)
            try? fm.removeItem(at: rootB)
        }

        let evaluator = HandwrittenOCRStubAuthEvaluator()
        let controller = IPadAppLockController(defaults: defaults, evaluator: evaluator)
        let workspace = IPadWorkspaceCoordinator()
        let foundation = IPadWorkspaceFoundationState()
        workspace.openWorkspaceForUITest(rootA)

        guard let lockedHandwritten = await workspace.createNewHandwrittenNote(
            title: "Private Sketch",
            inDirectory: rootA,
            selectImmediately: true
        ),
        let openHandwritten = await workspace.createNewHandwrittenNote(
            title: "Open Sketch",
            inDirectory: rootA,
            selectImmediately: false
        ) else {
            return XCTFail("Expected handwritten note creation")
        }
        foundation.bindWorkspace(root: rootA, documents: workspace.documents)
        foundation.activatePrimary(lockedHandwritten)

        let didLock = await controller.setNoteLocked(true, for: lockedHandwritten.url, title: lockedHandwritten.name)
        XCTAssertTrue(didLock)
        let didUnlock = await controller.unlockNote(at: lockedHandwritten.url, title: lockedHandwritten.name)
        XCTAssertTrue(didUnlock)
        XCTAssertFalse(controller.isNoteContentProtected(lockedHandwritten.url))

        // 1. Empty/whitespace OCR draft is a safe no-op.
        let emptyOutcome = IPadHandwrittenOCRActionHelper.createLinkedMarkdownNote(
            draft: "   \n  ",
            pageIndex: 0,
            sourceURL: lockedHandwritten.url,
            expectedRoot: rootA,
            workspace: workspace,
            foundation: foundation,
            appLock: controller
        )
        XCTAssertEqual(emptyOutcome, .skipped)
        XCTAssertNil(foundation.interaction.companionDocumentID)

        // 2. Unlocked session on locked handwritten note creates linked note inheriting AppLock.
        let lockedOutcome = IPadHandwrittenOCRActionHelper.createLinkedMarkdownNote(
            draft: "Recognized confidential diagram text",
            pageIndex: 0,
            sourceURL: lockedHandwritten.url,
            expectedRoot: rootA,
            workspace: workspace,
            foundation: foundation,
            appLock: controller
        )
        XCTAssertEqual(lockedOutcome, .created)
        let expectedLockedNotesURL = rootA.appendingPathComponent("Private Sketch Notes.md")
        XCTAssertTrue(fm.fileExists(atPath: expectedLockedNotesURL.path))
        XCTAssertTrue(controller.isNoteLocked(expectedLockedNotesURL))
        XCTAssertEqual(
            foundation.interaction.companionDocumentID,
            workspace.document(at: expectedLockedNotesURL)?.id
        )
        // Re-locking notes immediately protects the derived Markdown note too.
        controller.lockAllNotesNow()
        XCTAssertTrue(controller.isNoteContentProtected(lockedHandwritten.url))
        XCTAssertTrue(controller.isNoteContentProtected(expectedLockedNotesURL))

        // 3. Mid-flight AppLock aborts creation without touching disk or companion.
        foundation.activateCompanion(nil)
        let staleNotesURL = rootA.appendingPathComponent("Private Sketch Notes 2.md")
        let protectedOutcome = IPadHandwrittenOCRActionHelper.createLinkedMarkdownNote(
            draft: "Should not leak after lock",
            pageIndex: 1,
            sourceURL: lockedHandwritten.url,
            expectedRoot: rootA,
            workspace: workspace,
            foundation: foundation,
            appLock: controller
        )
        XCTAssertEqual(protectedOutcome, .skipped)
        XCTAssertFalse(fm.fileExists(atPath: staleNotesURL.path))
        XCTAssertNil(foundation.interaction.companionDocumentID)

        // 4. Mid-flight workspace switch aborts without mutating the new workspace.
        workspace.openWorkspaceForUITest(rootB)
        foundation.bindWorkspace(root: rootB, documents: workspace.documents)
        let switchedOutcome = IPadHandwrittenOCRActionHelper.createLinkedMarkdownNote(
            draft: "Should not write into wrong workspace",
            pageIndex: 0,
            sourceURL: openHandwritten.url,
            expectedRoot: rootA,
            workspace: workspace,
            foundation: foundation,
            appLock: controller
        )
        XCTAssertEqual(switchedOutcome, .skipped)
        XCTAssertFalse(fm.fileExists(atPath: rootA.appendingPathComponent("Open Sketch Notes.md").path))
        XCTAssertFalse(fm.fileExists(atPath: rootB.appendingPathComponent("Open Sketch Notes.md").path))
        XCTAssertNil(foundation.interaction.companionDocumentID)

        // 5. Unlocked handwritten note creates an unlocked linked Markdown note.
        workspace.openWorkspaceForUITest(rootA)
        foundation.bindWorkspace(root: rootA, documents: workspace.documents)
        let refreshedOpen = workspace.document(at: openHandwritten.url) ?? openHandwritten
        workspace.selectedDocument = refreshedOpen
        foundation.activatePrimary(refreshedOpen)

        let openOutcome = IPadHandwrittenOCRActionHelper.createLinkedMarkdownNote(
            draft: "Public lecture notes",
            pageIndex: 0,
            sourceURL: refreshedOpen.url,
            expectedRoot: rootA,
            workspace: workspace,
            foundation: foundation,
            appLock: controller
        )
        XCTAssertEqual(openOutcome, .created)
        let openLinkedURL = rootA.appendingPathComponent("Open Sketch Notes.md")
        XCTAssertTrue(fm.fileExists(atPath: openLinkedURL.path))
        XCTAssertFalse(controller.isNoteLocked(openLinkedURL))
        XCTAssertEqual(
            foundation.interaction.companionDocumentID,
            workspace.document(at: openLinkedURL)?.id
        )

        // 6. OCR follow-up controller captures expectedWorkspaceRoot and cancelPending clears it on lock.
        let followUp = IPadHandwrittenOCRFollowUpController()
        var ranFollowUp = false
        followUp.requestCreateLinkedNote(
            draft: "Pending OCR draft",
            pageIndex: 0,
            expectedWorkspaceRoot: rootA,
            dismissSheet: {},
            perform: { _ in ranFollowUp = true }
        )
        XCTAssertTrue(followUp.hasPendingRequest)
        followUp.cancelPending()
        followUp.handleSheetDismissed()
        XCTAssertFalse(followUp.hasPendingRequest)
        XCTAssertFalse(ranFollowUp)
    }

    func testBackgroundOCRCommitRejectsDeletedOrProtectedPagesAndClearsEmptyDraft() {
        let p1 = LeafspanInkPageID(rawValue: "page-1")
        let p2 = LeafspanInkPageID(rawValue: "page-2")
        let pageSize = LeafspanInkCanvasSize(width: 840, height: 1188)
        var desc = LeafspanInkDocumentDescriptor(
            pages: [LeafspanInkPageDescriptor(id: p1, coordinateSpace: .init(canvasSize: pageSize))],
            layers: [LeafspanInkLayerDescriptor(id: LeafspanInkLayerID(rawValue: "layer-1"), pageID: p1)]
        )

        // 1. Deleted page must never be re-populated by a late background OCR completion.
        XCTAssertFalse(
            IPadHandwrittenPageOCRLifecyclePolicy.commitBackgroundOCR(
                recognized: "Stale deleted ink",
                fingerprint: "0123",
                for: p2,
                in: &desc,
                isContentProtected: false
            )
        )
        XCTAssertNil(desc.recognizedTextByPage[p2.rawValue])
        XCTAssertNil(desc.ocrSourceHashesByPage[p2.rawValue])

        // 2. Protected note must never commit OCR results after mid-flight lock.
        XCTAssertFalse(
            IPadHandwrittenPageOCRLifecyclePolicy.commitBackgroundOCR(
                recognized: "Secret ink",
                fingerprint: "0123",
                for: p1,
                in: &desc,
                isContentProtected: true
            )
        )
        XCTAssertNil(desc.recognizedTextByPage[p1.rawValue])

        // 3. Valid unlocked page commits trimmed OCR text and source hash, and empty OCR clears text.
        XCTAssertTrue(
            IPadHandwrittenPageOCRLifecyclePolicy.commitBackgroundOCR(
                recognized: "  Handwritten Summary  \n",
                fingerprint: "abcd",
                for: p1,
                in: &desc,
                isContentProtected: false
            )
        )
        XCTAssertEqual(desc.recognizedTextByPage[p1.rawValue], "Handwritten Summary")
        XCTAssertEqual(desc.ocrSourceHashesByPage[p1.rawValue], "abcd")

        XCTAssertTrue(
            IPadHandwrittenPageOCRLifecyclePolicy.commitBackgroundOCR(
                recognized: "   ",
                fingerprint: "ef01",
                for: p1,
                in: &desc,
                isContentProtected: false
            )
        )
        XCTAssertNil(desc.recognizedTextByPage[p1.rawValue])
        XCTAssertEqual(desc.ocrSourceHashesByPage[p1.rawValue], "ef01")

        XCTAssertTrue(
            IPadHandwrittenPageOCRLifecyclePolicy.shouldDiscardRecognizedSheetOnPageRemoval(
                recognizedTextPageID: p1.rawValue,
                removedPageID: p1
            )
        )
        XCTAssertFalse(
            IPadHandwrittenPageOCRLifecyclePolicy.shouldDiscardRecognizedSheetOnPageRemoval(
                recognizedTextPageID: p2.rawValue,
                removedPageID: p1
            )
        )
    }

    func testHandwrittenAsyncActionPolicyGuardsExportTemplateImportAndPackageLoad() {
        let rootA = URL(fileURLWithPath: "/tmp/workspace-a")
        let rootB = URL(fileURLWithPath: "/tmp/workspace-b")
        let noteA = rootA.appendingPathComponent("Sketch.leafnote")
        let noteB = rootA.appendingPathComponent("Other.leafnote")

        // 1. Page export/copy requires loaded, error-free, unlocked, non-exporting, active page.
        XCTAssertTrue(
            IPadHandwrittenAsyncActionPolicy.canStartPageExport(
                isProtected: false,
                isExporting: false,
                suppressDisappearSave: false,
                hasLoadedPage: true,
                hasPageLoadError: false,
                hasValidPage: true
            )
        )
        XCTAssertFalse(
            IPadHandwrittenAsyncActionPolicy.canStartPageExport(
                isProtected: true,
                isExporting: false,
                suppressDisappearSave: false,
                hasLoadedPage: true,
                hasPageLoadError: false,
                hasValidPage: true
            )
        )
        XCTAssertFalse(
            IPadHandwrittenAsyncActionPolicy.canStartPageExport(
                isProtected: false,
                isExporting: true,
                suppressDisappearSave: false,
                hasLoadedPage: true,
                hasPageLoadError: false,
                hasValidPage: true
            )
        )
        XCTAssertFalse(
            IPadHandwrittenAsyncActionPolicy.canStartPageExport(
                isProtected: false,
                isExporting: false,
                suppressDisappearSave: false,
                hasLoadedPage: false,
                hasPageLoadError: false,
                hasValidPage: true
            )
        )
        XCTAssertFalse(
            IPadHandwrittenAsyncActionPolicy.canStartPageExport(
                isProtected: false,
                isExporting: false,
                suppressDisappearSave: false,
                hasLoadedPage: true,
                hasPageLoadError: true,
                hasValidPage: true
            )
        )

        // 2. Template import requires unlocked, editable, active view.
        XCTAssertTrue(
            IPadHandwrittenAsyncActionPolicy.canStartTemplateImport(
                isProtected: false,
                isReadOnly: false,
                suppressDisappearSave: false
            )
        )
        XCTAssertFalse(
            IPadHandwrittenAsyncActionPolicy.canStartTemplateImport(
                isProtected: true,
                isReadOnly: false,
                suppressDisappearSave: false
            )
        )
        XCTAssertFalse(
            IPadHandwrittenAsyncActionPolicy.canStartTemplateImport(
                isProtected: false,
                isReadOnly: true,
                suppressDisappearSave: false
            )
        )

        // 3. Async commit rejects cancellation, generation mismatch, note/workspace switch, disappear, and AppLock.
        XCTAssertTrue(
            IPadHandwrittenAsyncActionPolicy.canCommitPackageMutation(
                isCancelled: false,
                expectedURL: noteA,
                currentURL: noteA,
                expectedGeneration: 3,
                currentGeneration: 3,
                expectedRoot: rootA,
                currentRoot: rootA,
                suppressDisappearSave: false,
                isProtected: false
            )
        )
        XCTAssertFalse(
            IPadHandwrittenAsyncActionPolicy.canCommitPackageMutation(
                isCancelled: true,
                expectedURL: noteA,
                currentURL: noteA,
                expectedGeneration: 3,
                currentGeneration: 3,
                expectedRoot: rootA,
                currentRoot: rootA,
                suppressDisappearSave: false,
                isProtected: false
            )
        )
        XCTAssertFalse(
            IPadHandwrittenAsyncActionPolicy.canCommitPackageMutation(
                isCancelled: false,
                expectedURL: noteA,
                currentURL: noteA,
                expectedGeneration: 3,
                currentGeneration: 4,
                expectedRoot: rootA,
                currentRoot: rootA,
                suppressDisappearSave: false,
                isProtected: false
            )
        )
        XCTAssertFalse(
            IPadHandwrittenAsyncActionPolicy.canCommitPackageMutation(
                isCancelled: false,
                expectedURL: noteA,
                currentURL: noteB,
                expectedGeneration: 3,
                currentGeneration: 3,
                expectedRoot: rootA,
                currentRoot: rootA,
                suppressDisappearSave: false,
                isProtected: false
            )
        )
        XCTAssertFalse(
            IPadHandwrittenAsyncActionPolicy.canCommitPackageMutation(
                isCancelled: false,
                expectedURL: noteA,
                currentURL: noteA,
                expectedGeneration: 3,
                currentGeneration: 3,
                expectedRoot: rootA,
                currentRoot: rootB,
                suppressDisappearSave: false,
                isProtected: false
            )
        )
        XCTAssertFalse(
            IPadHandwrittenAsyncActionPolicy.canCommitPackageMutation(
                isCancelled: false,
                expectedURL: noteA,
                currentURL: noteA,
                expectedGeneration: 3,
                currentGeneration: 3,
                expectedRoot: rootA,
                currentRoot: rootA,
                suppressDisappearSave: true,
                isProtected: false
            )
        )
        XCTAssertFalse(
            IPadHandwrittenAsyncActionPolicy.canCommitPackageMutation(
                isCancelled: false,
                expectedURL: noteA,
                currentURL: noteA,
                expectedGeneration: 3,
                currentGeneration: 3,
                expectedRoot: rootA,
                currentRoot: rootA,
                suppressDisappearSave: false,
                isProtected: true
            )
        )

        // 4. Package load error ignores CancellationError and stale generations/contexts, but surfaces real active errors.
        XCTAssertTrue(
            IPadHandwrittenAsyncActionPolicy.shouldIgnorePackageLoadError(
                CancellationError(),
                isCancelled: false,
                expectedURL: noteA,
                currentURL: noteA,
                expectedGeneration: 2,
                currentGeneration: 2,
                expectedRoot: rootA,
                currentRoot: rootA
            )
        )
        XCTAssertTrue(
            IPadHandwrittenAsyncActionPolicy.shouldIgnorePackageLoadError(
                CocoaError(.fileReadCorruptFile),
                isCancelled: false,
                expectedURL: noteA,
                currentURL: noteA,
                expectedGeneration: 2,
                currentGeneration: 3,
                expectedRoot: rootA,
                currentRoot: rootA
            )
        )
        XCTAssertFalse(
            IPadHandwrittenAsyncActionPolicy.shouldIgnorePackageLoadError(
                CocoaError(.fileReadCorruptFile),
                isCancelled: false,
                expectedURL: noteA,
                currentURL: noteA,
                expectedGeneration: 2,
                currentGeneration: 2,
                expectedRoot: rootA,
                currentRoot: rootA
            )
        )
    }
}

private final class HandwrittenOCRStubAuthEvaluator: IPadAppLockAuthEvaluating {
    var biometryKind: IPadBiometryKind = .faceID
    func canAuthenticate() -> (available: Bool, errorMessage: String?) { (true, nil) }
    func evaluate(reason: String) async -> IPadAppLockAuthResult { .authenticated }
}
