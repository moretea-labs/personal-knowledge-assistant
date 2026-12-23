import LeafspanShared
import XCTest
@testable import Leafspan

@MainActor
final class LeafspanIPadEditorialReaderTests: XCTestCase {
    private func extractLinks(from attributed: AttributedString) -> [(text: String, url: URL)] {
        attributed.runs.compactMap { run in
            guard let url = run.link else { return nil }
            let text = String(attributed[run.range].characters)
            return (text, url)
        }
    }

    func testEditorialReaderExpandsWikiLinksWithFragmentsToClickableLinks() throws {
        let line = "See [[Study Guide.pdf#page=12]], [[Books/Guide.pdf#page=5|Page 5]], [[Sketch.leafnote#page-2]], and [[Design Doc#Sync]]."
        let attributed = IPadEditorialMarkdownReader.buildInlineAttributed(line)
        let links = extractLinks(from: attributed)

        XCTAssertEqual(links.count, 4)

        XCTAssertEqual(links[0].text, "Study Guide.pdf#page=12")
        XCTAssertEqual(links[0].url.scheme, LeafspanWikiLinkCodec.scheme)
        let decoded0 = try XCTUnwrap(LeafspanWikiLinkCodec.decodeTarget(from: links[0].url))
        XCTAssertEqual(decoded0.target, "Study Guide.pdf")
        XCTAssertEqual(decoded0.fragment, "page=12")

        XCTAssertEqual(links[1].text, "Page 5")
        let decoded1 = try XCTUnwrap(LeafspanWikiLinkCodec.decodeTarget(from: links[1].url))
        XCTAssertEqual(decoded1.target, "Books/Guide.pdf")
        XCTAssertEqual(decoded1.fragment, "page=5")

        XCTAssertEqual(links[2].text, "Sketch.leafnote#page-2")
        let decoded2 = try XCTUnwrap(LeafspanWikiLinkCodec.decodeTarget(from: links[2].url))
        XCTAssertEqual(decoded2.target, "Sketch.leafnote")
        XCTAssertEqual(decoded2.fragment, "page-2")

        XCTAssertEqual(links[3].text, "Design Doc#Sync")
        let decoded3 = try XCTUnwrap(LeafspanWikiLinkCodec.decodeTarget(from: links[3].url))
        XCTAssertEqual(decoded3.target, "Design Doc")
        XCTAssertEqual(decoded3.fragment, "Sync")
    }

    func testEditorialReaderProtectsInlineCodeHandlesInlineEmbedsAndEscapesAliases() throws {
        let line = #"Use `[[Code Example]]` or `` `[[Nested]]` ``, compare ![[Inline Sketch.leafnote#page-2|Sketch p2]], escaped \[[Literal]], and [[Spec|Section [2]]]."#
        let attributed = IPadEditorialMarkdownReader.buildInlineAttributed(line)
        let rendered = String(attributed.characters)
        let links = extractLinks(from: attributed)

        XCTAssertTrue(rendered.contains("[[Code Example]]"))
        XCTAssertTrue(rendered.contains("`[[Nested]]`"))
        XCTAssertTrue(rendered.contains("[[Literal]]"))
        XCTAssertFalse(rendered.contains("leafspan-wikilink://Code"))
        XCTAssertFalse(rendered.contains("!["))

        XCTAssertEqual(links.count, 2)
        XCTAssertEqual(links[0].text, "Sketch p2")
        let decodedSketch = try XCTUnwrap(LeafspanWikiLinkCodec.decodeTarget(from: links[0].url))
        XCTAssertEqual(decodedSketch.target, "Inline Sketch.leafnote")
        XCTAssertEqual(decodedSketch.fragment, "page-2")

        XCTAssertEqual(links[1].text, "Section [2]")
        let decodedSpec = try XCTUnwrap(LeafspanWikiLinkCodec.decodeTarget(from: links[1].url))
        XCTAssertEqual(decodedSpec.target, "Spec")
    }

    func testMarkdownBlockParserHandlesUnderscoreRuleAndWikiLinkAliasesInTables() throws {
        let markdown = """
        First paragraph
        ___
        Second paragraph

        | Reference | Formula `a\\|b` |
        | --- | --- |
        | [[Project Plan#Milestones|Plan Milestones]] | **Verified** |
        """

        let prepared = IPadEditorialMarkdownReader.PreparedContent.build(from: markdown)
        XCTAssertEqual(prepared.items.count, 4)

        guard case .block(let p1) = prepared.items[0],
              case .paragraph(let p1Text) = p1.kind else {
            return XCTFail("Expected first paragraph block")
        }
        XCTAssertEqual(p1Text, "First paragraph")

        guard case .block(let hr) = prepared.items[1],
              case .thematicBreak = hr.kind else {
            return XCTFail("Expected thematicBreak for ___")
        }

        guard case .block(let p2) = prepared.items[2],
              case .paragraph(let p2Text) = p2.kind else {
            return XCTFail("Expected second paragraph block")
        }
        XCTAssertEqual(p2Text, "Second paragraph")

        guard case .block(let tbl) = prepared.items[3],
              case .table(let headers, let rows) = tbl.kind else {
            return XCTFail("Expected table block")
        }
        XCTAssertEqual(headers, ["Reference", "Formula `a|b`"])
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0], ["[[Project Plan#Milestones|Plan Milestones]]", "**Verified**"])

        let cellAttributed = IPadEditorialMarkdownReader.buildInlineAttributed(rows[0][0])
        let cellLinks = extractLinks(from: cellAttributed)
        XCTAssertEqual(cellLinks.count, 1)
        XCTAssertEqual(cellLinks[0].text, "Plan Milestones")
        let decoded = try XCTUnwrap(LeafspanWikiLinkCodec.decodeTarget(from: cellLinks[0].url))
        XCTAssertEqual(decoded.target, "Project Plan")
        XCTAssertEqual(decoded.fragment, "Milestones")
    }

    func testSplitViewTransitionsPreserveLivePreviewPreferenceAndClassicParity() {
        XCTAssertEqual(
            IPadMarkdownSplitTransition.toggledSplitMode(currentMode: .edit, isLivePreviewEngine: true),
            .split
        )
        XCTAssertEqual(
            IPadMarkdownSplitTransition.resolvedMode(requested: .split, isLivePreviewEngine: true),
            .split
        )
        XCTAssertFalse(
            IPadMarkdownSplitTransition.usesLivePreviewEditor(mode: .split, isLivePreviewEngine: true)
        )
        XCTAssertTrue(
            IPadMarkdownSplitTransition.usesLivePreviewEditor(mode: .edit, isLivePreviewEngine: true)
        )
        XCTAssertEqual(
            IPadMarkdownSplitTransition.toggledSplitMode(currentMode: .split, isLivePreviewEngine: true),
            .edit
        )
        XCTAssertEqual(
            IPadMarkdownSplitTransition.resolvedMode(requested: .read, isLivePreviewEngine: true),
            .edit
        )
        XCTAssertEqual(
            IPadMarkdownSplitTransition.resolvedModeAfterOutlineSelection(currentMode: .split, isLivePreviewEngine: true),
            .split
        )

        // Classic Source parity
        XCTAssertEqual(
            IPadMarkdownSplitTransition.toggledSplitMode(currentMode: .read, isLivePreviewEngine: false),
            .split
        )
        XCTAssertEqual(
            IPadMarkdownSplitTransition.toggledSplitMode(currentMode: .split, isLivePreviewEngine: false),
            .read
        )
        XCTAssertEqual(
            IPadMarkdownSplitTransition.resolvedMode(requested: .read, isLivePreviewEngine: false),
            .read
        )
        XCTAssertEqual(
            IPadMarkdownSplitTransition.resolvedModeAfterOutlineSelection(currentMode: .edit, isLivePreviewEngine: false),
            .read
        )
        XCTAssertEqual(
            IPadMarkdownSplitTransition.resolvedModeAfterOutlineSelection(currentMode: .split, isLivePreviewEngine: false),
            .split
        )
    }
}
