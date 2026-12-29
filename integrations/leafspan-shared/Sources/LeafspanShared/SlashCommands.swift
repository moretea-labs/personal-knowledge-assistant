import Foundation

/// Result of expanding a slash command, including the replacement Markdown and
/// the UTF-16 caret offset relative to the start of the inserted snippet.
public struct LeafspanSlashExpansionPayload: Sendable, Equatable {
    public let markdown: String
    public let caretOffsetUTF16: Int

    public init(markdown: String, caretOffsetUTF16: Int) {
        self.markdown = markdown
        self.caretOffsetUTF16 = caretOffsetUTF16
    }
}

/// Inline slash commands supported across Leafspan macOS and iPad Markdown editors.
/// Triggered when the user types `/token` at the start of a line or after
/// whitespace and presses Tab or Return (or taps a suggestion pill on iPad).
public enum LeafspanSlashCommand: String, CaseIterable, Sendable, Equatable {
    case heading1
    case heading2
    case heading3
    case todo
    case table
    case codeBlock
    case mathBlock
    case callout
    case date
    case flowchart
    case sequence
    case architecture
    case state
    case mindmap
    case interactiveCanvas
    case wikilink

    public var mermaidTemplate: LeafspanMermaidTemplate? {
        switch self {
        case .flowchart: return .flowchart
        case .sequence: return .sequence
        case .architecture: return .architecture
        case .state: return .state
        case .mindmap: return .mindmap
        default: return nil
        }
    }

    public static func fromToken(_ rawToken: String) -> LeafspanSlashCommand? {
        switch rawToken.lowercased() {
        case "/h1", "/heading1":
            return .heading1
        case "/h2", "/heading2":
            return .heading2
        case "/h3", "/heading3":
            return .heading3
        case "/todo", "/task", "/check":
            return .todo
        case "/table", "/tbl":
            return .table
        case "/code", "/codeblock", "/fence":
            return .codeBlock
        case "/math", "/latex", "/tex":
            return .mathBlock
        case "/callout", "/note", "/tip":
            return .callout
        case "/date", "/today":
            return .date
        case "/flow", "/flowchart", "/mermaid":
            return .flowchart
        case "/seq", "/sequence":
            return .sequence
        case "/arch", "/architecture":
            return .architecture
        case "/state":
            return .state
        case "/mindmap", "/mind":
            return .mindmap
        case "/canvas", "/leafnote", "/draw":
            return .interactiveCanvas
        case "/link", "/wiki":
            return .wikilink
        default:
            return nil
        }
    }

    public static func isoDateString(from date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    public func expansionPayload(
        language: LeafspanStudyLanguage,
        now: Date = Date()
    ) -> LeafspanSlashExpansionPayload? {
        if let template = mermaidTemplate {
            let md = template.markdownSnippet(language: language)
            return LeafspanSlashExpansionPayload(markdown: md, caretOffsetUTF16: (md as NSString).length)
        }
        switch self {
        case .heading1:
            return LeafspanSlashExpansionPayload(markdown: "# ", caretOffsetUTF16: 2)
        case .heading2:
            return LeafspanSlashExpansionPayload(markdown: "## ", caretOffsetUTF16: 3)
        case .heading3:
            return LeafspanSlashExpansionPayload(markdown: "### ", caretOffsetUTF16: 4)
        case .todo:
            return LeafspanSlashExpansionPayload(markdown: "- [ ] ", caretOffsetUTF16: 6)
        case .table:
            let md: String
            switch language {
            case .english:
                md = "| Column 1 | Column 2 | Column 3 |\n| :--- | :--- | :--- |\n|  |  |  |"
            case .simplifiedChinese, .japanese:
                md = "| 列 1 | 列 2 | 列 3 |\n| :--- | :--- | :--- |\n|  |  |  |"
            }
            return LeafspanSlashExpansionPayload(markdown: md, caretOffsetUTF16: (md as NSString).length)
        case .codeBlock:
            let md = "```\n\n```"
            return LeafspanSlashExpansionPayload(markdown: md, caretOffsetUTF16: ("```\n" as NSString).length)
        case .mathBlock:
            let md = "$$\n\n$$"
            return LeafspanSlashExpansionPayload(markdown: md, caretOffsetUTF16: ("$$\n" as NSString).length)
        case .callout:
            let md = "> [!NOTE]\n> "
            return LeafspanSlashExpansionPayload(markdown: md, caretOffsetUTF16: (md as NSString).length)
        case .date:
            let md = Self.isoDateString(from: now)
            return LeafspanSlashExpansionPayload(markdown: md, caretOffsetUTF16: (md as NSString).length)
        case .wikilink:
            return LeafspanSlashExpansionPayload(markdown: "[[]]", caretOffsetUTF16: 2)
        case .interactiveCanvas, .flowchart, .sequence, .architecture, .state, .mindmap:
            return nil
        }
    }

    public func expansionSnippet(language: LeafspanStudyLanguage, now: Date = Date()) -> String? {
        expansionPayload(language: language, now: now)?.markdown
    }

    public func expansionSnippet(chinese: Bool) -> String? {
        expansionSnippet(language: chinese ? .simplifiedChinese : .english)
    }
}

public struct LeafspanSlashCommandMatch: Sendable, Equatable {
    public let command: LeafspanSlashCommand
    public let tokenRangeUTF16: NSRange
    public let rawToken: String

    public init(command: LeafspanSlashCommand, tokenRangeUTF16: NSRange, rawToken: String) {
        self.command = command
        self.tokenRangeUTF16 = tokenRangeUTF16
        self.rawToken = rawToken
    }
}

public enum LeafspanSlashCommandParser {
    /// Detects a complete slash command immediately preceding `caretUTF16Offset`
    /// on the current line, ignoring YAML frontmatter, CommonMark fenced code
    /// blocks, and inline code spans. Requires the `/` to be at the start of the
    /// line or immediately preceded by whitespace so URLs (`https://...`) and
    /// paths (`foo/flow`) never trigger accidentally.
    public static func match(
        in text: String,
        caretUTF16Offset: Int
    ) -> LeafspanSlashCommandMatch? {
        guard let hit = trailingSlashToken(in: text, caretUTF16Offset: caretUTF16Offset, minPrefixLength: 2),
              let command = LeafspanSlashCommand.fromToken(hit.token) else {
            return nil
        }
        return LeafspanSlashCommandMatch(command: command, tokenRangeUTF16: hit.rangeUTF16, rawToken: hit.token)
    }

    /// Returns `true` when `caretUTF16Offset` falls inside YAML frontmatter,
    /// a fenced code block, or an inline code span on the current line.
    public static func isCursorInProtectedMarkdownContext(
        in text: String,
        caretUTF16Offset: Int
    ) -> Bool {
        let ns = text as NSString
        guard caretUTF16Offset >= 0, caretUTF16Offset <= ns.length else { return false }
        let lineRange = ns.lineRange(for: NSRange(location: caretUTF16Offset, length: 0))
        let prefixLength = caretUTF16Offset - lineRange.location
        let linePrefix = prefixLength > 0
            ? ns.substring(with: NSRange(location: lineRange.location, length: prefixLength))
            : ""
        if LeafspanMarkdownCursorContext.isCaretInFrontmatterOrCodeFence(
            in: ns,
            caretUTF16Offset: caretUTF16Offset,
            currentLineStartUTF16: lineRange.location,
            currentLinePrefix: linePrefix
        ) {
            return true
        }
        return LeafspanMarkdownCursorContext.isInsideInlineCodeSpan(in: linePrefix)
    }

    static func trailingSlashToken(
        in text: String,
        caretUTF16Offset: Int,
        minPrefixLength: Int
    ) -> (token: String, rangeUTF16: NSRange)? {
        let ns = text as NSString
        guard caretUTF16Offset >= minPrefixLength, caretUTF16Offset <= ns.length else { return nil }

        let lineRange = ns.lineRange(for: NSRange(location: caretUTF16Offset, length: 0))
        let prefixLength = caretUTF16Offset - lineRange.location
        guard prefixLength >= minPrefixLength else { return nil }

        let linePrefix = ns.substring(with: NSRange(location: lineRange.location, length: prefixLength))
        var tokenStartInPrefix = linePrefix.endIndex
        while tokenStartInPrefix > linePrefix.startIndex {
            let prev = linePrefix.index(before: tokenStartInPrefix)
            if linePrefix[prev].isWhitespace {
                break
            }
            tokenStartInPrefix = prev
        }

        let token = String(linePrefix[tokenStartInPrefix..<linePrefix.endIndex])
        guard token.hasPrefix("/") else { return nil }

        if LeafspanMarkdownCursorContext.isCaretInFrontmatterOrCodeFence(
            in: ns,
            caretUTF16Offset: caretUTF16Offset,
            currentLineStartUTF16: lineRange.location,
            currentLinePrefix: linePrefix
        ) {
            return nil
        }
        if LeafspanMarkdownCursorContext.isInsideInlineCodeSpan(in: linePrefix) {
            return nil
        }

        let tokenUTF16Len = (token as NSString).length
        let range = NSRange(location: caretUTF16Offset - tokenUTF16Len, length: tokenUTF16Len)
        return (token, range)
    }
}

extension LeafspanSlashCommand: Identifiable {
    public var id: String { rawValue }

    public var primaryToken: String {
        switch self {
        case .heading1: return "/h1"
        case .heading2: return "/h2"
        case .heading3: return "/h3"
        case .todo: return "/todo"
        case .table: return "/table"
        case .codeBlock: return "/code"
        case .mathBlock: return "/math"
        case .callout: return "/callout"
        case .date: return "/date"
        case .flowchart: return "/flow"
        case .sequence: return "/seq"
        case .architecture: return "/arch"
        case .state: return "/state"
        case .mindmap: return "/mindmap"
        case .interactiveCanvas: return "/canvas"
        case .wikilink: return "/link"
        }
    }

    public var symbolName: String {
        if let template = mermaidTemplate {
            return template.symbolName
        }
        switch self {
        case .heading1: return "textformat.size.larger"
        case .heading2: return "textformat.size"
        case .heading3: return "textformat.size.smaller"
        case .todo: return "checklist"
        case .table: return "tablecells"
        case .codeBlock: return "chevron.left.forwardslash.chevron.right"
        case .mathBlock: return "function"
        case .callout: return "quote.bubble"
        case .date: return "calendar"
        case .interactiveCanvas: return "plus.rectangle.on.rectangle"
        case .wikilink: return "link"
        case .flowchart, .sequence, .architecture, .state, .mindmap: return "sparkles"
        }
    }

    public func localizedTitle(language: LeafspanStudyLanguage) -> String {
        if let template = mermaidTemplate {
            return template.localizedTitle(language: language)
        }
        let titles = Self.nonMermaidTitles[self]
        switch language {
        case .english: return titles?.en ?? primaryToken
        case .simplifiedChinese: return titles?.zh ?? primaryToken
        case .japanese: return titles?.ja ?? primaryToken
        }
    }

    private static let nonMermaidTitles: [LeafspanSlashCommand: (en: String, zh: String, ja: String)] = [
        .heading1: ("Heading 1", "一级标题", "見出し 1"),
        .heading2: ("Heading 2", "二级标题", "見出し 2"),
        .heading3: ("Heading 3", "三级标题", "見出し 3"),
        .todo: ("Task", "待办任务", "タスク"),
        .table: ("Table (3×2)", "表格 (3×2)", "テーブル (3×2)"),
        .codeBlock: ("Code Block", "代码块", "コードブロック"),
        .mathBlock: ("Math Block", "公式块", "数式ブロック"),
        .callout: ("Callout", "提示框", "コールアウト"),
        .date: ("Today's Date", "今日日期", "今日の日付"),
        .interactiveCanvas: ("New Interactive Flowchart Canvas", "新建并嵌入交互式流程图画布", "新しいインタラクティブ図キャンバス"),
        .wikilink: ("Cross-Document Link [[]]", "插入跨文档双链 [[]]", "ドキュメントリンク [[]]"),
    ]

    public func localizedTitle(chinese: Bool) -> String {
        localizedTitle(language: chinese ? .simplifiedChinese : .english)
    }

    public var searchableAliases: [String] {
        switch self {
        case .heading1: return ["/h1", "/heading1"]
        case .heading2: return ["/h2", "/heading2"]
        case .heading3: return ["/h3", "/heading3"]
        case .todo: return ["/todo", "/task", "/check"]
        case .table: return ["/table", "/tbl"]
        case .codeBlock: return ["/code", "/codeblock", "/fence"]
        case .mathBlock: return ["/math", "/latex", "/tex"]
        case .callout: return ["/callout", "/note", "/tip"]
        case .date: return ["/date", "/today"]
        case .flowchart: return ["/flow", "/flowchart", "/mermaid"]
        case .sequence: return ["/seq", "/sequence"]
        case .architecture: return ["/arch", "/architecture"]
        case .state: return ["/state"]
        case .mindmap: return ["/mindmap", "/mind"]
        case .interactiveCanvas: return ["/canvas", "/leafnote", "/draw"]
        case .wikilink: return ["/link", "/wiki"]
        }
    }

    public var searchableKeywords: [String] {
        switch self {
        case .heading1: return ["heading", "title", "一级标题", "标题", "見出し"]
        case .heading2: return ["heading", "subtitle", "二级标题", "小标题", "見出し"]
        case .heading3: return ["heading", "三级标题", "見出し"]
        case .todo: return ["checkbox", "checklist", "待办", "任务", "タスク", "チェック"]
        case .table: return ["grid", "表格", "表", "テーブル"]
        case .codeBlock: return ["snippet", "代码", "代码块", "コード"]
        case .mathBlock: return ["formula", "equation", "公式", "数学", "数式"]
        case .callout: return ["quote", "提示", "引用", "コールアウト", "注釈"]
        case .date: return ["time", "日期", "今天", "日付", "今日"]
        case .flowchart: return ["diagram", "流程图", "フローチャート", "図"]
        case .sequence: return ["时序图", "シーケンス図"]
        case .architecture: return ["系统架构图", "架构", "構成図", "アーキテクチャ"]
        case .state: return ["状态机", "状態遷移図", "ステート"]
        case .mindmap: return ["思维导图", "导图", "マインドマップ"]
        case .interactiveCanvas: return ["whiteboard", "sketch", "画布", "白板", "キャンバス", "ホワイトボード"]
        case .wikilink: return ["双链", "链接", "リンク", "ウィキリンク"]
        }
    }

    public static func suggestions(matchingPrefix rawPrefix: String) -> [LeafspanSlashCommand] {
        let lower = rawPrefix.lowercased()
        guard lower.hasPrefix("/"), !lower.contains(where: \.isWhitespace) else { return [] }
        if lower == "/" {
            return Self.allCases
        }
        let stripped = String(lower.dropFirst())
        let hasNonASCII = stripped.unicodeScalars.contains { !$0.isASCII }
        return Self.allCases.filter { cmd in
            if cmd.searchableAliases.contains(where: { $0.hasPrefix(lower) }) {
                return true
            }
            if hasNonASCII {
                return cmd.searchableKeywords.contains(where: { $0.lowercased().contains(stripped) })
                    || LeafspanStudyLanguage.allCases.contains {
                        cmd.localizedTitle(language: $0).lowercased().contains(stripped)
                    }
            }
            return false
        }
    }

    public static func suggestions(
        matchingQuery rawQuery: String,
        language: LeafspanStudyLanguage = .english,
        limit: Int = Self.allCases.count
    ) -> [LeafspanSlashCommand] {
        guard limit > 0 else { return [] }
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normalized = trimmed.hasPrefix("/") ? String(trimmed.dropFirst()) : trimmed
        guard !normalized.isEmpty else {
            return Array(Self.allCases.prefix(limit))
        }

        let allowsSubstring = normalized.count >= 2 || normalized.unicodeScalars.contains { !$0.isASCII }
        var prefixMatches: [LeafspanSlashCommand] = []
        var substringMatches: [LeafspanSlashCommand] = []

        for command in Self.allCases {
            let aliasTokens = command.searchableAliases.map { String($0.dropFirst()) }
            let haystack = ([command.rawValue, command.localizedTitle(language: language)] + aliasTokens + command.searchableKeywords)
                .map { $0.lowercased() }
            if haystack.contains(where: { $0.hasPrefix(normalized) }) {
                prefixMatches.append(command)
            } else if allowsSubstring, haystack.contains(where: { $0.contains(normalized) }) {
                substringMatches.append(command)
            }
        }

        return Array((prefixMatches + substringMatches).prefix(limit))
    }
}

public struct LeafspanSlashPrefixQuery: Sendable, Equatable {
    public let prefix: String
    public let tokenRangeUTF16: NSRange
    public let suggestions: [LeafspanSlashCommand]

    public init(prefix: String, tokenRangeUTF16: NSRange, suggestions: [LeafspanSlashCommand]) {
        self.prefix = prefix
        self.tokenRangeUTF16 = tokenRangeUTF16
        self.suggestions = suggestions
    }
}

public extension LeafspanSlashCommandParser {
    /// Detects an in-progress `/` slash query immediately preceding `caretUTF16Offset`
    /// (including bare `/`) for live autocomplete popover presentation.
    static func activePrefixQuery(
        in text: String,
        caretUTF16Offset: Int,
        language: LeafspanStudyLanguage = .english
    ) -> LeafspanSlashPrefixQuery? {
        guard let hit = trailingSlashToken(in: text, caretUTF16Offset: caretUTF16Offset, minPrefixLength: 1) else {
            return nil
        }
        let suggestions: [LeafspanSlashCommand]
        if hit.token == "/" {
            suggestions = LeafspanSlashCommand.allCases
        } else {
            let queryBody = String(hit.token.dropFirst())
            suggestions = LeafspanSlashCommand.suggestions(matchingQuery: queryBody, language: language)
        }
        guard !suggestions.isEmpty else { return nil }
        return LeafspanSlashPrefixQuery(prefix: hit.token, tokenRangeUTF16: hit.rangeUTF16, suggestions: suggestions)
    }
}
