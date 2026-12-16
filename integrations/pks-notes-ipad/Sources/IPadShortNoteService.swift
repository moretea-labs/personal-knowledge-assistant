import Foundation
import LeafspanShared
#if canImport(WidgetKit)
import WidgetKit
#endif

extension Notification.Name {
    static let leafspanDeepLink = Notification.Name("leafspan.deepLink")
}

enum IPadShortNoteService {
    private static let widgetSyncLock = NSLock()
    private static var lastWidgetSyncSignature: String = ""
    static func collectAndSyncInBackground(
        from markdownDocuments: [LeafspanDocument],
        workspaceRoot: URL
    ) async -> (documents: [LeafspanDocument], notes: [LeafspanShortNote]) {
        let workspaceName = workspaceRoot.lastPathComponent
        return await Task.detached(priority: .utility) {
            let result = collectShortNotes(from: markdownDocuments, workspaceRoot: workspaceRoot)
            syncWidgetSnapshot(shortNotes: result.notes, workspaceName: workspaceName)
            return result
        }.value
    }

    static func drainWidgetOutboxInBackground(workspaceRoot: URL) async -> Int {
        await Task.detached(priority: .utility) { drainWidgetOutbox(workspaceRoot: workspaceRoot) }.value
    }

    static func collectShortNotes(
        from markdownDocuments: [LeafspanDocument],
        workspaceRoot: URL?
    ) -> (documents: [LeafspanDocument], notes: [LeafspanShortNote]) {
        guard let root = workspaceRoot else { return ([], []) }
        let rootPath = root.standardizedFileURL.path
        var matchedDocs: [LeafspanDocument] = []
        var parsedNotes: [LeafspanShortNote] = []

        for doc in markdownDocuments {
            let relPath = relativePath(for: doc.url, rootPath: rootPath)
            let isInFolder = LeafspanShortNoteParser.isInShortNotesFolder(relativePath: relPath)
            guard let content = readTextIfShortNoteCandidate(url: doc.url, isInShortNotesFolder: isInFolder),
                  let note = LeafspanShortNoteParser.parse(
                    markdown: content,
                    relativePath: relPath,
                    modifiedAt: doc.modifiedAt ?? Date()
                  ) else {
                continue
            }
            matchedDocs.append(doc)
            parsedNotes.append(note)
        }

        let sortedIndices = parsedNotes.indices.sorted { lhs, rhs in
            let l = parsedNotes[lhs]
            let r = parsedNotes[rhs]
            if l.isPinned != r.isPinned { return l.isPinned && !r.isPinned }
            if l.createdAt != r.createdAt { return l.createdAt > r.createdAt }
            return l.modifiedAt > r.modifiedAt
        }

        return (
            sortedIndices.map { matchedDocs[$0] },
            sortedIndices.map { parsedNotes[$0] }
        )
    }

    static func createShortNote(
        body: String,
        tags: [String],
        isPinned: Bool = false,
        source: String? = nil,
        workspaceRoot: URL
    ) throws -> URL {
        let folder = workspaceRoot.appendingPathComponent(LeafspanShortNoteParser.folderName, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let now = Date()
        let baseName = LeafspanShortNoteParser.defaultFilename(for: now)
            .replacingOccurrences(of: ".md", with: "")
        let destination = LeafspanWorkspacePathUtilities.uniqueDestinationURL(
            directory: folder,
            baseName: baseName,
            pathExtension: "md"
        )
        let markdown = LeafspanShortNoteParser.renderMarkdown(
            body: body,
            tags: tags,
            createdAt: now,
            isPinned: isPinned,
            source: source
        )
        try LeafspanCoordinatedFileIO.coordinatedWrite(Data(markdown.utf8), to: destination)
        return destination
    }

    static func createQuickCaptureDocument(
        body: String,
        title: String,
        tags: [String],
        targetDirectory: URL,
        workspaceRoot: URL?,
        source: String?
    ) throws -> (url: URL, isShortNote: Bool) {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedTitle.isEmpty {
            let cleanedTags = tags
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .map { $0.hasPrefix("#") ? $0 : "#\($0)" }
            let tagsLine = cleanedTags.isEmpty ? "" : cleanedTags.joined(separator: " ") + "\n\n"
            let safeBase = LeafspanWorkspacePathUtilities.sanitizedPathComponent(
                trimmedTitle,
                fallback: String(localized: "Quick Capture")
            )
            let destination = LeafspanWorkspacePathUtilities.uniqueDestinationURL(
                directory: targetDirectory,
                baseName: safeBase,
                pathExtension: "md"
            )
            let content = "# \(safeBase)\n\n\(tagsLine)\(body)\n"
            try LeafspanCoordinatedFileIO.coordinatedWrite(Data(content.utf8), to: destination)
            return (destination, false)
        } else {
            let destination = try createShortNote(
                body: body,
                tags: tags,
                isPinned: false,
                source: source ?? "quick-capture",
                workspaceRoot: workspaceRoot ?? targetDirectory
            )
            return (destination, true)
        }
    }

    static func createQuickCaptureDocumentAsync(
        body: String,
        title: String,
        tags: [String],
        targetDirectory: URL,
        workspaceRoot: URL?,
        source: String?
    ) async throws -> (url: URL, isShortNote: Bool) {
        try await Task.detached(priority: .userInitiated) {
            try createQuickCaptureDocument(
                body: body,
                title: title,
                tags: tags,
                targetDirectory: targetDirectory,
                workspaceRoot: workspaceRoot,
                source: source
            )
        }.value
    }

    static func togglePin(at url: URL) throws -> Bool {
        let data = try LeafspanCoordinatedFileIO.coordinatedRead(from: url)
        let current = String(decoding: data, as: UTF8.self)
        let wasPinned = LeafspanShortNoteParser.parse(markdown: current, relativePath: url.lastPathComponent)?.isPinned ?? false
        let nextPinned = !wasPinned
        let updated = LeafspanShortNoteParser.updatingPinned(in: current, isPinned: nextPinned)
        try LeafspanCoordinatedFileIO.coordinatedWrite(Data(updated.utf8), to: url)
        return nextPinned
    }

    static func promoteToLongNote(at url: URL, workspaceRoot: URL) throws -> URL {
        let data = try LeafspanCoordinatedFileIO.coordinatedRead(from: url)
        let current = String(decoding: data, as: UTF8.self)
        let parsed = LeafspanShortNoteParser.parse(markdown: current, relativePath: url.lastPathComponent)
        let fallbackTitle = parsed?.title ?? url.deletingPathExtension().lastPathComponent
        let promoted = LeafspanShortNoteParser.promoteToLongNoteMarkdown(current, fallbackTitle: fallbackTitle)

        let safeBase = LeafspanWorkspacePathUtilities.sanitizedPathComponent(
            fallbackTitle,
            fallback: String(localized: "Note")
        )
        let destination = LeafspanWorkspacePathUtilities.uniqueDestinationURL(
            directory: workspaceRoot,
            baseName: safeBase,
            pathExtension: "md"
        )
        try LeafspanCoordinatedFileIO.coordinatedWrite(Data(promoted.utf8), to: destination)
        if destination.standardizedFileURL != url.standardizedFileURL {
            try? FileManager.default.removeItem(at: url)
        }
        return destination
    }

    static func hasLegacyQuickCapture(in workspaceRoot: URL?) -> Bool {
        guard let root = workspaceRoot else { return false }
        let legacyURL = root.appendingPathComponent("Quick Capture.md")
        return FileManager.default.fileExists(atPath: legacyURL.path)
    }

    @discardableResult
    static func migrateLegacyQuickCaptureIfNeeded(workspaceRoot: URL) throws -> Int {
        let legacyURL = workspaceRoot.appendingPathComponent("Quick Capture.md")
        guard FileManager.default.fileExists(atPath: legacyURL.path) else { return 0 }
        let data = try LeafspanCoordinatedFileIO.coordinatedRead(from: legacyURL)
        let content = String(decoding: data, as: UTF8.self)
        let drafts = LeafspanShortNoteParser.splitLegacyQuickCapture(content)
        guard !drafts.isEmpty else { return 0 }

        let folder = workspaceRoot.appendingPathComponent(LeafspanShortNoteParser.folderName, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        for draft in drafts {
            let base = LeafspanShortNoteParser.defaultFilename(for: draft.createdAt)
                .replacingOccurrences(of: ".md", with: "")
            let dest = LeafspanWorkspacePathUtilities.uniqueDestinationURL(
                directory: folder,
                baseName: base,
                pathExtension: "md"
            )
            let md = LeafspanShortNoteParser.renderMarkdown(
                body: draft.body,
                tags: draft.tags,
                createdAt: draft.createdAt,
                isPinned: false,
                source: draft.source
            )
            try LeafspanCoordinatedFileIO.coordinatedWrite(Data(md.utf8), to: dest)
        }

        let archiveURL = LeafspanWorkspacePathUtilities.uniqueDestinationURL(
            directory: workspaceRoot,
            baseName: "Quick Capture (Migrated)",
            pathExtension: "md"
        )
        try FileManager.default.moveItem(at: legacyURL, to: archiveURL)
        return drafts.count
    }

    static func syncWidgetSnapshot(shortNotes: [LeafspanShortNote], workspaceName: String) {
        let items = shortNotes.prefix(20).map { LeafspanWidgetShortNoteItem(from: $0) }
        let signature = workspaceName + "|" + items.map { "\($0.id)#\($0.isPinned)#\($0.modifiedAt.timeIntervalSince1970)" }.joined(separator: ",")
        widgetSyncLock.lock()
        let unchanged = (signature == lastWidgetSyncSignature)
        if !unchanged {
            lastWidgetSyncSignature = signature
        }
        widgetSyncLock.unlock()
        guard !unchanged else { return }

        let snapshot = LeafspanWidgetSnapshot(
            updatedAt: Date(),
            workspaceName: workspaceName,
            items: Array(items)
        )
        try? LeafspanWidgetSharedStore.saveSnapshot(snapshot)
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    @discardableResult
    static func drainWidgetOutbox(workspaceRoot: URL) -> Int {
        let entries = LeafspanWidgetSharedStore.loadOutbox()
        guard !entries.isEmpty else { return 0 }
        var drainedIDs = Set<String>()
        for entry in entries {
            if (try? createShortNote(
                body: entry.body,
                tags: entry.tags,
                isPinned: false,
                source: entry.source,
                workspaceRoot: workspaceRoot
            )) != nil {
                drainedIDs.insert(entry.id)
            }
        }
        try? LeafspanWidgetSharedStore.removeOutboxEntries(ids: drainedIDs)
        return drainedIDs.count
    }

    private static func relativePath(for url: URL, rootPath: String) -> String {
        let full = url.standardizedFileURL.path
        if full.hasPrefix(rootPath + "/") {
            return String(full.dropFirst(rootPath.count + 1))
        }
        return url.lastPathComponent
    }

    private static func readTextIfShortNoteCandidate(url: URL, isInShortNotesFolder: Bool) -> String? {
        // Never trigger blocking iCloud downloads during background short-note scans.
        if let values = try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]),
           values.ubiquitousItemDownloadingStatus == .notDownloaded {
            return nil
        }
        if isInShortNotesFolder {
            guard let data = try? LeafspanCoordinatedFileIO.coordinatedRead(from: url) else { return nil }
            return String(decoding: data, as: UTF8.self)
        }
        // Quick prefix check for YAML frontmatter without loading huge unrelated files unnecessarily.
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let headData = try? handle.read(upToCount: 512),
              let head = String(data: headData, encoding: .utf8),
              head.hasPrefix("---") else {
            return nil
        }
        let lower = head.lowercased()
        guard lower.contains("type:") && lower.contains("short-note") else { return nil }
        guard let fullData = try? LeafspanCoordinatedFileIO.coordinatedRead(from: url) else { return nil }
        return String(decoding: fullData, as: UTF8.self)
    }
}
