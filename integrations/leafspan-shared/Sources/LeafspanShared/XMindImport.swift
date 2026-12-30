import Foundation

/// Safe, read-only XMind import into Leafspan's canonical Markdown outline.
///
/// The source archive is never modified or extracted to disk. Callers that
/// materialize embedded images (e.g. macOS ImageIO normalization) supply an
/// optional `resolveEmbeddedImage` hook; otherwise images stay textual references.
public enum LeafspanXMindImport {
    public enum Failure: LocalizedError, Sendable {
        case unsupported
        case malformed
        case missingEntry
        case tooLarge
        case tooDeep
        case failedToRead

        public var errorDescription: String? {
            localizedDescription(for: .resolve())
        }

        public func localizedDescription(for language: LeafspanStudyLanguage) -> String {
            switch self {
            case .unsupported:
                language.localized(
                    en: "This is not an XMind archive with a supported content.json or content.xml.",
                    zh: "这不是包含受支持 content.json 或 content.xml 的 XMind 压缩包。",
                    ja: "対応する content.json または content.xml を含む XMind アーカイブではありません。"
                )
            case .malformed:
                language.localized(
                    en: "This XMind document has no readable topic hierarchy.",
                    zh: "此 XMind 文档没有可读的主题层级。",
                    ja: "この XMind ドキュメントには読み取り可能なトピック階層がありません。"
                )
            case .missingEntry:
                language.localized(
                    en: "The requested entry is missing from this XMind archive.",
                    zh: "此 XMind 压缩包缺少所需条目。",
                    ja: "この XMind アーカイブに必要なエントリがありません。"
                )
            case .tooLarge:
                language.localized(
                    en: "The XMind archive or its topic data exceeds the safe import limit.",
                    zh: "此 XMind 压缩包或其主题数据超出安全导入上限。",
                    ja: "この XMind アーカイブまたはトピックデータが安全な読み込み上限を超えています。"
                )
            case .tooDeep:
                language.localized(
                    en: "This XMind map is nested too deeply (maximum 64 levels).",
                    zh: "此 XMind 导图层级过深（最多 64 层）。",
                    ja: "この XMind マップは階層が深すぎます（最大 64 階層）。"
                )
            case .failedToRead:
                language.localized(
                    en: "The XMind archive could not be read. Try exporting it as OPML from XMind.",
                    zh: "无法读取此 XMind 压缩包。请尝试从 XMind 导出为 OPML 后再导入。",
                    ja: "この XMind アーカイブを読み込めませんでした。XMind から OPML 形式で書き出して再度お試しください。"
                )
            }
        }
    }

    public typealias EmbeddedImageResolver = (_ source: String, _ archive: Data) throws -> String?

    private struct Topic {
        let title: String
        let noteParagraphs: [String]
        let imageMarkers: [String]
        let children: [Topic]
    }

    private struct JSONParseContext {
        let archive: Data
        let allowEmptyTopicTitle: Bool
        let resolveEmbeddedImage: EmbeddedImageResolver?
    }

    public static func markdown(from url: URL) throws -> String {
        try markdown(from: url, allowEmptyTopicTitle: false, resolveEmbeddedImage: nil)
    }

    public static func markdown(
        from url: URL,
        allowEmptyTopicTitle: Bool = false,
        resolveEmbeddedImage: EmbeddedImageResolver? = nil
    ) throws -> String {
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
              size <= 64 * 1_024 * 1_024 else {
            throw Failure.tooLarge
        }
        guard !LeafspanCloudFileInspector.isDataless(url),
              !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: url) else {
            throw Failure.failedToRead
        }
        let archive: Data
        do {
            archive = try LeafspanCoordinatedFileIO.coordinatedRead(from: url)
        } catch {
            throw Failure.failedToRead
        }
        guard archive.count <= 64 * 1_024 * 1_024 else {
            throw Failure.tooLarge
        }
        guard archive.count == size else {
            throw Failure.failedToRead
        }

        do {
            let json = try readEntry("content.json", from: archive)
            let context = JSONParseContext(
                archive: archive,
                allowEmptyTopicTitle: allowEmptyTopicTitle,
                resolveEmbeddedImage: resolveEmbeddedImage
            )
            let roots = try parseJSON(json, context: context)
            guard !roots.isEmpty else { throw Failure.malformed }
            return makeOutline(roots)
        } catch Failure.missingEntry {
            do {
                let xml = try readEntry("content.xml", from: archive)
                let roots = try LegacyParser(
                    archive: archive,
                    allowEmptyTopicTitle: allowEmptyTopicTitle,
                    resolveEmbeddedImage: resolveEmbeddedImage
                ).parse(xml)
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

    private static func parseJSON(
        _ data: Data,
        context: JSONParseContext
    ) throws -> [Topic] {
        guard let sheets = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw Failure.malformed
        }

        var count = 0
        return try sheets.map { sheet in
            try parseJSONSheet(sheet, nodeCount: &count, context: context)
        }
    }

    private static func oneLine(_ value: String) -> String {
        LeafspanMindMapImportSupport.flattenOneLine(value)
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
                .replacingOccurrences(of: "(", with: "%28")
                .replacingOccurrences(of: ")", with: "%29")
                .replacingOccurrences(of: "<", with: "%3C")
                .replacingOccurrences(of: ">", with: "%3E")
                .replacingOccurrences(of: "[", with: "%5B")
                .replacingOccurrences(of: "]", with: "%5D")
                .replacingOccurrences(of: "\\", with: "%5C")
            return "[Open link](\(target))"
        case "xmind":
            return escapeInlineText("XMind topic reference: \(url.fragment ?? value)")
        case "xap":
            return escapeInlineText("Attachment reference: \(value)")
        default:
            return escapeInlineText("Link reference: \(value)")
        }
    }

    private static func parseJSONSheet(
        _ sheet: [String: Any],
        nodeCount: inout Int,
        context: JSONParseContext
    ) throws -> Topic {
        guard let root = sheet["rootTopic"] as? [String: Any] else {
            throw Failure.malformed
        }

        var titles: [String: String] = [:]
        let parsed = try walkJSONTopic(
            root,
            depth: 0,
            nodeCount: &nodeCount,
            topicTitles: &titles,
            context: context
        )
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
            imageMarkers: parsed.imageMarkers,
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
        topicTitles: inout [String: String],
        context: JSONParseContext
    ) throws -> Topic {
        guard depth < 64 else { throw Failure.tooDeep }
        nodeCount += 1
        guard nodeCount <= 10_000,
              let rawTitle = object["title"] as? String else {
            throw Failure.malformed
        }

        let normalizedTitle = oneLine(rawTitle)
        guard context.allowEmptyTopicTitle || !normalizedTitle.isEmpty else {
            throw Failure.malformed
        }
        let title = context.allowEmptyTopicTitle ? rawTitle : normalizedTitle

        if let id = object["id"] as? String, !id.isEmpty {
            topicTitles[id] = normalizedTitle
        }

        let content = try extractJSONTopicContent(from: object, context: context)
        let children = try extractJSONTopicChildren(
            from: object,
            depth: depth,
            nodeCount: &nodeCount,
            topicTitles: &topicTitles,
            context: context
        )

        return .init(
            title: title,
            noteParagraphs: content.paragraphs,
            imageMarkers: content.imageMarkers,
            children: children
        )
    }

    private static func extractJSONTopicContent(
        from object: [String: Any],
        context: JSONParseContext
    ) throws -> (paragraphs: [String], imageMarkers: [String]) {
        var paragraphs: [String] = []
        var imageMarkers: [String] = []
        if let plain = ((object["notes"] as? [String: Any])?["plain"] as? [String: Any])?["content"] as? String {
            paragraphs.append(
                contentsOf: LeafspanMindMapImportSupport.splitLinesNormalized(plain).map(escapeInlineText)
            )
        }

        let labelsList: [String]
        if let labelsArray = object["labels"] as? [String] {
            labelsList = labelsArray.map(oneLine).filter { !$0.isEmpty }
        } else if let labelsString = object["labels"] as? String {
            let value = oneLine(labelsString)
            labelsList = value.isEmpty ? [] : [value]
        } else {
            labelsList = []
        }
        if !labelsList.isEmpty {
            paragraphs.append(escapeInlineText("Labels: \(labelsList.joined(separator: ", "))"))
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
            if let marker = try context.resolveEmbeddedImage?(source, context.archive) {
                imageMarkers.append(marker)
            } else {
                paragraphs.append(escapeInlineText("Image reference: \(oneLine(source))"))
            }
        }
        return (paragraphs, imageMarkers)
    }

    private static func extractJSONTopicChildren(
        from object: [String: Any],
        depth: Int,
        nodeCount: inout Int,
        topicTitles: inout [String: String],
        context: JSONParseContext
    ) throws -> [Topic] {
        let groups = object["children"] as? [String: Any] ?? [:]
        var children: [Topic] = []
        for kind in ["attached", "detached", "summary", "callout"] {
            for child in groups[kind] as? [[String: Any]] ?? [] {
                let parsed = try walkJSONTopic(
                    child,
                    depth: depth + 1,
                    nodeCount: &nodeCount,
                    topicTitles: &topicTitles,
                    context: context
                )
                switch kind {
                case "summary":
                    children.append(.init(
                        title: "[Summary] " + parsed.title,
                        noteParagraphs: parsed.noteParagraphs,
                        imageMarkers: parsed.imageMarkers,
                        children: parsed.children
                    ))
                case "callout":
                    children.append(.init(
                        title: "[Callout] " + parsed.title,
                        noteParagraphs: parsed.noteParagraphs,
                        imageMarkers: parsed.imageMarkers,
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

        func emitImages(_ markers: [String], indent: String) {
            for marker in markers {
                lines.append(indent + "![XMind image](" + marker + ")")
            }
        }

        func emit(_ topic: Topic, depth: Int) {
            let indent = String(repeating: "  ", count: depth)
            lines.append(indent + "- " + escapeInlineText(topic.title))
            emitNotes(topic.noteParagraphs, indent: indent + "  ")
            emitImages(topic.imageMarkers, indent: indent + "  ")
            for child in topic.children {
                emit(child, depth: depth + 1)
            }
        }

        if roots.count == 1 {
            lines.append("# " + escapeInlineText(roots[0].title))
            emitNotes(roots[0].noteParagraphs, indent: "")
            emitImages(roots[0].imageMarkers, indent: "")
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
        LeafspanMindMapImportSupport.escapeInlineText(text)
    }

    private final class LegacyParser: LeafspanSafeXMLDelegate {
        private final class MutableTopic {
            var title = ""
            var note = ""
            var labels: [String] = []
            var href: String?
            var imageReferences: [String] = []
            var imageMarkers: [String] = []
            var children: [MutableTopic] = []
        }

        private let archive: Data
        private let allowEmptyTopicTitle: Bool
        private let resolveEmbeddedImage: EmbeddedImageResolver?
        private var roots: [MutableTopic] = []
        private var stack: [MutableTopic] = []
        private var elementStack: [String] = []
        private var titleBuffer: String?
        private var noteBuffer: String?
        private var labelBuffer: String?
        private var count = 0
        private var failure: Failure?
        private var externalError: Error?

        init(
            archive: Data,
            allowEmptyTopicTitle: Bool,
            resolveEmbeddedImage: EmbeddedImageResolver?
        ) {
            self.archive = archive
            self.allowEmptyTopicTitle = allowEmptyTopicTitle
            self.resolveEmbeddedImage = resolveEmbeddedImage
        }

        func parse(_ data: Data) throws -> [Topic] {
            guard !LeafspanMindMapImportSupport.containsForbiddenXMLDeclaration(data) else {
                throw Failure.malformed
            }

            let parser = XMLParser(data: data)
            parser.delegate = self
            parser.shouldResolveExternalEntities = false
            let ok = parser.parse()
            if let externalError {
                throw externalError
            }
            guard ok, failure == nil else {
                throw failure ?? .malformed
            }

            func freeze(_ node: MutableTopic) -> Topic {
                var paragraphs = node.note.isEmpty
                    ? []
                    : LeafspanMindMapImportSupport.splitLinesNormalized(node.note).map(escapeInlineText)
                if !node.labels.isEmpty {
                    paragraphs.append(escapeInlineText("Labels: \(node.labels.joined(separator: ", "))"))
                }
                if let href = node.href {
                    paragraphs.append(hrefParagraph(href))
                }
                paragraphs.append(contentsOf: node.imageReferences.map(escapeInlineText))
                return .init(
                    title: node.title,
                    noteParagraphs: paragraphs,
                    imageMarkers: node.imageMarkers,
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
            let parentKey = elementStack.last
            let grandparentKey = elementStack.count >= 2 ? elementStack[elementStack.count - 2] : nil
            elementStack.append(key)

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
                if let rawHref = attributeDict["xlink:href"] ?? attributeDict["href"] {
                    let cleanedHref = LeafspanMindMapImportSupport.flattenOneLine(rawHref)
                    if !cleanedHref.isEmpty {
                        topic.href = cleanedHref
                    }
                }
                if let parent = stack.last {
                    parent.children.append(topic)
                } else {
                    roots.append(topic)
                }
                stack.append(topic)
            case "title":
                if !stack.isEmpty && parentKey == "topic" {
                    titleBuffer = ""
                }
            case "plain":
                if !stack.isEmpty && parentKey == "notes" && grandparentKey == "topic" {
                    noteBuffer = ""
                }
            case "label":
                if !stack.isEmpty && parentKey == "labels" && grandparentKey == "topic" {
                    labelBuffer = ""
                }
            case "img":
                guard let topic = stack.last,
                      !elementStack.contains("boundary"),
                      !elementStack.contains("extension") else {
                    return
                }
                let value = attributeDict["xhtml:src"]
                    ?? attributeDict["src"]
                    ?? attributeDict["xlink:href"]
                    ?? attributeDict["href"]
                guard let value,
                      !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return
                }
                do {
                    if let marker = try resolveEmbeddedImage?(value, archive) {
                        topic.imageMarkers.append(marker)
                    } else {
                        topic.imageReferences.append("Image reference: " + value)
                    }
                } catch {
                    externalError = error
                    parser.abortParsing()
                }
            default:
                break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if titleBuffer != nil { titleBuffer! += string }
            if noteBuffer != nil { noteBuffer! += string }
            if labelBuffer != nil { labelBuffer! += string }
        }

        func parser(
            _ parser: XMLParser,
            didEndElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?
        ) {
            let key = elementName.split(separator: ":").last.map(String.init) ?? elementName
            _ = elementStack.popLast()
            let parentKey = elementStack.last
            let grandparentKey = elementStack.count >= 2 ? elementStack[elementStack.count - 2] : nil

            if key == "title", parentKey == "topic", let titleBuffer, let topic = stack.last {
                topic.title = LeafspanMindMapImportSupport.flattenOneLine(titleBuffer)
                self.titleBuffer = nil
            } else if key == "plain", parentKey == "notes", grandparentKey == "topic",
                      let noteBuffer, let topic = stack.last {
                topic.note = noteBuffer
                self.noteBuffer = nil
            } else if key == "label", parentKey == "labels", grandparentKey == "topic",
                      let labelBuffer, let topic = stack.last {
                let cleaned = LeafspanMindMapImportSupport.flattenOneLine(labelBuffer)
                if !cleaned.isEmpty {
                    topic.labels.append(cleaned)
                }
                self.labelBuffer = nil
            } else if key == "topic", let topic = stack.popLast() {
                if !allowEmptyTopicTitle && topic.title.isEmpty {
                    failure = .malformed
                    parser.abortParsing()
                }
            }
        }

        override func rejectForbiddenXMLDeclaration(on parser: XMLParser) {
            failure = .malformed
            super.rejectForbiddenXMLDeclaration(on: parser)
        }
    }
}
