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
        var components = URLComponents()
        components.scheme = scheme
        components.host = "open"
        components.queryItems = [URLQueryItem(name: "path", value: relativePath)]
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
            if let path = components?.queryItems?.first(where: { $0.name == "path" })?.value,
               !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return .openDocument(relativePath: path)
            }
            return nil
        default:
            return nil
        }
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
            let pinned = result.filter(\.isPinned)
            result = pinned.isEmpty ? result : pinned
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

    public init(
        id: String = UUID().uuidString,
        body: String,
        tags: [String] = [],
        createdAt: Date = Date(),
        source: String = "widget"
    ) {
        self.id = id
        self.body = body
        self.tags = tags
        self.createdAt = createdAt
        self.source = source
    }
}

public enum LeafspanWidgetSharedStore {
    public static let appGroupIdentifier = "group.com.moretea.pks.notes"
    public static let snapshotFilename = "short-notes-snapshot.json"
    public static let outboxFilename = "short-notes-outbox.json"

    public static func containerURL(fileManager: FileManager = .default) -> URL? {
        fileManager.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier)
    }

    public static func loadSnapshot(from containerURL: URL? = containerURL()) -> LeafspanWidgetSnapshot? {
        guard let containerURL else { return nil }
        let url = containerURL.appendingPathComponent(snapshotFilename)
        guard let data = coordinatedRead(from: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(LeafspanWidgetSnapshot.self, from: data)
    }

    public static func saveSnapshot(_ snapshot: LeafspanWidgetSnapshot, to containerURL: URL? = containerURL()) throws {
        guard let containerURL else { return }
        try FileManager.default.createDirectory(at: containerURL, withIntermediateDirectories: true)
        let url = containerURL.appendingPathComponent(snapshotFilename)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(snapshot)
        try coordinatedWrite(data, to: url)
    }

    public static func loadOutbox(from containerURL: URL? = containerURL()) -> [LeafspanWidgetOutboxEntry] {
        guard let containerURL else { return [] }
        let url = containerURL.appendingPathComponent(outboxFilename)
        guard let data = coordinatedRead(from: url) else { return [] }
        return decodeOutbox(data)
    }

    public static func appendOutbox(_ entry: LeafspanWidgetOutboxEntry, to containerURL: URL? = containerURL()) throws {
        guard let containerURL else { return }
        try FileManager.default.createDirectory(at: containerURL, withIntermediateDirectories: true)
        let url = containerURL.appendingPathComponent(outboxFilename)
        try coordinatedUpdate(at: url) { existingData in
            var entries = existingData.map(decodeOutbox) ?? []
            entries.append(entry)
            return try encodeOutbox(entries)
        }
    }

    public static func removeOutboxEntries(ids: Set<String>, in containerURL: URL? = containerURL()) throws {
        guard let containerURL, !ids.isEmpty else { return }
        let url = containerURL.appendingPathComponent(outboxFilename)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try coordinatedUpdate(at: url) { existingData in
            let entries = existingData.map(decodeOutbox) ?? []
            let remaining = entries.filter { !ids.contains($0.id) }
            if remaining.isEmpty {
                return nil
            }
            return try encodeOutbox(remaining)
        }
    }

    public static func clearOutbox(in containerURL: URL? = containerURL()) throws {
        guard let containerURL else { return }
        let url = containerURL.appendingPathComponent(outboxFilename)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        var coordinatorError: NSError?
        var removeError: Error?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(writingItemAt: url, options: .forDeleting, error: &coordinatorError) { coordinatedURL in
            do {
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

    private static func decodeOutbox(_ data: Data) -> [LeafspanWidgetOutboxEntry] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([LeafspanWidgetOutboxEntry].self, from: data)) ?? []
    }

    private static func encodeOutbox(_ entries: [LeafspanWidgetOutboxEntry]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(entries)
    }

    private static func coordinatedRead(from url: URL) -> Data? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        var coordinatorError: NSError?
        var data: Data?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(readingItemAt: url, options: [], error: &coordinatorError) { coordinatedURL in
            data = try? Data(contentsOf: coordinatedURL)
        }
        return coordinatorError == nil ? data : nil
    }

    private static func coordinatedWrite(_ data: Data, to url: URL) throws {
        var coordinatorError: NSError?
        var writeError: Error?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(writingItemAt: url, options: .forReplacing, error: &coordinatorError) { coordinatedURL in
            do {
                try data.write(to: coordinatedURL, options: .atomic)
            } catch {
                writeError = error
            }
        }
        if let coordinatorError { throw coordinatorError }
        if let writeError { throw writeError }
    }

    private static func coordinatedUpdate(at url: URL, transform: (Data?) throws -> Data?) throws {
        var coordinatorError: NSError?
        var updateError: Error?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(writingItemAt: url, options: .forMerging, error: &coordinatorError) { coordinatedURL in
            do {
                let existing = try? Data(contentsOf: coordinatedURL)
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
