import Foundation
import ImageIO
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

    static func readData(from url: URL) throws -> Data {
        // 1. Fast path: read directly if already materialized locally.
        if let direct = try? Data(contentsOf: url, options: [.mappedIfSafe]) {
            return direct
        }

        // 2. Try per-file security scope if needed.
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped {
                url.stopAccessingSecurityScopedResource()
            }
        }
        if scoped, let direct = try? Data(contentsOf: url, options: [.mappedIfSafe]) {
            return direct
        }

        // 3. If evicted in iCloud Drive, trigger download before coordinated read.
        if let values = try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]),
           values.ubiquitousItemDownloadingStatus == .notDownloaded {
            try? FileManager.default.startDownloadingUbiquitousItem(at: url)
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
        // 1. Fast direct path
        if let direct = PDFDocument(url: url), direct.pageCount > 0 {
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

/// Serializes Markdown saves and coordinated reads/tag mutations per canonical
/// file path so closing/reopening a note or editing tags never races an
/// in-flight background write.
@MainActor
final class IPadMarkdownSaveCoordinator {
    static let shared = IPadMarkdownSaveCoordinator()

    private struct Entry {
        let id: UUID
        let task: Task<Void, Never>
    }

    private struct OwnWriteRecord {
        let expectedPriorModifiedAt: Date?
        let writtenModifiedAt: Date?
    }

    private var inFlightByPath: [String: Entry] = [:]
    private var lastOwnWriteByPath: [String: OwnWriteRecord] = [:]

    private static func key(for url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }

    /// Synchronously primes the in-memory Markdown cache with `snapshot` and
    /// schedules a serialized disk write for `url`.
    @discardableResult
    func enqueueSave(
        _ snapshot: LeafspanMarkdownDocumentState,
        for url: URL,
        onComplete: (@MainActor (Result<LeafspanMarkdownDocumentState, Error>) -> Void)? = nil
    ) -> Task<Void, Never> {
        let targetURL = url.standardizedFileURL
        let pathKey = Self.key(for: targetURL)
        IPadMarkdownMemoryCache.shared.store(snapshot, for: targetURL)

        return enqueueSerialized(pathKey: pathKey) { [weak self] in
            var effectiveSnapshot = snapshot
            if let ownRecord = self?.lastOwnWriteByPath[pathKey],
               effectiveSnapshot.diskModifiedAt == ownRecord.expectedPriorModifiedAt {
                effectiveSnapshot.advanceDiskModifiedAt(ownRecord.writtenModifiedAt)
            }
            do {
                let saved = try await Task.detached(priority: .utility) {
                    try LeafspanMarkdownFileIO.save(effectiveSnapshot, to: targetURL)
                }.value
                if saved.lastConflictCopyURL == nil {
                    self?.lastOwnWriteByPath[pathKey] = OwnWriteRecord(
                        expectedPriorModifiedAt: snapshot.diskModifiedAt,
                        writtenModifiedAt: saved.diskModifiedAt
                    )
                }
                IPadShelfThumbnailCache.shared.invalidate(url: targetURL)
                IPadMarkdownMemoryCache.shared.invalidate(url: targetURL)
                IPadMarkdownMemoryCache.shared.store(saved, for: targetURL)
                onComplete?(.success(saved))
            } catch {
                onComplete?(.failure(error))
            }
        }
    }

    /// Suspends until all queued saves/mutations for `url` have finished
    /// writing to disk and updating caches.
    func waitForPendingSaves(at url: URL) async {
        let pathKey = Self.key(for: url)
        while let current = inFlightByPath[pathKey] {
            await current.task.value
        }
    }

    /// Serializes a disk mutation (such as frontmatter tag updates) behind any
    /// in-flight Markdown saves for `url` and invalidates caches afterwards.
    func performSerializedMutation<T: Sendable>(
        at url: URL,
        operation: @escaping @Sendable (URL) throws -> T
    ) async throws -> T {
        let targetURL = url.standardizedFileURL
        let pathKey = Self.key(for: targetURL)
        var outcome: Result<T, Error>!
        let barrier = enqueueSerialized(pathKey: pathKey) {
            do {
                let value = try await Task.detached(priority: .userInitiated) {
                    try operation(targetURL)
                }.value
                IPadShelfThumbnailCache.shared.invalidate(url: targetURL)
                IPadMarkdownMemoryCache.shared.invalidate(url: targetURL)
                outcome = .success(value)
            } catch {
                outcome = .failure(error)
            }
        }
        await barrier.value
        return try outcome.get()
    }

    @discardableResult
    private func enqueueSerialized(
        pathKey: String,
        work: @escaping @MainActor () async -> Void
    ) -> Task<Void, Never> {
        let previous = inFlightByPath[pathKey]?.task
        let entryID = UUID()
        let task = Task { @MainActor [weak self] in
            if let previous {
                await previous.value
            }
            defer {
                if self?.inFlightByPath[pathKey]?.id == entryID {
                    self?.inFlightByPath.removeValue(forKey: pathKey)
                    self?.lastOwnWriteByPath.removeValue(forKey: pathKey)
                }
            }
            await work()
        }
        inFlightByPath[pathKey] = Entry(id: entryID, task: task)
        return task
    }
}

/// Serializes `.leafnote` package writes per canonical bundle path across view
/// instances so closing, swapping panes, or quickly reopening a handwritten
/// note never races an in-flight payload or descriptor save.
@MainActor
final class IPadInkPackageSaveCoordinator {
    static let shared = IPadInkPackageSaveCoordinator()

    private struct Entry {
        let id: UUID
        let task: Task<Void, Never>
    }

    private var inFlightByPath: [String: Entry] = [:]

    private static func key(for url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }

    @discardableResult
    func enqueueWrite(
        for url: URL,
        write: @escaping @MainActor () async throws -> Void,
        onError: (@MainActor (Error) -> Void)? = nil
    ) -> Task<Void, Never> {
        let targetURL = url.standardizedFileURL
        let pathKey = Self.key(for: targetURL)
        let previous = inFlightByPath[pathKey]?.task
        let entryID = UUID()
        let task = Task { @MainActor [weak self] in
            if let previous {
                await previous.value
            }
            defer {
                if self?.inFlightByPath[pathKey]?.id == entryID {
                    self?.inFlightByPath.removeValue(forKey: pathKey)
                }
            }
            do {
                try await write()
                IPadShelfThumbnailCache.shared.invalidate(url: targetURL)
            } catch {
                onError?(error)
            }
        }
        inFlightByPath[pathKey] = Entry(id: entryID, task: task)
        return task
    }

    func waitForPendingWrites(at url: URL) async {
        let pathKey = Self.key(for: url)
        while let current = inFlightByPath[pathKey] {
            await current.task.value
        }
    }
}


/// Compact cloud/File Provider status indicator for iPadOS/iOS documents.
/// Uses `LeafspanCloudFileInspector` and live `LeafspanDocumentFilePresenter`
/// notifications; stays hidden for local-only files.
struct IPadCloudStatusBadge: View {
    let url: URL
    @State private var status: LeafspanCloudFileStatus = .local
    @State private var presenter: LeafspanDocumentFilePresenter?

    var body: some View {
        Group {
            if let badge = descriptor(for: status) {
                Image(systemName: badge.symbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(badge.color)
                    .accessibilityLabel(badge.label)
            }
        }
        .task(id: url) {
            await observeCloudStatus(for: url)
        }
        .onDisappear {
            presenter?.stop()
            presenter = nil
        }
    }

    @MainActor
    private func observeCloudStatus(for url: URL) async {
        presenter?.stop()
        presenter = nil
        let target = url.standardizedFileURL
        let detected = await Task.detached(priority: .utility) {
            LeafspanCloudFileInspector.status(for: target)
        }.value
        guard !Task.isCancelled else { return }
        status = detected
        if detected != .local {
            let filePresenter = LeafspanDocumentFilePresenter(url: target) { _ in
                Task { @MainActor in
                    guard self.url.standardizedFileURL == target else { return }
                    let refreshed = await Task.detached(priority: .utility) {
                        LeafspanCloudFileInspector.status(for: target)
                    }.value
                    guard self.url.standardizedFileURL == target else { return }
                    status = refreshed
                }
            }
            presenter = filePresenter
            filePresenter.start()
        }
    }

    private struct BadgeDescriptor {
        let symbol: String
        let color: Color
        let label: String
    }

    private func descriptor(for status: LeafspanCloudFileStatus) -> BadgeDescriptor? {
        switch status {
        case .local:
            return nil
        case .downloaded:
            return BadgeDescriptor(symbol: "icloud", color: .secondary, label: String(localized: "Cloud synced"))
        case .metadataOnly:
            return BadgeDescriptor(symbol: "icloud.and.arrow.down", color: .orange, label: String(localized: "Cloud placeholder"))
        case .downloading:
            return BadgeDescriptor(symbol: "arrow.triangle.2.circlepath.icloud", color: .accentColor, label: String(localized: "Downloading from cloud"))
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
            } else if let report = integrityReport, !report.isComplete {
                IPadLeafnoteIntegrityBanner(report: report, onRetry: onRefresh)
            }
        }
    }
}
