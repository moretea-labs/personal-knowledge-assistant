import Foundation
import LeafspanShared
import PDFKit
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
        encoding: LeafspanTextEncodingKind = .utf8,
        lineEnding: LeafspanLineEnding = .lf,
        fileManager: FileManager = .default
    ) throws -> URL {
        let target = sourceURL.standardizedFileURL
        let destination = uniqueRecoveryURL(
            for: target,
            fileExists: { fileManager.fileExists(atPath: $0) }
        )
        let data = LeafspanTextEncodingPolicy.encode(
            text,
            preservingLineEnding: lineEnding,
            encoding: encoding
        )
        try LeafspanCoordinatedFileIO.coordinatedWrite(data, to: destination, fileManager: fileManager)
        return destination
    }

    static func savePDFCopy(
        data: Data,
        for sourceURL: URL,
        fileManager: FileManager = .default
    ) throws -> URL {
        let target = sourceURL.standardizedFileURL
        let destination = uniqueRecoveryURL(
            for: target,
            fileExists: { fileManager.fileExists(atPath: $0) }
        )
        try LeafspanCoordinatedFileIO.coordinatedWrite(data, to: destination, fileManager: fileManager)
        return destination
    }

    static func collectInkLayerPayloads(
        descriptor: LeafspanInkDocumentDescriptor?,
        cachedPayloads: [LeafspanInkLayerID: Data],
        activeLayer: LeafspanInkLayerDescriptor?,
        activePayload: Data?
    ) -> [(layer: LeafspanInkLayerDescriptor, payload: Data)] {
        var ordered: [(layer: LeafspanInkLayerDescriptor, payload: Data)] = []
        var indexByLayerID: [LeafspanInkLayerID: Int] = [:]

        for layer in descriptor?.layers ?? [] {
            guard let payload = cachedPayloads[layer.id] else { continue }
            indexByLayerID[layer.id] = ordered.count
            ordered.append((layer: layer, payload: payload))
        }

        if let activeLayer, let activePayload {
            if let existingIndex = indexByLayerID[activeLayer.id] {
                ordered[existingIndex] = (layer: activeLayer, payload: activePayload)
            } else {
                ordered.append((layer: activeLayer, payload: activePayload))
            }
        }
        return ordered
    }

    static func saveInkPackageCopy(
        from sourceURL: URL,
        descriptor: LeafspanInkDocumentDescriptor?,
        layerPayloads: [(layer: LeafspanInkLayerDescriptor, payload: Data)] = []
    ) async throws -> URL {
        let target = sourceURL.standardizedFileURL
        let destination = try await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let dest = uniqueRecoveryURL(
                for: target,
                fileExists: { fm.fileExists(atPath: $0) }
            )
            if fm.fileExists(atPath: target.path) {
                var coordError: NSError?
                var copyError: Error?
                NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: target, options: [], error: &coordError) { coordinatedSource in
                    do {
                        try fm.copyItem(at: coordinatedSource, to: dest)
                    } catch {
                        copyError = error
                    }
                }
                if let coordError { throw coordError }
                if let copyError { throw copyError }
            } else {
                try fm.createDirectory(at: dest, withIntermediateDirectories: true)
            }
            return dest
        }.value

        do {
            let store = LeafspanInkPackageStore(rootURL: destination)
            if let descriptor {
                try await store.saveDocument(descriptor)
            }
            for entry in layerPayloads {
                try await store.savePayload(entry.payload, for: entry.layer)
            }
            return destination
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    @MainActor
    static func performMarkdownRecoveryCopy(
        text: String,
        targetURL: URL,
        encoding: LeafspanTextEncodingKind,
        lineEnding: LeafspanLineEnding,
        isStillCurrent: @escaping @MainActor () -> Bool = { true },
        onSuccess: @escaping @MainActor (String) -> Void,
        onError: @escaping @MainActor (String) -> Void
    ) {
        Task {
            do {
                let copyURL = try await Task.detached(priority: .userInitiated) {
                    try saveMarkdownCopy(text: text, for: targetURL, encoding: encoding, lineEnding: lineEnding)
                }.value
                guard isStillCurrent() else { return }
                let message = String(format: String(localized: "Saved recovery copy: %@"), copyURL.lastPathComponent)
                onSuccess(message)
            } catch {
                guard isStillCurrent() else { return }
                onError(error.localizedDescription)
            }
        }
    }

    @MainActor
    static func performPDFRecoveryCopy(
        document: PDFDocument,
        targetURL: URL,
        isStillCurrent: @escaping @MainActor () -> Bool = { true },
        onSuccess: @escaping @MainActor (String) -> Void,
        onError: @escaping @MainActor (String) -> Void
    ) {
        Task {
            guard let data = IPadPDFDocumentHelpers.cleanDataRepresentation(of: document) ?? document.dataRepresentation() else {
                guard isStillCurrent() else { return }
                onError(String(localized: "Unable to Save Document"))
                return
            }
            do {
                let copyURL = try await Task.detached(priority: .userInitiated) {
                    try savePDFCopy(data: data, for: targetURL)
                }.value
                guard isStillCurrent() else { return }
                let message = String(format: String(localized: "Saved recovery copy: %@"), copyURL.lastPathComponent)
                onSuccess(message)
            } catch {
                guard isStillCurrent() else { return }
                onError(error.localizedDescription)
            }
        }
    }

    @MainActor
    static func performInkPackageRecoveryCopy(
        targetURL: URL,
        descriptor: LeafspanInkDocumentDescriptor?,
        layerPayloads: [(layer: LeafspanInkLayerDescriptor, payload: Data)] = [],
        isStillCurrent: @escaping @MainActor () -> Bool,
        onSuccess: @escaping @MainActor (String) -> Void,
        onError: @escaping @MainActor (String) -> Void
    ) {
        Task {
            do {
                let copyURL = try await saveInkPackageCopy(
                    from: targetURL,
                    descriptor: descriptor,
                    layerPayloads: layerPayloads
                )
                guard isStillCurrent() else { return }
                let message = String(format: String(localized: "Saved recovery copy: %@"), copyURL.lastPathComponent)
                onSuccess(message)
            } catch {
                guard isStillCurrent() else { return }
                onError(error.localizedDescription)
            }
        }
    }
}

@MainActor
final class IPadSaveFeedbackController: ObservableObject {
    @Published var errorMessage: String?
    @Published private(set) var statusMessage: String?
    private var statusTask: Task<Void, Never>?

    func recordFailure(_ message: String) {
        errorMessage = message
    }

    func clearError() {
        errorMessage = nil
    }

    func showStatus(_ message: String) {
        statusTask?.cancel()
        withAnimation(.easeInOut(duration: 0.16)) {
            statusMessage = message
        }
        statusTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2.6))
            guard !Task.isCancelled, let self else { return }
            withAnimation(.easeInOut(duration: 0.2)) {
                if self.statusMessage == message {
                    self.statusMessage = nil
                }
            }
        }
    }

    func resetForDocumentChange() {
        statusTask?.cancel()
        statusTask = nil
        errorMessage = nil
        statusMessage = nil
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
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                bannerHeader
                Spacer(minLength: 4)
                bannerActions
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    bannerHeader
                    Spacer(minLength: 4)
                    dismissButton
                }
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    actionButtons
                }
            }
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

    private var bannerHeader: some View {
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
        }
    }

    @ViewBuilder
    private var actionButtons: some View {
        if let onSaveCopy {
            Button(action: onSaveCopy) {
                Text(String(localized: "Save Copy"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.ink)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 36)
                    .background(
                        Capsule()
                            .fill(theme.canvas)
                            .overlay(
                                Capsule()
                                    .strokeBorder(theme.hairline, lineWidth: 1)
                            )
                    )
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("leafspan.saveErrorBanner.saveCopy")
        }

        Button(action: onRetry) {
            Text(String(localized: "Retry"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.white)
                .padding(.horizontal, 12)
                .frame(minHeight: 36)
                .background(Capsule().fill(Color.red))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("leafspan.saveErrorBanner.retry")
    }

    private var dismissButton: some View {
        Button(action: onDismiss) {
            Image(systemName: "xmark")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(theme.secondaryInk)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "Dismiss"))
        .accessibilityIdentifier("leafspan.saveErrorBanner.dismiss")
    }

    private var bannerActions: some View {
        HStack(spacing: 8) {
            actionButtons
            dismissButton
        }
    }
}

extension View {
    func saveErrorBanner(
        message: String?,
        statusMessage: String? = nil,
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
            } else if let statusMessage {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.accent)
                    Text(statusMessage)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(theme.ink)
                        .lineLimit(1)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    Capsule()
                        .fill(theme.surface)
                        .overlay(Capsule().strokeBorder(theme.hairline, lineWidth: 1))
                        .shadow(color: Color.black.opacity(0.08), radius: 6, y: 2)
                )
                .padding(.top, 6)
                .transition(.opacity)
                .accessibilityIdentifier("leafspan.saveStatusBanner")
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
    var onSaveCopy: (() -> Void)? = nil
    let onDismissSaveError: () -> Void

    var body: some View {
        Group {
            IPadSaveErrorBanner.inlineNotice(
                message: saveErrorMessage,
                theme: theme,
                onRetry: onRetrySave,
                onSaveCopy: onSaveCopy,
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
