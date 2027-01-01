import Foundation

public struct LeafspanImportedMindNodeImage: Equatable, Sendable {
    public let marker: String
    public let stem: String
    public let pngData: Data

    public init(marker: String, stem: String, pngData: Data) {
        self.marker = marker
        self.stem = stem
        self.pngData = pngData
    }
}

public struct LeafspanImportedMindNodePDF: Equatable, Sendable {
    public let marker: String
    public let stem: String
    public let pdfData: Data

    public init(marker: String, stem: String, pdfData: Data) {
        self.marker = marker
        self.stem = stem
        self.pdfData = pdfData
    }
}

public struct LeafspanMindNodeImportedDocument: Equatable, Sendable {
    public let markdown: String
    public let images: [LeafspanImportedMindNodeImage]
    public let pdfs: [LeafspanImportedMindNodePDF]

    public init(
        markdown: String,
        images: [LeafspanImportedMindNodeImage] = [],
        pdfs: [LeafspanImportedMindNodePDF] = []
    ) {
        self.markdown = markdown
        self.images = images
        self.pdfs = pdfs
    }
}

extension LeafspanMindNodeImport {
    /// Imports a MindNode Classic (directory or single-file archive) or MindNode Next
    /// package into Markdown while extracting bounded embedded PNG images (Classic)
    /// and PDF attachments (Next) with symlink and cloud-placeholder validation.
    public static func importDocument(from url: URL) throws -> LeafspanMindNodeImportedDocument {
        try LeafspanMindNodeEmbeddedAttachments.importDocument(from: url)
    }
}

private enum LeafspanMindNodeEmbeddedAttachments {
    private typealias Failure = LeafspanMindNodeImport.Failure
    private typealias WireMessage = LeafspanMindNodeImport.WireMessage

    static func importDocument(from url: URL) throws -> LeafspanMindNodeImportedDocument {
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
            if LeafspanMindNodeImport.packageEntryExists(contents), LeafspanMindNodeImport.packageEntryExists(metadata) {
                return try importNextDocument(from: url)
            }
            return try importClassicDirectory(from: url)
        }

        guard location.isRegularFile == true else {
            throw Failure.malformed
        }
        return try importClassicArchive(from: url, fileSize: location.fileSize)
    }

    // MARK: - Classic (Directory & Archive) with Embedded PNG Images

    private struct ClassicRichTopic {
        let title: String
        let notes: [String]
        let imageMarker: String?
        let taskMarker: String?
        let children: [ClassicRichTopic]
    }

    private struct ClassicAttachmentState {
        let url: URL
        let archiveData: Data?
        var images: [LeafspanImportedMindNodeImage] = []
        var seen = 0
    }

    private static func importClassicDirectory(from url: URL) throws -> LeafspanMindNodeImportedDocument {
        try validateClassicResourcesDirectory(in: url)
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
        return try importClassicDocument(from: data, url: url, archiveData: nil)
    }

    private static func importClassicArchive(
        from url: URL,
        fileSize: Int?
    ) throws -> LeafspanMindNodeImportedDocument {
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
            contents = try LeafspanBoundedZipArchive.readEntry("contents.xml", from: archive)
        } catch LeafspanBoundedZipArchive.Failure.tooLarge {
            throw Failure.tooLarge
        } catch LeafspanBoundedZipArchive.Failure.unsupported {
            throw Failure.unsupported
        } catch {
            throw Failure.malformed
        }
        return try importClassicDocument(from: contents, url: url, archiveData: archive)
    }

    private static func validateClassicResourcesDirectory(in url: URL) throws {
        let resources = url.appendingPathComponent("resources", isDirectory: true)
        guard LeafspanMindNodeImport.packageEntryExists(resources) else { return }
        let values: URLResourceValues
        do {
            values = try resources.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        } catch {
            throw Failure.unsupportedAttachment
        }
        guard values.isDirectory == true, values.isSymbolicLink != true else {
            throw Failure.unsupportedAttachment
        }
    }

    private static func isClassicBuiltInSticker(_ attachment: Any?) -> Bool {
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
              ) != nil else {
            return false
        }
        return true
    }

    private static func extractClassicImage(
        for node: [String: Any],
        state: inout ClassicAttachmentState
    ) throws -> String? {
        guard let attachment = node["attachment"] else { return nil }
        if isClassicBuiltInSticker(attachment) { return nil }
        guard let info = attachment as? [String: Any],
              let filename = info["fileName"] as? String,
              filename.range(of: #"^[a-zA-Z0-9_-]+\.png$"#, options: .regularExpression) != nil,
              state.images.count < 32 else {
            throw Failure.unsupportedAttachment
        }
        let png: Data
        if let archiveData = state.archiveData {
            do {
                png = try LeafspanBoundedZipArchive.readEntry("resources/\(filename)", from: archiveData)
            } catch LeafspanBoundedZipArchive.Failure.tooLarge {
                throw Failure.tooLarge
            } catch {
                throw Failure.unsupportedAttachment
            }
            guard !png.isEmpty, png.count <= 5 * 1024 * 1024 else {
                throw Failure.unsupportedAttachment
            }
        } else {
            let source = state.url
                .appendingPathComponent("resources", isDirectory: true)
                .appendingPathComponent(filename)
            guard !LeafspanCloudFileInspector.isDataless(source),
                  !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: source) else {
                throw Failure.unsupportedAttachment
            }
            let attributes: URLResourceValues
            do {
                attributes = try source.resourceValues(
                    forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
                )
            } catch {
                throw Failure.unsupportedAttachment
            }
            guard attributes.isRegularFile == true,
                  attributes.isSymbolicLink != true,
                  let size = attributes.fileSize,
                  size > 0,
                  size <= 5 * 1024 * 1024 else {
                throw Failure.unsupportedAttachment
            }
            png = try LeafspanCoordinatedFileIO.coordinatedRead(from: source)
            guard png.count == size else {
                throw Failure.unsupportedAttachment
            }
        }
        guard png.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) else {
            throw Failure.unsupportedAttachment
        }
        let marker = "__LEAFSPAN_MINDNODE_IMAGE_\(UUID().uuidString)__"
        let stem = "mindnode-" + String(filename.dropLast(4))
        state.images.append(LeafspanImportedMindNodeImage(marker: marker, stem: stem, pngData: png))
        return marker
    }

    private static func importClassicDocument(
        from data: Data,
        url: URL,
        archiveData: Data?
    ) throws -> LeafspanMindNodeImportedDocument {
        let roots = try LeafspanMindNodeImport.parseClassicRoots(from: data)
        var state = ClassicAttachmentState(url: url, archiveData: archiveData)
        let topics = try roots.flatMap {
            try parseClassicRichTopics($0, depth: 0, state: &state)
        }
        guard !topics.isEmpty else { throw Failure.malformed }
        let markdown = formatClassicRichMarkdown(rootsCount: roots.count, topics: topics)
        return LeafspanMindNodeImportedDocument(markdown: markdown, images: state.images, pdfs: [])
    }

    private static func parseClassicRichTopics(
        _ node: [String: Any],
        depth: Int,
        state: inout ClassicAttachmentState
    ) throws -> [ClassicRichTopic] {
        state.seen += 1
        guard state.seen <= 10_000 else { throw Failure.tooLarge }
        guard depth < 64 else { throw Failure.tooDeep }

        let taskMarker = try LeafspanMindNodeImport.parseClassicTaskMarker(from: node)
        let childObjects = try LeafspanMindNodeImport.parseClassicSubnodes(from: node)
        let children = try childObjects.flatMap {
            try parseClassicRichTopics($0, depth: depth + 1, state: &state)
        }

        if let titleValue = node["title"] as? [String: Any],
           let html = titleValue["text"] as? String {
            let title = LeafspanMindNodeImport.plainText(fromHTML: html)
            guard title.count <= 10_000 else {
                throw Failure.malformed
            }
            if !title.isEmpty {
                let noteHTML = (node["note"] as? [String: Any])?["text"] as? String
                let notes = noteHTML.map(LeafspanMindNodeImport.noteParagraphs) ?? []
                let imageMarker = try extractClassicImage(for: node, state: &state)
                return [
                    ClassicRichTopic(
                        title: title,
                        notes: notes,
                        imageMarker: imageMarker,
                        taskMarker: taskMarker,
                        children: children
                    )
                ]
            }
        }

        let hasNonStickerAttachment = node["attachment"] != nil && !isClassicBuiltInSticker(node["attachment"])
        if node["note"] != nil || node["task"] != nil || hasNonStickerAttachment {
            throw Failure.malformed
        }
        return children
    }

    private static func formatClassicRichMarkdown(
        rootsCount: Int,
        topics: [ClassicRichTopic]
    ) -> String {
        var lines: [String] = []
        func emitNotes(_ notes: [String], indent: String) {
            for note in notes {
                lines.append(indent + (note.isEmpty ? ">" : "> " + LeafspanMindNodeImport.escape(note)))
            }
        }
        func emitImage(_ marker: String?, indent: String) {
            if let marker {
                lines.append(indent + "![MindNode image](" + marker + ")")
            }
        }
        func emitTopic(_ topic: ClassicRichTopic, depth: Int) {
            let indent = String(repeating: "  ", count: depth)
            let task = topic.taskMarker.map { $0 + " " } ?? ""
            lines.append(indent + "- " + task + LeafspanMindNodeImport.escape(topic.title))
            emitNotes(topic.notes, indent: indent + "  ")
            emitImage(topic.imageMarker, indent: indent + "  ")
            for child in topic.children {
                emitTopic(child, depth: depth + 1)
            }
        }

        if rootsCount == 1, topics.count == 1 {
            let root = topics[0]
            if let taskMarker = root.taskMarker {
                lines.append("- " + taskMarker + " " + LeafspanMindNodeImport.escape(root.title))
                emitNotes(root.notes, indent: "  ")
                emitImage(root.imageMarker, indent: "  ")
                for child in root.children {
                    emitTopic(child, depth: 1)
                }
            } else {
                lines.append("# " + LeafspanMindNodeImport.escape(root.title))
                emitNotes(root.notes, indent: "")
                emitImage(root.imageMarker, indent: "")
                for child in root.children {
                    emitTopic(child, depth: 0)
                }
            }
        } else {
            lines.append("# Mind Maps")
            for topic in topics {
                emitTopic(topic, depth: 0)
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: - Next (Package Directory) with Embedded PDF Attachments

    private struct NextRichTopic {
        let title: String
        let note: String?
        let order: UInt64
        var children: [String]
        let pdfs: [LeafspanImportedMindNodePDF]
    }

    private struct VisibleNextRichTopic {
        let title: String
        let note: String?
        let children: [VisibleNextRichTopic]
        let pdfs: [LeafspanImportedMindNodePDF]
    }

    private struct NextAttachmentState {
        var importedPDFs: [LeafspanImportedMindNodePDF] = []
        var referencedAssetNames: Set<String> = []
        var totalPDFBytes = 0
    }

    private static func importNextDocument(from url: URL) throws -> LeafspanMindNodeImportedDocument {
        try LeafspanMindNodeImport.validateNextMetadata(in: url)
        let assetsURL = url.appendingPathComponent("Assets", isDirectory: true)
        try validateNextAssetsDirectory(at: assetsURL)

        let contents = try LeafspanMindNodeImport.readNextPackageFile("Contents.data", in: url, limit: 12 * 1024 * 1024)
        var budget = 300_000

        let decoded = try LeafspanMindNodeImport.decodeNextDocumentAndTree(from: contents, budget: &budget)
        let records = decoded.document.allData(2)
        guard !records.isEmpty, records.count <= 10_000 else {
            throw Failure.tooLarge
        }

        var attachmentState = NextAttachmentState()
        var topics = try parseNextRichTopics(
            from: records,
            treeID: decoded.treeID,
            assetsURL: assetsURL,
            budget: &budget,
            attachmentState: &attachmentState
        )
        try verifyNextReferencedAssets(
            at: assetsURL,
            referencedAssetNames: attachmentState.referencedAssetNames
        )

        let rawRoots = try linkNextRichHierarchy(
            from: decoded.tree,
            treeIDData: decoded.treeIDData,
            topics: &topics,
            budget: &budget
        )
        let roots = sortNextRichHierarchy(roots: rawRoots, topics: &topics)

        var visited = Set<String>()
        let visibleRoots = try roots.flatMap {
            try collectVisibleNextRichTopics($0, depth: 0, topics: topics, visited: &visited)
        }
        guard visited.count == topics.count, !visibleRoots.isEmpty else {
            throw Failure.malformed
        }

        let markdown = formatNextRichMarkdown(visibleRoots: visibleRoots, url: url)
        return LeafspanMindNodeImportedDocument(
            markdown: markdown,
            images: [],
            pdfs: attachmentState.importedPDFs
        )
    }

    private static func validateNextAssetsDirectory(at assetsURL: URL) throws {
        guard LeafspanMindNodeImport.packageEntryExists(assetsURL) else { return }
        let values: URLResourceValues
        do {
            values = try assetsURL.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        } catch {
            throw Failure.unsupportedAttachment
        }
        guard values.isDirectory == true, values.isSymbolicLink != true else {
            throw Failure.unsupportedAttachment
        }
    }

    private static func validateNextBuiltInSticker(
        _ attachment: WireMessage,
        budget: inout Int
    ) throws {
        if let symbolData = attachment.data(3) {
            guard attachment.data(4) == nil else { throw Failure.unsupportedAttachment }
            let sticker = try WireMessage(symbolData, budget: &budget)
            guard let rawName = sticker.data(1),
                  let name = String(data: rawName, encoding: .utf8),
                  Data(name.utf8) == rawName,
                  name.range(of: #"^[A-Za-z0-9_-]{1,64}$"#, options: .regularExpression) != nil,
                  let placementData = sticker.data(3) else {
                throw Failure.unsupportedAttachment
            }
            let placement = try WireMessage(placementData, budget: &budget)
            guard placement.data(1)?.count == 18 else { throw Failure.unsupportedAttachment }
            return
        }
        if let emojiData = attachment.data(4) {
            let sticker = try WireMessage(emojiData, budget: &budget)
            guard let rawEmoji = sticker.data(1),
                  let emoji = String(data: rawEmoji, encoding: .utf8),
                  Data(emoji.utf8) == rawEmoji,
                  emoji.count == 1,
                  emoji.unicodeScalars.contains(where: { $0.properties.isEmoji }),
                  let placementData = sticker.data(2) else {
                throw Failure.unsupportedAttachment
            }
            let placement = try WireMessage(placementData, budget: &budget)
            guard placement.data(1)?.count == 18 else { throw Failure.unsupportedAttachment }
            return
        }
        throw Failure.unsupportedAttachment
    }

    private static func extractNextPDF(
        from attachmentData: Data,
        assetsURL: URL,
        budget: inout Int,
        state: inout NextAttachmentState
    ) throws -> LeafspanImportedMindNodePDF? {
        let attachment = try WireMessage(attachmentData, budget: &budget)
        guard let attachmentID = attachment.data(1), LeafspanMindNodeImport.nextIdentifier(attachmentID) != nil else {
            throw Failure.malformed
        }
        guard let payloadData = attachment.data(2) else {
            try validateNextBuiltInSticker(attachment, budget: &budget)
            return nil
        }
        guard attachment.data(3) == nil, attachment.data(4) == nil else {
            throw Failure.unsupportedAttachment
        }
        let payload = try WireMessage(payloadData, budget: &budget)
        guard let rawName = payload.data(1),
              let filename = String(data: rawName, encoding: .utf8),
              Data(filename.utf8) == rawName,
              filename.range(
                of: #"^[A-Fa-f0-9]{8}-[A-Fa-f0-9]{4}-[A-Fa-f0-9]{4}-[A-Fa-f0-9]{4}-[A-Fa-f0-9]{12}_image\.pdf$"#,
                options: .regularExpression
              ) != nil,
              state.referencedAssetNames.insert(filename).inserted,
              state.importedPDFs.count < 32 else {
            throw Failure.unsupportedAttachment
        }

        let source = assetsURL.appendingPathComponent(filename)
        guard !LeafspanCloudFileInspector.isDataless(source),
              !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: source) else {
            throw Failure.unsupportedAttachment
        }
        let values: URLResourceValues
        do {
            values = try source.resourceValues(
                forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
            )
        } catch {
            throw Failure.unsupportedAttachment
        }
        guard values.isRegularFile == true,
              values.isSymbolicLink != true,
              let size = values.fileSize,
              size > 0,
              size <= 5 * 1024 * 1024 else {
            throw Failure.unsupportedAttachment
        }
        let data = try LeafspanCoordinatedFileIO.coordinatedRead(from: source)
        guard data.count == size, data.starts(with: Data("%PDF-".utf8)) else {
            throw Failure.unsupportedAttachment
        }
        state.totalPDFBytes += data.count
        guard state.totalPDFBytes <= 32 * 1024 * 1024 else { throw Failure.tooLarge }

        let stem = "mindnode-" + String(filename.dropLast("_image.pdf".count))
        let imported = LeafspanImportedMindNodePDF(
            marker: "__LEAFSPAN_MINDNODE_PDF_\(UUID().uuidString)__",
            stem: stem,
            pdfData: data
        )
        state.importedPDFs.append(imported)
        return imported
    }

    private static func parseNextRichTopics(
        from records: [Data],
        treeID: String,
        assetsURL: URL,
        budget: inout Int,
        attachmentState: inout NextAttachmentState
    ) throws -> [String: NextRichTopic] {
        var topics: [String: NextRichTopic] = [:]
        for recordData in records {
            let record = try WireMessage(recordData, budget: &budget)
            guard let nodeID = LeafspanMindNodeImport.nextIdentifier(record.data(1)),
                  nodeID != treeID,
                  let propertiesData = record.data(2),
                  topics[nodeID] == nil else {
                throw Failure.malformed
            }

            let properties = try WireMessage(propertiesData, budget: &budget)
            let title = try properties.data(11).map { try LeafspanMindNodeImport.parseNextLabel($0, budget: &budget) } ?? ""
            let notes = properties.allData(12).filter { !$0.isEmpty }
            guard notes.count <= 1 else { throw Failure.malformed }

            var resolvedNote: String?
            if let firstNote = notes.first {
                resolvedNote = try LeafspanMindNodeImport.parseNextNote(firstNote, budget: &budget)
            }
            let pdfs = try properties.allData(8).compactMap {
                try extractNextPDF(
                    from: $0,
                    assetsURL: assetsURL,
                    budget: &budget,
                    state: &attachmentState
                )
            }

            topics[nodeID] = NextRichTopic(
                title: title,
                note: resolvedNote,
                order: properties.number(7) ?? 0,
                children: [],
                pdfs: pdfs
            )
        }
        return topics
    }

    private static func verifyNextReferencedAssets(
        at assetsURL: URL,
        referencedAssetNames: Set<String>
    ) throws {
        let assetFiles = FileManager.default.fileExists(atPath: assetsURL.path)
            ? try FileManager.default.contentsOfDirectory(at: assetsURL, includingPropertiesForKeys: nil)
            : []
        guard assetFiles.count <= 32,
              Set(assetFiles.map(\.lastPathComponent)) == referencedAssetNames else {
            throw Failure.unsupportedAttachment
        }
    }

    private static func linkNextRichHierarchy(
        from tree: WireMessage,
        treeIDData: Data,
        topics: inout [String: NextRichTopic],
        budget: inout Int
    ) throws -> [String] {
        var roots: [String] = []
        var linked = Set<String>()
        for relationData in tree.allData(2) {
            let relation = try WireMessage(relationData, budget: &budget)
            guard let nodeData = relation.data(1),
                  let nodeID = LeafspanMindNodeImport.nextIdentifier(nodeData) else {
                throw Failure.malformed
            }
            if nodeData == treeIDData { continue }
            guard let parentData = relation.data(2),
                  let parentID = LeafspanMindNodeImport.nextIdentifier(parentData),
                  topics[nodeID] != nil,
                  linked.insert(nodeID).inserted else {
                throw Failure.malformed
            }
            if parentData == treeIDData {
                roots.append(nodeID)
            } else {
                guard topics[parentID] != nil else { throw Failure.malformed }
                topics[parentID]?.children.append(nodeID)
            }
        }
        guard linked.count == topics.count, !roots.isEmpty else {
            throw Failure.malformed
        }
        return roots
    }

    private static func sortNextRichHierarchy(
        roots: [String],
        topics: inout [String: NextRichTopic]
    ) -> [String] {
        let orders = topics.mapValues(\.order)
        func ordered(_ ids: [String]) -> [String] {
            ids.enumerated()
                .sorted { left, right in
                    let lhs = orders[left.element] ?? 0
                    let rhs = orders[right.element] ?? 0
                    return lhs == rhs ? left.offset < right.offset : lhs < rhs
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

    private static func collectVisibleNextRichTopics(
        _ id: String,
        depth: Int,
        topics: [String: NextRichTopic],
        visited: inout Set<String>
    ) throws -> [VisibleNextRichTopic] {
        guard depth < 64 else { throw Failure.tooDeep }
        guard visited.insert(id).inserted,
              let topic = topics[id] else {
            throw Failure.malformed
        }
        let children = try topic.children.flatMap {
            try collectVisibleNextRichTopics($0, depth: depth + 1, topics: topics, visited: &visited)
        }
        let title = LeafspanMindMapImportSupport.flattenOneLine(topic.title)
        guard !title.isEmpty || (topic.note == nil && topic.pdfs.isEmpty) else {
            throw Failure.malformed
        }
        return title.isEmpty
            ? children
            : [VisibleNextRichTopic(title: title, note: topic.note, children: children, pdfs: topic.pdfs)]
    }

    private static func formatNextRichMarkdown(
        visibleRoots: [VisibleNextRichTopic],
        url: URL
    ) -> String {
        var lines: [String] = []
        func emitNotes(_ note: String?, indent: String) {
            guard let note else { return }
            for line in LeafspanMindMapImportSupport.splitLinesNormalized(note) {
                let escaped = LeafspanMindNodeImport.escape(line)
                lines.append(indent + (escaped.isEmpty ? ">" : "> " + escaped))
            }
        }
        func emitPDFs(_ pdfs: [LeafspanImportedMindNodePDF], indent: String) {
            for pdf in pdfs {
                lines.append(indent + "[PDF attachment](\(pdf.marker))")
            }
        }
        func emitTopics(_ topics: [VisibleNextRichTopic], depth: Int) {
            for topic in topics {
                let indent = String(repeating: "  ", count: depth)
                lines.append(indent + "- " + LeafspanMindNodeImport.escape(topic.title))
                emitNotes(topic.note, indent: indent + "  ")
                emitPDFs(topic.pdfs, indent: indent + "  ")
                emitTopics(topic.children, depth: depth + 1)
            }
        }

        if visibleRoots.count == 1 {
            lines.append("# " + LeafspanMindNodeImport.escape(visibleRoots[0].title))
            emitNotes(visibleRoots[0].note, indent: "")
            emitPDFs(visibleRoots[0].pdfs, indent: "")
            emitTopics(visibleRoots[0].children, depth: 0)
        } else {
            let rawTitle = url.deletingPathExtension().lastPathComponent
                .replacingOccurrences(of: "-", with: " ")
                .replacingOccurrences(of: "_", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let title = rawTitle.isEmpty ? "Mind Maps" : rawTitle
            lines.append("# " + LeafspanMindNodeImport.escape(title))
            emitTopics(visibleRoots, depth: 0)
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
