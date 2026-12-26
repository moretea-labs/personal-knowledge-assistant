import Foundation
import ImageIO
import LeafspanShared
import PDFKit
import PencilKit
import UIKit

/// Memory-bounded, off-main-thread thumbnail and excerpt cache for Level-1 Library Hub cards.
///
/// Renders:
/// - Real Page-1 thumbnails for PDFs
/// - Real Page-1 PencilKit ink previews for `.leafnote` packages
/// - Fast ImageIO thumbnails for local images
/// - Fast head-only (first 640 bytes) cleaned text excerpts for Markdown notes
extension Notification.Name {
    static let leafspanThumbnailDidInvalidate = Notification.Name("leafspan.ipad.thumbnailDidInvalidate")
}

/// Cancellation-aware bounded concurrency limiter so fast scrolling never
/// floods CPU/I/O with dozens of simultaneous PDF/image/ink renders.
private actor IPadThumbnailConcurrencyGate {
    private let maxConcurrent: Int
    private var activeCount = 0
    private var waiters: [(id: UUID, continuation: CheckedContinuation<Bool, Never>)] = []

    init(maxConcurrent: Int) {
        self.maxConcurrent = max(1, maxConcurrent)
    }

    func acquire() async -> Bool {
        if Task.isCancelled { return false }
        if activeCount < maxConcurrent {
            activeCount += 1
            return true
        }
        let waiterID = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(returning: false)
                } else if activeCount < maxConcurrent {
                    activeCount += 1
                    continuation.resume(returning: true)
                } else {
                    waiters.append((waiterID, continuation))
                }
            }
        } onCancel: {
            Task { await self.cancelWaiter(id: waiterID) }
        }
    }

    func release() {
        while !waiters.isEmpty {
            let next = waiters.removeFirst()
            next.continuation.resume(returning: true)
            return
        }
        activeCount = max(0, activeCount - 1)
    }

    private func cancelWaiter(id: UUID) {
        if let idx = waiters.firstIndex(where: { $0.id == id }) {
            let waiter = waiters.remove(at: idx)
            waiter.continuation.resume(returning: false)
        }
    }
}

final class IPadShelfThumbnailCache: @unchecked Sendable {
    static let shared = IPadShelfThumbnailCache()

    private let imageCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 180
        cache.totalCostLimit = 40 * 1024 * 1024
        return cache
    }()

    private final class ExcerptEntry: NSObject {
        let text: String
        let modifiedAt: Date?

        init(text: String, modifiedAt: Date?) {
            self.text = text
            self.modifiedAt = modifiedAt
        }
    }

    private let excerptCache: NSCache<NSString, ExcerptEntry> = {
        let cache = NSCache<NSString, ExcerptEntry>()
        cache.countLimit = 300
        cache.totalCostLimit = 4 * 1024 * 1024
        return cache
    }()

    private let renderGate = IPadThumbnailConcurrencyGate(maxConcurrent: 3)
    private let excerptGate = IPadThumbnailConcurrencyGate(maxConcurrent: 4)
    private let stateLock = NSLock()
    private var cachedImagePaths: Set<String> = []
    private var cachedExcerptPaths: Set<String> = []
    private var isDiskTrimRunning = false
    private var lastDiskTrimAt: Date = .distantPast
    private var diskWritesSinceLastTrim: Int = 0
    private var memoryWarningObserver: NSObjectProtocol?
    private let diskCacheDirectory: URL?

    private init() {
        if let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first {
            let dir = caches.appendingPathComponent("LeafspanThumbnails", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            self.diskCacheDirectory = dir
        } else {
            self.diskCacheDirectory = nil
        }
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.handleMemoryWarning()
        }
        LeafspanResourceGovernor.shared.registerCache(id: "ipad_shelf_thumbnail") { [weak self] scale in
            guard let self else { return }
            if scale <= 0 {
                self.handleMemoryWarning()
            } else {
                self.imageCache.totalCostLimit = max(4 * 1024 * 1024, Int(Double(40 * 1024 * 1024) * scale))
                self.imageCache.countLimit = max(24, Int(Double(180) * scale))
                self.excerptCache.totalCostLimit = max(512 * 1024, Int(Double(4 * 1024 * 1024) * scale))
                self.excerptCache.countLimit = max(32, Int(Double(300) * scale))
            }
        }
    }

    deinit {
        if let memoryWarningObserver {
            NotificationCenter.default.removeObserver(memoryWarningObserver)
        }
    }

    private func handleMemoryWarning() {
        imageCache.removeAllObjects()
        excerptCache.removeAllObjects()
        stateLock.lock()
        cachedImagePaths.removeAll()
        cachedExcerptPaths.removeAll()
        stateLock.unlock()
    }

    func clearMemoryCaches() {
        handleMemoryWarning()
    }

    var cacheDirectoryURL: URL? {
        diskCacheDirectory
    }

    func cachedImage(for url: URL) -> UIImage? {
        imageCache.object(forKey: cacheKey(for: url))
    }

    func cachedImage(forPath standardizedPath: String) -> UIImage? {
        imageCache.object(forKey: standardizedPath as NSString)
    }

    func cachedExcerpt(for url: URL, modifiedAt: Date? = nil) -> String? {
        cachedExcerpt(forPath: url.standardizedFileURL.path, modifiedAt: modifiedAt)
    }

    func cachedExcerpt(forPath standardizedPath: String, modifiedAt: Date? = nil) -> String? {
        guard let entry = excerptCache.object(forKey: standardizedPath as NSString) else {
            return nil
        }
        if let modifiedAt, entry.modifiedAt != modifiedAt {
            return nil
        }
        return entry.text
    }

    func invalidate(url: URL) {
        let stdPath = url.standardizedFileURL.path
        removeCachedEntries(matching: [stdPath])
    }

    func invalidateSubtree(url: URL) {
        let stdURL = url.standardizedFileURL
        let stdPath = stdURL.path
        let canonicalPath = stdURL.resolvingSymlinksInPath().standardizedFileURL.path
        let candidates = Set([stdPath, canonicalPath])
        let prefixes = candidates.map { $0 == "/" ? "/" : ($0.hasSuffix("/") ? $0 : $0 + "/") }

        stateLock.lock()
        var matching = Set<String>([stdPath])
        for path in cachedImagePaths where candidates.contains(path) || prefixes.contains(where: { path.hasPrefix($0) }) {
            matching.insert(path)
        }
        for path in cachedExcerptPaths where candidates.contains(path) || prefixes.contains(where: { path.hasPrefix($0) }) {
            matching.insert(path)
        }
        stateLock.unlock()

        removeCachedEntries(matching: Array(matching))
    }

    private func removeCachedEntries(matching paths: [String]) {
        guard !paths.isEmpty else { return }
        stateLock.lock()
        for stdPath in paths {
            let key = stdPath as NSString
            imageCache.removeObject(forKey: key)
            excerptCache.removeObject(forKey: key)
            cachedImagePaths.remove(stdPath)
            cachedExcerptPaths.remove(stdPath)
        }
        stateLock.unlock()

        let prefixes = Set(paths.map { Self.fnv1aHex($0) + "_" })
        if let dir = diskCacheDirectory {
            Task.detached(priority: .background) {
                let fm = FileManager.default
                if let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
                    for file in entries where prefixes.contains(where: { file.lastPathComponent.hasPrefix($0) }) {
                        try? fm.removeItem(at: file)
                    }
                }
            }
        }
        DispatchQueue.main.async {
            for stdPath in paths {
                NotificationCenter.default.post(
                    name: .leafspanThumbnailDidInvalidate,
                    object: stdPath
                )
            }
        }
    }

    @discardableResult
    func pruneStaleEntries(underRoot rootPath: String, keepingPaths validPaths: Set<String>) -> Int {
        let rootURL = URL(fileURLWithPath: rootPath).standardizedFileURL
        let standardizedRoot = rootURL.path
        let canonicalRoot = rootURL.resolvingSymlinksInPath().standardizedFileURL.path
        let prefixes = Set([standardizedRoot, canonicalRoot]).map {
            $0 == "/" ? "/" : ($0.hasSuffix("/") ? $0 : $0 + "/")
        }
        var expandedValidPaths = validPaths
        expandedValidPaths.reserveCapacity(validPaths.count * 2)
        for path in validPaths {
            let url = URL(fileURLWithPath: path).standardizedFileURL
            expandedValidPaths.insert(url.path)
            expandedValidPaths.insert(url.resolvingSymlinksInPath().standardizedFileURL.path)
        }

        func isStaleUnderRoot(_ path: String) -> Bool {
            guard prefixes.contains(where: { path.hasPrefix($0) }) else { return false }
            if expandedValidPaths.contains(path) { return false }
            let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
            return !expandedValidPaths.contains(resolved)
        }

        stateLock.lock()
        let staleImages = cachedImagePaths.filter(isStaleUnderRoot)
        let staleExcerpts = cachedExcerptPaths.filter(isStaleUnderRoot)
        for path in staleImages {
            cachedImagePaths.remove(path)
            imageCache.removeObject(forKey: path as NSString)
        }
        for path in staleExcerpts {
            cachedExcerptPaths.remove(path)
            excerptCache.removeObject(forKey: path as NSString)
        }
        stateLock.unlock()

        if !staleImages.isEmpty, let dir = diskCacheDirectory {
            let stalePrefixes = Set(staleImages.map { Self.fnv1aHex($0) + "_" })
            Task.detached(priority: .background) {
                let fm = FileManager.default
                guard let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
                    return
                }
                for file in entries {
                    let name = file.lastPathComponent
                    if stalePrefixes.contains(where: { name.hasPrefix($0) }) {
                        try? fm.removeItem(at: file)
                    }
                }
            }
        }
        return staleImages.count + staleExcerpts.count
    }

    func loadThumbnail(for document: LeafspanDocument) async -> UIImage? {
        let key = document.id as NSString
        if let existing = imageCache.object(forKey: key) {
            return existing
        }
        guard !Task.isCancelled else { return nil }

        let url = document.url
        let docPath = document.id
        let modifiedAt = document.modifiedAt
        let kind = document.kind
        let diskDir = diskCacheDirectory

        // Fast-path: check persistent disk thumbnail cache before acquiring heavy render slot.
        if let diskDir,
           let diskImage = await Task.detached(priority: .userInitiated, operation: {
               Self.loadDiskThumbnail(for: url, path: docPath, modifiedAt: modifiedAt, in: diskDir)
           }).value {
            let cost = Int(diskImage.size.width * diskImage.size.height * diskImage.scale * 4)
            imageCache.setObject(diskImage, forKey: key, cost: max(1, cost))
            recordCachedImagePath(docPath)
            return diskImage
        }

        guard !Task.isCancelled else { return nil }
        guard !IPadCoordinatedFileReader.isEvictedPlaceholder(at: url) else { return nil }
        guard await renderGate.acquire() else { return nil }
        defer {
            Task { await renderGate.release() }
        }

        // Re-check memory cache after waiting in queue (another card may have populated it).
        if let existing = imageCache.object(forKey: key) {
            return existing
        }
        guard !Task.isCancelled else { return nil }

        let generated: UIImage? = await Task.detached(priority: .utility) {
            guard !Task.isCancelled else { return nil }
            switch kind {
            case .pdf:
                return Self.renderPDFThumbnail(url: url)
            case .image:
                return IPadCoordinatedFileReader.loadDownsampledImage(from: url, maxPixelSize: 320)
            case .handwritten:
                return await Self.renderHandwrittenThumbnail(url: url)
            case .markdown, .mindMap, .folder, .other:
                return nil
            }
        }.value

        if let generated {
            let cost = Int(generated.size.width * generated.size.height * generated.scale * 4)
            imageCache.setObject(generated, forKey: key, cost: max(1, cost))
            recordCachedImagePath(docPath)
            if let diskDir,
               LeafspanResourceGovernor.shared.currentBudget().allowsDiskCacheWrites,
               !LeafspanResourceGovernor.shared.isLowDiskSpace(at: diskDir) {
                scheduleDiskTrimIfNeeded(in: diskDir, didWriteFile: true)
                let writer = Task.detached(priority: .background) {
                    guard !Task.isCancelled else { return }
                    Self.saveDiskThumbnail(generated, for: url, path: docPath, modifiedAt: modifiedAt, in: diskDir)
                }
                _ = LeafspanResourceGovernor.shared.registerTask(scope: .backgroundPrewarm) {
                    writer.cancel()
                }
            }
        }
        return generated
    }

    func loadMarkdownExcerpt(for document: LeafspanDocument) async -> String? {
        await loadMarkdownExcerpt(for: document.url, modifiedAt: document.modifiedAt)
    }

    func loadMarkdownExcerpt(for url: URL, modifiedAt: Date? = nil) async -> String? {
        let stdPath = url.standardizedFileURL.path
        let key = stdPath as NSString
        if let existing = excerptCache.object(forKey: key),
           modifiedAt == nil || existing.modifiedAt == modifiedAt {
            return existing.text
        }
        guard !Task.isCancelled else { return nil }
        guard !IPadCoordinatedFileReader.isEvictedPlaceholder(at: url) else { return nil }
        guard await excerptGate.acquire() else { return nil }
        defer {
            Task { await excerptGate.release() }
        }
        if let existing = excerptCache.object(forKey: key),
           modifiedAt == nil || existing.modifiedAt == modifiedAt {
            return existing.text
        }
        guard !Task.isCancelled else { return nil }

        let extracted: String? = await Task.detached(priority: .utility) {
            guard !Task.isCancelled else { return nil }
            return Self.readMarkdownExcerpt(url: url)
        }.value

        if let extracted {
            excerptCache.setObject(ExcerptEntry(text: extracted, modifiedAt: modifiedAt), forKey: key)
            recordCachedExcerptPath(stdPath)
        }
        return extracted
    }

    private func cacheKey(for url: URL) -> NSString {
        url.standardizedFileURL.path as NSString
    }

    private func recordCachedImagePath(_ path: String) {
        stateLock.lock()
        cachedImagePaths.insert(path)
        stateLock.unlock()
    }

    private func recordCachedExcerptPath(_ path: String) {
        stateLock.lock()
        cachedExcerptPaths.insert(path)
        stateLock.unlock()
    }

    private func scheduleDiskTrimIfNeeded(in directory: URL, didWriteFile: Bool = false) {
        let now = Date()
        stateLock.lock()
        if didWriteFile {
            diskWritesSinceLastTrim += 1
        }
        let elapsed = now.timeIntervalSince(lastDiskTrimAt)
        let shouldRun = !isDiskTrimRunning && (lastDiskTrimAt == .distantPast || diskWritesSinceLastTrim >= 24 || elapsed >= 300)
        if shouldRun {
            isDiskTrimRunning = true
            lastDiskTrimAt = now
            diskWritesSinceLastTrim = 0
        }
        stateLock.unlock()
        guard shouldRun else { return }

        Task.detached(priority: .background) { [weak self] in
            defer {
                if let self {
                    self.stateLock.withLock {
                        self.isDiskTrimRunning = false
                    }
                }
            }
            let fm = FileManager.default
            guard let files = try? fm.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
            ) else { return }

            let maxAge: TimeInterval = 14 * 24 * 3600
            let maxCount = 360
            let targetCount = 240
            let maxBytes = 36 * 1024 * 1024
            let targetBytes = 24 * 1024 * 1024

            var retained: [(url: URL, date: Date, size: Int)] = []
            retained.reserveCapacity(files.count)
            var totalBytes = 0

            for file in files {
                let attrs = try? fm.attributesOfItem(atPath: file.path)
                let date = (attrs?[.modificationDate] as? Date) ?? .distantPast
                let size = (attrs?[.size] as? NSNumber)?.intValue ?? 0
                if now.timeIntervalSince(date) > maxAge {
                    try? fm.removeItem(at: file)
                } else {
                    retained.append((file, date, size))
                    totalBytes += size
                }
            }

            guard retained.count > maxCount || totalBytes > maxBytes else { return }
            retained.sort { $0.date < $1.date }
            var remainingCount = retained.count
            for item in retained {
                guard remainingCount > targetCount || totalBytes > targetBytes else { break }
                try? fm.removeItem(at: item.url)
                remainingCount -= 1
                totalBytes = max(0, totalBytes - item.size)
            }
        }
    }

    private nonisolated static func diskCacheURL(
        for url: URL,
        path: String,
        modifiedAt: Date?,
        in directory: URL
    ) -> URL? {
        let resolvedDate = modifiedAt
            ?? ((try? FileManager.default.attributesOfItem(atPath: url.standardizedFileURL.path)[.modificationDate]) as? Date)
        let stamp = Int64((resolvedDate?.timeIntervalSince1970 ?? 0).rounded())
        return directory.appendingPathComponent("\(fnv1aHex(path))_\(stamp).jpg")
    }

    private nonisolated static func loadDiskThumbnail(
        for url: URL,
        path: String,
        modifiedAt: Date?,
        in directory: URL
    ) -> UIImage? {
        guard let cacheURL = diskCacheURL(for: url, path: path, modifiedAt: modifiedAt, in: directory),
              FileManager.default.fileExists(atPath: cacheURL.path),
              let data = try? Data(contentsOf: cacheURL, options: [.mappedIfSafe]),
              let image = UIImage(data: data) else {
            return nil
        }
        return image
    }

    private nonisolated static func saveDiskThumbnail(
        _ image: UIImage,
        for url: URL,
        path: String,
        modifiedAt: Date?,
        in directory: URL
    ) {
        guard let cacheURL = diskCacheURL(for: url, path: path, modifiedAt: modifiedAt, in: directory),
              let jpeg = image.jpegData(compressionQuality: 0.78) else {
            return
        }
        try? jpeg.write(to: cacheURL, options: [.atomic])
    }

    private nonisolated static func fnv1aHex(_ string: String) -> String {
        var hash: UInt64 = 14695981039346656037
        for byte in string.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return String(hash, radix: 16)
    }

    private nonisolated static func renderPDFThumbnail(url: URL) -> UIImage? {
        guard !IPadCoordinatedFileReader.isEvictedPlaceholder(at: url),
              let pdf = IPadCoordinatedFileReader.loadPDF(from: url),
              !pdf.isLocked,
              let page = pdf.page(at: 0) else {
            return nil
        }
        return page.thumbnail(of: CGSize(width: 240, height: 290), for: .cropBox)
    }

    private nonisolated static func renderHandwrittenThumbnail(url: URL) async -> UIImage? {
        let store = LeafspanInkPackageStore(rootURL: url)
        guard let descriptor = try? await store.loadDocument(),
              let firstPage = descriptor.pages.first else {
            return nil
        }

        var drawing: PKDrawing?
        if let firstLayer = descriptor.layers.first(where: { $0.pageID == firstPage.id }),
           let payload = try? await store.loadPayload(for: firstLayer),
           let loaded = try? PKDrawing(data: payload),
           !loaded.bounds.isEmpty {
            drawing = loaded
        }

        let pageNodes = descriptor.nodes.filter { $0.pageID == firstPage.id }
        let pageConnectors = descriptor.connectors.filter { $0.pageID == firstPage.id }

        guard drawing != nil || !pageNodes.isEmpty else {
            return nil
        }

        let targetSize = CGSize(width: 320, height: 380)
        var contentBounds = CGRect.null
        if let drawing, !drawing.bounds.isEmpty {
            contentBounds = contentBounds.union(drawing.bounds)
        }
        for node in pageNodes {
            let nr = CGRect(
                x: node.x - node.width / 2,
                y: node.y - node.height / 2,
                width: node.width,
                height: node.height
            )
            contentBounds = contentBounds.union(nr)
        }
        if contentBounds.isNull || contentBounds.isEmpty {
            return nil
        }
        let paddedBounds = contentBounds.insetBy(dx: -44, dy: -44)
        let sourceWidth = max(320, paddedBounds.width)
        let sourceHeight = max(320, paddedBounds.height)
        let sourceRect = CGRect(
            x: paddedBounds.midX - sourceWidth / 2,
            y: paddedBounds.midY - sourceHeight / 2,
            width: sourceWidth,
            height: sourceHeight
        )
        let scale = min((targetSize.width - 20) / sourceRect.width, (targetSize.height - 20) / sourceRect.height)
        let originX = (targetSize.width - sourceRect.width * scale) / 2
        let originY = (targetSize.height - sourceRect.height * scale) / 2

        let renderer = UIGraphicsImageRenderer(size: targetSize)
        return renderer.image { ctx in
            UIColor.systemBackground.setFill()
            ctx.fill(CGRect(origin: .zero, size: targetSize))

            if let drawing {
                let inkImg = drawing.image(from: sourceRect, scale: 1.0)
                let drawRect = CGRect(
                    x: originX,
                    y: originY,
                    width: sourceRect.width * scale,
                    height: sourceRect.height * scale
                )
                inkImg.draw(in: drawRect)
            }

            if !pageNodes.isEmpty {
                let offset = CGPoint(
                    x: originX - sourceRect.minX * scale,
                    y: originY - sourceRect.minY * scale
                )
                LeafspanSketchCGContextRenderer.drawDiagram(
                    nodes: pageNodes,
                    connectors: pageConnectors,
                    in: ctx.cgContext,
                    scale: scale,
                    originOffset: offset,
                    compactThumbnail: true
                )
            }
        }
    }

    private nonisolated static let underscoreBoldExcerptRegex = try? NSRegularExpression(
        pattern: #"(?<![_\p{L}\p{N}])__(?=\S)(.+?)(?<=\S)__(?![_\p{L}\p{N}])"#
    )

    private nonisolated static func readMarkdownExcerpt(url: URL) -> String? {
        guard !IPadCoordinatedFileReader.isEvictedPlaceholder(at: url),
              let handle = try? FileHandle(forReadingFrom: url) else {
            return nil
        }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 768), !data.isEmpty else {
            return nil
        }
        let raw = IPadCoordinatedFileReader.decodePrefixText(from: data)
        var lines: [String] = []
        var inFrontmatter = false
        for (idx, rawLine) in raw.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if idx == 0 && trimmed == "---" {
                inFrontmatter = true
                continue
            }
            if inFrontmatter {
                if trimmed == "---" { inFrontmatter = false }
                continue
            }
            if trimmed.isEmpty || trimmed.hasPrefix("```") || trimmed.hasPrefix("---") {
                continue
            }
            var cleaned = trimmed
            while cleaned.hasPrefix("#") || cleaned.hasPrefix(">") || cleaned.hasPrefix("-") || cleaned.hasPrefix("*") {
                cleaned.removeFirst()
                cleaned = cleaned.trimmingCharacters(in: .whitespaces)
            }
            cleaned = cleaned
                .replacingOccurrences(of: "**", with: "")
                .replacingOccurrences(of: "`", with: "")
            if cleaned.contains("__"), let regex = underscoreBoldExcerptRegex {
                let nsRange = NSRange(location: 0, length: (cleaned as NSString).length)
                cleaned = regex.stringByReplacingMatches(in: cleaned, range: nsRange, withTemplate: "$1")
            }
            cleaned = LeafspanWorkspaceSearch.sanitizeSnippetMarkdown(cleaned)
            if !cleaned.isEmpty {
                lines.append(cleaned)
                if lines.count >= 5 { break }
            }
        }
        let result = lines.joined(separator: "\n")
        return result.isEmpty ? nil : result
    }
}
