import Foundation
import LeafspanShared
import SwiftUI
import UIKit

/// Thread-safe, idempotent UIKit background task assertion guard so in-flight
/// document saves (Markdown, `.leafnote` ink packages, PDF annotations) are not
/// suspended mid-write when the user locks the iPad or switches apps.
final class IPadBackgroundTaskToken: @unchecked Sendable {
    private let lock = NSLock()
    private var identifier: UIBackgroundTaskIdentifier
    private let endHandler: @MainActor (UIBackgroundTaskIdentifier) -> Void

    init(
        identifier: UIBackgroundTaskIdentifier,
        endHandler: @escaping @MainActor (UIBackgroundTaskIdentifier) -> Void
    ) {
        self.identifier = identifier
        self.endHandler = endHandler
    }

    func end() {
        lock.lock()
        let current = identifier
        identifier = .invalid
        lock.unlock()

        guard current != .invalid else { return }
        let handler = endHandler
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                handler(current)
            }
        } else {
            Task { @MainActor in
                handler(current)
            }
        }
    }

    deinit {
        end()
    }
}

/// Injectable wrapper around `UIApplication.shared.beginBackgroundTask` /
/// `endBackgroundTask` for deterministic unit testing and uniform coordinator use.
@MainActor
enum IPadBackgroundTaskGuard {
    struct Provider {
        let begin: @MainActor (_ name: String, _ expirationHandler: @escaping @Sendable () -> Void) -> UIBackgroundTaskIdentifier
        let end: @MainActor (_ identifier: UIBackgroundTaskIdentifier) -> Void

        static let live = Provider(
            begin: { name, expirationHandler in
                UIApplication.shared.beginBackgroundTask(withName: name) {
                    expirationHandler()
                }
            },
            end: { identifier in
                UIApplication.shared.endBackgroundTask(identifier)
            }
        )
    }

    static func begin(
        named name: String,
        provider: Provider = .live,
        onExpire: (@Sendable () -> Void)? = nil
    ) -> IPadBackgroundTaskToken {
        var tokenBox: IPadBackgroundTaskToken?
        let identifier = provider.begin(name) {
            onExpire?()
            tokenBox?.end()
        }
        let token = IPadBackgroundTaskToken(identifier: identifier, endHandler: provider.end)
        tokenBox = token
        return token
    }

    static func withBackgroundTask<T>(
        named name: String,
        provider: Provider = .live,
        onExpire: (@Sendable () -> Void)? = nil,
        operation: () async throws -> T
    ) async rethrows -> T {
        let token = begin(named: name, provider: provider, onExpire: onExpire)
        defer { token.end() }
        return try await operation()
    }
}

/// Bounded exponential-backoff retry policy for transient File Provider / iCloud /
/// POSIX busy errors during document saves. Permanent errors (permission, disk full,
/// symlink/path security, evicted placeholders, cancellation) fail fast on attempt 1.
struct IPadTransientSaveRetryPolicy: Sendable {
    let maxAttempts: Int
    let baseDelayNanoseconds: UInt64
    let maxDelayNanoseconds: UInt64

    static let `default` = IPadTransientSaveRetryPolicy(
        maxAttempts: 3,
        baseDelayNanoseconds: 150_000_000, // 150ms -> 450ms
        maxDelayNanoseconds: 2_000_000_000
    )

    init(
        maxAttempts: Int = 3,
        baseDelayNanoseconds: UInt64 = 150_000_000,
        maxDelayNanoseconds: UInt64 = 2_000_000_000
    ) {
        self.maxAttempts = max(1, maxAttempts)
        self.baseDelayNanoseconds = baseDelayNanoseconds
        self.maxDelayNanoseconds = max(baseDelayNanoseconds, maxDelayNanoseconds)
    }

    func delayNanoseconds(forFailedAttempt attempt: Int) -> UInt64 {
        guard attempt >= 1, baseDelayNanoseconds > 0 else { return 0 }
        var delay = baseDelayNanoseconds
        if attempt > 1 {
            for _ in 1..<attempt {
                let (multiplied, overflow) = delay.multipliedReportingOverflow(by: 3)
                if overflow || multiplied >= maxDelayNanoseconds {
                    return maxDelayNanoseconds
                }
                delay = multiplied
            }
        }
        return min(delay, maxDelayNanoseconds)
    }

    static func isTransient(_ error: Error) -> Bool {
        if error is CancellationError {
            return false
        }
        if error is LeafspanPathSecurityError {
            return false
        }
        if let tagError = error as? LeafspanFrontmatterTagError, tagError == .evictedPlaceholder {
            return false
        }

        let nsError = error as NSError
        if nsError.domain == NSPOSIXErrorDomain {
            switch Int32(nsError.code) {
            case EBUSY, EAGAIN, ETIMEDOUT, EINTR, EDEADLK, ENOLCK:
                return true
            default:
                return false
            }
        }

        if nsError.domain == NSCocoaErrorDomain {
            let code = CocoaError.Code(rawValue: nsError.code)
            switch code {
            case .fileWriteNoPermission,
                 .fileWriteVolumeReadOnly,
                 .fileWriteOutOfSpace,
                 .fileWriteInvalidFileName,
                 .fileWriteInapplicableStringEncoding,
                 .fileWriteFileExists,
                 .fileReadNoSuchFile,
                 .fileNoSuchFile,
                 .fileReadNoPermission,
                 .fileReadCorruptFile,
                 .fileReadInapplicableStringEncoding:
                return false
            case .ubiquitousFileNotUploadedDueToQuota:
                return false
            case .fileLocking,
                 .fileWriteUnknown,
                 .fileReadUnknown,
                 .xpcConnectionInterrupted,
                 .xpcConnectionInvalid:
                return true
            default:
                break
            }
        }

        if nsError.domain == NSURLErrorDomain {
            switch nsError.code {
            case NSURLErrorTimedOut, NSURLErrorNetworkConnectionLost, NSURLErrorResourceUnavailable:
                return true
            default:
                return false
            }
        }

        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? Error {
            return isTransient(underlying)
        }
        return false
    }

    func execute<T>(
        shouldContinue: @MainActor () -> Bool = { true },
        sleep: @Sendable (UInt64) async throws -> Void = { try await Task.sleep(nanoseconds: $0) },
        operation: () async throws -> T
    ) async throws -> T {
        var attempt = 1
        while true {
            try Task.checkCancellation()
            let canProceed = await shouldContinue()
            guard canProceed else { throw CancellationError() }
            do {
                return try await operation()
            } catch {
                guard attempt < maxAttempts,
                      Self.isTransient(error),
                      !Task.isCancelled else {
                    throw error
                }
                let stillValid = await shouldContinue()
                guard stillValid else { throw CancellationError() }
                let delay = delayNanoseconds(forFailedAttempt: attempt)
                if delay > 0 {
                    try await sleep(delay)
                }
                attempt += 1
            }
        }
    }
}

/// Helpers for non-destructively preserving unsaved document content when primary
/// disk/iCloud writes fail permanently (e.g. permission, read-only, or conflict).
enum IPadSaveRecoveryHelper {
    static func uniqueRecoveryURL(
        for sourceURL: URL,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> URL {
        let dir = sourceURL.deletingLastPathComponent()
        let ext = sourceURL.pathExtension
        let stem = sourceURL.deletingPathExtension().lastPathComponent
        let baseStem = stem.isEmpty ? "Untitled" : stem
        for attempt in 1...100 {
            let suffix = attempt == 1 ? " (Recovery Copy)" : " (Recovery Copy \(attempt))"
            let fileName = ext.isEmpty ? "\(baseStem)\(suffix)" : "\(baseStem)\(suffix).\(ext)"
            let candidate = dir.appendingPathComponent(fileName)
            if !fileExists(candidate.path) {
                return candidate
            }
        }
        let fallbackName = ext.isEmpty
            ? "\(baseStem) (Recovery Copy \(UUID().uuidString.prefix(8)))"
            : "\(baseStem) (Recovery Copy \(UUID().uuidString.prefix(8))).\(ext)"
        return dir.appendingPathComponent(fallbackName)
    }

    static func saveMarkdownCopy(
        text: String,
        for sourceURL: URL,
        fileManager: FileManager = .default
    ) throws -> URL {
        let target = sourceURL.standardizedFileURL
        let destination = uniqueRecoveryURL(
            for: target,
            fileExists: { fileManager.fileExists(atPath: $0) }
        )
        let data = Data(text.utf8)
        try LeafspanCoordinatedFileIO.coordinatedWrite(data, to: destination, fileManager: fileManager)
        return destination
    }
}

/// Unified, non-blocking top banner surfaced when a Markdown, `.leafnote`, or PDF
/// save exhausts retries. Keeps the editor interactive while offering one-tap Retry
/// and optional Save Copy recovery.
struct IPadSaveErrorBanner: View {
    let message: String
    let theme: IPadActiveTheme
    let onRetry: () -> Void
    var onSaveCopy: (() -> Void)? = nil
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.red)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(String(localized: "Unable to Save Document"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.ink)
                    .lineLimit(1)

                if !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(message)
                        .font(.caption2)
                        .foregroundStyle(theme.secondaryInk)
                        .lineLimit(2)
                }
            }

            Spacer(minLength: 4)

            if let onSaveCopy {
                Button(action: onSaveCopy) {
                    Text(String(localized: "Save Copy"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.ink)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            Capsule()
                                .fill(theme.canvas)
                                .overlay(
                                    Capsule()
                                        .strokeBorder(theme.hairline, lineWidth: 1)
                                )
                        )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("leafspan.saveErrorBanner.saveCopy")
            }

            Button(action: onRetry) {
                Text(String(localized: "Retry"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.red))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("leafspan.saveErrorBanner.retry")

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(theme.secondaryInk)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Dismiss"))
            .accessibilityIdentifier("leafspan.saveErrorBanner.dismiss")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(theme.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.red.opacity(0.35), lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(0.10), radius: 8, y: 3)
        )
        .padding(.horizontal, 14)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("leafspan.saveErrorBanner")
    }
}

extension View {
    func saveErrorBanner(
        message: String?,
        theme: IPadActiveTheme,
        onRetry: @escaping () -> Void,
        onSaveCopy: (() -> Void)? = nil,
        onDismiss: @escaping () -> Void
    ) -> some View {
        safeAreaInset(edge: .top, spacing: 0) {
            if let message {
                IPadSaveErrorBanner(
                    message: message,
                    theme: theme,
                    onRetry: onRetry,
                    onSaveCopy: onSaveCopy,
                    onDismiss: onDismiss
                )
                .padding(.top, 6)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
    }
}

extension IPadSaveErrorBanner {
    @ViewBuilder
    static func inlineNotice(
        message: String?,
        theme: IPadActiveTheme,
        onRetry: @escaping () -> Void,
        onSaveCopy: (() -> Void)? = nil,
        onDismiss: @escaping () -> Void
    ) -> some View {
        if let message {
            IPadSaveErrorBanner(
                message: message,
                theme: theme,
                onRetry: onRetry,
                onSaveCopy: onSaveCopy,
                onDismiss: onDismiss
            )
            .padding(.top, 6)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}

struct IPadHandwrittenTopNoticeStack: View {
    let saveErrorMessage: String?
    let statusMessage: String?
    let theme: IPadActiveTheme
    let onRetrySave: () -> Void
    let onDismissSaveError: () -> Void

    var body: some View {
        Group {
            IPadSaveErrorBanner.inlineNotice(
                message: saveErrorMessage,
                theme: theme,
                onRetry: onRetrySave,
                onDismiss: onDismissSaveError
            )
            if let statusMessage {
                IPadFloatingGlassPill(cornerRadius: 14) {
                    Text(statusMessage)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(theme.ink)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                }
                .padding(.top, 4)
                .transition(.opacity)
            }
        }
    }
}
