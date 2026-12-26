import Foundation
import PDFKit
import UIKit
import XCTest

final class LeafspanIPadPDFCitedRegionsUITests: XCTestCase {
    private var vaultURL: URL!

    override func setUpWithError() throws {
        continueAfterFailure = false
        vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafspanPDFCitedUI-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: vaultURL, withIntermediateDirectories: true)

        let pdfURL = vaultURL.appendingPathComponent("Standalone Paper.pdf")
        let pdfBounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        let pdfData = UIGraphicsPDFRenderer(bounds: pdfBounds).pdfData { ctx in
            ctx.beginPage()
            ("Standalone PDF Page 1" as NSString).draw(
                at: CGPoint(x: 64, y: 96),
                withAttributes: [.font: UIFont.systemFont(ofSize: 20)]
            )
            ctx.beginPage()
            ("Cited Theorem: Entropy increases in isolated systems." as NSString).draw(
                at: CGPoint(x: 64, y: 120),
                withAttributes: [.font: UIFont.systemFont(ofSize: 18)]
            )
        }
        try pdfData.write(to: pdfURL, options: .atomic)

        guard let doc = PDFDocument(url: pdfURL),
              let page2 = doc.page(at: 1),
              let selection = doc.findString("Entropy increases", withOptions: .caseInsensitive).first else {
            throw NSError(domain: "LeafspanIPadPDFCitedRegionsUITests", code: 1)
        }
        let pageBounds = page2.bounds(for: .cropBox)
        let selBounds = selection.bounds(for: page2)
        let normX = max(0, min(1, (selBounds.minX - pageBounds.minX) / pageBounds.width))
        let normY = max(0, min(1, (selBounds.minY - pageBounds.minY) / pageBounds.height))
        let normW = min(1 - normX, selBounds.width / pageBounds.width)
        let normH = min(1 - normY, selBounds.height / pageBounds.height)
        let fp = Self.fnv1a64(selection.string ?? "Entropy increases")
        let rectStr = String(format: "%.5f,%.5f,%.5f,%.5f", locale: Locale(identifier: "en_US_POSIX"), normX, normY, normW, normH)

        let noteMD = """
        # Physics Reading Notes

        > Entropy increases in isolated systems.

        [Standalone Paper.pdf · p. 2](/Standalone%20Paper.pdf#page=2&rects=\(rectStr)&fp=\(fp))
        """
        try noteMD.write(
            to: vaultURL.appendingPathComponent("Physics Reading Notes.md"),
            atomically: true,
            encoding: .utf8
        )
    }

    override func tearDownWithError() throws {
        if let vaultURL {
            try? FileManager.default.removeItem(at: vaultURL)
        }
    }

    private static func fnv1a64(_ text: String) -> String {
        let normalized = text
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
            .precomposedStringWithCanonicalMapping
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in normalized.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return String(format: "%016llx", hash)
    }

    private func libraryItem(_ app: XCUIApplication, filename: String) -> XCUIElement {
        let card = app.buttons["leafspan.library.card.\(filename)"]
        if card.exists { return card }
        return app.buttons["leafspan.library.row.\(filename)"]
    }

    @MainActor
    func testStandalonePDFShowsCitedBadgePopoverAndJumpsToCitedPassageAndNote() throws {
        let app = XCUIApplication()
        app.launchArguments += [
            "-LEAFSPAN_UITEST_WORKSPACE", vaultURL.path,
            "-ApplePersistenceIgnoreState", "YES"
        ]
        app.launch()

        let pdfCard = libraryItem(app, filename: "Standalone Paper.pdf")
        XCTAssertTrue(pdfCard.waitForExistence(timeout: 10), "Seeded PDF should appear in Library")
        pdfCard.tap()

        let citedBadge = app.buttons["leafspan.pdf.citedBadge"]
        XCTAssertTrue(citedBadge.waitForExistence(timeout: 8), "Standalone PDF should show cited-in-notes badge")
        citedBadge.tap()

        let citedItem = app.buttons["leafspan.pdf.cited.item"].firstMatch
        XCTAssertTrue(citedItem.waitForExistence(timeout: 5), "Cited passage row should appear in popover")
        XCTAssertGreaterThanOrEqual(citedItem.frame.height, 43.5, "Cited passage row must meet 44pt height target")

        let openNoteInitial = app.buttons["leafspan.pdf.cited.openNote"].firstMatch
        XCTAssertTrue(openNoteInitial.waitForExistence(timeout: 5), "Open Citing Note button should appear in popover")
        XCTAssertGreaterThanOrEqual(openNoteInitial.frame.width, 43.5, "Open Citing Note button must meet 44pt width target")
        XCTAssertGreaterThanOrEqual(openNoteInitial.frame.height, 43.5, "Open Citing Note button must meet 44pt height target")
        XCTAssertFalse(citedItem.frame.intersects(openNoteInitial.frame), "Cited row and Open Citing Note button must not overlap")

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("ipad_pdf_cited_popover.png"), options: .atomic)
        }

        citedItem.tap()
        XCTAssertTrue(app.staticTexts["2 / 2"].waitForExistence(timeout: 5), "Tapping cited passage should jump to page 2")

        let banner = app.otherElements["leafspan.pdf.jumpBanner"].exists
            ? app.otherElements["leafspan.pdf.jumpBanner"]
            : app.staticTexts.matching(
                NSPredicate(format: "label CONTAINS[cd] %@ OR label CONTAINS[cd] %@", "cited passage", "引用选区")
            ).firstMatch
        XCTAssertTrue(banner.waitForExistence(timeout: 5), "Jump arrival banner should appear")

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("ipad_pdf_cited_jump.png"), options: .atomic)
        }

        citedBadge.tap()
        let openNoteButton = app.buttons["leafspan.pdf.cited.openNote"].firstMatch
        XCTAssertTrue(openNoteButton.waitForExistence(timeout: 5))
        openNoteButton.tap()

        XCTAssertTrue(
            app.staticTexts["Physics Reading Notes"].waitForExistence(timeout: 8),
            "Tapping Open Citing Note should navigate to Physics Reading Notes"
        )
        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("ipad_pdf_opened_citing_note.png"), options: .atomic)
        }
    }
}
