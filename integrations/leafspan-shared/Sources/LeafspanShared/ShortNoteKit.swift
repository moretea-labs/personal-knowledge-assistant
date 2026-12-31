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
        let metadata = LeafspanTagAndFrontmatterParser.parse(markdown: markdown, path: relativePath)
        if let typeValue = metadata.frontmatter?.firstValue(forKey: "type")?.lowercased(),
           typeValue == shortNoteTypeValue {
            return true
        }
        return isInShortNotesFolder(relativePath: relativePath)
    }

    public static func parse(
        markdown: String,
        relativePath: String,
        modifiedAt: Date = Date()
    ) -> LeafspanShortNote? {
        let metadata = LeafspanTagAndFrontmatterParser.parse(markdown: markdown, path: relativePath)
        let typeValue = metadata.frontmatter?.firstValue(forKey: "type")?.lowercased()
        let isExplicitShortNote = (typeValue == shortNoteTypeValue)
        guard relativePath.lowercased().hasSuffix(".md"),
              isExplicitShortNote || isInShortNotesFolder(relativePath: relativePath) else {
            return nil
        }

        let parsed = splitFrontmatter(markdown)
        let body = parsed.body.trimmingCharacters(in: .whitespacesAndNewlines)
        let isPinned = parseBool(metadata.frontmatter?.firstValue(forKey: "pinned"))
        let createdAt = parseISODate(metadata.frontmatter?.firstValue(forKey: "created")) ?? modifiedAt
        let source = metadata.frontmatter?.firstValue(forKey: "source")
        let tags = metadata.allTags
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

    /// Extracts inline `#tag` tokens from short-note body text using the canonical
    /// linear scanner in `LeafspanTagAndFrontmatterParser` (handles fenced/inline code,
    /// WikiLinks, Markdown links, autolinks, headings, hex colors, and pure numeric tokens).
    public static func extractInlineTags(from body: String) -> [String] {
        guard !body.isEmpty, body.contains("#") else { return [] }
        // Leading newline prevents body text starting with `---` from being parsed as YAML frontmatter.
        return LeafspanTagAndFrontmatterParser.parse(markdown: "\n" + body).inlineTags
    }

    public static func renderMarkdown(
        body: String,
        tags: [String] = [],
        createdAt: Date = Date(),
        isPinned: Bool = false,
        source: String? = nil
    ) -> String {
        let normalizedBody = normalizeLineEndings(stripBOM(body)).trimmingCharacters(in: .whitespacesAndNewlines)
        let combinedTags = tags + extractInlineTags(from: normalizedBody)
        let cleanedTags = LeafspanFrontmatterTagEditor.normalizedTags(combinedTags)
        var yaml: [String] = [
            "---",
            "type: \(shortNoteTypeValue)",
            "created: \(makeISOFormatter().string(from: createdAt))"
        ]
        if isPinned {
            yaml.append("pinned: true")
        }
        if let source {
            let trimmedSource = source.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedSource.isEmpty {
                yaml.append("source: \(formatYAMLString(trimmedSource))")
            }
        }
        if !cleanedTags.isEmpty {
            let quoted = cleanedTags.map { formatQuotedYAMLString($0) }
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
        var lines = removingTopLevelYAMLKeys(["pinned"], from: parsed.yamlLines)
        if lines.isEmpty {
            lines.append("type: \(shortNoteTypeValue)")
        }
        if isPinned {
            lines.append("pinned: true")
        }
        return rebuildMarkdown(
            yamlLines: lines,
            body: parsed.body,
            bomPrefix: parsed.hasBOM ? "\u{FEFF}" : "",
            newline: parsed.newline
        )
    }

    public static func promoteToLongNoteMarkdown(_ markdown: String, fallbackTitle: String) -> String {
        let parsed = splitFrontmatter(markdown)
        let remainingYAML = removingTopLevelYAMLKeys(["type", "pinned"], from: parsed.yamlLines)
        var body = parsed.body.trimmingCharacters(in: .whitespacesAndNewlines)
        let firstNonEmptyLine = body
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty }
        let hasHeading = firstNonEmptyLine.map { atxHeadingContent(in: $0) != nil } ?? false
        if !hasHeading {
            let title = fallbackTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty {
                body = body.isEmpty ? "# \(title)" : "# \(title)\n\n" + body
            }
        }
        return rebuildMarkdown(
            yamlLines: remainingYAML,
            body: body,
            bomPrefix: parsed.hasBOM ? "\u{FEFF}" : "",
            newline: parsed.newline
        )
    }

    public static func splitLegacyQuickCapture(_ markdown: String) -> [LeafspanShortNoteDraft] {
        let normalized = normalizeLineEndings(stripBOM(markdown))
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
            if trimmed.hasPrefix("## "), let parsedDate = parseLegacyHeaderDate(String(trimmed.dropFirst(3))) {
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

    private struct SplitFrontmatter {
        let yamlLines: [String]
        let body: String
        let hasBOM: Bool
        let newline: String
    }

    private static func stripBOM(_ text: String) -> String {
        text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
    }

    private static func normalizeLineEndings(_ text: String) -> String {
        LeafspanLineEnding.normalizeToLF(text)
    }

    private static func splitFrontmatter(_ markdown: String) -> SplitFrontmatter {
        let hasBOM = markdown.hasPrefix("\u{FEFF}")
        let withoutBOM = stripBOM(markdown)
        let newline = withoutBOM.contains("\r\n") ? "\r\n" : "\n"
        let normalized = normalizeLineEndings(withoutBOM)
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard let first = lines.first, first.trimmingCharacters(in: .whitespaces) == "---",
              let closeIndex = lines.dropFirst().firstIndex(where: {
                  let t = $0.trimmingCharacters(in: .whitespaces)
                  return t == "---" || t == "..."
              }) else {
            return SplitFrontmatter(yamlLines: [], body: normalized, hasBOM: hasBOM, newline: newline)
        }
        let yamlLines = Array(lines[1..<closeIndex])
        let body = lines[(closeIndex + 1)...].joined(separator: "\n")
        return SplitFrontmatter(yamlLines: yamlLines, body: body, hasBOM: hasBOM, newline: newline)
    }

    private static func removingTopLevelYAMLKeys(_ keys: Set<String>, from yamlLines: [String]) -> [String] {
        yamlLines.filter { line in
            guard !line.hasPrefix(" ") && !line.hasPrefix("\t") else { return true }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let colon = trimmed.firstIndex(of: ":") else { return true }
            let key = trimmed[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            return !keys.contains(key)
        }
    }

    private static func formatQuotedYAMLString(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\n", with: "\\n")
        return "\"\(escaped)\""
    }

    private static func formatYAMLString(_ value: String) -> String {
        let specialCharacters = CharacterSet(charactersIn: ":,[]{}#\"'\\&*!|>%@`\r\n")
        let needsQuoting = value.isEmpty
            || value.hasPrefix("-")
            || value.hasPrefix("?")
            || value.first?.isWhitespace == true
            || value.last?.isWhitespace == true
            || value.rangeOfCharacter(from: specialCharacters) != nil
        return needsQuoting ? formatQuotedYAMLString(value) : value
    }

    private static func rebuildMarkdown(
        yamlLines: [String],
        body: String,
        bomPrefix: String = "",
        newline: String = "\n"
    ) -> String {
        let trimmedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let nonEmptyYAML = yamlLines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let rendered: String
        if nonEmptyYAML.isEmpty {
            rendered = trimmedBody.isEmpty ? "" : trimmedBody + "\n"
        } else {
            var lines = ["---"]
            lines.append(contentsOf: nonEmptyYAML)
            lines.append("---")
            rendered = trimmedBody.isEmpty
                ? lines.joined(separator: "\n") + "\n"
                : lines.joined(separator: "\n") + "\n\n" + trimmedBody + "\n"
        }
        let converted = newline == "\r\n" ? rendered.replacingOccurrences(of: "\n", with: "\r\n") : rendered
        return bomPrefix + converted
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

    private static func atxHeadingContent(in line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        let level = trimmed.prefix(while: { $0 == "#" }).count
        guard (1...6).contains(level) else { return nil }
        let afterHashes = trimmed.dropFirst(level)
        guard afterHashes.first == " " || afterHashes.first == "\t" else { return nil }
        var title = String(afterHashes.drop(while: { $0 == " " || $0 == "\t" }))
        let closingCount = title.reversed().prefix { $0 == "#" }.count
        if closingCount > 0 {
            let beforeClosing = title.dropLast(closingCount)
            if beforeClosing.isEmpty || beforeClosing.last == " " || beforeClosing.last == "\t" {
                title = String(beforeClosing).trimmingCharacters(in: .whitespaces)
            }
        }
        return title.isEmpty ? nil : title
    }

    private static func makeTitle(from body: String, relativePath: String) -> String {
        let nonEmptyLines = body
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if let firstLine = nonEmptyLines.first {
            let cleaned = atxHeadingContent(in: firstLine) ?? firstLine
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
        let tagList = mergedTags.map { formatQuotedYAMLString($0) }.joined(separator: ", ")
        return rebuildMarkdown(yamlLines: ["tags: [\(tagList)]"], body: body)
    }

    private static func makeFilenameFormatter() -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd-HHmmss"
        return f
    }
}

public enum LeafspanShortNoteStoreError: Error, Equatable, LocalizedError, Sendable {
    case noReadableNotes

    public var errorDescription: String? {
        localizedDescription(for: .resolve())
    }

    public func localizedDescription(for language: LeafspanStudyLanguage) -> String {
        switch self {
        case .noReadableNotes:
            return language.localized(
                en: "None of the selected short notes could be read.",
                zh: "所选短笔记均无法读取。",
                ja: "選択したショートノートを読み込めませんでした。"
            )
        }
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

    public struct ScanReport: Sendable {
        public let entries: [Entry]
        public let evictedCount: Int

        public init(entries: [Entry], evictedCount: Int) {
            self.entries = entries
            self.evictedCount = evictedCount
        }
    }

    public static func scanShortNotes(in workspaceRoot: URL) -> [Entry] {
        scanShortNotesReport(in: workspaceRoot).entries
    }

    public static func scanShortNotesReport(in workspaceRoot: URL) -> ScanReport {
        let maxBytesPerFile = 2 * 1024 * 1024
        let standardizedRoot = workspaceRoot.standardizedFileURL
        let canonicalRoot = standardizedRoot.resolvingSymlinksInPath().standardizedFileURL
        let rootPath = standardizedRoot.path
        let canonicalRootPath = canonicalRoot.path
        let fm = FileManager.default
        let skippedBundleExtensions: Set<String> = ["leafnote", "mindnode", "app", "xcworkspace", "xcodeproj"]
        let ignoreRules = LeafspanIgnoreRules.load(fromWorkspaceRoot: canonicalRoot, fileManager: fm)
        let rootIsSymlink = (try? standardizedRoot.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
        let enumRoot = rootIsSymlink ? canonicalRoot : standardizedRoot
        let enumPrefix = normalizedFolderPrefix(enumRoot.path)

        guard let enumerator = fm.enumerator(
            at: enumRoot,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else {
            return ScanReport(
                entries: [],
                evictedCount: countEvictedShortNotesInShortNotesFolder(workspaceRoot: canonicalRoot)
            )
        }

        var entries: [Entry] = []
        var evictedPaths = Set<String>()
        for case let fileURL as URL in enumerator {
            let values = try? fileURL.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey])
            let isDir = values?.isDirectory == true
            if values?.isSymbolicLink == true {
                if isDir { enumerator.skipDescendants() }
                continue
            }

            let standardized = fileURL.standardizedFileURL
            let relPath = standardized.path.hasPrefix(enumPrefix)
                ? String(standardized.path.dropFirst(enumPrefix.count))
                : standardized.lastPathComponent

            if ignoreRules.isIgnored(relativePath: relPath, isDirectory: isDir) {
                if isDir { enumerator.skipDescendants() }
                continue
            }

            let ext = standardized.pathExtension.lowercased()
            if isDir {
                if skippedBundleExtensions.contains(ext) {
                    enumerator.skipDescendants()
                }
                continue
            }

            guard ext == "md", values?.isRegularFile == true else { continue }
            guard let stamp = LeafspanSearchFileAccess.fileStampIfContained(
                standardized,
                inRootPath: rootPath,
                canonicalRootPath: canonicalRootPath
            ) else {
                continue
            }
            if LeafspanSearchFileAccess.isDataless(standardized)
                || LeafspanCloudFileInspector.hasEvictedPlaceholder(at: standardized, fileManager: fm) {
                if LeafspanShortNoteParser.isInShortNotesFolder(relativePath: relPath) {
                    evictedPaths.insert(standardized.path)
                }
                continue
            }
            guard stamp.size <= Int64(maxBytesPerFile) else {
                continue
            }

            let inFolder = LeafspanShortNoteParser.isInShortNotesFolder(relativePath: relPath)
            guard let content = readTextIfShortNoteCandidate(url: standardized, isInShortNotesFolder: inFolder),
                  let note = LeafspanShortNoteParser.parse(
                    markdown: content,
                    relativePath: relPath,
                    modifiedAt: values?.contentModificationDate ?? Date()
                  ) else {
                continue
            }
            entries.append(Entry(url: standardized, note: note))
        }

        let sortedEntries = entries.sorted { lhs, rhs in
            if lhs.note.isPinned != rhs.note.isPinned { return lhs.note.isPinned && !rhs.note.isPinned }
            if lhs.note.createdAt != rhs.note.createdAt { return lhs.note.createdAt > rhs.note.createdAt }
            return lhs.note.modifiedAt > rhs.note.modifiedAt
        }
        let hiddenEvicted = countEvictedShortNotesInShortNotesFolder(
            workspaceRoot: canonicalRoot,
            excludingPaths: evictedPaths,
            fileManager: fm
        )
        return ScanReport(entries: sortedEntries, evictedCount: evictedPaths.count + hiddenEvicted)
    }

    public static func countEvictedShortNotesInShortNotesFolder(
        workspaceRoot: URL,
        excludingPaths: Set<String> = [],
        fileManager: FileManager = .default
    ) -> Int {
        let shortFolder = workspaceRoot.standardizedFileURL
            .appendingPathComponent(LeafspanShortNoteParser.folderName, isDirectory: true)
        guard case .success(let validatedFolder) = LeafspanPathSecurity.validateContainedURL(
            shortFolder,
            in: workspaceRoot,
            allowSymlinks: false
        ),
              let items = try? fileManager.contentsOfDirectory(
                at: validatedFolder,
                includingPropertiesForKeys: [.isSymbolicLinkKey, .isRegularFileKey],
                options: []
              ) else {
            return 0
        }

        var seenLogicalPaths = excludingPaths
        var count = 0
        for item in items {
            let values = try? item.resourceValues(forKeys: [.isSymbolicLinkKey])
            if values?.isSymbolicLink == true { continue }
            let name = item.lastPathComponent
            if let logicalName = LeafspanCloudFileInspector.logicalFilename(forEvictedPlaceholderNamed: name),
               logicalName.lowercased().hasSuffix(".md") {
                let logicalURL = validatedFolder.appendingPathComponent(logicalName, isDirectory: false).standardizedFileURL
                if seenLogicalPaths.insert(logicalURL.path).inserted {
                    count += 1
                }
            } else if item.pathExtension.lowercased() == "md" {
                let standardized = item.standardizedFileURL
                if LeafspanCloudFileInspector.hasEvictedPlaceholder(at: standardized, fileManager: fileManager),
                   seenLogicalPaths.insert(standardized.path).inserted {
                    count += 1
                }
            }
        }
        return count
    }

    public static func createShortNote(
        body: String,
        tags: [String] = [],
        isPinned: Bool = false,
        source: String? = nil,
        workspaceRoot: URL
    ) throws -> URL {
        let folder = try ensureShortNotesDirectory(in: workspaceRoot)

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
        let standardized = url.standardizedFileURL
        let decoded = try readDecodedShortNote(from: standardized)
        let wasPinned = LeafspanShortNoteParser.parse(
            markdown: decoded.textNormalizedLF,
            relativePath: standardized.path
        )?.isPinned ?? false
        let nextPinned = !wasPinned
        let updated = LeafspanShortNoteParser.updatingPinned(in: decoded.textNormalizedLF, isPinned: nextPinned)
        let encoded = LeafspanTextEncodingPolicy.encode(
            updated,
            preservingLineEnding: decoded.originalLineEnding,
            encoding: decoded.encoding
        )
        try LeafspanCoordinatedFileIO.coordinatedWrite(encoded, to: standardized)
        return nextPinned
    }

    public struct PromoteResult: Equatable, Sendable {
        public let url: URL
        public let didTrashOriginal: Bool
        public let trashErrorMessage: String?

        public init(url: URL, didTrashOriginal: Bool, trashErrorMessage: String?) {
            self.url = url
            self.didTrashOriginal = didTrashOriginal
            self.trashErrorMessage = trashErrorMessage
        }
    }

    public struct MergeResult: Equatable, Sendable {
        public let url: URL
        public let mergedCount: Int
        public let trashedOriginalCount: Int
        public let failedTrashCount: Int
        public let firstTrashErrorMessage: String?

        public init(
            url: URL,
            mergedCount: Int,
            trashedOriginalCount: Int,
            failedTrashCount: Int,
            firstTrashErrorMessage: String?
        ) {
            self.url = url
            self.mergedCount = mergedCount
            self.trashedOriginalCount = trashedOriginalCount
            self.failedTrashCount = failedTrashCount
            self.firstTrashErrorMessage = firstTrashErrorMessage
        }
    }

    public static func promoteToLongNote(
        at url: URL,
        workspaceRoot: URL,
        fallbackName: String = "Note",
        trashOriginal: ((URL) throws -> Void)? = nil
    ) throws -> URL {
        try promoteToLongNoteReport(
            at: url,
            workspaceRoot: workspaceRoot,
            fallbackName: fallbackName,
            trashOriginal: trashOriginal
        ).url
    }

    public static func promoteToLongNoteReport(
        at url: URL,
        workspaceRoot: URL,
        fallbackName: String = "Note",
        trashOriginal: ((URL) throws -> Void)? = nil
    ) throws -> PromoteResult {
        let validatedURL = try LeafspanPathSecurity.validateContainedURL(
            url,
            in: workspaceRoot,
            allowSymlinks: false
        ).get()
        let decoded = try readDecodedShortNote(from: validatedURL)
        let relPath = relativePath(for: validatedURL, workspaceRoot: workspaceRoot)
        let parsed = LeafspanShortNoteParser.parse(markdown: decoded.textNormalizedLF, relativePath: relPath)
        let fallbackTitle = parsed?.title ?? validatedURL.deletingPathExtension().lastPathComponent
        let promoted = LeafspanShortNoteParser.promoteToLongNoteMarkdown(
            decoded.textNormalizedLF,
            fallbackTitle: fallbackTitle
        )

        let safeBase = LeafspanWorkspacePathUtilities.sanitizedPathComponent(
            fallbackTitle,
            fallback: fallbackName
        )
        let destination = LeafspanWorkspacePathUtilities.uniqueDestinationURL(
            directory: workspaceRoot,
            baseName: safeBase,
            pathExtension: "md"
        )
        let encoded = LeafspanTextEncodingPolicy.encode(
            promoted,
            preservingLineEnding: decoded.originalLineEnding,
            encoding: decoded.encoding
        )
        try LeafspanCoordinatedFileIO.coordinatedWrite(encoded, to: destination)
        var didTrashOriginal = true
        var trashErrorMessage: String?
        if destination.standardizedFileURL.resolvingSymlinksInPath() != validatedURL {
            do {
                if let trashOriginal {
                    try trashOriginal(validatedURL)
                } else {
                    _ = try LeafspanDocumentTrashManager.moveToTrash(
                        itemURL: validatedURL,
                        kind: .markdown,
                        workspaceRoot: workspaceRoot
                    )
                }
            } catch {
                didTrashOriginal = false
                trashErrorMessage = error.localizedDescription
            }
        }
        return PromoteResult(
            url: destination,
            didTrashOriginal: didTrashOriginal,
            trashErrorMessage: trashErrorMessage
        )
    }

    public static func mergeToLongNote(
        urls: [URL],
        title: String,
        workspaceRoot: URL,
        removeOriginals: Bool = false,
        trashOriginal: ((URL) throws -> Void)? = nil
    ) throws -> URL {
        try mergeToLongNoteReport(
            urls: urls,
            title: title,
            workspaceRoot: workspaceRoot,
            removeOriginals: removeOriginals,
            trashOriginal: trashOriginal
        ).url
    }

    public static func mergeToLongNoteReport(
        urls: [URL],
        title: String,
        workspaceRoot: URL,
        removeOriginals: Bool = false,
        trashOriginal: ((URL) throws -> Void)? = nil
    ) throws -> MergeResult {
        var parsedNotes: [LeafspanShortNote] = []
        var mergedSourceURLs: [URL] = []
        for url in urls {
            guard case .success(let validatedURL) = LeafspanPathSecurity.validateContainedURL(
                url,
                in: workspaceRoot,
                allowSymlinks: false
            ),
                  !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: validatedURL),
                  let data = try? LeafspanCoordinatedFileIO.coordinatedRead(from: validatedURL),
                  case .success(let decoded) = LeafspanTextEncodingPolicy.decode(data) else {
                continue
            }
            let relPath = relativePath(for: validatedURL, workspaceRoot: workspaceRoot)
            let modified = (try? validatedURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
            if let note = LeafspanShortNoteParser.parse(
                markdown: decoded.textNormalizedLF,
                relativePath: relPath,
                modifiedAt: modified
            ) {
                parsedNotes.append(note)
                mergedSourceURLs.append(validatedURL)
            }
        }

        guard !parsedNotes.isEmpty else {
            throw LeafspanShortNoteStoreError.noReadableNotes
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
        var trashedOriginalCount = 0
        var failedTrashCount = 0
        var firstTrashErrorMessage: String?
        if removeOriginals {
            let canonicalDest = destination.standardizedFileURL.resolvingSymlinksInPath()
            for url in mergedSourceURLs where url != canonicalDest {
                do {
                    if let trashOriginal {
                        try trashOriginal(url)
                    } else {
                        _ = try LeafspanDocumentTrashManager.moveToTrash(
                            itemURL: url,
                            kind: .markdown,
                            workspaceRoot: workspaceRoot
                        )
                    }
                    trashedOriginalCount += 1
                } catch {
                    failedTrashCount += 1
                    if firstTrashErrorMessage == nil {
                        firstTrashErrorMessage = error.localizedDescription
                    }
                }
            }
        }
        return MergeResult(
            url: destination,
            mergedCount: parsedNotes.count,
            trashedOriginalCount: trashedOriginalCount,
            failedTrashCount: failedTrashCount,
            firstTrashErrorMessage: firstTrashErrorMessage
        )
    }

    /// Normalize a relative path for protected-note matching:
    /// trims leading/trailing slashes and unwraps iCloud placeholder names (`.foo.md.icloud` -> `foo.md`).
    public static func normalizedProtectedRelativePath(_ rawPath: String) -> String {
        let normalized = rawPath
            .replacingOccurrences(of: "\\", with: "/")
            .split(separator: "/", omittingEmptySubsequences: true)
            .map { component -> String in
                var segment = String(component)
                if segment.hasPrefix("."), segment.lowercased().hasSuffix(".icloud") {
                    segment.removeFirst()
                    segment.removeLast(".icloud".count)
                }
                return segment
            }
        return normalized.joined(separator: "/").precomposedStringWithCanonicalMapping
    }

    public static func isProtectedRelativePath(
        _ relativePath: String,
        protectedFilePaths: Set<String>
    ) -> Bool {
        guard !protectedFilePaths.isEmpty else { return false }
        let candidate = normalizedProtectedRelativePath(relativePath).lowercased()
        guard !candidate.isEmpty else { return false }
        for rawProtected in protectedFilePaths {
            let protected = normalizedProtectedRelativePath(rawProtected).lowercased()
            guard !protected.isEmpty else { continue }
            if candidate == protected || candidate.hasPrefix(protected + "/") {
                return true
            }
        }
        return false
    }

    public static func unprotectedEntries(
        _ entries: [Entry],
        protectedFilePaths: Set<String>
    ) -> [Entry] {
        guard !protectedFilePaths.isEmpty else { return entries }
        return entries.filter { !isProtectedRelativePath($0.note.relativePath, protectedFilePaths: protectedFilePaths) }
    }

    public static func hasLegacyQuickCapture(in workspaceRoot: URL?) -> Bool {
        guard let root = workspaceRoot else { return false }
        let legacyURL = root.appendingPathComponent("Quick Capture.md")
        guard case .success(let validated) = LeafspanPathSecurity.validateContainedURL(
            legacyURL,
            in: root,
            allowSymlinks: false
        ) else {
            return false
        }
        return FileManager.default.fileExists(atPath: validated.path)
    }

    @discardableResult
    public static func migrateLegacyQuickCaptureIfNeeded(workspaceRoot: URL) throws -> Int {
        let legacyURL = workspaceRoot.appendingPathComponent("Quick Capture.md")
        let placeholderURL = LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: legacyURL)
        let hasFileOrPlaceholder = FileManager.default.fileExists(atPath: legacyURL.path)
            || isSymbolicLink(at: legacyURL)
            || FileManager.default.fileExists(atPath: placeholderURL.path)
        guard hasFileOrPlaceholder else {
            return 0
        }
        let validatedLegacyURL = try LeafspanPathSecurity.validateContainedURL(
            legacyURL,
            in: workspaceRoot,
            allowSymlinks: false
        ).get()
        let decoded = try readDecodedShortNote(from: validatedLegacyURL)
        let drafts = LeafspanShortNoteParser.splitLegacyQuickCapture(decoded.textNormalizedLF)
        guard !drafts.isEmpty else { return 0 }

        let folder = try ensureShortNotesDirectory(in: workspaceRoot)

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

        let archiveURL = LeafspanWorkspacePathUtilities.uniqueDestinationURL(
            directory: workspaceRoot,
            baseName: "Quick Capture (Migrated)",
            pathExtension: "md"
        )
        try LeafspanCoordinatedFileIO.coordinatedMove(from: validatedLegacyURL, to: archiveURL)
        return drafts.count
    }

    private static func ensureShortNotesDirectory(in workspaceRoot: URL) throws -> URL {
        let folder = workspaceRoot.appendingPathComponent(LeafspanShortNoteParser.folderName, isDirectory: true)
        if FileManager.default.fileExists(atPath: folder.path) || isSymbolicLink(at: folder) {
            return try LeafspanPathSecurity.validateContainedURL(folder, in: workspaceRoot, allowSymlinks: false).get()
        }
        try LeafspanCoordinatedFileIO.coordinatedCreateDirectory(
            at: folder,
            withIntermediateDirectories: true
        )
        return folder
    }

    private static func normalizedFolderPrefix(_ path: String) -> String {
        if path == "/" { return "/" }
        return path.hasSuffix("/") ? path : path + "/"
    }

    private static func relativePath(for url: URL, workspaceRoot: URL) -> String {
        let stdPath = url.standardizedFileURL.path
        let stdPrefix = normalizedFolderPrefix(workspaceRoot.standardizedFileURL.path)
        if stdPath.hasPrefix(stdPrefix) {
            return String(stdPath.dropFirst(stdPrefix.count))
        }
        let canonicalPath = url.standardizedFileURL.resolvingSymlinksInPath().path
        let canonicalPrefix = normalizedFolderPrefix(workspaceRoot.standardizedFileURL.resolvingSymlinksInPath().path)
        if canonicalPath.hasPrefix(canonicalPrefix) {
            return String(canonicalPath.dropFirst(canonicalPrefix.count))
        }
        return url.lastPathComponent
    }

    private static func isSymbolicLink(at url: URL) -> Bool {
        if let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey]),
           values.isSymbolicLink == true {
            return true
        }
        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           let type = attrs[.type] as? FileAttributeType,
           type == .typeSymbolicLink {
            return true
        }
        return false
    }

    private static func readDecodedShortNote(from url: URL) throws -> LeafspanDecodedText {
        let standardized = url.standardizedFileURL
        if isSymbolicLink(at: standardized) {
            throw LeafspanPathSecurityError.symlinkDetected(standardized.path)
        }
        guard !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: standardized) else {
            throw LeafspanFrontmatterTagError.evictedPlaceholder
        }
        let data = try LeafspanCoordinatedFileIO.coordinatedRead(from: standardized)
        switch LeafspanTextEncodingPolicy.decode(data) {
        case .success(let decoded):
            return decoded
        case .failure(let error):
            throw error
        }
    }

    private static func decodeUTF16Prefix(_ data: Data, encoding: String.Encoding) -> String {
        let evenLength = data.count - (data.count % 2)
        guard evenLength >= 2 else { return "" }
        let slice = data.prefix(evenLength)
        if let decoded = String(data: slice, encoding: encoding) {
            return decoded
        }
        if evenLength >= 4, let trimmed = String(data: slice.dropLast(2), encoding: encoding) {
            return trimmed
        }
        return ""
    }

    private static func readTextIfShortNoteCandidate(url: URL, isInShortNotesFolder: Bool) -> String? {
        if isInShortNotesFolder {
            guard let data = try? LeafspanCoordinatedFileIO.coordinatedRead(from: url),
                  case .success(let decoded) = LeafspanTextEncodingPolicy.decode(data) else {
                return nil
            }
            return decoded.textNormalizedLF
        }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let prefixData = (try? handle.read(upToCount: 4096)) ?? Data()
        guard !prefixData.isEmpty else { return nil }

        let prefixText: String
        if prefixData.starts(with: [0xFF, 0xFE]) {
            prefixText = decodeUTF16Prefix(prefixData, encoding: .utf16LittleEndian)
        } else if prefixData.starts(with: [0xFE, 0xFF]) {
            prefixText = decodeUTF16Prefix(prefixData, encoding: .utf16BigEndian)
        } else if prefixData.contains(0x00) {
            return nil
        } else {
            prefixText = String(decoding: prefixData, as: UTF8.self)
        }

        var prefix = prefixText
        if prefix.hasPrefix("\u{FEFF}") {
            prefix.removeFirst()
        }
        let trimmedPrefix = prefix.drop(while: { $0 == " " || $0 == "\t" })
        guard trimmedPrefix.hasPrefix("---"), prefix.localizedCaseInsensitiveContains("short-note") else {
            return nil
        }
        guard let data = try? LeafspanCoordinatedFileIO.coordinatedRead(from: url),
              case .success(let decoded) = LeafspanTextEncodingPolicy.decode(data) else {
            return nil
        }
        return decoded.textNormalizedLF
    }
}
