import Foundation
import LeafspanShared

/// Read-only MindNode Next (`Contents.data` + `Metadata.json` v1) importer with
/// bounded PDF asset extraction. Reuses `LeafspanMindNodeImport.WireMessage`
/// from `LeafspanShared` for protobuf wire decoding.
enum MindNodePackageNextImporter {
    private typealias Failure = MindNodePackage.Failure
    private typealias ImportedPDF = MindNodePackage.ImportedPDF
    private typealias ImportedDocument = MindNodePackage.ImportedDocument
    private typealias WireMessage = LeafspanMindNodeImport.WireMessage

    private struct NextTopic {
        let title: String
        let note: String?
        let order: UInt64
        var children: [String]
        let pdfs: [ImportedPDF]
    }

    private struct VisibleNextTopic {
        let title: String
        let note: String?
        let children: [VisibleNextTopic]
        let pdfs: [ImportedPDF]
    }

    private struct AttachmentState {
        var importedPDFs: [ImportedPDF] = []
        var referencedAssetNames: Set<String> = []
        var totalPDFBytes = 0
    }

    static func readDocument(from url: URL, includeAttachments: Bool) throws -> MindNodePackage.ImportedDocument {
        guard url.pathExtension.lowercased() == "mindnode" else { throw Failure.unsupported }
        let package = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard package.isDirectory == true, package.isSymbolicLink != true else { throw Failure.malformed }

        try validateMetadata(in: url)
        let assetsURL = url.appendingPathComponent("Assets", isDirectory: true)
        try validateAssetsDirectory(at: assetsURL, includeAttachments: includeAttachments)

        let contents = try readPackageFile("Contents.data", in: url, limit: 12 * 1024 * 1024)
        var budget = 300_000

        let (treeIDData, treeID, document, tree) = try parseDocumentEnvelope(
            from: contents,
            budget: &budget
        )
        var attachmentState = AttachmentState()
        var topics = try parseTopics(
            from: document,
            treeID: treeID,
            assetsURL: assetsURL,
            includeAttachments: includeAttachments,
            budget: &budget,
            attachmentState: &attachmentState
        )
        try verifyReferencedAssets(
            at: assetsURL,
            includeAttachments: includeAttachments,
            referencedAssetNames: attachmentState.referencedAssetNames
        )

        let roots = try linkAndOrderRoots(
            from: tree,
            treeIDData: treeIDData,
            topics: &topics,
            budget: &budget
        )
        let visibleRoots = try collectVisibleRoots(roots: roots, topics: topics)
        let markdown = emitMarkdown(visibleRoots: visibleRoots, url: url)
        return ImportedDocument(markdown: markdown, images: [], pdfs: attachmentState.importedPDFs)
    }

    private static func readPackageFile(_ name: String, in url: URL, limit: Int) throws -> Data {
        let file = url.appendingPathComponent(name)
        guard !WorkspaceFiles.isDataless(file),
              !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: file) else { throw Failure.malformed }
        let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else { throw Failure.malformed }
        guard let size = values.fileSize, size > 0, size <= limit else { throw Failure.tooLarge }
        let data = try LeafspanCoordinatedFileIO.coordinatedRead(from: file)
        guard data.count == size else { throw Failure.malformed }
        return data
    }

    private static func validateMetadata(in url: URL) throws {
        let metadataData = try readPackageFile("Metadata.json", in: url, limit: 64 * 1024)
        guard let metadata = try JSONSerialization.jsonObject(with: metadataData) as? [String: Any],
              metadata["fileFormatVersion"] as? Int == 1,
              let minimumVersion = metadata["minFileFormatVersionForReading"] as? Int,
              minimumVersion == 1 else { throw Failure.unsupported }
    }

    private static func validateAssetsDirectory(at assetsURL: URL, includeAttachments: Bool) throws {
        guard includeAttachments, FileManager.default.fileExists(atPath: assetsURL.path) else { return }
        let values = try assetsURL.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else {
            throw Failure.unsupportedAttachment
        }
    }

    private static func parseMessage(_ data: Data, budget: inout Int) throws -> WireMessage {
        do {
            return try WireMessage(data, budget: &budget)
        } catch LeafspanMindNodeImport.Failure.tooLarge {
            throw Failure.tooLarge
        } catch {
            throw Failure.malformed
        }
    }

    private static func identifier(_ data: Data?) -> String? {
        guard let data, data.count == 16 else { return nil }
        return data.map { String(format: "%02x", $0) }.joined()
    }

    private static func parseDocumentEnvelope(
        from contents: Data,
        budget: inout Int
    ) throws -> (treeIDData: Data, treeID: String, document: WireMessage, tree: WireMessage) {
        let archive = try parseMessage(contents, budget: &budget)
        guard let snapshotData = archive.data(1) else { throw Failure.malformed }
        let snapshot = try parseMessage(snapshotData, budget: &budget)
        guard let treeIDData = snapshot.data(1), let treeID = identifier(treeIDData),
              let contentData = snapshot.data(2) else { throw Failure.malformed }
        let content = try parseMessage(contentData, budget: &budget)
        guard let documentData = content.data(1) else { throw Failure.malformed }
        let document = try parseMessage(documentData, budget: &budget)
        guard let treeData = document.data(3) else { throw Failure.malformed }
        let tree = try parseMessage(treeData, budget: &budget)
        guard tree.data(1) == treeIDData else { throw Failure.malformed }
        return (treeIDData, treeID, document, tree)
    }

    private static func parseLabel(_ data: Data, budget: inout Int) throws -> String {
        let text = try parseMessage(data, budget: &budget)
        var value = ""
        for spanData in text.allData(1) {
            let span = try parseMessage(spanData, budget: &budget)
            for runData in span.allData(4) {
                let run = try parseMessage(runData, budget: &budget)
                guard let raw = run.data(1) else { continue }
                guard let part = String(data: raw, encoding: .utf8), Data(part.utf8) == raw else {
                    throw Failure.malformed
                }
                guard part.count <= 10_000 - value.count else { throw Failure.tooLarge }
                value += part
            }
        }
        return value
    }

    private static func parsePlainNote(from data: Data, budget: inout Int) throws -> String? {
        let note = try parseMessage(data, budget: &budget)
        guard let bodyData = note.data(1) else { throw Failure.malformed }
        let body = try parseMessage(bodyData, budget: &budget)
        var runs: [String] = []
        var characterCount = 0
        for runData in body.allData(4) {
            let run = try parseMessage(runData, budget: &budget)
            guard let raw = run.data(1),
                  let part = String(data: raw, encoding: .utf8),
                  Data(part.utf8) == raw else { throw Failure.malformed }
            guard part.count <= 10_000 - characterCount else { throw Failure.tooLarge }
            characterCount += part.count
            runs.append(part)
        }
        let trimmed = runs.joined().trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func validateBuiltInSticker(_ attachment: WireMessage, budget: inout Int) throws {
        // Built-in symbol stickers (field 3) and emoji stickers (field 4)
        // are presentation metadata, not user file attachments.
        if let symbolData = attachment.data(3) {
            guard attachment.data(4) == nil else { throw Failure.unsupportedAttachment }
            let sticker = try parseMessage(symbolData, budget: &budget)
            guard let rawName = sticker.data(1),
                  let name = String(data: rawName, encoding: .utf8),
                  Data(name.utf8) == rawName,
                  name.range(of: #"^[A-Za-z0-9_-]{1,64}$"#, options: .regularExpression) != nil,
                  let placementData = sticker.data(3) else {
                throw Failure.unsupportedAttachment
            }
            let placement = try parseMessage(placementData, budget: &budget)
            guard placement.data(1)?.count == 18 else { throw Failure.unsupportedAttachment }
            return
        }
        if let emojiData = attachment.data(4) {
            let sticker = try parseMessage(emojiData, budget: &budget)
            guard let rawEmoji = sticker.data(1),
                  let emoji = String(data: rawEmoji, encoding: .utf8),
                  Data(emoji.utf8) == rawEmoji,
                  emoji.count == 1,
                  emoji.unicodeScalars.contains(where: { $0.properties.isEmoji }),
                  let placementData = sticker.data(2) else {
                throw Failure.unsupportedAttachment
            }
            let placement = try parseMessage(placementData, budget: &budget)
            guard placement.data(1)?.count == 18 else { throw Failure.unsupportedAttachment }
            return
        }
        throw Failure.unsupportedAttachment
    }

    private static func importedPDF(
        from attachmentData: Data,
        assetsURL: URL,
        budget: inout Int,
        state: inout AttachmentState
    ) throws -> ImportedPDF? {
        let attachment = try parseMessage(attachmentData, budget: &budget)
        guard let attachmentID = attachment.data(1), identifier(attachmentID) != nil else {
            throw Failure.malformed
        }
        guard let payloadData = attachment.data(2) else {
            try validateBuiltInSticker(attachment, budget: &budget)
            return nil
        }
        guard attachment.data(3) == nil, attachment.data(4) == nil else {
            throw Failure.unsupportedAttachment
        }
        let payload = try parseMessage(payloadData, budget: &budget)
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
        guard !WorkspaceFiles.isDataless(source),
              !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: source) else {
            throw Failure.unsupportedAttachment
        }
        let values = try source.resourceValues(
            forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        )
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, size > 0, size <= 5 * 1024 * 1024 else {
            throw Failure.unsupportedAttachment
        }
        let data = try LeafspanCoordinatedFileIO.coordinatedRead(from: source)
        guard data.count == size, data.starts(with: Data("%PDF-".utf8)) else {
            throw Failure.unsupportedAttachment
        }
        state.totalPDFBytes += data.count
        guard state.totalPDFBytes <= 32 * 1024 * 1024 else { throw Failure.tooLarge }

        let stem = "mindnode-" + String(filename.dropLast("_image.pdf".count))
        let imported = ImportedPDF(
            marker: "__LEAFSPAN_MINDNODE_PDF_\(UUID().uuidString)__",
            stem: stem,
            data: data
        )
        state.importedPDFs.append(imported)
        return imported
    }

    private static func parseTopics(
        from document: WireMessage,
        treeID: String,
        assetsURL: URL,
        includeAttachments: Bool,
        budget: inout Int,
        attachmentState: inout AttachmentState
    ) throws -> [String: NextTopic] {
        let records = document.allData(2)
        guard !records.isEmpty, records.count <= 10_000 else { throw Failure.tooLarge }
        var topics: [String: NextTopic] = [:]
        for recordData in records {
            let record = try parseMessage(recordData, budget: &budget)
            guard let nodeID = identifier(record.data(1)), nodeID != treeID,
                  let propertiesData = record.data(2), topics[nodeID] == nil else {
                throw Failure.malformed
            }
            let properties = try parseMessage(propertiesData, budget: &budget)
            let title = try properties.data(11).map { try parseLabel($0, budget: &budget) } ?? ""
            let noteData = properties.allData(12).filter { !$0.isEmpty }
            guard noteData.count <= 1 else { throw Failure.malformed }
            let note = try noteData.first.flatMap { try parsePlainNote(from: $0, budget: &budget) }
            let pdfs: [ImportedPDF] = includeAttachments
                ? try properties.allData(8).compactMap {
                    try importedPDF(
                        from: $0,
                        assetsURL: assetsURL,
                        budget: &budget,
                        state: &attachmentState
                    )
                }
                : []
            topics[nodeID] = NextTopic(
                title: title,
                note: note,
                order: properties.number(7) ?? 0,
                children: [],
                pdfs: pdfs
            )
        }
        return topics
    }

    private static func verifyReferencedAssets(
        at assetsURL: URL,
        includeAttachments: Bool,
        referencedAssetNames: Set<String>
    ) throws {
        guard includeAttachments else { return }
        let assetFiles = FileManager.default.fileExists(atPath: assetsURL.path)
            ? try FileManager.default.contentsOfDirectory(at: assetsURL, includingPropertiesForKeys: nil)
            : []
        guard assetFiles.count <= 32,
              Set(assetFiles.map(\.lastPathComponent)) == referencedAssetNames else {
            throw Failure.unsupportedAttachment
        }
    }

    private static func linkAndOrderRoots(
        from tree: WireMessage,
        treeIDData: Data,
        topics: inout [String: NextTopic],
        budget: inout Int
    ) throws -> [String] {
        var roots: [String] = []
        var linked = Set<String>()
        for relationData in tree.allData(2) {
            let relation = try parseMessage(relationData, budget: &budget)
            guard let nodeData = relation.data(1), let nodeID = identifier(nodeData) else {
                throw Failure.malformed
            }
            if nodeData == treeIDData { continue }
            guard let parentData = relation.data(2), let parentID = identifier(parentData),
                  topics[nodeID] != nil, linked.insert(nodeID).inserted else {
                throw Failure.malformed
            }
            if parentData == treeIDData {
                roots.append(nodeID)
            } else {
                guard topics[parentID] != nil else { throw Failure.malformed }
                topics[parentID]?.children.append(nodeID)
            }
        }
        guard linked.count == topics.count, !roots.isEmpty else { throw Failure.malformed }

        let topicOrders = topics.mapValues(\.order)
        func ordered(_ ids: [String]) -> [String] {
            ids.enumerated().sorted { left, right in
                let a = topicOrders[left.element] ?? 0
                let b = topicOrders[right.element] ?? 0
                return a == b ? left.offset < right.offset : a < b
            }.map(\.element)
        }
        roots = ordered(roots)
        for id in Array(topics.keys) {
            guard var topic = topics[id] else { continue }
            topic.children = ordered(topic.children)
            topics[id] = topic
        }
        return roots
    }

    private static func collectVisibleRoots(
        roots: [String],
        topics: [String: NextTopic]
    ) throws -> [VisibleNextTopic] {
        var visited = Set<String>()
        func visible(_ id: String, depth: Int) throws -> [VisibleNextTopic] {
            guard depth <= 64 else { throw Failure.tooDeep }
            guard visited.insert(id).inserted, let topic = topics[id] else { throw Failure.malformed }
            let children = try topic.children.flatMap { try visible($0, depth: depth + 1) }
            let title = MindMapOutline.escapeInlineText(topic.title)
            guard !title.isEmpty || (topic.pdfs.isEmpty && topic.note == nil) else {
                throw Failure.malformed
            }
            return title.isEmpty ? children : [
                VisibleNextTopic(title: title, note: topic.note, children: children, pdfs: topic.pdfs)
            ]
        }
        let visibleRoots = try roots.flatMap { try visible($0, depth: 0) }
        guard visited.count == topics.count, !visibleRoots.isEmpty else { throw Failure.malformed }
        return visibleRoots
    }

    private static func emitMarkdown(visibleRoots: [VisibleNextTopic], url: URL) -> String {
        var lines: [String] = []
        func emit(_ topics: [VisibleNextTopic], depth: Int) {
            for topic in topics {
                let indent = String(repeating: "  ", count: depth)
                lines.append(indent + "- " + topic.title)
                if let note = topic.note {
                    lines.append(indent + "  > " + MindMapOutline.escapeInlineText(note))
                }
                for pdf in topic.pdfs {
                    lines.append(indent + "  [PDF attachment](\(pdf.marker))")
                }
                emit(topic.children, depth: depth + 1)
            }
        }
        if visibleRoots.count == 1 {
            lines.append("# " + visibleRoots[0].title)
            if let note = visibleRoots[0].note {
                lines.append("> " + MindMapOutline.escapeInlineText(note))
            }
            for pdf in visibleRoots[0].pdfs {
                lines.append("[PDF attachment](\(pdf.marker))")
            }
            emit(visibleRoots[0].children, depth: 0)
        } else {
            let title = url.deletingPathExtension().lastPathComponent
                .replacingOccurrences(of: "-", with: " ")
                .replacingOccurrences(of: "_", with: " ")
            lines.append("# " + MindMapOutline.escapeInlineText(title))
            emit(visibleRoots, depth: 0)
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
