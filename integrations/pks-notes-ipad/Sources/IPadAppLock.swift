import LeafspanShared
import LocalAuthentication
import SwiftUI

extension Notification.Name {
    static let leafspanDocumentLocationDidChange = Notification.Name("leafspan.documentLocationDidChange")
}

enum IPadBiometryKind: String, Equatable, Sendable {
    case faceID
    case touchID
    case opticID
    case passcode

    var systemImage: String {
        switch self {
        case .faceID:
            return "faceid"
        case .touchID:
            return "touchid"
        case .opticID:
            return "opticid"
        case .passcode:
            return "lock.shield"
        }
    }

    var displayName: String {
        switch self {
        case .faceID:
            return String(localized: "Face ID")
        case .touchID:
            return String(localized: "Touch ID")
        case .opticID:
            return String(localized: "Optic ID")
        case .passcode:
            return String(localized: "Passcode")
        }
    }
}

enum IPadAppLockAutoLockDelay: String, CaseIterable, Identifiable, Sendable {
    case immediately
    case oneMinute
    case fiveMinutes
    case fifteenMinutes

    var id: String { rawValue }

    var seconds: TimeInterval {
        switch self {
        case .immediately: return 0
        case .oneMinute: return 60
        case .fiveMinutes: return 300
        case .fifteenMinutes: return 900
        }
    }

    var localizedTitle: String {
        switch self {
        case .immediately:
            return String(localized: "Immediately")
        case .oneMinute:
            return String(localized: "After 1 minute")
        case .fiveMinutes:
            return String(localized: "After 5 minutes")
        case .fifteenMinutes:
            return String(localized: "After 15 minutes")
        }
    }
}

enum IPadAppLockAuthResult: Equatable, Sendable {
    case authenticated
    case cancelled
    case failed(String)
}

protocol IPadAppLockAuthEvaluating: AnyObject {
    var biometryKind: IPadBiometryKind { get }
    func canAuthenticate() -> (available: Bool, errorMessage: String?)
    func evaluate(reason: String) async -> IPadAppLockAuthResult
}

final class LAContextAppLockEvaluator: IPadAppLockAuthEvaluating {
    var biometryKind: IPadBiometryKind {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else {
            return .passcode
        }
        switch context.biometryType {
        case .faceID:
            return .faceID
        case .touchID:
            return .touchID
        case .opticID:
            return .opticID
        default:
            return .passcode
        }
    }

    func canAuthenticate() -> (available: Bool, errorMessage: String?) {
        let context = LAContext()
        var error: NSError?
        if context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) {
            return (true, nil)
        }
        return (false, error?.localizedDescription)
    }

    func evaluate(reason: String) async -> IPadAppLockAuthResult {
        let context = LAContext()
        context.localizedCancelTitle = String(localized: "Cancel")
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            return .failed(error?.localizedDescription ?? String(localized: "Device authentication is unavailable."))
        }
        do {
            let success = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
            return success ? .authenticated : .failed(String(localized: "Authentication failed."))
        } catch let laError as LAError {
            switch laError.code {
            case .userCancel, .systemCancel, .appCancel:
                return .cancelled
            default:
                return .failed(laError.localizedDescription)
            }
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}

@MainActor
final class IPadAppLockController: ObservableObject {
    static let enabledKey = "leafspan.ipad.appLockEnabled"
    static let privacyBlurKey = "leafspan.ipad.privacyBlurEnabled"
    static let autoLockDelayKey = "leafspan.ipad.appLockDelay"
    static let lockedNotePathsKey = "leafspan.ipad.lockedNotePaths"

    @Published private(set) var isEnabled: Bool
    @Published private(set) var privacyBlurEnabled: Bool
    @Published private(set) var autoLockDelay: IPadAppLockAutoLockDelay
    @Published private(set) var isLocked: Bool
    @Published private(set) var isPrivacyShieldVisible: Bool
    @Published private(set) var lockedNotePaths: Set<String>
    @Published private(set) var unlockedNotePaths: Set<String> = []
    @Published private(set) var isAuthenticating = false
    @Published private(set) var lastErrorMessage: String?

    var biometryKind: IPadBiometryKind {
        evaluator.biometryKind
    }

    private let defaults: UserDefaults
    private let evaluator: IPadAppLockAuthEvaluating
    private let nowProvider: () -> Date
    private var lastBackgroundedAt: Date?
    private var didAutoPromptForCurrentLock = false

    init(
        defaults: UserDefaults = .standard,
        evaluator: IPadAppLockAuthEvaluating = LAContextAppLockEvaluator(),
        nowProvider: @escaping () -> Date = Date.init
    ) {
        self.defaults = defaults
        self.evaluator = evaluator
        self.nowProvider = nowProvider

        let launchArgs = ProcessInfo.processInfo.arguments
        let uiTestForceAppLock = launchArgs.contains("-LEAFSPAN_UITEST_WORKSPACE")
            && launchArgs.contains("-LEAFSPAN_UITEST_APP_LOCK")
        let storedEnabled = defaults.bool(forKey: Self.enabledKey) || uiTestForceAppLock
        let storedBlur = defaults.bool(forKey: Self.privacyBlurKey)
        let storedDelay = defaults.string(forKey: Self.autoLockDelayKey)
            .flatMap(IPadAppLockAutoLockDelay.init(rawValue:)) ?? .immediately

        var storedLockedNotes = Set(defaults.stringArray(forKey: Self.lockedNotePathsKey) ?? [])
        if launchArgs.contains("-LEAFSPAN_UITEST_WORKSPACE"),
           let idx = launchArgs.firstIndex(of: "-LEAFSPAN_UITEST_LOCKED_PATHS"),
           launchArgs.indices.contains(idx + 1) {
            let extra = launchArgs[idx + 1]
                .split(separator: ";")
                .map { URL(fileURLWithPath: String($0)).standardizedFileURL.path }
            storedLockedNotes.formUnion(extra)
        }

        self.isEnabled = storedEnabled
        self.privacyBlurEnabled = storedBlur
        self.autoLockDelay = storedDelay
        self.lockedNotePaths = storedLockedNotes

        let skipColdStartLock = ProcessInfo.processInfo.arguments.contains("-LEAFSPAN_UITEST_WORKSPACE")
            && !ProcessInfo.processInfo.arguments.contains("-LEAFSPAN_UITEST_APP_LOCK")
        let startLocked = storedEnabled && !skipColdStartLock
        self.isLocked = startLocked
        self.isPrivacyShieldVisible = startLocked
    }

    var shouldShieldInAppSwitcher: Bool {
        isEnabled || privacyBlurEnabled
    }

    func setPrivacyBlurEnabled(_ enabled: Bool) {
        privacyBlurEnabled = enabled
        defaults.set(enabled, forKey: Self.privacyBlurKey)
        if !enabled && !isLocked {
            isPrivacyShieldVisible = false
        }
    }

    func setAutoLockDelay(_ delay: IPadAppLockAutoLockDelay) {
        autoLockDelay = delay
        defaults.set(delay.rawValue, forKey: Self.autoLockDelayKey)
    }

    func setAppLockEnabled(_ enabled: Bool) async -> Bool {
        lastErrorMessage = nil
        if enabled {
            let capability = evaluator.canAuthenticate()
            guard capability.available else {
                lastErrorMessage = capability.errorMessage
                    ?? String(localized: "Set up Face ID, Touch ID, or a passcode in Settings to enable App Lock.")
                return false
            }
            let result = await authenticateInternal(
                reason: String(localized: "Verify your identity to enable App Lock.")
            )
            guard result == .authenticated else { return false }
            isEnabled = true
            defaults.set(true, forKey: Self.enabledKey)
            isLocked = false
            isPrivacyShieldVisible = false
            lastBackgroundedAt = nil
            didAutoPromptForCurrentLock = false
            return true
        } else {
            if isEnabled {
                let result = await authenticateInternal(
                    reason: String(localized: "Verify your identity to disable App Lock.")
                )
                guard result == .authenticated else { return false }
            }
            isEnabled = false
            defaults.set(false, forKey: Self.enabledKey)
            isLocked = false
            isPrivacyShieldVisible = false
            lastBackgroundedAt = nil
            didAutoPromptForCurrentLock = false
            return true
        }
    }

    var contentProtectedNotePaths: Set<String> {
        lockedNotePaths.subtracting(unlockedNotePaths)
    }

    private func resolvedLockedPath(for url: URL) -> String? {
        IPadLockedNotePrivacyPolicy.matchingProtectedPath(for: url, protectedPaths: lockedNotePaths)
    }

    func isNoteLocked(_ url: URL) -> Bool {
        resolvedLockedPath(for: url) != nil
    }

    func isNoteUnlockedForSession(_ url: URL) -> Bool {
        guard let path = resolvedLockedPath(for: url) else { return false }
        return unlockedNotePaths.contains(path)
    }

    func isNoteContentProtected(_ url: URL) -> Bool {
        guard let path = resolvedLockedPath(for: url) else { return false }
        return !unlockedNotePaths.contains(path)
    }

    func protectedURLs(inFolder folderURL: URL) -> [URL] {
        var prefixes: [String] = []
        for candidate in [folderURL.standardizedFileURL, folderURL.standardizedFileURL.resolvingSymlinksInPath().standardizedFileURL] {
            let folderPath = candidate.path
            let prefix = folderPath.hasSuffix("/") ? folderPath : folderPath + "/"
            if !prefixes.contains(prefix) {
                prefixes.append(prefix)
            }
        }
        return contentProtectedNotePaths
            .filter { path in prefixes.contains { path.hasPrefix($0) } }
            .sorted()
            .map { URL(fileURLWithPath: $0) }
    }

    func protectedDocumentURLs(in documents: [LeafspanDocument]) -> [URL] {
        var seen = Set<String>()
        var result: [URL] = []
        for doc in documents {
            let urls = doc.kind == .folder
                ? protectedURLs(inFolder: doc.url)
                : (isNoteContentProtected(doc.url) ? [doc.url] : [])
            for url in urls {
                let key = url.standardizedFileURL.path
                if seen.insert(key).inserted {
                    result.append(url)
                }
            }
        }
        return result
    }

    func partitionDocumentsByProtection(
        _ documents: [LeafspanDocument]
    ) -> (unlocked: [LeafspanDocument], protected: [LeafspanDocument]) {
        var unlocked: [LeafspanDocument] = []
        var protected: [LeafspanDocument] = []
        for doc in documents {
            if protectedDocumentURLs(in: [doc]).isEmpty {
                unlocked.append(doc)
            } else {
                protected.append(doc)
            }
        }
        return (unlocked, protected)
    }

    @discardableResult
    func toggleNoteLock(for url: URL, title: String) async -> Bool {
        if isNoteLocked(url) {
            return await setNoteLocked(false, for: url, title: title)
        } else {
            return await setNoteLocked(true, for: url, title: title)
        }
    }

    @discardableResult
    func setNoteLocked(_ locked: Bool, for url: URL, title: String) async -> Bool {
        guard !isAuthenticating else { return false }
        let path = url.standardizedFileURL.path
        lastErrorMessage = nil

        if locked {
            guard resolvedLockedPath(for: url) == nil else { return true }
            let capability = evaluator.canAuthenticate()
            guard capability.available else {
                lastErrorMessage = capability.errorMessage
                    ?? String(localized: "Set up Face ID, Touch ID, or a passcode in Settings to lock notes.")
                return false
            }
            let result = await authenticateInternal(
                reason: String(format: String(localized: "Verify your identity to lock “%@”."), title)
            )
            guard result == .authenticated else { return false }
            lockedNotePaths.insert(path)
            unlockedNotePaths.remove(path)
            persistLockedNotePaths()
            purgeCachesForProtectedNotes([url], includeDiskThumbnails: true)
            return true
        } else {
            guard let matchedPath = resolvedLockedPath(for: url) else { return true }
            let result = await authenticateInternal(
                reason: String(format: String(localized: "Verify your identity to remove the lock from “%@”."), title)
            )
            guard result == .authenticated else { return false }
            lockedNotePaths.remove(matchedPath)
            lockedNotePaths.remove(path)
            unlockedNotePaths.remove(matchedPath)
            unlockedNotePaths.remove(path)
            persistLockedNotePaths()
            return true
        }
    }

    @discardableResult
    func unlockNote(at url: URL, title: String) async -> Bool {
        guard let path = resolvedLockedPath(for: url) else { return true }
        guard !unlockedNotePaths.contains(path) else { return true }
        guard !isAuthenticating else { return false }
        let result = await authenticateInternal(
            reason: String(format: String(localized: "Unlock “%@” to view its contents."), title)
        )
        switch result {
        case .authenticated:
            unlockedNotePaths.insert(path)
            lastErrorMessage = nil
            return true
        case .cancelled:
            lastErrorMessage = nil
            return false
        case .failed(let message):
            lastErrorMessage = message
            return false
        }
    }

    /// Performs one-shot biometric/passcode authorization for protected actions
    /// (move, rename, delete, drop, merge) without leaving locked notes unlocked
    /// for the rest of the session.
    @discardableResult
    func authorizeProtectedAction(
        _ urls: [URL],
        reason: String
    ) async -> Bool {
        var seen = Set<String>()
        var protectedPaths: [String] = []
        for url in urls {
            if let path = resolvedLockedPath(for: url),
               !unlockedNotePaths.contains(path),
               seen.insert(path).inserted {
                protectedPaths.append(path)
            }
        }
        guard !protectedPaths.isEmpty else { return true }
        guard !isAuthenticating else { return false }
        let result = await authenticateInternal(reason: reason)
        switch result {
        case .authenticated:
            lastErrorMessage = nil
            return true
        case .cancelled:
            lastErrorMessage = nil
            return false
        case .failed(let message):
            lastErrorMessage = message
            return false
        }
    }

    @discardableResult
    func unlockNotesForProtectedAction(
        _ urls: [URL],
        reason: String
    ) async -> Bool {
        await authorizeProtectedAction(urls, reason: reason)
    }

    func performAfterUnlock(
        for document: LeafspanDocument,
        onDenied: (@MainActor (String?) -> Void)? = nil,
        action: @escaping @MainActor () -> Void
    ) {
        guard isNoteContentProtected(document.url) else {
            action()
            return
        }
        Task { @MainActor in
            if await unlockNote(at: document.url, title: document.name) {
                action()
            } else {
                onDenied?(lastErrorMessage)
            }
        }
    }

    func performAfterUnlock(
        forDocuments documents: [LeafspanDocument],
        batchReason: String,
        onDenied: (@MainActor (String?) -> Void)? = nil,
        action: @escaping @MainActor () -> Void
    ) {
        let protected = protectedDocumentURLs(in: documents)
        guard !protected.isEmpty else {
            action()
            return
        }
        let reason: String = {
            if protected.count == 1, let onlyURL = protected.first {
                let title = onlyURL.deletingPathExtension().lastPathComponent
                return String(format: String(localized: "Unlock “%@” to view its contents."), title)
            }
            return batchReason
        }()
        Task { @MainActor in
            if await unlockNotesForProtectedAction(protected, reason: reason) {
                action()
            } else {
                onDenied?(lastErrorMessage)
            }
        }
    }

    func lockNoteNow(_ url: URL) {
        var urlsToPurge: [URL] = []
        if let path = resolvedLockedPath(for: url) {
            if unlockedNotePaths.remove(path) != nil {
                urlsToPurge.append(URL(fileURLWithPath: path))
            }
        }
        if unlockedNotePaths.remove(url.standardizedFileURL.path) != nil {
            urlsToPurge.append(url)
        }
        if !urlsToPurge.isEmpty {
            purgeCachesForProtectedNotes(urlsToPurge, includeDiskThumbnails: false)
        }
    }

    func inheritLockIfSourceLocked(sourceURL: URL, destinationURL: URL) {
        inheritLockIfAnySourceLocked(sourceURLs: [sourceURL], destinationURL: destinationURL)
    }

    /// Inherits AppLock onto a derived destination URL if any source URL is locked.
    /// Keeps the destination content-protected unless every locked source URL is
    /// already unlocked in the current session (e.g. one-shot protected actions
    /// keep both sources and derived outputs content-protected).
    func inheritLockIfAnySourceLocked(sourceURLs: [URL], destinationURL: URL) {
        let lockedSourcePaths = sourceURLs.compactMap { resolvedLockedPath(for: $0) }
        guard !lockedSourcePaths.isEmpty else { return }
        let destPath = destinationURL.standardizedFileURL.path
        let allLockedSourcesUnlocked = lockedSourcePaths.allSatisfy { unlockedNotePaths.contains($0) }
        var changed = lockedNotePaths.insert(destPath).inserted
        if allLockedSourcesUnlocked {
            if unlockedNotePaths.insert(destPath).inserted {
                changed = true
            }
        } else if unlockedNotePaths.remove(destPath) != nil {
            changed = true
        }
        if changed {
            persistLockedNotePaths()
        }
        if !allLockedSourcesUnlocked {
            purgeCachesForProtectedNotes([destinationURL], includeDiskThumbnails: true)
        }
    }

    func restoreLocks(at urls: [URL]) {
        guard !urls.isEmpty else { return }
        var changed = false
        for url in urls {
            let path = url.standardizedFileURL.path
            if lockedNotePaths.insert(path).inserted {
                changed = true
            }
            unlockedNotePaths.remove(path)
        }
        if changed {
            persistLockedNotePaths()
        }
        purgeCachesForProtectedNotes(urls, includeDiskThumbnails: true)
    }

    @discardableResult
    func authenticateAction(reason: String) async -> Bool {
        guard !isAuthenticating else { return false }
        lastErrorMessage = nil
        let capability = evaluator.canAuthenticate()
        guard capability.available else {
            lastErrorMessage = capability.errorMessage
                ?? String(localized: "Device authentication is unavailable.")
            return false
        }
        let result = await authenticateInternal(reason: reason)
        switch result {
        case .authenticated:
            lastErrorMessage = nil
            return true
        case .cancelled:
            lastErrorMessage = nil
            return false
        case .failed(let message):
            lastErrorMessage = message
            return false
        }
    }

    func lockAllNotesNow() {
        let previouslyUnlocked = unlockedNotePaths.map { URL(fileURLWithPath: $0) }
        unlockedNotePaths.removeAll()
        if !previouslyUnlocked.isEmpty {
            purgeCachesForProtectedNotes(previouslyUnlocked, includeDiskThumbnails: false)
        }
    }

    func reconcileLocationChange(from oldURL: URL, to newURL: URL?) {
        let oldStd = oldURL.standardizedFileURL
        let oldPath = oldStd.path
        let oldResolvedPath = oldStd.resolvingSymlinksInPath().standardizedFileURL.path
        let newStd = newURL?.standardizedFileURL
        let newPath = newStd?.path
        let newResolvedPath = newStd?.resolvingSymlinksInPath().standardizedFileURL.path

        func rebase(_ path: String) -> String? {
            let rebasedStd = LeafspanWorkspacePathUtilities.rebasedPath(
                path,
                oldRootPath: oldPath,
                newRootPath: newPath
            )
            if rebasedStd != path || oldResolvedPath == oldPath {
                return rebasedStd
            }
            return LeafspanWorkspacePathUtilities.rebasedPath(
                path,
                oldRootPath: oldResolvedPath,
                newRootPath: newResolvedPath
            )
        }

        var updatedLocked = Set<String>()
        for path in lockedNotePaths {
            if let resolved = rebase(path) {
                updatedLocked.insert(resolved)
            }
        }
        if updatedLocked != lockedNotePaths {
            lockedNotePaths = updatedLocked
            persistLockedNotePaths()
        }

        var updatedUnlocked = Set<String>()
        for path in unlockedNotePaths {
            if let resolved = rebase(path), updatedLocked.contains(resolved) {
                updatedUnlocked.insert(resolved)
            }
        }
        if updatedUnlocked != unlockedNotePaths {
            unlockedNotePaths = updatedUnlocked
        }
    }

    private func persistLockedNotePaths() {
        defaults.set(Array(lockedNotePaths).sorted(), forKey: Self.lockedNotePathsKey)
    }

    private func shouldRelockNotesOnForeground(now: Date) -> Bool {
        guard !unlockedNotePaths.isEmpty else { return false }
        guard let backgroundedAt = lastBackgroundedAt else { return false }
        return now.timeIntervalSince(backgroundedAt) >= autoLockDelay.seconds
    }

    func lockNow() {
        lockAllNotesNow()
        guard isEnabled else { return }
        isLocked = true
        isPrivacyShieldVisible = true
        lastErrorMessage = nil
        didAutoPromptForCurrentLock = false
    }

    func handleScenePhase(_ phase: ScenePhase) {
        switch phase {
        case .inactive:
            if shouldShieldInAppSwitcher {
                isPrivacyShieldVisible = true
            }
        case .background:
            if shouldShieldInAppSwitcher {
                isPrivacyShieldVisible = true
            }
            if (isEnabled || !lockedNotePaths.isEmpty) && lastBackgroundedAt == nil {
                lastBackgroundedAt = nowProvider()
            }
        case .active:
            let now = nowProvider()
            if shouldRelockNotesOnForeground(now: now) {
                lockAllNotesNow()
            }
            if isEnabled {
                if shouldLockOnForeground(now: now) {
                    isLocked = true
                    isPrivacyShieldVisible = true
                }
                lastBackgroundedAt = nil
                if isLocked {
                    if !didAutoPromptForCurrentLock {
                        didAutoPromptForCurrentLock = true
                        Task { @MainActor in
                            await self.unlock()
                        }
                    }
                } else {
                    isPrivacyShieldVisible = false
                }
            } else {
                lastBackgroundedAt = nil
                isLocked = false
                isPrivacyShieldVisible = false
            }
        @unknown default:
            break
        }
    }

    func shouldLockOnForeground(now: Date) -> Bool {
        guard isEnabled else { return false }
        if isLocked { return true }
        guard let backgroundedAt = lastBackgroundedAt else { return false }
        let elapsed = now.timeIntervalSince(backgroundedAt)
        return elapsed >= autoLockDelay.seconds
    }

    @discardableResult
    func unlock() async -> Bool {
        guard isLocked else { return true }
        guard !isAuthenticating else { return false }
        let result = await authenticateInternal(
            reason: String(localized: "Unlock Leafspan to view your notes.")
        )
        switch result {
        case .authenticated:
            isLocked = false
            isPrivacyShieldVisible = false
            lastErrorMessage = nil
            lastBackgroundedAt = nil
            didAutoPromptForCurrentLock = false
            return true
        case .cancelled:
            lastErrorMessage = nil
            return false
        case .failed(let message):
            lastErrorMessage = message
            return false
        }
    }

    private func purgeCachesForProtectedNotes(
        _ urls: [URL],
        includeDiskThumbnails: Bool
    ) {
        guard !urls.isEmpty else { return }
        for url in urls {
            let stdURL = url.standardizedFileURL
            IPadMarkdownMemoryCache.shared.invalidate(url: stdURL)
            IPadNotebookCoverCache.shared.invalidate(forPath: stdURL.path)
            IPadExternalMindMapImportDraftCache.shared.clear(for: stdURL)
            if includeDiskThumbnails {
                IPadShelfThumbnailCache.shared.invalidate(url: stdURL)
            } else {
                IPadShelfThumbnailCache.shared.invalidateMemoryOnly(url: stdURL)
            }
        }
        IPadLocalImageCache.removeAll()
    }

    private func authenticateInternal(reason: String) async -> IPadAppLockAuthResult {
        isAuthenticating = true
        defer { isAuthenticating = false }
        let result = await evaluator.evaluate(reason: reason)
        if case .failed(let message) = result {
            lastErrorMessage = message
        } else if result == .authenticated {
            lastErrorMessage = nil
        }
        return result
    }
}

struct IPadAppLockOverlayView: View {
    @EnvironmentObject private var appLock: IPadAppLockController
    @EnvironmentObject private var appearance: IPadAppearanceStore

    var body: some View {
        if appLock.isPrivacyShieldVisible || appLock.isLocked {
            ZStack {
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .ignoresSafeArea()

                appearance.theme.surface.opacity(appLock.isLocked ? 0.55 : 0.3)
                    .ignoresSafeArea()

                if appLock.isLocked {
                    VStack(spacing: 20) {
                        Image(systemName: appLock.biometryKind.systemImage)
                            .font(.system(size: 46, weight: .light))
                            .foregroundStyle(appearance.theme.accent)
                            .padding(.bottom, 4)

                        Text(String(localized: "Leafspan is Locked"))
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(appearance.theme.ink)

                        if let errorMessage = appLock.lastErrorMessage, !errorMessage.isEmpty {
                            Text(errorMessage)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: 300)
                        }

                        Button {
                            Task {
                                await appLock.unlock()
                            }
                        } label: {
                            Label(
                                String(format: String(localized: "Unlock with %@"), appLock.biometryKind.displayName),
                                systemImage: appLock.biometryKind.systemImage
                            )
                            .font(.headline)
                            .padding(.horizontal, 22)
                            .padding(.vertical, 12)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(appearance.theme.accent)
                        .disabled(appLock.isAuthenticating)
                        .accessibilityIdentifier("leafspan.appLock.unlockButton")
                    }
                    .padding(32)
                } else {
                    Image(systemName: "leaf.fill")
                        .font(.system(size: 44, weight: .light))
                        .foregroundStyle(appearance.theme.accent.opacity(0.65))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(appLock.isLocked ? "leafspan.appLock.lockedOverlay" : "leafspan.appLock.privacyShield")
            .transition(.opacity)
            .animation(.easeInOut(duration: 0.16), value: appLock.isPrivacyShieldVisible)
            .animation(.easeInOut(duration: 0.16), value: appLock.isLocked)
        }
    }
}

struct IPadLockedNoteGateView: View {
    let document: LeafspanDocument
    @EnvironmentObject private var appLock: IPadAppLockController
    @EnvironmentObject private var appearance: IPadAppearanceStore

    var body: some View {
        VStack(spacing: 20) {
            ZStack {
                Circle()
                    .fill(appearance.theme.accent.opacity(0.12))
                    .frame(width: 78, height: 78)
                Image(systemName: "lock.fill")
                    .font(.system(size: 32, weight: .medium))
                    .foregroundStyle(appearance.theme.accent)
            }

            VStack(spacing: 6) {
                Text(String(localized: "This Note is Locked"))
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(appearance.theme.ink)
                Text(document.name)
                    .font(.subheadline)
                    .foregroundStyle(appearance.theme.mutedInk)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)
            }

            if let errorMessage = appLock.lastErrorMessage, !errorMessage.isEmpty {
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 300)
            }

            Button {
                Task {
                    await appLock.unlockNote(at: document.url, title: document.name)
                }
            } label: {
                Label(
                    String(format: String(localized: "Unlock with %@"), appLock.biometryKind.displayName),
                    systemImage: appLock.biometryKind.systemImage
                )
                .font(.headline)
                .padding(.horizontal, 22)
                .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .tint(appearance.theme.accent)
            .disabled(appLock.isAuthenticating)
            .accessibilityIdentifier("leafspan.noteLock.unlockButton")
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(appearance.theme.canvas)
        .accessibilityIdentifier("leafspan.noteLock.gateOverlay")
    }
}
