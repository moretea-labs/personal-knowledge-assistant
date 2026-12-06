import Foundation

/// Pure-Foundation workspace path manipulation, cascade relocation helpers, and
/// collision-free filename utilities shared between macOS and iPad targets.
public enum LeafspanWorkspacePathUtilities: Sendable {
    private static func normalizedFolderPrefix(_ path: String) -> String {
        if path == "/" { return "/" }
        return path.hasSuffix("/") ? path : path + "/"
    }

    public static func isContained(_ url: URL, in root: URL) -> Bool {
        let rootPath = root.standardizedFileURL.path
        let docPath = url.standardizedFileURL.path
        if docPath == rootPath { return true }
        return docPath.hasPrefix(normalizedFolderPrefix(rootPath))
    }

    public static func isDescendant(_ url: URL?, ofFolder folderURL: URL) -> Bool {
        guard let url else { return false }
        let path = url.standardizedFileURL.path
        let prefix = normalizedFolderPrefix(folderURL.standardizedFileURL.path)
        return path.hasPrefix(prefix)
    }

    public static func relativeLocator(for url: URL, in root: URL?) -> String? {
        guard let root else { return nil }
        let prefix = normalizedFolderPrefix(root.standardizedFileURL.path)
        let docPath = url.standardizedFileURL.path
        guard docPath.hasPrefix(prefix) else { return nil }
        let rel = String(docPath.dropFirst(prefix.count))
        return rel.isEmpty ? nil : rel
    }

    /// Rebase a URL when an item or folder moves/renames (`newRoot != nil`)
    /// or is deleted (`newRoot == nil`). Returns `url` unchanged if unrelated.
    public static func rebasedURL(for url: URL, oldRoot: URL, newRoot: URL?) -> URL? {
        let std = url.standardizedFileURL
        let oldStd = oldRoot.standardizedFileURL
        let path = std.path
        let oldPath = oldStd.path
        if path == oldPath {
            return newRoot?.standardizedFileURL
        }
        let oldPrefix = normalizedFolderPrefix(oldPath)
        guard path.hasPrefix(oldPrefix) else { return std }
        guard let newRoot else { return nil }
        let rel = String(path.dropFirst(oldPrefix.count))
        return newRoot.standardizedFileURL.appendingPathComponent(rel)
    }

    /// Recursively rebase all nested `LeafspanDocument` URLs inside a renamed or moved folder.
    public static func rebasedSubtree(
        _ children: [LeafspanDocument],
        oldRoot: URL,
        newRoot: URL
    ) -> [LeafspanDocument] {
        children.map { child in
            let nextURL = rebasedURL(for: child.url, oldRoot: oldRoot, newRoot: newRoot) ?? child.url
            return LeafspanDocument(
                url: nextURL,
                kind: child.kind,
                children: rebasedSubtree(child.children, oldRoot: oldRoot, newRoot: newRoot),
                modifiedAt: child.modifiedAt
            )
        }
    }

    /// Rebase a filesystem path string across file/folder rename, move, or deletion.
    /// Returns `nil` if the path pointed to the deleted target or its descendant.
    public static func rebasedPath(_ path: String, oldRootPath: String, newRootPath: String?) -> String? {
        if path == oldRootPath {
            return newRootPath
        }
        let oldPrefix = normalizedFolderPrefix(oldRootPath)
        guard path.hasPrefix(oldPrefix) else { return path }
        guard let newRootPath else { return nil }
        let newPrefix = normalizedFolderPrefix(newRootPath)
        return newPrefix + String(path.dropFirst(oldPrefix.count))
    }

    /// Rebase a workspace-relative locator string (no leading slash) across rename/move/deletion.
    public static func rebasedLocator(_ locator: String, oldLocator: String, newLocator: String?) -> String? {
        if locator == oldLocator {
            return newLocator
        }
        let oldPrefix = oldLocator.hasSuffix("/") ? oldLocator : oldLocator + "/"
        guard locator.hasPrefix(oldPrefix) else { return locator }
        guard let newLocator else { return nil }
        let newPrefix = newLocator.hasSuffix("/") ? newLocator : newLocator + "/"
        return newPrefix + String(locator.dropFirst(oldPrefix.count))
    }

    /// Sanitize a user-entered document/folder title into a filesystem-safe single path component.
    public static func sanitizedPathComponent(_ rawTitle: String, fallback: String = "Untitled") -> String {
        let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = trimmed.isEmpty ? fallback : trimmed
        let replaced = base
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if replaced.isEmpty || replaced == "." || replaced == ".." {
            return fallback
        }
        return replaced
    }

    /// Compute the target filename for renaming while preserving the original extension
    /// cleanly even when the new name contains dots (e.g. `v1.2 Notes`).
    public static func sanitizedRenameFilename(
        _ rawTitle: String,
        originalFilename: String,
        isFolder: Bool
    ) -> String? {
        let cleaned = rawTitle
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        guard !cleaned.isEmpty, cleaned != ".", cleaned != ".." else { return nil }
        if isFolder {
            return cleaned
        }
        let originalExt = (originalFilename as NSString).pathExtension
        if originalExt.isEmpty {
            return cleaned
        }
        if cleaned.lowercased().hasSuffix(".\(originalExt.lowercased())") {
            return cleaned
        }
        return "\(cleaned).\(originalExt)"
    }

    /// Generate a collision-free destination URL in `directory`.
    public static func uniqueDestinationURL(
        directory: URL,
        baseName: String,
        pathExtension: String?,
        fileManager: FileManager = .default
    ) -> URL {
        let safeBase = sanitizedPathComponent(baseName)
        let ext = pathExtension?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        func makeURL(_ stem: String) -> URL {
            ext.isEmpty
                ? directory.appendingPathComponent(stem)
                : directory.appendingPathComponent("\(stem).\(ext)")
        }
        var candidate = makeURL(safeBase)
        var suffix = 2
        while fileManager.fileExists(atPath: candidate.path) {
            candidate = makeURL("\(safeBase) \(suffix)")
            suffix += 1
        }
        return candidate
    }

    /// Generate a collision-free duplicate destination alongside `sourceURL`.
    public static func uniqueDuplicateURL(
        for sourceURL: URL,
        copySuffix: String = "copy",
        fileManager: FileManager = .default
    ) -> URL {
        let dir = sourceURL.deletingLastPathComponent()
        let ext = sourceURL.pathExtension
        let stem = sourceURL.deletingPathExtension().lastPathComponent
        func makeURL(_ name: String) -> URL {
            ext.isEmpty
                ? dir.appendingPathComponent(name)
                : dir.appendingPathComponent("\(name).\(ext)")
        }
        var candidate = makeURL("\(stem) \(copySuffix)")
        var suffix = 2
        while fileManager.fileExists(atPath: candidate.path) {
            candidate = makeURL("\(stem) \(copySuffix) \(suffix)")
            suffix += 1
        }
        return candidate
    }
}

/// Shared Markdown backlink matcher and asynchronous scanner.
public enum LeafspanBacklinkScanner: Sendable {
    public static func matches(markdownContent: String, target: LeafspanDocument) -> Bool {
        let targetName = target.name
        let targetFilename = target.url.lastPathComponent
        let wikiNeedle = "[[\(targetName)]]"
        let wikiPipeNeedle = "[[\(targetName)|"
        let wikiHashNeedle = "[[\(targetName)#"
        let encodedFileNeedle = targetFilename.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? targetFilename

        return markdownContent.localizedCaseInsensitiveContains(wikiNeedle)
            || markdownContent.localizedCaseInsensitiveContains(wikiPipeNeedle)
            || markdownContent.localizedCaseInsensitiveContains(wikiHashNeedle)
            || markdownContent.localizedCaseInsensitiveContains(targetFilename)
            || (encodedFileNeedle != targetFilename && markdownContent.localizedCaseInsensitiveContains(encodedFileNeedle))
    }

    public static func scan(
        target: LeafspanDocument,
        candidates: [LeafspanDocument],
        maxCandidates: Int = 400,
        maxFileBytes: Int = 262_144,
        readContent: @escaping @Sendable (URL) -> String? = { try? String(contentsOf: $0, encoding: .utf8) }
    ) async -> [LeafspanDocument] {
        let targetPath = target.url.standardizedFileURL.path
        let filtered = Array(
            candidates
                .filter { $0.kind == .markdown && $0.url.standardizedFileURL.path != targetPath }
                .prefix(maxCandidates)
        )

        return await Task.detached(priority: .utility) {
            var matches: [LeafspanDocument] = []
            for doc in filtered {
                guard !Task.isCancelled else { break }
                guard let attrs = try? FileManager.default.attributesOfItem(atPath: doc.url.path),
                      let size = attrs[.size] as? Int,
                      size <= maxFileBytes,
                      let content = readContent(doc.url) else {
                    continue
                }
                if Self.matches(markdownContent: content, target: target) {
                    matches.append(doc)
                }
            }
            return matches
        }.value
    }
}

/// Shared handwritten `.leafnote` starter templates used across iPad and macOS.
public enum LeafspanHandwrittenStarterTemplate: String, CaseIterable, Identifiable, Sendable {
    case blank
    case flowchart
    case architecture
    case cornell

    public var id: String { rawValue }

    public struct Labels: Sendable {
        public var start: String
        public var process: String
        public var decision: String
        public var done: String
        public var retry: String
        public var yes: String
        public var no: String
        public var cuesAndQuestions: String
        public var notes: String
        public var summary: String

        public init(
            start: String = "Start",
            process: String = "Process",
            decision: String = "Decision",
            done: String = "Done",
            retry: String = "Retry",
            yes: String = "Yes",
            no: String = "No",
            cuesAndQuestions: String = "Cues & Questions",
            notes: String = "Notes",
            summary: String = "Summary"
        ) {
            self.start = start
            self.process = process
            self.decision = decision
            self.done = done
            self.retry = retry
            self.yes = yes
            self.no = no
            self.cuesAndQuestions = cuesAndQuestions
            self.notes = notes
            self.summary = summary
        }

        public static let english = Labels()
    }

    public static func starterDiagram(
        for template: LeafspanHandwrittenStarterTemplate,
        pageID: LeafspanInkPageID,
        canvasSize: LeafspanInkCanvasSize,
        labels: Labels = .english
    ) -> (nodes: [LeafspanCanvasNode], connectors: [LeafspanCanvasConnector]) {
        let cx = canvasSize.width / 2
        let topY = canvasSize.height > 2000 ? (canvasSize.height / 2 - 220) : 180.0
        switch template {
        case .blank:
            return ([], [])
        case .flowchart:
            let n1 = LeafspanCanvasNode(
                pageID: pageID, shape: .rounded, title: labels.start,
                x: cx, y: topY, width: 148, height: 54,
                fillColorHex: "#E8F7EE", strokeColorHex: "#2E7D63"
            )
            let n2 = LeafspanCanvasNode(
                pageID: pageID, shape: .rectangle, title: labels.process,
                x: cx, y: topY + 125, width: 176, height: 60,
                fillColorHex: "#EBF3FE", strokeColorHex: "#2E5C94"
            )
            let n3 = LeafspanCanvasNode(
                pageID: pageID, shape: .diamond, title: labels.decision,
                x: cx, y: topY + 265, width: 164, height: 100,
                fillColorHex: "#FEF4DC", strokeColorHex: "#B86B22"
            )
            let n4 = LeafspanCanvasNode(
                pageID: pageID, shape: .rounded, title: labels.done,
                x: cx - 140, y: topY + 415, width: 144, height: 54,
                fillColorHex: "#E8F7EE", strokeColorHex: "#2E7D63"
            )
            let n5 = LeafspanCanvasNode(
                pageID: pageID, shape: .rectangle, title: labels.retry,
                x: cx + 140, y: topY + 415, width: 144, height: 54,
                fillColorHex: "#FCEAEA", strokeColorHex: "#C23B4B"
            )
            let conns = [
                LeafspanCanvasConnector(pageID: pageID, fromNodeID: n1.id, toNodeID: n2.id, style: .curved),
                LeafspanCanvasConnector(pageID: pageID, fromNodeID: n2.id, toNodeID: n3.id, style: .curved),
                LeafspanCanvasConnector(pageID: pageID, fromNodeID: n3.id, toNodeID: n4.id, label: labels.yes, style: .curved),
                LeafspanCanvasConnector(pageID: pageID, fromNodeID: n3.id, toNodeID: n5.id, label: labels.no, style: .dashed),
            ]
            return ([n1, n2, n3, n4, n5], conns)
        case .architecture:
            let n1 = LeafspanCanvasNode(
                pageID: pageID, shape: .rounded, title: "Client App",
                x: cx, y: topY, width: 168, height: 56,
                fillColorHex: "#EBF3FE", strokeColorHex: "#2E5C94"
            )
            let n2 = LeafspanCanvasNode(
                pageID: pageID, shape: .rectangle, title: "API Gateway",
                x: cx, y: topY + 130, width: 184, height: 60,
                fillColorHex: "#F2ECFE", strokeColorHex: "#6853A6"
            )
            let n3 = LeafspanCanvasNode(
                pageID: pageID, shape: .rectangle, title: "Core Service",
                x: cx - 125, y: topY + 265, width: 168, height: 60,
                fillColorHex: "#E8F7EE", strokeColorHex: "#2E7D63"
            )
            let n4 = LeafspanCanvasNode(
                pageID: pageID, shape: .ellipse, title: "Database",
                x: cx + 125, y: topY + 265, width: 152, height: 68,
                fillColorHex: "#FEF4DC", strokeColorHex: "#B86B22"
            )
            let conns = [
                LeafspanCanvasConnector(pageID: pageID, fromNodeID: n1.id, toNodeID: n2.id, style: .curved),
                LeafspanCanvasConnector(pageID: pageID, fromNodeID: n2.id, toNodeID: n3.id, style: .curved),
                LeafspanCanvasConnector(pageID: pageID, fromNodeID: n3.id, toNodeID: n4.id, style: .straight),
            ]
            return ([n1, n2, n3, n4], conns)
        case .cornell:
            let leftX = max(140, cx - 220)
            let rightX = cx + 110
            let n1 = LeafspanCanvasNode(
                pageID: pageID, shape: .text, title: labels.cuesAndQuestions,
                x: leftX, y: topY, width: 180, height: 48,
                fillColorHex: "#FEF4DC", strokeColorHex: nil
            )
            let n2 = LeafspanCanvasNode(
                pageID: pageID, shape: .text, title: labels.notes,
                x: rightX, y: topY, width: 220, height: 48,
                fillColorHex: "#EBF3FE", strokeColorHex: nil
            )
            let n3 = LeafspanCanvasNode(
                pageID: pageID, shape: .sticky, title: labels.summary,
                x: cx, y: topY + 520, width: 320, height: 110,
                fillColorHex: "#E8F7EE", strokeColorHex: "#2E7D63"
            )
            return ([n1, n2, n3], [])
        }
    }
}
