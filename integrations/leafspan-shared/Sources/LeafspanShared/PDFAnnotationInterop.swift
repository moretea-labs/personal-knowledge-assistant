import CoreGraphics
import Foundation
import PDFKit
#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

/// Canonical cross-platform PDF highlight palette shared between macOS and iPadOS.
public enum LeafspanPDFHighlightColor: String, CaseIterable, Codable, Sendable, Equatable {
    case yellow
    case green
    case blue
    case pink

    public var rgba: (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat) {
        switch self {
        case .yellow: return (0.99, 0.86, 0.32, 0.34)
        case .green:  return (0.36, 0.80, 0.50, 0.30)
        case .blue:   return (0.34, 0.66, 0.96, 0.28)
        case .pink:   return (0.95, 0.48, 0.64, 0.30)
        }
    }

    #if canImport(AppKit)
    public var platformColor: NSColor {
        let c = rgba
        return NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: c.a)
    }

    public static func nearest(to color: NSColor?) -> LeafspanPDFHighlightColor {
        guard let srgb = color?.usingColorSpace(.sRGB) else { return .yellow }
        return nearest(r: srgb.redComponent, g: srgb.greenComponent, b: srgb.blueComponent)
    }
    #elseif canImport(UIKit)
    public var platformColor: UIColor {
        let c = rgba
        return UIColor(red: c.r, green: c.g, blue: c.b, alpha: c.a)
    }

    public static func nearest(to color: UIColor?) -> LeafspanPDFHighlightColor {
        guard let color else { return .yellow }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard color.getRed(&r, green: &g, blue: &b, alpha: &a) else { return .yellow }
        return nearest(r: r, g: g, b: b)
    }
    #endif

    public static func nearest(r: CGFloat, g: CGFloat, b: CGFloat) -> LeafspanPDFHighlightColor {
        guard r.isFinite, g.isFinite, b.isFinite else { return .yellow }
        var best: LeafspanPDFHighlightColor = .yellow
        var bestDist = CGFloat.greatestFiniteMagnitude
        for candidate in Self.allCases {
            let c = candidate.rgba
            let dr = r - c.r
            let dg = g - c.g
            let db = b - c.b
            let dist = dr * dr + dg * dg + db * db
            if dist < bestDist {
                bestDist = dist
                best = candidate
            }
        }
        return best
    }
}

public enum LeafspanPDFMarkupKind: String, Codable, Sendable, Equatable {
    case highlight
    case underline
    case strikeOut
    case note

    public var pdfSubtype: PDFAnnotationSubtype {
        switch self {
        case .highlight: return .highlight
        case .underline: return .underline
        case .strikeOut: return .strikeOut
        case .note:      return .text
        }
    }

    public init?(pdfTypeName: String?) {
        switch pdfTypeName {
        case "Highlight": self = .highlight
        case "Underline": self = .underline
        case "StrikeOut": self = .strikeOut
        case "Text":      self = .note
        default:          return nil
        }
    }
}

/// Wire-compatible representation of a Leafspan PDF study annotation stored in
/// `<workspace>/.leafspan/pdf-annotations.json` or extracted from embedded PDFKit annotations.
public struct LeafspanPDFStudyRecord: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let pdfKey: String
    public let page: Int
    public let quote: String
    public var note: String
    public var color: LeafspanPDFHighlightColor
    public let anchorFragment: String?
    public let createdAt: Date
    public var kind: LeafspanPDFMarkupKind?

    public var resolvedKind: LeafspanPDFMarkupKind {
        kind ?? .highlight
    }

    public var anchor: LeafspanPDFSourceAnchor? {
        guard let anchorFragment, !anchorFragment.isEmpty else { return nil }
        return LeafspanPDFSourceAnchor.parse(fragment: anchorFragment)
    }

    public init(
        id: UUID = UUID(),
        pdfKey: String,
        page: Int,
        quote: String,
        note: String = "",
        color: LeafspanPDFHighlightColor = .yellow,
        anchorFragment: String? = nil,
        createdAt: Date = Date(),
        kind: LeafspanPDFMarkupKind? = nil
    ) {
        self.id = id
        self.pdfKey = pdfKey
        self.page = max(1, page)
        self.quote = quote
        self.note = note
        self.color = color
        self.anchorFragment = anchorFragment
        self.createdAt = createdAt
        self.kind = kind
    }

    private enum CodingKeys: String, CodingKey {
        case id, pdfKey, page, quote, note, color, anchorFragment, createdAt, kind
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        self.pdfKey = try container.decode(String.self, forKey: .pdfKey)
        self.page = max(1, try container.decode(Int.self, forKey: .page))
        self.quote = try container.decode(String.self, forKey: .quote)
        self.note = try container.decode(String.self, forKey: .note)
        self.color = try container.decode(LeafspanPDFHighlightColor.self, forKey: .color)
        self.anchorFragment = try container.decodeIfPresent(String.self, forKey: .anchorFragment)
        self.createdAt = try container.decode(Date.self, forKey: .createdAt)
        self.kind = try container.decodeIfPresent(LeafspanPDFMarkupKind.self, forKey: .kind)
    }
}

/// Cross-platform bridge between macOS sidecar annotations (`.leafspan/pdf-annotations.json`)
/// and native embedded PDFKit annotations (used by iPadOS, Preview, and external PDF readers).
public enum LeafspanPDFAnnotationInterop {
    public static let sidecarOverlayPrefix = "leafspan-highlight:"
    public static let citedRegionPrefix = "leafspan-cited:"
    public static let bridgedSidecarPrefix = "leafspan-sidecar:"

    private struct SidecarEnvelope: Codable {
        let version: Int
        let annotations: [String: [LeafspanPDFStudyRecord]]
    }

    public static func sidecarURL(for workspaceRoot: URL) -> URL {
        workspaceRoot.standardizedFileURL
            .appendingPathComponent(".leafspan", isDirectory: true)
            .appendingPathComponent("pdf-annotations.json", isDirectory: false)
    }

    public static func pdfKey(for pdfURL: URL, in workspaceRoot: URL?) -> String {
        let canonicalPDF = pdfURL.standardizedFileURL.resolvingSymlinksInPath()
        if let workspaceRoot {
            let canonicalRoot = workspaceRoot.standardizedFileURL.resolvingSymlinksInPath()
            if canonicalPDF.path.hasPrefix(canonicalRoot.path + "/") {
                return String(canonicalPDF.path.dropFirst(canonicalRoot.path.count + 1))
            }
        }
        return canonicalPDF.path
    }

    /// Reads macOS sidecar annotations for a specific PDF inside a workspace.
    public static func loadSidecarRecords(
        for pdfURL: URL,
        in workspaceRoot: URL?
    ) -> [LeafspanPDFStudyRecord] {
        guard let workspaceRoot else { return [] }
        let fileURL = sidecarURL(for: workspaceRoot)
        guard case .success(let validatedURL) = LeafspanPathSecurity.validateContainedURL(
            fileURL,
            in: workspaceRoot,
            allowSymlinks: false
        ) else {
            return []
        }
        let existsOnDisk = FileManager.default.fileExists(atPath: validatedURL.path)
            || LeafspanCloudFileInspector.isDataless(validatedURL)
        guard existsOnDisk,
              let data = try? LeafspanCoordinatedFileIO.coordinatedRead(from: validatedURL),
              case .success(let decoded) = LeafspanTextEncodingPolicy.decode(data),
              let utf8Data = decoded.textNormalizedLF.data(using: .utf8),
              let envelope = try? JSONDecoder().decode(SidecarEnvelope.self, from: utf8Data) else {
            return []
        }
        let key = pdfKey(for: pdfURL, in: workspaceRoot)
        if let direct = envelope.annotations[key] {
            return direct
        }
        guard !key.hasPrefix("/") else { return [] }
        return resolveFallbackSidecarRecords(
            for: pdfURL,
            in: workspaceRoot,
            annotations: envelope.annotations
        )
    }

    private static func resolveFallbackSidecarRecords(
        for pdfURL: URL,
        in workspaceRoot: URL,
        annotations: [String: [LeafspanPDFStudyRecord]]
    ) -> [LeafspanPDFStudyRecord] {
        let fallbackName = pdfURL.lastPathComponent
        guard !fallbackName.isEmpty,
              fallbackName != ".",
              fallbackName != ".." else {
            return []
        }
        let matches = annotations.filter {
            $0.key == fallbackName || $0.key.hasSuffix("/" + fallbackName)
        }
        guard matches.count == 1, let matched = matches.first else {
            return []
        }
        // Only migrate a unique relative key (including legacy flat basenames) when the
        // original path is safely inside the workspace and no longer exists on disk,
        // preventing cross-folder leakage from existing, evicted, or symlinked PDFs.
        guard !matched.key.hasPrefix("/") else { return [] }
        let canonicalRoot = workspaceRoot.standardizedFileURL.resolvingSymlinksInPath()
        let previousURL = canonicalRoot.appendingPathComponent(matched.key)
        guard case .success(let validatedPreviousURL) = LeafspanPathSecurity.validateContainedURL(
            previousURL,
            in: canonicalRoot,
            allowSymlinks: false
        ) else {
            return []
        }
        let placeholderURL = LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: validatedPreviousURL)
        guard !FileManager.default.fileExists(atPath: validatedPreviousURL.path),
              !LeafspanCloudFileInspector.isDataless(validatedPreviousURL),
              !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: validatedPreviousURL),
              !LeafspanPathSecurity.isSymbolicLink(at: validatedPreviousURL),
              !LeafspanPathSecurity.isSymbolicLink(at: placeholderURL) else {
            return []
        }
        return matched.value
    }

    /// Bridges macOS sidecar annotations onto an in-memory `PDFDocument` (used by iPadOS on load)
    /// without duplicating annotations that already exist natively in the PDF.
    /// Returns the number of newly added PDFKit annotation objects.
    @discardableResult
    public static func applySidecarRecords(
        _ records: [LeafspanPDFStudyRecord],
        to document: PDFDocument
    ) -> Int {
        guard !records.isEmpty else { return 0 }
        var addedCount = 0

        for record in records {
            guard record.page >= 1, record.page <= document.pageCount,
                  let page = document.page(at: record.page - 1) else { continue }

            let tag = "\(bridgedSidecarPrefix)\(record.id.uuidString)"
            if page.annotations.contains(where: { $0.userName == tag }) {
                continue
            }

            let pageBounds = page.bounds(for: .cropBox)
            let rects: [CGRect]
            if let anchor = record.anchor {
                rects = anchor.rects(in: pageBounds)
            } else {
                continue
            }
            guard !rects.isEmpty else { continue }

            // Avoid duplicating an identical native embedded annotation of the same markup kind on the same page/bounds
            let targetKind = record.resolvedKind
            let alreadyPresent = rects.allSatisfy { rect in
                page.annotations.contains { existing in
                    guard LeafspanPDFMarkupKind(pdfTypeName: existing.type) == targetKind else {
                        return false
                    }
                    if let userName = existing.userName,
                       userName.hasPrefix(citedRegionPrefix) || userName.hasPrefix(sidecarOverlayPrefix) {
                        return false
                    }
                    guard rect.width.isFinite, rect.height.isFinite,
                          existing.bounds.width.isFinite, existing.bounds.height.isFinite else {
                        return false
                    }
                    let intersection = existing.bounds.intersection(rect)
                    guard !intersection.isNull, !intersection.isEmpty,
                          intersection.width.isFinite, intersection.height.isFinite else {
                        return false
                    }
                    let rectArea = max(1, rect.width * rect.height)
                    let existingArea = max(1, existing.bounds.width * existing.bounds.height)
                    return (intersection.width * intersection.height) / max(rectArea, existingArea) >= 0.65
                }
            }
            if alreadyPresent {
                continue
            }

            let subtype = record.resolvedKind.pdfSubtype
            let color = record.color.platformColor
            for (idx, rect) in rects.enumerated() {
                let ann = PDFAnnotation(bounds: rect, forType: subtype, withProperties: nil)
                ann.color = color
                ann.userName = tag
                if idx == 0, !record.note.isEmpty {
                    ann.contents = record.note
                }
                page.addAnnotation(ann)
                addedCount += 1
            }
        }
        return addedCount
    }

    /// Extracts native embedded PDFKit annotations (created on iPadOS, Preview, etc.) from a
    /// `PDFDocument`, skipping transient macOS overlay annotations (`leafspan-highlight:*`,
    /// `leafspan-cited:*`) and deduplicating against existing sidecar records.
    public static func extractEmbeddedRecords(
        from document: PDFDocument,
        pdfKey: String,
        excluding existingSidecar: [LeafspanPDFStudyRecord] = []
    ) -> [LeafspanPDFStudyRecord] {
        guard !document.isLocked else { return [] }
        let existingIDs = Set(existingSidecar.map(\.id))
        let existingFingerprints: Set<String> = Set(existingSidecar.compactMap { record in
            if let fp = record.anchor?.fingerprint {
                return "\(record.page):\(fp)"
            }
            if let fp = LeafspanPDFSourceAnchor.fingerprint(for: record.quote) {
                return "\(record.page):\(fp)"
            }
            return nil
        })

        var results: [LeafspanPDFStudyRecord] = []

        for pageIdx in 0..<document.pageCount {
            guard let page = document.page(at: pageIdx) else { continue }
            let pageNumber = pageIdx + 1
            let pageBounds = page.bounds(for: .cropBox)
            guard pageBounds.width > 0, pageBounds.height > 0 else { continue }

            // Group bridged sidecar annotations by UUID if present, otherwise emit per embedded annotation
            var groupedBySidecarID: [UUID: [PDFAnnotation]] = [:]
            var standalone: [PDFAnnotation] = []

            for ann in page.annotations {
                guard LeafspanPDFMarkupKind(pdfTypeName: ann.type) != nil else { continue }
                if let userName = ann.userName {
                    if userName.hasPrefix(sidecarOverlayPrefix) || userName.hasPrefix(citedRegionPrefix) {
                        continue
                    }
                    if userName.hasPrefix(bridgedSidecarPrefix) {
                        let rawUUID = String(userName.dropFirst(bridgedSidecarPrefix.count))
                        if let uuid = UUID(uuidString: rawUUID) {
                            if existingIDs.contains(uuid) { continue }
                            groupedBySidecarID[uuid, default: []].append(ann)
                            continue
                        }
                    }
                }
                standalone.append(ann)
            }

            // Emit grouped bridged items (if sidecar was lost but PDF preserved them)
            for (uuid, anns) in groupedBySidecarID {
                guard let first = anns.first,
                      let kind = LeafspanPDFMarkupKind(pdfTypeName: first.type) else { continue }
                let record = buildRecord(
                    id: uuid,
                    annotations: anns,
                    kind: kind,
                    page: page,
                    pageNumber: pageNumber,
                    pageBounds: pageBounds,
                    pdfKey: pdfKey
                )
                if let record, !isDuplicate(record, existingFingerprints: existingFingerprints) {
                    results.append(record)
                }
            }

            // Emit native embedded annotations
            for ann in standalone {
                guard let kind = LeafspanPDFMarkupKind(pdfTypeName: ann.type) else { continue }
                let deterministicID = deterministicUUID(
                    pdfKey: pdfKey,
                    page: pageNumber,
                    type: kind.rawValue,
                    bounds: ann.bounds
                )
                if existingIDs.contains(deterministicID) { continue }
                let record = buildRecord(
                    id: deterministicID,
                    annotations: [ann],
                    kind: kind,
                    page: page,
                    pageNumber: pageNumber,
                    pageBounds: pageBounds,
                    pdfKey: pdfKey
                )
                if let record, !isDuplicate(record, existingFingerprints: existingFingerprints) {
                    results.append(record)
                }
            }
        }

        return results
    }

    private static func isDuplicate(
        _ record: LeafspanPDFStudyRecord,
        existingFingerprints: Set<String>
    ) -> Bool {
        if let fp = record.anchor?.fingerprint, existingFingerprints.contains("\(record.page):\(fp)") {
            return true
        }
        if let fp = LeafspanPDFSourceAnchor.fingerprint(for: record.quote),
           existingFingerprints.contains("\(record.page):\(fp)") {
            return true
        }
        return false
    }

    private static func buildRecord(
        id: UUID,
        annotations: [PDFAnnotation],
        kind: LeafspanPDFMarkupKind,
        page: PDFPage,
        pageNumber: Int,
        pageBounds: CGRect,
        pdfKey: String
    ) -> LeafspanPDFStudyRecord? {
        guard let first = annotations.first else { return nil }
        let note = annotations.compactMap { $0.contents?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? ""

        let quote: String
        if kind == .note {
            quote = ""
        } else {
            let texts = annotations.compactMap { ann -> String? in
                let raw = page.selection(for: ann.bounds)?.string?.trimmingCharacters(in: .whitespacesAndNewlines)
                return (raw?.isEmpty == false) ? raw : nil
            }
            quote = texts.joined(separator: " ")
        }

        if quote.isEmpty && note.isEmpty {
            return nil
        }

        let normalizedRects: [CGRect] = annotations.compactMap { ann in
            guard pageBounds.minX.isFinite, pageBounds.minY.isFinite,
                  pageBounds.width.isFinite, pageBounds.height.isFinite,
                  ann.bounds.minX.isFinite, ann.bounds.minY.isFinite,
                  ann.bounds.width.isFinite, ann.bounds.height.isFinite else {
                return nil
            }
            let rect = ann.bounds.intersection(pageBounds)
            guard !rect.isNull, !rect.isEmpty,
                  rect.minX.isFinite, rect.minY.isFinite,
                  rect.width.isFinite, rect.height.isFinite,
                  rect.width > 0.5, rect.height > 0.5 else {
                return nil
            }
            let nx = max(0, min(1, (rect.minX - pageBounds.minX) / pageBounds.width))
            let ny = max(0, min(1, (rect.minY - pageBounds.minY) / pageBounds.height))
            let nw = max(0.0001, min(1 - nx, rect.width / pageBounds.width))
            let nh = max(0.0001, min(1 - ny, rect.height / pageBounds.height))
            return CGRect(x: nx, y: ny, width: nw, height: nh)
        }

        let fpSeed = !quote.isEmpty ? quote : (!note.isEmpty ? note : "page-\(pageNumber)-\(id.uuidString)")
        let anchor: LeafspanPDFSourceAnchor?
        if let fp = LeafspanPDFSourceAnchor.fingerprint(for: fpSeed), !normalizedRects.isEmpty {
            anchor = LeafspanPDFSourceAnchor(
                page: pageNumber,
                normalizedRects: Array(normalizedRects.prefix(LeafspanPDFSourceAnchor.maxRects)),
                fingerprint: fp
            )
        } else {
            anchor = nil
        }

        return LeafspanPDFStudyRecord(
            id: id,
            pdfKey: pdfKey,
            page: pageNumber,
            quote: quote,
            note: note,
            color: LeafspanPDFHighlightColor.nearest(to: first.color),
            anchorFragment: anchor?.fragment,
            createdAt: first.modificationDate ?? Date(timeIntervalSince1970: 0),
            kind: kind
        )
    }

    private static func deterministicUUID(
        pdfKey: String,
        page: Int,
        type: String,
        bounds: CGRect
    ) -> UUID {
        let seed = String(
            format: "%@|%d|%@|%.1f,%.1f,%.1f,%.1f",
            pdfKey,
            page,
            type,
            bounds.origin.x,
            bounds.origin.y,
            bounds.size.width,
            bounds.size.height
        )
        var h1: UInt64 = 14_695_981_039_346_656_037
        var h2: UInt64 = 10_995_116_282_110_000_003
        for byte in seed.utf8 {
            h1 ^= UInt64(byte)
            h1 &*= 1_099_511_628_211
            h2 &*= 1_099_511_628_211
            h2 ^= UInt64(byte)
        }
        var bytes = [UInt8](repeating: 0, count: 16)
        for i in 0..<8 {
            bytes[i] = UInt8((h1 >> (i * 8)) & 0xFF)
            bytes[8 + i] = UInt8((h2 >> (i * 8)) & 0xFF)
        }
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3],
            bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11],
            bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }
}
