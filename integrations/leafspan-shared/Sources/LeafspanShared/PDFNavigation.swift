import CoreGraphics
import Darwin
import Foundation

public struct LeafspanPDFSourceAnchor: Equatable, Sendable {
    public static let maxRects = 32
    public static let maxFragmentBytes = 4_096

    public let page: Int
    public let normalizedRects: [CGRect]
    public let fingerprint: String

    public static func == (lhs: LeafspanPDFSourceAnchor, rhs: LeafspanPDFSourceAnchor) -> Bool {
        guard lhs.page == rhs.page,
              lhs.fingerprint == rhs.fingerprint,
              lhs.normalizedRects.count == rhs.normalizedRects.count else {
            return false
        }
        return zip(lhs.normalizedRects, rhs.normalizedRects).allSatisfy { left, right in
            left.origin.x == right.origin.x
                && left.origin.y == right.origin.y
                && left.size.width == right.size.width
                && left.size.height == right.size.height
        }
    }

    public init?(page: Int, normalizedRects: [CGRect], fingerprint: String) {
        let cleanFingerprint = fingerprint.lowercased()
        guard page > 0,
              !normalizedRects.isEmpty,
              normalizedRects.count <= Self.maxRects,
              cleanFingerprint.count == 16,
              cleanFingerprint.allSatisfy({ $0.isHexDigit }) else {
            return nil
        }

        guard normalizedRects.allSatisfy({ rect in
            rect.origin.x.isFinite && rect.origin.y.isFinite
                && rect.size.width.isFinite && rect.size.height.isFinite
                && rect.size.width > 0 && rect.size.height > 0
                && rect.origin.x >= 0 && rect.origin.y >= 0
                && (rect.origin.x + rect.size.width).isFinite
                && (rect.origin.y + rect.size.height).isFinite
                && rect.origin.x + rect.size.width <= 1.000_01
                && rect.origin.y + rect.size.height <= 1.000_01
        }) else {
            return nil
        }

        self.page = page
        self.normalizedRects = normalizedRects
        self.fingerprint = cleanFingerprint
    }

    public static func fingerprint(for text: String) -> String? {
        let normalized = text
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
            .precomposedStringWithCanonicalMapping
        guard !normalized.isEmpty else { return nil }

        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in normalized.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return String(format: "%016llx", hash)
    }

    public func matches(text: String) -> Bool {
        Self.fingerprint(for: text) == fingerprint
    }

    public var fragment: String {
        let locale = Locale(identifier: "en_US_POSIX")
        let rects = normalizedRects.map { rect in
            String(
                format: "%.5f,%.5f,%.5f,%.5f",
                locale: locale,
                rect.minX, rect.minY, rect.width, rect.height
            )
        }.joined(separator: "~")
        return "page=\(page)&rects=\(rects)&fp=\(fingerprint)"
    }

    public func rects(in pageBounds: CGRect) -> [CGRect] {
        normalizedRects.map { rect in
            CGRect(
                x: pageBounds.minX + rect.minX * pageBounds.width,
                y: pageBounds.minY + rect.minY * pageBounds.height,
                width: rect.width * pageBounds.width,
                height: rect.height * pageBounds.height
            )
        }
    }

    public static func parse(fragment: String) -> LeafspanPDFSourceAnchor? {
        guard fragment.utf8.count <= maxFragmentBytes else { return nil }

        var page: Int?
        var rectString: String?
        var fingerprint: String?

        for part in fragment.split(separator: "&", omittingEmptySubsequences: false) {
            guard !part.isEmpty else { return nil }
            let pair = part.split(
                separator: "=",
                maxSplits: 1,
                omittingEmptySubsequences: false
            )
            guard pair.count == 2, !pair[0].isEmpty else { return nil }

            switch pair[0].lowercased() {
            case "page":
                guard page == nil, let value = Int(pair[1]), value > 0 else {
                    return nil
                }
                page = value
            case "rects":
                guard rectString == nil, !pair[1].isEmpty else { return nil }
                rectString = String(pair[1])
            case "fp":
                guard fingerprint == nil, !pair[1].isEmpty else { return nil }
                fingerprint = String(pair[1])
            default:
                continue
            }
        }

        guard let page, let rectString, let fingerprint else { return nil }
        let encodedRects = rectString.split(
            separator: "~",
            omittingEmptySubsequences: false
        )
        guard !encodedRects.isEmpty,
              encodedRects.count <= maxRects,
              encodedRects.allSatisfy({ !$0.isEmpty }) else {
            return nil
        }

        let rects = encodedRects.compactMap { encoded -> CGRect? in
            let values = encoded.split(
                separator: ",",
                omittingEmptySubsequences: false
            )
            guard values.count == 4,
                  let x = Double(values[0]),
                  let y = Double(values[1]),
                  let width = Double(values[2]),
                  let height = Double(values[3]),
                  x.isFinite, y.isFinite, width.isFinite, height.isFinite,
                  x >= 0, y >= 0, width > 0, height > 0,
                  x + width <= 1.000_01,
                  y + height <= 1.000_01 else {
                return nil
            }
            return CGRect(x: x, y: y, width: width, height: height)
        }
        guard rects.count == encodedRects.count else { return nil }
        return LeafspanPDFSourceAnchor(
            page: page,
            normalizedRects: rects,
            fingerprint: fingerprint
        )
    }
}

public struct LeafspanPDFNavigationTarget: Equatable, Sendable {
    public let page: Int
    public let anchor: LeafspanPDFSourceAnchor?

    public init?(page: Int, anchor: LeafspanPDFSourceAnchor? = nil) {
        guard page > 0, anchor == nil || anchor?.page == page else { return nil }
        self.page = page
        self.anchor = anchor
    }

    public init?(url: URL) {
        if let anchor = LeafspanPDFPageReference.anchor(from: url) {
            self.init(page: anchor.page, anchor: anchor)
        } else if let page = LeafspanPDFPageReference.page(from: url) {
            self.init(page: page)
        } else {
            return nil
        }
    }
}

public struct LeafspanMarkdownAnchorRequest: Equatable, Sendable {
    public let note: URL
    public let fragment: String
    public let sectionID: Int?
    public let sequence: UInt64

    public init(note: URL, fragment: String, sectionID: Int?, sequence: UInt64) {
        self.note = note
        self.fragment = fragment
        self.sectionID = sectionID
        self.sequence = sequence
    }
}

public enum LeafspanPDFPageReference {
    public static func page(from url: URL) -> Int? {
        guard let fragment = url.fragment else { return nil }
        var requestedPage: Int?
        for part in fragment.split(separator: "&") {
            let pair = part.split(
                separator: "=",
                maxSplits: 1,
                omittingEmptySubsequences: false
            )
            guard pair.count == 2, pair[0].lowercased() == "page" else {
                continue
            }
            guard requestedPage == nil,
                  let page = Int(pair[1]),
                  page > 0 else {
                return nil
            }
            requestedPage = page
        }
        return requestedPage
    }

    public static func anchor(from url: URL) -> LeafspanPDFSourceAnchor? {
        guard let fragment = url.fragment else { return nil }
        return LeafspanPDFSourceAnchor.parse(fragment: fragment)
    }

    public static func markdown(
        for url: URL,
        page: Int,
        root: URL,
        anchor: LeafspanPDFSourceAnchor? = nil
    ) -> String? {
        guard page > 0 else { return nil }
        let canonicalRoot = root.standardizedFileURL
            .resolvingSymlinksInPath()
            .standardizedFileURL
        let canonicalURL = url.standardizedFileURL
            .resolvingSymlinksInPath()
            .standardizedFileURL
        guard containsWithoutSymlink(
            canonicalURL,
            inCanonicalRootPath: canonicalRoot.path
        ) else {
            return nil
        }

        let rootPath = canonicalRoot.path
        let rootPrefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        let relative = String(canonicalURL.path.dropFirst(rootPrefix.count))
        guard let encoded = encodeMarkdownRelativePath(relative) else {
            return nil
        }

        let label = escapeMarkdownLinkLabel(canonicalURL.lastPathComponent)
        let fragment = anchor?.page == page
            ? anchor!.fragment
            : "page=\(page)"
        return "[\(label) · p. \(page)](/\(encoded)#\(fragment))"
    }

    public static func noteSnippet(
        for url: URL,
        page: Int,
        root: URL,
        commentary: String? = nil,
        selectedText: String? = nil,
        anchor: LeafspanPDFSourceAnchor? = nil
    ) -> String? {
        let trimmedSelection = selectedText?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let validAnchor: LeafspanPDFSourceAnchor?

        if let trimmedSelection, !trimmedSelection.isEmpty {
            if let anchor {
                guard anchor.page == page,
                      anchor.matches(text: trimmedSelection) else {
                    return nil
                }
                validAnchor = anchor
            } else {
                validAnchor = nil
            }
        } else {
            guard anchor == nil else { return nil }
            validAnchor = nil
        }

        guard let reference = markdown(
            for: url,
            page: page,
            root: root,
            anchor: validAnchor
        ) else {
            return nil
        }

        var sections: [String] = []
        if let commentary {
            let trimmed = commentary.trimmingCharacters(
                in: .whitespacesAndNewlines
            )
            if !trimmed.isEmpty {
                sections.append(trimmed)
            }
        }
        sections.append(reference)

        if validAnchor != nil,
           let trimmedSelection,
           !trimmedSelection.isEmpty {
            let quote = LeafspanPreviewCodeFence.splitLinesNormalized(trimmedSelection)
                .map { "> \(escapeInlineText($0))" }
                .joined(separator: "\n")
            sections.append(quote)
        }

        return sections.joined(separator: "\n\n")
    }

    fileprivate static func containsWithoutSymlink(
        _ candidate: URL,
        inCanonicalRootPath canonicalRoot: String
    ) -> Bool {
        let path = candidate.standardizedFileURL.path
        let prefix = canonicalRoot.hasSuffix("/")
            ? canonicalRoot
            : canonicalRoot + "/"
        guard path != canonicalRoot, path.hasPrefix(prefix) else { return false }
        let relativePath = path.dropFirst(prefix.count)
        guard !relativePath.isEmpty else { return false }

        var cursor = URL(
            fileURLWithPath: canonicalRoot,
            isDirectory: true
        )
        for part in relativePath.split(separator: "/") {
            cursor.appendPathComponent(String(part))
            var info = Darwin.stat()
            if Darwin.lstat(cursor.path, &info) == 0,
               (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFLNK) {
                return false
            }
        }
        return true
    }

    private static func escapeInlineText(_ text: String) -> String {
        let normalizedNewlines = text.replacingOccurrences(of: "\r\n", with: "\n")
        let flattened = normalizedNewlines.components(separatedBy: .newlines)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let entitySafe = flattened.replacingOccurrences(
            of: #"&(?=[A-Za-z#][A-Za-z0-9#xX]*;)"#,
            with: "&amp;",
            options: .regularExpression
        )
        let orderedDelimiterOffset: Int? = flattened.range(
            of: #"^\d{1,9}[.)](?=\s)"#,
            options: .regularExpression
        ).flatMap { match in
            let prefixLength = flattened.distance(from: flattened.startIndex, to: match.upperBound)
            return prefixLength > 0 ? prefixLength - 1 : nil
        }
        let markdownPunctuation: Set<Character> = [
            "\\", "`", "*", "_", "{", "}", "[", "]",
            "#", "+", "-", "!", "|", "~"
        ]
        var escaped = ""
        for (index, character) in entitySafe.enumerated() {
            switch character {
            case "<":
                escaped += "&lt;"
            case ">":
                escaped += "&gt;"
            default:
                let orderedListMarker = index == orderedDelimiterOffset
                if markdownPunctuation.contains(character) || orderedListMarker {
                    escaped.append("\\")
                }
                escaped.append(character)
            }
        }
        return escaped
    }

    static func encodeMarkdownRelativePath(_ relativePath: String) -> String? {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "#?()%")
        return relativePath.addingPercentEncoding(withAllowedCharacters: allowed)
    }

    static func escapeMarkdownLinkLabel(_ label: String) -> String {
        label
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: .newlines)
            .joined(separator: " ")
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "[", with: "&#91;")
            .replacingOccurrences(of: "]", with: "&#93;")
    }
}

/// Shared neutral helpers for PDF study linkage: region/diagram box excerpts
/// and task excerpts with clickable page backlinks (`#page=N`).
public enum LeafspanPDFStudyHelper {
    public static func formatRegionExcerptMarkdown(
        imageRelativePath: String,
        pdfURL: URL,
        page: Int,
        root: URL,
        asTask: Bool = false
    ) -> String? {
        guard let pageRef = LeafspanPDFPageReference.markdown(for: pdfURL, page: page, root: root) else {
            return nil
        }
        return formatRegionExcerptMarkdown(
            imageRelativePath: imageRelativePath,
            pageRef: pageRef,
            asTask: asTask
        )
    }

    private static func formatRegionExcerptMarkdown(
        imageRelativePath: String,
        pageRef: String,
        asTask: Bool
    ) -> String {
        let encodedImage = LeafspanPDFPageReference.encodeMarkdownRelativePath(imageRelativePath) ?? imageRelativePath
        if asTask {
            return "- [ ] \(pageRef)\n\n![excerpt](\(encodedImage))\n"
        }
        return "> \(pageRef)\n\n![excerpt](\(encodedImage))\n"
    }

    public static func formatTaskExcerptMarkdown(
        excerptText: String?,
        pdfURL: URL,
        page: Int,
        root: URL
    ) -> String? {
        guard let pageRef = LeafspanPDFPageReference.markdown(for: pdfURL, page: page, root: root) else {
            return nil
        }
        let trimmed = excerptText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            return "- [ ] \(pageRef)\n"
        }
        let quoted = LeafspanPreviewCodeFence.splitLinesNormalized(trimmed)
            .map { "> \($0)" }
            .joined(separator: "\n")
        return "- [ ] \(pageRef)\n\(quoted)\n"
    }

    public static func saveRegionExcerptPNG(
        _ pngData: Data,
        pdfURL: URL,
        page: Int,
        targetDirectory: URL,
        root: URL,
        asTask: Bool = false,
        now: Date = Date()
    ) throws -> String? {
        // Validate payload, PDF reference, and target directory before creating directories or writing files on disk.
        guard !pngData.isEmpty,
              let pageRef = LeafspanPDFPageReference.markdown(for: pdfURL, page: page, root: root) else {
            return nil
        }
        let canonicalRoot = root.standardizedFileURL
            .resolvingSymlinksInPath()
            .standardizedFileURL
        let canonicalTarget = targetDirectory.standardizedFileURL
            .resolvingSymlinksInPath()
            .standardizedFileURL
        guard canonicalTarget.path == canonicalRoot.path
            || LeafspanPDFPageReference.containsWithoutSymlink(canonicalTarget, inCanonicalRootPath: canonicalRoot.path) else {
            return nil
        }
        let assetsDir = canonicalTarget.appendingPathComponent("assets", isDirectory: true)
        var assetsStat = Darwin.stat()
        if Darwin.lstat(assetsDir.path, &assetsStat) == 0,
           (assetsStat.st_mode & mode_t(S_IFMT)) == mode_t(S_IFLNK) {
            return nil
        }
        try FileManager.default.createDirectory(at: assetsDir, withIntermediateDirectories: true)
        let allowedChars = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let rawStem = pdfURL.deletingPathExtension().lastPathComponent
        let safeStem = String(rawStem.unicodeScalars.map { allowedChars.contains($0) ? Character($0) : "-" })
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let stemPrefix = safeStem.isEmpty ? "pdf-excerpt" : safeStem
        let timestamp = max(0, Int(now.timeIntervalSince1970))
        let baseName = "\(stemPrefix)-p\(page)-\(timestamp)"
        var filename = "\(baseName).png"
        var fileURL = assetsDir.appendingPathComponent(filename)
        var suffix = 2
        while FileManager.default.fileExists(atPath: fileURL.path) {
            filename = "\(baseName)-\(suffix).png"
            fileURL = assetsDir.appendingPathComponent(filename)
            suffix += 1
        }
        try LeafspanCoordinatedFileIO.coordinatedWrite(pngData, to: fileURL)
        return formatRegionExcerptMarkdown(
            imageRelativePath: "assets/\(filename)",
            pageRef: pageRef,
            asTask: asTask
        )
    }

    public struct PDFReferenceLink: Equatable, Sendable {
        public let url: URL
        public let page: Int

        public init(url: URL, page: Int) {
            self.url = url
            self.page = page
        }
    }

    public static func extractFirstPDFReference(from text: String) -> PDFReferenceLink? {
        let pattern = #"\[[^\[\]]*\]\(([^)\s]+)\)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        let matches = regex.matches(in: text, range: nsRange)
        for match in matches {
            guard match.numberOfRanges > 1,
                  let targetRange = Range(match.range(at: 1), in: text) else { continue }
            let rawTarget = String(text[targetRange])
            guard let url = URL(string: rawTarget) else { continue }
            let isPDF = url.pathExtension.lowercased() == "pdf"
                || url.path.lowercased().hasSuffix(".pdf")
                || (url.query?.lowercased().contains(".pdf") == true)
            guard isPDF, let target = LeafspanPDFNavigationTarget(url: url), target.page > 0 else { continue }
            return PDFReferenceLink(url: url, page: target.page)
        }
        return nil
    }

    public static func truncatePreservingPDFLink(_ text: String, maxLength: Int = 240) -> String {
        guard text.count > maxLength else { return text }
        let pattern = #"\[[^\[\]]*\]\([^)\s]+#page=\d+[^)\s]*\)"#
        if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
            let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
            if let lastMatch = regex.matches(in: text, range: nsRange).last,
               let matchRange = Range(lastMatch.range, in: text) {
                let linkText = String(text[matchRange])
                if linkText.count < maxLength - 4 {
                    let prefixBudget = max(0, maxLength - linkText.count - 2)
                    let trimmedPrefix = String(text.prefix(prefixBudget))
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmedPrefix.isEmpty && !trimmedPrefix.contains(linkText) {
                        return "\(trimmedPrefix)…\n\(linkText)"
                    }
                }
            }
        }
        return String(text.prefix(maxLength))
    }
}



/// Formats dropped workspace files (`.leafnote`, `.md`, `.pdf`, images) into canonical
/// Markdown embeds (`![[...]]`) or links (`[[...]]` / `[Title](relative/path)`) without
/// leaking host-absolute paths outside the workspace root.
public enum LeafspanDropLinkFormatter {
    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "webp", "gif", "heic", "svg"]

    public static func formatDroppedFileLinks(
        _ urls: [URL],
        relativeTo currentNoteURL: URL?,
        workspaceRoot: URL?
    ) -> String? {
        guard let workspaceRoot else { return nil }
        let rootURL = workspaceRoot.standardizedFileURL.resolvingSymlinksInPath().standardizedFileURL
        let rootPrefix = rootURL.path.hasSuffix("/") ? rootURL.path : rootURL.path + "/"
        let resolvedCurrentNote = currentNoteURL?.standardizedFileURL.resolvingSymlinksInPath().standardizedFileURL
        let baseDir: URL
        if let resolvedCurrentNote, resolvedCurrentNote.path.hasPrefix(rootPrefix) {
            baseDir = resolvedCurrentNote.deletingLastPathComponent()
        } else {
            baseDir = rootURL
        }

        var lines: [String] = []
        for rawURL in urls where rawURL.isFileURL {
            let fileURL = rawURL.standardizedFileURL.resolvingSymlinksInPath().standardizedFileURL
            guard fileURL.path.hasPrefix(rootPrefix) else { continue }
            let workspaceRel = String(fileURL.path.dropFirst(rootPrefix.count))
            let ext = fileURL.pathExtension.lowercased()
            let stem = LeafspanPDFPageReference.escapeMarkdownLinkLabel(
                fileURL.deletingPathExtension().lastPathComponent
            )
            if ext == "leafnote" {
                lines.append("![[\(workspaceRel)]]")
            } else if ext == "md" || ext == "markdown" {
                let suffix = ".\(ext)"
                let targetNoExt = workspaceRel.lowercased().hasSuffix(suffix)
                    ? String(workspaceRel.dropLast(suffix.count))
                    : workspaceRel
                lines.append("[[\(targetNoExt)]]")
            } else if ext == "pdf" {
                let rel = relativePath(from: baseDir, to: fileURL) ?? workspaceRel
                let encoded = LeafspanPDFPageReference.encodeMarkdownRelativePath(rel) ?? rel
                lines.append("[\(stem)](\(encoded))")
            } else if imageExtensions.contains(ext) {
                let rel = relativePath(from: baseDir, to: fileURL) ?? workspaceRel
                let encoded = LeafspanPDFPageReference.encodeMarkdownRelativePath(rel) ?? rel
                lines.append("![\(stem)](\(encoded))")
            }
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    private static func relativePath(from baseDir: URL, to target: URL) -> String? {
        let baseParts = baseDir.standardizedFileURL.pathComponents
        let targetParts = target.standardizedFileURL.pathComponents
        var common = 0
        while common < min(baseParts.count, targetParts.count), baseParts[common] == targetParts[common] {
            common += 1
        }
        guard common > 0 else { return nil }
        let up = Array(repeating: "..", count: baseParts.count - common)
        let down = Array(targetParts[common...])
        return (up + down).joined(separator: "/")
    }
}

public enum LeafspanWikiLinkCodec {
    public static let scheme = "leafspan-wikilink"

    private static let targetPathAllowed: CharacterSet = {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "@():")
        return allowed
    }()

    private static let targetFragmentAllowed: CharacterSet = {
        var allowed = CharacterSet.urlFragmentAllowed
        allowed.remove(charactersIn: "()")
        return allowed
    }()

    /// Percent-encodes a WikiLink target (`Note`, `Folder/Note`, `Folder/Study Guide.pdf#page=5`)
    /// while preserving `/` path separators and a single `#fragment` delimiter.
    public static func encodeTarget(_ target: String) -> String? {
        let trimmed = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let hashIndex = trimmed.firstIndex(of: "#") {
            let base = String(trimmed[..<hashIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
            let fragment = String(trimmed[trimmed.index(after: hashIndex)...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !base.isEmpty,
                  let encodedBase = base.addingPercentEncoding(withAllowedCharacters: targetPathAllowed) else {
                return nil
            }
            guard !fragment.isEmpty else { return encodedBase }
            guard let encodedFragment = fragment.addingPercentEncoding(withAllowedCharacters: targetFragmentAllowed) else {
                return nil
            }
            return "\(encodedBase)#\(encodedFragment)"
        }
        return trimmed.addingPercentEncoding(withAllowedCharacters: targetPathAllowed)
    }

    public static func wikiLinkURL(for target: String) -> URL? {
        guard let encoded = encodeTarget(target) else { return nil }
        return URL(string: "\(scheme)://\(encoded)")
    }

    /// Extracts `(targetPath, fragment)` from a `leafspan-wikilink://` URL.
    public static func decodeTarget(from url: URL) -> (target: String, fragment: String?)? {
        guard url.scheme?.lowercased() == scheme,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }
        let authority = reconstructedAuthority(from: components)
        let pathPart = components.path
        let combined: String
        if !authority.isEmpty && !pathPart.isEmpty {
            combined = authority + pathPart
        } else {
            combined = !authority.isEmpty ? authority : pathPart
        }
        let trimSet = CharacterSet(charactersIn: "/").union(.whitespacesAndNewlines)
        let targetName = combined.trimmingCharacters(in: trimSet)
        guard !targetName.isEmpty else { return nil }
        let fragment = components.fragment?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedFragment = (fragment?.isEmpty == false) ? fragment : nil
        return (targetName, normalizedFragment)
    }

    private static func reconstructedAuthority(from components: URLComponents) -> String {
        var authority = ""
        if let user = components.user {
            authority += user
            if let password = components.password {
                authority += ":\(password)"
            }
            authority += "@"
        }
        if let host = components.host {
            authority += host
        }
        if let port = components.port {
            authority += ":\(port)"
        }
        return authority
    }

    /// Converts a `leafspan-wikilink://` URL into a relative URL (preserving `#fragment`)
    /// suitable for `openInternalLink(_:relativeTo:)`.
    public static func relativeURL(fromWikiLink url: URL) -> URL? {
        guard let decoded = decodeTarget(from: url) else { return nil }
        let fullTarget = decoded.fragment.map { "\(decoded.target)#\($0)" } ?? decoded.target
        guard let encoded = encodeTarget(fullTarget) else { return nil }
        return URL(string: encoded)
    }

    /// Parses a Markdown `[label](url)` destination while preserving `#fragment` on relative paths with spaces.
    public static func linkURL(for raw: String) -> URL? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("<"), trimmed.hasSuffix(">"), trimmed.count >= 2 {
            trimmed = String(trimmed.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !trimmed.isEmpty else { return nil }
        let hasSchemePrefix = trimmed.range(of: #"^[a-zA-Z][a-zA-Z0-9+.-]*:"#, options: .regularExpression) != nil
        if hasSchemePrefix, let direct = URL(string: trimmed) {
            return direct
        }
        if !hasSchemePrefix {
            let normalized = trimmed.removingPercentEncoding ?? trimmed
            if let encoded = encodeTarget(normalized), let url = URL(string: encoded) {
                return url
            }
        }
        if let hashIndex = trimmed.firstIndex(of: "#") {
            let base = String(trimmed[..<hashIndex])
            let fragment = String(trimmed[trimmed.index(after: hashIndex)...])
            if let encodedBase = base.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
               let encodedFrag = fragment.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed),
               let url = URL(string: encodedFrag.isEmpty ? encodedBase : "\(encodedBase)#\(encodedFrag)") {
                return url
            }
        }
        return trimmed.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed)
            .flatMap(URL.init(string:))
    }
}

/// Pure state resolution and toggle rules for PDF Dark Comfort mode.
public enum LeafspanPDFDarkComfortPolicy {
    public struct State: Equatable, Sendable {
        public var manualEnabled: Bool
        public var autoFollowsDarkAppearance: Bool
        public var isDarkAppearance: Bool
        public var sessionOverride: Bool?

        public init(
            manualEnabled: Bool,
            autoFollowsDarkAppearance: Bool,
            isDarkAppearance: Bool,
            sessionOverride: Bool? = nil
        ) {
            self.manualEnabled = manualEnabled
            self.autoFollowsDarkAppearance = autoFollowsDarkAppearance
            self.isDarkAppearance = isDarkAppearance
            self.sessionOverride = sessionOverride
        }

        public var isAutoDarkActive: Bool {
            autoFollowsDarkAppearance && isDarkAppearance
        }

        public var isEffectiveDarkComfort: Bool {
            if let sessionOverride {
                return sessionOverride
            }
            return manualEnabled || isAutoDarkActive
        }
    }

    /// Toggles effective PDF Dark Comfort in the active reader session.
    ///
    /// When Auto-Dark is actively forcing dark mode (`isAutoDarkActive == true`),
    /// toggling flips `sessionOverride` rather than mutating `manualEnabled` into a
    /// persistent no-op; otherwise it toggles `manualEnabled` and clears any override.
    public static func toggled(_ state: State) -> State {
        var next = state
        if state.isAutoDarkActive {
            next.sessionOverride = !state.isEffectiveDarkComfort
        } else {
            next.manualEnabled = !state.isEffectiveDarkComfort
            next.sessionOverride = nil
        }
        return next
    }
}

/// Shared link classification authority across macOS Read Preview, Live Editor, and iPadOS.
public enum LeafspanLinkKind: Equatable, Sendable {
    case externalWeb
    case sameDocumentAnchor
    case internalWorkspace

    public static func classify(urlString: String) -> LeafspanLinkKind {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("mailto:") {
            return .externalWeb
        }
        if trimmed.hasPrefix("#") {
            return .sameDocumentAnchor
        }
        return .internalWorkspace
    }

    public static func classify(url: URL?, rawString: String) -> LeafspanLinkKind {
        let lowerScheme = url?.scheme?.lowercased() ?? ""
        if lowerScheme == "http" || lowerScheme == "https" || lowerScheme == "mailto" {
            return .externalWeb
        }
        if rawString.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("#")
            || (lowerScheme.isEmpty && url?.path.isEmpty == true && url?.fragment != nil) {
            return .sameDocumentAnchor
        }
        return .internalWorkspace
    }
}

/// Percent-encodes spaces and non-ASCII characters inside Markdown inline link destinations
/// (`[label](destination)`) while skipping inline code spans and preserving existing `%XX` escapes,
/// so Foundation's `AttributedString(markdown:)` reliably preserves CJK `#anchors` and local paths
/// across both macOS and iPadOS.
public enum LeafspanMarkdownLinkNormalizer {
    public static func normalizeLinkDestinations(in markdown: String) -> String {
        guard markdown.contains("](") else { return markdown }
        var output = ""
        output.reserveCapacity(markdown.count + 16)
        var i = markdown.startIndex
        var inCodeSpan = false
        var codeTickCount = 0

        while i < markdown.endIndex {
            let ch = markdown[i]
            if ch == "`" {
                var runEnd = i
                var count = 0
                while runEnd < markdown.endIndex, markdown[runEnd] == "`" {
                    count += 1
                    runEnd = markdown.index(after: runEnd)
                }
                if !inCodeSpan {
                    inCodeSpan = true
                    codeTickCount = count
                } else if count == codeTickCount {
                    inCodeSpan = false
                    codeTickCount = 0
                }
                output.append(contentsOf: markdown[i..<runEnd])
                i = runEnd
                continue
            }

            if !inCodeSpan, ch == "]" {
                let next = markdown.index(after: i)
                if next < markdown.endIndex, markdown[next] == "(" {
                    output.append("](")
                    var cursor = markdown.index(after: next)
                    var depth = 1
                    let destStart = cursor
                    while cursor < markdown.endIndex, depth > 0 {
                        let c = markdown[cursor]
                        if c == "\\", markdown.index(after: cursor) < markdown.endIndex {
                            cursor = markdown.index(cursor, offsetBy: 2)
                            continue
                        }
                        if c == "(" {
                            depth += 1
                        } else if c == ")" {
                            depth -= 1
                            if depth == 0 { break }
                        }
                        cursor = markdown.index(after: cursor)
                    }
                    if depth == 0 {
                        let rawInside = String(markdown[destStart..<cursor])
                        output.append(encodeDestinationWithOptionalTitle(rawInside))
                        output.append(")")
                        i = markdown.index(after: cursor)
                        continue
                    }
                }
            }

            output.append(ch)
            i = markdown.index(after: i)
        }
        return output
    }

    private static func encodeDestinationWithOptionalTitle(_ rawInside: String) -> String {
        let trimmed = rawInside.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return rawInside }

        var destination = trimmed
        var titleSuffix = ""
        if let quoteRange = trimmed.range(of: #"(\s+["'][^"']*["'])$"#, options: .regularExpression) {
            destination = String(trimmed[..<quoteRange.lowerBound])
            titleSuffix = String(trimmed[quoteRange.lowerBound...])
        }

        let isAngleBracketed = destination.hasPrefix("<") && destination.hasSuffix(">") && destination.count >= 2
        let core = isAngleBracketed ? String(destination.dropFirst().dropLast()) : destination
        let encoded = encodeURLDestination(core)
        let wrapped = isAngleBracketed ? "<\(encoded)>" : encoded
        return wrapped + titleSuffix
    }

    private static func encodeURLDestination(_ raw: String) -> String {
        var result = ""
        result.reserveCapacity(raw.utf8.count + 8)
        let bytes = Array(raw.utf8)
        var idx = 0
        while idx < bytes.count {
            let b = bytes[idx]
            if b == 0x25, idx + 2 < bytes.count,
               isHexDigit(bytes[idx + 1]), isHexDigit(bytes[idx + 2]) {
                result.append("%")
                result.append(Character(UnicodeScalar(bytes[idx + 1])))
                result.append(Character(UnicodeScalar(bytes[idx + 2])))
                idx += 3
                continue
            }
            if isURLAllowedASCIIByte(b) {
                result.append(Character(UnicodeScalar(b)))
            } else {
                result.append(String(format: "%%%02X", b))
            }
            idx += 1
        }
        return result
    }

    private static func isHexDigit(_ byte: UInt8) -> Bool {
        (byte >= 0x30 && byte <= 0x39)
            || (byte >= 0x41 && byte <= 0x46)
            || (byte >= 0x61 && byte <= 0x66)
    }

    private static func isURLAllowedASCIIByte(_ byte: UInt8) -> Bool {
        if (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A) || (byte >= 0x30 && byte <= 0x39) {
            return true
        }
        switch byte {
        case 0x2D, 0x2E, 0x5F, 0x7E,
             0x3A, 0x2F, 0x3F, 0x23, 0x5B, 0x5D, 0x40,
             0x21, 0x24, 0x26, 0x27, 0x28, 0x29, 0x2A, 0x2B, 0x2C, 0x3B, 0x3D:
            return true
        default:
            return false
        }
    }
}
