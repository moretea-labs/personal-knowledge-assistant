import Darwin
import Foundation
import LeafspanShared

struct AnonymousDraftSummary: Identifiable, Equatable {
    let id: UUID
    let title: String
    let modifiedAt: Date
}

/// Plain-Markdown crash recovery outside the user's workspace.
struct AnonymousDraftStore {
    private struct Metadata: Codable {
        let displayName: String
    }

    private final class GenerationState: @unchecked Sendable {
        let lock = NSLock()
        var generations: [UUID: UInt64] = [:]

        func currentGeneration(for id: UUID) -> UInt64 {
            lock.lock()
            defer { lock.unlock() }
            return generations[id, default: 0]
        }
    }

    private let directory: URL
    private let state = GenerationState()

    init(directory: URL? = nil) {
        if let directory {
            self.directory = directory
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            let bundle = Bundle.main.bundleIdentifier ?? "Leafspan"
            self.directory = support.appendingPathComponent(bundle, isDirectory: true)
                .appendingPathComponent("Drafts", isDirectory: true)
        }
    }

    func currentGeneration(for id: UUID) -> UInt64 {
        state.currentGeneration(for: id)
    }

    @discardableResult
    func save(_ markdown: String, id: UUID, expectedGeneration: UInt64? = nil) throws -> Bool {
        state.lock.lock()
        defer { state.lock.unlock() }
        if let expectedGeneration, state.generations[id, default: 0] != expectedGeneration {
            return false
        }
        guard Self.hasContent(markdown) else {
            try removeLocked(id)
            return true
        }
        if Self.isSymbolicLink(at: directory) {
            throw CocoaError(.fileWriteNoPermission)
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = url(for: id)
        if Self.isSymbolicLink(at: file) {
            throw CocoaError(.fileWriteNoPermission)
        }
        try LeafspanCoordinatedFileIO.coordinatedWrite(Data(markdown.utf8), to: file)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        return true
    }

    func load(_ id: UUID) throws -> String {
        state.lock.lock()
        defer { state.lock.unlock() }
        let file = url(for: id)
        guard Self.isReadableRegularFile(at: file) else {
            throw FileManager.default.fileExists(atPath: file.path) || Self.isSymbolicLink(at: file)
                ? CocoaError(.fileReadNoPermission)
                : CocoaError(.fileReadNoSuchFile)
        }
        let data = try LeafspanCoordinatedFileIO.coordinatedRead(from: file)
        guard let content = String(data: data, encoding: .utf8) else {
            throw CocoaError(.fileReadInapplicableStringEncoding)
        }
        return content
    }

    func remove(_ id: UUID) throws {
        state.lock.lock()
        defer { state.lock.unlock() }
        try removeLocked(id)
    }

    private func removeLocked(_ id: UUID) throws {
        state.generations[id, default: 0] &+= 1
        for file in [url(for: id), metadataURL(for: id)] {
            guard FileManager.default.fileExists(atPath: file.path) else { continue }
            try LeafspanCoordinatedFileIO.coordinatedRemove(at: file)
        }
    }

    func displayNameOverride(for id: UUID) -> String? {
        state.lock.lock()
        defer { state.lock.unlock() }
        return displayNameOverrideLocked(for: id)
    }

    private func displayNameOverrideLocked(for id: UUID) -> String? {
        let metadataFile = metadataURL(for: id)
        guard Self.isReadableRegularFile(at: metadataFile),
              let data = try? LeafspanCoordinatedFileIO.coordinatedRead(from: metadataFile),
              let metadata = try? JSONDecoder().decode(Metadata.self, from: data) else { return nil }
        let name = metadata.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    @discardableResult
    func rename(_ id: UUID, to enteredName: String) throws -> String {
        guard let name = Self.normalizedDisplayName(enteredName) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        state.lock.lock()
        defer { state.lock.unlock() }
        if Self.isSymbolicLink(at: directory) {
            throw CocoaError(.fileWriteNoPermission)
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(Metadata(displayName: name))
        let file = metadataURL(for: id)
        if Self.isSymbolicLink(at: file) {
            throw CocoaError(.fileWriteNoPermission)
        }
        try LeafspanCoordinatedFileIO.coordinatedWrite(data, to: file)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        return name
    }

    func summaries() -> [AnonymousDraftSummary] {
        state.lock.lock()
        defer { state.lock.unlock() }
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]
        ) else { return [] }
        return urls.compactMap { file in
            guard file.pathExtension.lowercased() == "md",
                  let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent),
                  Self.isReadableRegularFile(at: file),
                  let data = try? LeafspanCoordinatedFileIO.coordinatedRead(from: file),
                  let content = String(data: data, encoding: .utf8),
                  Self.hasContent(content) else { return nil }
            let modifiedAt = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                ?? .distantPast
            return AnonymousDraftSummary(
                id: id,
                title: displayNameOverrideLocked(for: id) ?? Self.title(from: content),
                modifiedAt: modifiedAt
            )
        }.sorted { $0.modifiedAt > $1.modifiedAt }
    }

    private static func isSymbolicLink(at url: URL) -> Bool {
        var info = Darwin.stat()
        guard url.standardizedFileURL.path.withCString({ Darwin.lstat($0, &info) }) == 0 else {
            return false
        }
        return (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFLNK)
    }

    private static func isReadableRegularFile(at url: URL) -> Bool {
        let target = url.standardizedFileURL
        var info = Darwin.stat()
        guard target.path.withCString({ Darwin.lstat($0, &info) }) == 0,
              (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
              (info.st_flags & UInt32(SF_DATALESS)) == 0,
              !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: target) else {
            return false
        }
        return true
    }

    static func hasContent(_ markdown: String) -> Bool {
        let trimmed = markdown.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.contains { $0 != "#" && !$0.isWhitespace }
    }

    static func normalizedDisplayName(_ enteredName: String) -> String? {
        let trimmed = enteredName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != ".", trimmed != "..", !trimmed.hasPrefix("."),
              !trimmed.contains("/"), !trimmed.contains("\\"), !trimmed.contains(":"),
              !trimmed.contains("\0") else { return nil }
        let base = trimmed.lowercased().hasSuffix(".md") ? String(trimmed.dropLast(3)) : trimmed
        let normalized = base.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty, normalized.count <= 120 else { return nil }
        return normalized
    }

    static func title(from markdown: String) -> String {
        guard let firstLine = markdown.split(whereSeparator: \.isNewline).first else { return "Untitled" }
        let line = String(firstLine).trimmingCharacters(in: .whitespacesAndNewlines)
        let hashes = line.prefix { $0 == "#" }.count
        if (1...6).contains(hashes) {
            let heading = line.dropFirst(hashes).trimmingCharacters(in: .whitespacesAndNewlines)
            if !heading.isEmpty { return String(heading.prefix(80)) }
        }
        let hasVisibleTitleText = line.contains { $0 != "#" && !$0.isWhitespace }
        return hasVisibleTitleText ? String(line.prefix(80)) : "Untitled Draft"
    }

    private func url(for id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString.lowercased()).appendingPathExtension("md")
    }

    private func metadataURL(for id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString.lowercased()).appendingPathExtension("json")
    }
}
