import Foundation
import Testing
@testable import LeafspanShared

@Suite("Slash Commands Boundary Tests")
struct SlashCommandsBoundaryTests {
    @Test("fromToken resolves every documented alias case-insensitively and rejects unknown tokens")
    func fromTokenAllAliasesAndRejections() {
        let expectedMappings: [(String, LeafspanSlashCommand)] = [
            ("/h1", .heading1),
            ("/HEADING1", .heading1),
            ("/h2", .heading2),
            ("/h3", .heading3),
            ("/todo", .todo),
            ("/TASK", .todo),
            ("/code", .codeBlock),
            ("/Fence", .codeBlock),
            ("/callout", .callout),
            ("/NOTE", .callout),
            ("/date", .date),
            ("/Today", .date),
            ("/flow", .flowchart),
            ("/FLOWCHART", .flowchart),
            ("/Mermaid", .flowchart),
            ("/seq", .sequence),
            ("/SEQUENCE", .sequence),
            ("/arch", .architecture),
            ("/Architecture", .architecture),
            ("/state", .state),
            ("/STATE", .state),
            ("/mindmap", .mindmap),
            ("/MIND", .mindmap),
            ("/canvas", .interactiveCanvas),
            ("/LeafNote", .interactiveCanvas),
            ("/DRAW", .interactiveCanvas),
            ("/table", .table),
            ("/TBL", .table),
            ("/math", .mathBlock),
            ("/LaTeX", .mathBlock),
            ("/TEX", .mathBlock),
            ("/link", .wikilink),
            ("/WIKI", .wikilink),
        ]

        for (token, expected) in expectedMappings {
            #expect(LeafspanSlashCommand.fromToken(token) == expected)
        }

        let rejected = ["", "/", "flow", "//flow", "/flow ", "/flow/", "/unknown", " /flow"]
        for token in rejected {
            #expect(LeafspanSlashCommand.fromToken(token) == nil)
        }
    }

    @Test("All cases expose consistent metadata, aliases, and localized snippets")
    func caseMetadataAndSnippetsConsistency() {
        for command in LeafspanSlashCommand.allCases {
            #expect(command.id == command.rawValue)
            #expect(command.primaryToken.hasPrefix("/"))
            #expect(LeafspanSlashCommand.fromToken(command.primaryToken) == command)
            #expect(command.searchableAliases.contains(command.primaryToken))
            #expect(!command.symbolName.isEmpty)
            #expect(!command.localizedTitle(chinese: false).isEmpty)
            #expect(!command.localizedTitle(chinese: true).isEmpty)
            #expect(!command.localizedTitle(language: .japanese).isEmpty)

            for alias in command.searchableAliases {
                #expect(LeafspanSlashCommand.fromToken(alias) == command)
            }

            if command == .interactiveCanvas {
                #expect(command.mermaidTemplate == nil)
                #expect(command.expansionSnippet(chinese: false) == nil)
                #expect(command.expansionSnippet(chinese: true) == nil)
                #expect(command.expansionSnippet(language: .japanese) == nil)
            } else {
                let en = command.expansionSnippet(chinese: false)
                let zh = command.expansionSnippet(chinese: true)
                let ja = command.expansionSnippet(language: .japanese)
                #expect(en?.isEmpty == false)
                #expect(zh?.isEmpty == false)
                #expect(ja?.isEmpty == false)
            }
        }
    }

    @Test("suggestions(matchingPrefix:) handles case folding, multi-alias overlap, and non-slash input")
    func suggestionsFilteringBoundaries() {
        #expect(LeafspanSlashCommand.suggestions(matchingPrefix: "").isEmpty)
        #expect(LeafspanSlashCommand.suggestions(matchingPrefix: "flow").isEmpty)
        #expect(LeafspanSlashCommand.suggestions(matchingPrefix: "/zzz").isEmpty)
        #expect(LeafspanSlashCommand.suggestions(matchingPrefix: "/flow ").isEmpty)
        #expect(LeafspanSlashCommand.suggestions(matchingPrefix: "/") == LeafspanSlashCommand.allCases)

        #expect(LeafspanSlashCommand.suggestions(matchingPrefix: "/S") == [.sequence, .state])
        #expect(LeafspanSlashCommand.suggestions(matchingPrefix: "/M") == [.mathBlock, .flowchart, .mindmap])
        #expect(LeafspanSlashCommand.suggestions(matchingPrefix: "/LA") == [.mathBlock])
        #expect(LeafspanSlashCommand.suggestions(matchingPrefix: "/L") == [.mathBlock, .interactiveCanvas, .wikilink])
        #expect(LeafspanSlashCommand.suggestions(matchingPrefix: "/T") == [.todo, .table, .mathBlock, .callout, .date])
        #expect(LeafspanSlashCommand.suggestions(matchingPrefix: "/H") == [.heading1, .heading2, .heading3])
        #expect(LeafspanSlashCommand.suggestions(matchingPrefix: "/C") == [.todo, .codeBlock, .callout, .interactiveCanvas])
        #expect(LeafspanSlashCommand.suggestions(matchingPrefix: "/D") == [.date, .interactiveCanvas])
        #expect(LeafspanSlashCommand.suggestions(matchingPrefix: "/W") == [.wikilink])
        #expect(LeafspanSlashCommand.suggestions(matchingPrefix: "/数式") == [.mathBlock])
    }

    @Test("match and activePrefixQuery reject out-of-bounds and short caret offsets")
    func caretBoundsGuards() {
        let doc = "/flow"
        let length = (doc as NSString).length

        #expect(LeafspanSlashCommandParser.match(in: doc, caretUTF16Offset: -1) == nil)
        #expect(LeafspanSlashCommandParser.match(in: doc, caretUTF16Offset: 0) == nil)
        #expect(LeafspanSlashCommandParser.match(in: doc, caretUTF16Offset: 1) == nil)
        #expect(LeafspanSlashCommandParser.match(in: doc, caretUTF16Offset: length + 1) == nil)

        #expect(LeafspanSlashCommandParser.activePrefixQuery(in: doc, caretUTF16Offset: -1) == nil)
        #expect(LeafspanSlashCommandParser.activePrefixQuery(in: doc, caretUTF16Offset: 0) == nil)
        #expect(LeafspanSlashCommandParser.activePrefixQuery(in: doc, caretUTF16Offset: length + 1) == nil)

        let bareSlashQuery = LeafspanSlashCommandParser.activePrefixQuery(in: "/", caretUTF16Offset: 1)
        #expect(bareSlashQuery?.prefix == "/")
        #expect(bareSlashQuery?.tokenRangeUTF16 == NSRange(location: 0, length: 1))
        #expect(bareSlashQuery?.suggestions == LeafspanSlashCommand.allCases)
        #expect(LeafspanSlashCommandParser.match(in: "/", caretUTF16Offset: 1) == nil)
    }

    @Test("match preserves rawToken casing and handles mid-line carets cleanly")
    func rawTokenCasingAndMidLineCaret() {
        let doc = "Intro /FLOW trailing text"
        let ns = doc as NSString
        let caret = ns.range(of: "/FLOW").location + 5

        let match = LeafspanSlashCommandParser.match(in: doc, caretUTF16Offset: caret)
        #expect(match?.command == .flowchart)
        #expect(match?.rawToken == "/FLOW")
        #expect(ns.substring(with: match!.tokenRangeUTF16) == "/FLOW")

        let partialCaret = ns.range(of: "/FLOW").location + 3
        #expect(LeafspanSlashCommandParser.match(in: doc, caretUTF16Offset: partialCaret) == nil)
        let prefixQuery = LeafspanSlashCommandParser.activePrefixQuery(in: doc, caretUTF16Offset: partialCaret)
        #expect(prefixQuery?.prefix == "/FL")
        #expect(prefixQuery?.suggestions == [.flowchart, .interactiveCanvas])
    }

    @Test("Whitespace delimiters trigger commands while attached punctuation or CJK suppresses them")
    func delimiterBoundaries() {
        let allowed = [
            "\t/table",
            "\u{3000}/math",
            "line1\r\n/seq",
            "alpha   /wiki",
        ]
        for text in allowed {
            let len = (text as NSString).length
            #expect(LeafspanSlashCommandParser.match(in: text, caretUTF16Offset: len) != nil)
        }

        let suppressed = [
            "a/flow",
            "(/flow",
            "中文/flow",
            "foo:/table",
            "path/to/math",
            "   ",
        ]
        for text in suppressed {
            let len = (text as NSString).length
            #expect(LeafspanSlashCommandParser.match(in: text, caretUTF16Offset: len) == nil)
            #expect(LeafspanSlashCommandParser.activePrefixQuery(in: text, caretUTF16Offset: len) == nil)
        }
    }

    @Test("UTF-16 range remains exact after multi-scalar emoji and CJK prefixes")
    func utf16OffsetsAfterSurrogatePairs() {
        let doc = "第一行\r\n🎯🧪 中文 /DRAW"
        let ns = doc as NSString
        let match = LeafspanSlashCommandParser.match(in: doc, caretUTF16Offset: ns.length)

        #expect(match?.command == .interactiveCanvas)
        #expect(match?.rawToken == "/DRAW")
        #expect(ns.substring(with: match!.tokenRangeUTF16) == "/DRAW")
        #expect(match?.tokenRangeUTF16.length == 5)
    }

    @Test("Bare slash after closed inline code span stays active while unclosed span suppresses it")
    func inlineCodeSpanBoundaryForBareSlash() {
        let closed = "Use `x` /"
        let closedQuery = LeafspanSlashCommandParser.activePrefixQuery(in: closed, caretUTF16Offset: (closed as NSString).length)
        #expect(closedQuery?.prefix == "/")
        #expect(closedQuery?.suggestions == LeafspanSlashCommand.allCases)

        let unclosed = "Use `x /"
        #expect(LeafspanSlashCommandParser.activePrefixQuery(in: unclosed, caretUTF16Offset: (unclosed as NSString).length) == nil)
    }
}
