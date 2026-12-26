import Foundation

/// Shared Quick Capture tag draft parsing, canonicalization, and inline `#tag` merge helpers
/// used by both iPad `IPadQuickCaptureSheet` and macOS `VoiceQuickCapturePanel`.
public enum LeafspanQuickCaptureTagHelper {
    private static let draftSeparators = CharacterSet.whitespacesAndNewlines
        .union(CharacterSet(charactersIn: ",，;；"))

    /// Splits a raw tag draft supporting `#tag`, English/Chinese commas, semicolons, and whitespace,
    /// returning trimmed non-empty tags deduplicated case-insensitively while preserving order.
    public static func parseDraft(_ raw: String) -> [String] {
        let items = raw.components(separatedBy: draftSeparators).map { entry in
            entry
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return LeafspanFrontmatterTagEditor.normalizedTags(items)
    }

    public static func canonicalTag(_ tag: String, suggestedTags: [String]) -> String {
        suggestedTags.first(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) ?? tag
    }

    public static func contains(_ tag: String, in selected: some Collection<String>) -> Bool {
        selected.contains { $0.caseInsensitiveCompare(tag) == .orderedSame }
    }

    /// Merges selected tags, any pending raw tag draft, and inline `#tag` tokens from the body,
    /// preserving order while canonicalizing against `suggestedTags` and deduplicating case-insensitively.
    public static func mergedTags(
        selected: [String],
        pendingDraft: String,
        bodyText: String = "",
        suggestedTags: [String]
    ) -> [String] {
        let draftTags = parseDraft(pendingDraft).map { canonicalTag($0, suggestedTags: suggestedTags) }
        let inlineTags = LeafspanShortNoteParser.extractInlineTags(from: bodyText)
            .map { canonicalTag($0, suggestedTags: suggestedTags) }
        return LeafspanFrontmatterTagEditor.normalizedTags(selected + draftTags + inlineTags)
    }
}

/// Shared mutation gate preventing double-submit and cross-action races for Short Notes feeds
/// across macOS `SidebarShortNotesView` and iPad `IPadShortNotesFeedView`.
public struct LeafspanShortNotesMutationGate: Equatable, Sendable {
    public private(set) var isSavingInline = false
    public private(set) var isMerging = false
    public private(set) var isMigratingLegacy = false
    public private(set) var inFlightItemURLs: Set<URL> = []

    public init() {}

    public mutating func beginInlineSave() -> Bool {
        guard !isSavingInline else { return false }
        isSavingInline = true
        return true
    }

    public mutating func endInlineSave() { isSavingInline = false }

    public mutating func beginMerge() -> Bool {
        guard !isMerging else { return false }
        isMerging = true
        return true
    }

    public mutating func endMerge() { isMerging = false }

    public mutating func beginLegacyMigration() -> Bool {
        guard !isMigratingLegacy else { return false }
        isMigratingLegacy = true
        return true
    }

    public mutating func endLegacyMigration() { isMigratingLegacy = false }

    public mutating func beginItemMutation(_ url: URL) -> Bool {
        let key = url.standardizedFileURL
        guard !inFlightItemURLs.contains(key) else { return false }
        inFlightItemURLs.insert(key)
        return true
    }

    public mutating func endItemMutation(_ url: URL) {
        inFlightItemURLs.remove(url.standardizedFileURL)
    }

    public func isItemInFlight(_ url: URL) -> Bool {
        inFlightItemURLs.contains(url.standardizedFileURL)
    }
}

/// Shared filter model and policy for Short Notes streams across macOS and iPad.
public enum LeafspanShortNotesFilter: Equatable, Hashable, Sendable {
    case all
    case pinned
    case voice
    case tag(String)

    public static func topTags(from notes: [LeafspanShortNote], limit: Int = 8) -> [String] {
        guard limit > 0 else { return [] }
        var counts: [String: (display: String, count: Int)] = [:]
        for note in notes {
            var seenInNote: Set<String> = []
            for tag in note.tags {
                let lower = tag.lowercased()
                guard seenInNote.insert(lower).inserted else { continue }
                if var existing = counts[lower] {
                    existing.count += 1
                    counts[lower] = existing
                } else {
                    counts[lower] = (display: tag, count: 1)
                }
            }
        }
        return counts.values
            .sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                return lhs.display.localizedCaseInsensitiveCompare(rhs.display) == .orderedAscending
            }
            .prefix(limit)
            .map(\.display)
    }

    public static func filter<T>(
        _ items: [T],
        by filter: LeafspanShortNotesFilter,
        note: (T) -> LeafspanShortNote
    ) -> [T] {
        switch filter {
        case .all:
            return items
        case .pinned:
            return items.filter { note($0).isPinned }
        case .voice:
            return items.filter { note($0).source?.hasPrefix("voice") == true }
        case .tag(let tag):
            return items.filter { item in
                note(item).tags.contains { $0.caseInsensitiveCompare(tag) == .orderedSame }
            }
        }
    }

    public static func filter(
        _ notes: [LeafspanShortNote],
        by filter: LeafspanShortNotesFilter
    ) -> [LeafspanShortNote] {
        self.filter(notes, by: filter, note: { $0 })
    }

    public static func filter(
        _ entries: [LeafspanShortNoteStore.Entry],
        by filter: LeafspanShortNotesFilter
    ) -> [LeafspanShortNoteStore.Entry] {
        self.filter(entries, by: filter, note: \.note)
    }

    public static func reconciled<T>(
        _ current: LeafspanShortNotesFilter,
        for items: [T],
        note: (T) -> LeafspanShortNote
    ) -> LeafspanShortNotesFilter {
        switch current {
        case .all:
            return .all
        case .pinned:
            return items.contains { note($0).isPinned } ? .pinned : .all
        case .voice:
            return items.contains { note($0).source?.hasPrefix("voice") == true } ? .voice : .all
        case .tag(let tag):
            let stillExists = items.contains { item in
                note(item).tags.contains { $0.caseInsensitiveCompare(tag) == .orderedSame }
            }
            return stillExists ? .tag(tag) : .all
        }
    }

    public static func reconciled(
        _ current: LeafspanShortNotesFilter,
        for notes: [LeafspanShortNote]
    ) -> LeafspanShortNotesFilter {
        reconciled(current, for: notes, note: { $0 })
    }

    public static func reconciled(
        _ current: LeafspanShortNotesFilter,
        for entries: [LeafspanShortNoteStore.Entry]
    ) -> LeafspanShortNotesFilter {
        reconciled(current, for: entries, note: \.note)
    }

    public static func canEnterMerge(itemCount: Int) -> Bool {
        itemCount >= 2
    }

    public static func filterForEnteringMerge<T>(
        current: LeafspanShortNotesFilter,
        items: [T],
        note: (T) -> LeafspanShortNote
    ) -> LeafspanShortNotesFilter {
        guard canEnterMerge(itemCount: items.count) else { return current }
        return filter(items, by: current, note: note).count >= 2 ? current : .all
    }

    public static func filterForEnteringMerge(
        current: LeafspanShortNotesFilter,
        notes: [LeafspanShortNote]
    ) -> LeafspanShortNotesFilter {
        filterForEnteringMerge(current: current, items: notes, note: { $0 })
    }

    public static func filterForEnteringMerge(
        current: LeafspanShortNotesFilter,
        entries: [LeafspanShortNoteStore.Entry]
    ) -> LeafspanShortNotesFilter {
        filterForEnteringMerge(current: current, items: entries, note: \.note)
    }

    public static func matchesTag(_ filter: LeafspanShortNotesFilter, tag: String) -> Bool {
        if case .tag(let activeTag) = filter {
            return activeTag.caseInsensitiveCompare(tag) == .orderedSame
        }
        return false
    }
}

/// Shared save-refresh and reload policy keeping Short Notes feeds synchronized across
/// macOS `SidebarShortNotesView` and iPad `IPadShortNotesFeedView`.
public enum LeafspanShortNotesSyncPolicy: Sendable {
    public static func reloadTaskKey(
        root: URL?,
        workspaceRevision: UInt64,
        reloadNonce: Int
    ) -> String {
        "\(root?.standardizedFileURL.path ?? ""):\(workspaceRevision):\(reloadNonce)"
    }

    public static func shouldImmediatelyRefreshForSavedURL(
        _ url: URL,
        knownShortNoteURLs: Set<URL>,
        workspaceRoot: URL?
    ) -> Bool {
        let standardized = url.standardizedFileURL
        if knownShortNoteURLs.contains(standardized) {
            return true
        }
        let canonical = standardized.resolvingSymlinksInPath()
        if knownShortNoteURLs.contains(where: { $0.standardizedFileURL.resolvingSymlinksInPath() == canonical }) {
            return true
        }
        guard let workspaceRoot else { return false }
        let relPath = relativePath(for: standardized, workspaceRoot: workspaceRoot)
        return LeafspanShortNoteParser.isInShortNotesFolder(relativePath: relPath)
    }

    public static func hasShortNoteFrontmatterPrefix(
        at url: URL,
        workspaceRoot: URL,
        maxPrefixBytes: Int = 4096
    ) -> Bool {
        guard case .success(let validated) = LeafspanPathSecurity.validateContainedURL(
            url,
            in: workspaceRoot,
            allowSymlinks: false
        ) else {
            return false
        }
        guard validated.pathExtension.lowercased() == "md",
              !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: validated) else {
            return false
        }
        if let values = try? validated.resourceValues(forKeys: [.isRegularFileKey]),
           values.isRegularFile == false {
            return false
        }
        guard let handle = try? FileHandle(forReadingFrom: validated) else { return false }
        defer { try? handle.close() }
        guard let prefixData = try? handle.read(upToCount: maxPrefixBytes),
              !prefixData.isEmpty,
              case .success(let decoded) = LeafspanTextEncodingPolicy.decodePrefix(prefixData) else {
            return false
        }
        let relPath = relativePath(for: validated, workspaceRoot: workspaceRoot)
        return LeafspanShortNoteParser.isShortNote(markdown: decoded.textNormalizedLF, relativePath: relPath)
    }

    public static func shouldReloadForSavedMarkdown(
        url: URL,
        workspaceRoot: URL,
        knownShortNoteURLs: Set<URL>,
        maxPrefixBytes: Int = 4096
    ) -> Bool {
        guard case .success(let validated) = LeafspanPathSecurity.validateContainedURL(
            url,
            in: workspaceRoot,
            allowSymlinks: false
        ) else {
            return false
        }
        if shouldImmediatelyRefreshForSavedURL(
            validated,
            knownShortNoteURLs: knownShortNoteURLs,
            workspaceRoot: workspaceRoot
        ) {
            return true
        }
        return hasShortNoteFrontmatterPrefix(
            at: validated,
            workspaceRoot: workspaceRoot,
            maxPrefixBytes: maxPrefixBytes
        )
    }

    public static func relativePath(for url: URL, workspaceRoot: URL) -> String {
        let stdPath = url.standardizedFileURL.path
        let stdRoot = workspaceRoot.standardizedFileURL.path
        let stdPrefix = stdRoot == "/" ? "/" : (stdRoot.hasSuffix("/") ? stdRoot : stdRoot + "/")
        if stdPath.hasPrefix(stdPrefix) {
            return String(stdPath.dropFirst(stdPrefix.count))
        }
        let canonicalPath = url.standardizedFileURL.resolvingSymlinksInPath().path
        let canonicalRoot = workspaceRoot.standardizedFileURL.resolvingSymlinksInPath().path
        let canonicalPrefix = canonicalRoot == "/" ? "/" : (canonicalRoot.hasSuffix("/") ? canonicalRoot : canonicalRoot + "/")
        if canonicalPath.hasPrefix(canonicalPrefix) {
            return String(canonicalPath.dropFirst(canonicalPrefix.count))
        }
        return url.lastPathComponent
    }
}
