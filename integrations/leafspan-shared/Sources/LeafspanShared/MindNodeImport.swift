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

        public var errorDescription: String? {
            switch self {
            case .unsupported:
                "Only verified MindNode Classic versions 7/9 and Next file format 1 are supported."
            case .malformed:
                "This is not a valid MindNode package with a readable node tree."
            case .tooLarge:
                "The MindNode node data exceeds the safe import limit."
            case .tooDeep:
                "This MindNode outline is nested too deeply (maximum 64 levels)."
            }
        }
    }

    private struct ClassicTopic {
        let title: String
        let notes: [String]
        let taskMarker: String?
        let children: [ClassicTopic]
    }

    private struct NextField {
        let tag: Int
        let number: UInt64?
        let bytes: Data?
    }

    private struct NextMessage {
        private let fields: [NextField]

        init(_ data: Data, budget: inout Int) throws {
            var result: [NextField] = []
            var offset = 0

            while offset < data.count {
                budget -= 1
                guard budget >= 0 else { throw Failure.tooLarge }

                let key = try Self.varint(data, offset: &offset)
                guard key >= 8, key <= UInt64(UInt32.max) else {
                    throw Failure.malformed
                }

                let tag = Int(key >> 3)
                switch Int(key & 7) {
                case 0:
                    result.append(
                        .init(
                            tag: tag,
                            number: try Self.varint(data, offset: &offset),
                            bytes: nil
                        )
                    )
                case 1:
                    guard data.count - offset >= 8 else { throw Failure.malformed }
                    offset += 8
                case 2:
                    let length = try Self.varint(data, offset: &offset)
                    guard length <= UInt64(data.count - offset) else {
                        throw Failure.malformed
                    }
                    let end = offset + Int(length)
                    result.append(
                        .init(
                            tag: tag,
                            number: nil,
                            bytes: data.subdata(in: offset..<end)
                        )
                    )
                    offset = end
                case 5:
                    guard data.count - offset >= 4 else { throw Failure.malformed }
                    offset += 4
                default:
                    throw Failure.malformed
                }
            }
            fields = result
        }

        func data(_ tag: Int) -> Data? {
            fields.first { $0.tag == tag }?.bytes
        }

        func allData(_ tag: Int) -> [Data] {
            fields.compactMap { $0.tag == tag ? $0.bytes : nil }
        }

        func number(_ tag: Int) -> UInt64? {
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
            if FileManager.default.fileExists(atPath: contents.path),
               FileManager.default.fileExists(atPath: metadata.path) {
                return try readNext(from: url)
            }
            return try readClassicDirectory(from: url)
        }

        guard location.isRegularFile == true else {
            throw Failure.malformed
        }
        return try readClassicArchive(from: url, fileSize: location.fileSize)
    }

    private static func readClassicDirectory(from url: URL) throws -> String {
        let file = url.appendingPathComponent("contents.xml")
        let values = try file.resourceValues(
            forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        )
        guard values.isRegularFile == true,
              values.isSymbolicLink != true,
              let size = values.fileSize,
              size > 0,
              size <= 12 * 1024 * 1024 else {
            throw Failure.tooLarge
        }
        let data = try Data(contentsOf: file)
        guard data.count == size else { throw Failure.malformed }
        return try classicMarkdown(from: data)
    }

    private static func readClassicArchive(
        from url: URL,
        fileSize: Int?
    ) throws -> String {
        guard let fileSize,
              fileSize > 0,
              fileSize <= 64 * 1024 * 1024 else {
            throw Failure.tooLarge
        }

        let archive = try Data(contentsOf: url, options: .mappedIfSafe)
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
        guard data.count <= 12 * 1024 * 1024 else {
            throw Failure.tooLarge
        }

        var format = PropertyListSerialization.PropertyListFormat.binary
        guard let document = try PropertyListSerialization.propertyList(
            from: data,
            options: [],
            format: &format
        ) as? [String: Any],
        format == .binary,
        let version = document["version"] as? Int,
        [7, 9].contains(version),
        let canvas = document["canvas"] as? [String: Any],
        let maps = canvas["mindMaps"] as? [[String: Any]],
        !maps.isEmpty else {
            throw Failure.unsupported
        }

        let roots = try maps.map { map -> [String: Any] in
            guard let node = map["mainNode"] as? [String: Any] else {
                throw Failure.malformed
            }
            return node
        }

        var seen = 0
        func visibleTopics(
            _ node: [String: Any],
            depth: Int
        ) throws -> [ClassicTopic] {
            seen += 1
            guard seen <= 10_000 else { throw Failure.tooLarge }
            guard depth < 64 else { throw Failure.tooDeep }

            let taskMarker: String?
            if let rawTask = node["task"] {
                guard let task = rawTask as? [String: Any],
                      let state = task["state"] as? Int else {
                    throw Failure.malformed
                }
                switch state {
                case 0:
                    taskMarker = nil
                case 1:
                    taskMarker = "[ ]"
                case 2:
                    taskMarker = "[x]"
                default:
                    throw Failure.malformed
                }
            } else {
                taskMarker = nil
            }

            let childObjects: [[String: Any]]
            if let value = node["subnodes"] {
                guard let children = value as? [[String: Any]] else {
                    throw Failure.malformed
                }
                childObjects = children
            } else {
                childObjects = []
            }

            let children = try childObjects.flatMap {
                try visibleTopics($0, depth: depth + 1)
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

        let topics = try roots.flatMap {
            try visibleTopics($0, depth: 0)
        }
        guard !topics.isEmpty else { throw Failure.malformed }

        var lines: [String] = []

        func emitNotes(_ notes: [String], indent: String) {
            for note in notes {
                lines.append(indent + (note.isEmpty ? ">" : "> " + escape(note)))
            }
        }

        func emit(_ topic: ClassicTopic, depth: Int) {
            let indent = String(repeating: "  ", count: depth)
            let task = topic.taskMarker.map { $0 + " " } ?? ""
            lines.append(indent + "- " + task + escape(topic.title))
            emitNotes(topic.notes, indent: indent + "  ")
            for child in topic.children {
                emit(child, depth: depth + 1)
            }
        }

        if roots.count == 1, topics.count == 1 {
            let root = topics[0]
            if let taskMarker = root.taskMarker {
                lines.append("- " + taskMarker + " " + escape(root.title))
                emitNotes(root.notes, indent: "  ")
                for child in root.children {
                    emit(child, depth: 1)
                }
            } else {
                lines.append("# " + escape(root.title))
                emitNotes(root.notes, indent: "")
                for child in root.children {
                    emit(child, depth: 0)
                }
            }
        } else {
            lines.append("# Mind Maps")
            for topic in topics {
                emit(topic, depth: 0)
            }
        }

        return lines.joined(separator: "\n") + "\n"
    }

    private static func readNext(from url: URL) throws -> String {
        func readFile(_ name: String, limit: Int) throws -> Data {
            let file = url.appendingPathComponent(name)
            let values = try file.resourceValues(
                forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
            )
            guard values.isRegularFile == true,
                  values.isSymbolicLink != true,
                  let size = values.fileSize,
                  size > 0,
                  size <= limit else {
                throw Failure.tooLarge
            }

            let data = try Data(contentsOf: file)
            guard data.count == size else { throw Failure.malformed }
            return data
        }

        let metadataData = try readFile("Metadata.json", limit: 64 * 1024)
        guard let metadata = try JSONSerialization.jsonObject(
            with: metadataData
        ) as? [String: Any],
        metadata["fileFormatVersion"] as? Int == 1,
        metadata["minFileFormatVersionForReading"] as? Int == 1 else {
            throw Failure.unsupported
        }

        let contents = try readFile("Contents.data", limit: 12 * 1024 * 1024)
        var budget = 300_000

        func message(_ data: Data) throws -> NextMessage {
            try NextMessage(data, budget: &budget)
        }

        func identifier(_ data: Data?) -> String? {
            guard let data, data.count == 16 else { return nil }
            return data.map { String(format: "%02x", $0) }.joined()
        }

        func label(_ data: Data) throws -> String {
            let text = try message(data)
            var value = ""

            for spanData in text.allData(1) {
                let span = try message(spanData)
                for runData in span.allData(4) {
                    let run = try message(runData)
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

        func note(_ data: Data) throws -> String? {
            let note = try message(data)
            guard let bodyData = note.data(1) else {
                throw Failure.malformed
            }
            let body = try message(bodyData)

            var runs: [String] = []
            var characters = 0
            for runData in body.allData(4) {
                let run = try message(runData)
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

            let value = runs.joined()
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? nil : value
        }

        let archive = try message(contents)
        guard let snapshotData = archive.data(1) else {
            throw Failure.malformed
        }
        let snapshot = try message(snapshotData)
        guard let treeIDData = snapshot.data(1),
              let treeID = identifier(treeIDData),
              let contentData = snapshot.data(2) else {
            throw Failure.malformed
        }

        let content = try message(contentData)
        guard let documentData = content.data(1) else {
            throw Failure.malformed
        }
        let document = try message(documentData)
        guard let treeData = document.data(3) else {
            throw Failure.malformed
        }
        let tree = try message(treeData)
        guard tree.data(1) == treeIDData else {
            throw Failure.malformed
        }

        let records = document.allData(2)
        guard !records.isEmpty, records.count <= 10_000 else {
            throw Failure.tooLarge
        }

        var topics: [String: NextTopic] = [:]
        for recordData in records {
            let record = try message(recordData)
            guard let nodeID = identifier(record.data(1)),
                  nodeID != treeID,
                  let propertiesData = record.data(2),
                  topics[nodeID] == nil else {
                throw Failure.malformed
            }

            let properties = try message(propertiesData)
            let title = try properties.data(11).map(label) ?? ""
            let notes = properties.allData(12).filter { !$0.isEmpty }
            guard notes.count <= 1 else { throw Failure.malformed }

            topics[nodeID] = .init(
                title: title,
                note: try notes.first.map(note) ?? nil,
                order: properties.number(7) ?? 0,
                children: []
            )
        }

        var roots: [String] = []
        var linked = Set<String>()

        for relationData in tree.allData(2) {
            let relation = try message(relationData)
            guard let nodeData = relation.data(1),
                  let nodeID = identifier(nodeData) else {
                throw Failure.malformed
            }

            if nodeData == treeIDData { continue }

            guard let parentData = relation.data(2),
                  let parentID = identifier(parentData),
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

        roots = ordered(roots)
        for id in Array(topics.keys) {
            guard var topic = topics[id] else { continue }
            topic.children = ordered(topic.children)
            topics[id] = topic
        }

        var visited = Set<String>()
        func visible(
            _ id: String,
            depth: Int
        ) throws -> [VisibleNextTopic] {
            guard depth <= 64 else { throw Failure.tooDeep }
            guard visited.insert(id).inserted,
                  let topic = topics[id] else {
                throw Failure.malformed
            }

            let children = try topic.children.flatMap {
                try visible($0, depth: depth + 1)
            }
            let title = topic.title
                .components(separatedBy: .newlines)
                .joined(separator: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)

            guard !title.isEmpty || topic.note == nil else {
                throw Failure.malformed
            }
            return title.isEmpty
                ? children
                : [.init(title: title, note: topic.note, children: children)]
        }

        let visibleRoots = try roots.flatMap {
            try visible($0, depth: 0)
        }
        guard visited.count == topics.count, !visibleRoots.isEmpty else {
            throw Failure.malformed
        }

        var lines: [String] = []

        func emit(_ topics: [VisibleNextTopic], depth: Int) {
            for topic in topics {
                let indent = String(repeating: "  ", count: depth)
                lines.append(indent + "- " + escape(topic.title))
                if let note = topic.note {
                    lines.append(indent + "  > " + escape(note))
                }
                emit(topic.children, depth: depth + 1)
            }
        }

        if visibleRoots.count == 1 {
            lines.append("# " + escape(visibleRoots[0].title))
            if let note = visibleRoots[0].note {
                lines.append("> " + escape(note))
            }
            emit(visibleRoots[0].children, depth: 0)
        } else {
            let title = url.deletingPathExtension().lastPathComponent
                .replacingOccurrences(of: "-", with: " ")
                .replacingOccurrences(of: "_", with: " ")
            lines.append("# " + escape(title))
            emit(visibleRoots, depth: 0)
        }

        return lines.joined(separator: "\n") + "\n"
    }

    private static func noteParagraphs(_ html: String) -> [String] {
        let blocks = html.replacingOccurrences(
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

    private static func plainText(fromHTML html: String) -> String {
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

        return decoded
            .components(separatedBy: .newlines)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func escape(_ text: String) -> String {
        let flattened = text
            .components(separatedBy: .newlines)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let safe = flattened.replacingOccurrences(
            of: #"&(?=[A-Za-z#][A-Za-z0-9#xX]*;)"#,
            with: "&amp;",
            options: .regularExpression
        )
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
                if punctuation.contains(character) {
                    escaped.append("\\")
                }
                escaped.append(character)
            }
        }
        return escaped
    }
}
