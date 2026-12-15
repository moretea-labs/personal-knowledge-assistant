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
}
