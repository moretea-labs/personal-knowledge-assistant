import Foundation
import Testing
@testable import LeafspanShared

@Suite("App Review Prompt Policy Boundary Tests")
@MainActor
struct AppReviewPromptPolicyBoundaryTests {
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
        let suiteName = "leafspan.AppReviewPromptPolicyBoundaryTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return (defaults, suiteName)
    }

    @Test("Non-positive milestone threshold and negative intervals clamp safely to 1 and 0")
    func clampsNonPositiveConfigurationValues() {
        let (defaults, suiteName) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let policy = AppReviewPromptPolicy(
            defaults: defaults,
            configuration: .init(
                requiredPositiveMilestones: -3,
                minimumEngagementAge: -60,
                minimumAttemptInterval: -60
            ),
            nowProvider: { now },
            appVersionProvider: { "1.5" },
            automatedTestGuard: { false }
        )

        #expect(!policy.canRequestNow(when: Self.quietReadiness))
        #expect(policy.recordPositiveMilestone())
        #expect(policy.canRequestNow(when: Self.quietReadiness))
        #expect(policy.claimRequestIfEligible(when: Self.quietReadiness))
        #expect(!policy.claimRequestIfEligible(when: Self.quietReadiness))
    }

    @Test("Trims surrounding whitespace in appVersion before comparing and persisting")
    func trimsAppVersionForDeduplication() {
        let (defaults, suiteName) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var now = Date(timeIntervalSince1970: 1_800_000_000)
        var version = "  1.5.0 \n"
        let policy = AppReviewPromptPolicy(
            defaults: defaults,
            configuration: .init(
                requiredPositiveMilestones: 1,
                minimumEngagementAge: 0,
                minimumAttemptInterval: 0
            ),
            nowProvider: { now },
            appVersionProvider: { version },
            automatedTestGuard: { false }
        )

        #expect(policy.recordPositiveMilestone())
        #expect(policy.claimRequestIfEligible(when: Self.quietReadiness))

        // Normalized "1.5.0" must match previously persisted trimmed version even after cooldown.
        version = "1.5.0"
        now = now.addingTimeInterval(400 * 24 * 60 * 60)
        #expect(!policy.canRequestNow(when: Self.quietReadiness))
        #expect(!policy.claimRequestIfEligible(when: Self.quietReadiness))

        // Empty version after trimming must stay blocked even if cooldown elapsed.
        version = "\t\n  "
        #expect(!policy.canRequestNow(when: Self.quietReadiness))
        #expect(!policy.claimRequestIfEligible(when: Self.quietReadiness))
    }

    @Test("First milestone timestamp is preserved across subsequent milestones")
    func preservesFirstMilestoneTimestamp() {
        let (defaults, suiteName) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let day0 = Date(timeIntervalSince1970: 1_800_000_000)
        var now = day0
        let policy = AppReviewPromptPolicy(
            defaults: defaults,
            configuration: .production,
            nowProvider: { now },
            appVersionProvider: { "1.5" },
            automatedTestGuard: { false }
        )

        #expect(!policy.recordPositiveMilestone())
        now = day0.addingTimeInterval(2 * 24 * 60 * 60)
        #expect(!policy.recordPositiveMilestone())
        now = day0.addingTimeInterval(3 * 24 * 60 * 60)
        // Eligible immediately on the 3rd milestone because day0 was preserved.
        #expect(policy.recordPositiveMilestone())
        #expect(policy.canRequestNow(when: Self.quietReadiness))
    }

    @Test("Backward clock skew blocks eligibility and cooldown bypass safely")
    func clockSkewDoesNotBypassGuards() {
        let (defaults, suiteName) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let day0 = Date(timeIntervalSince1970: 1_800_000_000)
        var now = day0
        var version = "1.5"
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

        // Clock moves earlier than firstPositiveMilestoneAt.
        now = day0.addingTimeInterval(-3600)
        #expect(!policy.canRequestNow(when: Self.quietReadiness))
        #expect(!policy.claimRequestIfEligible(when: Self.quietReadiness))

        // Claim legitimately after 3 days.
        now = day0.addingTimeInterval(3 * 24 * 60 * 60)
        #expect(policy.claimRequestIfEligible(when: Self.quietReadiness))

        // Clock moves earlier than lastRequestAttemptAt on a new version.
        version = "1.6"
        now = day0.addingTimeInterval(2 * 24 * 60 * 60)
        #expect(!policy.canRequestNow(when: Self.quietReadiness))
        #expect(!policy.claimRequestIfEligible(when: Self.quietReadiness))
    }

    @Test("Automated test guard does not mutate persisted defaults and checks all env/arg flags")
    func automatedTestGuardAllSignalsAndNoMutation() {
        let positiveEnvs: [[String: String]] = [
            ["XCTestBundlePath": "/tmp/AppTests.xctest"],
            ["XCTestSessionIdentifier": "ABC-123"],
            ["UITEST": "1"],
            ["UI_TESTING": "1"],
        ]
        for env in positiveEnvs {
            #expect(AppReviewPromptPolicy.isRunningAutomatedTests(environment: env, arguments: []))
        }

        let negativeEnvs: [[String: String]] = [
            ["LEAFSPAN_UITEST": "0"],
            ["UITEST": "true"],
            ["UI_TESTING": "0"],
        ]
        for env in negativeEnvs {
            #expect(!AppReviewPromptPolicy.isRunningAutomatedTests(environment: env, arguments: []))
        }

        let positiveArgs: [[String]] = [
            ["--uitesting"],
            ["-LEAFSPAN_UITEST_MINDMAP_FILE"],
            ["-LEAFSPAN_UITEST_CUSTOM"],
        ]
        for args in positiveArgs {
            #expect(AppReviewPromptPolicy.isRunningAutomatedTests(environment: [:], arguments: args))
        }

        // Guarded milestone recording must not persist count or timestamp.
        let (defaults, suiteName) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let guarded = AppReviewPromptPolicy(
            defaults: defaults,
            configuration: .init(
                requiredPositiveMilestones: 1,
                minimumEngagementAge: 0,
                minimumAttemptInterval: 0
            ),
            nowProvider: { now },
            appVersionProvider: { "1.5" },
            automatedTestGuard: { true }
        )
        #expect(!guarded.recordPositiveMilestone())

        let unguarded = AppReviewPromptPolicy(
            defaults: defaults,
            configuration: .init(
                requiredPositiveMilestones: 1,
                minimumEngagementAge: 0,
                minimumAttemptInterval: 0
            ),
            nowProvider: { now },
            appVersionProvider: { "1.5" },
            automatedTestGuard: { false }
        )
        #expect(!unguarded.canRequestNow(when: Self.quietReadiness))
    }
}
