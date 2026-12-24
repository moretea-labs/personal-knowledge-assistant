import Testing
@testable import LeafspanShared
import Foundation

@Suite("WikiLink Autocomplete Boundaries")
struct WikiLinkAutocompleteBoundaryTests {
    @Test("Maps document kind icons, extension stripping, and insertion markdown")
    func mapsDocumentKindsAndExtensions() {
        let root = URL(fileURLWithPath: "/tmp/LeafspanVault", isDirectory: true)
        let cases: [(name: String, kind: LeafspanDocumentKind, expectedIcon: String, expectedTarget: String, expectedTitle: String)] = [
            ("Notes/Guide.MD", .markdown, "doc.text", "Notes/Guide", "Guide"),
            ("Notes/Spec.markdown", .markdown, "doc.text", "Notes/Spec", "Spec"),
            ("Papers/Book.pdf", .pdf, "doc.richtext", "Papers/Book.pdf", "Book"),
            ("Ink/Sketch.leafink", .handwritten, "pencil.and.scribble", "Ink/Sketch.leafink", "Sketch"),
            ("Maps/Ideas.leafmap", .mindMap, "point.3.connected.trianglepath.dotted", "Maps/Ideas.leafmap", "Ideas"),
            ("Assets/Diagram.png", .image, "photo", "Assets/Diagram.png", "Diagram"),
        ]

        for item in cases {
            let url = root.appendingPathComponent(item.name)
            let doc = LeafspanDocument(url: url, kind: item.kind)
            let candidate = LeafspanWikiLinkCandidate(document: doc, workspaceRoot: root)
            #expect(candidate.symbolName == item.expectedIcon)
            #expect(candidate.linkTarget == item.expectedTarget)
            #expect(candidate.title == item.expectedTitle)
            #expect(candidate.relativePath == item.name)
            #expect(candidate.id == item.name)
            #expect(candidate.insertionMarkdown == "[[\(item.expectedTarget)]]")
        }
    }

    @Test("Handles nil root, sibling prefix mismatch, and parentFolder edge cases")
    func handlesRelativePathAndParentFolderBoundaries() {
        let root = URL(fileURLWithPath: "/tmp/Vault", isDirectory: true)
        let sibling = URL(fileURLWithPath: "/tmp/Vault2/Secret.md")
        #expect(LeafspanWikiLinkCandidate.relativePath(for: sibling, root: root) == "Secret.md")

        let nested = URL(fileURLWithPath: "/tmp/Vault/Area/Note.md")
        #expect(LeafspanWikiLinkCandidate.relativePath(for: nested, root: nil) == "Note.md")
        #expect(LeafspanWikiLinkCandidate.relativePath(for: nested, root: root) == "Area/Note.md")

        let rootTrailingSlash = URL(fileURLWithPath: "/tmp/Vault/", isDirectory: true)
        #expect(LeafspanWikiLinkCandidate.relativePath(for: nested, root: rootTrailingSlash) == "Area/Note.md")

        #expect(LeafspanWikiLinkCandidate(title: "Root", relativePath: "Root.md", linkTarget: "Root").parentFolder == nil)
        #expect(LeafspanWikiLinkCandidate(title: "Dot", relativePath: "./Dot.md", linkTarget: "Dot").parentFolder == nil)
        #expect(LeafspanWikiLinkCandidate(title: "Deep", relativePath: "A/B/Deep.md", linkTarget: "A/B/Deep").parentFolder == "A/B")
    }

    @Test("Rejects out-of-range caret offsets and short line prefixes")
    func rejectsInvalidCaretOffsets() {
        let text = "[[Alpha"
        #expect(LeafspanWikiLinkParser.activeQuery(in: text, caretUTF16Offset: -1) == nil)
        #expect(LeafspanWikiLinkParser.activeQuery(in: text, caretUTF16Offset: 0) == nil)
        #expect(LeafspanWikiLinkParser.activeQuery(in: text, caretUTF16Offset: 1) == nil)
        #expect(LeafspanWikiLinkParser.activeQuery(in: text, caretUTF16Offset: (text as NSString).length + 1) == nil)

        let multiLine = "[[Previous\n["
        #expect(LeafspanWikiLinkParser.activeQuery(in: multiLine, caretUTF16Offset: (multiLine as NSString).length) == nil)

        for separator in ["\r\n", "\r", "\n", "\u{0085}", "\u{2028}", "\u{2029}"] {
            let splitQuery = "[[Alpha\(separator)Beta"
            #expect(LeafspanWikiLinkParser.activeQuery(in: splitQuery, caretUTF16Offset: (splitQuery as NSString).length) == nil)
        }
        let singleLine = "[[Alpha Beta"
        #expect(LeafspanWikiLinkParser.activeQuery(in: singleLine, caretUTF16Offset: (singleLine as NSString).length)?.query == "Alpha Beta")
    }

    @Test("Stops at pipe alias, handles multiple/nested brackets, and trims query whitespace")
    func handlesDelimitersAndMultipleBrackets() {
        let piped = "See [[Target|Alias"
        #expect(LeafspanWikiLinkParser.activeQuery(in: piped, caretUTF16Offset: (piped as NSString).length) == nil)

        let afterClosed = "Compare [[First]] with [[  Second  "
        let qAfter = LeafspanWikiLinkParser.activeQuery(in: afterClosed, caretUTF16Offset: (afterClosed as NSString).length)
        #expect(qAfter?.query == "Second")
        #expect((afterClosed as NSString).substring(with: qAfter!.replaceRangeUTF16) == "[[  Second  ")

        let nested = "[[Outer [[Inner"
        let qNested = LeafspanWikiLinkParser.activeQuery(in: nested, caretUTF16Offset: (nested as NSString).length)
        #expect(qNested?.query == "Inner")
        #expect(qNested?.replaceRangeUTF16 == NSRange(location: 8, length: 7))

        let singleClosing = "See [[Note]"
        let caretBeforeSingle = ("See [[Note" as NSString).length
        let qSingle = LeafspanWikiLinkParser.activeQuery(in: singleClosing, caretUTF16Offset: caretBeforeSingle)
        #expect(qSingle?.query == "Note")
        #expect(qSingle?.replaceRangeUTF16 == NSRange(location: 4, length: 6))

        let afterClosingBrackets = "See [[Note]]"
        #expect(LeafspanWikiLinkParser.activeQuery(in: afterClosingBrackets, caretUTF16Offset: (afterClosingBrackets as NSString).length) == nil)
    }

    @Test("Respects escaped backticks and double-backslash before inline code spans")
    func handlesBackslashBacktickEscapes() {
        let escapedTick = #"Literal \` [[Live"#
        let qEscaped = LeafspanWikiLinkParser.activeQuery(in: escapedTick, caretUTF16Offset: (escapedTick as NSString).length)
        #expect(qEscaped?.query == "Live")

        let doubleBackslashCode = #"Code \\` [[Hidden"#
        #expect(LeafspanWikiLinkParser.activeQuery(in: doubleBackslashCode, caretUTF16Offset: (doubleBackslashCode as NSString).length) == nil)
    }

    @Test("Guards negative and zero limits on both empty and non-empty queries")
    func guardsLimitBoundaries() {
        let candidates = [
            LeafspanWikiLinkCandidate(title: "Gamma", relativePath: "Gamma.md", linkTarget: "Gamma"),
            LeafspanWikiLinkCandidate(title: "Alpha", relativePath: "Alpha.md", linkTarget: "Alpha"),
            LeafspanWikiLinkCandidate(title: "Beta", relativePath: "Beta.md", linkTarget: "Beta"),
        ]

        #expect(LeafspanWikiLinkMatcher.rank(candidates: candidates, query: "", limit: 0).isEmpty)
        #expect(LeafspanWikiLinkMatcher.rank(candidates: candidates, query: "", limit: -3).isEmpty)
        #expect(LeafspanWikiLinkMatcher.rank(candidates: candidates, query: "a", limit: 0).isEmpty)
        #expect(LeafspanWikiLinkMatcher.rank(candidates: candidates, query: "a", limit: -1).isEmpty)

        let topTwo = LeafspanWikiLinkMatcher.rank(candidates: candidates, query: "   ", limit: 2)
        #expect(topTwo.map(\.title) == ["Alpha", "Beta"])
    }

    @Test("Ranks exact > prefix > title contains > path contains with case-insensitive exclusion")
    func ranksAllScoreTiersAndExcludesCaseInsensitively() {
        let candidates = [
            LeafspanWikiLinkCandidate(title: "Overview", relativePath: "core/Overview.md", linkTarget: "core/Overview"),
            LeafspanWikiLinkCandidate(title: "My Core Guide", relativePath: "Guides/My Core Guide.md", linkTarget: "Guides/My Core Guide"),
            LeafspanWikiLinkCandidate(title: "Core Engine", relativePath: "Notes/Core Engine.md", linkTarget: "Notes/Core Engine"),
            LeafspanWikiLinkCandidate(title: "Core", relativePath: "Core.md", linkTarget: "Core"),
            LeafspanWikiLinkCandidate(title: "Hidden", relativePath: "CORE/Hidden.md", linkTarget: "CORE/Hidden"),
        ]

        let ranked = LeafspanWikiLinkMatcher.rank(
            candidates: candidates,
            query: "  CORE  ",
            excludingRelativePath: "core/hidden.md"
        )
        #expect(ranked.map(\.title) == ["Core", "Core Engine", "My Core Guide", "Overview"])

        let unmatched = LeafspanWikiLinkMatcher.rank(candidates: candidates, query: "zzzz-no-match")
        #expect(unmatched.isEmpty)
    }
}
