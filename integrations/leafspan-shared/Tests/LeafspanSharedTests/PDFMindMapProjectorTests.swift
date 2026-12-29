import LeafspanShared
import PDFKit
import XCTest

final class PDFMindMapProjectorTests: XCTestCase {
    func testProjectsOutlineAndPlacesAnnotationsUnderDeepestMatchingSection() {
        let outline: [LeafspanPDFOutlineItem] = [
            LeafspanPDFOutlineItem(
                title: "Chapter 1: Foundations",
                page: 1,
                children: [
                    LeafspanPDFOutlineItem(title: "1.1 Core Concepts", page: 2),
                    LeafspanPDFOutlineItem(title: "1.2 Trade-offs", page: 5)
                ]
            ),
            LeafspanPDFOutlineItem(title: "Chapter 2: Practice", page: 10)
        ]

        let annotations: [LeafspanPDFStudyRecord] = [
            LeafspanPDFStudyRecord(
                pdfKey: "Papers/Systems Design.pdf",
                page: 3,
                quote: "Local-first storage avoids hidden databases.",
                note: "Matches Leafspan architecture",
                color: .yellow,
                anchorFragment: "page=3&rects=0.10,0.20,0.50,0.05&fp=0123456789abcdef"
            ),
            LeafspanPDFStudyRecord(
                pdfKey: "Papers/Systems Design.pdf",
                page: 12,
                quote: "Measure cold start before optimizing.",
                note: "",
                color: .green
            )
        ]

        let result = LeafspanPDFMindMapProjector.project(
            title: "Systems Design",
            pdfLinkPath: "Systems Design.pdf",
            outline: outline,
            annotations: annotations
        )

        XCTAssertEqual(result.suggestedFilename, "Systems Design - Mind Map.md")
        XCTAssertEqual(result.outlineNodeCount, 4)
        XCTAssertEqual(result.annotationCount, 2)
        XCTAssertTrue(result.markdown.contains("type: mindmap"))
        XCTAssertTrue(result.markdown.contains("tags: [pdf-mindmap]"))
        XCTAssertTrue(result.markdown.contains("# Systems Design"))
        XCTAssertTrue(result.markdown.contains("- Chapter 1: Foundations ([p. 1](Systems%20Design.pdf#page=1))"))
        XCTAssertTrue(result.markdown.contains("  - 1.1 Core Concepts ([p. 2](Systems%20Design.pdf#page=2))"))
        // Page 3 annotation must nest under 1.1 Core Concepts (page 2) at depth 2 (4 spaces)
        XCTAssertTrue(result.markdown.contains("    - Local-first storage avoids hidden databases. ([p. 3](Systems%20Design.pdf#page=3&rects=0.10,0.20,0.50,0.05&fp=0123456789abcdef))"))
        XCTAssertTrue(result.markdown.contains("      > Matches Leafspan architecture"))
        // Page 12 annotation must nest under Chapter 2: Practice (page 10) at depth 1 (2 spaces)
        XCTAssertTrue(result.markdown.contains("  - Measure cold start before optimizing. ([p. 12](Systems%20Design.pdf#page=12))"))
    }

    func testProjectsAnnotationsGroupedByPageWhenOutlineIsMissing() {
        let annotations: [LeafspanPDFStudyRecord] = [
            LeafspanPDFStudyRecord(pdfKey: "Notes.pdf", page: 4, quote: "Second highlight"),
            LeafspanPDFStudyRecord(pdfKey: "Notes.pdf", page: 2, quote: "First highlight", note: "Remember this")
        ]

        let result = LeafspanPDFMindMapProjector.project(
            title: "Notes",
            pdfLinkPath: "Notes.pdf",
            outline: [],
            annotations: annotations
        )

        XCTAssertEqual(result.outlineNodeCount, 0)
        XCTAssertEqual(result.annotationCount, 2)
        let page2Range = try? XCTUnwrap(result.markdown.range(of: "- [Page 2](Notes.pdf#page=2)"))
        let page4Range = try? XCTUnwrap(result.markdown.range(of: "- [Page 4](Notes.pdf#page=4)"))
        XCTAssertNotNil(page2Range)
        XCTAssertNotNil(page4Range)
        if let p2 = page2Range, let p4 = page4Range {
            XCTAssertTrue(p2.lowerBound < p4.lowerBound)
        }
        XCTAssertTrue(result.markdown.contains("  - First highlight ([p. 2](Notes.pdf#page=2))"))
        XCTAssertTrue(result.markdown.contains("    > Remember this"))
    }

    func testProjectsStarterSkeletonWhenNeitherOutlineNorAnnotationsExist() {
        let result = LeafspanPDFMindMapProjector.project(
            title: "Blank Paper",
            pdfLinkPath: "Blank Paper.pdf",
            outline: [],
            annotations: []
        )

        XCTAssertEqual(result.outlineNodeCount, 0)
        XCTAssertEqual(result.annotationCount, 0)
        XCTAssertTrue(result.markdown.contains("# Blank Paper"))
        XCTAssertTrue(result.markdown.contains("- Source ([Page 1](Blank%20Paper.pdf#page=1))"))
        XCTAssertTrue(result.markdown.contains("- Key Takeaways"))
    }

    func testExtractsOutlineFromLivePDFDocument() {
        let doc = PDFDocument()
        let page1 = PDFPage()
        let page2 = PDFPage()
        doc.insert(page1, at: 0)
        doc.insert(page2, at: 1)

        let root = PDFOutline()
        let ch1 = PDFOutline()
        ch1.label = "Introduction"
        ch1.destination = PDFDestination(page: page1, at: CGPoint(x: 0, y: 700))
        let ch2 = PDFOutline()
        ch2.label = "Conclusion"
        ch2.destination = PDFDestination(page: page2, at: CGPoint(x: 0, y: 700))
        root.insertChild(ch1, at: 0)
        root.insertChild(ch2, at: 1)
        doc.outlineRoot = root

        let extracted = LeafspanPDFMindMapProjector.extractOutline(from: doc)
        XCTAssertEqual(extracted.count, 2)
        XCTAssertEqual(extracted[0].title, "Introduction")
        XCTAssertEqual(extracted[0].page, 1)
        XCTAssertEqual(extracted[1].title, "Conclusion")
        XCTAssertEqual(extracted[1].page, 2)

        let url = URL(fileURLWithPath: "/tmp/Research Paper.pdf")
        let projected = LeafspanPDFMindMapProjector.project(
            document: doc,
            pdfURL: url,
            workspaceRoot: nil,
            sidecarRecords: []
        )
        XCTAssertEqual(projected.outlineNodeCount, 2)
        XCTAssertTrue(projected.markdown.contains("- Introduction ([p. 1](Research%20Paper.pdf#page=1))"))
        XCTAssertTrue(projected.markdown.contains("- Conclusion ([p. 2](Research%20Paper.pdf#page=2))"))
    }

    func testEncodesHashQueryBracketsPercentAndQuotesSpecialYAMLScalars() {
        let outline = [
            LeafspanPDFOutlineItem(title: "Section 1", page: 2)
        ]
        let anchor = LeafspanPDFSourceAnchor(
            page: 4,
            normalizedRects: [CGRect(x: 0.1, y: 0.2, width: 0.5, height: 0.05)],
            fingerprint: "0123456789abcdef"
        )
        let annotations = [
            LeafspanPDFStudyRecord(
                pdfKey: "Lecture #1 (Part 2)?.pdf",
                page: 4,
                quote: "Important quote",
                anchorFragment: anchor?.fragment
            )
        ]
        let options = LeafspanPDFMindMapProjectionOptions(
            tags: ["pdf-mindmap", "study/v1:alpha", "-draft", "a,b", #"quote\path"tag"#]
        )

        let result = LeafspanPDFMindMapProjector.project(
            title: "Lecture #1",
            pdfLinkPath: #"Lecture #1 (100%) [v2]?.pdf"#,
            outline: outline,
            annotations: annotations,
            options: options
        )

        let expectedEncoded = "Lecture%20%231%20%28100%25%29%20%5Bv2%5D%3F.pdf"
        XCTAssertTrue(result.markdown.contains("- Section 1 ([p. 2](\(expectedEncoded)#page=2))"))
        XCTAssertTrue(result.markdown.contains("  - Important quote ([p. 4](\(expectedEncoded)#\(anchor!.fragment)))"))
        XCTAssertTrue(result.markdown.contains(#"tags: [pdf-mindmap, "study/v1:alpha", "-draft", "a,b", "quote\\path\"tag"]"#))

        let targetURL = URL(string: "\(expectedEncoded)#page=2")
        XCTAssertNotNil(targetURL)
        XCTAssertEqual(targetURL.flatMap { LeafspanPDFPageReference.page(from: $0) }, 2)

        let parsed = LeafspanTagAndFrontmatterParser.parse(markdown: result.markdown)
        XCTAssertEqual(parsed.frontmatter?.firstValue(forKey: "source"), #"Lecture #1 (100%) [v2]?.pdf"#)
        XCTAssertEqual(parsed.frontmatter?.values(forKey: "tags"), ["pdf-mindmap", "study/v1:alpha", "-draft", "a,b", #"quote\path"tag"#])
        XCTAssertTrue(parsed.frontmatterTags.contains("pdf-mindmap"))
    }

    func testSanitizesMalformedAnchorFragmentToCleanPageFallback() {
        let malformed = LeafspanPDFStudyRecord(
            pdfKey: "Notes.pdf",
            page: 7,
            quote: "Broken anchor fallback",
            anchorFragment: "page=7&bad#fragment with spaces"
        )

        let result = LeafspanPDFMindMapProjector.project(
            title: "Notes",
            pdfLinkPath: "Notes.pdf",
            outline: [],
            annotations: [malformed]
        )

        XCTAssertTrue(result.markdown.contains("  - Broken anchor fallback ([p. 7](Notes.pdf#page=7))"))
        XCTAssertFalse(result.markdown.contains("bad#fragment"))
    }

    func testExtractOutlineStrictlyEnforcesMaxNodesAcrossNestedChildren() {
        let doc = PDFDocument()
        let page1 = PDFPage()
        let page2 = PDFPage()
        doc.insert(page1, at: 0)
        doc.insert(page2, at: 1)

        let root = PDFOutline()
        let ch1 = PDFOutline()
        ch1.label = "Chapter 1"
        ch1.destination = PDFDestination(page: page1, at: CGPoint(x: 0, y: 700))
        let sec1 = PDFOutline()
        sec1.label = "1.1 First"
        sec1.destination = PDFDestination(page: page1, at: CGPoint(x: 0, y: 650))
        let sec2 = PDFOutline()
        sec2.label = "1.2 Second"
        sec2.destination = PDFDestination(page: page2, at: CGPoint(x: 0, y: 700))
        ch1.insertChild(sec1, at: 0)
        ch1.insertChild(sec2, at: 1)

        let ch2 = PDFOutline()
        ch2.label = "Chapter 2"
        ch2.destination = PDFDestination(page: page2, at: CGPoint(x: 0, y: 600))

        root.insertChild(ch1, at: 0)
        root.insertChild(ch2, at: 1)
        doc.outlineRoot = root

        let capped = LeafspanPDFMindMapProjector.extractOutline(from: doc, maxNodes: 2)
        func countNodes(_ items: [LeafspanPDFOutlineItem]) -> Int {
            items.reduce(0) { $0 + 1 + countNodes($1.children) }
        }
        XCTAssertEqual(countNodes(capped), 2)
        XCTAssertEqual(capped.first?.title, "Chapter 1")
        XCTAssertEqual(capped.first?.children.map(\.title), ["1.1 First"])
    }

    func testProjectFallsBackToRecordPageWhenAnchorFragmentPageMismatches() {
        let mismatchedAnchor = LeafspanPDFSourceAnchor(
            page: 99,
            normalizedRects: [CGRect(x: 0.1, y: 0.2, width: 0.5, height: 0.05)],
            fingerprint: "0123456789abcdef"
        )
        let record = LeafspanPDFStudyRecord(
            pdfKey: "Notes.pdf",
            page: 3,
            quote: "Anchor page mismatch",
            anchorFragment: mismatchedAnchor?.fragment
        )

        let result = LeafspanPDFMindMapProjector.project(
            title: "Notes",
            pdfLinkPath: "Notes.pdf",
            outline: [],
            annotations: [record]
        )

        XCTAssertTrue(result.markdown.contains("  - Anchor page mismatch ([p. 3](Notes.pdf#page=3))"))
        XCTAssertFalse(result.markdown.contains("page=99"))
    }

    func testExtractOutlineHandlesIntMaxWithoutOverflowAndNonPositiveDepth() {
        let doc = PDFDocument()
        let page1 = PDFPage()
        doc.insert(page1, at: 0)

        let root = PDFOutline()
        let ch1 = PDFOutline()
        ch1.label = "Chapter 1"
        ch1.destination = PDFDestination(page: page1, at: CGPoint(x: 0, y: 700))
        root.insertChild(ch1, at: 0)
        doc.outlineRoot = root

        let extracted = LeafspanPDFMindMapProjector.extractOutline(from: doc, maxNodes: Int.max)
        XCTAssertEqual(extracted.count, 1)
        XCTAssertEqual(extracted.first?.title, "Chapter 1")

        let zeroDepth = LeafspanPDFMindMapProjector.extractOutline(from: doc, maxDepth: 0, maxNodes: 10)
        XCTAssertTrue(zeroDepth.isEmpty)
    }

    func testExtractOutlineNormalizesCRLFLabelsToSingleSpace() {
        let doc = PDFDocument()
        let page1 = PDFPage()
        doc.insert(page1, at: 0)

        let root = PDFOutline()
        let ch1 = PDFOutline()
        ch1.label = "Chapter 1\r\nIntro\u{2028}Section"
        ch1.destination = PDFDestination(page: page1, at: CGPoint(x: 0, y: 700))
        root.insertChild(ch1, at: 0)
        doc.outlineRoot = root

        let extracted = LeafspanPDFMindMapProjector.extractOutline(from: doc)
        XCTAssertEqual(extracted.first?.title, "Chapter 1 Intro Section")
    }

    func testProjectFiltersBlankTagsAndOmitsInvalidPageLinks() {
        let json = """
        {
            "id": "00000000-0000-0000-0000-000000000001",
            "pdfKey": "Notes.pdf",
            "page": 0,
            "quote": "Unpaged note",
            "note": "Needs manual check",
            "color": "yellow",
            "createdAt": 0
        }
        """.data(using: .utf8)!
        let invalidPage = try! JSONDecoder().decode(LeafspanPDFStudyRecord.self, from: json)
        let validPage = LeafspanPDFStudyRecord(
            pdfKey: "Notes.pdf",
            page: 2,
            quote: "Valid highlight"
        )
        var options = LeafspanPDFMindMapProjectionOptions(tags: ["  ", "", "pdf-mindmap", "\n"])
        options.maxQuoteLength = 0

        let result = LeafspanPDFMindMapProjector.project(
            title: "Notes",
            pdfLinkPath: "Notes.pdf",
            outline: [],
            annotations: [invalidPage, validPage],
            options: options
        )

        XCTAssertEqual(invalidPage.page, 1)
        XCTAssertTrue(result.markdown.contains("tags: [pdf-mindmap]"))
        XCTAssertFalse(result.markdown.contains("\"\""))
        XCTAssertTrue(result.markdown.contains("- [Page 1](Notes.pdf#page=1)"))
        XCTAssertTrue(result.markdown.contains("- [Page 2](Notes.pdf#page=2)"))
        XCTAssertFalse(result.markdown.contains("#page=0"))
        XCTAssertFalse(result.markdown.contains("[p. 0]"))
        XCTAssertTrue(result.markdown.contains("  - V… ([p. 2](Notes.pdf#page=2))"))
        XCTAssertTrue(result.markdown.contains("  - U… ([p. 1](Notes.pdf#page=1))"))
        XCTAssertTrue(result.markdown.contains("    > Needs manual check"))
    }

    func testProjectNormalizesCRLFInTitleOutlineAndAnnotations() {
        let outline = [
            LeafspanPDFOutlineItem(title: "Part 1\r\nOverview", page: 1)
        ]
        let record = LeafspanPDFStudyRecord(
            pdfKey: "Notes.pdf",
            page: 1,
            quote: "First\r\nSecond",
            note: "Line A\r\nLine B"
        )
        let result = LeafspanPDFMindMapProjector.project(
            title: "My\r\nBook",
            pdfLinkPath: "Notes.pdf",
            outline: outline,
            annotations: [record],
            options: LeafspanPDFMindMapProjectionOptions(includeFrontmatter: false)
        )

        XCTAssertTrue(result.markdown.contains("# My Book"))
        XCTAssertTrue(result.markdown.contains("- Part 1 Overview ([p. 1](Notes.pdf#page=1))"))
        XCTAssertTrue(result.markdown.contains("  - First Second ([p. 1](Notes.pdf#page=1))"))
        XCTAssertTrue(result.markdown.contains("    > Line A Line B"))
        XCTAssertFalse(result.markdown.contains("  Book"))
        XCTAssertFalse(result.markdown.contains("  Overview"))
        XCTAssertFalse(result.markdown.contains("  Second"))
        XCTAssertFalse(result.markdown.contains("  Line B"))
    }

    func testExtractOutlineReturnsEmptyForLockedPDF() throws {
        let doc = PDFDocument()
        let page1 = PDFPage()
        doc.insert(page1, at: 0)

        let root = PDFOutline()
        let ch1 = PDFOutline()
        ch1.label = "Locked Chapter"
        ch1.destination = PDFDestination(page: page1, at: CGPoint(x: 0, y: 700))
        root.insertChild(ch1, at: 0)
        doc.outlineRoot = root

        let tmpURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-locked-outline-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: tmpURL) }

        XCTAssertTrue(doc.write(
            to: tmpURL,
            withOptions: [
                .ownerPasswordOption: "owner-secret",
                .userPasswordOption: "user-secret"
            ]
        ))

        let locked = try XCTUnwrap(PDFDocument(url: tmpURL))
        XCTAssertTrue(locked.isLocked)
        XCTAssertTrue(LeafspanPDFMindMapProjector.extractOutline(from: locked).isEmpty)
    }

    func testRelativePDFLinkPathAcrossSubfoldersAndYAMLReservedTagQuoting() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-mm-rel-\(UUID().uuidString)", isDirectory: true)
        let papersDir = root.appendingPathComponent("Papers", isDirectory: true)
        let mapsDir = root.appendingPathComponent("MindMaps", isDirectory: true)
        try FileManager.default.createDirectory(at: papersDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: mapsDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let pdfURL = papersDir.appendingPathComponent("Quantum Paper.pdf")
        let rel = LeafspanPDFMindMapProjector.relativePDFLinkPath(
            for: pdfURL,
            relativeTo: mapsDir,
            workspaceRoot: root
        )
        XCTAssertEqual(rel, "../Papers/Quantum Paper.pdf")
        XCTAssertEqual(
            LeafspanPDFMindMapProjector.relativePDFLinkPath(for: pdfURL, relativeTo: papersDir, workspaceRoot: root),
            "Quantum Paper.pdf"
        )

        let result = LeafspanPDFMindMapProjector.project(
            title: "Quantum Paper",
            pdfLinkPath: rel,
            outline: [],
            annotations: [],
            options: LeafspanPDFMindMapProjectionOptions(tags: ["true", "null", "2026", "study"])
        )
        XCTAssertTrue(result.markdown.contains("source: \"../Papers/Quantum Paper.pdf\""))
        XCTAssertTrue(result.markdown.contains("tags: [\"true\", \"null\", \"2026\", study]"))
        XCTAssertTrue(result.markdown.contains("../Papers/Quantum%20Paper.pdf#page=1"))
    }

    func testTrilingualSkeletonAnnotationsAndSuggestedFilename() {
        let zhEmpty = LeafspanPDFMindMapProjector.project(
            title: "量子力学",
            pdfLinkPath: "Quantum.pdf",
            outline: [],
            annotations: [],
            language: .simplifiedChinese
        )
        XCTAssertEqual(zhEmpty.suggestedFilename, "量子力学 思维导图.md")
        XCTAssertTrue(zhEmpty.markdown.contains("- 来源（[第 1 页](Quantum.pdf#page=1)）"))
        XCTAssertTrue(zhEmpty.markdown.contains("- 核心要点"))
        XCTAssertTrue(zhEmpty.markdown.contains("- 待思考问题"))

        let jaEmpty = LeafspanPDFMindMapProjector.project(
            title: "量子力学",
            pdfLinkPath: "Quantum.pdf",
            outline: [],
            annotations: [],
            language: .japanese
        )
        XCTAssertEqual(jaEmpty.suggestedFilename, "量子力学 マインドマップ.md")
        XCTAssertTrue(jaEmpty.markdown.contains("- 出典（[1 ページ](Quantum.pdf#page=1)）"))
        XCTAssertTrue(jaEmpty.markdown.contains("- 重要なポイント"))
        XCTAssertTrue(jaEmpty.markdown.contains("- 疑問・論点"))

        let bareHighlight = LeafspanPDFStudyRecord(pdfKey: "Quantum.pdf", page: 3, quote: "", note: "")
        let jaGrouped = LeafspanPDFMindMapProjector.project(
            title: "量子力学",
            pdfLinkPath: "Quantum.pdf",
            outline: [],
            annotations: [bareHighlight],
            language: .japanese
        )
        XCTAssertTrue(jaGrouped.markdown.contains("- [3 ページ](Quantum.pdf#page=3)"))
        XCTAssertTrue(jaGrouped.markdown.contains("  - ハイライト ([p. 3](Quantum.pdf#page=3))"))
    }

    func testMergeIncrementalAnnotationsAppendsOnlyNewHighlightsAndIsIdempotent() throws {
        let anchor1 = try XCTUnwrap(LeafspanPDFSourceAnchor(
            page: 1,
            normalizedRects: [CGRect(x: 0.1, y: 0.2, width: 0.4, height: 0.04)],
            fingerprint: "0123456789abcdef"
        )).fragment
        let anchor2 = try XCTUnwrap(LeafspanPDFSourceAnchor(
            page: 2,
            normalizedRects: [CGRect(x: 0.1, y: 0.3, width: 0.4, height: 0.04)],
            fingerprint: "fedcba9876543210"
        )).fragment
        let r1 = LeafspanPDFStudyRecord(
            pdfKey: "Paper.pdf",
            page: 1,
            quote: "First quote",
            note: "Initial note",
            anchorFragment: anchor1
        )
        let r2 = LeafspanPDFStudyRecord(
            pdfKey: "Paper.pdf",
            page: 2,
            quote: "Second quote",
            note: "Follow-up",
            anchorFragment: anchor2
        )
        let initial = """
        ---
        type: mindmap
        source: Paper.pdf
        ---

        # Paper
        - My Custom Outline Branch
          - First quote ([p. 1](Paper.pdf#\(anchor1)))
            > Initial note
        """

        let firstSync = LeafspanPDFMindMapProjector.mergeIncrementalAnnotations(
            existingMarkdown: initial,
            pdfLinkPath: "Paper.pdf",
            annotations: [r1, r2],
            language: .english
        )
        XCTAssertEqual(firstSync.addedCount, 1)
        XCTAssertTrue(firstSync.markdown.contains("- My Custom Outline Branch"))
        XCTAssertTrue(firstSync.markdown.contains("- Highlights & Notes"))
        XCTAssertTrue(firstSync.markdown.contains("  - Second quote ([p. 2](Paper.pdf#\(anchor2)))"))
        XCTAssertTrue(firstSync.markdown.contains("    > Follow-up"))

        let secondSync = LeafspanPDFMindMapProjector.mergeIncrementalAnnotations(
            existingMarkdown: firstSync.markdown,
            pdfLinkPath: "Paper.pdf",
            annotations: [r1, r2],
            language: .english
        )
        XCTAssertEqual(secondSync.addedCount, 0)
        XCTAssertEqual(secondSync.markdown, firstSync.markdown)
    }

    func testParseTagsStripsHashesDeduplicatesAndSplitsMultilingualSeparators() {
        let parsed = LeafspanPDFMindMapProjectionOptions.parseTags("  #pdf-mindmap, Study，#study\n  reading , #  , PAPER  ")
        XCTAssertEqual(parsed, ["pdf-mindmap", "Study", "reading", "PAPER"])
        XCTAssertEqual(LeafspanPDFMindMapProjectionOptions.parseTags("   , ，\n "), [])
        XCTAssertEqual(LeafspanPDFMindMapProjectionOptions.maxQuoteLengthPresets, [80, 140, 240, 400])
    }

    func testMergeIncrementalAnnotationsRespectsIncludeAnnotationsDisabled() {
        let existing = "- Existing\n"
        let ann = LeafspanPDFStudyRecord(
            id: UUID(),
            pdfKey: "book.pdf",
            page: 2,
            quote: "Important quote",
            note: "",
            color: .yellow,
            createdAt: Date(timeIntervalSince1970: 1_798_538_400)
        )
        let skipped = LeafspanPDFMindMapProjector.mergeIncrementalAnnotations(
            existingMarkdown: existing,
            pdfLinkPath: "book.pdf",
            annotations: [ann],
            options: LeafspanPDFMindMapProjectionOptions(includeAnnotations: false),
            language: .english
        )
        XCTAssertEqual(skipped.addedCount, 0)
        XCTAssertEqual(skipped.markdown, existing)
    }

    func testIsEligibleMarkdownMindMapTargetAcceptsOnlyMarkdownExtensions() {
        XCTAssertTrue(LeafspanPDFMindMapProjector.isEligibleMarkdownMindMapTarget(URL(fileURLWithPath: "/tmp/note.md")))
        XCTAssertTrue(LeafspanPDFMindMapProjector.isEligibleMarkdownMindMapTarget(URL(fileURLWithPath: "/tmp/note.MARKDOWN")))
        XCTAssertFalse(LeafspanPDFMindMapProjector.isEligibleMarkdownMindMapTarget(URL(fileURLWithPath: "/tmp/board.leafnote")))
        XCTAssertFalse(LeafspanPDFMindMapProjector.isEligibleMarkdownMindMapTarget(URL(fileURLWithPath: "/tmp/map.xmind")))
        XCTAssertFalse(LeafspanPDFMindMapProjector.isEligibleMarkdownMindMapTarget(URL(fileURLWithPath: "/tmp/paper.pdf")))
        XCTAssertFalse(LeafspanPDFMindMapProjector.isEligibleMarkdownMindMapTarget(nil))
    }

    func testSyncAnnotationsToFileRejectsUnsafeTargetsWithoutClobberingExistingContent() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("shared-mm-sync-guard-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let pdfURL = root.appendingPathComponent("Paper.pdf")
        let record = LeafspanPDFStudyRecord(
            id: UUID(),
            pdfKey: "Paper.pdf",
            page: 1,
            quote: "Guarded highlight",
            note: "",
            color: .yellow,
            createdAt: Date(timeIntervalSince1970: 1_798_538_400)
        )

        // 1. Non-Markdown target (.leafnote package)
        let leafnoteURL = root.appendingPathComponent("Board.leafnote", isDirectory: true)
        try FileManager.default.createDirectory(at: leafnoteURL, withIntermediateDirectories: true)
        XCTAssertThrowsError(
            try LeafspanPDFMindMapProjector.syncAnnotationsToFile(
                mindMapURL: leafnoteURL,
                pdfURL: pdfURL,
                workspaceRoot: root,
                annotations: [record]
            )
        ) { error in
            XCTAssertEqual(error as? LeafspanPDFMindMapSyncError, .nonMarkdownTarget)
        }

        // 2. Missing target does not fabricate a file
        let missingURL = root.appendingPathComponent("Missing.md")
        XCTAssertThrowsError(
            try LeafspanPDFMindMapProjector.syncAnnotationsToFile(
                mindMapURL: missingURL,
                pdfURL: pdfURL,
                workspaceRoot: root,
                annotations: [record]
            )
        ) { error in
            XCTAssertEqual(error as? LeafspanPDFMindMapSyncError, .missingTargetFile)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: missingURL.path))

        // 3. Evicted cloud placeholder preserves on-disk content
        let realMapURL = root.appendingPathComponent("Study.md")
        try "- Keep Me Intact\n".write(to: realMapURL, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(
            try LeafspanPDFMindMapProjector.syncAnnotationsToFile(
                mindMapURL: realMapURL,
                pdfURL: pdfURL,
                workspaceRoot: root,
                annotations: [record],
                isEvicted: { _ in true }
            )
        ) { error in
            XCTAssertEqual(error as? LeafspanPDFMindMapSyncError, .cloudPlaceholderNotDownloaded)
        }
        XCTAssertEqual(try String(contentsOf: realMapURL, encoding: .utf8), "- Keep Me Intact\n")

        // 4. Symlink target is rejected without modifying target
        let linkURL = root.appendingPathComponent("Alias.md")
        try FileManager.default.createSymbolicLink(at: linkURL, withDestinationURL: realMapURL)
        XCTAssertThrowsError(
            try LeafspanPDFMindMapProjector.syncAnnotationsToFile(
                mindMapURL: linkURL,
                pdfURL: pdfURL,
                workspaceRoot: root,
                annotations: [record]
            )
        ) { error in
            XCTAssertEqual(error as? LeafspanPDFMindMapSyncError, .symbolicLinkNotAllowed)
        }
        XCTAssertEqual(try String(contentsOf: realMapURL, encoding: .utf8), "- Keep Me Intact\n")

        // 5. Invalid UTF-8 content is rejected without clobbering
        let binaryURL = root.appendingPathComponent("Corrupt.md")
        let badBytes = Data([0xFF, 0xFE, 0x80, 0x81])
        try badBytes.write(to: binaryURL)
        XCTAssertThrowsError(
            try LeafspanPDFMindMapProjector.syncAnnotationsToFile(
                mindMapURL: binaryURL,
                pdfURL: pdfURL,
                workspaceRoot: root,
                annotations: [record]
            )
        ) { error in
            XCTAssertEqual(error as? LeafspanPDFMindMapSyncError, .unreadableTargetFile)
        }
        XCTAssertEqual(try Data(contentsOf: binaryURL), badBytes)
    }
}
