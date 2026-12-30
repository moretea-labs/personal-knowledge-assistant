import Foundation
import ImageIO
import OSLog
import LeafspanShared
import PDFKit
import SwiftUI
import UIKit

/// Fast direct-first file reader for iPadOS with automatic iCloud Drive /
/// File Provider fallback.
///
/// Local/materialized files are read directly in <1ms without blocking on
/// `NSFileCoordinator`; coordinated reading + ubiquitous download is only
/// invoked when a direct read cannot access an evicted cloud placeholder.
enum IPadCoordinatedFileReader {
    enum ReadError: LocalizedError {
        case unreadableFile(String)
        case invalidPDF

        var errorDescription: String? {
            switch self {
            case .unreadableFile(let detail):
                return detail
            case .invalidPDF:
                return String(localized: "Unable to Open PDF")
            }
        }
    }

    static func isEvictedPlaceholder(
        at url: URL,
        fileManager: FileManager = .default
    ) -> Bool {
        LeafspanCloudFileInspector.hasEvictedPlaceholder(at: url, fileManager: fileManager)
            || LeafspanCloudFileInspector.isDataless(url)
    }

    static func shouldSkipDirectRead(isEvicted: Bool) -> Bool {
        isEvicted
    }

    static func readData(from url: URL) throws -> Data {
        let evictedBeforeScope = isEvictedPlaceholder(at: url)

        // 1. Fast path: read directly only when materialized locally (avoid stalling on evicted iCloud placeholders).
        if !shouldSkipDirectRead(isEvicted: evictedBeforeScope),
           let direct = try? Data(contentsOf: url, options: [.mappedIfSafe]) {
            return direct
        }

        // 2. Keep per-file security scope active across fallback direct/coordinated reads.
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped {
                url.stopAccessingSecurityScopedResource()
            }
        }
        let evicted = evictedBeforeScope || isEvictedPlaceholder(at: url)
        if scoped,
           !shouldSkipDirectRead(isEvicted: evicted),
           let direct = try? Data(contentsOf: url, options: [.mappedIfSafe]) {
            return direct
        }

        // 3. If evicted in iCloud Drive (dataless, .icloud placeholder, or notDownloaded), trigger download before coordinated read.
        var downloadTriggerError: Error?
        let needsDownload: Bool
        if evicted {
            needsDownload = true
        } else if let values = try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]),
                  values.ubiquitousItemDownloadingStatus == .notDownloaded {
            needsDownload = true
        } else {
            needsDownload = false
        }
        if needsDownload {
            let downloadTarget = LeafspanCloudFileInspector.downloadTargetURL(for: url)
            do {
                try FileManager.default.startDownloadingUbiquitousItem(at: downloadTarget)
            } catch {
                downloadTriggerError = error
                Logger(subsystem: "com.moretea.pks.notes", category: "cloud-read")
                    .error("startDownloadingUbiquitousItem failed for \(downloadTarget.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }

        // 4. Coordinated read fallback for File Providers / iCloud placeholders.
        var coordinationError: NSError?
        var readResult: Result<Data, Error>?

        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(
            readingItemAt: url,
            options: [],
            error: &coordinationError
        ) { coordinatedURL in
            readResult = Result {
                try Data(contentsOf: coordinatedURL, options: [.mappedIfSafe])
            }
        }

        if let readResult {
            switch readResult {
            case .success(let data):
                return data
            case .failure(let error):
                throw error
            }
        }

        if let coordinationError {
            throw coordinationError
        }
        if let downloadTriggerError {
            throw downloadTriggerError
        }
        throw ReadError.unreadableFile(url.lastPathComponent)
    }

    static func loadMarkdown(from url: URL) throws -> LeafspanMarkdownDocumentState {
        let data = try readData(from: url)
        let mod = (try? FileManager.default.attributesOfItem(atPath: url.standardizedFileURL.path)[.modificationDate]) as? Date
        switch LeafspanTextEncodingPolicy.decode(data) {
        case .success(let decoded):
            return LeafspanMarkdownDocumentState(
                fileURL: url,
                draft: decoded.textNormalizedLF,
                diskModifiedAt: mod,
                textEncoding: decoded.encoding,
                lineEnding: decoded.originalLineEnding
            )
        case .failure(.binaryDataDetected):
            throw LeafspanTextEncodingError.binaryDataDetected
        case .failure(.unsupportedEncoding):
            guard !data.contains(0x00) else {
                throw LeafspanTextEncodingError.binaryDataDetected
            }
            let fallback = decodeText(from: data)
            return LeafspanMarkdownDocumentState(
                fileURL: url,
                draft: LeafspanLineEnding.normalizeToLF(fallback),
                diskModifiedAt: mod,
                textEncoding: .utf8,
                lineEnding: LeafspanLineEnding.detect(in: fallback)
            )
        }
    }

    static func decodePrefixText(from data: Data) -> String {
        decodeText(from: trimIncompleteTrailingUTF8(from: data))
    }

    static func trimIncompleteTrailingUTF8(from data: Data) -> Data {
        guard !data.isEmpty else { return data }
        let bytes = Array(data.suffix(4))
        let count = bytes.count
        var leadIndex: Int?
        for offset in 1...min(4, count) {
            let byte = bytes[count - offset]
            if (byte & 0xC0) != 0x80 {
                leadIndex = count - offset
                break
            }
        }
        guard let idx = leadIndex else {
            return data.dropLast(min(3, data.count))
        }
        let lead = bytes[idx]
        let expectedLength: Int
        if (lead & 0x80) == 0 {
            expectedLength = 1
        } else if (lead & 0xE0) == 0xC0 {
            expectedLength = 2
        } else if (lead & 0xF0) == 0xE0 {
            expectedLength = 3
        } else if (lead & 0xF8) == 0xF0 {
            expectedLength = 4
        } else {
            return data
        }
        let actualLength = count - idx
        if actualLength < expectedLength {
            return data.dropLast(actualLength)
        }
        return data
    }

    private static func looksLikeUTF16(_ data: Data) -> Bool {
        if data.count >= 2 {
            let b0 = data[data.startIndex]
            let b1 = data[data.index(after: data.startIndex)]
            if (b0 == 0xFF && b1 == 0xFE) || (b0 == 0xFE && b1 == 0xFF) {
                return true
            }
        }
        return data.contains(0x00)
    }

    static func decodeText(from data: Data) -> String {
        if let utf8 = String(data: data, encoding: .utf8) {
            return stripUTF8BOM(utf8)
        }
        if looksLikeUTF16(data), let utf16 = String(data: data, encoding: .utf16) {
            return utf16
        }
        let gb18030 = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
            )
        )
        if let gb = String(data: data, encoding: gb18030) {
            return gb
        }
        if let latin1 = String(data: data, encoding: .isoLatin1) {
            return latin1
        }
        return stripUTF8BOM(String(decoding: data, as: UTF8.self))
    }

    private static func stripUTF8BOM(_ text: String) -> String {
        if text.hasPrefix("\u{FEFF}") {
            return String(text.dropFirst())
        }
        return text
    }

    static func loadPDF(from url: URL) -> PDFDocument? {
        // 1. Fast direct path only when materialized locally (avoid stalling on evicted iCloud PDFs).
        if !shouldSkipDirectRead(isEvicted: isEvictedPlaceholder(at: url)),
           let direct = PDFDocument(url: url), direct.pageCount > 0 {
            return direct
        }
        // 2. Fallback via readData (handles security scope + iCloud download)
        if let data = try? readData(from: url),
           let doc = PDFDocument(data: data), doc.pageCount > 0 {
            return doc
        }
        return nil
    }

    static func loadDownsampledImage(from url: URL, maxPixelSize: CGFloat = 2400) -> UIImage? {
        guard let data = try? readData(from: url) else { return nil }
        let sourceOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: false
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else {
            return UIImage(data: data)
        }
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) {
            return UIImage(cgImage: cgImage)
        }
        return UIImage(data: data)
    }

    static func scanWorkspace(root: URL, recursive: Bool = true) throws -> [LeafspanDocument] {
        try LeafspanWorkspaceScanner.scan(root: root, recursive: recursive)
    }
}

/// Compact cloud/File Provider status indicator for iPadOS/iOS documents.
/// Uses `LeafspanCloudFileInspector` and live `LeafspanDocumentFilePresenter`
/// notifications; stays hidden for local-only files.
@MainActor
final class IPadCloudStatusRefreshCoalescer {
    private let delay: Duration
    private var pendingTask: Task<Void, Never>?
    private(set) var scheduledCount: Int = 0
    private(set) var executedCount: Int = 0

    init(delay: Duration = .milliseconds(180)) {
        self.delay = delay
    }

    func schedule(_ work: @escaping @MainActor () async -> Void) {
        scheduledCount += 1
        pendingTask?.cancel()
        let delay = self.delay
        pendingTask = Task { @MainActor [weak self] in
            if delay > .zero {
                try? await Task.sleep(for: delay)
            }
            guard !Task.isCancelled else { return }
            self?.executedCount += 1
            await work()
        }
    }

    func cancel() {
        pendingTask?.cancel()
        pendingTask = nil
    }
}

@MainActor
final class IPadCloudDownloadTracker: ObservableObject {
    enum ItemState: Equatable {
        case downloading
        case failed(message: String)
    }

    static let shared = IPadCloudDownloadTracker()

    @Published private(set) var states: [URL: ItemState] = [:]
    private var activeTasks: [URL: Task<Void, Never>] = [:]

    private init() {}

    func state(for url: URL) -> ItemState? {
        states[url.standardizedFileURL]
    }

    func clear(for url: URL) {
        let target = url.standardizedFileURL
        activeTasks.removeValue(forKey: target)?.cancel()
        if states[target] != nil {
            states.removeValue(forKey: target)
        }
    }

    func cancel(for url: URL) {
        let target = url.standardizedFileURL
        activeTasks.removeValue(forKey: target)?.cancel()
        if case .downloading = states[target] {
            states.removeValue(forKey: target)
        }
    }

    func triggerDownload(
        for url: URL,
        onComplete: (@MainActor (LeafspanCloudDownloadResult) -> Void)? = nil
    ) {
        let target = url.standardizedFileURL
        activeTasks.removeValue(forKey: target)?.cancel()
        states[target] = .downloading
        let task = Task.detached(priority: .utility) {
            let scoped = target.startAccessingSecurityScopedResource()
            defer {
                if scoped {
                    target.stopAccessingSecurityScopedResource()
                }
            }
            let result = LeafspanCloudFileInspector.startDownloadingEvictedItemsDetailed(under: target)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard !Task.isCancelled else { return }
                IPadCloudDownloadTracker.shared.activeTasks.removeValue(forKey: target)
                if let errorMessage = result.firstErrorMessage {
                    IPadCloudDownloadTracker.shared.states[target] = .failed(message: errorMessage)
                } else if result.requestedCount == 0 {
                    IPadCloudDownloadTracker.shared.clear(for: target)
                }
                onComplete?(result)
            }
        }
        activeTasks[target] = task
    }
}

@MainActor
enum IPadCloudDownloadActions {
    static func triggerDownload(
        for url: URL,
        onComplete: (@MainActor (LeafspanCloudDownloadResult) -> Void)? = nil
    ) {
        IPadCloudDownloadTracker.shared.triggerDownload(for: url, onComplete: onComplete)
    }
}

enum IPadCloudBadgeInteractionPolicy {
    static func shouldAllowRetryTap(canRetry: Bool, allowsRetryTap: Bool) -> Bool {
        canRetry && allowsRetryTap
    }
}

struct IPadCloudStatusBadge: View {
    let url: URL
    var showsPillBackground: Bool = false
    var allowsRetryTap: Bool = true
    @ObservedObject private var downloadTracker = IPadCloudDownloadTracker.shared
    @State private var status: LeafspanCloudFileStatus = .local
    @State private var presenter: LeafspanDocumentFilePresenter?
    @State private var refreshCoalescer = IPadCloudStatusRefreshCoalescer()

    private var effectiveStatus: LeafspanCloudFileStatus {
        switch downloadTracker.state(for: url) {
        case .downloading:
            return .downloading
        case .failed(let message):
            return .downloadFailed(message: message)
        case nil:
            return status
        }
    }

    var body: some View {
        Group {
            let current = effectiveStatus
            if current == .downloading {
                let spinner = ProgressView()
                    .controlSize(.mini)
                    .accessibilityLabel(String(localized: "Downloading from cloud"))
                if showsPillBackground {
                    spinner
                        .padding(5)
                        .background(.ultraThinMaterial, in: Circle())
                        .padding(8)
                } else {
                    spinner
                }
            } else if let badge = descriptor(for: current) {
                let icon = Image(systemName: badge.symbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(badge.color)
                    .accessibilityLabel(badge.label)
                let visualBadge = Group {
                    if showsPillBackground {
                        icon
                            .padding(5)
                            .background(.ultraThinMaterial, in: Circle())
                            .padding(8)
                    } else {
                        icon
                    }
                }
                if IPadCloudBadgeInteractionPolicy.shouldAllowRetryTap(
                    canRetry: badge.canRetry,
                    allowsRetryTap: allowsRetryTap
                ) {
                    Button {
                        downloadTracker.triggerDownload(for: url)
                    } label: {
                        visualBadge
                            .frame(
                                minWidth: LeafspanDesignMetrics.minimumInteractiveTarget,
                                minHeight: LeafspanDesignMetrics.minimumInteractiveTarget,
                                alignment: showsPillBackground ? .topLeading : .center
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(String(localized: "Tap to download or retry"))
                    .accessibilityIdentifier("leafspan.cloud.badge.retry")
                } else {
                    visualBadge
                        .allowsHitTesting(false)
                }
            }
        }
        .task(id: url) {
            await observeCloudStatus(for: url)
        }
        .onDisappear {
            refreshCoalescer.cancel()
            presenter?.stop()
            presenter = nil
        }
    }

    @MainActor
    private func observeCloudStatus(for url: URL) async {
        refreshCoalescer.cancel()
        presenter?.stop()
        presenter = nil
        let target = url.standardizedFileURL
        let detected = await Task.detached(priority: .utility) {
            LeafspanCloudFileInspector.status(for: target)
        }.value
        guard !Task.isCancelled else { return }
        if status != detected {
            status = detected
        }
        reconcileTracker(for: target, with: detected)
        if detected != .local {
            let coalescer = refreshCoalescer
            let filePresenter = LeafspanDocumentFilePresenter(url: target) { _ in
                Task { @MainActor in
                    guard self.url.standardizedFileURL == target else { return }
                    coalescer.schedule {
                        guard !Task.isCancelled, self.url.standardizedFileURL == target else { return }
                        let refreshed = await Task.detached(priority: .utility) {
                            LeafspanCloudFileInspector.status(for: target)
                        }.value
                        guard !Task.isCancelled, self.url.standardizedFileURL == target else { return }
                        if status != refreshed {
                            status = refreshed
                        }
                        reconcileTracker(for: target, with: refreshed)
                    }
                }
            }
            presenter = filePresenter
            filePresenter.start()
        }
    }

    @MainActor
    private func reconcileTracker(for target: URL, with detected: LeafspanCloudFileStatus) {
        switch detected {
        case .local, .downloaded, .providerSyncUnknown, .downloadFailed:
            downloadTracker.clear(for: target)
        case .downloading, .metadataOnly, .conflict, .permissionRevoked:
            break
        }
    }

    private struct BadgeDescriptor {
        let symbol: String
        let color: Color
        let label: String
        var canRetry: Bool = false
    }

    private func descriptor(for status: LeafspanCloudFileStatus) -> BadgeDescriptor? {
        switch status {
        case .local:
            return nil
        case .downloaded:
            return BadgeDescriptor(symbol: "icloud", color: .secondary, label: String(localized: "Cloud synced"))
        case .metadataOnly:
            return BadgeDescriptor(symbol: "icloud.and.arrow.down", color: .orange, label: String(localized: "Cloud placeholder"), canRetry: true)
        case .downloading:
            return BadgeDescriptor(symbol: "arrow.triangle.2.circlepath.icloud", color: .accentColor, label: String(localized: "Downloading from cloud"))
        case .downloadFailed(let message):
            let base = String(localized: "Cloud download failed")
            let label = message.isEmpty ? base : "\(base): \(message)"
            return BadgeDescriptor(symbol: "exclamationmark.icloud.fill", color: .red, label: label, canRetry: true)
        case .conflict:
            return BadgeDescriptor(symbol: "exclamationmark.icloud", color: .red, label: String(localized: "Cloud conflict detected"))
        case .permissionRevoked:
            return BadgeDescriptor(symbol: "lock.icloud", color: .red, label: String(localized: "Cloud permission needed"))
        case .providerSyncUnknown:
            return BadgeDescriptor(symbol: "externaldrive.badge.icloud", color: .secondary, label: String(localized: "Saved locally"))
        }
    }
}

/// Non-blocking top banner shown when a `.leafnote` package has missing,
/// evicted, or conflicting ink layers after a partial cloud sync.
struct IPadLeafnoteIntegrityBanner: View {
    let report: LeafspanInkPackageIntegrityReport
    let onRetry: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.icloud")
                .foregroundStyle(.orange)
            Text(summaryText)
                .font(.caption)
                .foregroundStyle(.primary)
                .lineLimit(2)
            Spacer(minLength: 4)
            Button(String(localized: "Refresh"), action: onRetry)
                .font(.caption.weight(.semibold))
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .accessibilityIdentifier("leafspan.handwritten.integrityBanner.refresh")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.horizontal, 14)
        .padding(.top, 8)
    }

    private var summaryText: String {
        if report.hasUnresolvedConflicts {
            return String(localized: "Cloud conflict detected in handwritten layers. Refresh after sync completes.")
        }
        if !report.evictedLayerIDs.isEmpty {
            return String(localized: "Some handwritten layers are still in the cloud and not yet downloaded.")
        }
        return String(localized: "Some handwritten layers are missing from this package. Wait for cloud sync and refresh.")
    }
}


/// Shared load-error and `.leafnote` cloud-integrity overlay for handwritten notes.
struct IPadHandwrittenLoadStatusOverlay: View {
    let descriptorPresent: Bool
    let loadErrorMessage: String?
    let integrityReport: LeafspanInkPackageIntegrityReport?
    let canvasColor: Color
    var pageLoadErrorMessage: String? = nil
    var pageLoadErrorIsCloudEvicted: Bool = false
    var onRetryPage: (() -> Void)? = nil
    var onDownloadPage: (() -> Void)? = nil
    let onRefresh: () -> Void

    var body: some View {
        ZStack(alignment: .top) {
            if !descriptorPresent, let loadErrorMessage {
                ZStack {
                    canvasColor
                    ContentUnavailableView {
                        Label(
                            String(localized: "Unable to Open Document"),
                            systemImage: "exclamationmark.triangle"
                        )
                    } description: {
                        Text(loadErrorMessage)
                    } actions: {
                        Button(String(localized: "Refresh"), action: onRefresh)
                            .buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("leafspan.handwritten.loadError.refresh")
                    }
                }
            } else if descriptorPresent, let pageLoadErrorMessage {
                ZStack {
                    canvasColor.opacity(0.94)
                    ContentUnavailableView {
                        Label(
                            pageLoadErrorIsCloudEvicted
                                ? String(localized: "Page Not Downloaded")
                                : String(localized: "Unable to Load Page"),
                            systemImage: pageLoadErrorIsCloudEvicted
                                ? "icloud.and.arrow.down"
                                : "exclamationmark.triangle"
                        )
                    } description: {
                        Text(pageLoadErrorMessage)
                    } actions: {
                        HStack(spacing: 10) {
                            if pageLoadErrorIsCloudEvicted, let onDownloadPage {
                                Button(String(localized: "Download"), action: onDownloadPage)
                                    .buttonStyle(.borderedProminent)
                                    .accessibilityIdentifier("leafspan.handwritten.pageLoadError.download")
                            }
                            Button(String(localized: "Retry"), action: onRetryPage ?? onRefresh)
                                .buttonStyle(.bordered)
                                .accessibilityIdentifier("leafspan.handwritten.pageLoadError.retry")
                        }
                    }
                }
            } else if let report = integrityReport, !report.isComplete {
                IPadLeafnoteIntegrityBanner(report: report, onRetry: onRefresh)
            }
        }
    }
}
