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

    private func submitPrompt(_ app: XCUIApplication, text: String) {
        let promptField = app.textFields["leafspan.prompt.textField"]
        XCTAssertTrue(promptField.waitForExistence(timeout: 4))
        promptField.tap()
        promptField.typeText(text)
        let confirm = app.buttons["leafspan.prompt.confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        confirm.tap()
        if confirm.waitForExistence(timeout: 0.8) && confirm.isHittable {
            confirm.tap()
        }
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

    @MainActor
    func testFolderAndHandwrittenAndMindMapCreationLoop() {
        let app = launchApp()
        XCTAssertTrue(libraryItem(app, filename: "Welcome Note.md").waitForExistence(timeout: 10))

        // 1. Create Folder
        let newMenu = app.buttons["leafspan.library.newMenu"]
        XCTAssertTrue(newMenu.waitForExistence(timeout: 5))
        newMenu.tap()
        let newFolder = app.buttons["leafspan.library.newFolder"]
        XCTAssertTrue(newFolder.waitForExistence(timeout: 4))
        newFolder.tap()
        submitPrompt(app, text: "Loop Folder")
        XCTAssertTrue(libraryItem(app, filename: "Loop Folder").waitForExistence(timeout: 8))

        // 2. Create Mind Map -> opens Document Studio -> returns to Library
        newMenu.tap()
        let newMindMap = app.buttons["leafspan.library.newMindMap"]
        XCTAssertTrue(newMindMap.waitForExistence(timeout: 4))
        newMindMap.tap()
        if app.textFields["leafspan.prompt.textField"].waitForExistence(timeout: 3) {
            submitPrompt(app, text: "Loop Map")
        }
        let backButton = app.buttons["leafspan.host.backToLibrary"]
        XCTAssertTrue(backButton.waitForExistence(timeout: 10), "Creating Mind Map should open Document Studio")
        backButton.tap()
        XCTAssertTrue(libraryItem(app, filename: "Welcome Note.md").waitForExistence(timeout: 8))

        // 3. Create Handwritten Note -> opens Document Studio -> returns to Library
        newMenu.tap()
        let newHandwritten = app.buttons["leafspan.library.newHandwrittenNote"]
        XCTAssertTrue(newHandwritten.waitForExistence(timeout: 4))
        newHandwritten.tap()
        if app.textFields["leafspan.prompt.textField"].waitForExistence(timeout: 3) {
            submitPrompt(app, text: "Loop Sketch")
        }
        XCTAssertTrue(backButton.waitForExistence(timeout: 10), "Creating Handwritten Note should open Document Studio")
        backButton.tap()
        XCTAssertTrue(libraryItem(app, filename: "Welcome Note.md").waitForExistence(timeout: 8))
    }

    @MainActor
    func testHandwrittenMultiPageUndoRedoAndPersistenceLoop() {
        let app = launchApp()
        let handCard = libraryItem(app, filename: "Architecture Sketch.leafnote")
        XCTAssertTrue(handCard.waitForExistence(timeout: 10))
        handCard.tap()

        let shapesMenu = app.buttons["leafspan.handwritten.shapes"]
        let undoButton = app.buttons["leafspan.handwritten.undo"]
        let redoButton = app.buttons["leafspan.handwritten.redo"]
        let addPageButton = app.buttons["leafspan.handwritten.addPage"]
        let pagesButton = app.buttons["leafspan.handwritten.pages"]
        let backButton = app.buttons["leafspan.host.backToLibrary"]

        XCTAssertTrue(shapesMenu.waitForExistence(timeout: 8))
        XCTAssertTrue(undoButton.exists)
        XCTAssertTrue(redoButton.exists)
        XCTAssertTrue(pagesButton.exists)

        // Add shape -> Undo -> Redo round-trip
        shapesMenu.tap()
        let decisionItem = app.buttons.matching(NSPredicate(format: "label CONTAINS[cd] %@ OR label CONTAINS[cd] %@", "Decision", "判断")).firstMatch
        if decisionItem.waitForExistence(timeout: 4) {
            decisionItem.tap()
            XCTAssertTrue(undoButton.isEnabled, "Adding shape should enable Undo")
            undoButton.tap()
            XCTAssertTrue(redoButton.isEnabled, "Undo should enable Redo")
            redoButton.tap()
        }

        // Add page, persist on back-to-library, and reopen cleanly
        XCTAssertTrue(addPageButton.waitForExistence(timeout: 4))
        addPageButton.tap()
        XCTAssertTrue(backButton.waitForExistence(timeout: 5))
        backButton.tap()

        XCTAssertTrue(handCard.waitForExistence(timeout: 8))
        handCard.tap()
        XCTAssertTrue(shapesMenu.waitForExistence(timeout: 8), "Reopening persisted handwritten note should succeed cleanly")
        XCTAssertTrue(pagesButton.exists)
    }

    @MainActor
    func testPDFStudyNoteAndDeviceOrientationRotationLoop() {
        let app = launchApp()
        let pdfCard = libraryItem(app, filename: "Sample Paper.pdf")
        XCTAssertTrue(pdfCard.waitForExistence(timeout: 10))
        pdfCard.tap()

        let pdfSearch = app.buttons["leafspan.pdf.search"]
        let pdfHighlight = app.buttons["leafspan.pdf.highlight"]
        let pdfInk = app.buttons["leafspan.pdf.ink"]
        let pdfStudyNote = app.buttons["leafspan.pdf.studyNote"]
        let backButton = app.buttons["leafspan.host.backToLibrary"]

        XCTAssertTrue(pdfSearch.waitForExistence(timeout: 8))
        XCTAssertTrue(pdfHighlight.exists)
        XCTAssertTrue(pdfInk.exists)
        XCTAssertTrue(pdfStudyNote.exists)

        // Toggle Ink mode across landscape/portrait rotation and confirm chrome stays interactive
        pdfInk.tap()
        let originalOrientation = XCUIDevice.shared.orientation
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(backButton.waitForExistence(timeout: 5))
        XCTAssertTrue(pdfInk.exists)

        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(backButton.waitForExistence(timeout: 5))
        XCTAssertTrue(pdfStudyNote.exists)

        if originalOrientation != .unknown {
            XCUIDevice.shared.orientation = originalOrientation
        }

        backButton.tap()
        XCTAssertTrue(libraryItem(app, filename: "Sample Paper.pdf").waitForExistence(timeout: 8))
    }
}
