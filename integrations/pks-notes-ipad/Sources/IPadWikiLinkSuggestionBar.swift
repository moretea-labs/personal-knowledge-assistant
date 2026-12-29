import LeafspanShared
import SwiftUI

struct IPadWikiLinkSuggestionBar: View {
    @Binding var text: String
    let selection: NSRange
    let candidates: [LeafspanWikiLinkCandidate]
    let currentNoteURL: URL?
    let workspaceRoot: URL?
    let theme: IPadActiveTheme
    var maxColumnWidth: CGFloat? = nil
    var horizontalPadding: CGFloat = 0
    var bottomPadding: CGFloat = 0
    var hasMarkedText: Bool = false
    let onInsertedRange: (NSRange) -> Void
    var onCommitEdit: ((_ before: String, _ after: String, _ caretRange: NSRange) -> Void)? = nil

    private var activeQuery: LeafspanWikiLinkQuery? {
        guard selection.length == 0, !hasMarkedText else { return nil }
        return LeafspanWikiLinkParser.activeQuery(in: text, caretUTF16Offset: selection.location)
    }

    private var rankedCandidates: [LeafspanWikiLinkCandidate] {
        guard let activeQuery else { return [] }
        let currentRel = currentNoteURL.map { LeafspanWikiLinkCandidate.relativePath(for: $0, root: workspaceRoot) }
        return LeafspanWikiLinkMatcher.rank(
            candidates: candidates,
            query: activeQuery.query,
            excludingRelativePath: currentRel,
            limit: 6
        )
    }

    private var duplicateTitles: Set<String> {
        var counts: [String: Int] = [:]
        for c in rankedCandidates {
            counts[c.title, default: 0] += 1
        }
        return Set(counts.filter { $0.value > 1 }.keys)
    }

    var body: some View {
        if let query = activeQuery, !rankedCandidates.isEmpty {
            let duplicates = duplicateTitles
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(rankedCandidates) { candidate in
                        Button {
                            insert(candidate, replacing: query.replaceRangeUTF16)
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: candidate.symbolName)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(theme.accent)
                                Text(candidate.title)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(theme.ink)
                                    .lineLimit(1)
                                if duplicates.contains(candidate.title), let folder = candidate.parentFolder {
                                    Text(folder)
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(theme.mutedInk)
                                        .lineLimit(1)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                Capsule().fill(theme.surface)
                            )
                            .overlay(
                                Capsule().strokeBorder(theme.accent.opacity(0.25), lineWidth: 0.75)
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("leafspan.wikilink.suggestion.\(candidate.id)")
                    }
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 6)
            }
            .transition(.opacity)
            .frame(maxWidth: maxColumnWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.horizontal, horizontalPadding)
            .padding(.bottom, bottomPadding)
        }
    }

    static func applying(
        _ candidate: LeafspanWikiLinkCandidate,
        to text: String,
        replacing range: NSRange
    ) -> (updated: String, nextCaretUTF16: Int)? {
        let ns = text as NSString
        guard range.location >= 0, range.length >= 0, NSMaxRange(range) <= ns.length else {
            return nil
        }
        let replacement = candidate.insertionMarkdown
        let updated = ns.replacingCharacters(in: range, with: replacement)
        let caret = range.location + (replacement as NSString).length
        return (updated, caret)
    }

    private func insert(_ candidate: LeafspanWikiLinkCandidate, replacing range: NSRange) {
        guard !hasMarkedText else { return }
        let before = text
        guard let result = Self.applying(candidate, to: before, replacing: range) else { return }
        let caretRange = NSRange(location: result.nextCaretUTF16, length: 0)
        if let onCommitEdit {
            onCommitEdit(before, result.updated, caretRange)
        } else {
            text = result.updated
            onInsertedRange(caretRange)
        }
    }
}
