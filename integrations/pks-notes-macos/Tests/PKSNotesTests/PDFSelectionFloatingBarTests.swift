import LeafspanShared
import XCTest
@testable import PKSNotes

final class PDFSelectionFloatingBarTests: XCTestCase {
    @MainActor
    func testQuickHighlightRejectsNilAndWhitespaceOnlySelections() {
        var addedCount = 0
        var clearedCount = 0

        for candidate in [nil, "", "   \n\t  "] {
            let committed = PDFSelectionFloatingBarActions.addQuickHighlight(
                selectedText: candidate,
                anchor: nil,
                fallbackPage: 4,
                color: .yellow,
                onAddHighlight: { _, _, _, _, _ in addedCount += 1 },
                clearSelection: { clearedCount += 1 }
            )
            XCTAssertFalse(committed)
            XCTAssertNil(PDFSelectionFloatingBarActions.makeQuickNoteDraft(
                selectedText: candidate,
                anchor: nil,
                fallbackPage: 4
            ))
        }

        XCTAssertEqual(addedCount, 0)
        XCTAssertEqual(clearedCount, 0)
    }

    @MainActor
    func testQuickHighlightAndDraftPreferAnchorPageAndClearSelection() throws {
        let fingerprint = try XCTUnwrap(PDFSourceAnchor.fingerprint(for: "Selected quote"))
        let anchor = try XCTUnwrap(PDFSourceAnchor(
            page: 12,
            normalizedRects: [CGRect(x: 0.1, y: 0.2, width: 0.4, height: 0.05)],
            fingerprint: fingerprint
        ))
        var captured: (Int, String, String, PDFHighlightColor, PDFSourceAnchor?)?
        var cleared = false

        let committed = PDFSelectionFloatingBarActions.addQuickHighlight(
            selectedText: "Selected quote",
            anchor: anchor,
            fallbackPage: 3,
            color: .blue,
            onAddHighlight: { page, quote, note, color, anchor in
                captured = (page, quote, note, color, anchor)
            },
            clearSelection: { cleared = true }
        )

        XCTAssertTrue(committed)
        XCTAssertTrue(cleared)
        XCTAssertEqual(captured?.0, 12)
        XCTAssertEqual(captured?.1, "Selected quote")
        XCTAssertEqual(captured?.2, "")
        XCTAssertEqual(captured?.3, .blue)
        XCTAssertEqual(captured?.4, anchor)

        let fallbackDraft = PDFSelectionFloatingBarActions.makeQuickNoteDraft(
            selectedText: "Fallback quote",
            anchor: nil,
            fallbackPage: 7
        )
        XCTAssertEqual(
            fallbackDraft,
            PDFQuickNoteDraft(page: 7, quote: "Fallback quote", anchor: nil)
        )
    }

    @MainActor
    func testAddToNotePrefersCurrentStudyNoteCallbackOverPickerFallback() throws {
        let fingerprint = try XCTUnwrap(PDFSourceAnchor.fingerprint(for: "Key claim"))
        let anchor = try XCTUnwrap(PDFSourceAnchor(
            page: 5,
            normalizedRects: [CGRect(x: 0.1, y: 0.3, width: 0.5, height: 0.04)],
            fingerprint: fingerprint
        ))
        var currentNoteCalls: [(Int, String?, PDFSourceAnchor?)] = []
        var pickerCalls: [(Int, String?, PDFSourceAnchor?)] = []

        PDFSelectionFloatingBarActions.addToNote(
            selectedText: "Key claim",
            anchor: anchor,
            fallbackPage: 1,
            onQuoteToCurrentNote: { page, text, anchor in
                currentNoteCalls.append((page, text, anchor))
            },
            onAddPageToNote: { page, text, anchor in
                pickerCalls.append((page, text, anchor))
            }
        )
        XCTAssertEqual(currentNoteCalls.count, 1)
        XCTAssertEqual(currentNoteCalls.first?.0, 5)
        XCTAssertEqual(currentNoteCalls.first?.1, "Key claim")
        XCTAssertTrue(pickerCalls.isEmpty)

        PDFSelectionFloatingBarActions.addToNote(
            selectedText: "Key claim",
            anchor: nil,
            fallbackPage: 9,
            onQuoteToCurrentNote: nil,
            onAddPageToNote: { page, text, anchor in
                pickerCalls.append((page, text, anchor))
            }
        )
        XCTAssertEqual(pickerCalls.count, 1)
        XCTAssertEqual(pickerCalls.first?.0, 9)
        XCTAssertEqual(pickerCalls.first?.1, "Key claim")
        XCTAssertNil(pickerCalls.first?.2)
    }

    @MainActor
    func testHighlightLabelsCoverEnglishChineseAndJapanese() {
        for color in PDFHighlightColor.allCases {
            let en = PDFSelectionFloatingBarActions.highlightLabel(for: color, language: .english)
            let zh = PDFSelectionFloatingBarActions.highlightLabel(for: color, language: .simplifiedChinese)
            let ja = PDFSelectionFloatingBarActions.highlightLabel(for: color, language: .japanese)
            XCTAssertTrue(en.hasPrefix("Highlight ("))
            XCTAssertTrue(zh.hasPrefix("高亮（"))
            XCTAssertTrue(ja.hasPrefix("ハイライト（"))
        }
    }
}
