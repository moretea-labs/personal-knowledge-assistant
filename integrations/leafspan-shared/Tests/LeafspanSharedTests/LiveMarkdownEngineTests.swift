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
}
