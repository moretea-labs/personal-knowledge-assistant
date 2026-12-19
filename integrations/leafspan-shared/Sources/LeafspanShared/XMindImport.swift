import Foundation

/// Safe, read-only XMind import into Leafspan's canonical Markdown outline.
///
/// The source archive is never modified or extracted to disk. Embedded images are
/// preserved as textual references for now; attachment materialization remains a
/// platform-level follow-up.
public enum LeafspanXMindImport {
    public enum Failure: LocalizedError, Sendable {
        case unsupported
        case malformed
        case missingEntry
        case tooLarge
        case tooDeep
        case failedToRead

        public var errorDescription: String? {
            switch self {
            case .unsupported:
                "This is not an XMind archive with a supported content.json or content.xml."
            case .malformed:
                "This XMind document has no readable topic hierarchy."
            case .missingEntry:
                "The requested entry is missing from this XMind archive."
            case .tooLarge:
                "The XMind archive or its topic data exceeds the safe import limit."
            case .tooDeep:
                "This XMind map is nested too deeply (maximum 64 levels)."
            case .failedToRead:
                "The XMind archive could not be read. Try exporting it as OPML from XMind."
            }
        }
    }

    private struct Topic {
        let title: String
        let noteParagraphs: [String]
        let children: [Topic]
    }

    public static func markdown(from url: URL) throws -> String {
        guard url.pathExtension.lowercased() == "xmind" else {
            throw Failure.unsupported
        }
        guard let values = try? url.resourceValues(
            forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        ),
        values.isRegularFile == true,
        values.isSymbolicLink != true else {
            throw Failure.malformed
        }
        guard let size = values.fileSize,
              size <= 64 * 1_024 * 1_024,
              let archive = try? Data(contentsOf: url, options: .mappedIfSafe),
              archive.count <= 64 * 1_024 * 1_024 else {
            throw Failure.tooLarge
        }

        do {
            let json = try readEntry("content.json", from: archive)
            let roots = try parseJSON(json)
            guard !roots.isEmpty else { throw Failure.malformed }
            return makeOutline(roots)
        } catch Failure.missingEntry {
            do {
                let xml = try readEntry("content.xml", from: archive)
                let roots = try LegacyParser().parse(xml)
                guard !roots.isEmpty else { throw Failure.malformed }
                return makeOutline(roots)
            } catch Failure.missingEntry {
                throw Failure.unsupported
            }
        }
    }

    private static func readEntry(_ name: String, from archive: Data) throws -> Data {
        do {
            return try LeafspanBoundedZipArchive.readEntry(name, from: archive)
        } catch LeafspanBoundedZipArchive.Failure.tooLarge {
            throw Failure.tooLarge
        } catch LeafspanBoundedZipArchive.Failure.notFound {
            throw Failure.missingEntry
        } catch LeafspanBoundedZipArchive.Failure.failedToRead {
            throw Failure.failedToRead
        } catch LeafspanBoundedZipArchive.Failure.unsupported {
            throw Failure.unsupported
        } catch {
            throw Failure.malformed
        }
    }

    private static func parseJSON(_ data: Data) throws -> [Topic] {
        guard let sheets = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw Failure.malformed
        }

        var count = 0
        return try sheets.map { sheet in
            try parseJSONSheet(sheet, nodeCount: &count)
        }
    }

    private static func oneLine(_ value: String) -> String {
        value
            .components(separatedBy: .newlines)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func hrefParagraph(_ href: String) -> String {
        let value = oneLine(href)
        guard let url = URL(string: value),
              let scheme = url.scheme?.lowercased() else {
            return escapeInlineText("Link reference: \(value)")
        }

        switch scheme {
        case "http", "https":
            let target = value
                .replacingOccurrences(of: " ", with: "%20")
                .replacingOccurrences(of: ")", with: "%29")
            return "[Open link](\(target))"
        case "xmind":
            return escapeInlineText("XMind topic reference: \(url.fragment ?? value)")
        case "xap":
            return escapeInlineText("Attachment reference: \(value)")
        default:
            return escapeInlineText("Link reference: \(value)")
        }
    }

    private static func parseJSONSheet(_ sheet: [String: Any], nodeCount: inout Int) throws -> Topic {
        guard let root = sheet["rootTopic"] as? [String: Any] else {
            throw Failure.malformed
        }

        var titles: [String: String] = [:]
        let parsed = try walkJSONTopic(root, depth: 0, nodeCount: &nodeCount, topicTitles: &titles)
        var paragraphs = parsed.noteParagraphs

        if let sheetTitle = sheet["title"] as? String {
            let value = oneLine(sheetTitle)
            if !value.isEmpty {
                paragraphs.insert(escapeInlineText("Sheet: \(value)"), at: 0)
            }
        }

        try appendJSONSheetRelationships(from: sheet, titles: titles, to: &paragraphs)

        return .init(
            title: parsed.title,
            noteParagraphs: paragraphs,
            children: parsed.children
        )
    }

    private static func appendJSONSheetRelationships(
        from sheet: [String: Any],
        titles: [String: String],
        to paragraphs: inout [String]
    ) throws {
        let relationships = sheet["relationships"] as? [[String: Any]] ?? []
        guard relationships.count <= 10_000 else { throw Failure.tooLarge }

        for relationship in relationships {
            guard let firstID = relationship["end1Id"] as? String,
                  let secondID = relationship["end2Id"] as? String else {
                continue
            }

            let first = titles[firstID] ?? firstID
            let second = titles[secondID] ?? secondID
            let title = (relationship["title"] as? String).map(oneLine) ?? ""
            let suffix = title.isEmpty ? "" : " — " + title
            paragraphs.append(
                escapeInlineText("Relationship: \(first) ↔ \(second)\(suffix)")
            )
        }
    }

    private static func walkJSONTopic(
        _ object: [String: Any],
        depth: Int,
        nodeCount: inout Int,
        topicTitles: inout [String: String]
    ) throws -> Topic {
        guard depth < 64 else { throw Failure.tooDeep }
        nodeCount += 1
        guard nodeCount <= 10_000,
              let rawTitle = object["title"] as? String else {
            throw Failure.malformed
        }

        let title = oneLine(rawTitle)
        guard !title.isEmpty else { throw Failure.malformed }

        if let id = object["id"] as? String, !id.isEmpty {
            topicTitles[id] = title
        }

        let paragraphs = extractJSONTopicParagraphs(from: object)
        let children = try extractJSONTopicChildren(
            from: object,
            depth: depth,
            nodeCount: &nodeCount,
            topicTitles: &topicTitles
        )

        return .init(
            title: title,
            noteParagraphs: paragraphs,
            children: children
        )
    }

    private static func extractJSONTopicParagraphs(from object: [String: Any]) -> [String] {
        var paragraphs: [String] = []
        if let plain = ((object["notes"] as? [String: Any])?["plain"] as? [String: Any])?["content"] as? String {
            paragraphs.append(contentsOf: plain.components(separatedBy: .newlines).map(escapeInlineText))
        }

        if let labels = object["labels"] as? String {
            let value = oneLine(labels)
            if !value.isEmpty {
                paragraphs.append(escapeInlineText("Labels: \(value)"))
            }
        }

        if let markers = object["markers"] as? [[String: Any]] {
            let ids = markers.compactMap { $0["markerId"] as? String }
                .map(oneLine)
                .filter { !$0.isEmpty }
            if !ids.isEmpty {
                paragraphs.append(escapeInlineText("Markers: \(ids.joined(separator: ", "))"))
            }
        }

        if let href = object["href"] as? String, !oneLine(href).isEmpty {
            paragraphs.append(hrefParagraph(href))
        }

        if let image = object["image"] as? [String: Any],
           let source = image["src"] as? String,
           !oneLine(source).isEmpty {
            paragraphs.append(escapeInlineText("Image reference: \(oneLine(source))"))
        }
        return paragraphs
    }

    private static func extractJSONTopicChildren(
        from object: [String: Any],
        depth: Int,
        nodeCount: inout Int,
        topicTitles: inout [String: String]
    ) throws -> [Topic] {
        let groups = object["children"] as? [String: Any] ?? [:]
        var children: [Topic] = []
        for kind in ["attached", "detached", "summary", "callout"] {
            for child in groups[kind] as? [[String: Any]] ?? [] {
                let parsed = try walkJSONTopic(child, depth: depth + 1, nodeCount: &nodeCount, topicTitles: &topicTitles)
                switch kind {
                case "summary":
                    children.append(.init(
                        title: "[Summary] " + parsed.title,
                        noteParagraphs: parsed.noteParagraphs,
                        children: parsed.children
                    ))
                case "callout":
                    children.append(.init(
                        title: "[Callout] " + parsed.title,
                        noteParagraphs: parsed.noteParagraphs,
                        children: parsed.children
                    ))
                default:
                    children.append(parsed)
                }
            }
        }
        return children
    }

    private static func makeOutline(_ roots: [Topic]) -> String {
        var lines: [String] = []

        func emitNotes(_ paragraphs: [String], indent: String) {
            for paragraph in paragraphs {
                lines.append(indent + (paragraph.isEmpty ? ">" : "> " + paragraph))
            }
        }

        func emit(_ topic: Topic, depth: Int) {
            let indent = String(repeating: "  ", count: depth)
            lines.append(indent + "- " + escapeInlineText(topic.title))
            emitNotes(topic.noteParagraphs, indent: indent + "  ")
            for child in topic.children {
                emit(child, depth: depth + 1)
            }
        }

        if roots.count == 1 {
            lines.append("# " + escapeInlineText(roots[0].title))
            emitNotes(roots[0].noteParagraphs, indent: "")
            for child in roots[0].children {
                emit(child, depth: 0)
            }
        } else {
            lines.append("# Mind Maps")
            for root in roots {
                emit(root, depth: 0)
            }
        }

        return lines.joined(separator: "\n") + "\n"
    }

    private static func escapeInlineText(_ text: String) -> String {
        let flattened = text
            .components(separatedBy: .newlines)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let safe = flattened.replacingOccurrences(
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
        for character in safe {
            switch character {
            case "<":
                escaped += "&lt;"
            case ">":
                escaped += "&gt;"
            default:
                let ordered = startsOrderedList && (character == "." || character == ")")
                if punctuation.contains(character) || ordered {
                    escaped.append("\\")
                }
                escaped.append(character)
            }
        }
        return escaped
    }

    private final class LegacyParser: NSObject, XMLParserDelegate {
        private final class MutableTopic {
            var title = ""
            var note = ""
            var imageReferences: [String] = []
            var children: [MutableTopic] = []
        }

        private var roots: [MutableTopic] = []
        private var stack: [MutableTopic] = []
        private var titleBuffer: String?
        private var noteBuffer: String?
        private var count = 0
        private var failure: Failure?

        func parse(_ data: Data) throws -> [Topic] {
            let upper = String(decoding: data, as: UTF8.self).uppercased()
            guard !upper.contains("<!DOCTYPE"), !upper.contains("<!ENTITY") else {
                throw Failure.malformed
            }

            let parser = XMLParser(data: data)
            parser.delegate = self
            parser.shouldResolveExternalEntities = false
            guard parser.parse(), failure == nil else {
                throw failure ?? .malformed
            }

            func freeze(_ node: MutableTopic) -> Topic {
                var paragraphs = node.note.isEmpty
                    ? []
                    : node.note.components(separatedBy: .newlines).map(escapeInlineText)
                paragraphs.append(contentsOf: node.imageReferences.map(escapeInlineText))
                return .init(
                    title: node.title,
                    noteParagraphs: paragraphs,
                    children: node.children.map(freeze)
                )
            }

            return roots.map(freeze)
        }

        func parser(
            _ parser: XMLParser,
            didStartElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?,
            attributes attributeDict: [String: String] = [:]
        ) {
            let key = elementName.split(separator: ":").last.map(String.init) ?? elementName
            switch key {
            case "topic":
                guard stack.count < 64 else {
                    failure = .tooDeep
                    parser.abortParsing()
                    return
                }
                count += 1
                guard count <= 10_000 else {
                    failure = .tooLarge
                    parser.abortParsing()
                    return
                }
                let topic = MutableTopic()
                if let parent = stack.last {
                    parent.children.append(topic)
                } else {
                    roots.append(topic)
                }
                stack.append(topic)
            case "title":
                if !stack.isEmpty { titleBuffer = "" }
            case "plain":
                if !stack.isEmpty { noteBuffer = "" }
            case "img":
                guard let topic = stack.last else { return }
                let value = attributeDict["xhtml:src"]
                    ?? attributeDict["src"]
                    ?? attributeDict["xlink:href"]
                    ?? attributeDict["href"]
                if let value,
                   !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    topic.imageReferences.append("Image reference: " + value)
                }
            default:
                break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if titleBuffer != nil { titleBuffer! += string }
            if noteBuffer != nil { noteBuffer! += string }
        }

        func parser(
            _ parser: XMLParser,
            didEndElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?
        ) {
            let key = elementName.split(separator: ":").last.map(String.init) ?? elementName
            if key == "title", let titleBuffer, let topic = stack.last {
                topic.title = titleBuffer
                    .components(separatedBy: .newlines)
                    .joined(separator: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                self.titleBuffer = nil
            } else if key == "plain", let noteBuffer, let topic = stack.last {
                topic.note = noteBuffer
                self.noteBuffer = nil
            } else if key == "topic", !stack.isEmpty {
                stack.removeLast()
            }
        }
    }
}
