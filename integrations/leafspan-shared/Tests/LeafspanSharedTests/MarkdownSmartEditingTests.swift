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
}
