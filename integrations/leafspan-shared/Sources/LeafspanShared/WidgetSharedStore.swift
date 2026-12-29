import Foundation

public enum LeafspanDeepLinkAction: Equatable, Sendable {
    case quickCapture
    case voiceCapture
    case shortNotes
    case openDocument(relativePath: String)
}

public enum LeafspanDeepLink {
    public static let scheme = "leafspan"

    public static var quickCaptureURL: URL {
        URL(string: "\(scheme)://quick-capture")!
    }

    public static var voiceCaptureURL: URL {
        URL(string: "\(scheme)://voice-capture")!
    }

    public static var shortNotesURL: URL {
        URL(string: "\(scheme)://short-notes")!
    }

    public static func openDocumentURL(relativePath: String) -> URL {
        guard let safePath = sanitizedRelativePath(relativePath) else {
            return shortNotesURL
        }
        var components = URLComponents()
        components.scheme = scheme
        components.host = "open"
        components.queryItems = [URLQueryItem(name: "path", value: safePath)]
        return components.url ?? shortNotesURL
    }

    public static func parse(_ url: URL) -> LeafspanDeepLinkAction? {
        guard url.scheme?.lowercased() == scheme else { return nil }
        let host = (url.host ?? "").lowercased()
        switch host {
        case "quick-capture":
            return .quickCapture
        case "voice-capture":
            return .voiceCapture
        case "short-notes":
            return .shortNotes
        case "open":
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            if let rawPath = components?.queryItems?.first(where: { $0.name == "path" })?.value,
               let safePath = sanitizedRelativePath(rawPath) {
                return .openDocument(relativePath: safePath)
            }
            return nil
        default:
            return nil
        }
    }

    private static func sanitizedRelativePath(_ rawPath: String) -> String? {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains("\0"),
              !trimmed.hasPrefix("/"),
              !trimmed.hasPrefix("\\") else {
            return nil
        }
        let normalized = trimmed.replacingOccurrences(of: "\\", with: "/")
        let segments = normalized.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard !segments.isEmpty,
              !segments.contains("."),
              !segments.contains("..") else {
            return nil
        }
        return segments.joined(separator: "/")
    }
}

public struct LeafspanWidgetShortNoteItem: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let relativePath: String
    public let title: String
    public let preview: String
    public let tags: [String]
    public let isPinned: Bool
    public let createdAt: Date
    public let modifiedAt: Date

    public init(
        id: String,
        relativePath: String,
        title: String,
        preview: String,
        tags: [String],
        isPinned: Bool,
        createdAt: Date,
        modifiedAt: Date
    ) {
        self.id = id
        self.relativePath = relativePath
        self.title = title
        self.preview = preview
        self.tags = tags
        self.isPinned = isPinned
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
    }

    public init(from note: LeafspanShortNote) {
        self.id = note.id
        self.relativePath = note.relativePath
        self.title = note.title
        self.preview = note.previewText
        self.tags = note.tags
        self.isPinned = note.isPinned
        self.createdAt = note.createdAt
        self.modifiedAt = note.modifiedAt
    }
}

public struct LeafspanWidgetSnapshot: Codable, Hashable, Sendable {
    public let updatedAt: Date
    public let workspaceName: String
    public let items: [LeafspanWidgetShortNoteItem]

    public init(updatedAt: Date = Date(), workspaceName: String, items: [LeafspanWidgetShortNoteItem]) {
        self.updatedAt = updatedAt
        self.workspaceName = workspaceName
        self.items = items
    }

    public func filtered(source: String, tag: String?, limit: Int) -> [LeafspanWidgetShortNoteItem] {
        var result = items
        if source == "pinned" {
            // Respect explicit pinned-only widget selection; never leak unpinned notes on empty state.
            result = result.filter(\.isPinned)
        } else if source == "tag", let tag, !tag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let needle = tag.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            result = result.filter { item in
                item.tags.contains { $0.lowercased() == needle }
            }
        }
        return Array(result.prefix(max(1, limit)))
    }
}

public struct LeafspanWidgetOutboxEntry: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let body: String
    public let tags: [String]
    public let createdAt: Date
    public let source: String
    public let retryCount: Int?

    public init(
        id: String = UUID().uuidString,
        body: String,
        tags: [String] = [],
        createdAt: Date = Date(),
        source: String = "widget",
        retryCount: Int? = nil
    ) {
        self.id = id
        self.body = body
        self.tags = tags
        self.createdAt = createdAt
        self.source = source
        self.retryCount = retryCount
    }

    func incrementingRetryCount() -> LeafspanWidgetOutboxEntry {
        LeafspanWidgetOutboxEntry(
            id: id,
            body: body,
            tags: tags,
            createdAt: createdAt,
            source: source,
            retryCount: (retryCount ?? 0) + 1
        )
    }
}

public enum LeafspanWidgetSharedStore {
    public static let appGroupIdentifier = "group.com.moretea.pks.notes"
    public static let snapshotFilename = "short-notes-snapshot.json"
    public static let outboxFilename = "short-notes-outbox.json"
    public static let maxOutboxRetryAttempts = 3

    public static func containerURL(fileManager: FileManager = .default) -> URL? {
        fileManager.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier)
    }

    public static func loadSnapshot(from containerURL: URL? = containerURL()) -> LeafspanWidgetSnapshot? {
        guard let containerURL,
              let url = try? validatedFileURL(filename: snapshotFilename, in: containerURL),
              let data = coordinatedRead(from: url, in: containerURL) else {
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(LeafspanWidgetSnapshot.self, from: strippingUTF8BOM(data))
    }

    public static func saveSnapshot(_ snapshot: LeafspanWidgetSnapshot, to containerURL: URL? = containerURL()) throws {
        guard let containerURL else { return }
        try ensureSafeContainerDirectory(containerURL)
        let url = try validatedFileURL(filename: snapshotFilename, in: containerURL)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(snapshot)
        try coordinatedWrite(data, to: url, in: containerURL)
    }

    public static func loadOutbox(from containerURL: URL? = containerURL()) -> [LeafspanWidgetOutboxEntry] {
        guard let containerURL,
              let url = try? validatedFileURL(filename: outboxFilename, in: containerURL),
              let data = coordinatedRead(from: url, in: containerURL) else {
            return []
        }
        guard case .decoded(let entries) = parseOutbox(data) else { return [] }
        return entries
    }

    public static func loadOutboxOrThrow(from containerURL: URL? = containerURL()) throws -> [LeafspanWidgetOutboxEntry] {
        guard let containerURL else { return [] }
        let url = try validatedFileURL(filename: outboxFilename, in: containerURL)
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        guard let data = coordinatedRead(from: url, in: containerURL) else {
            throw CocoaError(.fileReadUnknown)
        }
        switch parseOutbox(data) {
        case .empty:
            return []
        case .decoded(let entries):
            return entries
        case .corrupt(let rawData):
            try? preserveCorruptOutbox(rawData, in: containerURL)
            throw CocoaError(.fileReadCorruptFile)
        }
    }

    public static func appendOutbox(_ entry: LeafspanWidgetOutboxEntry, to containerURL: URL? = containerURL()) throws {
        guard let containerURL else { return }
        try ensureSafeContainerDirectory(containerURL)
        let url = try validatedFileURL(filename: outboxFilename, in: containerURL)
        try coordinatedUpdate(at: url, in: containerURL) { existingData in
            var entries: [LeafspanWidgetOutboxEntry] = []
            if let existingData {
                switch parseOutbox(existingData) {
                case .empty:
                    break
                case .decoded(let decoded):
                    entries = decoded
                case .corrupt(let rawData):
                    try preserveCorruptOutbox(rawData, in: containerURL)
                }
            }
            if !entries.contains(where: { $0.id == entry.id }) {
                entries.append(entry)
            }
            return try encodeOutbox(entries)
        }
    }

    public static func removeOutboxEntries(ids: Set<String>, in containerURL: URL? = containerURL()) throws {
        guard let containerURL, !ids.isEmpty else { return }
        let url = try validatedFileURL(filename: outboxFilename, in: containerURL)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try coordinatedUpdate(at: url, in: containerURL) { existingData in
            guard let existingData else { return nil }
            switch parseOutbox(existingData) {
            case .empty:
                return nil
            case .decoded(let entries):
                let remaining = entries.filter { !ids.contains($0.id) }
                return remaining.isEmpty ? nil : try encodeOutbox(remaining)
            case .corrupt:
                throw CocoaError(.fileReadCorruptFile)
            }
        }
    }

    @discardableResult
    public static func recordOutboxRetries(
        ids: Set<String>,
        maxAttempts: Int = maxOutboxRetryAttempts,
        in containerURL: URL? = containerURL()
    ) throws -> (retryingIDs: Set<String>, droppedIDs: Set<String>) {
        guard let containerURL, !ids.isEmpty else { return ([], []) }
        let url = try validatedFileURL(filename: outboxFilename, in: containerURL)
        guard FileManager.default.fileExists(atPath: url.path) else { return ([], []) }
        let threshold = max(1, maxAttempts)
        var retryingIDs = Set<String>()
        var droppedIDs = Set<String>()
        try coordinatedUpdate(at: url, in: containerURL) { existingData in
            guard let existingData else { return nil }
            switch parseOutbox(existingData) {
            case .empty:
                return nil
            case .decoded(let entries):
                retryingIDs.removeAll()
                droppedIDs.removeAll()
                var remaining: [LeafspanWidgetOutboxEntry] = []
                for entry in entries {
                    guard ids.contains(entry.id) else {
                        remaining.append(entry)
                        continue
                    }
                    let next = entry.incrementingRetryCount()
                    if (next.retryCount ?? 1) >= threshold {
                        droppedIDs.insert(entry.id)
                    } else {
                        retryingIDs.insert(entry.id)
                        remaining.append(next)
                    }
                }
                return remaining.isEmpty ? nil : try encodeOutbox(remaining)
            case .corrupt:
                throw CocoaError(.fileReadCorruptFile)
            }
        }
        return (retryingIDs, droppedIDs)
    }

    public static func clearOutbox(in containerURL: URL? = containerURL()) throws {
        guard let containerURL else { return }
        let url = try validatedFileURL(filename: outboxFilename, in: containerURL)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        var coordinatorError: NSError?
        var removeError: Error?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(writingItemAt: url, options: .forDeleting, error: &coordinatorError) { coordinatedURL in
            do {
                try verifySafeFileTarget(coordinatedURL, in: containerURL)
                if FileManager.default.fileExists(atPath: coordinatedURL.path) {
                    try FileManager.default.removeItem(at: coordinatedURL)
                }
            } catch {
                removeError = error
            }
        }
        if let coordinatorError { throw coordinatorError }
        if let removeError { throw removeError }
    }

    private enum OutboxDecodeResult {
        case empty
        case decoded([LeafspanWidgetOutboxEntry])
        case corrupt(Data)
    }

    private static func parseOutbox(_ data: Data) -> OutboxDecodeResult {
        let stripped = strippingUTF8BOM(data)
        let isWhitespaceOnly = stripped.allSatisfy { byte in
            byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D
        }
        guard !isWhitespaceOnly else { return .empty }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let entries = try? decoder.decode([LeafspanWidgetOutboxEntry].self, from: stripped) {
            return .decoded(entries)
        }
        return .corrupt(data)
    }

    private static func encodeOutbox(_ entries: [LeafspanWidgetOutboxEntry]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(entries)
    }

    private static func strippingUTF8BOM(_ data: Data) -> Data {
        let bom: [UInt8] = [0xEF, 0xBB, 0xBF]
        guard data.starts(with: bom) else { return data }
        return Data(data.dropFirst(3))
    }

    private static func ensureSafeContainerDirectory(_ containerURL: URL) throws {
        let fm = FileManager.default
        let std = containerURL.standardizedFileURL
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

    private static func preserveCorruptOutbox(_ rawData: Data, in containerURL: URL) throws {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let baseName = "short-notes-outbox.corrupt-\(formatter.string(from: Date()))"
        let backupURL = LeafspanWorkspacePathUtilities.uniqueDestinationURL(
            directory: containerURL.standardizedFileURL,
            baseName: baseName,
            pathExtension: "json"
        )
        try coordinatedWrite(rawData, to: backupURL, in: containerURL)
    }

    private static func coordinatedRead(from url: URL, in containerURL: URL) -> Data? {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue else { return nil }
        var coordinatorError: NSError?
        var data: Data?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(readingItemAt: url, options: [], error: &coordinatorError) { coordinatedURL in
            guard (try? verifySafeFileTarget(coordinatedURL, in: containerURL)) != nil,
                  let values = try? coordinatedURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  values.isSymbolicLink != true,
                  values.isRegularFile == true else {
                return
            }
            data = try? Data(contentsOf: coordinatedURL)
        }
        return coordinatorError == nil ? data : nil
    }

    private static func coordinatedWrite(_ data: Data, to url: URL, in containerURL: URL) throws {
        var coordinatorError: NSError?
        var writeError: Error?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(writingItemAt: url, options: .forReplacing, error: &coordinatorError) { coordinatedURL in
            do {
                try verifySafeFileTarget(coordinatedURL, in: containerURL)
                try data.write(to: coordinatedURL, options: .atomic)
            } catch {
                writeError = error
            }
        }
        if let coordinatorError { throw coordinatorError }
        if let writeError { throw writeError }
    }

    private static func coordinatedUpdate(at url: URL, in containerURL: URL, transform: (Data?) throws -> Data?) throws {
        var coordinatorError: NSError?
        var updateError: Error?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(writingItemAt: url, options: .forMerging, error: &coordinatorError) { coordinatedURL in
            do {
                try verifySafeFileTarget(coordinatedURL, in: containerURL)
                let existing = FileManager.default.fileExists(atPath: coordinatedURL.path)
                    ? try Data(contentsOf: coordinatedURL)
                    : nil
                if let next = try transform(existing) {
                    try next.write(to: coordinatedURL, options: .atomic)
                } else if FileManager.default.fileExists(atPath: coordinatedURL.path) {
                    try FileManager.default.removeItem(at: coordinatedURL)
                }
            } catch {
                updateError = error
            }
        }
        if let coordinatorError { throw coordinatorError }
        if let updateError { throw updateError }
    }
}
