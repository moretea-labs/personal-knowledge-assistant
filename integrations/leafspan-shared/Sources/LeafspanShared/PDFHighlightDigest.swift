import Foundation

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

    public func label(chinese: Bool) -> String {
        switch self {
        case .highlight: return chinese ? "高亮" : "Highlight"
        case .underline: return chinese ? "下划线" : "Underline"
        case .strikeOut: return chinese ? "删除线" : "Strikethrough"
        case .note: return chinese ? "批注" : "Note"
        }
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

public enum LeafspanPDFHighlightDigestFormatter {
    public static func uniqueDigestURL(
        for pdfURL: URL,
        directory: URL? = nil,
        fileManager: FileManager = .default
    ) -> URL {
        let targetDir = directory ?? pdfURL.deletingLastPathComponent()
        let baseTitle = pdfURL.deletingPathExtension().lastPathComponent
        let sanitizedTitle = baseTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "PDF"
            : baseTitle
        let suffix = " - Digest.md"
        var candidate = targetDir.appendingPathComponent(sanitizedTitle + suffix)
        var counter = 2
        while fileManager.fileExists(atPath: candidate.path) {
            candidate = targetDir.appendingPathComponent("\(sanitizedTitle) - Digest \(counter).md")
            counter += 1
        }
        return candidate
    }

    public static func markdown(
        title: String,
        entries: [LeafspanPDFHighlightDigestEntry],
        includeNotes: Bool = true,
        localizedChinese: Bool = false
    ) -> String {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "PDF"
            : title.trimmingCharacters(in: .whitespacesAndNewlines)
        let valid = entries.filter(\.hasContent)
        guard !valid.isEmpty else {
            let emptyLine = localizedChinese ? "暂无高亮或批注。" : "No highlights or notes yet."
            let headingSuffix = localizedChinese ? "复习提纲" : "Study Digest"
            return "# \(cleanTitle) — \(headingSuffix)\n\n\(emptyLine)\n"
        }

        let grouped = Dictionary(grouping: valid, by: \.pageNumber)
        let sortedPages = grouped.keys.sorted()
        let noteCount = valid.filter { $0.note != nil }.count

        var lines: [String] = []
        if localizedChinese {
            lines.append("# \(cleanTitle) — 复习提纲")
            lines.append("")
            lines.append("共 \(valid.count) 条高亮与批注 · 覆盖 \(sortedPages.count) 页 · \(noteCount) 条备注")
        } else {
            lines.append("# \(cleanTitle) — Study Digest")
            lines.append("")
            let pageWord = sortedPages.count == 1 ? "page" : "pages"
            let highlightWord = valid.count == 1 ? "item" : "items"
            let noteWord = noteCount == 1 ? "note" : "notes"
            lines.append("\(valid.count) \(highlightWord) across \(sortedPages.count) \(pageWord) · \(noteCount) \(noteWord)")
        }

        for page in sortedPages {
            guard let pageEntries = grouped[page] else { continue }
            lines.append("")
            lines.append(localizedChinese ? "## 第 \(page) 页" : "## Page \(page)")
            for entry in pageEntries {
                lines.append("")
                let bodyText = entry.excerpt.isEmpty ? (entry.note ?? "") : entry.excerpt
                let quotedLines = bodyText
                    .replacingOccurrences(of: "\r\n", with: "\n")
                    .split(separator: "\n", omittingEmptySubsequences: false)
                    .map { "> \($0)" }
                if entry.kind != .highlight {
                    let badge = entry.kind.label(chinese: localizedChinese)
                    lines.append("> **[\(badge)]** " + (quotedLines.first.map { String($0.dropFirst(2)) } ?? ""))
                    for extra in quotedLines.dropFirst() {
                        lines.append(extra)
                    }
                } else {
                    lines.append(contentsOf: quotedLines)
                }
                if includeNotes, let note = entry.note, !entry.excerpt.isEmpty {
                    let noteLabel = localizedChinese ? "备注：" : "Note: "
                    lines.append("\(noteLabel)\(note)")
                }
                if let citationLink = entry.citationLink {
                    lines.append(citationLink)
                }
            }
        }
        lines.append("")
        return lines.joined(separator: "\n")
    }
}

public struct LeafspanPDFHighlightReviewSession: Equatable, Sendable {
    public let cards: [LeafspanPDFHighlightDigestEntry]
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
}
