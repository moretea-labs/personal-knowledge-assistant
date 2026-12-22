import Foundation
import Testing
@testable import LeafspanShared

@Suite("Markdown Smart Editing")
struct MarkdownSmartEditingTests {
    @Test("Continues bullet, task, ordered, and quote lines on Return")
    func continuesStructuredLines() {
        let bullet = MarkdownSmartEditing.continueLineOnReturn(
            in: "  - First item",
            selection: NSRange(location: 14, length: 0)
        )
        #expect(bullet?.text == "  - First item\n  - ")
        #expect(bullet?.selection == NSRange(location: 19, length: 0))

        let task = MarkdownSmartEditing.continueLineOnReturn(
            in: "- [x] Done task",
            selection: NSRange(location: 15, length: 0)
        )
        #expect(task?.text == "- [x] Done task\n- [ ] ")

        let ordered = MarkdownSmartEditing.continueLineOnReturn(
            in: "9. Ninth item",
            selection: NSRange(location: 13, length: 0)
        )
        #expect(ordered?.text == "9. Ninth item\n10. ")

        let renumbered = MarkdownSmartEditing.continueLineOnReturn(
            in: "1. First\n2. Second\n3. Third",
            selection: NSRange(location: 8, length: 0)
        )
        #expect(renumbered?.text == "1. First\n2. \n3. Second\n4. Third")
        #expect(renumbered?.selection == NSRange(location: 12, length: 0))

        let nestedPreserved = MarkdownSmartEditing.continueLineOnReturn(
            in: "1. Parent A\n  1. Child A\n2. Parent B\n3. Parent C",
            selection: NSRange(location: 11, length: 0)
        )
        #expect(nestedPreserved?.text == "1. Parent A\n2. \n  1. Child A\n3. Parent B\n4. Parent C")

        let delimBoundary = MarkdownSmartEditing.continueLineOnReturn(
            in: "1. Dot\n2) Paren",
            selection: NSRange(location: 6, length: 0)
        )
        #expect(delimBoundary?.text == "1. Dot\n2. \n2) Paren")

        let quote = MarkdownSmartEditing.continueLineOnReturn(
            in: "> Wise words",
            selection: NSRange(location: 12, length: 0)
        )
        #expect(quote?.text == "> Wise words\n> ")
    }

    @Test("Exits empty list or task item on Return")
    func exitsEmptyListOnReturn() {
        let emptyTask = MarkdownSmartEditing.continueLineOnReturn(
            in: "- [ ] First\n- [ ] ",
            selection: NSRange(location: 18, length: 0)
        )
        #expect(emptyTask?.text == "- [ ] First\n")
        #expect(emptyTask?.selection == NSRange(location: 12, length: 0))

        let plain = MarkdownSmartEditing.continueLineOnReturn(
            in: "Normal paragraph",
            selection: NSRange(location: 16, length: 0)
        )
        #expect(plain == nil)
    }

    @Test("Indents and outdents list lines with Tab and Shift+Tab")
    func indentsAndOutdentsListLines() {
        let indented = MarkdownSmartEditing.indentListLines(
            in: "- Item A\n- Item B",
            selection: NSRange(location: 3, length: 10),
            outdent: false
        )
        #expect(indented?.text == "  - Item A\n  - Item B")

        let outdented = MarkdownSmartEditing.indentListLines(
            in: "  - Item A\n  - Item B",
            selection: NSRange(location: 5, length: 10),
            outdent: true
        )
        #expect(outdented?.text == "- Item A\n- Item B")

        let plain = MarkdownSmartEditing.indentListLines(
            in: "Plain prose",
            selection: NSRange(location: 4, length: 0),
            outdent: false
        )
        #expect(plain == nil)
    }

    @Test("Toggles task completion across single and multiple lines")
    func togglesTaskCompletion() {
        let checked = MarkdownSmartEditing.toggleTaskCompletion(
            in: "- [ ] Buy milk",
            selection: NSRange(location: 6, length: 0)
        )
        #expect(checked?.text == "- [x] Buy milk")

        let tabMarker = "-\t[ ] Tabbed marker\n- [x]\tTabbed body"
        let doc = LeafspanLiveMarkdownEngine.parse(tabMarker)
        if case .taskItem(_, let firstBox) = doc.lines[0].kind {
            let toggledFirst = LeafspanLiveMarkdownEngine.togglingCheckbox(in: tabMarker, atUTF16Index: firstBox.location)
            #expect(toggledFirst?.text == "-\t[x] Tabbed marker\n- [x]\tTabbed body")
        } else {
            Issue.record("Expected tab-separated task item on line 0")
        }
        if case .taskItem(_, let secondBox) = doc.lines[1].kind {
            let toggledSecond = LeafspanLiveMarkdownEngine.togglingCheckbox(in: tabMarker, atUTF16Index: secondBox.location)
            #expect(toggledSecond?.text == "-\t[ ] Tabbed marker\n- [ ]\tTabbed body")
        } else {
            Issue.record("Expected tab-separated task item on line 1")
        }

        let unchecked = MarkdownSmartEditing.toggleTaskCompletion(
            in: "- [x] Buy milk",
            selection: NSRange(location: 6, length: 0)
        )
        #expect(unchecked?.text == "- [ ] Buy milk")

        let nonTask = MarkdownSmartEditing.toggleTaskCompletion(
            in: "- Regular bullet",
            selection: NSRange(location: 4, length: 0)
        )
        #expect(nonTask == nil)
    }

    @Test("Smart paste wraps selected text with pasted web URL")
    func smartPasteWrapsURLOnSelection() {
        let wrapped = MarkdownSmartEditing.smartPaste(
            "https://leafspan.app",
            into: "Visit Leafspan today",
            selection: NSRange(location: 6, length: 8)
        )
        #expect(wrapped.text == "Visit [Leafspan](https://leafspan.app) today")

        let plain = MarkdownSmartEditing.smartPaste(
            "https://leafspan.app",
            into: "Visit ",
            selection: NSRange(location: 6, length: 0)
        )
        #expect(plain.text == "Visit https://leafspan.app")

        let nonURL = MarkdownSmartEditing.smartPaste(
            "plain text",
            into: "Visit Leafspan today",
            selection: NSRange(location: 6, length: 8)
        )
        #expect(nonURL.text == "Visit plain text today")
    }

    @Test("Plus and minus bullets and empty tasks continue, exit, and backspace cleanly")
    func plusAndMinusListAndBackspaceBehavior() {
        let plusContinue = MarkdownSmartEditing.continueLineOnReturn(
            in: "+ First",
            selection: NSRange(location: 7, length: 0)
        )
        #expect(plusContinue?.text == "+ First\n+ ")

        let plusTaskToggle = MarkdownSmartEditing.toggleTaskCompletion(
            in: "+ [ ] Task",
            selection: NSRange(location: 2, length: 0)
        )
        #expect(plusTaskToggle?.text == "+ [x] Task")

        let emptyTaskExit = MarkdownSmartEditing.continueLineOnReturn(
            in: "+ [ ]",
            selection: NSRange(location: 5, length: 0)
        )
        #expect(emptyTaskExit?.text == "")

        let backspaceTop = MarkdownSmartEditing.handleBackspaceAtEmptyPrefix(
            in: "+ ",
            selection: NSRange(location: 2, length: 0)
        )
        #expect(backspaceTop?.text == "")
        #expect(backspaceTop?.selection == NSRange(location: 0, length: 0))

        let backspaceNested = MarkdownSmartEditing.handleBackspaceAtEmptyPrefix(
            in: "  - ",
            selection: NSRange(location: 4, length: 0)
        )
        #expect(backspaceNested?.text == "- ")
        #expect(backspaceNested?.selection == NSRange(location: 2, length: 0))

        let backspaceNonEmpty = MarkdownSmartEditing.handleBackspaceAtEmptyPrefix(
            in: "- hello",
            selection: NSRange(location: 7, length: 0)
        )
        #expect(backspaceNonEmpty == nil)
    }

    @Test("Block code classifier and list editing preserve CRLF line boundaries")
    func blockCodeLineFlagsAndListCommandsHandleCRLF() {
        let source = "first\r\n\r\nlast\r\n"
        let flags = LeafspanMarkdownBlockClassifier.blockCodeLineFlags(in: source)
        #expect(flags.count == 4)
        #expect(flags == [false, false, false, false])

        let selection = NSRange(location: 0, length: (source as NSString).length)
        let formatted = MarkdownEditing.apply(.bullet, to: source, selection: selection)
        #expect(formatted.text == "- first\r\n\r\n- last\r\n")
        let restored = MarkdownEditing.apply(.bullet, to: formatted.text, selection: formatted.selection)
        #expect(restored.text == source)
    }

    @Test("Heading parser and section splitter preserve CRLF line boundaries and UTF-16 offsets")
    func headingsAndSectionsHandleCRLF() {
        let source = "# Title\r\n\r\n```swift\r\n# NotHeading\r\n```\r\n\r\n## Next\r\nBody\r\n"
        let headings = LeafspanMarkdownParser.headings(in: source)
        #expect(headings.count == 2)
        #expect(headings[0].level == 1)
        #expect(headings[0].title == "Title")
        #expect(headings[0].utf16Offset == 0)
        #expect(headings[1].level == 2)
        #expect(headings[1].title == "Next")
        let expectedOffset = (source as NSString).range(of: "## Next").location
        #expect(headings[1].utf16Offset == expectedOffset)

        let sections = LeafspanMarkdownSection.sections(in: source)
        #expect(sections.count == 2)
        #expect(sections[0].heading == "Title")
        #expect(sections[1].heading == "Next")
        #expect(sections.map(\.markdown).joined(separator: "\n") == source)
    }

    @Test("Suppresses smart continuation, backspace, indentation, and task toggles inside YAML frontmatter and fenced code blocks")
    func isolatesFrontmatterAndFencedCodeBlocks() {
        let doc = """
        ---
        tags:
          - journal
        notes:
          - [ ] literal frontmatter task
        ---
        - [ ] First body task
        ```yaml
        items:
          - flag
        - [ ] code task
        1. step one
        2. step two
        > quoted in code
        ```
        ~~~markdown
        - [ ] tilde code task
        ~~~
        - [ ] Second body task
        """
        let ns = doc as NSString

        let fmListEnd = NSMaxRange(ns.range(of: "- journal"))
        #expect(MarkdownSmartEditing.continueLineOnReturn(in: doc, selection: NSRange(location: fmListEnd, length: 0)) == nil)
        #expect(MarkdownSmartEditing.indentListLines(in: doc, selection: NSRange(location: fmListEnd, length: 0), outdent: false) == nil)

        let fmTaskLoc = ns.range(of: "- [ ] literal frontmatter task").location
        #expect(MarkdownSmartEditing.toggleTaskCompletion(in: doc, selection: NSRange(location: fmTaskLoc, length: 0)) == nil)

        let codeListEnd = NSMaxRange(ns.range(of: "- flag"))
        #expect(MarkdownSmartEditing.continueLineOnReturn(in: doc, selection: NSRange(location: codeListEnd, length: 0)) == nil)
        #expect(MarkdownSmartEditing.indentListLines(in: doc, selection: NSRange(location: codeListEnd, length: 0), outdent: false) == nil)

        let codeOrderedEnd = NSMaxRange(ns.range(of: "1. step one"))
        #expect(MarkdownSmartEditing.continueLineOnReturn(in: doc, selection: NSRange(location: codeOrderedEnd, length: 0)) == nil)

        let codeQuoteEnd = NSMaxRange(ns.range(of: "> quoted in code"))
        #expect(MarkdownSmartEditing.continueLineOnReturn(in: doc, selection: NSRange(location: codeQuoteEnd, length: 0)) == nil)

        let codeTaskRange = ns.range(of: "- [ ] code task")
        #expect(MarkdownSmartEditing.toggleTaskCompletion(in: doc, selection: codeTaskRange) == nil)

        let tildeTaskRange = ns.range(of: "- [ ] tilde code task")
        #expect(MarkdownSmartEditing.toggleTaskCompletion(in: doc, selection: tildeTaskRange) == nil)

        // Caret at column 0 of the very first line after closing `---\n` must still toggle.
        let firstBodyStart = ns.range(of: "- [ ] First body task").location
        let firstBodyToggled = MarkdownSmartEditing.toggleTaskCompletion(
            in: doc,
            selection: NSRange(location: firstBodyStart, length: 0)
        )
        #expect(firstBodyToggled?.text.contains("- [x] First body task") == true)

        // Multi-line selection spanning frontmatter, code fences, and body tasks toggles only body tasks.
        let allToggled = MarkdownSmartEditing.toggleTaskCompletion(
            in: doc,
            selection: NSRange(location: 0, length: ns.length)
        )
        #expect(allToggled != nil)
        let toggledText = allToggled?.text ?? ""
        #expect(toggledText.contains("  - [ ] literal frontmatter task"))
        #expect(toggledText.contains("- [ ] code task"))
        #expect(toggledText.contains("- [ ] tilde code task"))
        #expect(toggledText.contains("- [x] First body task"))
        #expect(toggledText.contains("- [x] Second body task"))

        // Empty list prefix inside code fence must not be wiped by smart backspace.
        let emptyInFence = "```bash\n- \n```"
        let emptyFenceEnd = NSMaxRange((emptyInFence as NSString).range(of: "- "))
        #expect(MarkdownSmartEditing.handleBackspaceAtEmptyPrefix(in: emptyInFence, selection: NSRange(location: emptyFenceEnd, length: 0)) == nil)
    }

    @Test("Smart paste does not wrap selections inside frontmatter, fenced code, or inline code spans")
    func smartPasteIsolatesCodeAndFrontmatter() {
        let doc = "---\ntitle: Leafspan\n---\nUse `Leafspan` or Leafspan today\n```swift\nlet Leafspan = 1\n```"
        let ns = doc as NSString

        let fmRange = ns.range(of: "Leafspan", options: [], range: NSRange(location: 0, length: 22))
        let fmPaste = MarkdownSmartEditing.smartPaste("https://leafspan.app", into: doc, selection: fmRange)
        #expect(fmPaste.text.contains("title: https://leafspan.app"))

        let inlineRange = ns.range(of: "`Leafspan`")
        let insideInline = NSRange(location: inlineRange.location + 1, length: 8)
        let inlinePaste = MarkdownSmartEditing.smartPaste("https://leafspan.app", into: doc, selection: insideInline)
        #expect(inlinePaste.text.contains("Use `https://leafspan.app`"))

        let proseRange = ns.range(of: "or Leafspan today")
        let proseWord = NSRange(location: proseRange.location + 3, length: 8)
        let prosePaste = MarkdownSmartEditing.smartPaste("https://leafspan.app", into: doc, selection: proseWord)
        #expect(prosePaste.text.contains("or [Leafspan](https://leafspan.app) today"))

        let fenceRange = ns.range(of: "let Leafspan = 1")
        let fenceWord = NSRange(location: fenceRange.location + 4, length: 8)
        let fencePaste = MarkdownSmartEditing.smartPaste("https://leafspan.app", into: doc, selection: fenceWord)
        #expect(fencePaste.text.contains("let https://leafspan.app = 1"))
    }

    @Test("Preserves UTF-8 BOM on line 0 across Return continuation, Backspace, Tab indent, task toggle, and CR line endings")
    func handlesLeadingBOMAndCREndings() {
        let bomOrdered = "\u{FEFF}1. First\r2. Second"
        let contOrdered = MarkdownSmartEditing.continueLineOnReturn(
            in: bomOrdered,
            selection: NSRange(location: "\u{FEFF}1. First".utf16.count, length: 0)
        )
        #expect(contOrdered?.text == "\u{FEFF}1. First\r2. \r3. Second")

        let bomEmptyExit = MarkdownSmartEditing.continueLineOnReturn(
            in: "\u{FEFF}- [ ] ",
            selection: NSRange(location: 7, length: 0)
        )
        #expect(bomEmptyExit?.text == "\u{FEFF}")
        #expect(bomEmptyExit?.selection == NSRange(location: 1, length: 0))

        let bomBackspace = MarkdownSmartEditing.handleBackspaceAtEmptyPrefix(
            in: "\u{FEFF}- ",
            selection: NSRange(location: 3, length: 0)
        )
        #expect(bomBackspace?.text == "\u{FEFF}")
        #expect(bomBackspace?.selection == NSRange(location: 1, length: 0))

        let bomNestedBackspace = MarkdownSmartEditing.handleBackspaceAtEmptyPrefix(
            in: "\u{FEFF}  - ",
            selection: NSRange(location: 5, length: 0)
        )
        #expect(bomNestedBackspace?.text == "\u{FEFF}- ")
        #expect(bomNestedBackspace?.selection == NSRange(location: 3, length: 0))

        let bomTask = MarkdownSmartEditing.toggleTaskCompletion(
            in: "\u{FEFF}- [ ] Task",
            selection: NSRange(location: 1, length: 0)
        )
        #expect(bomTask?.text == "\u{FEFF}- [x] Task")

        let bomIndent = MarkdownSmartEditing.indentListLines(
            in: "\u{FEFF}- Item",
            selection: NSRange(location: 3, length: 0),
            outdent: false
        )
        #expect(bomIndent?.text == "\u{FEFF}  - Item")
        let bomOutdent = MarkdownSmartEditing.indentListLines(
            in: "\u{FEFF}  - Item",
            selection: NSRange(location: 5, length: 0),
            outdent: true
        )
        #expect(bomOutdent?.text == "\u{FEFF}- Item")
    }

    @Test("Markdown sections isolate YAML frontmatter comments, handle UTF-8 BOM headings, and align sectionIDs with headings")
    func sectionsIsolateFrontmatterHandleBOMAndAlignWithHeadings() {
        let fmImmediate = [
            "\u{FEFF}---",
            "# YAML comment that must not split sections",
            "tags: [swift]",
            "---",
            "# First Body Heading",
            "Body line",
            "## Second Body Heading",
            "Tail"
        ].joined(separator: "\r\n")

        let headings = LeafspanMarkdownParser.headings(in: fmImmediate)
        let sections = LeafspanMarkdownSection.sections(in: fmImmediate)

        #expect(headings.map(\.title) == ["First Body Heading", "Second Body Heading"])
        #expect(headings.map(\.sectionID) == [1, 2])
        #expect(sections.count == 3)
        #expect(sections[0].heading == nil)
        #expect(sections[0].markdown.contains("# YAML comment"))
        for heading in headings {
            #expect(sections.indices.contains(heading.sectionID))
            #expect(sections[heading.sectionID].heading == heading.title)
        }
        #expect(sections.map(\.markdown).joined(separator: "\n") == fmImmediate)

        // Search navigation must land on real body heading, never a YAML comment.
        #expect(
            LeafspanMarkdownSection.targetIndex(
                in: sections,
                headingPath: "First Body Heading",
                snippet: "Body line",
                query: "Body"
            ) == 1
        )
        #expect(
            LeafspanMarkdownSection.targetIndex(
                in: sections,
                headingPath: "YAML comment",
                snippet: nil,
                query: "nonexistent"
            ) == nil
        )

        // Leading UTF-8 BOM without frontmatter must recognize line-0 ATX heading in both parsers.
        let bomDoc = "\u{FEFF}# BOM Root\nIntro\n## Child\nDetail"
        let bomHeadings = LeafspanMarkdownParser.headings(in: bomDoc)
        let bomSections = LeafspanMarkdownSection.sections(in: bomDoc)
        #expect(bomHeadings.map(\.title) == ["BOM Root", "Child"])
        #expect(bomHeadings.map(\.sectionID) == [0, 1])
        #expect(bomSections.map(\.heading) == ["BOM Root", "Child"])
        #expect(
            LeafspanMarkdownSection.targetIndex(
                in: bomSections,
                headingPath: "BOM Root",
                snippet: nil,
                query: ""
            ) == 0
        )

        // Precomputed codeLines parity and cancellation guard.
        let codeLines = LeafspanMarkdownBlockClassifier.blockCodeLineFlags(in: fmImmediate)
        let precomputedSections = LeafspanMarkdownSection.sections(in: fmImmediate, codeLines: codeLines)
        #expect(precomputedSections.map(\.id) == sections.map(\.id))
        #expect(precomputedSections.map(\.heading) == sections.map(\.heading))
        #expect(precomputedSections.map(\.markdown) == sections.map(\.markdown))
        #expect(LeafspanMarkdownSection.sections(in: fmImmediate, isCancelled: { true }).isEmpty)
    }
}
