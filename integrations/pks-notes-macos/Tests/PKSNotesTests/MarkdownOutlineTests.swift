import XCTest
@testable import PKSNotes

final class MarkdownOutlineTests: XCTestCase {
    func testHeadingsShareSectionRecognitionAndIgnoreFencedCode() {
        let source = """
        Intro

        # Overview
        Text

        ~~~markdown
        ## Not a heading
        ~~~

        ## Details
        ### 深入
        """

        let headings = MarkdownOutline.headings(in: source)
        XCTAssertEqual(headings.map(\.title), ["Overview", "Details", "深入"])
        XCTAssertEqual(headings.map(\.level), [1, 2, 3])

        let sections = MarkdownSection.sections(in: source)
        for heading in headings {
            XCTAssertLessThan(heading.sectionID, sections.count)
            XCTAssertEqual(sections[heading.sectionID].heading, heading.title)
        }
    }

    func testVariableLengthFencesAreSharedByOutlinePreviewAndMindMap() {
        let source = "Intro\n````swift\n```\n# Hidden tick heading\n~~~\n````\n# Visible\n~~~text\n## Hidden tilde heading\n~~~~\n## Next"

        XCTAssertEqual(MarkdownOutline.headings(in: source).map(\.title), ["Visible", "Next"])
        XCTAssertEqual(MarkdownSection.sections(in: source).compactMap(\.heading), ["Visible", "Next"])
        XCTAssertEqual(MindMapOutline.nodes(in: source).map(\.title), ["Visible", "Next"])

        let indentedSource = "first\n```\nprint(1)\n```\n    print(2)\nlast"
        XCTAssertEqual(
            MindMapOutline.blockCodeLineFlags(in: indentedSource),
            [false, true, true, true, true, false]
        )
    }

    func testPrecomputedCodeLineFlagsPreservePreviewAndOutlineProjection() {
        let source = """
        # Visible
        Intro
        ~~~swift
        ## Hidden
        print("x")
        ~~~
        ## Second
        Body
        """
        let codeLines = MindMapOutline.blockCodeLineFlags(in: source)

        XCTAssertEqual(
            MarkdownOutline.headings(in: source, codeLines: codeLines).map(\.title),
            MarkdownOutline.headings(in: source).map(\.title)
        )
        XCTAssertEqual(
            MarkdownSection.sections(in: source, codeLines: codeLines).map(\.heading),
            MarkdownSection.sections(in: source).map(\.heading)
        )
        XCTAssertEqual(
            MarkdownPreviewParsing.prepare(source, match: nil, codeLines: codeLines).map(\.source.markdown),
            MarkdownPreviewParsing.prepare(source, match: nil).map(\.source.markdown)
        )
    }

    func testBlockCodeClassificationKeepsMindMapStructureAndFingerprintsIndependent() {
        let source = """
        # Root
        - Parent
          body text
          - Child
            ~~~swift
            ## Hidden
            ~~~
        ## Visible
        """

        let flags = MindMapOutline.blockCodeLineFlags(in: source)
        XCTAssertEqual(flags.count, source.components(separatedBy: "\n").count)
        XCTAssertTrue(flags[4])
        XCTAssertTrue(flags[5])
        XCTAssertTrue(flags[6])
        XCTAssertFalse(flags[7])

        let nodes = MindMapOutline.nodes(in: source)
        XCTAssertEqual(nodes.map(\.title), ["Root", "Parent", "Child", "Visible"])
        XCTAssertTrue(nodes.contains { $0.attachedBodyFingerprint != 0 })
    }

    func testSemanticSnapshotMatchesCanonicalRawMarkdownProjections() throws {
        let source = """
        # Root
        Intro with [Guide](Docs/Guide.md)

        - Parent
          body
          - Child
            [Reference](../Reference.md)

        ~~~markdown
        ## Hidden
        [Ignored](Hidden.md)
        ~~~

        ## Visible
        """

        let snapshot = try XCTUnwrap(MarkdownSemanticSnapshot.build(
            identity: "/tmp/Note.md",
            revision: 7,
            source: source
        ))
        let directNodes = MindMapOutline.nodes(in: source)
        let directCodeLines = MindMapOutline.blockCodeLineFlags(in: source)
        let directHeadings = MarkdownOutline.headings(in: source)
        let directLinks = MindMapOutline.knowledgeLinks(in: source)

        XCTAssertEqual(snapshot.key.identity, "/tmp/Note.md")
        XCTAssertEqual(snapshot.key.revision, 7)
        XCTAssertEqual(snapshot.nodes, directNodes)
        XCTAssertEqual(snapshot.codeLines, directCodeLines)
        XCTAssertEqual(snapshot.headings, directHeadings)
        XCTAssertEqual(snapshot.knowledgeLinks, directLinks)
        XCTAssertEqual(snapshot.lineStartOffsets, MindMapOutline.lineStartOffsets(in: source))
        XCTAssertEqual(
            snapshot.rawPreviewSectionStartLines,
            MarkdownOutline.previewSectionStartLines(
                in: source,
                codeLines: directCodeLines
            )
        )
        XCTAssertEqual(snapshot.parentNodeIDs, MindMapOutline.parentIDs(in: directNodes))
        XCTAssertEqual(
            snapshot.nodePresentations,
            MindMapOutline.presentations(in: source, nodes: directNodes)
        )
    }

    func testPrecomputedNodesPreserveCodeAndLinkScanningSemantics() {
        let source = """
        # Root
        - Parent
          body [One](One.md)
          - Child
            ~~~swift
            [Ignored](Hidden.md)
            ~~~
            [Two](Two.md)
        """
        let nodes = MindMapOutline.nodes(in: source)

        XCTAssertEqual(
            MindMapOutline.blockCodeLineFlags(in: source, nodes: nodes),
            MindMapOutline.blockCodeLineFlags(in: source)
        )
        XCTAssertEqual(
            MindMapOutline.knowledgeLinks(in: source, nodes: nodes),
            MindMapOutline.knowledgeLinks(in: source)
        )
    }

    func testCachedPreviewSectionLocatorMatchesCanonicalLookup() throws {
        let headingDocument = """
        # Root
        Intro 😀 text.

        ## First
        Paragraph one.

        ~~~swift
        ## Not a section
        ~~~

        ## Second
        Final paragraph.
        """
        let proseParagraph = String(repeating: "A long prose sentence with words. ", count: 80)
        let longProse = Array(repeating: proseParagraph, count: 12)
            .joined(separator: "\n\n")

        for source in [headingDocument, longProse] {
            let codeLines = MindMapOutline.blockCodeLineFlags(in: source)
            let starts = MarkdownOutline.previewSectionStartLines(
                in: source,
                codeLines: codeLines
            )
            let lineOffsets = MindMapOutline.lineStartOffsets(in: source)
            XCTAssertFalse(starts.isEmpty)

            for line in lineOffsets.indices {
                XCTAssertEqual(
                    MarkdownOutline.previewSectionID(
                        containingLineIndex: line,
                        sectionStartLines: starts
                    ),
                    MarkdownOutline.previewSectionID(
                        containingLineIndex: line,
                        in: source
                    )
                )
            }
            XCTAssertNil(
                MarkdownOutline.previewSectionID(
                    containingLineIndex: lineOffsets.count,
                    in: source
                )
            )

            let utf16Length = (source as NSString).length
            let sampleOffsets = Set(
                [0, utf16Length]
                + lineOffsets
                + lineOffsets.map { min(utf16Length, $0 + 1) }
            )
            for offset in sampleOffsets {
                XCTAssertEqual(
                    MarkdownOutline.previewSectionID(
                        containingUTF16Offset: offset,
                        lineStartOffsets: lineOffsets,
                        sectionStartLines: starts
                    ),
                    MarkdownOutline.previewSectionID(
                        containingUTF16Offset: offset,
                        in: source
                    )
                )
            }
        }
    }

    func testHeadingOffsetsUseUTF16ForNativeTextViewSelection() {
        let source = "😀 preface\n# 标题\nBody\n## Next"
        let headings = MarkdownOutline.headings(in: source)
        XCTAssertEqual(headings.count, 2)

        let ns = source as NSString
        XCTAssertTrue(ns.substring(from: headings[0].utf16Offset).hasPrefix("# 标题"))
        XCTAssertTrue(ns.substring(from: headings[1].utf16Offset).hasPrefix("## Next"))
        XCTAssertEqual(
            MarkdownOutline.lineRange(in: source, lineIndex: 1),
            NSRange(location: ("😀 preface\n" as NSString).length, length: ("# 标题" as NSString).length)
        )
        XCTAssertNil(MarkdownOutline.lineRange(in: source, lineIndex: 99))
    }

    func testMindMapLineNavigationResolvesContainingPreviewSection() {
        let source = "Intro\n# First\nBody\n```\n# Not a section\n```\n## Nested\n- selected\n# Second\nEnd\n"

        XCTAssertEqual(MarkdownOutline.previewSectionID(containingLineIndex: 0, in: source), 0)
        XCTAssertEqual(MarkdownOutline.previewSectionID(containingLineIndex: 4, in: source), 1,
                       "A heading-looking line inside a fence stays in the enclosing section.")
        XCTAssertEqual(MarkdownOutline.previewSectionID(containingLineIndex: 7, in: source), 2)
        XCTAssertEqual(MarkdownOutline.previewSectionID(containingLineIndex: 9, in: source), 3)
        XCTAssertEqual(MarkdownOutline.previewSectionID(containingLineIndex: 10, in: source), 3)
        XCTAssertNil(MarkdownOutline.previewSectionID(containingLineIndex: -1, in: source))
        XCTAssertNil(MarkdownOutline.previewSectionID(containingLineIndex: 11, in: source))
    }

    func testCachedHeadingOffsetRebasesAndRejectsStaleOutlineRows() {
        let original = MarkdownOutline.headings(in: "# First\n# Second")
        let second = original[1]
        let edited = "Intro 😀\n# First\nBody\n# Second"
        let current = MarkdownOutline.headings(in: edited)

        XCTAssertEqual(
            MarkdownOutline.currentUTF16Offset(for: second, in: edited),
            current[1].utf16Offset
        )
        XCTAssertNil(
            MarkdownOutline.currentUTF16Offset(for: second, in: "# First\n# Replaced")
        )
        XCTAssertNil(
            MarkdownOutline.currentUTF16Offset(for: second, in: "# Second\n# First")
        )
    }

    func testHeadingFragmentMatchesExactAndSlugWithoutSeeingFencedHeadings() {
        let source = "# Overview\n## Café & 数据\n\n~~~markdown\n## Hidden Heading\n~~~"
        XCTAssertEqual(
            MarkdownOutline.heading(matchingFragment: "Overview", in: source)?.title,
            "Overview"
        )
        XCTAssertEqual(
            MarkdownOutline.heading(matchingFragment: "cafe-数据", in: source)?.title,
            "Café & 数据"
        )
        XCTAssertEqual(
            MarkdownOutline.heading(
                matchingFragment: "Caf%C3%A9%20%26%20%E6%95%B0%E6%8D%AE",
                in: source
            )?.title,
            "Café & 数据"
        )
        XCTAssertNil(MarkdownOutline.heading(matchingFragment: "hidden-heading", in: source))
    }

    func testLinkableHeadingsOmitAmbiguousDuplicateTitles() {
        let source = "# Overview\n## Detail\n## DETAIL\n### Unique"
        XCTAssertEqual(
            MarkdownOutline.linkableHeadings(in: source).map(\.title),
            ["Overview", "Unique"]
        )
    }

    func testDuplicateOutlineHeadingsKeepDistinctSectionTargets() {
        let source = "# Overview\n## Detail\nParagraph\n## Detail\nMore"
        let headings = MarkdownOutline.headings(in: source)
        XCTAssertEqual(headings.map(\.title), ["Overview", "Detail", "Detail"])
        XCTAssertNotEqual(headings[1].sectionID, headings[2].sectionID)
        XCTAssertNotEqual(headings[1].utf16Offset, headings[2].utf16Offset)
    }

    func testLineRangeHandlesCRLFAndStandaloneCRWithoutTrailingCR() throws {
        let crlf = "# Title 😀\r\nSecond\r\n"
        let nsCRLF = crlf as NSString
        XCTAssertEqual(
            nsCRLF.substring(with: try XCTUnwrap(MarkdownOutline.lineRange(in: crlf, lineIndex: 0))),
            "# Title 😀"
        )
        XCTAssertEqual(
            nsCRLF.substring(with: try XCTUnwrap(MarkdownOutline.lineRange(in: crlf, lineIndex: 1))),
            "Second"
        )
        XCTAssertEqual(MarkdownOutline.lineRange(in: crlf, lineIndex: 2), NSRange(location: nsCRLF.length, length: 0))
        XCTAssertNil(MarkdownOutline.lineRange(in: crlf, lineIndex: 3))
        XCTAssertNil(MarkdownOutline.lineRange(in: crlf, lineIndex: -1))

        let crOnly = "First\rSecond"
        let nsCR = crOnly as NSString
        XCTAssertEqual(
            nsCR.substring(with: try XCTUnwrap(MarkdownOutline.lineRange(in: crOnly, lineIndex: 0))),
            "First"
        )
        XCTAssertEqual(
            nsCR.substring(with: try XCTUnwrap(MarkdownOutline.lineRange(in: crOnly, lineIndex: 1))),
            "Second"
        )
        XCTAssertNil(MarkdownOutline.lineRange(in: crOnly, lineIndex: 2))
    }

    func testPreviewSectionStartLinesMatchBetweenLFAndCRLFIncludingLargeChunking() throws {
        let lfSmall = "# Title\nIntro\n## First\nBody 1\n\n## Second\nBody 2\n"
        let crlfSmall = lfSmall.replacingOccurrences(of: "\n", with: "\r\n")
        let lfSmallStarts = MarkdownOutline.previewSectionStartLines(in: lfSmall)
        let crlfSmallStarts = MarkdownOutline.previewSectionStartLines(in: crlfSmall)
        XCTAssertEqual(crlfSmallStarts, lfSmallStarts)
        XCTAssertEqual(lfSmallStarts, [0, 2, 5])

        let paragraph = String(repeating: "Alpha beta gamma delta. ", count: 40)
        let lfLarge = Array(repeating: paragraph, count: 20).joined(separator: "\n\n") + "\n\n"
        let crlfLarge = lfLarge.replacingOccurrences(of: "\n", with: "\r\n")
        let lfLargeStarts = MarkdownOutline.previewSectionStartLines(in: lfLarge)
        let crlfLargeStarts = MarkdownOutline.previewSectionStartLines(in: crlfLarge)
        XCTAssertGreaterThan(lfLargeStarts.count, 1)
        XCTAssertEqual(crlfLargeStarts, lfLargeStarts)

        for startLine in crlfLargeStarts {
            XCTAssertNotNil(MarkdownOutline.lineRange(in: crlfLarge, lineIndex: startLine))
        }
    }

    func testEffectiveAuxiliaryPresentationFallsBackToSheetWhenNarrow() {
        XCTAssertEqual(
            NotesGeometry.effectiveAuxiliaryPresentation(
                preference: "pane",
                availableWidth: 800,
                minimumMainWidth: 640
            ),
            "sheet",
            "Narrow windows that present the inspector as a modal sheet must report sheet presentation so heading/link/annotation jumps auto-dismiss."
        )
        XCTAssertEqual(
            NotesGeometry.effectiveAuxiliaryPresentation(
                preference: "pane",
                availableWidth: 1200,
                minimumMainWidth: 640
            ),
            "pane"
        )
        XCTAssertEqual(
            NotesGeometry.effectiveAuxiliaryPresentation(
                preference: "sheet",
                availableWidth: 1600,
                minimumMainWidth: 640
            ),
            "sheet"
        )
    }

    func testMenuBarKeyboardShortcutsHaveNoCommandCollisions() throws {
        let appURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/PKSNotes/PKSNotesApp.swift")
        let source = try String(contentsOf: appURL, encoding: .utf8)
        let lines = source.components(separatedBy: .newlines)
        guard let commandsStart = lines.firstIndex(where: { $0.contains(".commands {") }),
              let commandsEnd = lines[commandsStart...].firstIndex(where: { $0.contains("private struct SearchStateInvalidationHost") }) else {
            return XCTFail("Could not locate .commands block in PKSNotesApp.swift")
        }

        let regex = try NSRegularExpression(pattern: #"\.keyboardShortcut\(([^)]+)\)"#)
        var seen: [String: Int] = [:]
        for idx in commandsStart..<commandsEnd {
            let line = lines[idx]
            let range = NSRange(line.startIndex..., in: line)
            for match in regex.matches(in: line, range: range) {
                guard let cap = Range(match.range(at: 1), in: line) else { continue }
                let normalized = line[cap].replacingOccurrences(of: " ", with: "")
                if let firstLine = seen[normalized] {
                    XCTFail("Duplicate menu keyboard shortcut \(normalized) at lines \(firstLine + 1) and \(idx + 1)")
                } else {
                    seen[normalized] = idx
                }
            }
        }
        XCTAssertNotNil(seen[#""p",modifiers:.command"#], "Quick Open must own Cmd+P")
        XCTAssertNotNil(seen[#""v",modifiers:[.command,.shift]"#], "Paste as Plain Text must own Cmd+Shift+V")
    }
}
