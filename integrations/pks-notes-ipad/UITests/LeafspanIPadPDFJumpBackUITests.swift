import Foundation
import PDFKit
import UIKit
import XCTest

final class LeafspanIPadPDFJumpBackUITests: XCTestCase {
    private var vaultURL: URL!

    override func setUpWithError() throws {
        continueAfterFailure = false
        vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafspanPDFJumpUI-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: vaultURL, withIntermediateDirectories: true)

        let pdfURL = vaultURL.appendingPathComponent("Sample Paper.pdf")
        let pdfBounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        let pdfData = UIGraphicsPDFRenderer(bounds: pdfBounds).pdfData { ctx in
            ctx.beginPage()
            ("Leafspan UI Acceptance PDF Page 1" as NSString).draw(
                at: CGPoint(x: 64, y: 96),
                withAttributes: [.font: UIFont.systemFont(ofSize: 20)]
            )
            ctx.beginPage()
            ("Key Theorem: Energy conservation holds across closed systems." as NSString).draw(
                at: CGPoint(x: 64, y: 120),
                withAttributes: [.font: UIFont.systemFont(ofSize: 18)]
            )
        }
        try pdfData.write(to: pdfURL, options: .atomic)

        guard let doc = PDFDocument(url: pdfURL),
              let page2 = doc.page(at: 1),
              let selection = doc.findString("Energy conservation holds", withOptions: .caseInsensitive).first else {
            throw NSError(domain: "LeafspanIPadPDFJumpBackUITests", code: 1)
        }
        let pageBounds = page2.bounds(for: .cropBox)
        let selBounds = selection.bounds(for: page2)
        let normX = max(0, min(1, (selBounds.minX - pageBounds.minX) / pageBounds.width))
        let normY = max(0, min(1, (selBounds.minY - pageBounds.minY) / pageBounds.height))
        let normW = min(1 - normX, selBounds.width / pageBounds.width)
        let normH = min(1 - normY, selBounds.height / pageBounds.height)
        let fp = Self.fnv1a64(selection.string ?? "Energy conservation holds")
        let rectStr = String(format: "%.5f,%.5f,%.5f,%.5f", locale: Locale(identifier: "en_US_POSIX"), normX, normY, normW, normH)

        let studyMD = """
        # Sample Paper Notes

        > Energy conservation holds across closed systems.

        [Jump to Cited Passage](/Sample%20Paper.pdf#page=2&rects=\(rectStr)&fp=\(fp))
        """
        try studyMD.write(
            to: vaultURL.appendingPathComponent("Sample Paper - Notes.md"),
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
    func testStudyNoteAnchorJumpShowsFeedbackBannerAndSwitchesToCitedPage() throws {
        let app = XCUIApplication()
        app.launchArguments += [
            "-LEAFSPAN_UITEST_WORKSPACE", vaultURL.path,
            "-ApplePersistenceIgnoreState", "YES"
        ]
        app.launch()

        let pdfCard = libraryItem(app, filename: "Sample Paper.pdf")
        XCTAssertTrue(pdfCard.waitForExistence(timeout: 10), "Seeded PDF should appear in Library")
        pdfCard.tap()

        let studyNoteButton = app.buttons["leafspan.pdf.studyNote"]
        XCTAssertTrue(studyNoteButton.waitForExistence(timeout: 8), "PDF Study Note button should appear")
        studyNoteButton.tap()

        let jumpLink = app.links["Jump to Cited Passage"]
        XCTAssertTrue(jumpLink.waitForExistence(timeout: 8), "Anchored citation link should render in Study Note")
        jumpLink.tap()

        let banner = app.otherElements["leafspan.pdf.jumpBanner"].exists
            ? app.otherElements["leafspan.pdf.jumpBanner"]
            : app.staticTexts.matching(
                NSPredicate(format: "label CONTAINS[cd] %@ OR label CONTAINS[cd] %@", "cited passage", "引用选区")
            ).firstMatch
        XCTAssertTrue(banner.waitForExistence(timeout: 5), "Jump arrival banner should appear on PDF canvas")
        XCTAssertTrue(app.staticTexts["2 / 2"].waitForExistence(timeout: 5), "PDF should navigate to page 2")

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("ipad_pdf_jump_banner_verified.png"), options: .atomic)
        }

        let backButton = app.buttons["leafspan.host.backToLibrary"]
        XCTAssertTrue(backButton.waitForExistence(timeout: 5))
        backButton.tap()
        XCTAssertTrue(pdfCard.waitForExistence(timeout: 8), "Back navigation should return cleanly to Library")
    }

    @MainActor
    func testStandaloneMarkdownNotePDFJumpShowsFeedbackBannerAndSwitchesToCitedPage() throws {
        let app = XCUIApplication()
        app.launchArguments += [
            "-LEAFSPAN_UITEST_WORKSPACE", vaultURL.path,
            "-ApplePersistenceIgnoreState", "YES"
        ]
        app.launch()

        let noteCard = libraryItem(app, filename: "Sample Paper - Notes.md")
        XCTAssertTrue(noteCard.waitForExistence(timeout: 10), "Seeded Markdown note should appear in Library")
        noteCard.tap()

        let jumpLink = app.links["Jump to Cited Passage"]
        XCTAssertTrue(jumpLink.waitForExistence(timeout: 8), "Anchored citation link should render in standalone Markdown note")
        jumpLink.tap()

        let banner = app.otherElements["leafspan.pdf.jumpBanner"].exists
            ? app.otherElements["leafspan.pdf.jumpBanner"]
            : app.staticTexts.matching(
                NSPredicate(format: "label CONTAINS[cd] %@ OR label CONTAINS[cd] %@", "cited passage", "引用选区")
            ).firstMatch
        XCTAssertTrue(banner.waitForExistence(timeout: 6), "Jump arrival banner should appear when jumping from standalone Markdown note")
        XCTAssertTrue(app.staticTexts["2 / 2"].waitForExistence(timeout: 5), "PDF should navigate to page 2")

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("ipad_standalone_note_pdf_jump_verified.png"), options: .atomic)
        }

        let backButton = app.buttons["leafspan.host.backToLibrary"]
        XCTAssertTrue(backButton.waitForExistence(timeout: 5))
        backButton.tap()
        XCTAssertTrue(noteCard.waitForExistence(timeout: 8), "Back navigation should return cleanly to Library")
    }

    @MainActor
    func testPDFStudyReviewPreservesProgressAcrossJumpAndShowsRestart() throws {
        let pdfURL = vaultURL.appendingPathComponent("Sample Paper.pdf")
        let doc = try XCTUnwrap(PDFDocument(url: pdfURL))
        let p1 = try XCTUnwrap(doc.page(at: 0))
        let p2 = try XCTUnwrap(doc.page(at: 1))
        let h1 = PDFAnnotation(bounds: CGRect(x: 64, y: 660, width: 240, height: 24), forType: .highlight, withProperties: nil)
        h1.color = .systemYellow
        h1.contents = "Review page 1 intro"
        p1.addAnnotation(h1)
        let h2 = PDFAnnotation(bounds: CGRect(x: 64, y: 640, width: 260, height: 24), forType: .highlight, withProperties: nil)
        h2.color = .systemGreen
        h2.contents = "Verify theorem on page 2"
        p2.addAnnotation(h2)
        XCTAssertTrue(doc.write(to: pdfURL))

        let app = XCUIApplication()
        app.launchArguments += [
            "-LEAFSPAN_UITEST_WORKSPACE", vaultURL.path,
            "-ApplePersistenceIgnoreState", "YES"
        ]
        app.launch()

        let pdfCard = libraryItem(app, filename: "Sample Paper.pdf")
        XCTAssertTrue(pdfCard.waitForExistence(timeout: 10), "Seeded PDF should appear in Library")
        pdfCard.tap()

        func openHighlightsReview() {
            let highlightPill = app.buttons["leafspan.pdf.highlight"]
            XCTAssertTrue(highlightPill.waitForExistence(timeout: 8))
            highlightPill.press(forDuration: 0.7)
            let highlightsMenuItem = app.buttons.matching(
                NSPredicate(format: "label CONTAINS[cd] %@ OR label CONTAINS[cd] %@", "Highlights", "高亮")
            ).firstMatch
            XCTAssertTrue(highlightsMenuItem.waitForExistence(timeout: 5), "Highlights menu item should appear")
            highlightsMenuItem.tap()

            let actionsMenu = app.buttons["leafspan.pdf.highlights.actionsMenu"]
            XCTAssertTrue(actionsMenu.waitForExistence(timeout: 5), "Highlights actions menu should appear")
            actionsMenu.tap()

            let reviewItem = app.buttons["leafspan.pdf.highlights.review"]
            XCTAssertTrue(reviewItem.waitForExistence(timeout: 5), "Study Review menu item should appear")
            reviewItem.tap()
        }

        openHighlightsReview()
        let reviewCard = app.buttons["leafspan.pdf.review.card"]
        XCTAssertTrue(reviewCard.waitForExistence(timeout: 6), "Study Review card should appear")

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("ipad_study_review_card1.png"), options: .atomic)
        }

        let againButton = app.buttons["leafspan.pdf.review.again"]
        XCTAssertTrue(againButton.waitForExistence(timeout: 4))
        againButton.tap()

        let jumpButton = app.buttons["leafspan.pdf.review.jump"]
        XCTAssertTrue(jumpButton.waitForExistence(timeout: 4))
        jumpButton.tap()

        XCTAssertTrue(app.staticTexts["2 / 2"].waitForExistence(timeout: 5), "Jump should navigate to page 2")

        openHighlightsReview()
        let restartToolbar = app.buttons["leafspan.pdf.review.toolbarRestart"]
        XCTAssertTrue(restartToolbar.waitForExistence(timeout: 5), "Restart button should appear because requeued progress survived Jump")

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("ipad_study_review_resumed.png"), options: .atomic)
        }

        restartToolbar.tap()
        let doneButton = app.buttons["leafspan.pdf.review.done"]
        XCTAssertTrue(doneButton.waitForExistence(timeout: 4))
        doneButton.tap()
    }

    @MainActor
    func testProjectedMindMapNodeLinkJumpsCompanionPDFToTargetPage() throws {
        // Seed a highlight on page 2 so Project to Mind Map generates a linked node targeting page 2.
        let pdfURL = vaultURL.appendingPathComponent("Sample Paper.pdf")
        let pdfDoc = try XCTUnwrap(PDFDocument(url: pdfURL))
        let page2 = try XCTUnwrap(pdfDoc.page(at: 1))
        let highlight = PDFAnnotation(
            bounds: CGRect(x: 64, y: 650, width: 260, height: 26),
            forType: .highlight,
            withProperties: nil
        )
        highlight.color = UIColor.systemYellow.withAlphaComponent(0.45)
        highlight.contents = "Conservation theorem"
        page2.addAnnotation(highlight)
        XCTAssertTrue(pdfDoc.write(to: pdfURL))

        let app = XCUIApplication()
        app.launchArguments += [
            "-LEAFSPAN_UITEST_WORKSPACE", vaultURL.path,
            "-ApplePersistenceIgnoreState", "YES"
        ]
        app.launch()

        let pdfCard = libraryItem(app, filename: "Sample Paper.pdf")
        XCTAssertTrue(pdfCard.waitForExistence(timeout: 10), "Seeded PDF should appear in Library")
        pdfCard.tap()

        let pdfSearch = app.buttons["leafspan.pdf.search"]
        if !pdfSearch.waitForExistence(timeout: 2) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap()
        }
        XCTAssertTrue(pdfSearch.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["1 / 2"].waitForExistence(timeout: 5), "PDF should start on page 1")

        let studyNoteMenuButton = app.buttons["leafspan.pdf.studyNote"]
        let moreMenuButton = app.buttons["leafspan.pdf.more"]
        if studyNoteMenuButton.exists {
            studyNoteMenuButton.press(forDuration: 0.6)
        } else {
            XCTAssertTrue(moreMenuButton.waitForExistence(timeout: 4))
            moreMenuButton.tap()
        }

        let projectItem = app.buttons["leafspan.pdf.projectMindMap"]
        XCTAssertTrue(projectItem.waitForExistence(timeout: 5))
        projectItem.tap()

        let createButton = app.buttons["leafspan.pdf.projectMindMap.create"]
        XCTAssertTrue(createButton.waitForExistence(timeout: 5), "Projection options sheet should present Create Mind Map button")
        createButton.tap()

        let canvasLink = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "leafspan.mindmap.node.link.")
        ).firstMatch
        let outlineLink = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "leafspan.mindmap.outline.link.")
        ).firstMatch

        let foundLink = canvasLink.waitForExistence(timeout: 10) || outlineLink.waitForExistence(timeout: 2)
        XCTAssertTrue(foundLink, "Projected Mind Map node should expose a tappable link button")

        let linkButton = canvasLink.exists ? canvasLink : outlineLink
        linkButton.tap()

        XCTAssertTrue(app.staticTexts["2 / 2"].waitForExistence(timeout: 5), "Tapping projected Mind Map node link should jump PDF to page 2")

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("ipad_projected_mindmap_link_jump.png"), options: .atomic)
        }

        let backButton = app.buttons["leafspan.host.backToLibrary"]
        XCTAssertTrue(backButton.waitForExistence(timeout: 5))
        backButton.tap()
        XCTAssertTrue(pdfCard.waitForExistence(timeout: 8))
    }
}
