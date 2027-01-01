import Foundation
import XCTest
@testable import LeafspanShared

final class LiveMarkdownRichBlockActionsTests: XCTestCase {
    func testDuplicatingMermaidBlockInsertsCleanCopyBelow() {
        let source = """
        Intro paragraph.

        ```mermaid
        flowchart TD
            A --> B
        ```

        Outro paragraph.
        """
        let doc = LeafspanLiveMarkdownEngine.parse(source)
        XCTAssertEqual(doc.richBlocks.count, 1)
        guard let block = doc.richBlocks.first else { return }

        let result = LeafspanLiveRichBlockActions.duplicatingBlock(block, in: source)
        XCTAssertNotNil(result)
        guard let result else { return }

        let reparsed = LeafspanLiveMarkdownEngine.parse(result.updatedText)
        XCTAssertEqual(reparsed.richBlocks.count, 2)
        XCTAssertEqual(reparsed.richBlocks[0].kind, reparsed.richBlocks[1].kind)
        XCTAssertEqual(reparsed.richBlocks[1].range, result.insertedRange)
        XCTAssertTrue(result.updatedText.contains("Outro paragraph."))
    }

    func testDuplicatingTableAtEndOfDocument() {
        let source = "| A | B |\n| --- | --- |\n| 1 | 2 |"
        let doc = LeafspanLiveMarkdownEngine.parse(source)
        XCTAssertEqual(doc.richBlocks.count, 1)
        guard let block = doc.richBlocks.first else { return }

        let result = LeafspanLiveRichBlockActions.duplicatingBlock(block, in: source)
        XCTAssertNotNil(result)
        guard let result else { return }

        let reparsed = LeafspanLiveMarkdownEngine.parse(result.updatedText)
        XCTAssertEqual(reparsed.richBlocks.count, 2)
    }

    func testDuplicatingOutOfBoundsBlockReturnsNil() {
        let block = LeafspanLiveRichBlock(
            id: "invalid",
            range: NSRange(location: 999, length: 10),
            kind: .math(source: "x^2")
        )
        XCTAssertNil(LeafspanLiveRichBlockActions.duplicatingBlock(block, in: "short"))
    }

    func testCollapsedSummaryCoversAllRichBlockKinds() {
        let table = LeafspanLiveMarkdownTable(
            range: NSRange(location: 0, length: 10),
            headers: ["Name", "Status", "Owner"],
            alignments: [.none, .none, .none],
            rows: [["Alpha", "Done", "Alex"], ["Beta", "WIP", "Sam"]]
        )
        XCTAssertEqual(
            LeafspanLiveRichBlockActions.collapsedSummary(for: .table(table), rawSource: ""),
            "3×2 · Name · Status · Owner"
        )

        XCTAssertEqual(
            LeafspanLiveRichBlockActions.collapsedSummary(
                for: .mermaid(source: "%% comment\nflowchart TD\n  A --> B"),
                rawSource: ""
            ),
            "flowchart TD (2)"
        )

        XCTAssertEqual(
            LeafspanLiveRichBlockActions.collapsedSummary(
                for: .math(source: "E = mc^2"),
                rawSource: ""
            ),
            "E = mc^2"
        )

        XCTAssertEqual(
            LeafspanLiveRichBlockActions.collapsedSummary(
                for: .image(alt: "Architecture", path: "assets/arch.png"),
                rawSource: ""
            ),
            "Architecture"
        )

        XCTAssertEqual(
            LeafspanLiveRichBlockActions.collapsedSummary(
                for: .leafnoteEmbed(path: "notes/Sketch.leafnote", pageIndex: 2, caption: ""),
                rawSource: ""
            ),
            "Sketch · P3"
        )
    }

    func testCalloutKindSymbolNamesAreNonEmpty() {
        let allKinds: [LeafspanCalloutKind] = [.note, .tip, .important, .warning, .caution]
        for kind in allKinds {
            XCTAssertFalse(kind.symbolName.isEmpty)
        }
    }
}
