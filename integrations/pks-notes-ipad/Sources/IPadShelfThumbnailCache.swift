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

    private let excerptCache: NSCache<NSString, NSString> = {
        let cache = NSCache<NSString, NSString>()
        cache.countLimit = 300
        return cache
    }()

    private let renderGate = IPadThumbnailConcurrencyGate(maxConcurrent: 3)
    private let excerptGate = IPadThumbnailConcurrencyGate(maxConcurrent: 4)
    private let diskTrimLock = NSLock()
    private var didScheduleDiskTrim = false

    private lazy var diskCacheDirectory: URL? = {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        let dir = caches.appendingPathComponent("LeafspanThumbnails", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    func cachedImage(for url: URL) -> UIImage? {
        imageCache.object(forKey: cacheKey(for: url))
    }

    func cachedExcerpt(for url: URL) -> String? {
        excerptCache.object(forKey: cacheKey(for: url)) as String?
    }

    func invalidate(url: URL) {
        let key = cacheKey(for: url)
        imageCache.removeObject(forKey: key)
        excerptCache.removeObject(forKey: key)
        let prefix = Self.fnv1aHex(url.standardizedFileURL.path) + "_"
        if let dir = diskCacheDirectory {
            Task.detached(priority: .background) {
                let fm = FileManager.default
                if let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
                    for file in entries where file.lastPathComponent.hasPrefix(prefix) {
                        try? fm.removeItem(at: file)
                    }
                }
            }
        }
        DispatchQueue.main.async {
            NotificationCenter.default.post(
                name: .leafspanThumbnailDidInvalidate,
                object: url.standardizedFileURL.path
            )
        }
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
            return diskImage
        }

        guard !Task.isCancelled else { return nil }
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
            if let diskDir {
                scheduleDiskTrimIfNeeded(in: diskDir)
                Task.detached(priority: .background) {
                    Self.saveDiskThumbnail(generated, for: url, path: docPath, modifiedAt: modifiedAt, in: diskDir)
                }
            }
        }
        return generated
    }

    func loadMarkdownExcerpt(for url: URL) async -> String? {
        let key = cacheKey(for: url)
        if let existing = excerptCache.object(forKey: key) {
            return existing as String
        }
        guard !Task.isCancelled else { return nil }
        guard await excerptGate.acquire() else { return nil }
        defer {
            Task { await excerptGate.release() }
        }
        if let existing = excerptCache.object(forKey: key) {
            return existing as String
        }
        guard !Task.isCancelled else { return nil }

        let extracted: String? = await Task.detached(priority: .utility) {
            guard !Task.isCancelled else { return nil }
            return Self.readMarkdownExcerpt(url: url)
        }.value

        if let extracted {
            excerptCache.setObject(extracted as NSString, forKey: key)
        }
        return extracted
    }

    private func cacheKey(for url: URL) -> NSString {
        url.standardizedFileURL.path as NSString
    }

    private func scheduleDiskTrimIfNeeded(in directory: URL) {
        diskTrimLock.lock()
        let shouldRun = !didScheduleDiskTrim
        if shouldRun { didScheduleDiskTrim = true }
        diskTrimLock.unlock()
        guard shouldRun else { return }
        Task.detached(priority: .background) {
            let fm = FileManager.default
            guard let files = try? fm.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: [.skipsHiddenFiles]
            ), files.count > 450 else { return }
            let sorted = files.sorted { lhs, rhs in
                let lDate = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let rDate = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return lDate < rDate
            }
            for stale in sorted.prefix(files.count - 300) {
                try? fm.removeItem(at: stale)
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
            ?? (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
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
        guard let pdf = IPadCoordinatedFileReader.loadPDF(from: url),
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

        func mapPoint(_ pt: CGPoint) -> CGPoint {
            CGPoint(
                x: originX + (pt.x - sourceRect.minX) * scale,
                y: originY + (pt.y - sourceRect.minY) * scale
            )
        }

        func uiColorFromHex(_ hex: String?) -> UIColor? {
            guard let hex, !hex.isEmpty else { return nil }
            let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
            var val: UInt64 = 0
            guard Scanner(string: cleaned).scanHexInt64(&val) else { return nil }
            return UIColor(
                red: CGFloat((val >> 16) & 0xFF) / 255.0,
                green: CGFloat((val >> 8) & 0xFF) / 255.0,
                blue: CGFloat(val & 0xFF) / 255.0,
                alpha: 1.0
            )
        }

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
                let nodesByID = Dictionary(uniqueKeysWithValues: pageNodes.map { ($0.id, $0) })
                let accent = UIColor.systemBlue

                accent.withAlphaComponent(0.75).setStroke()
                for conn in pageConnectors {
                    guard let a = nodesByID[conn.fromNodeID], let b = nodesByID[conn.toNodeID] else { continue }
                    let p1 = mapPoint(CGPoint(x: a.x, y: a.y))
                    let p2 = mapPoint(CGPoint(x: b.x, y: b.y))
                    let sketch = LeafspanSketchGeometry.connectorStroke(from: p1, to: p2, style: conn.style, seed: conn.id, roughness: 0.65)
                    let path = UIBezierPath()
                    if let first = sketch.points.first {
                        path.move(to: first.cgPoint)
                        for pt in sketch.points.dropFirst() { path.addLine(to: pt.cgPoint) }
                    }
                    path.lineWidth = 1.4
                    if conn.style == .dashed {
                        let pattern: [CGFloat] = [4, 3]
                        path.setLineDash(pattern, count: 2, phase: 0)
                    }
                    path.stroke()
                }

                let paragraph = NSMutableParagraphStyle()
                paragraph.alignment = .center
                paragraph.lineBreakMode = .byTruncatingTail

                for node in pageNodes {
                    let center = mapPoint(CGPoint(x: node.x, y: node.y))
                    let w = max(24, CGFloat(node.width) * scale)
                    let h = max(14, CGFloat(node.height) * scale)
                    let rect = CGRect(x: center.x - w / 2, y: center.y - h / 2, width: w, height: h)
                    let customFill = uiColorFromHex(node.fillColorHex)
                    let customStroke = uiColorFromHex(node.strokeColorHex)
                    let path: UIBezierPath
                    switch node.shape {
                    case .rectangle:
                        path = UIBezierPath(roundedRect: rect, cornerRadius: max(3, 8 * scale))
                        (customFill ?? UIColor.secondarySystemBackground).setFill()
                    case .rounded:
                        path = UIBezierPath(roundedRect: rect, cornerRadius: rect.height / 2)
                        (customFill ?? accent.withAlphaComponent(0.14)).setFill()
                    case .diamond:
                        path = UIBezierPath()
                        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
                        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
                        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
                        path.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
                        path.close()
                        (customFill ?? UIColor.secondarySystemBackground).setFill()
                    case .ellipse:
                        path = UIBezierPath(ovalIn: rect)
                        (customFill ?? UIColor.secondarySystemBackground).setFill()
                    case .text:
                        path = UIBezierPath(roundedRect: rect, cornerRadius: 3)
                        (customFill?.withAlphaComponent(0.5) ?? UIColor.clear).setFill()
                    case .sticky:
                        path = UIBezierPath(roundedRect: rect, cornerRadius: max(4, 10 * scale))
                        (customFill ?? UIColor.systemYellow.withAlphaComponent(0.28)).setFill()
                    }
                    path.fill()
                    if node.shape != .text || customStroke != nil {
                        (customStroke ?? accent.withAlphaComponent(0.55)).setStroke()
                        for s in LeafspanSketchGeometry.shapeStrokes(for: node.shape, in: rect, seed: node.id, roughness: 0.65) {
                            guard let first = s.points.first else { continue }
                            let sp = UIBezierPath()
                            sp.move(to: first.cgPoint)
                            for pt in s.points.dropFirst() { sp.addLine(to: pt.cgPoint) }
                            if s.closed { sp.close() }
                            sp.lineWidth = 1.0
                            sp.lineCapStyle = .round
                            sp.stroke()
                        }
                    }

                    let fontSize = max(6.5, min(11, 13.5 * scale))
                    let attrs: [NSAttributedString.Key: Any] = [
                        .font: UIFont.systemFont(ofSize: fontSize, weight: .semibold),
                        .foregroundColor: customFill != nil ? UIColor(red: 0.14, green: 0.16, blue: 0.20, alpha: 1.0) : UIColor.label,
                        .paragraphStyle: paragraph,
                    ]
                    let textRect = rect.insetBy(dx: 3, dy: max(2, (rect.height - fontSize * 1.4) / 2))
                    (node.title as NSString).draw(with: textRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attrs, context: nil)
                }
            }
        }
    }

    private nonisolated static func readMarkdownExcerpt(url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return nil
        }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 768), !data.isEmpty else {
            return nil
        }
        let raw = IPadCoordinatedFileReader.decodeText(from: data)
        var lines: [String] = []
        var inFrontmatter = false
        for (idx, rawLine) in raw.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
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
                .replacingOccurrences(of: "__", with: "")
                .replacingOccurrences(of: "`", with: "")
            if !cleaned.isEmpty {
                lines.append(cleaned)
                if lines.count >= 5 { break }
            }
        }
        let result = lines.joined(separator: "\n")
        return result.isEmpty ? nil : result
    }
}
