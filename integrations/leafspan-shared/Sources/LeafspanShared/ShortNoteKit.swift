import Foundation

public struct LeafspanShortNote: Identifiable, Hashable, Sendable {
    public let id: String
    public let relativePath: String
    public let title: String
    public let body: String
    public let previewText: String
    public let tags: [String]
    public let isPinned: Bool
    public let createdAt: Date
    public let modifiedAt: Date
    public let source: String?

    public init(
        id: String,
        relativePath: String,
        title: String,
        body: String,
        previewText: String,
        tags: [String],
        isPinned: Bool,
        createdAt: Date,
        modifiedAt: Date,
        source: String? = nil
    ) {
        self.id = id
        self.relativePath = relativePath
        self.title = title
        self.body = body
        self.previewText = previewText
        self.tags = tags
        self.isPinned = isPinned
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.source = source
    }
}

public struct LeafspanShortNoteDraft: Hashable, Sendable {
    public let body: String
    public let tags: [String]
    public let createdAt: Date
    public let source: String?

    public init(body: String, tags: [String] = [], createdAt: Date = Date(), source: String? = nil) {
        self.body = body
        self.tags = tags
        self.createdAt = createdAt
        self.source = source
    }
}

public enum LeafspanShortNoteParser {
    public static let folderName = "Short Notes"
    public static let shortNoteTypeValue = "short-note"

    public static func isInShortNotesFolder(relativePath: String) -> Bool {
        let components = relativePath
            .replacingOccurrences(of: "\\", with: "/")
            .split(separator: "/")
            .map(String.init)
        return components.contains { $0.caseInsensitiveCompare(folderName) == .orderedSame }
    }

    public static func isShortNote(markdown: String, relativePath: String) -> Bool {
        guard relativePath.lowercased().hasSuffix(".md") else { return false }
        let parsed = splitFrontmatter(markdown)
        if let typeValue = parsed.properties["type"]?.lowercased(), typeValue == shortNoteTypeValue {
            return true
        }
        return isInShortNotesFolder(relativePath: relativePath)
    }

    public static func parse(
        markdown: String,
        relativePath: String,
        modifiedAt: Date = Date()
    ) -> LeafspanShortNote? {
        guard isShortNote(markdown: markdown, relativePath: relativePath) else { return nil }
        let parsed = splitFrontmatter(markdown)
        let body = parsed.body.trimmingCharacters(in: .whitespacesAndNewlines)
        let isPinned = parseBool(parsed.properties["pinned"])
        let createdAt = parseISODate(parsed.properties["created"]) ?? modifiedAt
        let source = parsed.properties["source"]
        let tags = mergeTags(frontmatterTags: parsed.tags, body: body)
        let preview = makePreviewText(from: body, maxLines: 4, maxCharacters: 220)
        let title = makeTitle(from: body, relativePath: relativePath)
        return LeafspanShortNote(
            id: relativePath,
            relativePath: relativePath,
            title: title,
            body: body,
            previewText: preview,
            tags: tags,
            isPinned: isPinned,
            createdAt: createdAt,
            modifiedAt: modifiedAt,
            source: source
        )
    }

    public static func renderMarkdown(
        body: String,
        tags: [String] = [],
        createdAt: Date = Date(),
        isPinned: Bool = false,
        source: String? = nil
    ) -> String {
        let normalizedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedTags = LeafspanFrontmatterTagEditor.normalizedTags(tags)
        var yaml: [String] = [
            "---",
            "type: \(shortNoteTypeValue)",
            "created: \(makeISOFormatter().string(from: createdAt))"
        ]
        if isPinned {
            yaml.append("pinned: true")
        }
        if let source, !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            yaml.append("source: \(source.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        if !cleanedTags.isEmpty {
            let quoted = cleanedTags.map { "\"\($0.replacingOccurrences(of: "\"", with: "\\\""))\"" }
            yaml.append("tags: [\(quoted.joined(separator: ", "))]")
        }
        yaml.append("---")
        if normalizedBody.isEmpty {
            return yaml.joined(separator: "\n") + "\n"
        }
        return yaml.joined(separator: "\n") + "\n\n" + normalizedBody + "\n"
    }

    public static func updatingPinned(in markdown: String, isPinned: Bool) -> String {
        let parsed = splitFrontmatter(markdown)
        var lines = parsed.yamlLines.filter { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces).lowercased()
            return !trimmed.hasPrefix("pinned:")
        }
        if lines.isEmpty {
            lines.append("type: \(shortNoteTypeValue)")
        }
        if isPinned {
            lines.append("pinned: true")
        }
        return rebuildMarkdown(yamlLines: lines, body: parsed.body)
    }

    public static func promoteToLongNoteMarkdown(_ markdown: String, fallbackTitle: String) -> String {
        let parsed = splitFrontmatter(markdown)
        let remainingYAML = parsed.yamlLines.filter { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces).lowercased()
            return !trimmed.hasPrefix("type:") && !trimmed.hasPrefix("pinned:")
        }
        var body = parsed.body.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasHeading = body.split(separator: "\n").first?.trimmingCharacters(in: .whitespaces).hasPrefix("# ") ?? false
        if !hasHeading {
            let title = fallbackTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty {
                body = "# \(title)\n\n" + body
            }
        }
        return rebuildMarkdown(yamlLines: remainingYAML, body: body)
    }

    public static func splitLegacyQuickCapture(_ markdown: String) -> [LeafspanShortNoteDraft] {
        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var drafts: [LeafspanShortNoteDraft] = []
        var currentDate: Date?
        var buffer: [String] = []

        func flushCurrent() {
            let text = buffer.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            guard let date = currentDate, !text.isEmpty else {
                buffer.removeAll()
                return
            }
            let tags = extractInlineTags(from: text)
            drafts.append(LeafspanShortNoteDraft(body: text, tags: tags, createdAt: date, source: "quick-capture-migration"))
            buffer.removeAll()
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("## "), let parsedDate = parseLegacyHeaderDate(String(line.dropFirst(3))) {
                flushCurrent()
                currentDate = parsedDate
            } else if trimmed.hasPrefix("- **"),
                      let closeRange = trimmed.range(of: "**", range: trimmed.index(trimmed.startIndex, offsetBy: 4)..<trimmed.endIndex),
                      let parsedDate = parseLegacyHeaderDate(String(trimmed[trimmed.index(trimmed.startIndex, offsetBy: 4)..<closeRange.lowerBound])) {
                flushCurrent()
                currentDate = nil
                let bulletBody = String(trimmed[closeRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !bulletBody.isEmpty {
                    let tags = extractInlineTags(from: bulletBody)
                    drafts.append(LeafspanShortNoteDraft(body: bulletBody, tags: tags, createdAt: parsedDate, source: "quick-capture-migration"))
                }
            } else if currentDate != nil {
                buffer.append(line)
            }
        }
        flushCurrent()
        return drafts
    }

    public static func defaultFilename(for date: Date = Date(), suffix: String? = nil) -> String {
        let base = makeFilenameFormatter().string(from: date)
        if let suffix, !suffix.isEmpty {
            return "\(base)-\(suffix).md"
        }
        return "\(base).md"
    }

    private struct ParsedFrontmatter {
        let yamlLines: [String]
        let properties: [String: String]
        let tags: [String]
        let body: String
    }

    private static func splitFrontmatter(_ markdown: String) -> ParsedFrontmatter {
        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard let first = lines.first, first.trimmingCharacters(in: .whitespaces) == "---",
              let closeIndex = lines.dropFirst().firstIndex(where: {
                  let t = $0.trimmingCharacters(in: .whitespaces)
                  return t == "---" || t == "..."
              }) else {
            return ParsedFrontmatter(yamlLines: [], properties: [:], tags: [], body: normalized)
        }
        let yamlLines = Array(lines[1..<closeIndex])
        let body = lines[(closeIndex + 1)...].joined(separator: "\n")
        let (props, tags) = parseYAMLProperties(yamlLines)
        return ParsedFrontmatter(yamlLines: yamlLines, properties: props, tags: tags, body: body)
    }

    private static func parseYAMLProperties(_ yamlLines: [String]) -> ([String: String], [String]) {
        var props: [String: String] = [:]
        var tags: [String] = []
        var collectingTags = false
        for line in yamlLines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            if collectingTags, trimmed.hasPrefix("- ") {
                tags.append(cleanYAMLValue(String(trimmed.dropFirst(2))))
                continue
            }
            collectingTags = false
            guard let colon = trimmed.firstIndex(of: ":") else { continue }
            let key = trimmed[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let rawValue = trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if key == "tags" || key == "tag" {
                if rawValue.isEmpty {
                    collectingTags = true
                } else {
                    tags.append(contentsOf: parseInlineYAMLArray(rawValue))
                }
            } else {
                props[key] = cleanYAMLValue(rawValue)
            }
        }
        return (props, LeafspanFrontmatterTagEditor.normalizedTags(tags))
    }

    private static func parseInlineYAMLArray(_ raw: String) -> [String] {
        var value = raw.trimmingCharacters(in: .whitespaces)
        if value.hasPrefix("[") && value.hasSuffix("]") {
            value = String(value.dropFirst().dropLast())
        }
        return value.split(separator: ",").map { cleanYAMLValue(String($0)) }.filter { !$0.isEmpty }
    }

    private static func cleanYAMLValue(_ raw: String) -> String {
        var v = raw.trimmingCharacters(in: .whitespaces)
        if (v.hasPrefix("\"") && v.hasSuffix("\"")) || (v.hasPrefix("'") && v.hasSuffix("'")) {
            if v.count >= 2 { v = String(v.dropFirst().dropLast()) }
        }
        return v
    }

    private static func rebuildMarkdown(yamlLines: [String], body: String) -> String {
        let trimmedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let nonEmptyYAML = yamlLines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        if nonEmptyYAML.isEmpty {
            return trimmedBody.isEmpty ? "" : trimmedBody + "\n"
        }
        var lines = ["---"]
        lines.append(contentsOf: nonEmptyYAML)
        lines.append("---")
        if trimmedBody.isEmpty {
            return lines.joined(separator: "\n") + "\n"
        }
        return lines.joined(separator: "\n") + "\n\n" + trimmedBody + "\n"
    }

    private static func mergeTags(frontmatterTags: [String], body: String) -> [String] {
        let inline = extractInlineTags(from: body)
        return LeafspanFrontmatterTagEditor.normalizedTags(frontmatterTags + inline)
    }

    private static func extractInlineTags(from text: String) -> [String] {
        var found: [String] = []
        let pattern = #"(?:^|\s)#([A-Za-z0-9_\-\u4e00-\u9fff]+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        for match in regex.matches(in: text, range: range) {
            if let r = Range(match.range(at: 1), in: text) {
                found.append(String(text[r]))
            }
        }
        return LeafspanFrontmatterTagEditor.normalizedTags(found)
    }

    private static func makePreviewText(from body: String, maxLines: Int, maxCharacters: Int) -> String {
        let lines = body
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let joined = lines.prefix(maxLines).joined(separator: "\n")
        if joined.count <= maxCharacters { return joined }
        return String(joined.prefix(maxCharacters - 1)) + "…"
    }

    private static func makeTitle(from body: String, relativePath: String) -> String {
        let firstLine = body
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        if var line = firstLine {
            while line.hasPrefix("#") { line.removeFirst() }
            let cleaned = line.trimmingCharacters(in: .whitespaces)
            if !cleaned.isEmpty {
                return cleaned.count > 48 ? String(cleaned.prefix(47)) + "…" : cleaned
            }
        }
        return URL(fileURLWithPath: relativePath).deletingPathExtension().lastPathComponent
    }

    private static func parseBool(_ value: String?) -> Bool {
        guard let lower = value?.lowercased() else { return false }
        return lower == "true" || lower == "yes" || lower == "1"
    }

    private static func parseISODate(_ value: String?) -> Date? {
        guard let value, !value.isEmpty else { return nil }
        return makeISOFormatter().date(from: value) ?? makeFallbackISOFormatter().date(from: value)
    }

    private static func parseLegacyHeaderDate(_ raw: String) -> Date? {
        makeLegacyHeaderFormatter().date(from: raw.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func makeISOFormatter() -> ISO8601DateFormatter {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }

    private static func makeFallbackISOFormatter() -> ISO8601DateFormatter {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }

    private static func makeLegacyHeaderFormatter() -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }

    public static func mergeToLongNoteMarkdown(
        notes: [LeafspanShortNote],
        title: String
    ) -> String {
        let ordered = notes.sorted { lhs, rhs in
            if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
            return lhs.modifiedAt < rhs.modifiedAt
        }
        let mergedTags = LeafspanFrontmatterTagEditor.normalizedTags(ordered.flatMap(\.tags))
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let headingTitle = trimmedTitle.isEmpty ? "Merged Notes" : trimmedTitle
        let dateFormatter = makeLegacyHeaderFormatter()

        var sections: [String] = ["# \(headingTitle)"]
        for note in ordered {
            let cleanBody = note.body.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanBody.isEmpty else { continue }
            sections.append("## \(dateFormatter.string(from: note.createdAt))\n\n\(cleanBody)")
        }

        let body = sections.joined(separator: "\n\n")
        if mergedTags.isEmpty {
            return body + "\n"
        }
        let tagList = mergedTags.map { "\"\($0)\"" }.joined(separator: ", ")
        return rebuildMarkdown(yamlLines: ["tags: [\(tagList)]"], body: body)
    }

    private static func makeFilenameFormatter() -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd-HHmmss"
        return f
    }
}

public enum LeafspanShortNoteStore {
    public struct Entry: Identifiable, Hashable, Sendable {
        public let url: URL
        public let note: LeafspanShortNote

        public var id: String { note.id }

        public init(url: URL, note: LeafspanShortNote) {
            self.url = url
            self.note = note
        }
    }

    public static func scanShortNotes(in workspaceRoot: URL) -> [Entry] {
        let rootPath = workspaceRoot.standardizedFileURL.path
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: workspaceRoot,
            includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else {
            return []
        }

        var entries: [Entry] = []
        for case let fileURL as URL in enumerator {
            guard fileURL.pathExtension.lowercased() == "md" else { continue }
            let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey])
            guard values?.isRegularFile == true else { continue }

            let relPath = relativePath(for: fileURL, rootPath: rootPath)
            let inFolder = LeafspanShortNoteParser.isInShortNotesFolder(relativePath: relPath)
            guard let content = readTextIfShortNoteCandidate(url: fileURL, isInShortNotesFolder: inFolder),
                  let note = LeafspanShortNoteParser.parse(
                    markdown: content,
                    relativePath: relPath,
                    modifiedAt: values?.contentModificationDate ?? Date()
                  ) else {
                continue
            }
            entries.append(Entry(url: fileURL, note: note))
        }

        return entries.sorted { lhs, rhs in
            if lhs.note.isPinned != rhs.note.isPinned { return lhs.note.isPinned && !rhs.note.isPinned }
            if lhs.note.createdAt != rhs.note.createdAt { return lhs.note.createdAt > rhs.note.createdAt }
            return lhs.note.modifiedAt > rhs.note.modifiedAt
        }
    }

    public static func createShortNote(
        body: String,
        tags: [String] = [],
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

    public static func togglePin(at url: URL) throws -> Bool {
        let data = try LeafspanCoordinatedFileIO.coordinatedRead(from: url)
        let current = String(decoding: data, as: UTF8.self)
        let wasPinned = LeafspanShortNoteParser.parse(markdown: current, relativePath: url.lastPathComponent)?.isPinned ?? false
        let nextPinned = !wasPinned
        let updated = LeafspanShortNoteParser.updatingPinned(in: current, isPinned: nextPinned)
        try LeafspanCoordinatedFileIO.coordinatedWrite(Data(updated.utf8), to: url)
        return nextPinned
    }

    public static func promoteToLongNote(at url: URL, workspaceRoot: URL, fallbackName: String = "Note") throws -> URL {
        let data = try LeafspanCoordinatedFileIO.coordinatedRead(from: url)
        let current = String(decoding: data, as: UTF8.self)
        let parsed = LeafspanShortNoteParser.parse(markdown: current, relativePath: url.lastPathComponent)
        let fallbackTitle = parsed?.title ?? url.deletingPathExtension().lastPathComponent
        let promoted = LeafspanShortNoteParser.promoteToLongNoteMarkdown(current, fallbackTitle: fallbackTitle)

        let safeBase = LeafspanWorkspacePathUtilities.sanitizedPathComponent(
            fallbackTitle,
            fallback: fallbackName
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

    public static func mergeToLongNote(
        urls: [URL],
        title: String,
        workspaceRoot: URL,
        removeOriginals: Bool = false
    ) throws -> URL {
        let rootPath = workspaceRoot.standardizedFileURL.path
        var parsedNotes: [LeafspanShortNote] = []
        for url in urls {
            guard let data = try? LeafspanCoordinatedFileIO.coordinatedRead(from: url) else { continue }
            let markdown = String(decoding: data, as: UTF8.self)
            let relPath = relativePath(for: url, rootPath: rootPath)
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
            if let note = LeafspanShortNoteParser.parse(markdown: markdown, relativePath: relPath, modifiedAt: modified) {
                parsedNotes.append(note)
            }
        }

        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveTitle = trimmedTitle.isEmpty ? (parsedNotes.first?.title ?? "Merged Notes") : trimmedTitle
        let mergedMarkdown = LeafspanShortNoteParser.mergeToLongNoteMarkdown(notes: parsedNotes, title: effectiveTitle)

        let safeBase = LeafspanWorkspacePathUtilities.sanitizedPathComponent(
            effectiveTitle,
            fallback: "Merged Notes"
        )
        let destination = LeafspanWorkspacePathUtilities.uniqueDestinationURL(
            directory: workspaceRoot,
            baseName: safeBase,
            pathExtension: "md"
        )
        try LeafspanCoordinatedFileIO.coordinatedWrite(Data(mergedMarkdown.utf8), to: destination)
        if removeOriginals {
            for url in urls where url.standardizedFileURL != destination.standardizedFileURL {
                try? FileManager.default.removeItem(at: url)
            }
        }
        return destination
    }

    public static func hasLegacyQuickCapture(in workspaceRoot: URL?) -> Bool {
        guard let root = workspaceRoot else { return false }
        let legacyURL = root.appendingPathComponent("Quick Capture.md")
        return FileManager.default.fileExists(atPath: legacyURL.path)
    }

    @discardableResult
    public static func migrateLegacyQuickCaptureIfNeeded(workspaceRoot: URL) throws -> Int {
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
                source: draft.source ?? "migrated-quick-capture"
            )
            try LeafspanCoordinatedFileIO.coordinatedWrite(Data(md.utf8), to: dest)
        }

        try? FileManager.default.removeItem(at: legacyURL)
        return drafts.count
    }

    private static func relativePath(for url: URL, rootPath: String) -> String {
        let full = url.standardizedFileURL.path
        if full.hasPrefix(rootPath + "/") {
            return String(full.dropFirst(rootPath.count + 1))
        }
        return url.lastPathComponent
    }

    private static func readTextIfShortNoteCandidate(url: URL, isInShortNotesFolder: Bool) -> String? {
        if isInShortNotesFolder {
            guard let data = try? LeafspanCoordinatedFileIO.coordinatedRead(from: url) else { return nil }
            return String(decoding: data, as: UTF8.self)
        }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let prefixData = (try? handle.read(upToCount: 512)) ?? Data()
        let prefix = String(decoding: prefixData, as: UTF8.self)
        guard prefix.hasPrefix("---"), prefix.localizedCaseInsensitiveContains("short-note") else {
            return nil
        }
        guard let data = try? LeafspanCoordinatedFileIO.coordinatedRead(from: url) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}
