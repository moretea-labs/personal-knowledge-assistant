import Foundation

public enum LeafspanStudyLanguage: String, Codable, Equatable, Sendable, CaseIterable {
    case english = "en"
    case simplifiedChinese = "zh-Hans"
    case japanese = "ja"

    public static func resolve(preferredLanguages: [String] = Locale.preferredLanguages) -> LeafspanStudyLanguage {
        for raw in preferredLanguages {
            let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if lower.hasPrefix("ja") { return .japanese }
            if lower.hasPrefix("zh") { return .simplifiedChinese }
            if lower.hasPrefix("en") { return .english }
        }
        return .english
    }

    public static func resolve(locale: Locale) -> LeafspanStudyLanguage {
        if let code = locale.language.languageCode?.identifier, !code.isEmpty {
            return resolve(preferredLanguages: [code])
        }
        return resolve(preferredLanguages: [locale.identifier])
    }

    public func localized(en: String, zh: String, ja: String) -> String {
        switch self {
        case .english: return en
        case .simplifiedChinese: return zh
        case .japanese: return ja
        }
    }
}

public enum LeafspanPDFHighlightKind: String, Codable, Equatable, Sendable {
    case highlight
    case underline
    case strikeOut
    case note

    public init(annotationType: String?) {
        switch annotationType {
        case "Underline": self = .underline
        case "StrikeOut": self = .strikeOut
        case "Text": self = .note
        default: self = .highlight
        }
    }

    public func label(language: LeafspanStudyLanguage) -> String {
        switch (self, language) {
        case (.highlight, .english): return "Highlight"
        case (.highlight, .simplifiedChinese): return "高亮"
        case (.highlight, .japanese): return "ハイライト"
        case (.underline, .english): return "Underline"
        case (.underline, .simplifiedChinese): return "下划线"
        case (.underline, .japanese): return "下線"
        case (.strikeOut, .english): return "Strikethrough"
        case (.strikeOut, .simplifiedChinese): return "删除线"
        case (.strikeOut, .japanese): return "取り消し線"
        case (.note, .english): return "Note"
        case (.note, .simplifiedChinese): return "批注"
        case (.note, .japanese): return "メモ"
        }
    }

    public func label(chinese: Bool) -> String {
        label(language: chinese ? .simplifiedChinese : .english)
    }
}

public enum LeafspanPDFHighlightReviewCardContent: Equatable, Sendable {
    case excerptWithNote(excerpt: String, note: String)
    case excerptOnly(excerpt: String)
    case noteOnly(note: String)

    public init(entry: LeafspanPDFHighlightDigestEntry) {
        let excerpt = entry.excerpt.trimmingCharacters(in: .whitespacesAndNewlines)
        let note = entry.note?.trimmingCharacters(in: .whitespacesAndNewlines)
        if !excerpt.isEmpty, let note, !note.isEmpty {
            self = .excerptWithNote(excerpt: excerpt, note: note)
        } else if !excerpt.isEmpty {
            self = .excerptOnly(excerpt: excerpt)
        } else {
            self = .noteOnly(note: note ?? "")
        }
    }

    public var canRevealNote: Bool {
        if case .excerptWithNote = self { return true }
        return false
    }

    public var isNoteOnly: Bool {
        if case .noteOnly = self { return true }
        return false
    }

    public var primaryText: String {
        switch self {
        case .excerptWithNote(let excerpt, _), .excerptOnly(let excerpt):
            return excerpt
        case .noteOnly(let note):
            return note
        }
    }

    public var revealedNoteText: String? {
        if case .excerptWithNote(_, let note) = self { return note }
        return nil
    }
}

public struct LeafspanPDFHighlightDigestEntry: Identifiable, Equatable, Sendable {
    public let id: String
    public let pageNumber: Int
    public let kind: LeafspanPDFHighlightKind
    public let excerpt: String
    public let note: String?
    public let citationLink: String?

    public init(
        id: String,
        pageNumber: Int,
        kind: LeafspanPDFHighlightKind = .highlight,
        excerpt: String,
        note: String? = nil,
        citationLink: String? = nil
    ) {
        self.id = id
        self.pageNumber = max(1, pageNumber)
        self.kind = kind
        self.excerpt = excerpt.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedNote = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.note = (trimmedNote?.isEmpty == false) ? trimmedNote : nil
        let trimmedLink = citationLink?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.citationLink = (trimmedLink?.isEmpty == false) ? trimmedLink : nil
    }

    public var hasContent: Bool {
        !excerpt.isEmpty || note != nil
    }
}

public enum LeafspanPDFDigestDestinationResolution: Equatable, Sendable {
    case cloudUnavailable
    case writeDirect(URL)
    case existingConflict(existingURL: URL, newCopyURL: URL, isCloudPlaceholder: Bool)
}

public enum LeafspanPDFHighlightDigestFormatter {
    private static func sanitizedDigestStem(for pdfURL: URL) -> String {
        let baseTitle = pdfURL.deletingPathExtension().lastPathComponent
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return baseTitle.isEmpty ? "PDF" : baseTitle
    }

    private static func digestCandidateExists(at url: URL, fileManager: FileManager) -> Bool {
        fileManager.fileExists(atPath: url.path)
            || LeafspanCloudFileInspector.hasEvictedPlaceholder(at: url, fileManager: fileManager)
    }

    public static func defaultDigestURL(
        for pdfURL: URL,
        directory: URL? = nil
    ) -> URL {
        let targetDir = directory ?? pdfURL.deletingLastPathComponent()
        return targetDir.appendingPathComponent("\(sanitizedDigestStem(for: pdfURL)) - Digest.md")
    }

    public static func uniqueDigestURL(
        for pdfURL: URL,
        directory: URL? = nil,
        fileManager: FileManager = .default
    ) -> URL {
        let targetDir = directory ?? pdfURL.deletingLastPathComponent()
        let stem = sanitizedDigestStem(for: pdfURL)
        var candidate = defaultDigestURL(for: pdfURL, directory: targetDir)
        var counter = 2
        while digestCandidateExists(at: candidate, fileManager: fileManager) {
            candidate = targetDir.appendingPathComponent("\(stem) - Digest \(counter).md")
            counter += 1
        }
        return candidate
    }

    public static func resolveDigestDestination(
        for pdfURL: URL,
        directory: URL? = nil,
        fileManager: FileManager = .default
    ) -> LeafspanPDFDigestDestinationResolution {
        if LeafspanCloudFileInspector.hasEvictedPlaceholder(at: pdfURL, fileManager: fileManager) {
            return .cloudUnavailable
        }
        let defaultURL = defaultDigestURL(for: pdfURL, directory: directory)
        let isPlaceholder = LeafspanCloudFileInspector.hasEvictedPlaceholder(at: defaultURL, fileManager: fileManager)
        if isPlaceholder || fileManager.fileExists(atPath: defaultURL.path) {
            return .existingConflict(
                existingURL: defaultURL,
                newCopyURL: uniqueDigestURL(for: pdfURL, directory: directory, fileManager: fileManager),
                isCloudPlaceholder: isPlaceholder
            )
        }
        return .writeDirect(defaultURL)
    }

    public static func markdown(
        title: String,
        entries: [LeafspanPDFHighlightDigestEntry],
        includeNotes: Bool = true,
        localizedChinese: Bool = false
    ) -> String {
        markdown(
            title: title,
            entries: entries,
            includeNotes: includeNotes,
            language: localizedChinese ? .simplifiedChinese : .english
        )
    }

    public static func markdown(
        title: String,
        entries: [LeafspanPDFHighlightDigestEntry],
        includeNotes: Bool = true,
        language: LeafspanStudyLanguage
    ) -> String {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "PDF"
            : title.trimmingCharacters(in: .whitespacesAndNewlines)
        let valid = entries.filter(\.hasContent)
        guard !valid.isEmpty else {
            return "# \(cleanTitle) — \(headingSuffix(language: language))\n\n\(emptyDigestMessage(language: language))\n"
        }

        let grouped = Dictionary(grouping: valid, by: \.pageNumber)
        let sortedPages = grouped.keys.sorted()
        let noteCount = valid.filter { $0.note != nil }.count

        var lines: [String] = [
            "# \(cleanTitle) — \(headingSuffix(language: language))",
            "",
            summaryLine(itemCount: valid.count, pageCount: sortedPages.count, noteCount: noteCount, language: language)
        ]

        for page in sortedPages {
            guard let pageEntries = grouped[page] else { continue }
            lines.append("")
            lines.append(pageHeading(page: page, language: language))
            for entry in pageEntries {
                lines.append("")
                appendEntryLines(entry, includeNotes: includeNotes, language: language, to: &lines)
            }
        }
        lines.append("")
        return lines.joined(separator: "\n")
    }

    private static func headingSuffix(language: LeafspanStudyLanguage) -> String {
        switch language {
        case .english: return "Study Digest"
        case .simplifiedChinese: return "复习提纲"
        case .japanese: return "学習ダイジェスト"
        }
    }

    private static func emptyDigestMessage(language: LeafspanStudyLanguage) -> String {
        switch language {
        case .english: return "No highlights or notes yet."
        case .simplifiedChinese: return "暂无高亮或批注。"
        case .japanese: return "ハイライトやメモはまだありません。"
        }
    }

    private static func summaryLine(itemCount: Int, pageCount: Int, noteCount: Int, language: LeafspanStudyLanguage) -> String {
        switch language {
        case .english:
            let pageWord = pageCount == 1 ? "page" : "pages"
            let itemWord = itemCount == 1 ? "item" : "items"
            let noteWord = noteCount == 1 ? "note" : "notes"
            return "\(itemCount) \(itemWord) across \(pageCount) \(pageWord) · \(noteCount) \(noteWord)"
        case .simplifiedChinese:
            return "共 \(itemCount) 条高亮与批注 · 覆盖 \(pageCount) 页 · \(noteCount) 条备注"
        case .japanese:
            return "\(itemCount) 件のハイライト・メモ · \(pageCount) ページ · メモ \(noteCount) 件"
        }
    }

    private static func pageHeading(page: Int, language: LeafspanStudyLanguage) -> String {
        switch language {
        case .english: return "## Page \(page)"
        case .simplifiedChinese: return "## 第 \(page) 页"
        case .japanese: return "## \(page) ページ"
        }
    }

    private static func notePrefix(language: LeafspanStudyLanguage) -> String {
        switch language {
        case .english: return "Note: "
        case .simplifiedChinese: return "备注："
        case .japanese: return "メモ："
        }
    }

    private static func appendEntryLines(
        _ entry: LeafspanPDFHighlightDigestEntry,
        includeNotes: Bool,
        language: LeafspanStudyLanguage,
        to lines: inout [String]
    ) {
        let bodyText = entry.excerpt.isEmpty ? (entry.note ?? "") : entry.excerpt
        let quotedLines = bodyText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { "> \($0)" }
        if entry.kind != .highlight {
            let badge = entry.kind.label(language: language)
            lines.append("> **[\(badge)]** " + (quotedLines.first.map { String($0.dropFirst(2)) } ?? ""))
            for extra in quotedLines.dropFirst() {
                lines.append(extra)
            }
        } else {
            lines.append(contentsOf: quotedLines)
        }
        if includeNotes, let note = entry.note, !entry.excerpt.isEmpty {
            lines.append("\(notePrefix(language: language))\(note)")
        }
        if let citationLink = entry.citationLink {
            lines.append(citationLink)
        }
    }
}

public struct LeafspanPDFHighlightReviewSession: Equatable, Sendable {
    public private(set) var cards: [LeafspanPDFHighlightDigestEntry]
    public private(set) var queue: [Int]
    public private(set) var reviewedCount: Int = 0
    public private(set) var requeuedCount: Int = 0
    public private(set) var isRevealed: Bool = false

    public init(entries: [LeafspanPDFHighlightDigestEntry]) {
        let valid = entries.filter(\.hasContent)
        self.cards = valid
        self.queue = Array(valid.indices)
    }

    public var totalCount: Int { cards.count }
    public var remainingCount: Int { queue.count }
    public var isComplete: Bool { queue.isEmpty }

    public var currentCard: LeafspanPDFHighlightDigestEntry? {
        guard let head = queue.first, cards.indices.contains(head) else { return nil }
        return cards[head]
    }

    public var progressFraction: Double {
        guard totalCount > 0 else { return 1.0 }
        return min(1.0, max(0.0, Double(reviewedCount) / Double(totalCount)))
    }

    public mutating func reveal() {
        guard !isComplete else { return }
        isRevealed = true
    }

    public mutating func toggleReveal() {
        guard !isComplete else { return }
        isRevealed.toggle()
    }

    public mutating func markGotIt() {
        guard !queue.isEmpty else { return }
        queue.removeFirst()
        reviewedCount += 1
        isRevealed = false
    }

    public mutating func markAgain() {
        guard !queue.isEmpty else { return }
        let head = queue.removeFirst()
        queue.append(head)
        requeuedCount += 1
        isRevealed = false
    }

    public mutating func restart() {
        queue = Array(cards.indices)
        reviewedCount = 0
        requeuedCount = 0
        isRevealed = false
    }

    public mutating func reconciled(with entries: [LeafspanPDFHighlightDigestEntry]) {
        let valid = entries.filter(\.hasContent)
        guard valid != cards else { return }

        var newIndexByID: [String: Int] = [:]
        for (idx, entry) in valid.enumerated() where newIndexByID[entry.id] == nil {
            newIndexByID[entry.id] = idx
        }

        var oldPendingIDs: [String] = []
        var oldPendingIDSet: Set<String> = []
        for idx in queue where cards.indices.contains(idx) {
            let id = cards[idx].id
            if oldPendingIDSet.insert(id).inserted {
                oldPendingIDs.append(id)
            }
        }

        let oldIDSet = Set(cards.map(\.id))
        var nextQueue: [Int] = []
        var seenQueueIDs: Set<String> = []
        for id in oldPendingIDs {
            if let newIdx = newIndexByID[id], seenQueueIDs.insert(id).inserted {
                nextQueue.append(newIdx)
            }
        }
        for (idx, entry) in valid.enumerated() where !oldIDSet.contains(entry.id) {
            if seenQueueIDs.insert(entry.id).inserted {
                nextQueue.append(idx)
            }
        }

        let survivedCompleted = cards.filter { !oldPendingIDSet.contains($0.id) && newIndexByID[$0.id] != nil }.count
        cards = valid
        queue = nextQueue
        reviewedCount = survivedCompleted
        if currentCard == nil {
            isRevealed = false
        }
    }
}
