import Foundation

/// Safe, bounded OPML import into Leafspan's canonical Markdown mind-map source.
///
/// OPML remains an interchange format. Leafspan never mutates the source file;
/// callers explicitly persist the returned Markdown when they choose to import.
public enum LeafspanOPMLMindMapImport {
    public enum Failure: LocalizedError, Sendable {
        case empty
        case invalid
        case tooLarge
        case tooDeep

        public var errorDescription: String? {
            localizedDescription(for: .resolve())
        }

        public func localizedDescription(for language: LeafspanStudyLanguage) -> String {
            switch self {
            case .empty:
                language.localized(
                    en: "No outline nodes were found.",
                    zh: "未找到大纲节点。",
                    ja: "アウトラインノードが見つかりません。"
                )
            case .invalid:
                language.localized(
                    en: "This is not a valid OPML mind map.",
                    zh: "这不是有效的 OPML 思维导图。",
                    ja: "有効な OPML マインドマップではありません。"
                )
            case .tooLarge:
                language.localized(
                    en: "This OPML file is too large (maximum 5 MB).",
                    zh: "此 OPML 文件过大（最大 5 MB）。",
                    ja: "この OPML ファイルは大きすぎます（最大 5 MB）。"
                )
            case .tooDeep:
                language.localized(
                    en: "This mind map is nested too deeply (maximum 64 levels).",
                    zh: "此思维导图层级过深（最多 64 层）。",
                    ja: "このマインドマップは階層が深すぎます（最大 64 階層）。"
                )
            }
        }
    }

    public static func markdown(from url: URL) throws -> String {
        guard url.pathExtension.lowercased() == "opml" else {
            throw Failure.invalid
        }
        guard let values = try? url.resourceValues(
            forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        ),
        values.isRegularFile == true,
        values.isSymbolicLink != true else {
            throw Failure.invalid
        }
        guard let size = values.fileSize, size <= 5 * 1024 * 1024 else {
            throw Failure.tooLarge
        }
        guard !LeafspanCloudFileInspector.isDataless(url),
              !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: url) else {
            throw Failure.invalid
        }
        let data = try LeafspanCoordinatedFileIO.coordinatedRead(from: url)
        guard data.count <= 5 * 1024 * 1024 else {
            throw Failure.tooLarge
        }
        guard data.count == size else {
            throw Failure.invalid
        }
        return try markdown(from: data)
    }

    public static func markdown(from data: Data) throws -> String {
        guard data.count <= 5 * 1024 * 1024 else {
            throw Failure.tooLarge
        }

        // Reject DTD/entity declarations across UTF-8, UTF-16, and UTF-32 before XMLParser sees untrusted input.
        guard !LeafspanMindMapImportSupport.containsForbiddenXMLDeclaration(data) else {
            throw Failure.invalid
        }

        let collector = Collector()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = collector

        guard parser.parse(),
              collector.sawOPML,
              collector.sawBody,
              !collector.invalid else {
            throw collector.exceededDepth ? Failure.tooDeep : Failure.invalid
        }
        guard !collector.entries.isEmpty else {
            throw Failure.empty
        }

        let entries = collector.entries
        let rootCount = entries.filter { $0.depth == 0 }.count
        let prefix: String
        let indentAdjustment: Int

        if rootCount == 1 {
            prefix = "# \(LeafspanMindMapImportSupport.escapeInlineText(entries[0].text))"
            indentAdjustment = 1
        } else {
            prefix = "# Mind Map"
            indentAdjustment = 0
        }

        var lines = [prefix]
        for entry in entries.dropFirst(rootCount == 1 ? 1 : 0) {
            let depth = max(0, entry.depth - indentAdjustment)
            lines.append(
                String(repeating: "  ", count: depth)
                + "- "
                + LeafspanMindMapImportSupport.escapeInlineText(entry.text)
            )
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

internal enum LeafspanMindMapImportSupport {
    static func containsForbiddenXMLDeclaration(_ data: Data) -> Bool {
        if let utf8 = String(data: data, encoding: .utf8) {
            let upper = utf8.uppercased()
            if upper.contains("<!DOCTYPE") || upper.contains("<!ENTITY") {
                return true
            }
        }
        // Strip NUL bytes so UTF-16LE/BE and UTF-32 payloads (with or without BOM)
        // cannot hide <!DOCTYPE or <!ENTITY from a UTF-8 substring check.
        let nonZero = Data(data.filter { $0 != 0 })
        let asciiUpper = String(decoding: nonZero, as: UTF8.self).uppercased()
        return asciiUpper.contains("<!DOCTYPE") || asciiUpper.contains("<!ENTITY")
    }

    static func splitLinesNormalized(_ text: String) -> [String] {
        LeafspanPreviewCodeFence.splitLinesNormalized(text)
    }

    static func flattenOneLine(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: .newlines)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func escapeInlineText(_ text: String) -> String {
        let flattened = flattenOneLine(text)
        let entitySafe = flattened.replacingOccurrences(
            of: #"&(?=[A-Za-z#][A-Za-z0-9#xX]*;)"#,
            with: "&amp;",
            options: .regularExpression
        )
        let orderedDelimiterOffset = orderedListDelimiterOffset(in: flattened)
        let punctuation: Set<Character> = [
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
                if punctuation.contains(character) || index == orderedDelimiterOffset {
                    escaped.append("\\")
                }
                escaped.append(character)
            }
        }
        return escaped
    }

    private static func orderedListDelimiterOffset(in flattened: String) -> Int? {
        guard let match = flattened.range(
            of: #"^\d{1,9}[.)](?=\s)"#,
            options: .regularExpression
        ) else {
            return nil
        }
        let prefixLength = flattened.distance(from: flattened.startIndex, to: match.upperBound)
        return prefixLength > 0 ? prefixLength - 1 : nil
    }
}

internal class LeafspanSafeXMLDelegate: NSObject, XMLParserDelegate {
    func rejectForbiddenXMLDeclaration(on parser: XMLParser) {
        parser.abortParsing()
    }

    func parser(
        _ parser: XMLParser,
        foundNotationDeclarationWithName name: String,
        publicID: String?,
        systemID: String?
    ) {
        rejectForbiddenXMLDeclaration(on: parser)
    }

    func parser(
        _ parser: XMLParser,
        foundUnparsedEntityDeclarationWithName name: String,
        publicID: String?,
        systemID: String?,
        notationName: String?
    ) {
        rejectForbiddenXMLDeclaration(on: parser)
    }

    func parser(
        _ parser: XMLParser,
        foundAttributeDeclarationWithName attributeName: String,
        forElement elementName: String,
        type: String?,
        defaultValue: String?
    ) {
        rejectForbiddenXMLDeclaration(on: parser)
    }

    func parser(
        _ parser: XMLParser,
        foundElementDeclarationWithName elementName: String,
        model: String
    ) {
        rejectForbiddenXMLDeclaration(on: parser)
    }

    func parser(
        _ parser: XMLParser,
        foundInternalEntityDeclarationWithName name: String,
        value: String?
    ) {
        rejectForbiddenXMLDeclaration(on: parser)
    }

    func parser(
        _ parser: XMLParser,
        foundExternalEntityDeclarationWithName name: String,
        publicID: String?,
        systemID: String?
    ) {
        rejectForbiddenXMLDeclaration(on: parser)
    }

    func parser(
        _ parser: XMLParser,
        resolveExternalEntityName name: String,
        systemID: String?
    ) -> Data? {
        rejectForbiddenXMLDeclaration(on: parser)
        return nil
    }
}

private final class LeafspanOPMLOutlineCollector: LeafspanSafeXMLDelegate {
    struct Entry {
        let depth: Int
        let text: String
    }

    var entries: [Entry] = []
    var depth = 0
    var inBody = false
    var sawBody = false
    var sawOPML = false
    var invalid = false
    var exceededDepth = false

    override func rejectForbiddenXMLDeclaration(on parser: XMLParser) {
        invalid = true
        super.rejectForbiddenXMLDeclaration(on: parser)
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        switch elementName.lowercased() {
        case "opml":
            sawOPML = true
        case "body":
            inBody = true
            sawBody = true
        case "outline" where inBody:
            let text = LeafspanMindMapImportSupport.flattenOneLine(
                attributeDict["text"] ?? attributeDict["title"] ?? ""
            )

            if depth >= 64 {
                exceededDepth = true
                invalid = true
            } else if text.isEmpty || entries.count >= 10_000 {
                invalid = true
            } else {
                entries.append(.init(depth: depth, text: text))
            }
            depth += 1
        default:
            break
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        switch elementName.lowercased() {
        case "outline" where inBody:
            depth = max(0, depth - 1)
        case "body":
            inBody = false
        default:
            break
        }
    }
}

private typealias Collector = LeafspanOPMLOutlineCollector
