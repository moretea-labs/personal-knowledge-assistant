import Foundation
import PDFKit
import UIKit
import XCTest

final class LeafspanIPadUITests: XCTestCase {
    private var vaultURL: URL!

    override func setUpWithError() throws {
        continueAfterFailure = false
        vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafspanUITestVault-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: vaultURL, withIntermediateDirectories: true)
        try seedFixtures(in: vaultURL)
    }

    override func tearDownWithError() throws {
        if let vaultURL {
            try? FileManager.default.removeItem(at: vaultURL)
        }
    }

    private func seedFixtures(in root: URL) throws {
        // 1. Markdown note
        try "# Welcome Note\n\nSeeded workspace note for UI acceptance."
            .write(to: root.appendingPathComponent("Welcome Note.md"), atomically: true, encoding: .utf8)

        // 2. Multi-page PDF
        let pdfBounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        let pdfData = UIGraphicsPDFRenderer(bounds: pdfBounds).pdfData { ctx in
            ctx.beginPage()
            ("Leafspan UI Acceptance PDF Page 1" as NSString).draw(
                at: CGPoint(x: 64, y: 96),
                withAttributes: [.font: UIFont.systemFont(ofSize: 20)]
            )
            ctx.beginPage()
            ("Leafspan UI Acceptance PDF Page 2" as NSString).draw(
                at: CGPoint(x: 64, y: 96),
                withAttributes: [.font: UIFont.systemFont(ofSize: 20)]
            )
        }
        try pdfData.write(to: root.appendingPathComponent("Sample Paper.pdf"), options: .atomic)

        // 3. Handwritten .leafnote package
        let notePkg = root.appendingPathComponent("Architecture Sketch.leafnote", isDirectory: true)
        try FileManager.default.createDirectory(at: notePkg, withIntermediateDirectories: true)
        let docJSON = """
        {
          "version": 1,
          "canvasMode": "paged",
          "paperPreset": "a4",
          "orientation": "portrait",
          "pages": [
            {
              "id": "page-1",
              "coordinateSpace": { "canvasSize": { "width": 840, "height": 1188 } }
            }
          ],
          "layers": [
            { "id": "layer-page-1", "pageID": "page-1" }
          ],
          "nodes": [
            {
              "id": "n1",
              "pageID": "page-1",
              "shape": "rounded",
              "title": "Seeded Node",
              "x": 420,
              "y": 240,
              "width": 168,
              "height": 60
            }
          ],
          "connectors": []
        }
        """
        try Data(docJSON.utf8).write(to: notePkg.appendingPathComponent("document.json"))
    }

    private func launchApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += [
            "-LEAFSPAN_UITEST_WORKSPACE", vaultURL.path,
            "-ApplePersistenceIgnoreState", "YES"
        ]
        app.launch()
        return app
    }

    private func libraryItem(_ app: XCUIApplication, filename: String) -> XCUIElement {
        let card = app.buttons["leafspan.library.card.\(filename)"]
        if card.exists { return card }
        return app.buttons["leafspan.library.row.\(filename)"]
    }

    @MainActor
    func testLibrarySearchAndCreateTextNoteJourney() {
        let app = launchApp()

        let welcomeItem = libraryItem(app, filename: "Welcome Note.md")
        XCTAssertTrue(welcomeItem.waitForExistence(timeout: 10), "Seeded Welcome Note should appear in Library")

        // Search filter journey
        let searchField = app.textFields["leafspan.library.searchField"]
        XCTAssertTrue(searchField.waitForExistence(timeout: 5))
        searchField.tap()
        searchField.typeText("Architecture")
        let matchHit = app.buttons.matching(NSPredicate(format: "label CONTAINS[cd] %@", "Architecture Sketch")).firstMatch
        XCTAssertTrue(matchHit.waitForExistence(timeout: 6), "Search should surface Architecture Sketch")

        let clearBtn = app.buttons["leafspan.library.searchClear"]
        if clearBtn.waitForExistence(timeout: 3) {
            clearBtn.tap()
        } else {
            searchField.tap()
            let deleteAll = String(repeating: XCUIKeyboardKey.delete.rawValue, count: 14)
            searchField.typeText(deleteAll)
        }

        let newMenu = app.buttons["leafspan.library.newMenu"]
        XCTAssertTrue(newMenu.waitForExistence(timeout: 5))
        newMenu.tap()

        let newTextNote = app.buttons["leafspan.library.newTextNote"]
        XCTAssertTrue(newTextNote.waitForExistence(timeout: 4))
        newTextNote.tap()

        let titleField = app.textFields["leafspan.prompt.textField"]
        XCTAssertTrue(titleField.waitForExistence(timeout: 4))
        titleField.tap()
        titleField.typeText("Overnight Note")
        let createButton = app.buttons["leafspan.prompt.confirm"]
        XCTAssertTrue(createButton.waitForExistence(timeout: 3))
        createButton.tap()

        let backButton = app.buttons["leafspan.host.backToLibrary"]
        XCTAssertTrue(backButton.waitForExistence(timeout: 10), "Creating a note should open Document Studio")
        backButton.tap()

        let createdItem = libraryItem(app, filename: "Overnight Note.md")
        XCTAssertTrue(createdItem.waitForExistence(timeout: 8), "Created note should persist in Library")
    }

    @MainActor
    func testPDFAndHandwrittenCanvasJourneys() {
        let app = launchApp()

        // 1. PDF Reading & Ink toggle journey
        let pdfCard = libraryItem(app, filename: "Sample Paper.pdf")
        XCTAssertTrue(pdfCard.waitForExistence(timeout: 10))
        pdfCard.tap()

        let pdfSearch = app.buttons["leafspan.pdf.search"]
        let pdfHighlight = app.buttons["leafspan.pdf.highlight"]
        let pdfInk = app.buttons["leafspan.pdf.ink"]
        XCTAssertTrue(pdfSearch.waitForExistence(timeout: 8))
        XCTAssertTrue(pdfHighlight.exists)
        XCTAssertTrue(pdfInk.exists)
        pdfInk.tap()

        let backToLib = app.buttons["leafspan.host.backToLibrary"]
        XCTAssertTrue(backToLib.exists)
        backToLib.tap()

        // 2. Handwritten Flowchart Canvas & Page / Undo journey
        let handCard = libraryItem(app, filename: "Architecture Sketch.leafnote")
        XCTAssertTrue(handCard.waitForExistence(timeout: 8))
        handCard.tap()

        let shapesMenu = app.buttons["leafspan.handwritten.shapes"]
        let pagesButton = app.buttons["leafspan.handwritten.pages"]
        let addPageButton = app.buttons["leafspan.handwritten.addPage"]
        let undoButton = app.buttons["leafspan.handwritten.undo"]
        XCTAssertTrue(shapesMenu.waitForExistence(timeout: 8))
        XCTAssertTrue(pagesButton.exists)
        XCTAssertTrue(addPageButton.exists)
        XCTAssertTrue(undoButton.exists)
        XCTAssertFalse(undoButton.isEnabled)

        shapesMenu.tap()
        let decisionItem = app.buttons.matching(NSPredicate(format: "label CONTAINS[cd] %@ OR label CONTAINS[cd] %@", "Decision", "判断")).firstMatch
        if decisionItem.waitForExistence(timeout: 3) {
            decisionItem.tap()
            XCTAssertTrue(undoButton.isEnabled, "Adding a flowchart shape should enable Undo")
            undoButton.tap()
        }

        addPageButton.tap()
        XCTAssertTrue(app.buttons["leafspan.host.backToLibrary"].exists)
        app.buttons["leafspan.host.backToLibrary"].tap()
        XCTAssertTrue(libraryItem(app, filename: "Architecture Sketch.leafnote").waitForExistence(timeout: 8))
    }
}
