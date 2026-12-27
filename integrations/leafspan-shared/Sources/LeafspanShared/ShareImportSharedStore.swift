import Foundation

public enum LeafspanShareItemKind: String, Codable, Hashable, Sendable {
    case pdf
    case image
    case webClip
    case markdown
    case file
}

public struct LeafspanShareFolderOption: Codable, Identifiable, Hashable, Sendable {
    public var id: String { relativePath }
    public let relativePath: String
    public let displayName: String

    public init(relativePath: String, displayName: String) {
        self.relativePath = relativePath
        self.displayName = displayName
    }
}

public struct LeafspanShareFoldersSnapshot: Codable, Hashable, Sendable {
    public let updatedAt: Date
    public let workspaceName: String
    public let folders: [LeafspanShareFolderOption]

    public init(
        updatedAt: Date = Date(),
        workspaceName: String,
        folders: [LeafspanShareFolderOption]
    ) {
        self.updatedAt = updatedAt
        self.workspaceName = workspaceName
        self.folders = folders
    }
}

public struct LeafspanShareInboxItem: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let kind: LeafspanShareItemKind
    public let displayName: String
    public let payloadFilename: String
    public let targetFolderRelativePath: String
    public let sourceURLString: String?
    public let createdAt: Date

    public init(
        id: String = UUID().uuidString,
        kind: LeafspanShareItemKind,
        displayName: String,
        payloadFilename: String,
        targetFolderRelativePath: String = "",
        sourceURLString: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.kind = kind
        self.displayName = displayName
        self.payloadFilename = payloadFilename
        self.targetFolderRelativePath = targetFolderRelativePath
        self.sourceURLString = sourceURLString
        self.createdAt = createdAt
    }
}

public enum LeafspanShareImportSharedStore {
    public static let appGroupIdentifier = LeafspanWidgetSharedStore.appGroupIdentifier
    public static let foldersSnapshotFilename = "share-folders-snapshot.json"
    public static let inboxManifestFilename = "share-inbox-manifest.json"
    public static let inboxDirectoryName = "ShareInbox"

    public static func containerURL(fileManager: FileManager = .default) -> URL? {
        fileManager.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier)
    }

    public static func sanitizedRelativeFolderPath(_ rawPath: String) -> String? {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "" }
        guard !trimmed.contains("\0"),
              !trimmed.hasPrefix("/"),
              !trimmed.hasPrefix("\\") else {
            return nil
        }
        let normalized = trimmed.replacingOccurrences(of: "\\", with: "/")
        let segments = normalized
            .split(separator: "/", omittingEmptySubsequences: true)
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
        guard !segments.isEmpty else { return "" }
        for segment in segments {
            if segment.isEmpty || segment == "." || segment == ".." || segment.hasPrefix(".") {
                return nil
            }
        }
        return segments.joined(separator: "/")
    }

    public static func sanitizedFilename(_ rawName: String, fallback: String) -> String {
        let disallowed = CharacterSet(charactersIn: "/\\:*?\"<>|\0")
        let cleaned = rawName
            .components(separatedBy: disallowed)
            .joined(separator: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let candidate = cleaned.isEmpty ? fallback : cleaned
        if candidate.count <= 120 {
            return candidate
        }
        return String(candidate.prefix(120)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func buildWebClipMarkdown(
        title: String,
        urlString: String?,
        selectedText: String?,
        clippedAt: Date = Date()
    ) -> String {
        let safeTitle = sanitizedFilename(title, fallback: "Web Clip")
        let formatter = ISO8601DateFormatter()
        let timestamp = formatter.string(from: clippedAt)
        var frontmatter: [String] = [
            "---",
            "title: \"\(escapeYAML(safeTitle))\"",
            "clipped_at: \(timestamp)",
            "tags:",
            "  - web-clip"
        ]
        if let urlString = urlString?.trimmingCharacters(in: .whitespacesAndNewlines), !urlString.isEmpty {
            frontmatter.append("source_url: \"\(escapeYAML(urlString))\"")
        }
        frontmatter.append("---")

        var bodyParts: [String] = ["# \(safeTitle)"]
        if let urlString = urlString?.trimmingCharacters(in: .whitespacesAndNewlines), !urlString.isEmpty {
            bodyParts.append("[\(urlString)](\(urlString))")
        }
        if let selectedText = selectedText?.trimmingCharacters(in: .whitespacesAndNewlines), !selectedText.isEmpty {
            bodyParts.append(selectedText)
        }
        return frontmatter.joined(separator: "\n") + "\n\n" + bodyParts.joined(separator: "\n\n") + "\n"
    }

    private static func escapeYAML(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
    }

    public static func loadFoldersSnapshot(from containerURL: URL? = containerURL()) -> LeafspanShareFoldersSnapshot? {
        guard let containerURL else { return nil }
        let url = containerURL.appendingPathComponent(foldersSnapshotFilename)
        guard let data = coordinatedRead(from: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(LeafspanShareFoldersSnapshot.self, from: data)
    }

    public static func saveFoldersSnapshot(
        _ snapshot: LeafspanShareFoldersSnapshot,
        to containerURL: URL? = containerURL()
    ) throws {
        guard let containerURL else { return }
        try ensureDirectory(containerURL)
        let url = containerURL.appendingPathComponent(foldersSnapshotFilename)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(snapshot)
        try coordinatedWrite(data, to: url)
    }

    public static func inboxDirectoryURL(in containerURL: URL) -> URL {
        containerURL.appendingPathComponent(inboxDirectoryName, isDirectory: true)
    }

    public static func itemDirectoryURL(for id: String, in containerURL: URL) -> URL {
        let safeID = sanitizedFilename(id, fallback: UUID().uuidString)
        return inboxDirectoryURL(in: containerURL).appendingPathComponent(safeID, isDirectory: true)
    }

    public static func payloadURL(for item: LeafspanShareInboxItem, in containerURL: URL) -> URL {
        let safePayloadName = sanitizedFilename(item.payloadFilename, fallback: "item")
        return itemDirectoryURL(for: item.id, in: containerURL).appendingPathComponent(safePayloadName)
    }

    public static func loadInbox(from containerURL: URL? = containerURL()) -> [LeafspanShareInboxItem] {
        guard let containerURL else { return [] }
        let url = containerURL.appendingPathComponent(inboxManifestFilename)
        guard let data = coordinatedRead(from: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([LeafspanShareInboxItem].self, from: data)) ?? []
    }

    public static func enqueueItem(
        _ item: LeafspanShareInboxItem,
        payloadData: Data,
        in containerURL: URL? = containerURL()
    ) throws {
        guard let containerURL else {
            throw CocoaError(.fileNoSuchFile)
        }
        guard sanitizedRelativeFolderPath(item.targetFolderRelativePath) != nil else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let itemDir = itemDirectoryURL(for: item.id, in: containerURL)
        try ensureDirectory(itemDir)
        let dest = payloadURL(for: item, in: containerURL)
        try coordinatedWrite(payloadData, to: dest)
        try appendManifestItem(item, in: containerURL)
    }

    public static func enqueueItem(
        _ item: LeafspanShareInboxItem,
        payloadSourceURL: URL,
        in containerURL: URL? = containerURL()
    ) throws {
        guard let containerURL else {
            throw CocoaError(.fileNoSuchFile)
        }
        guard sanitizedRelativeFolderPath(item.targetFolderRelativePath) != nil else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let itemDir = itemDirectoryURL(for: item.id, in: containerURL)
        try ensureDirectory(itemDir)
        let dest = payloadURL(for: item, in: containerURL)
        let fm = FileManager.default
        if fm.fileExists(atPath: dest.path) {
            try fm.removeItem(at: dest)
        }
        var copyError: Error?
        var coordError: NSError?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(readingItemAt: payloadSourceURL, options: [], writingItemAt: dest, options: [.forReplacing], error: &coordError) { src, dst in
            do {
                try fm.copyItem(at: src, to: dst)
            } catch {
                copyError = error
            }
        }
        if let error = coordError ?? copyError {
            throw error
        }
        try appendManifestItem(item, in: containerURL)
    }

    public static func removeItems(ids: Set<String>, in containerURL: URL? = containerURL()) throws {
        guard let containerURL, !ids.isEmpty else { return }
        let fm = FileManager.default
        for id in ids {
            let dir = itemDirectoryURL(for: id, in: containerURL)
            if fm.fileExists(atPath: dir.path) {
                try? fm.removeItem(at: dir)
            }
        }
        let url = containerURL.appendingPathComponent(inboxManifestFilename)
        guard fm.fileExists(atPath: url.path) else { return }
        try coordinatedUpdateManifest(at: url) { existing in
            existing.filter { !ids.contains($0.id) }
        }
    }

    private static func appendManifestItem(_ item: LeafspanShareInboxItem, in containerURL: URL) throws {
        try ensureDirectory(containerURL)
        let url = containerURL.appendingPathComponent(inboxManifestFilename)
        try coordinatedUpdateManifest(at: url) { existing in
            if existing.contains(where: { $0.id == item.id }) {
                return existing
            }
            return existing + [item]
        }
    }

    private static func ensureDirectory(_ url: URL) throws {
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }

    private static func coordinatedRead(from url: URL) -> Data? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        var data: Data?
        var coordError: NSError?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(readingItemAt: url, options: [], error: &coordError) { readURL in
            data = try? Data(contentsOf: readURL)
        }
        return data
    }

    private static func coordinatedWrite(_ data: Data, to url: URL) throws {
        var writeError: Error?
        var coordError: NSError?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(writingItemAt: url, options: [.forReplacing], error: &coordError) { writeURL in
            do {
                try data.write(to: writeURL, options: [.atomic])
            } catch {
                writeError = error
            }
        }
        if let error = coordError ?? writeError {
            throw error
        }
    }

    private static func coordinatedUpdateManifest(
        at url: URL,
        transform: ([LeafspanShareInboxItem]) -> [LeafspanShareInboxItem]
    ) throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]

        var opError: Error?
        var coordError: NSError?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(writingItemAt: url, options: [.forReplacing], error: &coordError) { targetURL in
            do {
                let existing: [LeafspanShareInboxItem]
                if let data = try? Data(contentsOf: targetURL),
                   let decoded = try? decoder.decode([LeafspanShareInboxItem].self, from: data) {
                    existing = decoded
                } else {
                    existing = []
                }
                let updated = transform(existing)
                if updated.isEmpty {
                    if FileManager.default.fileExists(atPath: targetURL.path) {
                        try FileManager.default.removeItem(at: targetURL)
                    }
                } else {
                    let encoded = try encoder.encode(updated)
                    try encoded.write(to: targetURL, options: [.atomic])
                }
            } catch {
                opError = error
            }
        }
        if let error = coordError ?? opError {
            throw error
        }
    }
}
