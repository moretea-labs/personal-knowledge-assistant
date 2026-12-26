import XCTest
@testable import PKSNotes

final class MarkdownSearchMatchLocatorTests: XCTestCase {
    func testCompactHighlightRangeStopsAtFirstLineForCRLFCRAndUnicodeNewlines() {
        let separators = ["\r\n", "\r", "\u{2028}", "\u{2029}", "\u{0085}"]
        for sep in separators {
            let source = "# Heading" + sep + "Alpha line" + sep + "Beta line"
            let snippet = "Alpha line" + sep + "Beta line"
            let range = MarkdownSearchMatchLocator.matchRange(
                in: source,
                headingPath: "Heading",
                snippet: snippet,
                query: "nomatch"
            )
            let matched = range.map { (source as NSString).substring(with: $0) }
            XCTAssertEqual(matched, "Alpha line", "Failed for separator \(sep.debugDescription)")
        }
    }

    func testCompactHighlightRangeSkipsLeadingBlankCRLFLines() {
        let source = "# Heading\r\n\r\nFirst real line\r\nSecond line"
        let snippet = "\r\nFirst real line\r\nSecond line"
        let range = MarkdownSearchMatchLocator.matchRange(
            in: source,
            headingPath: "Heading",
            snippet: snippet,
            query: "nomatch"
        )
        let matched = range.map { (source as NSString).substring(with: $0) }
        XCTAssertEqual(matched, "First real line")
    }
}
