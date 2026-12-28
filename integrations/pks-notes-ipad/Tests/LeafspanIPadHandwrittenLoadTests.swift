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
}
