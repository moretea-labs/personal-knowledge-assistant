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
}
