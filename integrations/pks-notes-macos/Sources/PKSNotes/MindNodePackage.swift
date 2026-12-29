import Foundation
import LeafspanShared

/// Read-only importer for MindNode Classic binary-plist and Next Contents.data packages.
/// Classic schemas are version 7/9; Next's verified Metadata.json fileFormatVersion is 1.
/// Never write to the input package: Markdown remains Leafspan's only writer.
enum MindNodePackage {
    enum Failure: LocalizedError {
        case unsupported
        case malformed
        case tooLarge
        case tooDeep
        case notOutline
        case destinationExists
        case unsupportedAttachment

        var errorDescription: String? {
            localizedDescription(for: AppLanguage.current)
        }

        func localizedDescription(for language: AppLanguage) -> String {
            switch self {
            case .unsupported:
                return language.localized(
                    en: "Only verified MindNode Classic versions 7/9 and Next file format 1 are supported.",
                    zh: "仅支持已验证的 MindNode Classic 版本 7/9 与 Next 文件格式 1。",
                    ja: "検証済みの MindNode Classic バージョン 7/9 および Next ファイル形式 1 のみ対応しています。"
                )
            case .malformed:
                return language.localized(
                    en: "This is not a valid MindNode package with a readable node tree.",
                    zh: "这不是包含可读节点树的有效 MindNode 文档包。",
                    ja: "読み取り可能なノードツリーを持つ有効な MindNode パッケージではありません。"
                )
            case .tooLarge:
                return language.localized(
                    en: "The MindNode node data is too large (maximum 12 MB).",
                    zh: "MindNode 节点数据过大（最大 12 MB）。",
                    ja: "MindNode のノードデータが大きすぎます（最大 12 MB）。"
                )
            case .tooDeep:
                return language.localized(
                    en: "This MindNode outline is nested too deeply (maximum 64 levels).",
                    zh: "此 MindNode 大纲层级过深（最多 64 层）。",
                    ja: "この MindNode アウトラインは階層が深すぎます（最大 64 階層）。"
                )
            case .notOutline:
                return language.localized(
                    en: "Native MindNode export requires one root and only Markdown heading/list nodes. Use OPML to exchange a larger note.",
                    zh: "原生 MindNode 导出需要单个根节点且仅包含 Markdown 标题/列表节点。更大笔记请使用 OPML 交换。",
                    ja: "ネイティブ MindNode 書き出しにはルートが 1 つで Markdown の見出し/リストノードのみが必要です。大きなノートは OPML を使用してください。"
                )
            case .destinationExists:
                return language.localized(
                    en: "The destination already exists; choose a new filename to avoid overwriting existing mind maps.",
                    zh: "目标文件已存在；请更换文件名以免覆盖现有思维导图。",
                    ja: "保存先に同名のファイルがすでに存在します。上書きを防ぐため別のファイル名を指定してください。"
                )
            case .unsupportedAttachment:
                return language.localized(
                    en: "MindNode attachment is unavailable or unsupported. The import was not written.",
                    zh: "MindNode 附件不可用或不受支持，导入未写入。",
                    ja: "MindNode の添付ファイルは利用できないか非対応です。読み込みは書き込まれませんでした。"
                )
            }
        }
    }

    struct ImportedImage {
        let marker: String
        let stem: String
        let png: Data
    }

    struct ImportedPDF {
        let marker: String
        let stem: String
        let data: Data
    }

    struct ImportedDocument {
        let markdown: String
        let images: [ImportedImage]
        let pdfs: [ImportedPDF]
    }

    private struct ImportedTopic {
        let title: String
        let noteParagraphs: [String]
        let titleLinks: [(label: String, target: String)]
        let imageMarker: String?
        let taskMarker: String?
        let children: [ImportedTopic]
    }

    private struct ClassicImportState {
        let url: URL
        let archiveData: Data?
        let includeAttachments: Bool
        var images: [ImportedImage] = []
        var seen = 0
    }

    static func importOutline(from url: URL) throws -> String {
        try readDocument(from: url, includeAttachments: false).markdown
    }

    static func importDocument(from url: URL) throws -> ImportedDocument {
        try readDocument(from: url, includeAttachments: true)
    }

    private static func readDocument(from url: URL, includeAttachments: Bool) throws -> ImportedDocument {
        let location = try url.resourceValues(
            forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        )
        guard location.isSymbolicLink != true else { throw Failure.malformed }
        if location.isDirectory == true, isNextPackageDirectory(url) {
            return try MindNodePackageNextImporter.readDocument(
                from: url,
                includeAttachments: includeAttachments
            )
        }

        let (archiveData, document) = try loadClassicDocument(from: url, location: location)
        try validateClassicResourcesDirectory(
            in: url,
            archiveData: archiveData,
            includeAttachments: includeAttachments
        )

        guard let canvas = document["canvas"] as? [String: Any],
              let maps = canvas["mindMaps"] as? [[String: Any]],
              !maps.isEmpty else { throw Failure.malformed }

        let roots = try maps.map { map -> [String: Any] in
            guard let node = map["mainNode"] as? [String: Any] else { throw Failure.malformed }
            return node
        }

        var state = ClassicImportState(
            url: url,
            archiveData: archiveData,
            includeAttachments: includeAttachments
        )
        let topics = try roots.flatMap { try collectClassicTopics($0, depth: 0, state: &state) }
        guard !topics.isEmpty else { throw Failure.malformed }

        let markdown = emitClassicMarkdown(rootsCount: roots.count, topics: topics)
        return ImportedDocument(markdown: markdown, images: state.images, pdfs: [])
    }

    private static func isNextPackageDirectory(_ url: URL) -> Bool {
        let nextContents = url.appendingPathComponent("Contents.data")
        let nextMetadata = url.appendingPathComponent("Metadata.json")
        return FileManager.default.fileExists(atPath: nextContents.path)
            && FileManager.default.fileExists(atPath: nextMetadata.path)
    }

    private static func loadClassicDocument(
        from url: URL,
        location: URLResourceValues
    ) throws -> (archiveData: Data?, document: [String: Any]) {
        if location.isDirectory == true {
            return (nil, try readSupportedPackage(from: url))
        }
        guard location.isRegularFile == true else { throw Failure.malformed }
        let archive = try readSingleFileArchive(from: url, fileSize: location.fileSize)
        let contents = try readArchiveEntry("contents.xml", from: archive)
        return (archive, try readSupportedPackage(contentsData: contents))
    }

    private static func validateClassicResourcesDirectory(
        in url: URL,
        archiveData: Data?,
        includeAttachments: Bool
    ) throws {
        // Classic directory packages may contain a resources folder symlink.
        // Validate the parent before inspecting any attachment file: checking only
        // the final file would follow a symlinked directory into an external path.
        guard includeAttachments, archiveData == nil else { return }
        let resources = url.appendingPathComponent("resources", isDirectory: true)
        guard FileManager.default.fileExists(atPath: resources.path) else { return }
        let values = try resources.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else {
            throw Failure.unsupportedAttachment
        }
    }

    private static func isBuiltInSticker(_ attachment: Any?) -> Bool {
        guard let info = attachment as? [String: Any],
              info["type"] as? Int == 3,
              let filename = info["fileName"] as? String,
              filename.range(
                of: #"^[A-Fa-f0-9]{8}-[A-Fa-f0-9]{4}-[A-Fa-f0-9]{4}-[A-Fa-f0-9]{4}-[A-Fa-f0-9]{12}\.pdf$"#,
                options: .regularExpression
              ) != nil,
              let clipArtName = info["clipArtName"] as? String,
              clipArtName.range(
                of: #"^[A-Za-z0-9_-]+\.pdf$"#,
                options: .regularExpression
              ) != nil else { return false }
        return true
    }

    private static func attachedClassicImage(
        for node: [String: Any],
        state: inout ClassicImportState
    ) throws -> String? {
        guard state.includeAttachments, let attachment = node["attachment"] else { return nil }
        // Classic stores built-in PDF stickers as type-3 clip art. They are
        // presentation metadata, not user documents; keep the source intact
        // and omit them from Markdown instead of rejecting the whole map.
        if isBuiltInSticker(attachment) { return nil }
        guard let info = attachment as? [String: Any],
              let filename = info["fileName"] as? String,
              filename.range(of: #"^[a-zA-Z0-9_-]+\.png$"#, options: .regularExpression) != nil,
              state.images.count < 32 else { throw Failure.unsupportedAttachment }
        let png: Data
        if let archiveData = state.archiveData {
            do {
                png = try readArchiveEntry("resources/\(filename)", from: archiveData)
            } catch Failure.tooLarge {
                throw Failure.tooLarge
            } catch {
                throw Failure.unsupportedAttachment
            }
            guard !png.isEmpty, png.count <= 5 * 1024 * 1024 else {
                throw Failure.unsupportedAttachment
            }
        } else {
            let source = state.url.appendingPathComponent("resources", isDirectory: true)
                .appendingPathComponent(filename)
            guard !WorkspaceFiles.isDataless(source),
                  !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: source) else {
                throw Failure.unsupportedAttachment
            }
            let attributes = try source.resourceValues(
                forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
            )
            guard attributes.isRegularFile == true, attributes.isSymbolicLink != true,
                  let size = attributes.fileSize, size > 0, size <= 5 * 1024 * 1024 else {
                throw Failure.unsupportedAttachment
            }
            png = try LeafspanCoordinatedFileIO.coordinatedRead(from: source)
            guard png.count == size else { throw Failure.unsupportedAttachment }
        }
        guard png.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) else {
            throw Failure.unsupportedAttachment
        }
        let marker = "__LEAFSPAN_MINDNODE_IMAGE_\(UUID().uuidString)__"
        let stem = "mindnode-" + String(filename.dropLast(4))
        state.images.append(ImportedImage(marker: marker, stem: stem, png: png))
        return marker
    }

    private static func parseClassicTaskMarker(from node: [String: Any]) throws -> String? {
        // MindNode Classic stores task status in node.task.state:
        // 1 = open, 2 = completed. The uuids map is Reminders sync metadata,
        // not part of the Markdown task's canonical state.
        guard let rawTask = node["task"] else { return nil }
        guard let task = rawTask as? [String: Any],
              let state = task["state"] as? Int else { throw Failure.malformed }
        switch state {
        case 0: return nil
        case 1: return "[ ]"
        case 2: return "[x]"
        default: throw Failure.malformed
        }
    }

    private static func collectClassicTopics(
        _ node: [String: Any],
        depth: Int,
        state: inout ClassicImportState
    ) throws -> [ImportedTopic] {
        state.seen += 1
        guard state.seen <= 10_000, depth < 64 else { throw Failure.tooLarge }

        let taskMarker = try parseClassicTaskMarker(from: node)
        let children: [[String: Any]]
        if let value = node["subnodes"] {
            guard let nested = value as? [[String: Any]] else { throw Failure.malformed }
            children = nested
        } else {
            children = []
        }
        let visibleChildren = try children.flatMap {
            try collectClassicTopics($0, depth: depth + 1, state: &state)
        }

        if let titleValue = node["title"] {
            guard let titleDictionary = titleValue as? [String: Any],
                  let html = titleDictionary["text"] as? String else { throw Failure.malformed }
            let title = plainTitle(html)
            if !title.isEmpty {
                guard title.count <= 10_000 else { throw Failure.malformed }
                let note = (node["note"] as? [String: Any])?["text"] as? String
                return [ImportedTopic(
                    title: title,
                    noteParagraphs: note.map(noteParagraphs) ?? [],
                    titleLinks: titleLinks(html),
                    imageMarker: try attachedClassicImage(for: node, state: &state),
                    taskMarker: taskMarker,
                    children: visibleChildren
                )]
            }
        }

        // Untitled layout nodes do not become Markdown topics. Never
        // silently drop an attachment or note carried by such a node.
        let hasUnsupportedAttachment = node["attachment"] != nil
            && !isBuiltInSticker(node["attachment"])
        guard node["note"] == nil, !hasUnsupportedAttachment, node["task"] == nil else {
            throw Failure.malformed
        }
        return visibleChildren
    }

    private static func emitClassicMarkdown(rootsCount: Int, topics: [ImportedTopic]) -> String {
        var lines: [String] = []
        func emitNote(_ paragraphs: [String], indent: String) {
            guard !paragraphs.isEmpty else { return }
            for paragraph in paragraphs {
                // Paragraphs are already escaped; only validated HTTP(S) links remain active.
                // Nested notes stay inside their list item when the branch moves.
                lines.append(indent + (paragraph.isEmpty ? ">" : "> " + paragraph))
            }
        }
        func emitImage(_ marker: String?, indent: String) {
            if let marker { lines.append(indent + "![MindNode image](" + marker + ")") }
        }
        func emitLinks(_ links: [(label: String, target: String)], indent: String) {
            for link in links {
                lines.append(indent + "[\(link.label)](\(link.target))")
            }
        }
        func emitTopic(_ topic: ImportedTopic, depth: Int) {
            let indent = String(repeating: "  ", count: depth)
            let taskPrefix = topic.taskMarker.map { $0 + " " } ?? ""
            lines.append(indent + "- " + taskPrefix + MindMapOutline.escapeInlineText(topic.title))
            emitNote(topic.noteParagraphs, indent: indent + "  ")
            emitLinks(topic.titleLinks, indent: indent + "  ")
            emitImage(topic.imageMarker, indent: indent + "  ")
            for child in topic.children {
                emitTopic(child, depth: depth + 1)
            }
        }

        if rootsCount == 1, topics.count == 1 {
            let root = topics[0]
            if let taskMarker = root.taskMarker {
                // A task root is a Markdown list root; headings cannot carry
                // CommonMark task-list semantics.
                lines.append("- " + taskMarker + " " + MindMapOutline.escapeInlineText(root.title))
                emitNote(root.noteParagraphs, indent: "  ")
                emitLinks(root.titleLinks, indent: "  ")
                emitImage(root.imageMarker, indent: "  ")
                for child in root.children { emitTopic(child, depth: 1) }
            } else {
                lines.append("# " + MindMapOutline.escapeInlineText(root.title))
                emitNote(root.noteParagraphs, indent: "")
                emitLinks(root.titleLinks, indent: "")
                emitImage(root.imageMarker, indent: "")
                for child in root.children { emitTopic(child, depth: 0) }
            }
        } else {
            lines.append("# Mind Maps")
            for topic in topics { emitTopic(topic, depth: 0) }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func readSingleFileArchive(from url: URL, fileSize: Int?) throws -> Data {
        guard url.pathExtension.lowercased() == "mindnode" else { throw Failure.unsupported }
        guard let fileSize, fileSize > 0, fileSize <= 64 * 1024 * 1024 else {
            throw Failure.tooLarge
        }
        guard !WorkspaceFiles.isDataless(url),
              !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: url) else {
            throw Failure.malformed
        }
        let archive = try LeafspanCoordinatedFileIO.coordinatedRead(from: url)
        guard archive.count == fileSize else { throw Failure.malformed }
        return archive
    }

    private static func readArchiveEntry(_ name: String, from archive: Data) throws -> Data {
        do {
            return try LeafspanBoundedZipArchive.readEntry(name, from: archive)
        } catch LeafspanBoundedZipArchive.Failure.tooLarge {
            throw Failure.tooLarge
        } catch LeafspanBoundedZipArchive.Failure.unsupported {
            throw Failure.unsupported
        } catch LeafspanBoundedZipArchive.Failure.notFound {
            throw Failure.malformed
        } catch LeafspanBoundedZipArchive.Failure.failedToRead {
            throw Failure.malformed
        } catch {
            throw Failure.malformed
        }
    }

    private static func readSupportedPackage(from url: URL) throws -> [String: Any] {
        guard url.pathExtension.lowercased() == "mindnode" else { throw Failure.unsupported }
        let package = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard package.isDirectory == true, package.isSymbolicLink != true else { throw Failure.malformed }
        let file = url.appendingPathComponent("contents.xml")
        guard !WorkspaceFiles.isDataless(file),
              !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: file) else { throw Failure.malformed }
        let attributes = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard attributes.isRegularFile == true, attributes.isSymbolicLink != true else { throw Failure.malformed }
        guard (attributes.fileSize ?? 0) <= 12 * 1024 * 1024 else { throw Failure.tooLarge }
        let data = try LeafspanCoordinatedFileIO.coordinatedRead(from: file)
        guard data.count <= 12 * 1024 * 1024 else { throw Failure.tooLarge }
        return try readSupportedPackage(contentsData: data)
    }

    private static func readSupportedPackage(contentsData data: Data) throws -> [String: Any] {
        guard data.count <= 12 * 1024 * 1024 else { throw Failure.tooLarge }
        var format = PropertyListSerialization.PropertyListFormat.binary
        guard let document = try PropertyListSerialization.propertyList(
            from: data, options: [], format: &format
        ) as? [String: Any] else { throw Failure.malformed }
        guard format == .binary,
              let version = document["version"] as? Int,
              [7, 9].contains(version) else { throw Failure.unsupported }
        return document
    }

    /// Create a new native package by cloning a user-selected compatible template.
    /// This is intentionally template-based: MindNode has undocumented required plist
    /// fields, print settings and package files. Never synthesize a fake native package.
    /// Unknown template metadata and style survive; old nodes/resources are replaced.
    static func exportOutline(_ markdown: String, usingTemplate template: URL, to destination: URL) throws {
        let topic = try exportTopic(markdown)
        let original = try readSupportedPackage(from: template)
        guard var canvas = original["canvas"] as? [String: Any],
              let maps = canvas["mindMaps"] as? [[String: Any]],
              let first = maps.first,
              let templateRoot = first["mainNode"] as? [String: Any] else { throw Failure.malformed }
        let fallbackChild = (templateRoot["subnodes"] as? [[String: Any]])?.first ?? templateRoot
        func node(for topic: ExportTopic, template style: [String: Any], isRoot: Bool) -> [String: Any] {
            let text = topic.title.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\"", with: "&quot;")
                .replacingOccurrences(of: "'", with: "&#39;")
            var result: [String: Any] = [
                "nodeID": UUID().uuidString.uppercased(),
                "title": ["text": "<p>\(text)</p>", "allowToShrinkWidth": true],
                "subnodes": topic.children.map { node(for: $0, template: fallbackChild, isRoot: false) },
                "hasFoldedSubnodes": false
            ]
            for key in ["shapeStyle", "pathStyle", "attachmentPosition", "styleChangedByUser"] {
                if let value = style[key] { result[key] = value }
            }
            if isRoot { result["location"] = style["location"] ?? "{0, 0}" }
            return result
        }
        var updatedMap = first
        updatedMap["mainNode"] = node(for: topic, template: templateRoot, isRoot: true)
        canvas["mindMaps"] = [updatedMap]
        canvas["crossConnections"] = [] // Old connection IDs cannot reference new nodes.
        canvas["tags"] = [] // No orphaned template tag definitions.
        var output = original
        output["canvas"] = canvas
        let bytes = try PropertyListSerialization.data(fromPropertyList: output, format: .binary, options: 0)
        guard bytes.count <= 12 * 1024 * 1024 else { throw Failure.tooLarge }

        let templatePath = template.standardizedFileURL.path
        let destinationPath = destination.standardizedFileURL.path
        guard destination.pathExtension.lowercased() == "mindnode",
              templatePath != destinationPath,
              !destinationPath.hasPrefix(templatePath + "/") else { throw Failure.unsupported }
        let fileManager = FileManager.default
        guard !LeafspanCoordinatedFileIO.hasExistingItemOrPlaceholder(at: destination, fileManager: fileManager) else { throw Failure.destinationExists }
        // Reject symbolic links throughout the selected template before copying it.
        guard let enumerator = fileManager.enumerator(at: template, includingPropertiesForKeys: [.isSymbolicLinkKey, .isDirectoryKey, .fileSizeKey]) else {
            throw Failure.malformed
        }
        var fileCount = 0
        var totalSize = 0
        for case let file as URL in enumerator {
            fileCount += 1
            guard fileCount <= 2048 else { throw Failure.tooLarge }
            let info = try file.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey, .fileSizeKey])
            guard info.isSymbolicLink != true else { throw Failure.malformed }
            if info.isDirectory != true { totalSize += info.fileSize ?? 0 }
            guard totalSize <= 96 * 1024 * 1024 else { throw Failure.tooLarge }
        }
        // Stage the complete package beside the destination. On an export
        // collision or write failure, remove ONLY our random staging directory.
        // Never delete a destination another app may have created concurrently.
        let staging = destination.deletingLastPathComponent()
            .appendingPathComponent(".pks-notes-\(UUID().uuidString).mindnode", isDirectory: true)
        defer {
            if fileManager.fileExists(atPath: staging.path) {
                try? fileManager.removeItem(at: staging)
            }
        }
        try fileManager.copyItem(at: template, to: staging)
        try bytes.write(to: staging.appendingPathComponent("contents.xml"), options: .atomic)
        // The new outline contains no attachments; carrying forward the
        // template's private images and stale preview would leak unrelated data.
        for folder in ["resources", "QuickLook"] {
            let oldData = staging.appendingPathComponent(folder, isDirectory: true)
            if fileManager.fileExists(atPath: oldData.path) {
                try? fileManager.removeItem(at: oldData)
            }
        }
        guard !LeafspanCoordinatedFileIO.hasExistingItemOrPlaceholder(at: destination, fileManager: fileManager) else {
            throw Failure.destinationExists
        }
        try LeafspanCoordinatedFileIO.coordinatedMove(from: staging, to: destination, fileManager: fileManager)
    }

    private struct ExportTopic {
        var title: String
        var children: [ExportTopic]
    }

    private static func exportTopic(_ markdown: String) throws -> ExportTopic {
        let lines = markdown.components(separatedBy: "\n")
        let topics = MindMapOutline.nodes(in: markdown)
        guard !topics.isEmpty, topics.first?.depth == 0, topics.count <= 10_000 else {
            throw Failure.notOutline
        }
        guard topics.allSatisfy({ $0.depth < 64 }) else { throw Failure.tooDeep }
        let topicLines = Set(topics.map(\.id))
        // Do not silently downgrade Markdown tasks, linked notes, or images
        // into plain textual node titles. OPML remains the interchange option.
        let richTitlePattern = #"(?:!\[[^\]]*\]\([^)]+\)|\[\[[^\]]+\]\]|\[[^\]]+\]\([^)]+\)|^\[[ xX]\](?:\s|$))"#
        guard topics.allSatisfy({ topic in
            topic.title.range(of: richTitlePattern, options: .regularExpression) == nil
        }) else { throw Failure.notOutline }
        // Native export is intentionally strict: never silently drop prose,
        // tasks, images, fenced code, or other content from a user document.
        for (index, line) in lines.enumerated() {
            if !line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !topicLines.contains(index) {
                throw Failure.notOutline
            }
        }
        var cursor = 0
        func parse() throws -> ExportTopic {
            let current = topics[cursor]
            cursor += 1
            var children: [ExportTopic] = []
            while cursor < topics.count && topics[cursor].depth > current.depth {
                guard topics[cursor].depth == current.depth + 1 else { throw Failure.notOutline }
                children.append(try parse())
            }
            return ExportTopic(title: current.title, children: children)
        }
        let root = try parse()
        guard cursor == topics.count else { throw Failure.notOutline }
        return root
    }

    /// Preserve source URLs attached to rich-text node titles. A link is emitted
    /// as body Markdown beside its visible title; the existing MindMapOutline
    /// link extractor then makes it available from that same node.
    /// Unsafe schemes remain plain title text and are not activated.
    private static func titleLinks(_ html: String) -> [(label: String, target: String)] {
        let pattern = #"(?is)<a\b([^>]*)>(.*?)</a\s*>"#
        let hrefPattern = #"(?i)(?:^|\s)href\s*=\s*(['"])(.*?)\1"#
        guard let anchors = try? NSRegularExpression(pattern: pattern),
              let hrefs = try? NSRegularExpression(pattern: hrefPattern) else { return [] }
        let source = html as NSString
        return anchors.matches(in: html, range: NSRange(location: 0, length: source.length))
            .compactMap { match -> (label: String, target: String)? in
                guard match.range(at: 1).location != NSNotFound,
                      match.range(at: 2).location != NSNotFound else { return nil }
                let attrs = source.substring(with: match.range(at: 1))
                let attrsSource = attrs as NSString
                guard let href = hrefs.firstMatch(
                    in: attrs, range: NSRange(location: 0, length: attrsSource.length)
                ), href.range(at: 2).location != NSNotFound else { return nil }
                let originalURL = decodeHTMLEntities(attrsSource.substring(with: href.range(at: 2)))
                guard let parsed = URL(string: originalURL),
                      ["http", "https"].contains(parsed.scheme?.lowercased() ?? ""),
                      parsed.host != nil else { return nil }
                let label = plainTitle(source.substring(with: match.range(at: 2)))
                guard !label.isEmpty else { return nil }
                return (
                    label.replacingOccurrences(of: "\\", with: "\\\\")
                         .replacingOccurrences(of: "[", with: "\\[")
                         .replacingOccurrences(of: "]", with: "\\]"),
                    originalURL.replacingOccurrences(of: "(", with: "%28")
                               .replacingOccurrences(of: ")", with: "%29")
                )
            }
    }

    private static func decodeHTMLEntities(_ string: String) -> String {
        let entities = [
            ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""),
            ("&apos;", "'"), ("&#39;", "'"), ("&nbsp;", " "), ("&amp;", "&")
        ]
        return entities.reduce(string) { value, pair in
            value.replacingOccurrences(of: pair.0, with: pair.1)
        }
    }

    /// MindNode notes are HTML paragraphs, commonly with Cocoa font spans.
    /// Preserve paragraph text and safe HTTP(S) links in the Markdown projection.
    /// Other formatting remains in the untouched source package.
    private static func noteParagraphs(_ html: String) -> [String] {
        let parts = html.replacingOccurrences(
            of: #"(?i)</p\s*>\s*"#, with: "\n", options: .regularExpression
        ).components(separatedBy: "\n")
        let paragraphs = parts.map {
            markdownNoteParagraph($0.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if paragraphs.allSatisfy(\.isEmpty) { return [] }
        return paragraphs.last?.isEmpty == true ? Array(paragraphs.dropLast()) : paragraphs
    }

    private static func markdownNoteParagraph(_ html: String) -> String {
        let anchorPattern = #"(?is)<a\b([^>]*)>(.*?)</a\s*>"#
        let hrefPattern = #"(?i)(?:^|\s)href\s*=\s*(['"])(.*?)\1"#
        guard let anchors = try? NSRegularExpression(pattern: anchorPattern),
              let hrefs = try? NSRegularExpression(pattern: hrefPattern) else {
            return MindMapOutline.escapeInlineText(plainTitle(html))
        }

        let source = html as NSString
        var result = ""
        var cursor = 0
        for match in anchors.matches(
            in: html, range: NSRange(location: 0, length: source.length)
        ) {
            guard match.range.location >= cursor,
                  match.range(at: 1).location != NSNotFound,
                  match.range(at: 2).location != NSNotFound else { continue }
            let prefix = source.substring(
                with: NSRange(location: cursor, length: match.range.location - cursor)
            )
            result += escapedNoteFragment(prefix)

            let label = escapedNoteFragment(source.substring(with: match.range(at: 2)))
            let attributes = source.substring(with: match.range(at: 1))
            let attributesSource = attributes as NSString
            if let href = hrefs.firstMatch(
                in: attributes,
                range: NSRange(location: 0, length: attributesSource.length)
            ), href.range(at: 2).location != NSNotFound {
                let target = decodeHTMLEntities(attributesSource.substring(with: href.range(at: 2)))
                if let parsed = URL(string: target),
                   ["http", "https"].contains(parsed.scheme?.lowercased() ?? ""),
                   parsed.host != nil {
                    let destination = parsed.absoluteString
                        .replacingOccurrences(of: "(", with: "%28")
                        .replacingOccurrences(of: ")", with: "%29")
                    result += "[\(label)](\(destination))"
                } else {
                    result += label
                }
            } else {
                result += label
            }
            cursor = NSMaxRange(match.range)
        }
        result += escapedNoteFragment(source.substring(from: cursor))
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func escapedNoteFragment(_ html: String) -> String {
        let linebreaks = html.replacingOccurrences(
            of: #"(?i)<\s*(br\s*/?|/p|/div|/li)\s*>"#,
            with: " ", options: .regularExpression
        )
        let stripped = linebreaks.replacingOccurrences(
            of: "<[^>]*>", with: "", options: .regularExpression
        )
        let text = decodeHTMLEntities(stripped)
        guard !text.isEmpty else { return "" }
        if text.allSatisfy(\.isWhitespace) { return " " }

        let leadingSpace = text.first?.isWhitespace == true ? " " : ""
        let trailingSpace = text.last?.isWhitespace == true ? " " : ""
        return leadingSpace + MindMapOutline.escapeInlineText(text) + trailingSpace
    }

    /// MindNode stores small HTML fragments in titles and note paragraphs.
    /// Decode display text only; the native package retains rich styling.
    private static func plainTitle(_ html: String) -> String {
        let linebreaks = html.replacingOccurrences(
            of: #"(?i)<\s*(br\s*/?|/p|/div|/li)\s*>"#,
            with: " ", options: .regularExpression
        )
        let stripped = linebreaks.replacingOccurrences(
            of: "<[^>]*>", with: "", options: .regularExpression
        )
        let decoded = decodeHTMLEntities(stripped)
            .replacingOccurrences(of: "\r\n", with: "\n")
        return decoded.components(separatedBy: .newlines)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
