import AppKit
import SwiftUI
import XCTest
@testable import PKSNotes

final class MarkdownPreviewSoftBreakTests: XCTestCase {
    @MainActor
    private func renderedHeight(_ markdown: String) throws -> CGFloat {
        let content = try XCTUnwrap(
            MarkdownPreviewParsing.prepare(markdown, match: nil).first
        ).content
        let hostingView = NSHostingView(
            rootView: MarkdownPreviewContentView(content: content).frame(width: 720)
        )
        hostingView.frame = NSRect(x: 0, y: 0, width: 720, height: 1_200)
        hostingView.layoutSubtreeIfNeeded()
        return hostingView.fittingSize.height
    }

    @MainActor
    func testSingleNewlineRendersAsLineBreakAndBlankLineRemainsAParagraph() throws {
        let lfSource = "第一行\n第二行"
        let crlfSource = lfSource.replacingOccurrences(of: "\n", with: "\r\n")

        let lf = try XCTUnwrap(MarkdownPreviewParsing.prepare(lfSource, match: nil).first)
        let crlf = try XCTUnwrap(MarkdownPreviewParsing.prepare(crlfSource, match: nil).first)
        XCTAssertEqual(lf.source.markdown, lfSource)
        XCTAssertEqual(crlf.source.markdown, crlfSource)

        let softBreakHeight = try renderedHeight(lfSource)
        let crlfHeight = try renderedHeight(crlfSource)
        let sameLineHeight = try renderedHeight("第一行 第二行")
        let paragraphHeight = try renderedHeight("第一行\n\n第二行")

        XCTAssertGreaterThan(softBreakHeight, sameLineHeight + 2)
        XCTAssertEqual(crlfHeight, softBreakHeight, accuracy: 1)
        XCTAssertGreaterThan(paragraphHeight, softBreakHeight + 2)
    }

    @MainActor
    func testSoftBreaksInsideListsAndBlockquotesRenderAsLines() throws {
        XCTAssertGreaterThan(
            try renderedHeight("- 列表第一行\n  列表第二行"),
            try renderedHeight("- 列表第一行 列表第二行") + 2
        )
        XCTAssertGreaterThan(
            try renderedHeight("> 引用第一行\n> 引用第二行"),
            try renderedHeight("> 引用第一行 引用第二行") + 2
        )
    }

    @MainActor
    func testHardBreaksAndFencedCodeKeepTheirLineBreaks() throws {
        XCTAssertGreaterThan(
            try renderedHeight("普通第一行  \n普通第二行"),
            try renderedHeight("普通第一行 普通第二行") + 2
        )
        XCTAssertGreaterThan(
            try renderedHeight("```text\ncode first\ncode second\n```"),
            try renderedHeight("```text\ncode first code second\n```") + 2
        )
    }

    func testDocumentTitleSplitAndBodyHandleCRLFAndUnicodeNewlines() throws {
        let cases: [(separator: String, body: String)] = [
            ("\n", "Body line 1\nBody line 2"),
            ("\r\n", "Body line 1\r\nBody line 2"),
            ("\r", "Body line 1\rBody line 2"),
            ("\u{0085}", "Body line 1\u{0085}Body line 2"),
            ("\u{2028}", "Body line 1\u{2028}Body line 2"),
            ("\u{2029}", "Body line 1\u{2029}Body line 2"),
        ]

        for entry in cases {
            let source = "# Document Title" + entry.separator + entry.body
            let split = try XCTUnwrap(MarkdownDocumentTitle.split(source))
            XCTAssertEqual(split.markdown, "# Document Title")
            XCTAssertEqual(split.title, "Document Title")
            XCTAssertEqual(MarkdownDocumentTitle.body(afterFirstLineOf: source), entry.body)
        }

        XCTAssertEqual(MarkdownDocumentTitle.body(afterFirstLineOf: "# Title Only"), "")
    }

    func testHasSharedDefinitionsDetectsReferenceDefinitionOnCRLFLines() {
        let crlf = "# Title\r\nSee [guide][g].\r\n\r\n[g]: https://example.com\r\n"
        XCTAssertTrue(MarkdownPreviewParsing.hasSharedDefinitions(crlf))

        let crlfWithoutDef = "# Title\r\nPlain paragraph.\r\n"
        XCTAssertFalse(MarkdownPreviewParsing.hasSharedDefinitions(crlfWithoutDef))

        let crlfInsideFence = "# Title\r\n```markdown\r\n[g]: https://example.com\r\n```\r\n"
        XCTAssertFalse(MarkdownPreviewParsing.hasSharedDefinitions(crlfInsideFence))
    }

    func testLargeCRLFProseChunksParagraphsWhileSetextUnderlineStaysSingleSection() {
        let paragraph = String(repeating: "Alpha beta gamma delta. ", count: 40)
        let crlfProse = Array(repeating: paragraph, count: 20).joined(separator: "\r\n\r\n")
        let proseCodeLines = MindMapOutline.blockCodeLineFlags(in: crlfProse)
        let proseSections = MarkdownPreviewParsing.previewSections(
            in: crlfProse,
            codeLines: proseCodeLines,
            allowParagraphChunking: true
        )
        XCTAssertGreaterThan(proseSections.count, 1)
        XCTAssertEqual(proseSections.map(\.markdown).joined(separator: "\n"), crlfProse)

        let crlfWithSetext = crlfProse + "\r\n\r\nHeading\r\n-------\r\n" + paragraph
        let setextCodeLines = MindMapOutline.blockCodeLineFlags(in: crlfWithSetext)
        let setextSections = MarkdownPreviewParsing.previewSections(
            in: crlfWithSetext,
            codeLines: setextCodeLines,
            allowParagraphChunking: true
        )
        XCTAssertEqual(setextSections.count, 1)
    }

    func testPreviewSectionStartLinesAndIDsTrackCRLFUTF8LFLines() {
        let crlfHeadings = "# Title\r\nIntro\r\n## Section A\r\nLine 1\r\nLine 2\r\n## Section B\r\nEnd\r\n"
        let startLines = MarkdownOutline.previewSectionStartLines(in: crlfHeadings)
        XCTAssertEqual(startLines, [0, 2, 5])
        XCTAssertEqual(MarkdownOutline.previewSectionID(containingLineIndex: 0, in: crlfHeadings), 0)
        XCTAssertEqual(MarkdownOutline.previewSectionID(containingLineIndex: 1, in: crlfHeadings), 0)
        XCTAssertEqual(MarkdownOutline.previewSectionID(containingLineIndex: 2, in: crlfHeadings), 1)
        XCTAssertEqual(MarkdownOutline.previewSectionID(containingLineIndex: 4, in: crlfHeadings), 1)
        XCTAssertEqual(MarkdownOutline.previewSectionID(containingLineIndex: 5, in: crlfHeadings), 2)
        XCTAssertEqual(MarkdownOutline.previewSectionID(containingLineIndex: 6, in: crlfHeadings), 2)

        let paragraph = String(repeating: "Alpha beta gamma delta. ", count: 40)
        let crlfProse = Array(repeating: paragraph, count: 20).joined(separator: "\r\n\r\n") + "\r\n"
        let proseStarts = MarkdownOutline.previewSectionStartLines(in: crlfProse)
        XCTAssertGreaterThan(proseStarts.count, 1)
        XCTAssertEqual(proseStarts.first, 0)
        let expectedLineCount = MindMapOutline.lineStartOffsets(in: crlfProse).count
        let lastSectionStart = proseStarts.last ?? 0
        XCTAssertLessThan(lastSectionStart, expectedLineCount)
        XCTAssertEqual(
            MarkdownOutline.previewSectionID(containingLineIndex: expectedLineCount - 1, in: crlfProse),
            proseStarts.count - 1
        )
    }

    func testLargeCRLFProseWithLeadingTitleAndTrailingBlankLinesChunksCleanly() {
        let paragraph = String(repeating: "Alpha beta gamma delta. ", count: 40)
        let crlfWithTitle = "# Leading Title\r\n\r\n"
            + Array(repeating: paragraph, count: 20).joined(separator: "\r\n\r\n")
            + "\r\n\r\n"
        let codeLines = MindMapOutline.blockCodeLineFlags(in: crlfWithTitle)
        let sections = MarkdownPreviewParsing.previewSections(
            in: crlfWithTitle,
            codeLines: codeLines,
            allowParagraphChunking: true
        )
        XCTAssertGreaterThan(sections.count, 1)
        XCTAssertEqual(sections.first?.heading, "Leading Title")
        XCTAssertEqual(sections.map(\.markdown).joined(separator: "\n"), crlfWithTitle)

        let prepared = MarkdownPreviewParsing.preparation(
            crlfWithTitle,
            match: nil,
            codeLines: codeLines
        )
        XCTAssertTrue(prepared.sectionedForNavigation)
        XCTAssertEqual(prepared.sections.first?.isDocumentTitle, true)
        XCTAssertEqual(prepared.sections.first?.source.heading, "Leading Title")

        let startLines = MarkdownOutline.previewSectionStartLines(
            in: crlfWithTitle,
            codeLines: codeLines
        )
        XCTAssertEqual(startLines.count, sections.count)
        let expectedLineCount = MindMapOutline.lineStartOffsets(in: crlfWithTitle).count
        for start in startLines {
            XCTAssertNotNil(MarkdownOutline.lineRange(in: crlfWithTitle, lineIndex: start))
            XCTAssertLessThan(start, expectedLineCount)
        }
    }
    func testMixedCRLFAndLFProseParityAndNonChunkableCRLFGuards() {
        let paragraph = String(repeating: "Alpha beta gamma delta. ", count: 40)
        var mixedParts: [String] = []
        for idx in 0..<20 {
            let sep = idx.isMultiple(of: 2) ? "\r\n\r\n" : "\n\n"
            mixedParts.append(paragraph + (idx < 19 ? sep : "\r\n"))
        }
        let mixed = "# Mixed Title\r\n\r\n" + mixedParts.joined()
        let lfOnly = mixed.replacingOccurrences(of: "\r\n", with: "\n")

        let mixedCodeLines = MindMapOutline.blockCodeLineFlags(in: mixed)
        let lfCodeLines = MindMapOutline.blockCodeLineFlags(in: lfOnly)

        let mixedSections = MarkdownPreviewParsing.previewSections(
            in: mixed,
            codeLines: mixedCodeLines,
            allowParagraphChunking: true
        )
        let lfSections = MarkdownPreviewParsing.previewSections(
            in: lfOnly,
            codeLines: lfCodeLines,
            allowParagraphChunking: true
        )
        XCTAssertGreaterThan(mixedSections.count, 1)
        XCTAssertEqual(mixedSections.count, lfSections.count)
        XCTAssertEqual(mixedSections.map(\.markdown).joined(separator: "\n"), mixed)
        XCTAssertEqual(
            MarkdownOutline.previewSectionStartLines(in: mixed, codeLines: mixedCodeLines),
            MarkdownOutline.previewSectionStartLines(in: lfOnly, codeLines: lfCodeLines)
        )

        let nonChunkableSuffixes = [
            "> Blockquote line",
            "- Unordered item",
            "1. Ordered item",
            "---",
            "<div>html</div>",
        ]
        for suffix in nonChunkableSuffixes {
            let doc = mixed + "\r\n" + suffix + "\r\n"
            let flags = MindMapOutline.blockCodeLineFlags(in: doc)
            let sections = MarkdownPreviewParsing.previewSections(
                in: doc,
                codeLines: flags,
                allowParagraphChunking: true
            )
            XCTAssertEqual(sections.count, 1, "Expected single section for CRLF suffix: \(suffix)")
        }
    }
    func testCRLFIndentedSharedDefinitionsGuardAndKeepSingleDocumentParse() {
        let threeSpace = "# Title\r\nSee [ref][r].\r\n\r\n   [r]: https://example.com\r\n"
        XCTAssertTrue(MarkdownPreviewParsing.hasSharedDefinitions(threeSpace))

        let fourSpaceCode = "# Title\r\n    [r]: https://example.com\r\n"
        XCTAssertFalse(MarkdownPreviewParsing.hasSharedDefinitions(fourSpaceCode))

        let paragraph = String(repeating: "Alpha beta gamma delta. ", count: 40)
        let largeWithSharedDef = "# Title [ref][r]\r\n\r\n"
            + Array(repeating: paragraph, count: 12).joined(separator: "\r\n\r\n")
            + "\r\n\r\n   [r]: https://example.com\r\n"
        XCTAssertGreaterThanOrEqual(largeWithSharedDef.utf8.count, 8_000)

        let prepared = MarkdownPreviewParsing.preparation(largeWithSharedDef, match: nil)
        XCTAssertFalse(prepared.sectionedForNavigation)
        XCTAssertEqual(prepared.sections.count, 1)
        XCTAssertEqual(prepared.sections.first?.isDocumentTitle, false)
        XCTAssertEqual(prepared.sections.first?.source.markdown, largeWithSharedDef)
    }

    func testCRLFFootnoteDefinitionsAndAdditionalNonChunkableBlocksGuardSingleSection() {
        let footnote = "# Title\r\nSee note[^fn].\r\n\r\n[^fn]: Footnote body\r\n"
        XCTAssertTrue(MarkdownPreviewParsing.hasSharedDefinitions(footnote))

        let indentedFootnote = "# Title\r\nSee note[^fn].\r\n\r\n   [^fn]: Indented footnote\r\n"
        XCTAssertTrue(MarkdownPreviewParsing.hasSharedDefinitions(indentedFootnote))

        let codeFootnote = "# Title\r\n    [^fn]: Indented code line\r\n"
        XCTAssertFalse(MarkdownPreviewParsing.hasSharedDefinitions(codeFootnote))

        let paragraph = String(repeating: "Alpha beta gamma delta. ", count: 40)
        let baseCRLF = "# Title\r\n\r\n"
            + Array(repeating: paragraph, count: 16).joined(separator: "\r\n\r\n")

        let largeWithFootnote = baseCRLF + "\r\n\r\n[^fn]: Shared footnote\r\n"
        XCTAssertGreaterThanOrEqual(largeWithFootnote.utf8.count, 8_000)
        let footnotePrepared = MarkdownPreviewParsing.preparation(largeWithFootnote, match: nil)
        XCTAssertFalse(footnotePrepared.sectionedForNavigation)
        XCTAssertEqual(footnotePrepared.sections.count, 1)

        let additionalNonChunkableSuffixes = [
            "| col1 | col2 |",
            "::: note",
            "!!! info",
            "$$",
            "***",
            "___",
        ]
        for suffix in additionalNonChunkableSuffixes {
            let doc = baseCRLF + "\r\n\r\n" + suffix + "\r\n"
            let flags = MindMapOutline.blockCodeLineFlags(in: doc)
            let sections = MarkdownPreviewParsing.previewSections(
                in: doc,
                codeLines: flags,
                allowParagraphChunking: true
            )
            XCTAssertEqual(sections.count, 1, "Expected single section for CRLF suffix: \(suffix)")
        }
    }

    func testCRLFSharedDefinitionNegativesAndRemainingNonChunkableGuards() {
        let emptyLabel = "# Title\r\n[]: https://example.com\r\n"
        XCTAssertFalse(MarkdownPreviewParsing.hasSharedDefinitions(emptyLabel))

        let fencedDef = "# Title\r\n```\r\n[r]: https://example.com\r\n```\r\n"
        XCTAssertFalse(MarkdownPreviewParsing.hasSharedDefinitions(fencedDef))

        let tabIndentedDef = "# Title\r\n\t[r]: https://example.com\r\n"
        XCTAssertFalse(MarkdownPreviewParsing.hasSharedDefinitions(tabIndentedDef))

        let paragraph = String(repeating: "Alpha beta gamma delta. ", count: 40)
        let baseCRLF = "# Title\r\n\r\n"
            + Array(repeating: paragraph, count: 16).joined(separator: "\r\n\r\n")

        let remainingNonChunkableSuffixes = [
            "+ Plus list item",
            "* Star list item",
            "1) Paren ordered item",
            "```swift\r\nlet x = 1\r\n```",
            "~~~\r\nplain\r\n~~~",
            "\\[\r\nx^2\r\n\\]",
            "\\begin{aligned}\r\na = b\r\n\\end{aligned}",
            "===",
            "    indented code line",
        ]
        for suffix in remainingNonChunkableSuffixes {
            let doc = baseCRLF + "\r\n\r\n" + suffix + "\r\n"
            let flags = MindMapOutline.blockCodeLineFlags(in: doc)
            let sections = MarkdownPreviewParsing.previewSections(
                in: doc,
                codeLines: flags,
                allowParagraphChunking: true
            )
            XCTAssertEqual(sections.count, 1, "Expected single section for CRLF suffix: \(suffix)")
        }
    }
}
