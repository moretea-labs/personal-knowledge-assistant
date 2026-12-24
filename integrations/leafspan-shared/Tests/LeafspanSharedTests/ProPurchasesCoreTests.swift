import Foundation
import StoreKit
import XCTest
@testable import LeafspanShared

@MainActor
final class ProPurchasesCoreTests: XCTestCase {
    private enum StubError: Error {
        case failed
    }

    private func makeBackend(
        fetchProduct: @escaping @MainActor @Sendable () async throws -> Product? = { nil },
        checkEntitlement: @escaping @MainActor @Sendable () async -> Bool = { false },
        syncAppStore: @escaping @MainActor @Sendable () async throws -> Void = {}
    ) -> LeafspanProPurchases.StoreBackend {
        LeafspanProPurchases.StoreBackend(
            observeUpdates: { _, _ in Task {} },
            fetchProduct: fetchProduct,
            checkEntitlement: checkEntitlement,
            purchaseProduct: { _ in .userCancelled },
            syncAppStore: syncAppStore
        )
    }

    func testAccessRulesAndBadgesRespectUnlockedAndLocalQA() {
        for feature in LeafspanProFeature.allCases {
            XCTAssertFalse(LeafspanProAccess.allows(feature, unlocked: false, isLocalQA: false))
            XCTAssertTrue(LeafspanProAccess.shouldShowProBadge(for: feature, unlocked: false, isLocalQA: false))

            XCTAssertTrue(LeafspanProAccess.allows(feature, unlocked: true, isLocalQA: false))
            XCTAssertFalse(LeafspanProAccess.shouldShowProBadge(for: feature, unlocked: true, isLocalQA: false))

            XCTAssertTrue(LeafspanProAccess.allows(feature, unlocked: false, isLocalQA: true))
            XCTAssertFalse(LeafspanProAccess.shouldShowProBadge(for: feature, unlocked: false, isLocalQA: true))
        }
        XCTAssertEqual(LeafspanProAccess.productID, "com.moretea.pks.notes.pro")
    }

    func testStaticCatalogHasLocalizedNonEmptyUniqueEntries() {
        XCTAssertEqual(
            Set(LeafspanProAccess.trustHighlights.map(\.id)).count,
            LeafspanProAccess.trustHighlights.count
        )
        for item in LeafspanProAccess.trustHighlights {
            XCTAssertFalse(item.title(chinese: false).isEmpty)
            XCTAssertFalse(item.title(chinese: true).isEmpty)
        }

        XCTAssertEqual(
            Set(LeafspanProAccess.benefits.map(\.id)).count,
            LeafspanProAccess.benefits.count
        )
        for benefit in LeafspanProAccess.benefits {
            XCTAssertFalse(benefit.title(chinese: false).isEmpty)
            XCTAssertFalse(benefit.title(chinese: true).isEmpty)
            XCTAssertFalse(benefit.detail(chinese: false).isEmpty)
            XCTAssertFalse(benefit.detail(chinese: true).isEmpty)
        }

        XCTAssertEqual(
            Set(LeafspanProAccess.tierComparisonRows.map(\.id)).count,
            LeafspanProAccess.tierComparisonRows.count
        )
        for row in LeafspanProAccess.tierComparisonRows {
            XCTAssertFalse(row.capability(chinese: false).isEmpty)
            XCTAssertFalse(row.capability(chinese: true).isEmpty)
            XCTAssertFalse(row.freeTier(chinese: false).isEmpty)
            XCTAssertFalse(row.freeTier(chinese: true).isEmpty)
            XCTAssertFalse(row.proTier(chinese: false).isEmpty)
            XCTAssertFalse(row.proTier(chinese: true).isEmpty)
        }
    }

    func testStatusMessagesLocalizeInEnglishAndChinese() {
        for status in LeafspanProPurchaseStatusMessage.allCases {
            XCTAssertEqual(status.localized(chinese: false), status.rawValue)
            XCTAssertFalse(status.localized(chinese: true).isEmpty)
            XCTAssertNotEqual(status.localized(chinese: true), status.rawValue)
        }
    }

    func testStartAndLoadProductHandleUnavailableAndFailureWithoutCrashing() async {
        let unavailable = LeafspanProPurchases(
            isLocalQA: false,
            backend: makeBackend(fetchProduct: { nil }, checkEntitlement: { false })
        )
        await unavailable.start()
        XCTAssertFalse(unavailable.unlocked)
        XCTAssertEqual(unavailable.statusMessage, .productUnavailable)
        XCTAssertEqual(unavailable.message, LeafspanProPurchaseStatusMessage.productUnavailable.rawValue)
        XCTAssertEqual(
            unavailable.localizedMessage(chinese: true),
            LeafspanProPurchaseStatusMessage.productUnavailable.localized(chinese: true)
        )

        let failing = LeafspanProPurchases(
            isLocalQA: false,
            backend: makeBackend(fetchProduct: { throw StubError.failed }, checkEntitlement: { false })
        )
        await failing.loadProduct()
        XCTAssertEqual(failing.statusMessage, .productLoadFailed)
    }

    func testRefreshEntitlementClearsStaleStatusOnTransitions() async {
        @MainActor
        final class Flag {
            var value = false
        }
        let entitled = Flag()
        let store = LeafspanProPurchases(
            isLocalQA: false,
            backend: makeBackend(
                fetchProduct: { nil },
                checkEntitlement: { entitled.value }
            )
        )

        await store.loadProduct()
        XCTAssertEqual(store.statusMessage, .productUnavailable)

        entitled.value = true
        await store.refreshEntitlement()
        XCTAssertTrue(store.unlocked)
        XCTAssertNil(store.statusMessage)

        await store.restore()
        XCTAssertEqual(store.statusMessage, .purchaseRestored)

        entitled.value = false
        await store.refreshEntitlement()
        XCTAssertFalse(store.unlocked)
        XCTAssertNil(store.statusMessage)
    }

    func testRestoreReportsNoPurchaseOrFailureAndSkipsWhenLocalQA() async {
        let noPurchase = LeafspanProPurchases(
            isLocalQA: false,
            backend: makeBackend(checkEntitlement: { false })
        )
        await noPurchase.restore()
        XCTAssertFalse(noPurchase.unlocked)
        XCTAssertEqual(noPurchase.statusMessage, .noPurchaseFound)

        let failingRestore = LeafspanProPurchases(
            isLocalQA: false,
            backend: makeBackend(
                checkEntitlement: { false },
                syncAppStore: { throw StubError.failed }
            )
        )
        await failingRestore.restore()
        XCTAssertFalse(failingRestore.unlocked)
        XCTAssertEqual(failingRestore.statusMessage, .restoreFailed)

        @MainActor
        final class CallCounter {
            var count = 0
        }
        let calls = CallCounter()
        let qaStore = LeafspanProPurchases(
            isLocalQA: true,
            backend: makeBackend(
                fetchProduct: {
                    calls.count += 1
                    return nil
                },
                syncAppStore: {
                    calls.count += 1
                }
            )
        )
        await qaStore.start()
        await qaStore.loadProduct()
        await qaStore.restore()
        XCTAssertEqual(calls.count, 0)
        XCTAssertTrue(qaStore.allows(.mindMap))
        XCTAssertFalse(qaStore.shouldShowProBadge(for: .mindMap))
    }
}
