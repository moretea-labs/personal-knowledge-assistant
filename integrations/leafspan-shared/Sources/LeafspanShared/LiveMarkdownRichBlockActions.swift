import Foundation

/// Cross-platform pure helpers for Live Markdown rich-block tray actions
/// (duplicating rich blocks cleanly in place and computing collapsed summaries).
public enum LeafspanLiveRichBlockActions {
    public struct DuplicateResult: Equatable, Sendable {
        public let updatedText: String
        public let insertedRange: NSRange

        public init(updatedText: String, insertedRange: NSRange) {
            self.updatedText = updatedText
            self.insertedRange = insertedRange
        }
    }

    /// Duplicates `block` immediately after its current UTF-16 range, separated by a blank line
    /// (`\n\n`) so the cloned block parses as an independent rich block.
    public static func duplicatingBlock(
        _ block: LeafspanLiveRichBlock,
        in source: String
    ) -> DuplicateResult? {
        let ns = source as NSString
        guard block.range.location >= 0,
              block.range.length > 0,
              NSMaxRange(block.range) <= ns.length else {
            return nil
        }

        let rawSlice = ns.substring(with: block.range)
        let trimmedSlice = rawSlice.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedSlice.isEmpty else { return nil }

        let insertionOffset = NSMaxRange(block.range)
        let separator = "\n\n"
        let insertionText = separator + rawSlice
        let updatedText = ns.replacingCharacters(
            in: NSRange(location: insertionOffset, length: 0),
            with: insertionText
        )
        let insertedRange = NSRange(
            location: insertionOffset + (separator as NSString).length,
            length: (rawSlice as NSString).length
        )
        return DuplicateResult(updatedText: updatedText, insertedRange: insertedRange)
    }

    /// Returns a compact single-line preview summary shown when a rich-block card is collapsed.
    public static func collapsedSummary(
        for kind: LeafspanLiveRichBlockKind,
        rawSource: String
    ) -> String {
        switch kind {
        case .table(let table):
            let cols = table.headers.count
            let rows = table.rows.count
            let headerPreview = table.headers
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .prefix(3)
                .joined(separator: " · ")
            if headerPreview.isEmpty {
                return "\(cols)×\(rows)"
            }
            return "\(cols)×\(rows) · \(truncate(headerPreview, limit: 40))"

        case .mermaid(let source):
            let lines = source
                .split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && !$0.hasPrefix("%%") }
            guard let first = lines.first else { return "Mermaid" }
            let preview = truncate(first, limit: 40)
            return lines.count > 1 ? "\(preview) (\(lines.count))" : preview

        case .math(let source):
            let compact = source
                .split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            return compact.isEmpty ? "LaTeX" : truncate(compact, limit: 48)

        case .image(let alt, let path):
            let cleanedAlt = alt.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleanedAlt.isEmpty {
                return truncate(cleanedAlt, limit: 48)
            }
            return truncate(LeafspanMarkdownAttachmentDestination.decodedDisplayFileName(path), limit: 48)

        case .leafnoteEmbed(let path, let pageIndex, let caption):
            let base = caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? LeafspanMarkdownAttachmentDestination.decodedDisplayFileName(path, strippingExtension: true)
                : caption.trimmingCharacters(in: .whitespacesAndNewlines)
            let suffix = pageIndex > 0 ? " · P\(pageIndex + 1)" : ""
            return truncate(base + suffix, limit: 48)
        }
    }

    private static func truncate(_ text: String, limit: Int) -> String {
        guard text.count > limit, limit > 1 else { return text }
        return String(text.prefix(limit - 1)).trimmingCharacters(in: .whitespaces) + "…"
    }
}

public extension LeafspanCalloutKind {
    /// Canonical SF Symbol icon name for callout badges/headers across macOS and iPadOS.
    var symbolName: String {
        switch self {
        case .note: return "info.circle.fill"
        case .tip: return "lightbulb.fill"
        case .important: return "exclamationmark.bubble.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .caution: return "flame.fill"
        }
    }
}
