import Testing
@testable import LeafspanShared
import Foundation

@Suite("WikiLink Autocomplete")
struct WikiLinkAutocompleteTests {
    @Test("Detects active [[query and consumes auto-paired closing ]]")
    func detectsActiveQuery() {
        let text = "See [[Leaf"
        let q1 = LeafspanWikiLinkParser.activeQuery(in: text, caretUTF16Offset: (text as NSString).length)
        #expect(q1?.query == "Leaf")
        #expect(q1?.replaceRangeUTF16 == NSRange(location: 4, length: 6))

        let paired = "See [[Leaf]]"
        let caret = ("See [[Leaf" as NSString).length
        let q2 = LeafspanWikiLinkParser.activeQuery(in: paired, caretUTF16Offset: caret)
        #expect(q2?.query == "Leaf")
        #expect(q2?.replaceRangeUTF16 == NSRange(location: 4, length: 8))

        let closed = "See [[Done]] next"
        #expect(LeafspanWikiLinkParser.activeQuery(in: closed, caretUTF16Offset: (closed as NSString).length) == nil)
    }

    @Test("Ranks exact, prefix, and path matches while excluding current note")
    func ranksCandidates() {
        let candidates = [
            LeafspanWikiLinkCandidate(title: "Current", relativePath: "Current.md", linkTarget: "Current"),
            LeafspanWikiLinkCandidate(title: "Swift Concurrency", relativePath: "Notes/Swift Concurrency.md", linkTarget: "Notes/Swift Concurrency"),
            LeafspanWikiLinkCandidate(title: "Swift", relativePath: "Swift.md", linkTarget: "Swift"),
            LeafspanWikiLinkCandidate(title: "Architecture", relativePath: "Swift/Architecture.md", linkTarget: "Swift/Architecture")
        ]
        let ranked = LeafspanWikiLinkMatcher.rank(
            candidates: candidates,
            query: "swift",
            excludingRelativePath: "Current.md"
        )
        #expect(ranked.map(\.title) == ["Swift", "Swift Concurrency", "Architecture"])
    }

    @Test("Detects empty [[]] after /link and ![[ embed prefix")
    func detectsEmptyAndEmbedQueries() {
        let empty = "Link: [[]]"
        let caretInside = ("Link: [[" as NSString).length
        let qEmpty = LeafspanWikiLinkParser.activeQuery(in: empty, caretUTF16Offset: caretInside)
        #expect(qEmpty?.query == "")
        #expect(qEmpty?.replaceRangeUTF16 == NSRange(location: 6, length: 4))

        let embed = "![[Flow"
        let qEmbed = LeafspanWikiLinkParser.activeQuery(in: embed, caretUTF16Offset: (embed as NSString).length)
        #expect(qEmbed?.query == "Flow")
        #expect(qEmbed?.replaceRangeUTF16 == NSRange(location: 1, length: 6))

        let rootCandidate = LeafspanWikiLinkCandidate(title: "Root", relativePath: "Root.md", linkTarget: "Root")
        let nestedCandidate = LeafspanWikiLinkCandidate(title: "Index", relativePath: "Projects/Leafspan/Index.md", linkTarget: "Projects/Leafspan/Index")
        #expect(rootCandidate.parentFolder == nil)
        #expect(nestedCandidate.parentFolder == "Projects/Leafspan")
    }

    @Test("Ignores wikilinks inside YAML frontmatter, CommonMark code fences, inline code, and odd-backslash escapes")
    func isolatesFrontmatterCodeAndEscapes() {
        let frontmatter = "\u{FEFF}---\r\ntitle: \"[[Draft\r\n---\r\nBody [[Real"
        let fmCaret = ("\u{FEFF}---\r\ntitle: \"[[Draft" as NSString).length
        #expect(LeafspanWikiLinkParser.activeQuery(in: frontmatter, caretUTF16Offset: fmCaret) == nil)
        let bodyQuery = LeafspanWikiLinkParser.activeQuery(in: frontmatter, caretUTF16Offset: (frontmatter as NSString).length)
        #expect(bodyQuery?.query == "Real")

        let unclosedFence = "Intro\n```bash\nif [[ -n"
        #expect(LeafspanWikiLinkParser.activeQuery(in: unclosedFence, caretUTF16Offset: (unclosedFence as NSString).length) == nil)

        let nestedOuterFence = "````markdown\n```bash\nif [[ -n\n```\nstill [[inside\n````\nOutside [[Target"
        let insideNested = ("````markdown\n```bash\nif [[ -n\n```\nstill [[inside" as NSString).length
        #expect(LeafspanWikiLinkParser.activeQuery(in: nestedOuterFence, caretUTF16Offset: insideNested) == nil)
        let outsideNested = LeafspanWikiLinkParser.activeQuery(in: nestedOuterFence, caretUTF16Offset: (nestedOuterFence as NSString).length)
        #expect(outsideNested?.query == "Target")

        let inlineUnclosed = "Use `[[pattern"
        #expect(LeafspanWikiLinkParser.activeQuery(in: inlineUnclosed, caretUTF16Offset: (inlineUnclosed as NSString).length) == nil)

        let inlineMultiTick = "Use ``[[pattern`` and `code` then [[Live"
        let insideMultiTick = ("Use ``[[pattern" as NSString).length
        #expect(LeafspanWikiLinkParser.activeQuery(in: inlineMultiTick, caretUTF16Offset: insideMultiTick) == nil)
        let afterInline = LeafspanWikiLinkParser.activeQuery(in: inlineMultiTick, caretUTF16Offset: (inlineMultiTick as NSString).length)
        #expect(afterInline?.query == "Live")

        let escaped = #"Literal \[[Nope"#
        #expect(LeafspanWikiLinkParser.activeQuery(in: escaped, caretUTF16Offset: (escaped as NSString).length) == nil)

        let escapedBackslash = #"Pair \\[[Active"#
        let activeQuery = LeafspanWikiLinkParser.activeQuery(in: escapedBackslash, caretUTF16Offset: (escapedBackslash as NSString).length)
        #expect(activeQuery?.query == "Active")
    }

    @Test("Handles UTF-16 emoji offsets, symlinked workspace roots, and deterministic tie-breaking")
    func handlesUTF16SymlinkRootsAndDeterministicRanking() throws {
        let emojiLine = "🎉 [[Note"
        let emojiQuery = LeafspanWikiLinkParser.activeQuery(in: emojiLine, caretUTF16Offset: (emojiLine as NSString).length)
        #expect(emojiQuery?.query == "Note")
        #expect(emojiQuery?.replaceRangeUTF16 == NSRange(location: 3, length: 6))

        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("LeafspanWikiSym-\(UUID().uuidString)", isDirectory: true)
        let realRoot = base.appendingPathComponent("RealVault", isDirectory: true)
        let linkRoot = base.appendingPathComponent("VaultLink", isDirectory: true)
        let subfolder = realRoot.appendingPathComponent("Notes", isDirectory: true)
        try fm.createDirectory(at: subfolder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }
        try fm.createSymbolicLink(at: linkRoot, withDestinationURL: realRoot)

        let noteURL = subfolder.appendingPathComponent("Guide.md")
        try "# Guide".write(to: noteURL, atomically: true, encoding: .utf8)

        let relViaSymlink = LeafspanWikiLinkCandidate.relativePath(for: noteURL, root: linkRoot)
        #expect(relViaSymlink == "Notes/Guide.md")

        let doc = LeafspanDocument(url: noteURL, kind: .markdown)
        let candidate = LeafspanWikiLinkCandidate(document: doc, workspaceRoot: linkRoot)
        #expect(candidate.linkTarget == "Notes/Guide")
        #expect(candidate.parentFolder == "Notes")

        let a = LeafspanWikiLinkCandidate(title: "Index", relativePath: "B/Index.md", linkTarget: "B/Index")
        let b = LeafspanWikiLinkCandidate(title: "Index", relativePath: "A/Index.md", linkTarget: "A/Index")
        let ranked = LeafspanWikiLinkMatcher.rank(candidates: [a, b], query: "Index", excludingRelativePath: relViaSymlink)
        #expect(ranked.map(\.relativePath) == ["A/Index.md", "B/Index.md"])
    }
}
