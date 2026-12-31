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

    func testMenuTitleDisclosesProOnlyWhenLocked() {
        for feature in LeafspanProFeature.allCases {
            XCTAssertEqual(
                LeafspanProAccess.menuTitle("Export PDF", for: feature, unlocked: false, isLocalQA: false),
                "Export PDF · Pro"
            )
            XCTAssertEqual(
                LeafspanProAccess.menuTitle("Export PDF", for: feature, unlocked: true, isLocalQA: false),
                "Export PDF"
            )
            XCTAssertEqual(
                LeafspanProAccess.menuTitle("Export PDF", for: feature, unlocked: false, isLocalQA: true),
                "Export PDF"
            )
        }
    }

    func testStaticCatalogHasLocalizedNonEmptyUniqueEntries() {
        XCTAssertEqual(
            Set(LeafspanProAccess.trustHighlights.map(\.id)).count,
            LeafspanProAccess.trustHighlights.count
        )
        for item in LeafspanProAccess.trustHighlights {
            XCTAssertFalse(item.title(chinese: false).isEmpty)
            XCTAssertFalse(item.title(chinese: true).isEmpty)
            XCTAssertFalse(item.title(language: .japanese).isEmpty)
            XCTAssertNotEqual(item.title(language: .japanese), item.titleEN)
        }

        XCTAssertEqual(
            Set(LeafspanProAccess.benefits.map(\.id)).count,
            LeafspanProAccess.benefits.count
        )
        for benefit in LeafspanProAccess.benefits {
            XCTAssertFalse(benefit.title(chinese: false).isEmpty)
            XCTAssertFalse(benefit.title(chinese: true).isEmpty)
            XCTAssertFalse(benefit.title(language: .japanese).isEmpty)
            XCTAssertNotEqual(benefit.title(language: .japanese), benefit.titleEN)
            XCTAssertFalse(benefit.detail(chinese: false).isEmpty)
            XCTAssertFalse(benefit.detail(chinese: true).isEmpty)
            XCTAssertFalse(benefit.detail(language: .japanese).isEmpty)
            XCTAssertNotEqual(benefit.detail(language: .japanese), benefit.detailEN)
            XCTAssertEqual(benefit.badge(language: .english) == nil, benefit.badge(language: .japanese) == nil)
        }

        XCTAssertEqual(
            Set(LeafspanProAccess.tierComparisonRows.map(\.id)).count,
            LeafspanProAccess.tierComparisonRows.count
        )
        for row in LeafspanProAccess.tierComparisonRows {
            XCTAssertFalse(row.capability(chinese: false).isEmpty)
            XCTAssertFalse(row.capability(chinese: true).isEmpty)
            XCTAssertFalse(row.capability(language: .japanese).isEmpty)
            XCTAssertNotEqual(row.capability(language: .japanese), row.capabilityEN)
            XCTAssertFalse(row.freeTier(chinese: false).isEmpty)
            XCTAssertFalse(row.freeTier(chinese: true).isEmpty)
            XCTAssertFalse(row.freeTier(language: .japanese).isEmpty)
            XCTAssertFalse(row.proTier(chinese: false).isEmpty)
            XCTAssertFalse(row.proTier(chinese: true).isEmpty)
            XCTAssertFalse(row.proTier(language: .japanese).isEmpty)
        }
    }

    func testStatusMessagesLocalizeInEnglishAndChinese() {
        for status in LeafspanProPurchaseStatusMessage.allCases {
            XCTAssertEqual(status.localized(chinese: false), status.rawValue)
            XCTAssertFalse(status.localized(chinese: true).isEmpty)
            XCTAssertNotEqual(status.localized(chinese: true), status.rawValue)
            XCTAssertFalse(status.localized(language: .japanese).isEmpty)
            XCTAssertNotEqual(status.localized(language: .japanese), status.rawValue)
            XCTAssertNotEqual(status.localized(language: .japanese), status.localized(language: .simplifiedChinese))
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
        XCTAssertEqual(
            unavailable.localizedMessage(language: .japanese),
            LeafspanProPurchaseStatusMessage.productUnavailable.localized(language: .japanese)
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

    func testContextualPitchAndOrderedBenefitsHighlightTargetFeature() {
        for feature in LeafspanProFeature.allCases {
            let pitch = LeafspanProAccess.contextualPitch(for: feature)
            XCTAssertEqual(pitch.feature, feature)
            XCTAssertFalse(pitch.headline(chinese: false).isEmpty)
            XCTAssertFalse(pitch.headline(chinese: true).isEmpty)
            XCTAssertFalse(pitch.headline(language: .japanese).isEmpty)
            XCTAssertNotEqual(pitch.headline(language: .japanese), pitch.headlineEN)
            XCTAssertFalse(pitch.body(chinese: false).isEmpty)
            XCTAssertFalse(pitch.body(chinese: true).isEmpty)
            XCTAssertFalse(pitch.body(language: .japanese).isEmpty)
            XCTAssertNotEqual(pitch.body(language: .japanese), pitch.bodyEN)

            let ordered = LeafspanProAccess.orderedBenefits(highlighting: feature)
            XCTAssertEqual(ordered.count, LeafspanProAccess.benefits.count)
            XCTAssertEqual(ordered.first?.feature, feature)
        }

        // International-market-first copy guardrails: no stale v1.4 tags or raw jargon in EN copy.
        for benefit in LeafspanProAccess.benefits {
            XCTAssertFalse(benefit.title(chinese: false).contains(".leafnote"))
            XCTAssertFalse(benefit.detail(chinese: false).contains(".leafnote"))
            XCTAssertFalse(benefit.title(chinese: false).contains("Mistake"))
            XCTAssertFalse(benefit.detail(chinese: false).contains("Mistake"))
            XCTAssertFalse(benefit.badge(chinese: false)?.contains("v1.4") ?? false)
        }
        XCTAssertFalse(LeafspanProAccess.heroHeadline(chinese: false).isEmpty)
        XCTAssertFalse(LeafspanProAccess.heroHeadline(language: .japanese).isEmpty)
        XCTAssertNotEqual(LeafspanProAccess.heroHeadline(language: .japanese), LeafspanProAccess.heroHeadline(language: .english))
        XCTAssertFalse(LeafspanProAccess.heroSubheadline(chinese: false).isEmpty)
        XCTAssertFalse(LeafspanProAccess.heroSubheadline(language: .japanese).isEmpty)
        XCTAssertFalse(LeafspanProAccess.pricingReassurance(chinese: false).isEmpty)
        XCTAssertFalse(LeafspanProAccess.pricingReassurance(language: .japanese).isEmpty)

        XCTAssertEqual(LeafspanStudyLanguage.resolve(locale: Locale(identifier: "ja_JP")), .japanese)
        XCTAssertEqual(LeafspanStudyLanguage.resolve(locale: Locale(identifier: "zh_CN")), .simplifiedChinese)
        XCTAssertEqual(LeafspanStudyLanguage.resolve(locale: Locale(identifier: "en_US")), .english)
    }

    func testCTAStatePreventsUnavailableFlashWhileProductLoads() async {
        // Before loadProduct finishes, CTA must show loading state rather than unavailable error.
        XCTAssertEqual(
            LeafspanProAccess.ctaState(
                isLocalQA: false, unlocked: false, busy: false,
                isLoadingProduct: false, hasAttemptedProductLoad: false, displayPrice: nil
            ),
            .loadingPrice
        )
        XCTAssertEqual(
            LeafspanProAccess.ctaState(
                isLocalQA: false, unlocked: false, busy: false,
                isLoadingProduct: true, hasAttemptedProductLoad: true, displayPrice: nil
            ),
            .loadingPrice
        )
        XCTAssertEqual(
            LeafspanProAccess.ctaState(
                isLocalQA: false, unlocked: false, busy: false,
                isLoadingProduct: false, hasAttemptedProductLoad: true, displayPrice: "$13.99"
            ),
            .ready(displayPrice: "$13.99")
        )
        XCTAssertEqual(
            LeafspanProAccess.ctaState(
                isLocalQA: false, unlocked: false, busy: false,
                isLoadingProduct: false, hasAttemptedProductLoad: true, displayPrice: nil
            ),
            .unavailable
        )
        XCTAssertEqual(
            LeafspanProAccess.ctaState(
                isLocalQA: false, unlocked: true, busy: false,
                isLoadingProduct: false, hasAttemptedProductLoad: false, displayPrice: nil
            ),
            .unlocked
        )
        XCTAssertEqual(
            LeafspanProAccess.ctaState(
                isLocalQA: true, unlocked: false, busy: false,
                isLoadingProduct: false, hasAttemptedProductLoad: false, displayPrice: nil
            ),
            .localQA
        )

        let store = LeafspanProPurchases(
            isLocalQA: false,
            backend: makeBackend(fetchProduct: { nil }, checkEntitlement: { false })
        )
        XCTAssertEqual(store.ctaState, .loadingPrice)
        XCTAssertFalse(store.hasAttemptedProductLoad)
        await store.loadProduct()
        XCTAssertFalse(store.isLoadingProduct)
        XCTAssertTrue(store.hasAttemptedProductLoad)
        XCTAssertEqual(store.ctaState, .unavailable)
    }

    func testTransactionUpdateFilterAcceptsOnlyLeafspanProNonConsumable() {
        XCTAssertTrue(
            LeafspanProPurchases.shouldHandleTransactionUpdate(
                productID: LeafspanProAccess.productID,
                productType: .nonConsumable
            )
        )
        XCTAssertFalse(
            LeafspanProPurchases.shouldHandleTransactionUpdate(
                productID: "com.moretea.pks.notes.other",
                productType: .nonConsumable
            )
        )
        XCTAssertFalse(
            LeafspanProPurchases.shouldHandleTransactionUpdate(
                productID: LeafspanProAccess.productID,
                productType: .consumable
            )
        )
        XCTAssertFalse(
            LeafspanProPurchases.shouldHandleTransactionUpdate(
                productID: LeafspanProAccess.productID,
                productType: .autoRenewable
            )
        )
        XCTAssertFalse(
            LeafspanProPurchases.shouldHandleTransactionUpdate(
                productID: LeafspanProAccess.productID,
                productType: .nonRenewable
            )
        )
    }

    func testUserCancelledErrorsClassifyDistinctlyFromNetworkOrStoreFailures() async {
        XCTAssertTrue(LeafspanProPurchases.isUserCancelledError(CancellationError()))
        XCTAssertTrue(LeafspanProPurchases.isUserCancelledError(StoreKitError.userCancelled))
        XCTAssertFalse(LeafspanProPurchases.isUserCancelledError(StubError.failed))
        XCTAssertFalse(LeafspanProPurchases.isUserCancelledError(StoreKitError.unknown))

        XCTAssertEqual(
            LeafspanProPurchases.statusMessage(forPurchaseError: StoreKitError.userCancelled),
            .purchaseCancelled
        )
        XCTAssertEqual(
            LeafspanProPurchases.statusMessage(forPurchaseError: CancellationError()),
            .purchaseCancelled
        )
        XCTAssertEqual(
            LeafspanProPurchases.statusMessage(forPurchaseError: StubError.failed),
            .purchaseFailed
        )

        let cancelledRestore = LeafspanProPurchases(
            isLocalQA: false,
            backend: makeBackend(
                checkEntitlement: { false },
                syncAppStore: { throw StoreKitError.userCancelled }
            )
        )
        await cancelledRestore.restore()
        XCTAssertFalse(cancelledRestore.busy)
        XCTAssertFalse(cancelledRestore.unlocked)
        XCTAssertEqual(cancelledRestore.statusMessage, .restoreCancelled)

        let taskCancelledRestore = LeafspanProPurchases(
            isLocalQA: false,
            backend: makeBackend(
                checkEntitlement: { false },
                syncAppStore: { throw CancellationError() }
            )
        )
        await taskCancelledRestore.restore()
        XCTAssertFalse(taskCancelledRestore.busy)
        XCTAssertEqual(taskCancelledRestore.statusMessage, .restoreCancelled)
    }

    func testPaywallCopyUsesUnifiedFolderZeroLockInRemovesStaleV15BadgesAndProvidesTrustLinks() {
        for language in LeafspanStudyLanguage.allCases {
            let subheadline = LeafspanProAccess.heroSubheadline(language: language)
            XCTAssertFalse(subheadline.localizedCaseInsensitiveContains("100% local"))
            XCTAssertFalse(subheadline.contains("100%ローカル"))
            XCTAssertFalse(LeafspanProAccess.purchaseDisclosure(language: language).isEmpty)
            XCTAssertFalse(LeafspanProAccess.privacyLinkTitle(language: language).isEmpty)
            XCTAssertFalse(LeafspanProAccess.supportLinkTitle(language: language).isEmpty)
            XCTAssertFalse(LeafspanProAccess.refreshEntitlementTitle(language: language).isEmpty)
        }

        XCTAssertEqual(LeafspanProAccess.privacyPolicyURL.scheme, "https")
        XCTAssertEqual(LeafspanProAccess.supportURL.scheme, "https")

        for item in LeafspanProAccess.trustHighlights {
            XCTAssertFalse(item.titleEN.localizedCaseInsensitiveContains("100% local"))
        }

        for benefit in LeafspanProAccess.benefits {
            for language in LeafspanStudyLanguage.allCases {
                if let badge = benefit.badge(language: language) {
                    XCTAssertFalse(badge.localizedCaseInsensitiveContains("v1.5"))
                }
            }
        }
    }

    func testVerifyEntitlementStatusReportsActiveOrInactiveAndRespectsLocalQA() async {
        final class EntitlementState: @unchecked Sendable {
            var entitled = false
        }
        let state = EntitlementState()
        let store = LeafspanProPurchases(
            isLocalQA: false,
            backend: makeBackend(checkEntitlement: { state.entitled })
        )

        await store.verifyEntitlementStatus()
        XCTAssertFalse(store.busy)
        XCTAssertFalse(store.unlocked)
        XCTAssertEqual(store.statusMessage, .entitlementNotActive)

        state.entitled = true
        await store.verifyEntitlementStatus()
        XCTAssertFalse(store.busy)
        XCTAssertTrue(store.unlocked)
        XCTAssertEqual(store.statusMessage, .entitlementUpToDate)

        let qaStore = LeafspanProPurchases(
            isLocalQA: true,
            backend: makeBackend(checkEntitlement: { false })
        )
        await qaStore.verifyEntitlementStatus()
        XCTAssertNil(qaStore.statusMessage)
    }
}
