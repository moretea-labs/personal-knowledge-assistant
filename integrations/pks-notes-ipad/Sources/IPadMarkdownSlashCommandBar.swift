import Foundation
import LeafspanShared
import SwiftUI

typealias IPadMarkdownSlashCommandKind = LeafspanSlashCommand

extension IPadMarkdownSlashCommandKind {
    static var math: LeafspanSlashCommand { .mathBlock }

    var title: String {
        localizedTitle(language: LeafspanStudyLanguage.resolve())
    }
}

struct IPadMarkdownSlashCommandQuery: Equatable, Sendable {
    let query: String
    let replaceRangeUTF16: NSRange
}

enum IPadMarkdownSlashCommandEngine {
    static func isoDateString(from date: Date) -> String {
        LeafspanSlashCommand.isoDateString(from: date)
    }

    /// Detects an active `/` slash command immediately preceding `caretUTF16Offset`
    /// using the shared `LeafspanSlashCommandParser` and `LeafspanMarkdownCursorContext`.
    static func activeQuery(
        in text: String,
        caretUTF16Offset: Int,
        language: LeafspanStudyLanguage = .english
    ) -> IPadMarkdownSlashCommandQuery? {
        guard let prefixQuery = LeafspanSlashCommandParser.activePrefixQuery(
            in: text,
            caretUTF16Offset: caretUTF16Offset,
            language: language
        ) else {
            return nil
        }
        let queryBody = prefixQuery.prefix.hasPrefix("/")
            ? String(prefixQuery.prefix.dropFirst())
            : prefixQuery.prefix
        return IPadMarkdownSlashCommandQuery(
            query: queryBody,
            replaceRangeUTF16: prefixQuery.tokenRangeUTF16
        )
    }

    static func filteredCommands(
        for query: String,
        language: LeafspanStudyLanguage = .english,
        includeInteractiveCanvas: Bool = true,
        limit: Int = IPadMarkdownSlashCommandKind.allCases.count
    ) -> [IPadMarkdownSlashCommandKind] {
        let matches = LeafspanSlashCommand.suggestions(
            matchingQuery: query,
            language: language,
            limit: LeafspanSlashCommand.allCases.count
        )
        let filtered = includeInteractiveCanvas
            ? matches
            : matches.filter { $0 != .interactiveCanvas }
        return Array(filtered.prefix(max(0, limit)))
    }

    static func applying(
        _ command: IPadMarkdownSlashCommandKind,
        to text: String,
        replacing range: NSRange,
        language: LeafspanStudyLanguage = .english,
        now: Date = Date()
    ) -> (updated: String, nextCaretUTF16: Int)? {
        let ns = text as NSString
        guard range.location >= 0, range.length >= 0, NSMaxRange(range) <= ns.length else {
            return nil
        }
        guard let payload = command.expansionPayload(language: language, now: now) else {
            return nil
        }
        let updated = ns.replacingCharacters(in: range, with: payload.markdown)
        let nextCaret = range.location + payload.caretOffsetUTF16
        return (updated, nextCaret)
    }
}

struct IPadMarkdownSlashCommandBar: View {
    @Environment(\.locale) private var locale
    @Binding var text: String
    let selection: NSRange
    let theme: IPadActiveTheme
    var maxColumnWidth: CGFloat? = nil
    var horizontalPadding: CGFloat = 0
    var bottomPadding: CGFloat = 0
    var hasMarkedText: Bool = false
    let onInsertedRange: (NSRange) -> Void
    var onCommitEdit: ((_ before: String, _ after: String, _ caretRange: NSRange) -> Void)? = nil
    var onCreateInteractiveCanvas: (() -> Void)? = nil

    private var studyLanguage: LeafspanStudyLanguage {
        LeafspanStudyLanguage.resolve(locale: locale)
    }

    private var activeQuery: IPadMarkdownSlashCommandQuery? {
        guard selection.length == 0, !hasMarkedText else { return nil }
        return IPadMarkdownSlashCommandEngine.activeQuery(
            in: text,
            caretUTF16Offset: selection.location,
            language: studyLanguage
        )
    }

    private var matchingCommands: [IPadMarkdownSlashCommandKind] {
        guard let activeQuery else { return [] }
        return IPadMarkdownSlashCommandEngine.filteredCommands(
            for: activeQuery.query,
            language: studyLanguage,
            includeInteractiveCanvas: onCreateInteractiveCanvas != nil
        )
    }

    var body: some View {
        if let query = activeQuery, !matchingCommands.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(matchingCommands) { command in
                        Button {
                            insert(command, replacing: query.replaceRangeUTF16)
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: command.symbolName)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(theme.accent)
                                Text(command.localizedTitle(language: studyLanguage))
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(theme.ink)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(theme.surface))
                            .overlay(
                                Capsule().strokeBorder(theme.accent.opacity(0.25), lineWidth: 0.75)
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("leafspan.slash.command.\(command.id)")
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
            .accessibilityIdentifier("leafspan.slash.command.bar")
        }
    }

    private func insert(_ command: IPadMarkdownSlashCommandKind, replacing range: NSRange) {
        guard !hasMarkedText else { return }
        let before = text
        if command == .interactiveCanvas {
            let ns = before as NSString
            guard range.location >= 0, range.length >= 0, NSMaxRange(range) <= ns.length else { return }
            let stripped = ns.replacingCharacters(in: range, with: "")
            let caretRange = NSRange(location: range.location, length: 0)
            if let onCommitEdit {
                onCommitEdit(before, stripped, caretRange)
            } else {
                text = stripped
                onInsertedRange(caretRange)
            }
            onCreateInteractiveCanvas?()
            return
        }
        guard let result = IPadMarkdownSlashCommandEngine.applying(
            command,
            to: before,
            replacing: range,
            language: studyLanguage
        ) else {
            return
        }
        let caretRange = NSRange(location: result.nextCaretUTF16, length: 0)
        if let onCommitEdit {
            onCommitEdit(before, result.updated, caretRange)
        } else {
            text = result.updated
            onInsertedRange(caretRange)
        }
    }
}
