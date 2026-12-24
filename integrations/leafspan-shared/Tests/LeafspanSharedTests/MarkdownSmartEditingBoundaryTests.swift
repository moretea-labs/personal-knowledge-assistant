import Foundation
import Testing
@testable import LeafspanShared

@Suite("Markdown Smart Editing Boundary Tests")
struct MarkdownSmartEditingBoundaryTests {
    @Test("continueLineOnReturn returns nil for non-empty selections, caret inside prefix, and >9-digit ordered markers")
    func continueLineGuards() {
        #expect(MarkdownSmartEditing.continueLineOnReturn(
            in: "- item",
            selection: NSRange(location: 2, length: 4)
        ) == nil)

        // Caret inside "- " prefix (offset 1 < 2)
        #expect(MarkdownSmartEditing.continueLineOnReturn(
            in: "- item",
            selection: NSRange(location: 1, length: 0)
        ) == nil)

        // Caret inside "- [ ] " prefix (offset 3 < 6)
        #expect(MarkdownSmartEditing.continueLineOnReturn(
            in: "- [ ] task",
            selection: NSRange(location: 3, length: 0)
        ) == nil)

        // CommonMark ordered markers allow at most 9 ASCII digits
        #expect(MarkdownSmartEditing.continueLineOnReturn(
            in: "1234567890. too long",
            selection: NSRange(location: 20, length: 0)
        ) == nil)

        // Exactly 9 digits is accepted and increments cleanly
        let maxDigits = MarkdownSmartEditing.continueLineOnReturn(
            in: "999999999. max",
            selection: NSRange(location: 14, length: 0)
        )
        #expect(maxDigits?.text == "999999999. max\n1000000000. ")
    }

    @Test("continueLineOnReturn handles negative/overflow offsets, paren delimiter renumbering, and empty quote exit")
    func continueLineClampingAndDelimiters() {
        // Negative location clamps to 0 (inside prefix -> nil)
        #expect(MarkdownSmartEditing.continueLineOnReturn(
            in: "- item",
            selection: NSRange(location: -5, length: 0)
        ) == nil)

        // Overflow location clamps to end of string
        let overflow = MarkdownSmartEditing.continueLineOnReturn(
            in: "- item",
            selection: NSRange(location: 999, length: 0)
        )
        #expect(overflow == MarkdownEditResult(text: "- item\n- ", selection: NSRange(location: 9, length: 0)))

        // Paren delimiter renumbers only contiguous ")" siblings and stops at "."
        let paren = MarkdownSmartEditing.continueLineOnReturn(
            in: "1) First\n2) Second\n3. Dot",
            selection: NSRange(location: 8, length: 0)
        )
        #expect(paren?.text == "1) First\n2) \n3) Second\n3. Dot")
        #expect(paren?.selection == NSRange(location: 12, length: 0))

        // Empty quote exits cleanly
        let emptyQuote = MarkdownSmartEditing.continueLineOnReturn(
            in: "> ",
            selection: NSRange(location: 2, length: 0)
        )
        #expect(emptyQuote == MarkdownEditResult(text: "", selection: NSRange(location: 0, length: 0)))
    }

    @Test("continueLineOnReturn ignores list lines inside YAML frontmatter and fenced code blocks")
    func continueLineProtectedContexts() {
        let frontmatter = "---\n- meta\n---\nBody"
        let fmLoc = (frontmatter as NSString).range(of: "- meta").location + 6
        #expect(MarkdownSmartEditing.continueLineOnReturn(
            in: frontmatter,
            selection: NSRange(location: fmLoc, length: 0)
        ) == nil)

        let fenced = "```md\n- code item\n```"
        let codeLoc = (fenced as NSString).range(of: "- code item").location + 11
        #expect(MarkdownSmartEditing.continueLineOnReturn(
            in: fenced,
            selection: NSRange(location: codeLoc, length: 0)
        ) == nil)
    }

    @Test("handleBackspaceAtEmptyPrefix enforces caret, selection, and non-empty body guards")
    func backspaceGuards() {
        #expect(MarkdownSmartEditing.handleBackspaceAtEmptyPrefix(
            in: "- ",
            selection: NSRange(location: 1, length: 1)
        ) == nil)

        #expect(MarkdownSmartEditing.handleBackspaceAtEmptyPrefix(
            in: "- ",
            selection: NSRange(location: 1, length: 0)
        ) == nil)

        #expect(MarkdownSmartEditing.handleBackspaceAtEmptyPrefix(
            in: "- text",
            selection: NSRange(location: 6, length: 0)
        ) == nil)

        let fenced = "```\n- \n```"
        #expect(MarkdownSmartEditing.handleBackspaceAtEmptyPrefix(
            in: fenced,
            selection: NSRange(location: 6, length: 0)
        ) == nil)
    }

    @Test("handleBackspaceAtEmptyPrefix outdents tab, indentUnit, single space, and removes top-level markers")
    func backspaceOutdentAndRemoval() {
        let tabOutdent = MarkdownSmartEditing.handleBackspaceAtEmptyPrefix(
            in: "\t- ",
            selection: NSRange(location: 3, length: 0)
        )
        #expect(tabOutdent == MarkdownEditResult(text: "- ", selection: NSRange(location: 2, length: 0)))

        let unitOutdent = MarkdownSmartEditing.handleBackspaceAtEmptyPrefix(
            in: "    - ",
            selection: NSRange(location: 6, length: 0)
        )
        #expect(unitOutdent == MarkdownEditResult(text: "  - ", selection: NSRange(location: 4, length: 0)))

        let singleSpace = MarkdownSmartEditing.handleBackspaceAtEmptyPrefix(
            in: " - ",
            selection: NSRange(location: 3, length: 0)
        )
        #expect(singleSpace == MarkdownEditResult(text: "- ", selection: NSRange(location: 2, length: 0)))

        for marker in ["- ", "* ", "+ ", "- [ ]", "1. ", "1) ", "> "] {
            let removed = MarkdownSmartEditing.handleBackspaceAtEmptyPrefix(
                in: marker,
                selection: NSRange(location: (marker as NSString).length, length: 0)
            )
            #expect(removed == MarkdownEditResult(text: "", selection: NSRange(location: 0, length: 0)))
        }
    }

    @Test("indentListLines clamps selection, respects protected code lines, and handles mixed outdent widths")
    func indentListBoundaries() {
        // Overflow selection clamps and still indents the covered list line
        let overflow = MarkdownSmartEditing.indentListLines(
            in: "- A",
            selection: NSRange(location: 99, length: 50),
            outdent: false
        )
        #expect(overflow?.text == "  - A")

        // Mixed tab and single-space outdent in one selection
        let mixed = MarkdownSmartEditing.indentListLines(
            in: "\t- A\n - B\n- C",
            selection: NSRange(location: 0, length: 13),
            outdent: true
        )
        #expect(mixed?.text == "- A\n- B\n- C")

        // Protected code fence line stays untouched while adjacent list line indents
        let doc = "```\n- inside\n```\n- outside"
        let res = MarkdownSmartEditing.indentListLines(
            in: doc,
            selection: NSRange(location: 0, length: (doc as NSString).length),
            outdent: false
        )
        #expect(res?.text == "```\n- inside\n```\n  - outside")
    }

    @Test("toggleTaskCompletion handles alternate markers, uppercase X, empty boxes, and ignores protected lines")
    func toggleTaskBoundaries() {
        let doc = "* [ ] One\n+ [X] Two\n- [x]"
        let toggled = MarkdownSmartEditing.toggleTaskCompletion(
            in: doc,
            selection: NSRange(location: 0, length: (doc as NSString).length)
        )
        #expect(toggled?.text == "* [x] One\n+ [ ] Two\n- [ ]")

        let back = MarkdownSmartEditing.toggleTaskCompletion(
            in: toggled?.text ?? "",
            selection: NSRange(location: 0, length: (toggled?.text as NSString? ?? "").length)
        )
        #expect(back?.text == "* [x] One\n+ [ ] Two\n- [ ]".replacingOccurrences(of: "* [x]", with: "* [ ]")
            .replacingOccurrences(of: "+ [ ]", with: "+ [x]")
            .replacingOccurrences(of: "- [ ]", with: "- [x]"))

        let fenced = "```\n- [ ] skip\n```"
        #expect(MarkdownSmartEditing.toggleTaskCompletion(
            in: fenced,
            selection: NSRange(location: 0, length: (fenced as NSString).length)
        ) == nil)
    }

    @Test("smartPaste rejects unsafe schemes, multiline labels, existing markdown links, and URL labels")
    func smartPasteBoundaries() {
        let base = "hello world"
        let word = NSRange(location: 0, length: 5)

        // Trims surrounding whitespace around valid URL
        let trimmed = MarkdownSmartEditing.smartPaste("  https://leafspan.app\n", into: base, selection: word)
        #expect(trimmed.text == "[hello](https://leafspan.app) world")

        // Unsafe or hostless schemes insert verbatim
        for rawURL in ["javascript:alert(1)", "ftp://example.com", "https://", "https://a b.com"] {
            let pasted = MarkdownSmartEditing.smartPaste(rawURL, into: base, selection: word)
            #expect(pasted.text == rawURL + " world")
        }

        // Multiline selection inserts verbatim
        let multi = "line1\nline2"
        let multiPaste = MarkdownSmartEditing.smartPaste(
            "https://leafspan.app",
            into: multi,
            selection: NSRange(location: 0, length: (multi as NSString).length)
        )
        #expect(multiPaste.text == "https://leafspan.app")

        // Selection already containing markdown link or URL inserts verbatim
        let existingLink = "[a](https://example.com)"
        let linkPaste = MarkdownSmartEditing.smartPaste(
            "https://leafspan.app",
            into: existingLink,
            selection: NSRange(location: 0, length: (existingLink as NSString).length)
        )
        #expect(linkPaste.text == "https://leafspan.app")

        let urlLabel = "https://old.example"
        let urlPaste = MarkdownSmartEditing.smartPaste(
            "https://leafspan.app",
            into: urlLabel,
            selection: NSRange(location: 0, length: (urlLabel as NSString).length)
        )
        #expect(urlPaste.text == "https://leafspan.app")
    }
}
