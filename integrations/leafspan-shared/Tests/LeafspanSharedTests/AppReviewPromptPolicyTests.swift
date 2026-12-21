import Foundation
import XCTest
@testable import LeafspanShared

@MainActor
final class AppReviewPromptPolicyTests: XCTestCase {
    private static let quietReadiness = AppReviewPromptPolicy.PresentationReadiness(
        hasCompletedInitialLaunch: true,
        isActiveScene: true,
        hasLoadedWorkspace: true,
        isLoading: false,
        hasError: false,
        isEditingOrTyping: false,
        hasPendingMutations: false,
        isPresentingAnotherFlow: false
    )

    private func makeDefaults() -> (UserDefaults, String) {
        let suiteName = "leafspan.AppReviewPromptPolicyTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return (defaults, suiteName)
    }

    func testProductionConfigurationAndReviewURL() {
        XCTAssertEqual(AppReviewPromptPolicy.appStoreID, "6831932674")
        XCTAssertEqual(AppReviewPromptPolicy.reviewURL.scheme, "https")
        XCTAssertEqual(AppReviewPromptPolicy.reviewURL.host, "apps.apple.com")
        XCTAssertEqual(AppReviewPromptPolicy.reviewURL.path, "/app/id6831932674")
        XCTAssertEqual(AppReviewPromptPolicy.reviewURL.query, "action=write-review")
        XCTAssertEqual(AppReviewPromptPolicy.Configuration.production.requiredPositiveMilestones, 3)
        XCTAssertEqual(AppReviewPromptPolicy.Configuration.production.minimumEngagementAge, 3 * 24 * 60 * 60)
        XCTAssertEqual(AppReviewPromptPolicy.Configuration.production.minimumAttemptInterval, 365 * 24 * 60 * 60)
    }

    func testRequiresThreeMilestonesAndThreeDayEngagementAge() {
        let (defaults, suiteName) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var now = Date(timeIntervalSince1970: 1_800_000_000)
        let policy = AppReviewPromptPolicy(
            defaults: defaults,
            configuration: .production,
            nowProvider: { now },
            appVersionProvider: { "1.2" },
            automatedTestGuard: { false }
        )

        // 2 milestones are not enough even after 3 days.
        for _ in 0..<2 {
            XCTAssertFalse(policy.recordPositiveMilestone())
        }
        now = now.addingTimeInterval(3 * 24 * 60 * 60)
        XCTAssertFalse(policy.canRequestNow(when: Self.quietReadiness))
        XCTAssertFalse(policy.claimRequestIfEligible(when: Self.quietReadiness))

        // Reset and record 3 milestones on day 0.
        defaults.removePersistentDomain(forName: suiteName)
        now = Date(timeIntervalSince1970: 1_800_000_000)
        for _ in 0..<3 {
            XCTAssertFalse(policy.recordPositiveMilestone())
        }

        // Day 2.99 is still too early.
        now = now.addingTimeInterval(3 * 24 * 60 * 60 - 60)
        XCTAssertFalse(policy.canRequestNow(when: Self.quietReadiness))
        XCTAssertFalse(policy.claimRequestIfEligible(when: Self.quietReadiness))

        // Exactly 3 days later -> eligible and claimed once.
        now = now.addingTimeInterval(60)
        XCTAssertTrue(policy.canRequestNow(when: Self.quietReadiness))
        XCTAssertTrue(policy.claimRequestIfEligible(when: Self.quietReadiness))
        XCTAssertFalse(policy.claimRequestIfEligible(when: Self.quietReadiness))
    }

    func testEnforcesVersionUniquenessAndOneYearCooldown() {
        let (defaults, suiteName) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var now = Date(timeIntervalSince1970: 1_800_000_000)
        var version = "1.2.0"
        let policy = AppReviewPromptPolicy(
            defaults: defaults,
            configuration: .production,
            nowProvider: { now },
            appVersionProvider: { version },
            automatedTestGuard: { false }
        )

        for _ in 0..<3 {
            _ = policy.recordPositiveMilestone()
        }
        now = now.addingTimeInterval(3 * 24 * 60 * 60)
        XCTAssertTrue(policy.claimRequestIfEligible(when: Self.quietReadiness))

        // Same version after 365+ days must still be blocked.
        now = now.addingTimeInterval(370 * 24 * 60 * 60)
        XCTAssertFalse(policy.claimRequestIfEligible(when: Self.quietReadiness))

        // New version within 365 days of last attempt must still be blocked.
        now = Date(timeIntervalSince1970: 1_800_000_000 + 3 * 24 * 60 * 60 + 364 * 24 * 60 * 60)
        version = "1.2.1"
        XCTAssertFalse(policy.claimRequestIfEligible(when: Self.quietReadiness))

        // New version after 365 days is allowed.
        now = now.addingTimeInterval(24 * 60 * 60)
        XCTAssertTrue(policy.claimRequestIfEligible(when: Self.quietReadiness))
        XCTAssertFalse(policy.claimRequestIfEligible(when: Self.quietReadiness))
    }

    func testBlocksMissingOrWhitespaceAppVersion() {
        let (defaults, suiteName) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let policy = AppReviewPromptPolicy(
            defaults: defaults,
            configuration: .init(
                requiredPositiveMilestones: 1,
                minimumEngagementAge: 0,
                minimumAttemptInterval: 0
            ),
            nowProvider: { now },
            appVersionProvider: { "   " },
            automatedTestGuard: { false }
        )

        _ = policy.recordPositiveMilestone()
        XCTAssertFalse(policy.canRequestNow(when: Self.quietReadiness))
        XCTAssertFalse(policy.claimRequestIfEligible(when: Self.quietReadiness))
    }

    func testQuietStateChecksBlockEveryNonQuietConditionWithoutConsumingAttempt() {
        let (defaults, suiteName) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let policy = AppReviewPromptPolicy(
            defaults: defaults,
            configuration: .init(
                requiredPositiveMilestones: 1,
                minimumEngagementAge: 0,
                minimumAttemptInterval: 0
            ),
            nowProvider: { now },
            appVersionProvider: { "1.2" },
            automatedTestGuard: { false }
        )
        _ = policy.recordPositiveMilestone()

        let nonQuietCases: [AppReviewPromptPolicy.PresentationReadiness] = [
            .init(hasCompletedInitialLaunch: false, isActiveScene: true, hasLoadedWorkspace: true, isLoading: false, hasError: false, isEditingOrTyping: false, hasPendingMutations: false, isPresentingAnotherFlow: false),
            .init(hasCompletedInitialLaunch: true, isActiveScene: false, hasLoadedWorkspace: true, isLoading: false, hasError: false, isEditingOrTyping: false, hasPendingMutations: false, isPresentingAnotherFlow: false),
            .init(hasCompletedInitialLaunch: true, isActiveScene: true, hasLoadedWorkspace: false, isLoading: false, hasError: false, isEditingOrTyping: false, hasPendingMutations: false, isPresentingAnotherFlow: false),
            .init(hasCompletedInitialLaunch: true, isActiveScene: true, hasLoadedWorkspace: true, isLoading: true, hasError: false, isEditingOrTyping: false, hasPendingMutations: false, isPresentingAnotherFlow: false),
            .init(hasCompletedInitialLaunch: true, isActiveScene: true, hasLoadedWorkspace: true, isLoading: false, hasError: true, isEditingOrTyping: false, hasPendingMutations: false, isPresentingAnotherFlow: false),
            .init(hasCompletedInitialLaunch: true, isActiveScene: true, hasLoadedWorkspace: true, isLoading: false, hasError: false, isEditingOrTyping: true, hasPendingMutations: false, isPresentingAnotherFlow: false),
            .init(hasCompletedInitialLaunch: true, isActiveScene: true, hasLoadedWorkspace: true, isLoading: false, hasError: false, isEditingOrTyping: false, hasPendingMutations: true, isPresentingAnotherFlow: false),
            .init(hasCompletedInitialLaunch: true, isActiveScene: true, hasLoadedWorkspace: true, isLoading: false, hasError: false, isEditingOrTyping: false, hasPendingMutations: false, isPresentingAnotherFlow: true),
        ]

        for readiness in nonQuietCases {
            XCTAssertFalse(readiness.isQuiet)
            XCTAssertFalse(policy.claimRequestIfEligible(when: readiness))
        }

        // Because none of the non-quiet states consumed the attempt, a subsequent quiet state succeeds.
        XCTAssertTrue(policy.claimRequestIfEligible(when: Self.quietReadiness))
    }

    func testAutomatedTestGuardDetectsEnvAndArgsAndBlocksPolicy() {
        XCTAssertTrue(
            AppReviewPromptPolicy.isRunningAutomatedTests(
                environment: ["XCTestConfigurationFilePath": "/tmp/test.xctestconfiguration"],
                arguments: []
            )
        )
        XCTAssertTrue(
            AppReviewPromptPolicy.isRunningAutomatedTests(
                environment: ["LEAFSPAN_UITEST": "1"],
                arguments: []
            )
        )
        XCTAssertTrue(
            AppReviewPromptPolicy.isRunningAutomatedTests(
                environment: [:],
                arguments: ["Leafspan", "-LEAFSPAN_UITEST_WORKSPACE", "/tmp/ws"]
            )
        )
        XCTAssertTrue(
            AppReviewPromptPolicy.isRunningAutomatedTests(
                environment: [:],
                arguments: ["Leafspan", "-UITesting"]
            )
        )
        XCTAssertFalse(
            AppReviewPromptPolicy.isRunningAutomatedTests(
                environment: [:],
                arguments: ["Leafspan"]
            )
        )

        let (defaults, suiteName) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let guardedPolicy = AppReviewPromptPolicy(
            defaults: defaults,
            configuration: .init(
                requiredPositiveMilestones: 1,
                minimumEngagementAge: 0,
                minimumAttemptInterval: 0
            ),
            nowProvider: { now },
            appVersionProvider: { "1.2" },
            automatedTestGuard: { true }
        )

        XCTAssertFalse(guardedPolicy.recordPositiveMilestone())
        XCTAssertFalse(guardedPolicy.canRequestNow(when: Self.quietReadiness))
        XCTAssertFalse(guardedPolicy.claimRequestIfEligible(when: Self.quietReadiness))
    }

    func testPersistsAcrossPolicyInstances() {
        let (defaults, suiteName) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var now = Date(timeIntervalSince1970: 1_800_000_000)
        let firstInstance = AppReviewPromptPolicy(
            defaults: defaults,
            configuration: .production,
            nowProvider: { now },
            appVersionProvider: { "1.2" },
            automatedTestGuard: { false }
        )
        for _ in 0..<3 {
            _ = firstInstance.recordPositiveMilestone()
        }

        now = now.addingTimeInterval(3 * 24 * 60 * 60)
        let relaunchedInstance = AppReviewPromptPolicy(
            defaults: defaults,
            configuration: .production,
            nowProvider: { now },
            appVersionProvider: { "1.2" },
            automatedTestGuard: { false }
        )
        XCTAssertTrue(relaunchedInstance.claimRequestIfEligible(when: Self.quietReadiness))
        XCTAssertFalse(relaunchedInstance.claimRequestIfEligible(when: Self.quietReadiness))
    }
}
