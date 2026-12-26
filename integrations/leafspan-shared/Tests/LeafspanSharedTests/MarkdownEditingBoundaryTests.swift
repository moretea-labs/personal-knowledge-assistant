import Foundation
import Testing
@testable import LeafspanShared

@Suite("Markdown Editing Boundary Tests")
struct MarkdownEditingBoundaryTests {
    @Test("minimalChange returns nil for identical strings and handles empty boundaries")
    func minimalChangeIdenticalAndEmpty() {
        #expect(MarkdownEditing.minimalChange(from: "", to: "") == nil)
        #expect(MarkdownEditing.minimalChange(from: "hello", to: "hello") == nil)

        let inserted = MarkdownEditing.minimalChange(from: "", to: "abc")
        #expect(inserted == MarkdownReplacement(range: NSRange(location: 0, length: 0), text: "abc"))

        let deleted = MarkdownEditing.minimalChange(from: "abc", to: "")
        #expect(deleted == MarkdownReplacement(range: NSRange(location: 0, length: 3), text: ""))

        let mid = MarkdownEditing.minimalChange(from: "hello world", to: "hello swift world")
        #expect(mid == MarkdownReplacement(range: NSRange(location: 6, length: 0), text: "swift "))
    }

    @Test("minimalChange never splits UTF-16 surrogate pairs on shared high or low surrogates")
    func minimalChangeSurrogatePairSafety() {
        // U+1F600 (D83D DE00) -> U+1F601 (D83D DE01): share high surrogate 0xD83D
        let highShared = MarkdownEditing.minimalChange(from: "A😀Z", to: "A😁Z")
        #expect(highShared == MarkdownReplacement(range: NSRange(location: 1, length: 2), text: "😁"))

        // U+1F400 (D83D DC00) -> U+1F800 (D83E DC00): share low surrogate 0xDC00
        let lowShared = MarkdownEditing.minimalChange(from: "A\u{1F400}Z", to: "A\u{1F800}Z")
        #expect(lowShared == MarkdownReplacement(range: NSRange(location: 1, length: 2), text: "\u{1F800}"))

        // Applying the minimal replacement must always reconstruct the exact target string.
        let original = "prefix 😀\u{1F400} suffix"
        let updated = "prefix 😁\u{1F800} suffix"
        let change = MarkdownEditing.minimalChange(from: original, to: updated)
        #expect(change != nil)
        if let change {
            let reconstructed = (original as NSString).replacingCharacters(in: change.range, with: change.text)
            #expect(reconstructed == updated)
        }
    }

    @Test("insert clamps negative and out-of-bounds selections cleanly")
    func insertClampsOutOfBoundsSelection() {
        let base = "hello"
        let atStart = MarkdownEditing.insert("X", into: base, selection: NSRange(location: -5, length: -2))
        #expect(atStart == MarkdownEditResult(text: "Xhello", selection: NSRange(location: 1, length: 0)))

        let atEnd = MarkdownEditing.insert("!", into: base, selection: NSRange(location: 99, length: 50))
        #expect(atEnd == MarkdownEditResult(text: "hello!", selection: NSRange(location: 6, length: 0)))

        let replaced = MarkdownEditing.insert("swift", into: base, selection: NSRange(location: 1, length: 100))
        #expect(replaced == MarkdownEditResult(text: "hswift", selection: NSRange(location: 6, length: 0)))
    }

    @Test("bold and italic handle empty selection, wrap/unwrap, combined ***text***, and asymmetric markers")
    func emphasisBoundaries() {
        let emptyBold = MarkdownEditing.apply(.bold, to: "ab", selection: NSRange(location: 1, length: 0))
        #expect(emptyBold == MarkdownEditResult(text: "a****b", selection: NSRange(location: 3, length: 0)))

        let emptyItalic = MarkdownEditing.apply(.italic, to: "ab", selection: NSRange(location: 1, length: 0))
        #expect(emptyItalic == MarkdownEditResult(text: "a**b", selection: NSRange(location: 2, length: 0)))

        // Wrapping and unwrapping bold
        let wrappedBold = MarkdownEditing.apply(.bold, to: "word", selection: NSRange(location: 0, length: 4))
        #expect(wrappedBold == MarkdownEditResult(text: "**word**", selection: NSRange(location: 2, length: 4)))
        let unwrappedBold = MarkdownEditing.apply(.bold, to: wrappedBold.text, selection: wrappedBold.selection)
        #expect(unwrappedBold == MarkdownEditResult(text: "word", selection: NSRange(location: 0, length: 4)))

        // Combined ***text*** toggles bold off leaving *text*, or italic off leaving **text**
        let both = "***text***"
        let inner = NSRange(location: 3, length: 4)
        let toggleBoldOff = MarkdownEditing.apply(.bold, to: both, selection: inner)
        #expect(toggleBoldOff == MarkdownEditResult(text: "*text*", selection: NSRange(location: 1, length: 4)))

        let toggleItalicOff = MarkdownEditing.apply(.italic, to: both, selection: inner)
        #expect(toggleItalicOff == MarkdownEditResult(text: "**text**", selection: NSRange(location: 2, length: 4)))

        // Asymmetric markers do not unwrap; they wrap instead
        let asymmetric = "**text*"
        let asymResult = MarkdownEditing.apply(.italic, to: asymmetric, selection: NSRange(location: 2, length: 4))
        #expect(asymResult == MarkdownEditResult(text: "***text**", selection: NSRange(location: 3, length: 4)))
    }

    @Test("inlineCode picks longer backtick runs and pads boundary backticks or spaces")
    func inlineCodeBoundaries() {
        // Simple wrap and unwrap
        let simple = MarkdownEditing.apply(.inlineCode, to: "let x = 1", selection: NSRange(location: 0, length: 9))
        #expect(simple == MarkdownEditResult(text: "`let x = 1`", selection: NSRange(location: 1, length: 9)))
        let simpleUnwrap = MarkdownEditing.apply(.inlineCode, to: simple.text, selection: simple.selection)
        #expect(simpleUnwrap == MarkdownEditResult(text: "let x = 1", selection: NSRange(location: 0, length: 9)))

        // Embedded backtick chooses double backticks
        let embedded = "a`b"
        let embeddedWrapped = MarkdownEditing.apply(.inlineCode, to: embedded, selection: NSRange(location: 0, length: 3))
        #expect(embeddedWrapped == MarkdownEditResult(text: "``a`b``", selection: NSRange(location: 2, length: 3)))
        let embeddedUnwrapped = MarkdownEditing.apply(.inlineCode, to: embeddedWrapped.text, selection: embeddedWrapped.selection)
        #expect(embeddedUnwrapped == MarkdownEditResult(text: embedded, selection: NSRange(location: 0, length: 3)))

        // Leading/trailing backtick triggers single-space padding and unwraps cleanly
        let edgeTick = "`code"
        let edgeWrapped = MarkdownEditing.apply(.inlineCode, to: edgeTick, selection: NSRange(location: 0, length: 5))
        #expect(edgeWrapped == MarkdownEditResult(text: "`` `code ``", selection: NSRange(location: 3, length: 5)))
        let edgeUnwrapped = MarkdownEditing.apply(.inlineCode, to: edgeWrapped.text, selection: edgeWrapped.selection)
        #expect(edgeUnwrapped == MarkdownEditResult(text: edgeTick, selection: NSRange(location: 0, length: 5)))

        // Leading and trailing spaces on non-blank content are preserved with padding
        let spaced = " hi "
        let spacedWrapped = MarkdownEditing.apply(.inlineCode, to: spaced, selection: NSRange(location: 0, length: 4))
        #expect(spacedWrapped == MarkdownEditResult(text: "`  hi  `", selection: NSRange(location: 2, length: 4)))
        let spacedUnwrapped = MarkdownEditing.apply(.inlineCode, to: spacedWrapped.text, selection: spacedWrapped.selection)
        #expect(spacedUnwrapped == MarkdownEditResult(text: spaced, selection: NSRange(location: 0, length: 4)))

        // CRLF and Unicode newlines at both boundaries normalize to spaces for padding
        for (start, end) in [("\r\n", "\r\n"), ("\u{2028}", "\u{2029}"), ("\u{0085}", "\u{0085}")] {
            let nlSpaced = "\(start)hi\(end)"
            let nlLength = (nlSpaced as NSString).length
            let nlWrapped = MarkdownEditing.apply(.inlineCode, to: nlSpaced, selection: NSRange(location: 0, length: nlLength))
            #expect(nlWrapped == MarkdownEditResult(text: "` \(nlSpaced) `", selection: NSRange(location: 2, length: nlLength)))
            let nlUnwrapped = MarkdownEditing.apply(.inlineCode, to: nlWrapped.text, selection: nlWrapped.selection)
            #expect(nlUnwrapped == MarkdownEditResult(text: nlSpaced, selection: NSRange(location: 0, length: nlLength)))
        }
    }

    @Test("codeBlock expands fence length past embedded backticks and separates surrounding prose")
    func codeBlockBoundaries() {
        let nested = "```md\nhello\n```"
        let wrapped = MarkdownEditing.apply(.codeBlock, to: nested, selection: NSRange(location: 0, length: (nested as NSString).length))
        #expect(wrapped.text == "````\n```md\nhello\n```\n````")
        #expect(wrapped.selection == NSRange(location: 5, length: (nested as NSString).length))

        let inline = "beforeafter"
        let inserted = MarkdownEditing.apply(.codeBlock, to: inline, selection: NSRange(location: 6, length: 0))
        #expect(inserted.text == "before\n\n```\n\n```\n\nafter")
        #expect(inserted.selection == NSRange(location: 12, length: 0))
    }

    @Test("link escapes special characters in label and selects placeholder url")
    func linkEscapingAndSelection() {
        let empty = MarkdownEditing.apply(.link, to: "", selection: NSRange(location: 0, length: 0))
        #expect(empty == MarkdownEditResult(text: "[title](url)", selection: NSRange(location: 8, length: 3)))

        let raw = "A & B \\ <tag> [1]"
        let result = MarkdownEditing.apply(.link, to: raw, selection: NSRange(location: 0, length: (raw as NSString).length))
        #expect(result.text == "[A &amp; B &#92; &lt;tag&gt; &#91;1&#93;](url)")
        let selected = (result.text as NSString).substring(with: result.selection)
        #expect(selected == "url")

        let multiline = "Line 1\r\nLine 2\rLine 3\nLine 4\u{2028}Line 5\u{2029}Line 6\u{0085}Line 7"
        let mlResult = MarkdownEditing.apply(.link, to: multiline, selection: NSRange(location: 0, length: (multiline as NSString).length))
        #expect(mlResult.text == "[Line 1 Line 2 Line 3 Line 4 Line 5 Line 6 Line 7](url)")
        #expect((mlResult.text as NSString).substring(with: mlResult.selection) == "url")
    }

    @Test("table preserves CRLF line endings and selects Column 1")
    func tableInsertionAndSelection() {
        let lf = MarkdownEditing.apply(.table, to: "", selection: NSRange(location: 0, length: 0))
        #expect(lf.text == "| Column 1 | Column 2 |\n| --- | --- |\n| Cell | Cell |")
        #expect((lf.text as NSString).substring(with: lf.selection) == "Column 1")

        let crlfSource = "Intro\r\n"
        let crlf = MarkdownEditing.apply(.table, to: crlfSource, selection: NSRange(location: (crlfSource as NSString).length, length: 0))
        #expect(crlf.text == "Intro\r\n\r\n| Column 1 | Column 2 |\r\n| --- | --- |\r\n| Cell | Cell |")
        #expect((crlf.text as NSString).substring(with: crlf.selection) == "Column 1")
    }

    @Test("heading clamps levels to 1..6 and ignores 4-space indent or missing hash separator")
    func headingBoundaries() {
        let clampedLow = MarkdownEditing.apply(.heading(0), to: "Title", selection: NSRange(location: 0, length: 0))
        #expect(clampedLow.text == "# Title")

        let clampedHigh = MarkdownEditing.apply(.heading(99), to: "Title", selection: NSRange(location: 0, length: 0))
        #expect(clampedHigh.text == "###### Title")

        // Already matching heading preserves text and selection
        let same = MarkdownEditing.apply(.heading(2), to: "## Title", selection: NSRange(location: 3, length: 2))
        #expect(same == MarkdownEditResult(text: "## Title", selection: NSRange(location: 3, length: 2)))

        // 4-space indented line is classified as an indented code block and left untouched
        let indented = "    # NotHeading"
        #expect(MarkdownEditing.apply(.heading(2), to: indented, selection: NSRange(location: 0, length: 0)).text == indented)

        // Missing space/tab after hash is treated as body text
        #expect(MarkdownEditing.apply(.heading(2), to: "#NoSpace", selection: NSRange(location: 0, length: 0)).text == "## #NoSpace")
    }

    @Test("ordered list adjusts child indentation when parent reaches 10. and preserves task checked state")
    func listAndTaskBoundaries() {
        // 10 parent items followed by an indented child align child to 4 columns ("10. " width)
        var lines = (1...10).map { "item \($0)" }
        lines.append("  child")
        let source = lines.joined(separator: "\n")
        let ordered = MarkdownEditing.apply(.ordered, to: source, selection: NSRange(location: 0, length: (source as NSString).length))
        let resultLines = ordered.text.components(separatedBy: "\n")
        #expect(resultLines[0] == "1. item 1")
        #expect(resultLines[9] == "10. item 10")
        #expect(resultLines[10] == "    1. child")

        // Task toggle preserves checked [x] / [X] when removing or reapplying mixed selections
        let mixed = "- [x] Done\nPlain"
        let converted = MarkdownEditing.apply(.task, to: mixed, selection: NSRange(location: 0, length: (mixed as NSString).length))
        #expect(converted.text == "- [x] Done\n- [ ] Plain")
        let cleared = MarkdownEditing.apply(.task, to: converted.text, selection: converted.selection)
        #expect(cleared.text == "Done\nPlain")
    }

    @Test("quote toggle ignores 4-space indented > and clamps out-of-bounds selection")
    func quoteBoundaries() {
        let indented = "    > code"
        let quoted = MarkdownEditing.apply(.quote, to: indented, selection: NSRange(location: 0, length: 0))
        #expect(quoted.text == ">     > code")

        let valid = "   > quote"
        let unquoted = MarkdownEditing.apply(.quote, to: valid, selection: NSRange(location: 999, length: 50))
        #expect(unquoted.text == "   quote")
    }
}
