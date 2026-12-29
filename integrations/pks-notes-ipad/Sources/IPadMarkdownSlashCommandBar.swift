import Foundation
import LeafspanShared
import SwiftUI

enum IPadMarkdownSlashCommandKind: String, CaseIterable, Identifiable, Sendable {
    case heading1
    case heading2
    case heading3
    case todo
    case table
    case codeBlock
    case math
    case callout
    case date

    var id: String { rawValue }

    var title: String {
        switch self {
        case .heading1: String(localized: "Heading 1")
        case .heading2: String(localized: "Heading 2")
        case .heading3: String(localized: "Heading 3")
        case .todo: String(localized: "Task")
        case .table: String(localized: "Table")
        case .codeBlock: String(localized: "Code Block")
        case .math: String(localized: "Math Block")
        case .callout: String(localized: "Callout")
        case .date: String(localized: "Today's Date")
        }
    }

    var symbolName: String {
        switch self {
        case .heading1: "textformat.size.larger"
        case .heading2: "textformat.size"
        case .heading3: "textformat.size.smaller"
        case .todo: "checklist"
        case .table: "tablecells"
        case .codeBlock: "chevron.left.forwardslash.chevron.right"
        case .math: "function"
        case .callout: "quote.bubble"
        case .date: "calendar"
        }
    }

    var keywords: [String] {
        switch self {
        case .heading1: ["h1", "heading", "title", "一级标题", "标题"]
        case .heading2: ["h2", "heading", "subtitle", "二级标题", "小标题"]
        case .heading3: ["h3", "heading", "三级标题"]
        case .todo: ["todo", "task", "check", "checkbox", "待办", "任务"]
        case .table: ["table", "grid", "表格"]
        case .codeBlock: ["code", "block", "fence", "snippet", "代码", "代码块"]
        case .math: ["math", "latex", "formula", "equation", "公式", "数学"]
        case .callout: ["callout", "note", "tip", "quote", "提示", "引用"]
        case .date: ["date", "today", "time", "日期", "今天"]
        }
    }

    func insertionPayload(now: Date = Date()) -> (markdown: String, caretOffsetUTF16: Int) {
        switch self {
        case .heading1:
            let md = "# "
            return (md, (md as NSString).length)
        case .heading2:
            let md = "## "
            return (md, (md as NSString).length)
        case .heading3:
            let md = "### "
            return (md, (md as NSString).length)
        case .todo:
            let md = "- [ ] "
            return (md, (md as NSString).length)
        case .table:
            let md = "| Column 1 | Column 2 |\n| --- | --- |\n|  |  |"
            return (md, (md as NSString).length)
        case .codeBlock:
            let md = "```\n\n```"
            return (md, ("```\n" as NSString).length)
        case .math:
            let md = "$$\n\n$$"
            return (md, ("$$\n" as NSString).length)
        case .callout:
            let md = "> [!NOTE]\n> "
            return (md, (md as NSString).length)
        case .date:
            let formatted = IPadMarkdownSlashCommandEngine.isoDateString(from: now)
            return (formatted, (formatted as NSString).length)
        }
    }
}

struct IPadMarkdownSlashCommandQuery: Equatable, Sendable {
    let query: String
    let replaceRangeUTF16: NSRange
}

enum IPadMarkdownSlashCommandEngine {
    static func isoDateString(from date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    /// Detects an active `/` slash command immediately preceding `caretUTF16Offset`.
    /// Only triggers when `/` is at the start of the text/line or preceded by whitespace,
    /// avoiding URLs (`https://...`) and file paths (`foo/bar`).
    static func activeQuery(in text: String, caretUTF16Offset: Int) -> IPadMarkdownSlashCommandQuery? {
        let ns = text as NSString
        guard caretUTF16Offset > 0, caretUTF16Offset <= ns.length else { return nil }

        let lookbackLimit = min(caretUTF16Offset, 24)
        var slashLocation: Int?

        for step in 1...lookbackLimit {
            let idx = caretUTF16Offset - step
            let codeUnit = ns.character(at: idx)
            if codeUnit == 0x2F { // '/'
                slashLocation = idx
                break
            }
            if let scalar = UnicodeScalar(codeUnit), CharacterSet.whitespacesAndNewlines.contains(scalar) {
                return nil
            }
            if codeUnit == 0x5B || codeUnit == 0x5D { // '[' or ']'
                return nil
            }
        }

        guard let slashLoc = slashLocation else { return nil }

        if slashLoc > 0 {
            let prevUnit = ns.character(at: slashLoc - 1)
            guard let prevScalar = UnicodeScalar(prevUnit),
                  CharacterSet.whitespacesAndNewlines.contains(prevScalar) else {
                return nil
            }
        }

        let queryStart = slashLoc + 1
        let queryRange = NSRange(location: queryStart, length: caretUTF16Offset - queryStart)
        let query = ns.substring(with: queryRange)
        guard !LeafspanSlashCommandParser.isCursorInProtectedMarkdownContext(
            in: text,
            caretUTF16Offset: caretUTF16Offset
        ) else {
            return nil
        }
        let replaceRange = NSRange(location: slashLoc, length: caretUTF16Offset - slashLoc)
        return IPadMarkdownSlashCommandQuery(query: query, replaceRangeUTF16: replaceRange)
    }

    static func filteredCommands(
        for query: String,
        limit: Int = IPadMarkdownSlashCommandKind.allCases.count
    ) -> [IPadMarkdownSlashCommandKind] {
        guard limit > 0 else { return [] }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let all = IPadMarkdownSlashCommandKind.allCases
        guard !trimmed.isEmpty else {
            return Array(all.prefix(limit))
        }

        var prefixMatches: [IPadMarkdownSlashCommandKind] = []
        var substringMatches: [IPadMarkdownSlashCommandKind] = []

        for command in all {
            let haystack = ([command.rawValue, command.title] + command.keywords).map { $0.lowercased() }
            if haystack.contains(where: { $0.hasPrefix(trimmed) }) {
                prefixMatches.append(command)
            } else if haystack.contains(where: { $0.contains(trimmed) }) {
                substringMatches.append(command)
            }
        }

        return Array((prefixMatches + substringMatches).prefix(limit))
    }

    static func applying(
        _ command: IPadMarkdownSlashCommandKind,
        to text: String,
        replacing range: NSRange,
        now: Date = Date()
    ) -> (updated: String, nextCaretUTF16: Int)? {
        let ns = text as NSString
        guard range.location >= 0, range.length >= 0, NSMaxRange(range) <= ns.length else {
            return nil
        }
        let payload = command.insertionPayload(now: now)
        let updated = ns.replacingCharacters(in: range, with: payload.markdown)
        let nextCaret = range.location + payload.caretOffsetUTF16
        return (updated, nextCaret)
    }
}

struct IPadMarkdownSlashCommandBar: View {
    @Binding var text: String
    let selection: NSRange
    let theme: IPadActiveTheme
    var maxColumnWidth: CGFloat? = nil
    var horizontalPadding: CGFloat = 0
    var bottomPadding: CGFloat = 0
    var hasMarkedText: Bool = false
    let onInsertedRange: (NSRange) -> Void
    var onCommitEdit: ((_ before: String, _ after: String, _ caretRange: NSRange) -> Void)? = nil

    private var activeQuery: IPadMarkdownSlashCommandQuery? {
        guard selection.length == 0, !hasMarkedText else { return nil }
        return IPadMarkdownSlashCommandEngine.activeQuery(in: text, caretUTF16Offset: selection.location)
    }

    private var matchingCommands: [IPadMarkdownSlashCommandKind] {
        guard let activeQuery else { return [] }
        return IPadMarkdownSlashCommandEngine.filteredCommands(for: activeQuery.query)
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
                                Text(command.title)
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
        guard let result = IPadMarkdownSlashCommandEngine.applying(command, to: before, replacing: range) else {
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
