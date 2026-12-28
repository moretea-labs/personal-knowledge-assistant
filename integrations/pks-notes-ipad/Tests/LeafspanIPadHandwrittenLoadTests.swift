import Foundation
import LeafspanShared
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
}
