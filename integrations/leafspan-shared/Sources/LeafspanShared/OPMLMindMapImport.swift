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
            switch self {
            case .empty:
                "No outline nodes were found."
            case .invalid:
                "This is not a valid OPML mind map."
            case .tooLarge:
                "This OPML file is too large (maximum 5 MB)."
            case .tooDeep:
                "This mind map is nested too deeply (maximum 64 levels)."
            }
        }
    }

    public static func markdown(from data: Data) throws -> String {
        guard data.count <= 5 * 1024 * 1024 else {
            throw Failure.tooLarge
        }

        // Reject DTD/entity declarations before XMLParser sees untrusted input.
        let raw = String(decoding: data, as: UTF8.self).uppercased()
        guard !raw.contains("<!DOCTYPE"), !raw.contains("<!ENTITY") else {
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
            prefix = "# \(escapeInlineText(entries[0].text))"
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
                + escapeInlineText(entry.text)
            )
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func escapeInlineText(_ text: String) -> String {
        let flattened = text
            .components(separatedBy: .newlines)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let entitySafe = flattened.replacingOccurrences(
            of: #"&(?=[A-Za-z#][A-Za-z0-9#xX]*;)"#,
            with: "&amp;",
            options: .regularExpression
        )
        let startsOrderedList = flattened.range(
            of: #"^\d{1,9}[.)]\s"#,
            options: .regularExpression
        ) != nil
        let punctuation: Set<Character> = [
            "\\", "`", "*", "_", "{", "}", "[", "]",
            "#", "+", "-", "!", "|", "~"
        ]

        var escaped = ""
        for character in entitySafe {
            switch character {
            case "<":
                escaped += "&lt;"
            case ">":
                escaped += "&gt;"
            default:
                let orderedMarker = startsOrderedList
                    && (character == "." || character == ")")
                if punctuation.contains(character) || orderedMarker {
                    escaped.append("\\")
                }
                escaped.append(character)
            }
        }
        return escaped
    }
}

private final class LeafspanOPMLOutlineCollector: NSObject, XMLParserDelegate {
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
            let text = (attributeDict["text"] ?? attributeDict["title"] ?? "")
                .components(separatedBy: .newlines)
                .joined(separator: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)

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
