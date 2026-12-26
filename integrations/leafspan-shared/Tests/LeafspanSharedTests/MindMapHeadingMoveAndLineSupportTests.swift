@testable import LeafspanShared
import XCTest

final class MindMapHeadingMoveAndLineSupportTests: XCTestCase {
    func testListMarkerPrefixesAndInsertionRules() {
        let bulletDash = LeafspanMindMapLineSupport.ListMarker.bullet("-")
        let bulletStar = LeafspanMindMapLineSupport.ListMarker.bullet("*")
        let orderedOne = LeafspanMindMapLineSupport.ListMarker.ordered(number: 3, delimiter: ".")
        let orderedParen = LeafspanMindMapLineSupport.ListMarker.ordered(number: 7, delimiter: ")")
        let orderedMax = LeafspanMindMapLineSupport.ListMarker.ordered(number: 999_999_999, delimiter: ".")

        XCTAssertEqual(bulletDash.markdownPrefix, "- ")
        XCTAssertEqual(bulletDash.newItemPrefix, "- ")
        XCTAssertEqual(orderedOne.markdownPrefix, "3. ")
        XCTAssertEqual(orderedOne.newItemPrefix, "1. ")

        XCTAssertEqual(bulletDash.insertionPrefix(for: bulletStar, placement: .after), "- ")
        XCTAssertEqual(orderedOne.insertionPrefix(for: orderedParen, placement: .before), "3. ")
        XCTAssertEqual(orderedOne.insertionPrefix(for: orderedParen, placement: .child), "1. ")
        XCTAssertEqual(orderedOne.insertionPrefix(for: orderedParen, placement: .after), "4. ")
        XCTAssertNil(orderedMax.insertionPrefix(for: orderedParen, placement: .after))
        XCTAssertNil(bulletDash.insertionPrefix(for: orderedOne, placement: .after))
        XCTAssertNil(orderedOne.insertionPrefix(for: bulletDash, placement: .before))
    }

    func testCRLFAndLineRemovalAndBOMHelpers() {
        XCTAssertTrue(LeafspanMindMapLineSupport.endsWithLineBreak("a\n"))
        XCTAssertTrue(LeafspanMindMapLineSupport.endsWithLineBreak("a\r\n"))
        XCTAssertFalse(LeafspanMindMapLineSupport.endsWithLineBreak("a"))
        XCTAssertFalse(LeafspanMindMapLineSupport.endsWithLineBreak(""))

        var crlfLines = ["first\r", "second\r", "last"]
        LeafspanMindMapLineSupport.removeLines(2..<3, from: &crlfLines)
        XCTAssertEqual(crlfLines, ["first\r", "second"])

        LeafspanMindMapLineSupport.normalizeCRLFLineArray(&crlfLines, usesCRLF: true)
        XCTAssertEqual(crlfLines, ["first\r", "second"])

        var bomLines = ["\u{FEFF}# Title", "body"]
        let hadBOM = LeafspanMindMapLineSupport.detachLeadingBOM(from: &bomLines)
        XCTAssertTrue(hadBOM)
        XCTAssertEqual(bomLines[0], "# Title")

        LeafspanMindMapLineSupport.restoreLeadingBOM(hadBOM, to: &bomLines)
        XCTAssertEqual(bomLines[0], "\u{FEFF}# Title")

        // Empty lines should not regain a dangling BOM
        var emptyLines = [""]
        LeafspanMindMapLineSupport.restoreLeadingBOM(true, to: &emptyLines)
        XCTAssertEqual(emptyLines, [""])

        XCTAssertEqual(
            LeafspanMindMapLineSupport.contentLineCount(in: "a\nb\n", lines: ["a", "b", ""]),
            2
        )
        XCTAssertEqual(
            LeafspanMindMapLineSupport.contentLineCount(in: "a\nb", lines: ["a", "b"]),
            2
        )
    }

    func testListMarkerParsingAndReplacement() {
        XCTAssertEqual(LeafspanMindMapLineSupport.listMarker(in: "\u{FEFF}  - item"), .bullet("-"))
        XCTAssertEqual(LeafspanMindMapLineSupport.listMarker(in: "\t*\titem"), .bullet("*"))
        XCTAssertEqual(LeafspanMindMapLineSupport.listMarker(in: "12. item"), .ordered(number: 12, delimiter: "."))
        XCTAssertEqual(LeafspanMindMapLineSupport.listMarker(in: "4) item"), .ordered(number: 4, delimiter: ")"))
        XCTAssertNil(LeafspanMindMapLineSupport.listMarker(in: "-no-space"))
        XCTAssertNil(LeafspanMindMapLineSupport.listMarker(in: "1234567890. too-many-digits"))
        XCTAssertNil(LeafspanMindMapLineSupport.listMarker(in: "plain text"))

        XCTAssertTrue(LeafspanMindMapLineSupport.isListLine("+ task"))
        XCTAssertFalse(LeafspanMindMapLineSupport.isListLine("# Heading"))

        XCTAssertEqual(
            LeafspanMindMapLineSupport.replacingListMarker(in: "\u{FEFF}  - alpha", with: "1. "),
            "\u{FEFF}  1. alpha"
        )
        XCTAssertNil(LeafspanMindMapLineSupport.replacingListMarker(in: "not a list", with: "- "))
    }

    func testIndentationAndListContinuationColumns() {
        XCTAssertEqual(LeafspanMindMapLineSupport.indentationColumns(in: "  "), 2)
        XCTAssertEqual(LeafspanMindMapLineSupport.indentationColumns(in: "\t"), 4)
        XCTAssertEqual(LeafspanMindMapLineSupport.indentationColumns(in: " \t"), 4)
        XCTAssertEqual(LeafspanMindMapLineSupport.indentationColumns(in: "  \t "), 5)

        XCTAssertEqual(LeafspanMindMapLineSupport.leadingIndentColumns(in: "\u{FEFF}\t- x"), 4)
        XCTAssertEqual(LeafspanMindMapLineSupport.shiftingIndentation(in: "\u{FEFF}  - x", by: 2), "\u{FEFF}    - x")
        XCTAssertEqual(LeafspanMindMapLineSupport.shiftingIndentation(in: "  - x", by: -2), "- x")
        XCTAssertNil(LeafspanMindMapLineSupport.shiftingIndentation(in: " - x", by: -2))

        XCTAssertEqual(LeafspanMindMapLineSupport.listContinuationIndent(in: "- item"), 2)
        XCTAssertEqual(LeafspanMindMapLineSupport.listContinuationIndent(in: "  10. item"), 6)
        XCTAssertNil(LeafspanMindMapLineSupport.listContinuationIndent(in: "paragraph"))

        let safeLines = ["- parent", "  continuation", "", "  more"]
        XCTAssertTrue(LeafspanMindMapLineSupport.hasSafelyIndentedListContent(safeLines, from: 1, to: 4, baseIndent: 0))
        let unsafeLines = ["- parent", "unindented"]
        XCTAssertFalse(LeafspanMindMapLineSupport.hasSafelyIndentedListContent(unsafeLines, from: 1, to: 2, baseIndent: 0))
        XCTAssertFalse(LeafspanMindMapLineSupport.hasSafelyIndentedListContent(safeLines, from: 3, to: 1, baseIndent: 0))
    }

    func testATXHeadingParsingAndLevelReplacement() {
        let h2 = LeafspanMindMapLineSupport.atxHeading(in: "\u{FEFF}## Title ##  ")
        XCTAssertEqual(h2?.level, 2)
        XCTAssertEqual(h2?.title, "Title")

        let hashInTitle = LeafspanMindMapLineSupport.atxHeading(in: "### C# Guide")
        XCTAssertEqual(hashInTitle?.level, 3)
        XCTAssertEqual(hashInTitle?.title, "C# Guide")

        let emptyHeading = LeafspanMindMapLineSupport.atxHeading(in: "# ###")
        XCTAssertEqual(emptyHeading?.level, 1)
        XCTAssertEqual(emptyHeading?.title, "")

        XCTAssertNil(LeafspanMindMapLineSupport.atxHeading(in: "####### Level 7"))
        XCTAssertNil(LeafspanMindMapLineSupport.atxHeading(in: "#NoSpace"))

        XCTAssertEqual(LeafspanMindMapLineSupport.headingLevel(in: "#### Sub"), 4)
        XCTAssertEqual(
            LeafspanMindMapLineSupport.replacingHeadingLevel(in: "\u{FEFF}  ## Old Title", with: 4),
            "\u{FEFF}  #### Old Title"
        )
        XCTAssertNil(LeafspanMindMapLineSupport.replacingHeadingLevel(in: "## Old Title", with: 0))
        XCTAssertNil(LeafspanMindMapLineSupport.replacingHeadingLevel(in: "## Old Title", with: 7))
        XCTAssertNil(LeafspanMindMapLineSupport.replacingHeadingLevel(in: "plain text", with: 2))
    }

    func testLineOffsetReadInsertAndReplaceHelpers() {
        let source = "alpha\nbeta\ngamma"
        let offsets = [0, 6, 11]

        XCTAssertEqual(LeafspanMindMapLineSupport.lineAt(1, in: source, lineStartOffsets: offsets), "beta")
        XCTAssertNil(LeafspanMindMapLineSupport.lineAt(5, in: source, lineStartOffsets: offsets))

        XCTAssertEqual(
            LeafspanMindMapLineSupport.insertingLine("zero", at: 0, in: source, lineStartOffsets: offsets),
            "zero\nalpha\nbeta\ngamma"
        )
        XCTAssertEqual(
            LeafspanMindMapLineSupport.insertingLine("delta", at: 3, in: source, lineStartOffsets: offsets),
            "alpha\nbeta\ngamma\ndelta"
        )
        XCTAssertNil(LeafspanMindMapLineSupport.insertingLine("bad", at: 4, in: source, lineStartOffsets: offsets))

        XCTAssertEqual(
            LeafspanMindMapLineSupport.replacingLine("BETA", at: 1, in: source, lineStartOffsets: offsets),
            "alpha\nBETA\ngamma"
        )
        XCTAssertNil(LeafspanMindMapLineSupport.replacingLine("bad", at: -1, in: source, lineStartOffsets: offsets))
    }

    func testHeadingMoveInsertionPlanAndRelevelSubtree() {
        let lines = [
            "# Root",
            "- bullet child",
            "## Existing Child",
            "### Grandchild",
            "body line",
            "## Sibling",
        ]
        let parsed = [
            LeafspanMindMapNode(id: 0, depth: 0, title: "Root"),
            LeafspanMindMapNode(id: 1, depth: 1, title: "bullet child"),
            LeafspanMindMapNode(id: 2, depth: 1, title: "Existing Child"),
            LeafspanMindMapNode(id: 3, depth: 2, title: "Grandchild"),
            LeafspanMindMapNode(id: 5, depth: 1, title: "Sibling"),
        ]

        let childPlan = LeafspanMindMapHeadingMoveSupport.insertionPlan(
            targetID: 0,
            targetPosition: 0,
            targetLevel: 1,
            targetEnd: lines.count,
            placement: .child,
            parsed: parsed,
            lines: lines,
            headingLevel: LeafspanMindMapLineSupport.headingLevel(in:)
        )
        XCTAssertEqual(childPlan?.insertionLine, 2)
        XCTAssertEqual(childPlan?.desiredLevel, 2)

        let beforePlan = LeafspanMindMapHeadingMoveSupport.insertionPlan(
            targetID: 2,
            targetPosition: 2,
            targetLevel: 2,
            targetEnd: 5,
            placement: .before,
            parsed: parsed,
            lines: lines,
            headingLevel: LeafspanMindMapLineSupport.headingLevel(in:)
        )
        XCTAssertEqual(beforePlan?.insertionLine, 2)
        XCTAssertEqual(beforePlan?.desiredLevel, 2)

        let afterPlan = LeafspanMindMapHeadingMoveSupport.insertionPlan(
            targetID: 2,
            targetPosition: 2,
            targetLevel: 2,
            targetEnd: 5,
            placement: .after,
            parsed: parsed,
            lines: lines,
            headingLevel: LeafspanMindMapLineSupport.headingLevel(in:)
        )
        XCTAssertEqual(afterPlan?.insertionLine, 5)
        XCTAssertEqual(afterPlan?.desiredLevel, 2)

        let tooDeep = LeafspanMindMapHeadingMoveSupport.insertionPlan(
            targetID: 0,
            targetPosition: 0,
            targetLevel: 6,
            targetEnd: lines.count,
            placement: .child,
            parsed: parsed,
            lines: lines,
            headingLevel: LeafspanMindMapLineSupport.headingLevel(in:)
        )
        XCTAssertNil(tooDeep)

        let releveled = LeafspanMindMapHeadingMoveSupport.relevelSubtree(
            Array(lines[2..<5]),
            parsed: parsed,
            sourceRange: 2..<5,
            delta: 1,
            headingLevel: LeafspanMindMapLineSupport.headingLevel(in:),
            replacingHeadingLevel: LeafspanMindMapLineSupport.replacingHeadingLevel(in:with:)
        )
        XCTAssertEqual(releveled, ["### Existing Child", "#### Grandchild", "body line"])

        let outOfRange = LeafspanMindMapHeadingMoveSupport.relevelSubtree(
            Array(lines[2..<5]),
            parsed: parsed,
            sourceRange: 2..<5,
            delta: 4,
            headingLevel: LeafspanMindMapLineSupport.headingLevel(in:),
            replacingHeadingLevel: LeafspanMindMapLineSupport.replacingHeadingLevel(in:with:)
        )
        XCTAssertNil(outOfRange)
    }
}
