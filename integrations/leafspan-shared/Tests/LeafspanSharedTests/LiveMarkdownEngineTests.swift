import Foundation
import Testing
@testable import LeafspanShared

@Suite("Live Markdown Engine")
struct LiveMarkdownEngineTests {
    @Test("Restores engine mode with livePreview as default")
    func restoresEngineModeDefault() {
        #expect(LeafspanMarkdownEditorEngineMode.restored(from: nil) == .livePreview)
        #expect(LeafspanMarkdownEditorEngineMode.restored(from: "unknown") == .livePreview)
        #expect(LeafspanMarkdownEditorEngineMode.restored(from: "classicSource") == .classicSource)
        #expect(LeafspanMarkdownEditorEngineMode.restored(from: "livePreview") == .livePreview)
    }

    @Test("Parses headings, tasks, blockquotes, code fences, and inline formatting")
    func parsesMarkdownBlocksAndInlineSpans() {
        let md = """
        # Title
        Body with **bold**, *italic*, ~~strike~~, `code`, and [Link](https://example.com).
        - [ ] Open task
        - [x] Done task
        > Quote line
        ```swift
        let x = **not bold**
        ```
        """
        let doc = LeafspanLiveMarkdownEngine.parse(md)
        #expect(doc.lines.count == 8)

        if case .heading(let level) = doc.lines[0].kind {
            #expect(level == 1)
        } else {
            Issue.record("Expected H1 heading on line 0")
        }

        // Line 1 inline spans
        let spans = doc.lines[1].inlineSpans
        #expect(spans.contains { if case .bold = $0 { return true }; return false })
        #expect(spans.contains { if case .italic = $0 { return true }; return false })
        #expect(spans.contains { if case .strikethrough = $0 { return true }; return false })
        #expect(spans.contains { if case .inlineCode = $0 { return true }; return false })
        #expect(spans.contains { if case .link(_, let url, _, _) = $0 { return url == "https://example.com" }; return false })

        // Task items
        if case .taskItem(let checked, _) = doc.lines[2].kind {
            #expect(!checked)
        } else {
            Issue.record("Expected unchecked task item")
        }
        if case .taskItem(let checked, _) = doc.lines[3].kind {
            #expect(checked)
        } else {
            Issue.record("Expected checked task item")
        }

        // Blockquote
        #expect(doc.lines[4].kind == .blockquote)

        // Code fence suppresses inline parsing inside body
        #expect(doc.lines[5].kind == .codeFence(isOpening: true))
        #expect(doc.lines[6].kind == .codeBlockBody)
        #expect(doc.lines[6].inlineSpans.isEmpty)
        #expect(doc.lines[7].kind == .codeFence(isOpening: false))
    }

    @Test("Extracts YAML frontmatter tags and range for capsule folding")
    func extractsFrontmatterTagsAndRange() {
        let md = """
        ---
        title: Study Note
        tags: [swift, textkit, Notes]
        ---

        # Heading
        """
        let fm = LeafspanLiveMarkdownEngine.extractFrontmatter(in: md)
        #expect(fm != nil)
        #expect(fm?.tags == ["swift", "textkit", "Notes"])
        #expect(fm?.propertyCount == 2)

        let doc = LeafspanLiveMarkdownEngine.parse(md)
        #expect(doc.frontmatter != nil)
        #expect(doc.lines.first?.kind == .frontmatter)
    }

    @Test("Toggles task checkbox when tapped on marker area")
    func togglesCheckboxAtUTF16Index() {
        let md = "# Tasks\n- [ ] Write tests\n- [x] Ship\n"
        let doc = LeafspanLiveMarkdownEngine.parse(md)
        guard case .taskItem(_, let checkboxRange) = doc.lines[1].kind else {
            Issue.record("Expected task item on line 1")
            return
        }
        let toggled = LeafspanLiveMarkdownEngine.togglingCheckbox(in: md, atUTF16Index: checkboxRange.location + 1)
        #expect(toggled?.text == "# Tasks\n- [x] Write tests\n- [x] Ship\n")

        // Tapping normal text later in the line should not toggle
        let miss = LeafspanLiveMarkdownEngine.togglingCheckbox(in: md, atUTF16Index: NSMaxRange(doc.lines[1].lineRange))
        #expect(miss == nil)
    }

    @Test("Defers live styling during IME marked text or Scribble")
    func defersDuringIMEOrScribble() {
        #expect(LeafspanLiveMarkdownEngine.shouldDeferStyling(hasMarkedText: true, isScribbleActive: false))
        #expect(LeafspanLiveMarkdownEngine.shouldDeferStyling(hasMarkedText: false, isScribbleActive: true))
        #expect(!LeafspanLiveMarkdownEngine.shouldDeferStyling(hasMarkedText: false, isScribbleActive: false))
    }

    @Test("Identifies active line and syntax prefix ranges for hide/reveal without mutating text")
    func identifiesActiveLineAndPrefixRanges() {
        let md = "# Heading\nParagraph with **bold** word.\n"
        let doc = LeafspanLiveMarkdownEngine.parse(md)
        #expect(doc.lines.count == 2)
        #expect(doc.lines[0].syntaxPrefixRange != nil)

        let line1Start = (md as NSString).range(of: "Paragraph").location
        let sel = NSRange(location: line1Start, length: 0)
        #expect(!doc.lines[0].isActive(selection: sel))
        #expect(doc.lines[1].isActive(selection: sel))
        #expect(doc.lines[1].inlineSpans.contains { if case .bold = $0 { return true }; return false })
    }

    @Test("Parses inline images, LaTeX math blocks, Mermaid fences, and GFM pipe tables")
    func parsesRichBlocksForPhase2() {
        let md = """
        # Study Notes
        ![Architecture](assets/arch.png)

        $$
        E = mc^2
        $$

        ```mermaid
        graph TD
          A --> B
        ```

        | Name | Score |
        | :--- | ---: |
        | Alpha | 98 |
        | Beta | 95 |
        """
        let doc = LeafspanLiveMarkdownEngine.parse(md)
        #expect(doc.richBlocks.count == 4)

        if case .image(let alt, let path) = doc.richBlocks[0].kind {
            #expect(alt == "Architecture")
            #expect(path == "assets/arch.png")
        } else {
            Issue.record("Expected image rich block")
        }

        if case .math(let source) = doc.richBlocks[1].kind {
            #expect(source == "E = mc^2")
        } else {
            Issue.record("Expected math rich block")
        }

        if case .mermaid(let source) = doc.richBlocks[2].kind {
            #expect(source.contains("A --> B"))
        } else {
            Issue.record("Expected mermaid rich block")
        }

        if case .table(let table) = doc.richBlocks[3].kind {
            #expect(table.headers == ["Name", "Score"])
            #expect(table.alignments == [.left, .right])
            #expect(table.rows == [["Alpha", "98"], ["Beta", "95"]])
        } else {
            Issue.record("Expected table rich block")
        }

        // Caret on line 0 should leave all rich blocks inactive (blurred)
        let topCaret = NSRange(location: 2, length: 0)
        #expect(doc.richBlocks.allSatisfy { !$0.isActive(selection: topCaret) })

        // Caret inside math block should mark only math block active
        let mathLoc = (md as NSString).range(of: "mc^2").location
        let mathCaret = NSRange(location: mathLoc, length: 0)
        #expect(!doc.richBlocks[0].isActive(selection: mathCaret))
        #expect(doc.richBlocks[1].isActive(selection: mathCaret))
        #expect(!doc.richBlocks[2].isActive(selection: mathCaret))
        #expect(!doc.richBlocks[3].isActive(selection: mathCaret))
    }

    @Test("Supports visual table editing with lossless Markdown round-trip")
    func editsTableLosslessly() {
        let md = """
        Intro

        | Item | Qty |
        | --- | :---: |
        | Apple | 2 |

        Outro
        """
        let doc = LeafspanLiveMarkdownEngine.parse(md)
        guard case .table(let table) = doc.richBlocks.first?.kind else {
            Issue.record("Expected table block")
            return
        }
        let edited = table
            .updatingCell(row: 0, column: 1, to: "5")
            .addingRow()
            .updatingCell(row: 1, column: 0, to: "Pear")
            .updatingCell(row: 1, column: 1, to: "3")
        let updatedMD = edited.replacing(in: md)
        #expect(updatedMD.contains("| Apple | 5 |"))
        #expect(updatedMD.contains("| Pear | 3 |"))
        #expect(updatedMD.contains("Intro"))
        #expect(updatedMD.contains("Outro"))
    }

    @Test("Parses inline LaTeX math while ignoring currency amounts")
    func parsesInlineMathWithoutCurrencyFalsePositives() {
        let md = "Energy $E = mc^2$ costs $10 and $20."
        let doc = LeafspanLiveMarkdownEngine.parse(md)
        let spans = doc.lines.first?.inlineSpans ?? []
        let mathSpans = spans.compactMap { span -> String? in
            guard case .inlineMath(let content, _, _) = span else { return nil }
            return (md as NSString).substring(with: content)
        }
        #expect(mathSpans == ["E = mc^2"])
    }

    @Test("Parses underscore italics without corrupting snake_case identifiers")
    func parsesUnderscoreItalicsSafely() {
        let md = "Use _italic_ and _中文斜体_ but keep snake_case_name and __bold__ intact."
        let doc = LeafspanLiveMarkdownEngine.parse(md)
        let spans = doc.lines.first?.inlineSpans ?? []
        let italics = spans.compactMap { span -> String? in
            guard case .italic(let content, _, _) = span else { return nil }
            return (md as NSString).substring(with: content)
        }
        let bolds = spans.compactMap { span -> String? in
            guard case .bold(let content, _, _) = span else { return nil }
            return (md as NSString).substring(with: content)
        }
        #expect(italics == ["italic", "中文斜体"])
        #expect(bolds == ["bold"])
    }

    @Test("Resolves reference-style PDF citation links such as [p.1][pdf-1]")
    func resolvesReferenceStylePDFCitationLinks() {
        let md = """
        See [p.1][pdf-1] and [missing][unknown].

        [pdf-1]: ./Sample.pdf#page=1
        """
        let doc = LeafspanLiveMarkdownEngine.parse(md)
        let spans = doc.lines.first?.inlineSpans ?? []
        let links = spans.compactMap { span -> (String, String)? in
            guard case .link(let labelRange, let url, _, _) = span else { return nil }
            return ((md as NSString).substring(with: labelRange), url)
        }
        #expect(links.count == 1)
        #expect(links.first?.0 == "p.1")
        #expect(links.first?.1 == "./Sample.pdf#page=1")
    }

    @Test("Parses ![[Diagram.leafnote]] embeds into .leafnoteEmbed rich blocks")
    func parsesLeafnoteEmbedRichBlocks() {
        let md = """
        ![[Architecture.leafnote#page-2|System Flow]]
        ![[QuickSketch.leafnote]]
        """
        let doc = LeafspanLiveMarkdownEngine.parse(md)
        #expect(doc.richBlocks.count == 2)
        if case .leafnoteEmbed(let path, let pageIndex, let caption) = doc.richBlocks[0].kind {
            #expect(path == "Architecture.leafnote")
            #expect(pageIndex == 1)
            #expect(caption == "System Flow")
        } else {
            Issue.record("Expected first rich block to be .leafnoteEmbed")
        }
        if case .leafnoteEmbed(let path, let pageIndex, let caption) = doc.richBlocks[1].kind {
            #expect(path == "QuickSketch.leafnote")
            #expect(pageIndex == 0)
            #expect(caption == "QuickSketch.leafnote")
        } else {
            Issue.record("Expected second rich block to be .leafnoteEmbed")
        }
    }

    @Test("Tracks both start and end line bounds across multi-line selections and collapses")
    func activeLineBoundsTracksMultiLineSelection() {
        let md = "# Heading\n**Bold line**\n- [ ] Task\nPlain tail"
        let singleCaret = LeafspanLiveMarkdownEngine.activeLineBounds(in: md, selection: NSRange(location: 12, length: 0))
        let multiLine = LeafspanLiveMarkdownEngine.activeLineBounds(in: md, selection: NSRange(location: 12, length: 20))
        let collapsed = LeafspanLiveMarkdownEngine.activeLineBounds(in: md, selection: NSRange(location: 12, length: 0))

        #expect(singleCaret == LeafspanLiveActiveLineBounds(startLine: 1, endLine: 1))
        #expect(multiLine == LeafspanLiveActiveLineBounds(startLine: 1, endLine: 2))
        #expect(multiLine != singleCaret)
        #expect(collapsed == singleCaret)
    }

    @Test("Remaps inline rich-block editing IDs when source edits change block length")
    func remapsEditingBlockIDsAcrossSourceLengthChange() {
        let original = "Intro\n\n$$\nx + 1\n$$\n\nOutro"
        let originalDoc = LeafspanLiveMarkdownEngine.parse(original)
        guard let block = originalDoc.richBlocks.first else {
            Issue.record("Expected initial math rich block")
            return
        }
        let editingIDs: Set<String> = [block.id, "unrelated-block"]
        let updatedSource = "$$\nx + 1 = 2\n$$"
        let updatedText = (original as NSString).replacingCharacters(in: block.range, with: updatedSource)
        let updatedDoc = LeafspanLiveMarkdownEngine.parse(updatedText)
        guard let updatedBlock = updatedDoc.richBlocks.first else {
            Issue.record("Expected updated math rich block")
            return
        }
        #expect(updatedBlock.id != block.id)
        let remapped = LeafspanLiveMarkdownEngine.remappingEditingBlockIDs(
            editingIDs,
            editedBlock: block,
            updatedBlocks: updatedDoc.richBlocks
        )
        #expect(!remapped.contains(block.id))
        #expect(remapped.contains(updatedBlock.id))
        #expect(remapped.contains("unrelated-block"))
    }

    @Test("Parses fenced math blocks, nested blockquotes, autolinks, reference links, escapes, and nested inline emphasis")
    func parsesExtendedBasicMarkdownAndFencedMath() {
        let md = """
        > > Nested quote with <https://leafspan.app>
        See [Docs][] and [Guide] plus ``code with `tick` ``.
        Escaped \\*stars\\* stay literal, while **bold with `code` and *italic*** nests cleanly.

        ```latex
        E = mc^2
        ```

        [Docs]: https://leafspan.app/docs
        [Guide]: https://leafspan.app/guide
        """
        let doc = LeafspanLiveMarkdownEngine.parse(md)
        let ns = md as NSString

        // Nested blockquote consumes both `> > ` markers
        #expect(doc.lines[0].kind == .blockquote)
        if let prefix = doc.lines[0].syntaxPrefixRange {
            #expect(ns.substring(with: prefix) == "> > ")
        } else {
            Issue.record("Expected nested blockquote syntaxPrefixRange")
        }
        let autolinks = doc.lines[0].inlineSpans.compactMap { span -> String? in
            if case .link(_, let url, _, _) = span { return url }
            return nil
        }
        #expect(autolinks == ["https://leafspan.app"])

        // Collapsed & shortcut reference links + multi-backtick inline code
        let line1Links = doc.lines[1].inlineSpans.compactMap { span -> String? in
            if case .link(_, let url, _, _) = span { return url }
            return nil
        }
        #expect(line1Links == ["https://leafspan.app/docs", "https://leafspan.app/guide"])
        let line1Code = doc.lines[1].inlineSpans.compactMap { span -> String? in
            if case .inlineCode(let content, _, _) = span { return ns.substring(with: content) }
            return nil
        }
        #expect(line1Code == ["code with `tick` "])

        // Escaped stars are not italic; nested bold + italic + inlineCode all present
        let line2Spans = doc.lines[2].inlineSpans
        let hasBold = line2Spans.contains { if case .bold = $0 { return true }; return false }
        let hasItalic = line2Spans.contains {
            if case .italic(let r, _, _) = $0 { return ns.substring(with: r) == "italic" }
            return false
        }
        let hasEscapedItalic = line2Spans.contains {
            if case .italic(let r, _, _) = $0 { return ns.substring(with: r) == "stars" }
            return false
        }
        let hasCode = line2Spans.contains {
            if case .inlineCode(let r, _, _) = $0 { return ns.substring(with: r) == "code" }
            return false
        }
        #expect(hasBold)
        #expect(hasItalic)
        #expect(!hasEscapedItalic)
        #expect(hasCode)

        // Fenced ```latex block emits .math rich block
        let mathBlocks = doc.richBlocks.compactMap { block -> String? in
            if case .math(let src) = block.kind { return src }
            return nil
        }
        #expect(mathBlocks == ["E = mc^2"])

        // Reference definition lines are classified cleanly
        let refDefLines = doc.lines.filter { $0.kind == .referenceDefinition }
        #expect(refDefLines.count == 2)
    }

    @Test("Mermaid HTML renderer uses solid hex themeVariables, ResizeObserver, and safe error cleanup")
    func mermaidRichRenderHTMLHardening() {
        let html = LeafspanRichRenderHTML.document(
            kind: .mermaid,
            source: "pie title Pets\n  \"Dogs\" : 386\n  \"Cats\" : 85",
            palette: .dark,
            interactionMode: .embedded
        )
        #expect(html.contains("ResizeObserver"))
        #expect(html.contains("typeof mermaid === 'undefined'"))
        #expect(html.contains("primaryColor: '#1E2A3D'"))
        #expect(!html.contains("primaryColor: 'rgba("))
        #expect(html.contains("htmlLabels: true"))
        #expect(html.contains("orphan.remove()"))
        #expect(html.contains("width: 100%;"))
        #expect(!html.contains("width: max-content;"))
        #expect(html.contains("justify-content: safe center;"))
        #expect(html.contains("flex: 0 0 auto;"))
        #expect(html.contains("getBBox()"))

        let interactiveHTML = LeafspanRichRenderHTML.document(
            kind: .mermaid,
            source: "sequenceDiagram\n  A->>B: ping",
            palette: .light,
            interactionMode: .interactive
        )
        #expect(interactiveHTML.contains("window.__leafspanCanvas"))
        #expect(interactiveHTML.contains("fitToViewport"))
        #expect(interactiveHTML.contains("max-width: none;"))
        #expect(interactiveHTML.contains("useMaxWidth: false"))
    }

    @Test("GFM callout headers and footnote references/definitions parse cleanly")
    func calloutsAndFootnotesParsing() {
        let md = """
        > [!NOTE] Architecture **Note**
        > Body line inside callout.
        > [!TIP] Quick tip
        > [!WARNING] Watch out
        > [!IMPORTANT] Must read
        > [!CAUTION] Irreversible action

        Here is a claim[^1] and another[^ref-a].

        [^1]: First footnote with **bold** text.
        [^ref-a]: Second footnote explanation.
        """

        let doc = LeafspanLiveMarkdownEngine.parse(md)
        let callouts = doc.lines.compactMap { line -> LeafspanCalloutKind? in
            if case .calloutHeader(let kind) = line.kind { return kind }
            return nil
        }
        #expect(callouts == [.note, .tip, .warning, .important, .caution])

        let noteLine = doc.lines.first { $0.kind == .calloutHeader(kind: .note) }
        #expect(noteLine != nil)
        #expect(noteLine?.inlineSpans.contains(where: {
            if case .bold = $0 { return true }
            return false
        }) == true)

        let claimLine = doc.lines.first { (md as NSString).substring(with: $0.lineRange).contains("Here is a claim") }
        let fnRefs = claimLine?.inlineSpans.filter {
            if case .footnoteReference = $0 { return true }
            return false
        } ?? []
        #expect(fnRefs.count == 2)

        let fnDefs = doc.lines.filter { $0.kind == .footnoteDefinition }
        #expect(fnDefs.count == 2)
        #expect(fnDefs[0].inlineSpans.contains(where: {
            if case .bold = $0 { return true }
            return false
        }))
    }

    @Test("Preserves backslashes and trailing escaped backslashes during table parsing and round-trip editing")
    func tableRoundTripPreservesBackslashes() {
        let md = """
        | Formula | Path |
        | --- | --- |
        | $\\alpha + \\beta$ | C:\\Users\\ |
        | a \\| b | end\\\\|
        """
        let doc = LeafspanLiveMarkdownEngine.parse(md)
        guard case .table(let table) = doc.richBlocks.first?.kind else {
            Issue.record("Expected table rich block")
            return
        }
        #expect(table.headers == ["Formula", "Path"])
        #expect(table.rows.count == 2)
        #expect(table.rows[0] == ["$\\alpha + \\beta$", "C:\\Users\\"])
        #expect(table.rows[1] == ["a | b", "end\\\\"])

        let serialized = table.updatingCell(row: 0, column: 0, to: "$\\gamma$").serializedMarkdown()
        #expect(serialized.contains("$\\gamma$"))
        #expect(serialized.contains("C:\\Users\\"))
        #expect(serialized.contains("a \\| b"))
        #expect(serialized.contains("end\\\\"))
    }

    @Test("Resolves reference links inside Markdown table headers and cells")
    func resolvesReferenceLinksInsideTables() {
        let md = """
        | Doc | Ref |
        | --- | --- |
        | [Guide][guide-url] | [Docs][] |

        [guide-url]: https://leafspan.app/guide
        [docs]: https://leafspan.app/docs
        """
        let doc = LeafspanLiveMarkdownEngine.parse(md)
        let bodyLine = doc.lines.first { (md as NSString).substring(with: $0.lineRange).contains("[Guide][guide-url]") }
        let urls = bodyLine?.inlineSpans.compactMap { span -> String? in
            if case .link(_, let url, _, _) = span { return url }
            return nil
        } ?? []
        #expect(urls == ["https://leafspan.app/guide", "https://leafspan.app/docs"])
    }

    @Test("Requires 0-3 leading spaces for fenced code blocks per CommonMark")
    func indentedCodeFenceWithFourSpacesIsIgnored() {
        let md = "    ```mermaid\n    graph TD\n    A --> B\n    ```"
        let doc = LeafspanLiveMarkdownEngine.parse(md)
        #expect(doc.richBlocks.isEmpty)
        #expect(doc.lines.allSatisfy {
            if case .codeFence = $0.kind { return false }
            return true
        })
    }

    @Test("Does not parse double underscores inside identifiers as bold")
    func underscoreBoldSkipsIdentifiers() {
        let md = "Keep foo__init__bar and a__b__c literal while rendering __real bold__."
        let doc = LeafspanLiveMarkdownEngine.parse(md)
        let bolds = (doc.lines.first?.inlineSpans ?? []).compactMap { span -> String? in
            if case .bold(let range, _, _) = span {
                return (md as NSString).substring(with: range)
            }
            return nil
        }
        #expect(bolds == ["real bold"])
    }

    @Test("Mermaid diagram style sets SVG text.nodeLabel fill for dark-mode contrast")
    func mermaidStyleSetsTextNodeLabelFill() {
        let css = LeafspanDiagramStyle.css(scope: "#root", inkColor: "#E6E8EC")
        #expect(css.contains("#root text.nodeLabel"))
        #expect(css.contains("fill: #E6E8EC !important;"))
    }

    @Test("Resolves document-wide reference definitions when parsing an isolated segment slice")
    func parsesSegmentWithExternalReferenceDefinitions() {
        let fullDoc = """
        See [Guide][guide-url] above the rich block.

        ```mermaid
        graph TD
          A --> B
        ```

        [guide-url]: https://leafspan.app/guide
        """
        let slice = "See [Guide][guide-url] above the rich block.\n\n"
        let externalRefs = LeafspanLiveMarkdownEngine.extractReferenceDefinitions(in: fullDoc)
        #expect(externalRefs["guide-url"] == "https://leafspan.app/guide")

        let doc = LeafspanLiveMarkdownEngine.parse(slice, externalReferenceDefinitions: externalRefs)
        let urls = (doc.lines.first?.inlineSpans ?? []).compactMap { span -> String? in
            if case .link(_, let url, _, _) = span { return url }
            return nil
        }
        #expect(urls == ["https://leafspan.app/guide"])
    }

    @Test("Formats table cell link syntax cleanly for preview display without mutating source")
    func formatsTableCellDisplayText() {
        #expect(LeafspanLiveMarkdownTable.displayCellText("[Docs][]") == "Docs")
        #expect(LeafspanLiveMarkdownTable.displayCellText("[Guide](https://leafspan.app/guide)") == "Guide")
        #expect(LeafspanLiveMarkdownTable.displayCellText("See [API][api-ref]!") == "See API!")
        #expect(LeafspanLiveMarkdownTable.displayCellText("$\\alpha + \\beta$") == "$\\alpha + \\beta$")
    }

    @Test("Shifts trailing rich block and table ranges after segment splice without disturbing earlier blocks")
    func shiftsRichBlocksAfterSplicePreservingTableMetadata() {
        let md = """
        Intro

        | A | B |
        | - | - |
        | 1 | 2 |

        Middle

        ```mermaid
        graph TD
          A --> B
        ```
        """
        let blocks = LeafspanLiveMarkdownEngine.parse(md).richBlocks
        #expect(blocks.count == 2)
        let tableBlock = blocks[0]
        let mermaidBlock = blocks[1]

        // Edit before both blocks (+5 UTF-16 units)
        let shiftedAll = LeafspanLiveMarkdownEngine.shiftingRichBlocks(blocks, after: 5, by: 5)
        #expect(shiftedAll[0].range.location == tableBlock.range.location + 5)
        #expect(shiftedAll[1].range.location == mermaidBlock.range.location + 5)
        if case .table(let shiftedTable) = shiftedAll[0].kind {
            #expect(shiftedTable.range == shiftedAll[0].range)
        } else {
            Issue.record("Expected table rich block at index 0")
        }

        // Edit between table and mermaid (-3 UTF-16 units)
        let shiftedSecondOnly = LeafspanLiveMarkdownEngine.shiftingRichBlocks(
            blocks,
            after: NSMaxRange(tableBlock.range) + 2,
            by: -3
        )
        #expect(shiftedSecondOnly[0].range == tableBlock.range)
        #expect(shiftedSecondOnly[1].range.location == mermaidBlock.range.location - 3)
    }

    @Test("Remaps subsequent open rich-block editing IDs when an earlier block changes length or becomes plain text")
    func remapsSubsequentEditingBlockIDsAfterEarlierBlockEdit() {
        let initialMD = """
        Intro

        $$
        a + b
        $$

        Middle

        ```mermaid
        graph TD
          A --> B
        ```
        """
        let oldBlocks = LeafspanLiveMarkdownEngine.parse(initialMD).richBlocks
        #expect(oldBlocks.count == 2)
        let mathBlock = oldBlocks[0]
        let mermaidBlock = oldBlocks[1]

        // Case 1: Math block grows in length while Mermaid block stays open in source-editing mode.
        let grownMath = "$$\na + b + c + d\n$$"
        let grownMD = (initialMD as NSString).replacingCharacters(in: mathBlock.range, with: grownMath)
        let grownBlocks = LeafspanLiveMarkdownEngine.parse(grownMD).richBlocks
        #expect(grownBlocks.count == 2)

        let remappedAfterGrowth = LeafspanLiveMarkdownEngine.remappingEditingBlockIDs(
            [mermaidBlock.id],
            previousBlocks: oldBlocks,
            editedBlock: mathBlock,
            updatedBlocks: grownBlocks,
            replacementUTF16Length: (grownMath as NSString).length
        )
        #expect(remappedAfterGrowth == [grownBlocks[1].id])

        // Case 2: Math block is converted to plain text while Mermaid block remains open.
        let plainReplacement = "Removed math"
        let reducedMD = (initialMD as NSString).replacingCharacters(in: mathBlock.range, with: plainReplacement)
        let reducedBlocks = LeafspanLiveMarkdownEngine.parse(reducedMD).richBlocks
        #expect(reducedBlocks.count == 1)

        let remappedAfterRemoval = LeafspanLiveMarkdownEngine.remappingEditingBlockIDs(
            [mermaidBlock.id],
            previousBlocks: oldBlocks,
            editedBlock: mathBlock,
            updatedBlocks: reducedBlocks,
            replacementUTF16Length: (plainReplacement as NSString).length
        )
        #expect(remappedAfterRemoval == [reducedBlocks[0].id])
    }

    @Test("Preserves open rich-block editing IDs across full re-parse after segment splice shifting")
    func remapsShiftedEditingBlockIDsAcrossReparse() {
        let initialMD = """
        Intro

        $$
        a + b
        $$

        Middle

        ```mermaid
        graph TD
          A --> B
        ```
        """
        let oldBlocks = LeafspanLiveMarkdownEngine.parse(initialMD).richBlocks
        #expect(oldBlocks.count == 2)
        let mathBlock = oldBlocks[0]
        let mermaidBlock = oldBlocks[1]

        // Typing in the Intro segment shifts both blocks' ranges while keeping their prior IDs.
        let prefixInsert = "Added prefix | "
        let updatedMD = prefixInsert + initialMD
        let shifted = LeafspanLiveMarkdownEngine.shiftingRichBlocks(
            oldBlocks,
            after: 0,
            by: (prefixInsert as NSString).length
        )
        let reparsed = LeafspanLiveMarkdownEngine.parse(updatedMD).richBlocks
        #expect(reparsed.count == 2)
        #expect(reparsed[0].id != mathBlock.id)
        #expect(reparsed[1].id != mermaidBlock.id)

        let remapped = LeafspanLiveRichBlock.remappingShiftedEditingIDs(
            [mathBlock.id, mermaidBlock.id, "stale:999:1"],
            previousBlocks: shifted,
            updatedBlocks: reparsed
        )
        #expect(remapped == [reparsed[0].id, reparsed[1].id])
    }

    @Test("Handles duplicate block IDs without trapping and requires matching kind in range fallback")
    func remappingShiftedEditingIDsHandlesDuplicatesAndKindMismatch() {
        let range = NSRange(location: 0, length: 12)
        let prevMath = LeafspanLiveRichBlock(id: "dup-id", range: range, kind: .math(source: "x + 1"))
        let prevMermaidDup = LeafspanLiveRichBlock(id: "dup-id", range: NSRange(location: 20, length: 10), kind: .mermaid(source: "graph TD"))
        let updatedMermaidSameRange = LeafspanLiveRichBlock(id: "new-mermaid", range: range, kind: .mermaid(source: "graph LR"))
        let updatedMathSameRange = LeafspanLiveRichBlock(id: "new-math", range: range, kind: .math(source: "x + 2"))

        // Same range but incompatible kind drops the editing ID instead of re-attaching.
        let mismatched = LeafspanLiveRichBlock.remappingShiftedEditingIDs(
            ["dup-id"],
            previousBlocks: [prevMath, prevMermaidDup],
            updatedBlocks: [updatedMermaidSameRange]
        )
        #expect(mismatched.isEmpty)

        // Same range with matching kind remaps cleanly using the first duplicate entry.
        let matched = LeafspanLiveRichBlock.remappingShiftedEditingIDs(
            ["dup-id"],
            previousBlocks: [prevMath, prevMermaidDup],
            updatedBlocks: [updatedMathSameRange]
        )
        #expect(matched == ["new-math"])
    }

    @Test("Handles many unclosed math delimiters in linear time without emitting stray math blocks")
    func handlesManyUnclosedMathDelimitersInLinearTime() {
        var lines: [String] = []
        lines.reserveCapacity(4_000)
        for i in 0..<200 {
            lines.append("$$")
            lines.append("Line \(i) prose with **bold** text.")
        }
        // Append one valid closed block? No — keep all unclosed except the very last line is prose.
        let md = lines.joined(separator: "\n")
        let (doc, elapsedMs) = LeafspanPerfSignpost.measure(.workspaceScan) {
            LeafspanLiveMarkdownEngine.parse(md)
        }
        // 200 standalone `$$` lines pair into 100 math blocks without O(n^2) scanning.
        #expect(doc.richBlocks.count == 100)
        #expect(elapsedMs < 250.0)

        // Single trailing unclosed delimiter followed by 1,000 prose lines stays fast and emits 0 math blocks.
        var singleUnclosed = ["$$"]
        for i in 0..<1_000 { singleUnclosed.append("Plain paragraph \(i)") }
        let singleDoc = LeafspanLiveMarkdownEngine.parse(singleUnclosed.joined(separator: "\n"))
        #expect(singleDoc.richBlocks.isEmpty)
    }

    @Test("Parses 2000 plain-prose Chinese and English lines quickly via inline trigger bitmask")
    func parsesLargePlainProseDocumentQuickly() {
        var lines: [String] = []
        lines.reserveCapacity(2_000)
        for i in 0..<2_000 {
            lines.append("第 \(i) 段：这是一段没有任何行内语法标记的普通笔记正文，用于验证快速路径跳过正则匹配。")
        }
        let md = lines.joined(separator: "\n")
        let (doc, elapsedMs) = LeafspanPerfSignpost.measure(.workspaceScan) {
            LeafspanLiveMarkdownEngine.parse(md)
        }
        #expect(doc.lines.count == 2_000)
        #expect(doc.lines.allSatisfy { $0.inlineSpans.isEmpty })
        #expect(elapsedMs < 200.0)
        print(LeafspanPerfSignpost.formatMetricLine(
            metric: "shared_live_md_2000_plain_lines",
            milliseconds: elapsedMs,
            budgetMilliseconds: 200.0
        ))
    }

    @Test("Rejects backtick fence info strings containing backticks and isolates math delimiters inside code fences")
    func rejectsBacktickInfoStringsAndIsolatesCodeFenceMathDelimiters() {
        let md = """
        ```inline``` starts a paragraph with [ref-after]

        # Heading After Inline Backticks
        - [ ] Task still parsed

        $$
        unclosed math before code fence

        ```swift
        $$
        ```

        [ref-after]: https://leafspan.app/after
        """
        let doc = LeafspanLiveMarkdownEngine.parse(md)

        // Inline triple-backticks at line start must remain a paragraph with inline code,
        // not swallow the heading, task item, or reference link definition below it.
        #expect(doc.lines[0].kind == .paragraph)
        #expect(doc.lines[0].inlineSpans.contains { span in
            if case .inlineCode = span { return true }
            return false
        })
        #expect(doc.lines[0].inlineSpans.contains { span in
            if case .link(_, let url, _, _) = span { return url == "https://leafspan.app/after" }
            return false
        })
        #expect(doc.lines.contains { $0.kind == .heading(level: 1) })
        #expect(doc.lines.contains {
            if case .taskItem(checked: false, _) = $0.kind { return true }
            return false
        })

        // Unclosed `$$` must not pair with a `$$` line inside a fenced code block.
        #expect(doc.richBlocks.isEmpty)
        #expect(doc.lines.contains { $0.kind == .codeFence(isOpening: true) })
        #expect(doc.lines.contains { $0.kind == .codeFence(isOpening: false) })

        // Even when the code fence itself is a `tex` math fence containing `$$`,
        // the preceding unclosed `$$` must not swallow the fence.
        let unclosedBeforeTex = """
        $$
        unclosed math

        ```tex
        $$
        ```
        """
        let texDoc = LeafspanLiveMarkdownEngine.parse(unclosedBeforeTex)
        #expect(texDoc.richBlocks.count == 1)
        #expect(texDoc.richBlocks.first?.kind == .math(source: "$$"))

        // Multi-inline `$$a$$ + $$b$$` on one line must not emit a bogus math block containing `$$`.
        let multiInline = LeafspanLiveMarkdownEngine.parse("$$a$$ + $$b$$")
        #expect(multiInline.richBlocks.isEmpty)
    }

    @Test("Handles duplicate IDs in previousBlocks without trapping when remapping editing block IDs")
    func remappingEditingBlockIDsHandlesDuplicatePreviousIDs() {
        let edited = LeafspanLiveRichBlock(
            id: "math-0-5",
            range: NSRange(location: 0, length: 5),
            kind: .math(source: "x")
        )
        let updatedEdited = LeafspanLiveRichBlock(
            id: "math-0-8",
            range: NSRange(location: 0, length: 8),
            kind: .math(source: "x+12")
        )
        let dupEarlier = LeafspanLiveRichBlock(
            id: "math-20-6",
            range: NSRange(location: 20, length: 6),
            kind: .math(source: "a")
        )
        let dupLatest = LeafspanLiveRichBlock(
            id: "math-20-6",
            range: NSRange(location: 20, length: 6),
            kind: .math(source: "b")
        )
        let shifted = LeafspanLiveRichBlock(
            id: "math-23-6",
            range: NSRange(location: 23, length: 6),
            kind: .math(source: "b")
        )
        let remapped = LeafspanLiveMarkdownEngine.remappingEditingBlockIDs(
            [edited.id, dupEarlier.id],
            previousBlocks: [edited, dupEarlier, dupLatest],
            editedBlock: edited,
            updatedBlocks: [updatedEdited, shifted],
            replacementUTF16Length: 8
        )
        #expect(remapped == Set([updatedEdited.id, shifted.id]))
    }
}
