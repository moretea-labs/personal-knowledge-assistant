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
    case wikilink

    public var mermaidTemplate: LeafspanMermaidTemplate? {
        switch self {
        case .flowchart: return .flowchart
        case .sequence: return .sequence
        case .architecture: return .architecture
        case .state: return .state
        case .mindmap: return .mindmap
        case .interactiveCanvas, .wikilink: return nil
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
    /// on the current line. Requires the `/` to be at the start of the line or
    /// immediately preceded by whitespace so URLs (`https://...`) and paths
    /// (`foo/flow`) never trigger accidentally.
    public static func match(
        in text: String,
        caretUTF16Offset: Int
    ) -> LeafspanSlashCommandMatch? {
        let ns = text as NSString
        guard caretUTF16Offset > 1, caretUTF16Offset <= ns.length else { return nil }

        let lineRange = ns.lineRange(for: NSRange(location: caretUTF16Offset, length: 0))
        let prefixLength = caretUTF16Offset - lineRange.location
        guard prefixLength >= 2 else { return nil }

        let linePrefix = ns.substring(with: NSRange(location: lineRange.location, length: prefixLength))
        var tokenStartInPrefix = linePrefix.endIndex
        while tokenStartInPrefix > linePrefix.startIndex {
            let prev = linePrefix.index(before: tokenStartInPrefix)
            let ch = linePrefix[prev]
            if ch.isWhitespace {
                break
            }
            tokenStartInPrefix = prev
        }

        let token = String(linePrefix[tokenStartInPrefix..<linePrefix.endIndex])
        guard token.hasPrefix("/"),
              let command = LeafspanSlashCommand.fromToken(token) else {
            return nil
        }

        let tokenUTF16Len = (token as NSString).length
        let range = NSRange(location: caretUTF16Offset - tokenUTF16Len, length: tokenUTF16Len)
        return LeafspanSlashCommandMatch(command: command, tokenRangeUTF16: range, rawToken: token)
    }
}
