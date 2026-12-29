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
    public let retryCount: Int?

    public init(
        id: String = UUID().uuidString,
        kind: LeafspanShareItemKind,
        displayName: String,
        payloadFilename: String,
        targetFolderRelativePath: String = "",
        sourceURLString: String? = nil,
        createdAt: Date = Date(),
        retryCount: Int? = nil
    ) {
        self.id = id
        self.kind = kind
        self.displayName = displayName
        self.payloadFilename = payloadFilename
        self.targetFolderRelativePath = targetFolderRelativePath
        self.sourceURLString = sourceURLString
        self.createdAt = createdAt
        self.retryCount = retryCount
    }

    func incrementingRetryCount() -> LeafspanShareInboxItem {
        LeafspanShareInboxItem(
            id: id,
            kind: kind,
            displayName: displayName,
            payloadFilename: payloadFilename,
            targetFolderRelativePath: targetFolderRelativePath,
            sourceURLString: sourceURLString,
            createdAt: createdAt,
            retryCount: (retryCount ?? 0) + 1
        )
    }
}

public enum LeafspanShareImportSharedStore {
    public static let appGroupIdentifier = LeafspanWidgetSharedStore.appGroupIdentifier
    public static let foldersSnapshotFilename = "share-folders-snapshot.json"
    public static let inboxManifestFilename = "share-inbox-manifest.json"
    public static let failedManifestFilename = "share-inbox-failed.json"
    public static let inboxDirectoryName = "ShareInbox"
    public static let failedDirectoryName = "ShareInboxFailed"
    public static let maxRetryAttempts = 3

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
        let candidate = (cleaned.isEmpty || cleaned == "." || cleaned == "..") ? fallback : cleaned
        if candidate.count <= 120 {
            return candidate
        }
        if let dotIndex = candidate.lastIndex(of: "."), dotIndex > candidate.startIndex {
            let ext = String(candidate[candidate.index(after: dotIndex)...])
            let stem = String(candidate[..<dotIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !ext.isEmpty, ext.count <= 15, !ext.contains(" "), !stem.isEmpty {
                let suffix = ".\(ext)"
                let maxStemCount = max(1, 120 - suffix.count)
                let truncatedStem = String(stem.prefix(maxStemCount)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !truncatedStem.isEmpty {
                    return truncatedStem + suffix
                }
            }
        }
        return String(candidate.prefix(120)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Sanitize a file base name and strip any trailing duplicate of `pathExtension`
    /// (case-insensitive) while preserving multi-dot prefixes such as `v1.2`.
    public static func normalizedBaseName(
        _ rawName: String,
        pathExtension: String,
        fallback: String
    ) -> String {
        let cleanExt = normalizedExtension(pathExtension)
        let sanitizedFallback = stripDuplicateExtension(
            sanitizedFilename(fallback, fallback: "item"),
            extensionName: cleanExt
        )
        let effectiveFallback = sanitizedFallback?.isEmpty == false ? sanitizedFallback! : "item"

        let sanitized = sanitizedFilename(rawName, fallback: effectiveFallback)
        guard let stripped = stripDuplicateExtension(sanitized, extensionName: cleanExt) else {
            return effectiveFallback
        }
        let trimmed = stripped.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "." || trimmed == ".." {
            return effectiveFallback
        }
        return trimmed
    }

    /// Build a `(baseName, payloadFilename)` pair for Share Extension queueing so
    /// user inputs that already end with `pathExtension` never produce `.ext.ext`.
    public static func normalizedSharePayloadNames(
        rawName: String,
        batchIndex: Int? = nil,
        pathExtension: String,
        fallback: String
    ) -> (baseName: String, payloadFilename: String) {
        let cleanExt = normalizedExtension(pathExtension)
        let singleBase = normalizedBaseName(rawName, pathExtension: cleanExt, fallback: fallback)
        let itemBaseName: String
        if let batchIndex {
            let suffixed = sanitizedFilename("\(singleBase) \(batchIndex + 1)", fallback: singleBase)
            itemBaseName = normalizedBaseName(suffixed, pathExtension: cleanExt, fallback: singleBase)
        } else {
            itemBaseName = singleBase
        }
        let payloadFilename = cleanExt.isEmpty
            ? sanitizedFilename(itemBaseName, fallback: "item")
            : sanitizedFilename("\(itemBaseName).\(cleanExt)", fallback: "item.\(cleanExt)")
        return (itemBaseName, payloadFilename)
    }

    private static func normalizedExtension(_ rawExtension: String) -> String {
        let trimmed = rawExtension.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(trimmed.drop(while: { $0 == "." }))
    }

    private static func stripDuplicateExtension(_ name: String, extensionName: String) -> String? {
        guard !extensionName.isEmpty else { return name }
        let suffix = ".\(extensionName)"
        var current = name
        while current.lowercased().hasSuffix(suffix.lowercased()) {
            let candidate = String(current.dropLast(suffix.count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if candidate.isEmpty || candidate == "." || candidate == ".." {
                return nil
            }
            current = candidate
        }
        return current
    }

    public static func sanitizedDisplayTitle(_ rawTitle: String, fallback: String) -> String {
        let cleaned = rawTitle
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\0", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? fallback : cleaned
    }

    public static func buildWebClipMarkdown(
        title: String,
        urlString: String?,
        selectedText: String?,
        clippedAt: Date = Date()
    ) -> String {
        let safeTitle = sanitizedDisplayTitle(title, fallback: "Web Clip")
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
        guard let containerURL,
              let url = try? validatedFileURL(filename: foldersSnapshotFilename, in: containerURL),
              let data = coordinatedRead(from: url, in: containerURL) else {
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(LeafspanShareFoldersSnapshot.self, from: strippingUTF8BOM(data))
    }

    public static func saveFoldersSnapshot(
        _ snapshot: LeafspanShareFoldersSnapshot,
        to containerURL: URL? = containerURL()
    ) throws {
        guard let containerURL else { return }
        try ensureSafeDirectory(containerURL)
        let url = try validatedFileURL(filename: foldersSnapshotFilename, in: containerURL)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(snapshot)
        try coordinatedWrite(data, to: url, in: containerURL)
    }

    public static func inboxDirectoryURL(in containerURL: URL) -> URL {
        containerURL.standardizedFileURL.appendingPathComponent(inboxDirectoryName, isDirectory: true)
    }

    public static func failedDirectoryURL(in containerURL: URL) -> URL {
        containerURL.standardizedFileURL.appendingPathComponent(failedDirectoryName, isDirectory: true)
    }

    public static func itemDirectoryURL(for id: String, in containerURL: URL) -> URL {
        let safeID = sanitizedFilename(id, fallback: "invalid-item")
        return inboxDirectoryURL(in: containerURL).appendingPathComponent(safeID, isDirectory: true)
    }

    private static func validatedItemID(_ rawID: String) throws -> String {
        let safe = sanitizedFilename(rawID, fallback: "")
        guard !safe.isEmpty, safe != ".", safe != ".." else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        return safe
    }

    public static func payloadURL(for item: LeafspanShareInboxItem, in containerURL: URL) -> URL {
        let safePayloadName = sanitizedFilename(item.payloadFilename, fallback: "item")
        return itemDirectoryURL(for: item.id, in: containerURL).appendingPathComponent(safePayloadName)
    }

    public static func loadInbox(from containerURL: URL? = containerURL()) -> [LeafspanShareInboxItem] {
        loadManifest(filename: inboxManifestFilename, from: containerURL)
    }

    public static func loadFailedInbox(from containerURL: URL? = containerURL()) -> [LeafspanShareInboxItem] {
        loadManifest(filename: failedManifestFilename, from: containerURL)
    }

    private static func loadManifest(filename: String, from containerURL: URL?) -> [LeafspanShareInboxItem] {
        guard let containerURL,
              let url = try? validatedFileURL(filename: filename, in: containerURL),
              let data = coordinatedRead(from: url, in: containerURL),
              case .decoded(let items) = parseManifest(data) else {
            return []
        }
        return items
    }

    public static func enqueueItem(
        _ item: LeafspanShareInboxItem,
        payloadData: Data,
        in containerURL: URL? = containerURL()
    ) throws {
        guard let containerURL else {
            throw CocoaError(.fileNoSuchFile)
        }
        _ = try validatedItemID(item.id)
        guard sanitizedRelativeFolderPath(item.targetFolderRelativePath) != nil else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        try ensureSafeDirectory(containerURL)
        let inboxDir = inboxDirectoryURL(in: containerURL)
        try ensureSafeDirectory(inboxDir)
        let itemDir = itemDirectoryURL(for: item.id, in: containerURL)
        let fm = FileManager.default
        let itemDirExisted = fm.fileExists(atPath: itemDir.path)
        try ensureSafeDirectory(itemDir)
        let dest = try validatedPayloadURL(for: item, in: containerURL)
        do {
            try coordinatedWrite(payloadData, to: dest, in: containerURL)
            try appendManifestItem(item, to: inboxManifestFilename, preserveCorrupt: true, in: containerURL)
        } catch {
            if !itemDirExisted {
                try? LeafspanCoordinatedFileIO.coordinatedRemove(at: itemDir, fileManager: fm)
            } else {
                try? LeafspanCoordinatedFileIO.coordinatedRemove(at: dest, fileManager: fm)
            }
            throw error
        }
    }

    public static func enqueueItem(
        _ item: LeafspanShareInboxItem,
        payloadSourceURL: URL,
        in containerURL: URL? = containerURL()
    ) throws {
        guard let containerURL else {
            throw CocoaError(.fileNoSuchFile)
        }
        _ = try validatedItemID(item.id)
        guard sanitizedRelativeFolderPath(item.targetFolderRelativePath) != nil else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        try ensureSafeDirectory(containerURL)
        let inboxDir = inboxDirectoryURL(in: containerURL)
        try ensureSafeDirectory(inboxDir)
        let itemDir = itemDirectoryURL(for: item.id, in: containerURL)
        let fm = FileManager.default
        let itemDirExisted = fm.fileExists(atPath: itemDir.path)
        try ensureSafeDirectory(itemDir)
        let dest = try validatedPayloadURL(for: item, in: containerURL)
        do {
            var copyError: Error?
            var coordError: NSError?
            let coordinator = NSFileCoordinator()
            coordinator.coordinate(readingItemAt: payloadSourceURL, options: [], writingItemAt: dest, options: [.forReplacing], error: &coordError) { src, dst in
                do {
                    if (try? src.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
                        throw LeafspanPathSecurityError.symlinkDetected(src.path)
                    }
                    try verifySafeFileTarget(dst, in: containerURL)
                    if fm.fileExists(atPath: dst.path) {
                        try fm.removeItem(at: dst)
                    }
                    try fm.copyItem(at: src, to: dst)
                    try verifySafeFileTarget(dst, in: containerURL)
                } catch {
                    copyError = error
                }
            }
            if let error = coordError ?? copyError {
                throw error
            }
            try appendManifestItem(item, to: inboxManifestFilename, preserveCorrupt: true, in: containerURL)
        } catch {
            if !itemDirExisted {
                try? LeafspanCoordinatedFileIO.coordinatedRemove(at: itemDir, fileManager: fm)
            } else {
                try? LeafspanCoordinatedFileIO.coordinatedRemove(at: dest, fileManager: fm)
            }
            throw error
        }
    }

    public static func removeItems(ids: Set<String>, in containerURL: URL? = containerURL()) throws {
        guard let containerURL, !ids.isEmpty else { return }
        let fm = FileManager.default
        let url = try validatedFileURL(filename: inboxManifestFilename, in: containerURL)
        if fm.fileExists(atPath: url.path) {
            try coordinatedUpdateManifest(at: url, in: containerURL, preserveCorruptOnDecodeFailure: false) { existing in
                existing.filter { !ids.contains($0.id) }
            }
        }
        for id in ids {
            let dir = itemDirectoryURL(for: id, in: containerURL)
            if fm.fileExists(atPath: dir.path),
               (try? LeafspanPathSecurity.validateContainedURL(dir, in: containerURL.standardizedFileURL, allowSymlinks: false, fileManager: fm).get()) != nil {
                try? LeafspanCoordinatedFileIO.coordinatedRemove(at: dir, fileManager: fm)
            }
        }
    }

    @discardableResult
    public static func recordFailedAttempts(
        permanentIDs: Set<String>,
        transientIDs: Set<String>,
        maxAttempts: Int = maxRetryAttempts,
        in containerURL: URL? = containerURL()
    ) throws -> (retryingIDs: Set<String>, quarantinedIDs: Set<String>) {
        guard let containerURL, !permanentIDs.isEmpty || !transientIDs.isEmpty else {
            return ([], [])
        }
        let manifestURL = try validatedFileURL(filename: inboxManifestFilename, in: containerURL)
        guard FileManager.default.fileExists(atPath: manifestURL.path) else {
            return ([], [])
        }
        let threshold = max(1, maxAttempts)
        var retryingIDs = Set<String>()
        var quarantinedItems: [LeafspanShareInboxItem] = []

        try coordinatedUpdateManifest(at: manifestURL, in: containerURL, preserveCorruptOnDecodeFailure: false) { existing in
            retryingIDs.removeAll()
            quarantinedItems.removeAll()
            var next: [LeafspanShareInboxItem] = []
            for item in existing {
                if permanentIDs.contains(item.id) {
                    quarantinedItems.append(item.incrementingRetryCount())
                    // Keep in inbox manifest until quarantine move + failed manifest write succeed.
                    next.append(item)
                } else if transientIDs.contains(item.id) {
                    let incremented = item.incrementingRetryCount()
                    if (incremented.retryCount ?? 1) >= threshold {
                        quarantinedItems.append(incremented)
                        next.append(item)
                    } else {
                        retryingIDs.insert(item.id)
                        next.append(incremented)
                    }
                } else {
                    next.append(item)
                }
            }
            return next
        }

        guard !quarantinedItems.isEmpty else {
            return (retryingIDs, [])
        }

        let (succeededIDs, quarantineError) = quarantinePayloadsAndManifest(quarantinedItems, in: containerURL)
        if !succeededIDs.isEmpty {
            try coordinatedUpdateManifest(at: manifestURL, in: containerURL, preserveCorruptOnDecodeFailure: false) { existing in
                existing.filter { !succeededIDs.contains($0.id) }
            }
        }
        if let quarantineError {
            throw quarantineError
        }
        return (retryingIDs, succeededIDs)
    }

    private static func quarantinePayloadsAndManifest(
        _ items: [LeafspanShareInboxItem],
        in containerURL: URL
    ) -> (succeededIDs: Set<String>, error: Error?) {
        let fm = FileManager.default
        let failedDir = failedDirectoryURL(in: containerURL)
        do {
            try ensureSafeDirectory(failedDir)
        } catch {
            return ([], error)
        }

        let root = containerURL.standardizedFileURL
        var succeededIDs = Set<String>()
        for item in items {
            let sourceDir = itemDirectoryURL(for: item.id, in: containerURL)
            let destDir = failedDir.appendingPathComponent(sourceDir.lastPathComponent, isDirectory: true)
            var didMovePayload = false
            do {
                if fm.fileExists(atPath: sourceDir.path),
                   (try? LeafspanPathSecurity.validateContainedURL(sourceDir, in: root, allowSymlinks: false, fileManager: fm).get()) != nil,
                   (try? LeafspanPathSecurity.validateContainedURL(destDir, in: root, allowSymlinks: false, fileManager: fm).get()) != nil {
                    if fm.fileExists(atPath: destDir.path) {
                        try LeafspanCoordinatedFileIO.coordinatedRemove(at: destDir, fileManager: fm)
                    }
                    try LeafspanCoordinatedFileIO.coordinatedMove(from: sourceDir, to: destDir, fileManager: fm)
                    didMovePayload = true
                }
                do {
                    try appendManifestItem(item, to: failedManifestFilename, preserveCorrupt: true, in: containerURL)
                } catch {
                    if didMovePayload, !fm.fileExists(atPath: sourceDir.path) {
                        try? LeafspanCoordinatedFileIO.coordinatedMove(from: destDir, to: sourceDir, fileManager: fm)
                    }
                    throw error
                }
                succeededIDs.insert(item.id)
            } catch {
                return (succeededIDs, error)
            }
        }
        return (succeededIDs, nil)
    }

    private enum ManifestDecodeResult {
        case empty
        case decoded([LeafspanShareInboxItem])
        case corrupt(Data)
    }

    private static func appendManifestItem(
        _ item: LeafspanShareInboxItem,
        to filename: String,
        preserveCorrupt: Bool,
        in containerURL: URL
    ) throws {
        try ensureSafeDirectory(containerURL)
        let url = try validatedFileURL(filename: filename, in: containerURL)
        try coordinatedUpdateManifest(at: url, in: containerURL, preserveCorruptOnDecodeFailure: preserveCorrupt) { existing in
            if existing.contains(where: { $0.id == item.id }) {
                return existing
            }
            return existing + [item]
        }
    }

    private static func parseManifest(_ data: Data) -> ManifestDecodeResult {
        let stripped = strippingUTF8BOM(data)
        let isWhitespaceOnly = stripped.allSatisfy { byte in
            byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D
        }
        guard !isWhitespaceOnly else { return .empty }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let items = try? decoder.decode([LeafspanShareInboxItem].self, from: stripped) {
            return .decoded(items)
        }
        return .corrupt(data)
    }

    private static func strippingUTF8BOM(_ data: Data) -> Data {
        let bom: [UInt8] = [0xEF, 0xBB, 0xBF]
        guard data.starts(with: bom) else { return data }
        return Data(data.dropFirst(3))
    }

    private static func ensureSafeDirectory(_ url: URL) throws {
        let fm = FileManager.default
        let std = url.standardizedFileURL
        if let attrs = try? fm.attributesOfItem(atPath: std.path),
           let type = attrs[.type] as? FileAttributeType,
           type == .typeSymbolicLink {
            throw LeafspanPathSecurityError.symlinkDetected(std.path)
        }
        try fm.createDirectory(at: std, withIntermediateDirectories: true)
    }

    private static func validatedFileURL(filename: String, in containerURL: URL) throws -> URL {
        let fm = FileManager.default
        let stdContainer = containerURL.standardizedFileURL
        if let attrs = try? fm.attributesOfItem(atPath: stdContainer.path),
           let type = attrs[.type] as? FileAttributeType,
           type == .typeSymbolicLink {
            throw LeafspanPathSecurityError.symlinkDetected(stdContainer.path)
        }
        let candidate = stdContainer.appendingPathComponent(filename, isDirectory: false)
        let validated = try LeafspanPathSecurity.validateContainedURL(
            candidate,
            in: stdContainer,
            allowSymlinks: false,
            fileManager: fm
        ).get()
        try verifyNotDirectory(at: validated, fileManager: fm)
        return validated
    }

    private static func validatedPayloadURL(for item: LeafspanShareInboxItem, in containerURL: URL) throws -> URL {
        let fm = FileManager.default
        let candidate = payloadURL(for: item, in: containerURL)
        let validated = try LeafspanPathSecurity.validateContainedURL(
            candidate,
            in: containerURL.standardizedFileURL,
            allowSymlinks: false,
            fileManager: fm
        ).get()
        try verifyNotDirectory(at: validated, fileManager: fm)
        return validated
    }

    private static func verifySafeFileTarget(_ url: URL, in containerURL: URL) throws {
        let fm = FileManager.default
        _ = try LeafspanPathSecurity.validateContainedURL(
            url,
            in: containerURL.standardizedFileURL,
            allowSymlinks: false,
            fileManager: fm
        ).get()
        try verifyNotDirectory(at: url, fileManager: fm)
    }

    private static func verifyNotDirectory(at url: URL, fileManager: FileManager) throws {
        var isDir: ObjCBool = false
        if fileManager.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
            throw CocoaError(.fileReadNoPermission)
        }
    }

    private static func preserveCorruptManifest(_ rawData: Data, sourceURL: URL, in containerURL: URL) throws {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stem = sourceURL.deletingPathExtension().lastPathComponent
        let baseName = "\(stem).corrupt-\(formatter.string(from: Date()))"
        let backupURL = LeafspanWorkspacePathUtilities.uniqueDestinationURL(
            directory: containerURL.standardizedFileURL,
            baseName: baseName,
            pathExtension: "json"
        )
        try verifySafeFileTarget(backupURL, in: containerURL)
        try rawData.write(to: backupURL, options: .atomic)
    }

    private static func coordinatedRead(from url: URL, in containerURL: URL) -> Data? {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue else { return nil }
        var data: Data?
        var coordError: NSError?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(readingItemAt: url, options: [], error: &coordError) { readURL in
            guard (try? verifySafeFileTarget(readURL, in: containerURL)) != nil,
                  let values = try? readURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  values.isSymbolicLink != true,
                  values.isRegularFile == true else {
                return
            }
            data = try? Data(contentsOf: readURL)
        }
        return coordError == nil ? data : nil
    }

    private static func coordinatedWrite(_ data: Data, to url: URL, in containerURL: URL) throws {
        var writeError: Error?
        var coordError: NSError?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(writingItemAt: url, options: [.forReplacing], error: &coordError) { writeURL in
            do {
                try verifySafeFileTarget(writeURL, in: containerURL)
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
        in containerURL: URL,
        preserveCorruptOnDecodeFailure: Bool,
        transform: ([LeafspanShareInboxItem]) -> [LeafspanShareInboxItem]
    ) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]

        var opError: Error?
        var coordError: NSError?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(writingItemAt: url, options: .forMerging, error: &coordError) { targetURL in
            do {
                try verifySafeFileTarget(targetURL, in: containerURL)
                let existing: [LeafspanShareInboxItem]
                if FileManager.default.fileExists(atPath: targetURL.path) {
                    let raw = try Data(contentsOf: targetURL)
                    switch parseManifest(raw) {
                    case .empty:
                        existing = []
                    case .decoded(let decoded):
                        existing = decoded
                    case .corrupt(let corruptRaw):
                        if preserveCorruptOnDecodeFailure {
                            try preserveCorruptManifest(corruptRaw, sourceURL: targetURL, in: containerURL)
                            existing = []
                        } else {
                            throw CocoaError(.fileReadCorruptFile)
                        }
                    }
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
