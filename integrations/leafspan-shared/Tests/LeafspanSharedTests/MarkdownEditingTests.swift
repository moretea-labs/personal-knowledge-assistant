import Foundation
import Testing
@testable import LeafspanShared

@Suite("Markdown Editing CRLF & Fence Isolation")
struct MarkdownEditingTests {
    @Test("Formats prose after CRLF fenced code blocks and keeps code lines protected")
    func formatsProseAfterCRLFFenceWithoutCorruptingCode() {
        let source = "```swift\r\n# CodeHeading\r\nlet value = 1\r\n```\r\n\r\nProse line\r\n"
        let nsSource = source as NSString

        let proseRange = nsSource.range(of: "Prose line")
        let headingResult = MarkdownEditing.apply(.heading(2), to: source, selection: proseRange)
        #expect(headingResult.text == "```swift\r\n# CodeHeading\r\nlet value = 1\r\n```\r\n\r\n## Prose line\r\n")

        let bulletResult = MarkdownEditing.apply(.bullet, to: source, selection: proseRange)
        #expect(bulletResult.text == "```swift\r\n# CodeHeading\r\nlet value = 1\r\n```\r\n\r\n- Prose line\r\n")

        let codeRange = nsSource.range(of: "# CodeHeading")
        let untouchedHeading = MarkdownEditing.apply(.heading(2), to: source, selection: codeRange)
        #expect(untouchedHeading.text == source)
    }

    @Test("Formats single blank CRLF line for lists, headings, and quotes")
    func formatsSingleBlankCRLFLine() {
        let source = "\r\n"
        let selection = NSRange(location: 0, length: 0)

        #expect(MarkdownEditing.apply(.bullet, to: source, selection: selection).text == "- \r\n")
        #expect(MarkdownEditing.apply(.task, to: source, selection: selection).text == "- [ ] \r\n")
        #expect(MarkdownEditing.apply(.ordered, to: source, selection: selection).text == "1. \r\n")
        #expect(MarkdownEditing.apply(.heading(1), to: source, selection: selection).text == "# \r\n")
        #expect(MarkdownEditing.apply(.quote, to: source, selection: selection).text == "> \r\n")
    }

    @Test("Preserves CRLF semantics for empty headings and empty task items")
    func roundTripsEmptyHeadingAndTaskWithCRLF() {
        let emptyHeading = "#\r\n"
        let updatedHeading = MarkdownEditing.apply(
            .heading(2),
            to: emptyHeading,
            selection: NSRange(location: 0, length: 0)
        )
        #expect(updatedHeading.text == "## \r\n")

        let emptyTask = "- [ ]\r\n"
        let toggledOff = MarkdownEditing.apply(
            .task,
            to: emptyTask,
            selection: NSRange(location: 0, length: 0)
        )
        #expect(toggledOff.text == "\r\n")
    }

    @Test("Wraps CRLF-terminated selection in code fence without extra blank line")
    func wrapsCRLFTerminatedSelectionInCodeFence() {
        let source = "你好\r\nworld\r\n"
        let selection = NSRange(location: 0, length: (source as NSString).length)
        let result = MarkdownEditing.apply(.codeBlock, to: source, selection: selection)
        #expect(result.text == "```\r\n你好\r\nworld\r\n```")
    }

    @Test("Formats CRLF multi-line document with blank lines and restores cleanly")
    func roundTripsMultiLineCRLFListsAndQuotes() {
        let source = "第一行\r\n\r\nSecond line\r\n"
        let selection = NSRange(location: 0, length: (source as NSString).length)

        for command in [MarkdownEditCommand.bullet, .task, .ordered, .quote] {
            let formatted = MarkdownEditing.apply(command, to: source, selection: selection)
            let restored = MarkdownEditing.apply(command, to: formatted.text, selection: formatted.selection)
            #expect(restored.text == source)
        }
    }

    @Test("Protects YAML frontmatter with BOM and CRLF during select-all block formatting and round-trips")
    func protectsYAMLFrontmatterWithBOMAndCRLFDuringBlockFormatting() {
        let source = "\u{FEFF}---\r\ntitle: Study Note\r\ntags: [swift, ios]\r\n...\r\n\r\nFirst line\r\nSecond line\r\n"
        let fullSelection = NSRange(location: 0, length: (source as NSString).length)

        let heading = MarkdownEditing.apply(.heading(2), to: source, selection: fullSelection)
        #expect(heading.text == "\u{FEFF}---\r\ntitle: Study Note\r\ntags: [swift, ios]\r\n...\r\n\r\n## First line\r\n## Second line\r\n")

        for (command, expectedBody) in [
            (MarkdownEditCommand.bullet, "- First line\r\n- Second line\r\n"),
            (.task, "- [ ] First line\r\n- [ ] Second line\r\n"),
            (.ordered, "1. First line\r\n2. Second line\r\n"),
            (.quote, "> First line\r\n> Second line\r\n")
        ] {
            let formatted = MarkdownEditing.apply(command, to: source, selection: fullSelection)
            #expect(formatted.text == "\u{FEFF}---\r\ntitle: Study Note\r\ntags: [swift, ios]\r\n...\r\n\r\n" + expectedBody)
            let restored = MarkdownEditing.apply(command, to: formatted.text, selection: formatted.selection)
            #expect(restored.text == source)
        }
    }

    @Test("Leaves selection and text untouched when block formatting is invoked inside YAML frontmatter")
    func leavesSelectionUntouchedInsideYAMLFrontmatter() {
        let source = "---\ntitle: Study Note\ntags: [swift]\n---\n\nBody line\n"
        let fmSelection = (source as NSString).range(of: "title: Study Note")

        for command in [MarkdownEditCommand.heading(1), .bullet, .task, .ordered, .quote] {
            let result = MarkdownEditing.apply(command, to: source, selection: fmSelection)
            #expect(result.text == source)
            #expect(result.selection == fmSelection)
        }
    }

    @Test("Formats new body line immediately after closing frontmatter without altering frontmatter")
    func formatsTrailingLineImmediatelyAfterFrontmatter() {
        let source = "---\ntitle: Empty Body\n---\n"
        let caretAtEnd = NSRange(location: (source as NSString).length, length: 0)

        #expect(MarkdownEditing.apply(.bullet, to: source, selection: caretAtEnd).text == source + "- ")
        #expect(MarkdownEditing.apply(.heading(2), to: source, selection: caretAtEnd).text == source + "## ")
        #expect(MarkdownEditing.apply(.quote, to: source, selection: caretAtEnd).text == source + "> ")
    }
}
