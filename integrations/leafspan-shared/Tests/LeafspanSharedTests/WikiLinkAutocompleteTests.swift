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
}
