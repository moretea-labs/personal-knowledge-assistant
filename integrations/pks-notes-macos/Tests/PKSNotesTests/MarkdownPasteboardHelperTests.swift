import AppKit
import XCTest
@testable import PKSNotes

final class MarkdownPasteboardHelperTests: XCTestCase {
    private func makeIsolatedPasteboard() -> NSPasteboard {
        let pb = NSPasteboard.withUniqueName()
        pb.clearContents()
        return pb
    }

    private func sampleTIFFData() -> Data {
        let image = NSImage(size: NSSize(width: 4, height: 4))
        image.lockFocus()
        NSColor.systemBlue.setFill()
        NSBezierPath.fill(NSRect(x: 0, y: 0, width: 4, height: 4))
        image.unlockFocus()
        return image.tiffRepresentation ?? Data()
    }

    func testPlainTextOnlyClassifiesAsPlainText() {
        let pb = makeIsolatedPasteboard()
        defer { pb.releaseGlobally() }
        pb.setString("Hello **Markdown**", forType: .string)

        XCTAssertEqual(
            MarkdownPasteboardHelper.classify(pb),
            .plainText("Hello **Markdown**")
        )
    }

    func testRichCopyWithBothTextAndTIFFPrioritizesPlainText() {
        let pb = makeIsolatedPasteboard()
        defer { pb.releaseGlobally() }
        pb.declareTypes([.string, .tiff], owner: nil)
        pb.setString("Copied from Word or Browser", forType: .string)
        pb.setData(sampleTIFFData(), forType: .tiff)

        XCTAssertEqual(
            MarkdownPasteboardHelper.classify(pb),
            .plainText("Copied from Word or Browser")
        )
    }

    func testImageOnlyPasteboardClassifiesAsImageOnly() {
        let pb = makeIsolatedPasteboard()
        defer { pb.releaseGlobally() }
        pb.declareTypes([.tiff], owner: nil)
        pb.setData(sampleTIFFData(), forType: .tiff)

        XCTAssertEqual(MarkdownPasteboardHelper.classify(pb), .imageOnly)
    }

    func testEmptyPasteboardClassifiesAsSystemDefault() {
        let pb = makeIsolatedPasteboard()
        defer { pb.releaseGlobally() }

        XCTAssertEqual(MarkdownPasteboardHelper.classify(pb), .systemDefault)
    }

    @MainActor
    func testPerformPlainTextPasteReplacesSelectionInMarkdownTextView() {
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 320, height: 200))
        textView.isEditable = true
        textView.string = "# Title\n\nHello world"
        textView.setSelectedRange(NSRange(location: 15, length: 5))

        MarkdownPasteboardHelper.performPlainTextPaste("Leafspan", into: textView)

        XCTAssertEqual(textView.string, "# Title\n\nHello Leafspan")
        XCTAssertEqual(textView.selectedRange(), NSRange(location: 23, length: 0))
    }

    @MainActor
    func testSmartURLPasteWrapsSelectionAndPlainTextPasteBypassesWrapping() {
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 320, height: 200))
        textView.isEditable = true
        textView.string = "Check Leafspan docs"
        textView.setSelectedRange(NSRange(location: 6, length: 8))

        MarkdownPasteboardHelper.performPlainTextPaste("https://leafspan.app", into: textView, smartURLWrapping: true)
        XCTAssertEqual(textView.string, "Check [Leafspan](https://leafspan.app) docs")

        textView.string = "Check Leafspan docs"
        textView.setSelectedRange(NSRange(location: 6, length: 8))
        MarkdownPasteboardHelper.performPlainTextPaste("https://leafspan.app", into: textView, smartURLWrapping: false)
        XCTAssertEqual(textView.string, "Check https://leafspan.app docs")
    }
}
