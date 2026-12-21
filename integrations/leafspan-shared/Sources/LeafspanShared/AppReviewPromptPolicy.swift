import Foundation

@MainActor
public final class AppReviewPromptPolicy {
    public struct Configuration: Equatable, Sendable {
        public let requiredPositiveMilestones: Int
        public let minimumEngagementAge: TimeInterval
        public let minimumAttemptInterval: TimeInterval

        public init(
            requiredPositiveMilestones: Int,
            minimumEngagementAge: TimeInterval,
            minimumAttemptInterval: TimeInterval
        ) {
            self.requiredPositiveMilestones = requiredPositiveMilestones
            self.minimumEngagementAge = minimumEngagementAge
            self.minimumAttemptInterval = minimumAttemptInterval
        }

        public static let production = Configuration(
            requiredPositiveMilestones: 3,
            minimumEngagementAge: 3 * 24 * 60 * 60,
            minimumAttemptInterval: 365 * 24 * 60 * 60
        )
    }

    /// Transient live UI observations only. Checked before and after the quiet pause
    /// so in-app review prompts never interrupt typing, cold launch, loading, or modals.
    public struct PresentationReadiness: Equatable, Sendable {
        public var hasCompletedInitialLaunch: Bool
        public var isActiveScene: Bool
        public var hasLoadedWorkspace: Bool
        public var isLoading: Bool
        public var hasError: Bool
        public var isEditingOrTyping: Bool
        public var hasPendingMutations: Bool
        public var isPresentingAnotherFlow: Bool

        public init(
            hasCompletedInitialLaunch: Bool,
            isActiveScene: Bool,
            hasLoadedWorkspace: Bool,
            isLoading: Bool,
            hasError: Bool,
            isEditingOrTyping: Bool,
            hasPendingMutations: Bool,
            isPresentingAnotherFlow: Bool
        ) {
            self.hasCompletedInitialLaunch = hasCompletedInitialLaunch
            self.isActiveScene = isActiveScene
            self.hasLoadedWorkspace = hasLoadedWorkspace
            self.isLoading = isLoading
            self.hasError = hasError
            self.isEditingOrTyping = isEditingOrTyping
            self.hasPendingMutations = hasPendingMutations
            self.isPresentingAnotherFlow = isPresentingAnotherFlow
        }

        public var isQuiet: Bool {
            hasCompletedInitialLaunch
                && isActiveScene
                && hasLoadedWorkspace
                && !isLoading
                && !hasError
                && !isEditingOrTyping
                && !hasPendingMutations
                && !isPresentingAnotherFlow
        }
    }

    public static let shared = AppReviewPromptPolicy()
    public static let appStoreID = "6831932674"
    public static let reviewURL: URL = {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "apps.apple.com"
        components.path = "/app/id\(appStoreID)"
        components.queryItems = [URLQueryItem(name: "action", value: "write-review")]
        return components.url!
    }()

    private enum Keys {
        static let positiveMilestoneCount = "leafspan.appReview.positiveMilestoneCount.v1"
        static let firstPositiveMilestoneAt = "leafspan.appReview.firstPositiveMilestoneAt.v1"
        static let lastRequestAttemptAt = "leafspan.appReview.lastRequestAttemptAt.v1"
        static let lastRequestAttemptVersion = "leafspan.appReview.lastRequestAttemptVersion.v1"
    }

    private let defaults: UserDefaults
    private let configuration: Configuration
    private let nowProvider: () -> Date
    private let appVersionProvider: () -> String
    private let automatedTestGuard: () -> Bool

    public init(
        defaults: UserDefaults = .standard,
        configuration: Configuration = .production,
        nowProvider: @escaping () -> Date = Date.init,
        appVersionProvider: @escaping () -> String = {
            Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        },
        automatedTestGuard: @escaping () -> Bool = {
            AppReviewPromptPolicy.isRunningAutomatedTests()
        }
    ) {
        self.defaults = defaults
        self.configuration = configuration
        self.nowProvider = nowProvider
        self.appVersionProvider = appVersionProvider
        self.automatedTestGuard = automatedTestGuard
    }

    public nonisolated static func isRunningAutomatedTests(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        arguments: [String] = ProcessInfo.processInfo.arguments
    ) -> Bool {
        if environment["XCTestConfigurationFilePath"] != nil
            || environment["XCTestBundlePath"] != nil
            || environment["XCTestSessionIdentifier"] != nil
            || environment["LEAFSPAN_UITEST"] == "1"
            || environment["UITEST"] == "1"
            || environment["UI_TESTING"] == "1"
        {
            return true
        }

        return arguments.contains { arg in
            arg == "-UITesting"
                || arg == "--uitesting"
                || arg == "-LEAFSPAN_UITEST_WORKSPACE"
                || arg == "-LEAFSPAN_UITEST_MINDMAP_FILE"
                || arg.hasPrefix("-LEAFSPAN_UITEST")
        }
    }

    @discardableResult
    public func recordPositiveMilestone() -> Bool {
        guard !automatedTestGuard() else { return false }
        let now = nowProvider()

        if defaults.object(forKey: Keys.firstPositiveMilestoneAt) == nil {
            defaults.set(now, forKey: Keys.firstPositiveMilestoneAt)
        }

        let threshold = max(configuration.requiredPositiveMilestones, 1)
        let count = min(defaults.integer(forKey: Keys.positiveMilestoneCount) + 1, threshold)
        defaults.set(count, forKey: Keys.positiveMilestoneCount)

        return isEligible(at: now)
    }

    public func canRequestNow(when presentation: PresentationReadiness) -> Bool {
        guard !automatedTestGuard(), presentation.isQuiet else { return false }
        let now = nowProvider()
        guard isEligible(at: now) else { return false }
        return normalizedEligibleAppVersion(at: now) != nil
    }

    public func claimRequestIfEligible(when presentation: PresentationReadiness) -> Bool {
        guard !automatedTestGuard(), presentation.isQuiet else { return false }
        let now = nowProvider()
        guard isEligible(at: now),
              let appVersion = normalizedEligibleAppVersion(at: now) else {
            return false
        }

        // StoreKit does not tell the app whether the system actually presented a review sheet.
        // Record the attempt before requesting UI so view/lifecycle replay cannot hammer StoreKit.
        defaults.set(now, forKey: Keys.lastRequestAttemptAt)
        defaults.set(appVersion, forKey: Keys.lastRequestAttemptVersion)
        return true
    }

    private func normalizedEligibleAppVersion(at now: Date) -> String? {
        let appVersion = appVersionProvider().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !appVersion.isEmpty,
              defaults.string(forKey: Keys.lastRequestAttemptVersion) != appVersion else {
            return nil
        }

        if let lastAttemptAt = defaults.object(forKey: Keys.lastRequestAttemptAt) as? Date,
           now.timeIntervalSince(lastAttemptAt) < max(configuration.minimumAttemptInterval, 0) {
            return nil
        }

        return appVersion
    }

    private func isEligible(at now: Date) -> Bool {
        let threshold = max(configuration.requiredPositiveMilestones, 1)
        guard defaults.integer(forKey: Keys.positiveMilestoneCount) >= threshold,
              let firstPositiveMilestoneAt = defaults.object(
                forKey: Keys.firstPositiveMilestoneAt
              ) as? Date,
              now.timeIntervalSince(firstPositiveMilestoneAt)
                >= max(configuration.minimumEngagementAge, 0) else {
            return false
        }

        return true
    }
}
