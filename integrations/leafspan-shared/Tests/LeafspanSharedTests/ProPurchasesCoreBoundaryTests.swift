import Foundation
import StoreKit
import XCTest
@testable import LeafspanShared

@MainActor
final class ProPurchasesCoreBoundaryTests: XCTestCase {
    private enum StubError: Error {
        case failed
    }

    private final class CallBox: @unchecked Sendable {
        var count = 0
    }

    private final class BoolBox: @unchecked Sendable {
        var value = false
    }

    private final class CallbackBox: @unchecked Sendable {
        var onVerified: (@MainActor @Sendable () async -> Void)?
        var onUnverified: (@MainActor @Sendable () async -> Void)?
    }

    private func makeBackend(
        observeUpdates: @escaping @MainActor @Sendable (
            _ onVerified: @escaping @MainActor @Sendable () async -> Void,
            _ onUnverified: @escaping @MainActor @Sendable () async -> Void
        ) -> Task<Void, Never> = { _, _ in Task {} },
        fetchProduct: @escaping @MainActor @Sendable () async throws -> Product? = { nil },
        checkEntitlement: @escaping @MainActor @Sendable () async -> Bool = { false },
        syncAppStore: @escaping @MainActor @Sendable () async throws -> Void = {}
    ) -> LeafspanProPurchases.StoreBackend {
        LeafspanProPurchases.StoreBackend(
            observeUpdates: observeUpdates,
            fetchProduct: fetchProduct,
            checkEntitlement: checkEntitlement,
            purchaseProduct: { _ in .userCancelled },
            syncAppStore: syncAppStore
        )
    }

    func testBenefitBadgeLocalizationCoversPresentAndNilBadges() {
        let badges = LeafspanProAccess.benefits
        XCTAssertFalse(badges.isEmpty)

        var sawPresentBadge = false
        var sawNilBadge = false
        for benefit in badges {
            let en = benefit.badge(chinese: false)
            let zh = benefit.badge(chinese: true)
            XCTAssertEqual(en == nil, zh == nil, "Badge presence must match across locales for \(benefit.id)")
            if let en, let zh {
                sawPresentBadge = true
                XCTAssertFalse(en.isEmpty)
                XCTAssertFalse(zh.isEmpty)
            } else {
                sawNilBadge = true
            }
        }
        XCTAssertTrue(sawPresentBadge)
        XCTAssertTrue(sawNilBadge)
    }

    func testStartIsIdempotentAndSkipsProductLoadWhenAlreadyUnlocked() async {
        let observeCalls = CallBox()
        let fetchCalls = CallBox()
        let store = LeafspanProPurchases(
            isLocalQA: false,
            backend: makeBackend(
                observeUpdates: { _, _ in
                    observeCalls.count += 1
                    return Task {}
                },
                fetchProduct: {
                    fetchCalls.count += 1
                    return nil
                },
                checkEntitlement: { true }
            )
        )

        await store.start()
        await store.start()

        XCTAssertEqual(observeCalls.count, 1)
        XCTAssertEqual(fetchCalls.count, 0)
        XCTAssertTrue(store.unlocked)
        XCTAssertNil(store.statusMessage)
    }

    func testObserveUpdatesCallbacksHandleVerifiedAndUnverifiedTransitions() async {
        let entitled = BoolBox()
        let callbacks = CallbackBox()
        let store = LeafspanProPurchases(
            isLocalQA: false,
            backend: makeBackend(
                observeUpdates: { onVerified, onUnverified in
                    callbacks.onVerified = onVerified
                    callbacks.onUnverified = onUnverified
                    return Task {}
                },
                fetchProduct: { nil },
                checkEntitlement: { entitled.value }
            )
        )

        await store.start()
        XCTAssertFalse(store.unlocked)
        XCTAssertEqual(store.statusMessage, .productUnavailable)

        // While locked, an unverified update sets .transactionUnverified.
        await callbacks.onUnverified?()
        XCTAssertEqual(store.statusMessage, .transactionUnverified)
        XCTAssertEqual(store.message, LeafspanProPurchaseStatusMessage.transactionUnverified.rawValue)

        // Verified update refreshes entitlement and clears transient error status.
        entitled.value = true
        await callbacks.onVerified?()
        XCTAssertTrue(store.unlocked)
        XCTAssertNil(store.statusMessage)

        // While already unlocked, an unverified update must not overwrite state with an error.
        await callbacks.onUnverified?()
        XCTAssertTrue(store.unlocked)
        XCTAssertNil(store.statusMessage)

        // Revocation transitions back to locked cleanly.
        entitled.value = false
        await callbacks.onVerified?()
        XCTAssertFalse(store.unlocked)
        XCTAssertNil(store.statusMessage)
    }

    func testLoadProductCoalescesConcurrentRequests() async {
        let fetchCalls = CallBox()
        let store = LeafspanProPurchases(
            isLocalQA: false,
            backend: makeBackend(
                fetchProduct: {
                    fetchCalls.count += 1
                    try? await Task.sleep(nanoseconds: 50_000_000)
                    return nil
                },
                checkEntitlement: { false }
            )
        )

        async let first: Void = store.loadProduct()
        async let second: Void = store.loadProduct()
        async let third: Void = store.loadProduct()
        _ = await (first, second, third)

        XCTAssertEqual(fetchCalls.count, 1)
        XCTAssertEqual(store.statusMessage, .productUnavailable)
    }

    func testLoadProductWhenUnlockedClearsTransientErrorsAndSuppressesFailures() async {
        let entitled = BoolBox()
        let shouldThrow = BoolBox()
        let store = LeafspanProPurchases(
            isLocalQA: false,
            backend: makeBackend(
                fetchProduct: {
                    if shouldThrow.value {
                        throw StubError.failed
                    }
                    return nil
                },
                checkEntitlement: { entitled.value }
            )
        )

        // While locked, nil fetch sets .productUnavailable.
        await store.loadProduct()
        XCTAssertEqual(store.statusMessage, .productUnavailable)

        // Unlocking and restoring sets .purchaseRestored; nil/throwing loadProduct must preserve it.
        entitled.value = true
        await store.restore()
        XCTAssertTrue(store.unlocked)
        XCTAssertEqual(store.statusMessage, .purchaseRestored)

        await store.loadProduct()
        XCTAssertEqual(store.statusMessage, .purchaseRestored)

        shouldThrow.value = true
        await store.loadProduct()
        XCTAssertEqual(store.statusMessage, .purchaseRestored)
    }

    func testRefreshEntitlementPreservesOrClearsStatusAccordingToVerificationState() async {
        let entitled = BoolBox()
        let store = LeafspanProPurchases(
            isLocalQA: false,
            backend: makeBackend(
                fetchProduct: { throw StubError.failed },
                checkEntitlement: { entitled.value },
                syncAppStore: { throw StubError.failed }
            )
        )

        // Locked: .restoreFailed and .productLoadFailed stay visible across locked refreshes.
        await store.restore()
        XCTAssertEqual(store.statusMessage, .restoreFailed)
        await store.refreshEntitlement()
        XCTAssertEqual(store.statusMessage, .restoreFailed)

        await store.loadProduct()
        XCTAssertEqual(store.statusMessage, .productLoadFailed)
        await store.refreshEntitlement()
        XCTAssertEqual(store.statusMessage, .productLoadFailed)

        // Becoming entitled clears error statuses including .restoreCancelled.
        let cancelledRestoreStore = LeafspanProPurchases(
            isLocalQA: false,
            backend: makeBackend(
                fetchProduct: { nil },
                checkEntitlement: { entitled.value },
                syncAppStore: { throw StoreKitError.userCancelled }
            )
        )
        await cancelledRestoreStore.restore()
        XCTAssertEqual(cancelledRestoreStore.statusMessage, .restoreCancelled)
        entitled.value = true
        await cancelledRestoreStore.refreshEntitlement()
        XCTAssertTrue(cancelledRestoreStore.unlocked)
        XCTAssertNil(cancelledRestoreStore.statusMessage)

        entitled.value = false
        // Becoming entitled clears error statuses.
        entitled.value = true
        await store.refreshEntitlement()
        XCTAssertTrue(store.unlocked)
        XCTAssertNil(store.statusMessage)
    }

    func testPurchaseReturnsEarlyWhenLocalQAOrProductUnavailableAndResetsBusy() async {
        let fetchCalls = CallBox()
        let qaStore = LeafspanProPurchases(
            isLocalQA: true,
            backend: makeBackend(fetchProduct: {
                fetchCalls.count += 1
                return nil
            })
        )
        await qaStore.purchase()
        XCTAssertEqual(fetchCalls.count, 0)
        XCTAssertFalse(qaStore.busy)
        XCTAssertNil(qaStore.statusMessage)

        let unavailableStore = LeafspanProPurchases(
            isLocalQA: false,
            backend: makeBackend(fetchProduct: {
                fetchCalls.count += 1
                return nil
            })
        )
        await unavailableStore.purchase()
        XCTAssertEqual(fetchCalls.count, 1)
        XCTAssertFalse(unavailableStore.busy)
        XCTAssertEqual(unavailableStore.statusMessage, .productUnavailable)
    }

    func testRestoreAlwaysResetsBusyOnSuccessAndFailure() async {
        let shouldThrow = BoolBox()
        let store = LeafspanProPurchases(
            isLocalQA: false,
            backend: makeBackend(
                checkEntitlement: { false },
                syncAppStore: {
                    if shouldThrow.value {
                        throw StubError.failed
                    }
                }
            )
        )

        await store.restore()
        XCTAssertFalse(store.busy)
        XCTAssertEqual(store.statusMessage, .noPurchaseFound)

        shouldThrow.value = true
        await store.restore()
        XCTAssertFalse(store.busy)
        XCTAssertEqual(store.statusMessage, .restoreFailed)
    }

    func testProBadgeDefaultAndCompactInitialization() {
        let regular = LeafspanProBadge()
        let compact = LeafspanProBadge(compact: true)
        XCTAssertFalse(regular.compact)
        XCTAssertTrue(compact.compact)
    }
}
