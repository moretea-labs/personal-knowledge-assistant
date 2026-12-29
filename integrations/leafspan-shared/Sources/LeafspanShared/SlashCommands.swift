import Foundation

/// Inline slash commands supported in Leafspan Markdown editors.
/// Triggered when the user types `/token` at the start of a line or after
/// whitespace and presses Tab or Return.
public enum LeafspanSlashCommand: String, CaseIterable, Sendable, Equatable {
    case flowchart
    case sequence
    case architecture
    case state
    case mindmap
    case interactiveCanvas
    case table
    case mathBlock
    case wikilink

    public var mermaidTemplate: LeafspanMermaidTemplate? {
        switch self {
        case .flowchart: return .flowchart
        case .sequence: return .sequence
        case .architecture: return .architecture
        case .state: return .state
        case .mindmap: return .mindmap
        case .interactiveCanvas, .table, .mathBlock, .wikilink: return nil
        }
    }

    public static func fromToken(_ rawToken: String) -> LeafspanSlashCommand? {
        switch rawToken.lowercased() {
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
        case "/table", "/tbl":
            return .table
        case "/math", "/latex", "/tex":
            return .mathBlock
        case "/link", "/wiki":
            return .wikilink
        default:
            return nil
        }
    }

    public func expansionSnippet(chinese: Bool) -> String? {
        if let template = mermaidTemplate {
            return template.markdownSnippet(chinese: chinese)
        }
        switch self {
        case .table:
            return chinese
                ? "| 列 1 | 列 2 | 列 3 |\n| :--- | :--- | :--- |\n|  |  |  |"
                : "| Column 1 | Column 2 | Column 3 |\n| :--- | :--- | :--- |\n|  |  |  |"
        case .mathBlock:
            return "$$\nE = mc^2\n$$"
        case .wikilink:
            return "[[]]"
        case .interactiveCanvas:
            return nil
        default:
            return nil
        }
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
        case .flowchart: return "/flow"
        case .sequence: return "/seq"
        case .architecture: return "/arch"
        case .state: return "/state"
        case .mindmap: return "/mindmap"
        case .interactiveCanvas: return "/canvas"
        case .table: return "/table"
        case .mathBlock: return "/math"
        case .wikilink: return "/link"
        }
    }

    public var symbolName: String {
        if let template = mermaidTemplate {
            return template.symbolName
        }
        switch self {
        case .interactiveCanvas: return "plus.rectangle.on.rectangle"
        case .table: return "tablecells"
        case .mathBlock: return "x.squareroot"
        case .wikilink: return "link"
        default: return "sparkles"
        }
    }

    public func localizedTitle(chinese: Bool) -> String {
        if let template = mermaidTemplate {
            return template.localizedTitle(chinese: chinese)
        }
        switch self {
        case .interactiveCanvas:
            return chinese ? "新建并嵌入交互式流程图画布" : "New Interactive Flowchart Canvas"
        case .table:
            return chinese ? "插入表格 (3×2)" : "Insert Table (3×2)"
        case .mathBlock:
            return chinese ? "插入 LaTeX 公式块" : "Insert LaTeX Math Block"
        case .wikilink:
            return chinese ? "插入跨文档双链 [[]]" : "Insert Cross-Document Link [[]]"
        default:
            return primaryToken
        }
    }

    public var searchableAliases: [String] {
        switch self {
        case .flowchart: return ["/flow", "/flowchart", "/mermaid"]
        case .sequence: return ["/seq", "/sequence"]
        case .architecture: return ["/arch", "/architecture"]
        case .state: return ["/state"]
        case .mindmap: return ["/mindmap", "/mind"]
        case .interactiveCanvas: return ["/canvas", "/leafnote", "/draw"]
        case .table: return ["/table", "/tbl"]
        case .mathBlock: return ["/math", "/latex", "/tex"]
        case .wikilink: return ["/link", "/wiki"]
        }
    }

    public static func suggestions(matchingPrefix rawPrefix: String) -> [LeafspanSlashCommand] {
        let lower = rawPrefix.lowercased()
        guard lower.hasPrefix("/") else { return [] }
        if lower == "/" {
            return Self.allCases
        }
        return Self.allCases.filter { cmd in
            cmd.searchableAliases.contains(where: { $0.hasPrefix(lower) })
        }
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
        caretUTF16Offset: Int
    ) -> LeafspanSlashPrefixQuery? {
        guard let hit = trailingSlashToken(in: text, caretUTF16Offset: caretUTF16Offset, minPrefixLength: 1) else {
            return nil
        }
        let suggestions = LeafspanSlashCommand.suggestions(matchingPrefix: hit.token)
        guard !suggestions.isEmpty else { return nil }
        return LeafspanSlashPrefixQuery(prefix: hit.token, tokenRangeUTF16: hit.rangeUTF16, suggestions: suggestions)
    }
}
