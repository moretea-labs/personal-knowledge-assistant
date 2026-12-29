import XCTest
@testable import LeafspanShared

final class MindMapLinkPresentationTests: XCTestCase {
    func testParsesPureMarkdownLinkNodeTitleAndTargetURL() throws {
        let raw = "[1. Introduction](Sample%20Paper.pdf#page=2)"
        let parsed = LeafspanMindMapNodePresentation.parse(raw)

        XCTAssertEqual(parsed.title, "1. Introduction")
        XCTAssertTrue(parsed.isPureLinkTitle)
        XCTAssertEqual(parsed.links.count, 1)
        let link = try XCTUnwrap(parsed.links.first)
        XCTAssertEqual(link.label, "1. Introduction")
        XCTAssertEqual(link.target, "Sample%20Paper.pdf#page=2")
        XCTAssertFalse(link.isWikiLink)
        XCTAssertEqual(link.url?.lastPathComponent, "Sample Paper.pdf")
        XCTAssertEqual(link.url?.fragment, "page=2")
    }

    func testParsesMixedProseAndProjectedCitationSuffix() throws {
        let raw = "Bell inequality ([p. 4](Quantum%20Notes.pdf#page=4))"
        let parsed = LeafspanMindMapNodePresentation.parse(raw)

        XCTAssertEqual(parsed.title, "Bell inequality (p. 4)")
        XCTAssertFalse(parsed.isPureLinkTitle)
        XCTAssertEqual(parsed.links.count, 1)
        let link = try XCTUnwrap(parsed.links.first)
        XCTAssertEqual(link.label, "p. 4")
        XCTAssertEqual(link.url?.fragment, "page=4")
    }

    func testParsesWikiLinksWithAndWithoutAliasAndMultipleLinks() throws {
        let raw = "[[Folder/Study Note|Study Guide]] & [[Second Target#Anchor]]"
        let parsed = LeafspanMindMapNodePresentation.parse(raw)

        XCTAssertEqual(parsed.title, "Study Guide & Second Target#Anchor")
        XCTAssertFalse(parsed.isPureLinkTitle)
        XCTAssertEqual(parsed.links.count, 2)
        XCTAssertEqual(parsed.links[0].label, "Study Guide")
        XCTAssertTrue(parsed.links[0].isWikiLink)
        XCTAssertEqual(parsed.links[0].url?.scheme, LeafspanWikiLinkCodec.scheme)
        XCTAssertEqual(parsed.links[1].label, "Second Target#Anchor")
        XCTAssertEqual(parsed.links[1].url?.fragment, "Anchor")
    }

    func testIgnoresInlineCodeEscapedBracketsAndImagesWhileDecodingEntities() {
        let raw = #"`[code](ignored.md)` \[escaped](ignored.md) ![img](pic.png) [A &amp; B &#91;1&#93;](Target%20(v1).pdf#page=3)"#
        let parsed = LeafspanMindMapNodePresentation.parse(raw)

        XCTAssertEqual(parsed.links.count, 1)
        XCTAssertEqual(parsed.links.first?.label, "A & B [1]")
        XCTAssertEqual(parsed.links.first?.target, "Target%20(v1).pdf#page=3")
        XCTAssertTrue(parsed.title.contains("`[code](ignored.md)`"))
        XCTAssertTrue(parsed.title.contains("[escaped](ignored.md)"))
        XCTAssertTrue(parsed.title.contains("A & B [1]"))
    }

    func testUnescapesEscapedMarkdownPunctuationInPlainTextNodes() {
        let raw = #"Section \[1\] \*Important\*"#
        let parsed = LeafspanMindMapNodePresentation.parse(raw)

        XCTAssertEqual(parsed.title, "Section [1] *Important*")
        XCTAssertTrue(parsed.links.isEmpty)
    }

    func testRenamePreservesLinkTargetForPureLinkMarkdownAndWikiLinkNodes() {
        let mdRaw = "[Old Title](Sample%20Paper.pdf#page=5)"
        XCTAssertEqual(LeafspanMindMapNodePresentation.renamePrefill(for: mdRaw), "Old Title")
        XCTAssertEqual(
            LeafspanMindMapNodePresentation.applyingRename(to: "New [Revised]", existingRawTitle: mdRaw),
            #"[New \[Revised\]](Sample%20Paper.pdf#page=5)"#
        )

        let wikiRaw = "[[Architecture|Arch]]"
        XCTAssertEqual(LeafspanMindMapNodePresentation.renamePrefill(for: wikiRaw), "Arch")
        XCTAssertEqual(
            LeafspanMindMapNodePresentation.applyingRename(to: "Architecture", existingRawTitle: wikiRaw),
            "[[Architecture]]"
        )
        XCTAssertEqual(
            LeafspanMindMapNodePresentation.applyingRename(to: "System Design", existingRawTitle: wikiRaw),
            "[[Architecture|System Design]]"
        )

        let mixedRaw = "Summary ([p. 1](Paper.pdf#page=1))"
        XCTAssertEqual(LeafspanMindMapNodePresentation.renamePrefill(for: mixedRaw), mixedRaw)
        XCTAssertEqual(
            LeafspanMindMapNodePresentation.applyingRename(to: "Updated", existingRawTitle: mixedRaw),
            "Updated"
        )
    }
}
