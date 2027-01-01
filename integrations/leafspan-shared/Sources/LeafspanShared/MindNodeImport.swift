import Foundation

/// Read-only MindNode Classic (v7/v9) and MindNode Next (v1) outline import.
///
/// The source package/archive is never modified. Attachments remain in the source
/// and are intentionally not materialized by this text-first shared importer.
public enum LeafspanMindNodeImport {
    public enum Failure: LocalizedError, Sendable {
        case unsupported
        case malformed
        case tooLarge
        case tooDeep
        case unsupportedAttachment

        public var errorDescription: String? {
            localizedDescription(for: .resolve())
        }

        public func localizedDescription(for language: LeafspanStudyLanguage) -> String {
            switch self {
            case .unsupported:
                language.localized(
                    en: "Only verified MindNode Classic versions 7/9 and Next file format 1 are supported.",
                    zh: "仅支持已验证的 MindNode Classic 版本 7/9 与 Next 文件格式 1。",
                    ja: "検証済みの MindNode Classic バージョン 7/9 および Next ファイル形式 1 のみ対応しています。"
                )
            case .malformed:
                language.localized(
                    en: "This is not a valid MindNode package with a readable node tree.",
                    zh: "这不是包含可读节点树的有效 MindNode 文档包。",
                    ja: "読み取り可能なノードツリーを持つ有効な MindNode パッケージではありません。"
                )
            case .tooLarge:
                language.localized(
                    en: "The MindNode node data exceeds the safe import limit.",
                    zh: "MindNode 节点数据超出安全导入上限。",
                    ja: "MindNode のノードデータが安全な読み込み上限を超えています。"
                )
            case .tooDeep:
                language.localized(
                    en: "This MindNode outline is nested too deeply (maximum 64 levels).",
                    zh: "此 MindNode 大纲层级过深（最多 64 层）。",
                    ja: "この MindNode アウトラインは階層が深すぎます（最大 64 階層）。"
                )
            case .unsupportedAttachment:
                language.localized(
                    en: "MindNode attachment is unavailable or unsupported. The import was not written.",
                    zh: "MindNode 附件不可用或不受支持，导入未写入。",
                    ja: "MindNode の添付ファイルは利用できないか非対応です。読み込みは書き込まれませんでした。"
                )
            }
        }
    }

    private struct ClassicTopic {
        let title: String
        let notes: [String]
        let taskMarker: String?
        let children: [ClassicTopic]
    }

    public struct WireField: Sendable {
        public let tag: Int
        public let number: UInt64?
        public let bytes: Data?
    }

    public struct WireMessage: Sendable {
        private let fields: [WireField]

        public init(_ data: Data, budget: inout Int) throws {
            let bytes = data.startIndex == 0 ? data : Data(data)
            var result: [WireField] = []
            var offset = 0

            while offset < bytes.count {
                guard budget > 0 else { throw Failure.tooLarge }
                budget -= 1

                let key = try Self.varint(bytes, offset: &offset)
                guard key >= 8, key <= UInt64(UInt32.max) else {
                    throw Failure.malformed
                }

                let tag = Int(key >> 3)
                switch Int(key & 7) {
                case 0:
                    result.append(
                        .init(
                            tag: tag,
                            number: try Self.varint(bytes, offset: &offset),
                            bytes: nil
                        )
                    )
                case 1:
                    guard bytes.count - offset >= 8 else { throw Failure.malformed }
                    offset += 8
                case 2:
                    let length = try Self.varint(bytes, offset: &offset)
                    guard length <= UInt64(bytes.count - offset) else {
                        throw Failure.malformed
                    }
                    let end = offset + Int(length)
                    result.append(
                        .init(
                            tag: tag,
                            number: nil,
                            bytes: bytes.subdata(in: offset..<end)
                        )
                    )
                    offset = end
                case 5:
                    guard bytes.count - offset >= 4 else { throw Failure.malformed }
                    offset += 4
                default:
                    throw Failure.malformed
                }
            }
            fields = result
        }

        public func data(_ tag: Int) -> Data? {
            fields.first { $0.tag == tag }?.bytes
        }

        public func allData(_ tag: Int) -> [Data] {
            fields.compactMap { $0.tag == tag ? $0.bytes : nil }
        }

        public func number(_ tag: Int) -> UInt64? {
            fields.first { $0.tag == tag }?.number
        }

        private static func varint(
            _ data: Data,
            offset: inout Int
        ) throws -> UInt64 {
            var value: UInt64 = 0
            for shift in stride(from: 0, through: 63, by: 7) {
                guard offset < data.count else { throw Failure.malformed }
                let byte = data[offset]
                offset += 1
                if shift == 63, byte > 1 { throw Failure.malformed }
                value |= UInt64(byte & 0x7f) << UInt64(shift)
                if byte & 0x80 == 0 { return value }
            }
            throw Failure.malformed
        }
    }

    typealias NextMessage = WireMessage

    private struct NextTopic {
        let title: String
        let note: String?
        let order: UInt64
        var children: [String]
    }

    private struct VisibleNextTopic {
        let title: String
        let note: String?
        let children: [VisibleNextTopic]
    }

    public static func markdown(from url: URL) throws -> String {
        guard url.pathExtension.lowercased() == "mindnode" else {
            throw Failure.unsupported
        }

        let location = try url.resourceValues(
            forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        )
        guard location.isSymbolicLink != true else {
            throw Failure.malformed
        }

        if location.isDirectory == true {
            let contents = url.appendingPathComponent("Contents.data")
            let metadata = url.appendingPathComponent("Metadata.json")
            if packageEntryExists(contents), packageEntryExists(metadata) {
                return try readNext(from: url)
            }
            return try readClassicDirectory(from: url)
        }

        guard location.isRegularFile == true else {
            throw Failure.malformed
        }
        return try readClassicArchive(from: url, fileSize: location.fileSize)
    }

    static func packageEntryExists(_ file: URL) -> Bool {
        if let values = try? file.resourceValues(forKeys: [.isSymbolicLinkKey]),
           values.isSymbolicLink == true {
            return true
        }
        return FileManager.default.fileExists(atPath: file.path)
    }

    private static func readClassicDirectory(from url: URL) throws -> String {
        let file = url.appendingPathComponent("contents.xml")
        let values: URLResourceValues
        do {
            values = try file.resourceValues(
                forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
            )
        } catch {
            throw Failure.malformed
        }
        guard values.isRegularFile == true,
              values.isSymbolicLink != true,
              let size = values.fileSize,
              size > 0 else {
            throw Failure.malformed
        }
        guard size <= 12 * 1024 * 1024 else {
            throw Failure.tooLarge
        }
        guard !LeafspanCloudFileInspector.isDataless(file),
              !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: file) else {
            throw Failure.malformed
        }
        let data = try LeafspanCoordinatedFileIO.coordinatedRead(from: file)
        guard data.count == size else { throw Failure.malformed }
        return try classicMarkdown(from: data)
    }

    private static func readClassicArchive(
        from url: URL,
        fileSize: Int?
    ) throws -> String {
        guard let fileSize, fileSize > 0 else {
            throw Failure.malformed
        }
        guard fileSize <= 64 * 1024 * 1024 else {
            throw Failure.tooLarge
        }
        guard !LeafspanCloudFileInspector.isDataless(url),
              !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: url) else {
            throw Failure.malformed
        }

        let archive = try LeafspanCoordinatedFileIO.coordinatedRead(from: url)
        guard archive.count == fileSize else { throw Failure.malformed }

        let contents: Data
        do {
            contents = try LeafspanBoundedZipArchive.readEntry(
                "contents.xml",
                from: archive
            )
        } catch LeafspanBoundedZipArchive.Failure.tooLarge {
            throw Failure.tooLarge
        } catch LeafspanBoundedZipArchive.Failure.unsupported {
            throw Failure.unsupported
        } catch {
            throw Failure.malformed
        }
        return try classicMarkdown(from: contents)
    }

    private static func classicMarkdown(from data: Data) throws -> String {
        let roots = try parseClassicRoots(from: data)
        var seen = 0
        let topics = try roots.flatMap {
            try parseClassicVisibleTopics($0, depth: 0, seen: &seen)
        }
        guard !topics.isEmpty else { throw Failure.malformed }
        return formatClassicMarkdown(rootsCount: roots.count, topics: topics)
    }

    static func parseClassicRoots(from data: Data) throws -> [[String: Any]] {
        guard !data.isEmpty else {
            throw Failure.malformed
        }
        guard data.count <= 12 * 1024 * 1024 else {
            throw Failure.tooLarge
        }
        // Reject XML/OpenStep plists up front so untrusted DTDs never reach PropertyListSerialization.
        guard data.starts(with: Data("bplist00".utf8)) else {
            throw Failure.unsupported
        }

        var format = PropertyListSerialization.PropertyListFormat.binary
        let parsed: Any
        do {
            parsed = try PropertyListSerialization.propertyList(
                from: data,
                options: [],
                format: &format
            )
        } catch {
            throw Failure.malformed
        }
        guard let document = parsed as? [String: Any],
              format == .binary,
              let version = document["version"] as? Int,
              [7, 9].contains(version),
              let canvas = document["canvas"] as? [String: Any],
              let maps = canvas["mindMaps"] as? [[String: Any]],
              !maps.isEmpty else {
            throw Failure.unsupported
        }

        return try maps.map { map -> [String: Any] in
            guard let node = map["mainNode"] as? [String: Any] else {
                throw Failure.malformed
            }
            return node
        }
    }

    static func parseClassicTaskMarker(from node: [String: Any]) throws -> String? {
        guard let rawTask = node["task"] else { return nil }
        guard let task = rawTask as? [String: Any],
              let state = task["state"] as? Int else {
            throw Failure.malformed
        }
        switch state {
        case 0:
            return nil
        case 1:
            return "[ ]"
        case 2:
            return "[x]"
        default:
            throw Failure.malformed
        }
    }

    static func parseClassicSubnodes(from node: [String: Any]) throws -> [[String: Any]] {
        guard let value = node["subnodes"] else { return [] }
        guard let children = value as? [[String: Any]] else {
            throw Failure.malformed
        }
        return children
    }

    private static func parseClassicVisibleTopics(
        _ node: [String: Any],
        depth: Int,
        seen: inout Int
    ) throws -> [ClassicTopic] {
        seen += 1
        guard seen <= 10_000 else { throw Failure.tooLarge }
        guard depth < 64 else { throw Failure.tooDeep }

        let taskMarker = try parseClassicTaskMarker(from: node)
        let childObjects = try parseClassicSubnodes(from: node)
        let children = try childObjects.flatMap {
            try parseClassicVisibleTopics($0, depth: depth + 1, seen: &seen)
        }

        guard let titleValue = node["title"] as? [String: Any],
              let html = titleValue["text"] as? String else {
            if node["note"] != nil || node["task"] != nil {
                throw Failure.malformed
            }
            return children
        }

        let title = plainText(fromHTML: html)
        guard title.count <= 10_000 else {
            throw Failure.malformed
        }
        if title.isEmpty {
            if node["note"] != nil || node["task"] != nil {
                throw Failure.malformed
            }
            return children
        }

        let noteHTML = (node["note"] as? [String: Any])?["text"] as? String
        let notes = noteHTML.map(noteParagraphs) ?? []
        return [
            .init(
                title: title,
                notes: notes,
                taskMarker: taskMarker,
                children: children
            )
        ]
    }

    private static func emitClassicNotes(
        _ notes: [String],
        indent: String,
        into lines: inout [String]
    ) {
        for note in notes {
            lines.append(indent + (note.isEmpty ? ">" : "> " + escape(note)))
        }
    }

    private static func emitClassicTopic(
        _ topic: ClassicTopic,
        depth: Int,
        into lines: inout [String]
    ) {
        let indent = String(repeating: "  ", count: depth)
        let task = topic.taskMarker.map { $0 + " " } ?? ""
        lines.append(indent + "- " + task + escape(topic.title))
        emitClassicNotes(topic.notes, indent: indent + "  ", into: &lines)
        for child in topic.children {
            emitClassicTopic(child, depth: depth + 1, into: &lines)
        }
    }

    private static func formatClassicMarkdown(
        rootsCount: Int,
        topics: [ClassicTopic]
    ) -> String {
        var lines: [String] = []
        if rootsCount == 1, topics.count == 1 {
            let root = topics[0]
            if let taskMarker = root.taskMarker {
                lines.append("- " + taskMarker + " " + escape(root.title))
                emitClassicNotes(root.notes, indent: "  ", into: &lines)
                for child in root.children {
                    emitClassicTopic(child, depth: 1, into: &lines)
                }
            } else {
                lines.append("# " + escape(root.title))
                emitClassicNotes(root.notes, indent: "", into: &lines)
                for child in root.children {
                    emitClassicTopic(child, depth: 0, into: &lines)
                }
            }
        } else {
            lines.append("# Mind Maps")
            for topic in topics {
                emitClassicTopic(topic, depth: 0, into: &lines)
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    struct DecodedNextDocument {
        let treeIDData: Data
        let treeID: String
        let document: NextMessage
        let tree: NextMessage
    }

    private static func readNext(from url: URL) throws -> String {
        try validateNextMetadata(in: url)
        let contents = try readNextPackageFile("Contents.data", in: url, limit: 12 * 1024 * 1024)
        var budget = 300_000

        let decoded = try decodeNextDocumentAndTree(from: contents, budget: &budget)
        let records = decoded.document.allData(2)
        guard !records.isEmpty, records.count <= 10_000 else {
            throw Failure.tooLarge
        }

        var topics = try parseNextTopics(from: records, treeID: decoded.treeID, budget: &budget)
        let rawRoots = try linkNextHierarchy(
            from: decoded.tree,
            treeIDData: decoded.treeIDData,
            topics: &topics,
            budget: &budget
        )
        let roots = sortNextHierarchy(roots: rawRoots, topics: &topics)

        var visited = Set<String>()
        let visibleRoots = try roots.flatMap {
            try collectVisibleNextTopics($0, depth: 0, topics: topics, visited: &visited)
        }
        guard visited.count == topics.count, !visibleRoots.isEmpty else {
            throw Failure.malformed
        }

        return formatNextMarkdown(visibleRoots: visibleRoots, url: url)
    }

    static func readNextPackageFile(
        _ name: String,
        in url: URL,
        limit: Int
    ) throws -> Data {
        let file = url.appendingPathComponent(name)
        let values: URLResourceValues
        do {
            values = try file.resourceValues(
                forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
            )
        } catch {
            throw Failure.malformed
        }
        guard values.isRegularFile == true,
              values.isSymbolicLink != true,
              let size = values.fileSize,
              size > 0 else {
            throw Failure.malformed
        }
        guard size <= limit else {
            throw Failure.tooLarge
        }
        guard !LeafspanCloudFileInspector.isDataless(file),
              !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: file) else {
            throw Failure.malformed
        }

        let data = try LeafspanCoordinatedFileIO.coordinatedRead(from: file)
        guard data.count == size else { throw Failure.malformed }
        return data
    }

    static func validateNextMetadata(in url: URL) throws {
        let metadataData = try readNextPackageFile("Metadata.json", in: url, limit: 64 * 1024)
        guard let metadata = try JSONSerialization.jsonObject(
            with: metadataData
        ) as? [String: Any],
        metadata["fileFormatVersion"] as? Int == 1,
        metadata["minFileFormatVersionForReading"] as? Int == 1 else {
            throw Failure.unsupported
        }
    }

    static func nextIdentifier(_ data: Data?) -> String? {
        guard let data, data.count == 16 else { return nil }
        return data.map { String(format: "%02x", $0) }.joined()
    }

    static func parseNextLabel(_ data: Data, budget: inout Int) throws -> String {
        let text = try NextMessage(data, budget: &budget)
        var value = ""

        for spanData in text.allData(1) {
            let span = try NextMessage(spanData, budget: &budget)
            for runData in span.allData(4) {
                let run = try NextMessage(runData, budget: &budget)
                guard let raw = run.data(1),
                      let part = String(data: raw, encoding: .utf8),
                      Data(part.utf8) == raw else {
                    throw Failure.malformed
                }
                guard part.count <= 10_000 - value.count else {
                    throw Failure.tooLarge
                }
                value += part
            }
        }
        return value
    }

    static func parseNextNote(_ data: Data, budget: inout Int) throws -> String? {
        let note = try NextMessage(data, budget: &budget)
        guard let bodyData = note.data(1) else {
            throw Failure.malformed
        }
        let body = try NextMessage(bodyData, budget: &budget)

        var runs: [String] = []
        var characters = 0
        for runData in body.allData(4) {
            let run = try NextMessage(runData, budget: &budget)
            guard let raw = run.data(1),
                  let part = String(data: raw, encoding: .utf8),
                  Data(part.utf8) == raw else {
                throw Failure.malformed
            }
            guard part.count <= 10_000 - characters else {
                throw Failure.tooLarge
            }
            characters += part.count
            runs.append(part)
        }

        let value = runs.joined().trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    static func decodeNextDocumentAndTree(
        from contents: Data,
        budget: inout Int
    ) throws -> DecodedNextDocument {
        let archive = try NextMessage(contents, budget: &budget)
        guard let snapshotData = archive.data(1) else {
            throw Failure.malformed
        }
        let snapshot = try NextMessage(snapshotData, budget: &budget)
        guard let treeIDData = snapshot.data(1),
              let treeID = nextIdentifier(treeIDData),
              let contentData = snapshot.data(2) else {
            throw Failure.malformed
        }

        let content = try NextMessage(contentData, budget: &budget)
        guard let documentData = content.data(1) else {
            throw Failure.malformed
        }
        let document = try NextMessage(documentData, budget: &budget)
        guard let treeData = document.data(3) else {
            throw Failure.malformed
        }
        let tree = try NextMessage(treeData, budget: &budget)
        guard tree.data(1) == treeIDData else {
            throw Failure.malformed
        }

        return DecodedNextDocument(
            treeIDData: treeIDData,
            treeID: treeID,
            document: document,
            tree: tree
        )
    }

    private static func parseNextTopics(
        from records: [Data],
        treeID: String,
        budget: inout Int
    ) throws -> [String: NextTopic] {
        var topics: [String: NextTopic] = [:]
        for recordData in records {
            let record = try NextMessage(recordData, budget: &budget)
            guard let nodeID = nextIdentifier(record.data(1)),
                  nodeID != treeID,
                  let propertiesData = record.data(2),
                  topics[nodeID] == nil else {
                throw Failure.malformed
            }

            let properties = try NextMessage(propertiesData, budget: &budget)
            let title = try properties.data(11).map { try parseNextLabel($0, budget: &budget) } ?? ""
            let notes = properties.allData(12).filter { !$0.isEmpty }
            guard notes.count <= 1 else { throw Failure.malformed }

            var resolvedNote: String?
            if let firstNote = notes.first {
                resolvedNote = try parseNextNote(firstNote, budget: &budget)
            }

            topics[nodeID] = .init(
                title: title,
                note: resolvedNote,
                order: properties.number(7) ?? 0,
                children: []
            )
        }
        return topics
    }

    private static func linkNextHierarchy(
        from tree: NextMessage,
        treeIDData: Data,
        topics: inout [String: NextTopic],
        budget: inout Int
    ) throws -> [String] {
        var roots: [String] = []
        var linked = Set<String>()

        for relationData in tree.allData(2) {
            let relation = try NextMessage(relationData, budget: &budget)
            guard let nodeData = relation.data(1),
                  let nodeID = nextIdentifier(nodeData) else {
                throw Failure.malformed
            }

            if nodeData == treeIDData { continue }

            guard let parentData = relation.data(2),
                  let parentID = nextIdentifier(parentData),
                  topics[nodeID] != nil,
                  linked.insert(nodeID).inserted else {
                throw Failure.malformed
            }

            if parentData == treeIDData {
                roots.append(nodeID)
            } else {
                guard topics[parentID] != nil else {
                    throw Failure.malformed
                }
                topics[parentID]?.children.append(nodeID)
            }
        }

        guard linked.count == topics.count, !roots.isEmpty else {
            throw Failure.malformed
        }
        return roots
    }

    private static func sortNextHierarchy(
        roots: [String],
        topics: inout [String: NextTopic]
    ) -> [String] {
        let orders = topics.mapValues(\.order)
        func ordered(_ ids: [String]) -> [String] {
            ids.enumerated()
                .sorted { left, right in
                    let lhs = orders[left.element] ?? 0
                    let rhs = orders[right.element] ?? 0
                    return lhs == rhs
                        ? left.offset < right.offset
                        : lhs < rhs
                }
                .map(\.element)
        }

        let sortedRoots = ordered(roots)
        for id in Array(topics.keys) {
            guard var topic = topics[id] else { continue }
            topic.children = ordered(topic.children)
            topics[id] = topic
        }
        return sortedRoots
    }

    private static func collectVisibleNextTopics(
        _ id: String,
        depth: Int,
        topics: [String: NextTopic],
        visited: inout Set<String>
    ) throws -> [VisibleNextTopic] {
        guard depth < 64 else { throw Failure.tooDeep }
        guard visited.insert(id).inserted,
              let topic = topics[id] else {
            throw Failure.malformed
        }

        let children = try topic.children.flatMap {
            try collectVisibleNextTopics($0, depth: depth + 1, topics: topics, visited: &visited)
        }
        let title = LeafspanMindMapImportSupport.flattenOneLine(topic.title)

        guard !title.isEmpty || topic.note == nil else {
            throw Failure.malformed
        }
        return title.isEmpty
            ? children
            : [.init(title: title, note: topic.note, children: children)]
    }

    private static func emitNextNotes(
        _ note: String?,
        indent: String,
        into lines: inout [String]
    ) {
        guard let note else { return }
        for line in LeafspanMindMapImportSupport.splitLinesNormalized(note) {
            let escaped = escape(line)
            lines.append(indent + (escaped.isEmpty ? ">" : "> " + escaped))
        }
    }

    private static func emitVisibleNextTopics(
        _ topics: [VisibleNextTopic],
        depth: Int,
        into lines: inout [String]
    ) {
        for topic in topics {
            let indent = String(repeating: "  ", count: depth)
            lines.append(indent + "- " + escape(topic.title))
            emitNextNotes(topic.note, indent: indent + "  ", into: &lines)
            emitVisibleNextTopics(topic.children, depth: depth + 1, into: &lines)
        }
    }

    private static func formatNextMarkdown(
        visibleRoots: [VisibleNextTopic],
        url: URL
    ) -> String {
        var lines: [String] = []
        if visibleRoots.count == 1 {
            lines.append("# " + escape(visibleRoots[0].title))
            emitNextNotes(visibleRoots[0].note, indent: "", into: &lines)
            emitVisibleNextTopics(visibleRoots[0].children, depth: 0, into: &lines)
        } else {
            let rawTitle = url.deletingPathExtension().lastPathComponent
                .replacingOccurrences(of: "-", with: " ")
                .replacingOccurrences(of: "_", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let title = rawTitle.isEmpty ? "Mind Maps" : rawTitle
            lines.append("# " + escape(title))
            emitVisibleNextTopics(visibleRoots, depth: 0, into: &lines)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func noteParagraphs(_ html: String) -> [String] {
        let normalized = LeafspanLineEnding.normalizeToLF(html)
        let blocks = normalized.replacingOccurrences(
            of: #"(?i)</p\s*>\s*"#,
            with: "\n",
            options: .regularExpression
        )
        .components(separatedBy: "\n")

        let values = blocks.map {
            plainText(fromHTML: $0)
        }
        if values.allSatisfy(\.isEmpty) { return [] }
        return values.last?.isEmpty == true
            ? Array(values.dropLast())
            : values
    }

    static func plainText(fromHTML html: String) -> String {
        let linebreaks = html.replacingOccurrences(
            of: #"(?i)<\s*(br\s*/?|/p|/div|/li)\s*>"#,
            with: " ",
            options: .regularExpression
        )
        let stripped = linebreaks.replacingOccurrences(
            of: "<[^>]*>",
            with: "",
            options: .regularExpression
        )
        let decoded = [
            ("&lt;", "<"),
            ("&gt;", ">"),
            ("&quot;", "\""),
            ("&apos;", "'"),
            ("&#39;", "'"),
            ("&nbsp;", " "),
            ("&amp;", "&")
        ].reduce(stripped) { value, pair in
            value.replacingOccurrences(of: pair.0, with: pair.1)
        }

        return LeafspanMindMapImportSupport.flattenOneLine(decoded)
    }

    static func escape(_ text: String) -> String {
        LeafspanMindMapImportSupport.escapeInlineText(text)
    }
}
