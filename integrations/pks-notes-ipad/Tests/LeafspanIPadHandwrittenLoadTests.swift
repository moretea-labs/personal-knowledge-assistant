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
}
