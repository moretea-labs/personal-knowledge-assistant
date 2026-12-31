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

        // Search / Quick Open journey
        let newMenu = app.buttons["leafspan.library.newMenu"]
        XCTAssertTrue(newMenu.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(newMenu.frame.width, 43.5, "Library New menu must meet 44pt width target")
        XCTAssertGreaterThanOrEqual(newMenu.frame.height, 43.5, "Library New menu must meet 44pt height target")

        let searchToggle = app.buttons["leafspan.library.searchToggle"]
        if searchToggle.waitForExistence(timeout: 2) {
            XCTAssertGreaterThanOrEqual(searchToggle.frame.width, 43.5, "Compact search toggle must meet 44pt width target")
            XCTAssertGreaterThanOrEqual(searchToggle.frame.height, 43.5, "Compact search toggle must meet 44pt height target")
            let moreMenu = app.buttons["leafspan.library.moreMenu"]
            if moreMenu.waitForExistence(timeout: 2) {
                XCTAssertGreaterThanOrEqual(moreMenu.frame.width, 43.5, "Compact More menu must meet 44pt width target")
                XCTAssertGreaterThanOrEqual(moreMenu.frame.height, 43.5, "Compact More menu must meet 44pt height target")
            }
            searchToggle.tap()
        } else {
            for identifier in ["leafspan.library.sortMenu", "leafspan.library.displayMode", "leafspan.library.selectMode"] {
                let control = app.buttons[identifier]
                XCTAssertTrue(control.waitForExistence(timeout: 3), "\(identifier) should exist in regular library header")
                XCTAssertGreaterThanOrEqual(control.frame.width, 43.5, "\(identifier) must meet 44pt width target")
                XCTAssertGreaterThanOrEqual(control.frame.height, 43.5, "\(identifier) must meet 44pt height target")
            }
        }
        let quickOpenField = app.textFields["leafspan.quickOpen.searchField"]
        let inlineSearchField = app.textFields["leafspan.library.searchField"]
        if quickOpenField.waitForExistence(timeout: 3) {
            quickOpenField.tap()
            quickOpenField.typeText("Architecture")
            let matchHit = app.buttons.matching(NSPredicate(format: "label CONTAINS[cd] %@", "Architecture Sketch")).firstMatch
            XCTAssertTrue(matchHit.waitForExistence(timeout: 6), "Quick Open should surface Architecture Sketch")
            let closeBtn = app.buttons["leafspan.quickOpen.close"]
            XCTAssertTrue(closeBtn.waitForExistence(timeout: 3))
            closeBtn.tap()
        } else {
            XCTAssertTrue(inlineSearchField.waitForExistence(timeout: 5))
            let fieldMinYBeforeClear = inlineSearchField.frame.minY
            inlineSearchField.tap()
            inlineSearchField.typeText("Architecture")
            let matchHit = app.buttons.matching(NSPredicate(format: "label CONTAINS[cd] %@", "Architecture Sketch")).firstMatch
            XCTAssertTrue(matchHit.waitForExistence(timeout: 6), "Search should surface Architecture Sketch")

            let clearBtn = app.buttons["leafspan.library.searchClear"]
            XCTAssertTrue(clearBtn.waitForExistence(timeout: 3), "Inline search clear button should appear for non-empty query")
            XCTAssertGreaterThanOrEqual(clearBtn.frame.width, 43.5, "Inline search clear button must meet 44pt width target")
            XCTAssertGreaterThanOrEqual(clearBtn.frame.height, 43.5, "Inline search clear button must meet 44pt height target")
            XCTAssertLessThanOrEqual(abs(inlineSearchField.frame.minY - fieldMinYBeforeClear), 2, "Inline search field should not shift vertically when Clear appears")
            clearBtn.tap()
        }

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try? XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("library_header_44pt.png"), options: .atomic)
        }

        XCTAssertTrue(newMenu.waitForExistence(timeout: 5))
        newMenu.tap()

        let newTextNote = app.buttons["leafspan.library.newTextNote"]
        XCTAssertTrue(newTextNote.waitForExistence(timeout: 4))
        newTextNote.tap()

        let backButton = app.buttons["leafspan.host.backToLibrary"]
        XCTAssertTrue(backButton.waitForExistence(timeout: 10), "Creating a note should open Document Studio")
        backButton.tap()

        let untitledEn = libraryItem(app, filename: "Untitled Note.md")
        let untitledZh = libraryItem(app, filename: "未命名笔记.md")
        XCTAssertTrue(
            untitledEn.waitForExistence(timeout: 8) || untitledZh.waitForExistence(timeout: 2),
            "Created note should persist in Library"
        )
    }

    @MainActor
    func testPDFAndHandwrittenCanvasJourneys() {
        let app = launchApp()

        // 1. PDF Reading & Ink toggle journey
        let pdfCard = libraryItem(app, filename: "Sample Paper.pdf")
        XCTAssertTrue(pdfCard.waitForExistence(timeout: 10))
        pdfCard.tap()

        let pdfSearch = app.buttons["leafspan.pdf.search"]
        if !pdfSearch.waitForExistence(timeout: 2) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap()
        }
        let pdfHighlight = app.buttons["leafspan.pdf.highlight"]
        let pdfInk = app.buttons["leafspan.pdf.ink"]
        let pdfRegionExcerpt = app.buttons["leafspan.pdf.regionExcerpt"]
        let pdfDarkComfort = app.buttons["leafspan.pdf.darkComfort"]
        let pdfStudyNote = app.buttons["leafspan.pdf.studyNote"]
        let pdfDictate = app.buttons["leafspan.pdf.dictate"]
        let pdfMore = app.buttons["leafspan.pdf.more"]
        XCTAssertTrue(pdfSearch.waitForExistence(timeout: 8))
        XCTAssertGreaterThanOrEqual(pdfSearch.frame.width, 43.5, "PDF Search button must meet 44pt width target")
        XCTAssertGreaterThanOrEqual(pdfSearch.frame.height, 43.5, "PDF Search button must meet 44pt height target")
        XCTAssertTrue(pdfHighlight.exists)
        XCTAssertGreaterThanOrEqual(pdfHighlight.frame.width, 43.5, "PDF Highlight button must meet 44pt width target")
        XCTAssertGreaterThanOrEqual(pdfHighlight.frame.height, 43.5, "PDF Highlight button must meet 44pt height target")
        XCTAssertFalse(pdfHighlight.frame.intersects(pdfSearch.frame), "PDF pill controls must not overlap")
        if pdfDictate.exists {
            XCTAssertGreaterThanOrEqual(pdfDictate.frame.width, 43.5, "PDF Dictate button must meet 44pt width target")
            XCTAssertGreaterThanOrEqual(pdfDictate.frame.height, 43.5, "PDF Dictate button must meet 44pt height target")
        }
        if pdfInk.exists {
            XCTAssertGreaterThanOrEqual(pdfInk.frame.width, 43.5, "PDF Ink button must meet 44pt width target")
            XCTAssertGreaterThanOrEqual(pdfInk.frame.height, 43.5, "PDF Ink button must meet 44pt height target")
            XCTAssertTrue(pdfRegionExcerpt.exists)
            XCTAssertGreaterThanOrEqual(pdfRegionExcerpt.frame.width, 43.5, "PDF Box Excerpt button must meet 44pt width target")
            XCTAssertGreaterThanOrEqual(pdfRegionExcerpt.frame.height, 43.5, "PDF Box Excerpt button must meet 44pt height target")
            XCTAssertFalse(pdfRegionExcerpt.isSelected)
            pdfRegionExcerpt.tap()
            XCTAssertTrue(pdfRegionExcerpt.isSelected, "Tapping Box Excerpt must toggle selected trait")
            pdfRegionExcerpt.tap()
            XCTAssertFalse(pdfRegionExcerpt.isSelected)
            XCTAssertTrue(pdfDarkComfort.exists)
            XCTAssertGreaterThanOrEqual(pdfDarkComfort.frame.width, 43.5, "PDF Dark Comfort button must meet 44pt width target")
            XCTAssertTrue(pdfStudyNote.exists)
            XCTAssertGreaterThanOrEqual(pdfStudyNote.frame.width, 43.5, "PDF Study Note button must meet 44pt width target")
            if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
                let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
                try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
                try? XCUIScreen.main.screenshot().pngRepresentation
                    .write(to: dirURL.appendingPathComponent("pdf_action_pill_44pt.png"), options: .atomic)
            }
            pdfInk.tap()
        } else {
            XCTAssertTrue(pdfMore.waitForExistence(timeout: 4))
            XCTAssertGreaterThanOrEqual(pdfMore.frame.width, 43.5, "Compact PDF More button must meet 44pt width target")
            XCTAssertGreaterThanOrEqual(pdfMore.frame.height, 43.5, "Compact PDF More button must meet 44pt height target")
            XCTAssertFalse(pdfSearch.frame.intersects(pdfMore.frame), "Compact PDF Search and More must not overlap")
            let windowFrame = app.windows.firstMatch.frame
            XCTAssertGreaterThanOrEqual(pdfHighlight.frame.minX, 0, "Compact PDF pill must stay inside leading viewport edge")
            XCTAssertLessThanOrEqual(pdfMore.frame.maxX, windowFrame.maxX + 1, "Compact PDF pill must fit within viewport width without clipping")
            if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
                let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
                try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
                try? XCUIScreen.main.screenshot().pngRepresentation
                    .write(to: dirURL.appendingPathComponent("pdf_action_pill_44pt_compact.png"), options: .atomic)
            }
            pdfMore.tap()
            let drawItem = app.buttons.matching(NSPredicate(format: "label CONTAINS[cd] %@ OR label CONTAINS[cd] %@", "Draw on PDF", "涂鸦")).firstMatch
            XCTAssertTrue(drawItem.waitForExistence(timeout: 4))
            drawItem.tap()
        }

        let inkDone = app.buttons["leafspan.pdf.ink.done"]
        XCTAssertTrue(inkDone.waitForExistence(timeout: 5), "PDF ink toolbar Done button must appear")
        XCTAssertGreaterThanOrEqual(inkDone.frame.width, 43.5, "PDF ink Done button must meet 44pt width target")
        XCTAssertGreaterThanOrEqual(inkDone.frame.height, 43.5, "PDF ink Done button must meet 44pt height target")

        let pencilOnlyButton = app.buttons["leafspan.pdf.ink.pencilOnly"]
        if pencilOnlyButton.waitForExistence(timeout: 2) {
            XCTAssertGreaterThanOrEqual(pencilOnlyButton.frame.width, 43.5, "PDF Pencil-only toggle must meet 44pt width target")
            XCTAssertGreaterThanOrEqual(pencilOnlyButton.frame.height, 43.5, "PDF Pencil-only toggle must meet 44pt height target")
            let initialSelected = pencilOnlyButton.isSelected
            pencilOnlyButton.tap()
            XCTAssertNotEqual(pencilOnlyButton.isSelected, initialSelected, "Tapping Pencil-only toggle must flip selected trait")
            if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
                let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
                try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
                try? XCUIScreen.main.screenshot().pngRepresentation
                    .write(to: dirURL.appendingPathComponent("pdf_ink_toolbar_44pt.png"), options: .atomic)
            }
            pencilOnlyButton.tap()
            XCTAssertEqual(pencilOnlyButton.isSelected, initialSelected, "Tapping Pencil-only toggle again must restore selected trait")
        }
        inkDone.tap()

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
        let insertConfirm = app.buttons["leafspan.handwritten.insertPage.confirm"]
        if insertConfirm.waitForExistence(timeout: 2) {
            insertConfirm.tap()
        }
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
        XCTAssertTrue(app.buttons["leafspan.host.documentSwitcher"].exists, "Document switcher should remain visible in handwritten workspace")
        XCTAssertTrue(app.buttons["leafspan.ink.mode.book"].waitForExistence(timeout: 4), "Handwritten Read mode pill must not be hidden by Document Switcher")
        XCTAssertTrue(app.buttons["leafspan.ink.mode.pencil.tip"].exists, "Handwritten Edit mode pill must remain visible")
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
        let insertConfirm = app.buttons["leafspan.handwritten.insertPage.confirm"]
        if insertConfirm.waitForExistence(timeout: 2) {
            insertConfirm.tap()
        }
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
        if !pdfSearch.waitForExistence(timeout: 2) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap()
        }
        let pdfHighlight = app.buttons["leafspan.pdf.highlight"]
        let pdfInk = app.buttons["leafspan.pdf.ink"]
        let pdfStudyNote = app.buttons["leafspan.pdf.studyNote"]
        let pdfMore = app.buttons["leafspan.pdf.more"]
        let backButton = app.buttons["leafspan.host.backToLibrary"]

        XCTAssertTrue(pdfSearch.waitForExistence(timeout: 8))
        let isRegularPill = pdfInk.exists
        if isRegularPill {
            XCTAssertTrue(pdfHighlight.exists)
            XCTAssertTrue(pdfStudyNote.exists)
            pdfInk.tap()
        } else {
            XCTAssertTrue(pdfMore.waitForExistence(timeout: 4))
            pdfMore.tap()
            let drawItem = app.buttons.matching(NSPredicate(format: "label CONTAINS[cd] %@ OR label CONTAINS[cd] %@", "Draw on PDF", "涂鸦")).firstMatch
            XCTAssertTrue(drawItem.waitForExistence(timeout: 4))
            drawItem.tap()
        }

        let inkDone = app.buttons["leafspan.pdf.ink.done"]
        XCTAssertTrue(inkDone.waitForExistence(timeout: 5), "PDF ink toolbar Done button must appear")
        XCTAssertGreaterThanOrEqual(inkDone.frame.width, 43.5, "PDF ink Done button must meet 44pt width target")
        XCTAssertGreaterThanOrEqual(inkDone.frame.height, 43.5, "PDF ink Done button must meet 44pt height target")

        let pencilOnlyButton = app.buttons["leafspan.pdf.ink.pencilOnly"]
        if pencilOnlyButton.waitForExistence(timeout: 2) {
            XCTAssertGreaterThanOrEqual(pencilOnlyButton.frame.width, 43.5, "PDF Pencil-only toggle must meet 44pt width target")
            XCTAssertGreaterThanOrEqual(pencilOnlyButton.frame.height, 43.5, "PDF Pencil-only toggle must meet 44pt height target")
            let initialSelected = pencilOnlyButton.isSelected
            pencilOnlyButton.tap()
            XCTAssertNotEqual(pencilOnlyButton.isSelected, initialSelected, "Tapping Pencil-only toggle must flip selected trait")
            if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
                let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
                try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
                try? XCUIScreen.main.screenshot().pngRepresentation
                    .write(to: dirURL.appendingPathComponent("pdf_ink_toolbar_44pt.png"), options: .atomic)
            }
            pencilOnlyButton.tap()
            XCTAssertEqual(pencilOnlyButton.isSelected, initialSelected, "Tapping Pencil-only toggle again must restore selected trait")
        }
        inkDone.tap()

        // Confirm chrome stays interactive across landscape/portrait rotation
        let originalOrientation = XCUIDevice.shared.orientation
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(backButton.waitForExistence(timeout: 5))
        XCTAssertTrue(isRegularPill ? pdfInk.exists : pdfMore.exists)

        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(backButton.waitForExistence(timeout: 5))
        XCTAssertTrue(isRegularPill ? pdfStudyNote.exists : pdfMore.exists)

        if originalOrientation != .unknown {
            XCUIDevice.shared.orientation = originalOrientation
        }

        backButton.tap()
        XCTAssertTrue(libraryItem(app, filename: "Sample Paper.pdf").waitForExistence(timeout: 8))
    }

    // MARK: - App Store Screenshot Capture

    private func seedPromoVault(in root: URL, isChinese: Bool) throws {
        let mdName = isChinese ? "Leafspan 知识库架构指南.md" : "Leafspan Architecture Guide.md"
        let mdContent = isChinese ? """
        # Leafspan 知识库架构指南

        > **本地优先，永久掌控。** 你的每一篇笔记、论文批注与思维导图，都以标准开放文件保存在自己的文件夹中。

        ## 核心工作流

        - [x] 原生 Markdown 出版级排版与实时大纲
        - [x] 内置 Mermaid 架构图与 KaTeX 数学公式渲染
        - [x] Apple Pencil 手写画布（`.leafnote`）与 PDF 分屏研读
        - [ ] 跨设备 iCloud / 本地目录无缝同步

        ## 知识流转架构

        ```mermaid
        flowchart LR
            A[灵感捕捉] --> B[Markdown 笔记]
            A --> C[Apple Pencil 手写]
            B --> D[思维导图投影]
            C --> E[本地知识库]
            D --> E
        ```

        ## 信息熵与知识压缩

        $$H(X) = -\\sum_{i=1}^{n} P(x_i) \\log_2 P(x_i)$$

        ```swift
        struct LocalVault {
            let rootURL: URL
            var isOfflineReady: Bool { true }
        }
        ```
        """ : """
        # Leafspan Architecture Guide

        > **Local-first, built to last.** Every note, PDF annotation, and mind map lives as an open file in the folder you choose.

        ## Core Workflow

        - [x] Editorial Markdown typography with live document outline
        - [x] Native Mermaid diagrams and KaTeX math rendering
        - [x] Apple Pencil `.leafnote` canvas & split-screen PDF study
        - [ ] Zero-lock-in sync via iCloud Drive or local folders

        ## Knowledge Flow

        ```mermaid
        flowchart LR
            A[Capture] --> B[Markdown Notes]
            A --> C[Apple Pencil Ink]
            B --> D[Mind Map View]
            C --> E[Local Vault]
            D --> E
        ```

        ## Information Entropy

        $$H(X) = -\\sum_{i=1}^{n} P(x_i) \\log_2 P(x_i)$$

        ```swift
        struct LocalVault {
            let rootURL: URL
            var isOfflineReady: Bool { true }
        }
        ```
        """
        try mdContent.write(to: root.appendingPathComponent(mdName), atomically: true, encoding: .utf8)

        let roadmapName = isChinese ? "产品路线图.md" : "Product Roadmap.md"
        let roadmapContent = isChinese ? """
        # Leafspan 知识系统

        - 本地优先存储
          - 纯文本 Markdown 文件
          - 无云端锁定与订阅束缚
          - 完整目录树与快捷跳转
        - 深度阅读与写作
          - 出版级排版与专注模式
          - Mermaid 图表与 KaTeX 公式
          - PDF 批注与分屏研读笔记
        - 可视化思考
          - 双向同步思维导图
          - Apple Pencil 手写画布
          - 流程图节点与连接线
        - 跨端一致体验
          - iPadOS 与 macOS 原生打造
          - 一次买断解锁 Pro 能力
        """ : """
        # Leafspan Workspace

        - Local-First Storage
          - Plain Markdown files
          - No account or cloud lock-in
          - Instant folder & quick open
        - Deep Reading & Writing
          - Editorial typography & outline
          - Mermaid diagrams & KaTeX math
          - Split-view PDF study notes
        - Visual Thinking
          - Editable Markdown mind maps
          - Apple Pencil ink canvas
          - Structured flowchart shapes
        - Native Apple Craft
          - Built for iPadOS & macOS
          - One-time Pro purchase
        """
        try roadmapContent.write(to: root.appendingPathComponent(roadmapName), atomically: true, encoding: .utf8)

        let weeklyName = isChinese ? "每周复盘.md" : "Weekly Review.md"
        let weeklyContent = isChinese
            ? "# 每周复盘\n\n## 本周完成\n\n- 完成 iPad 端发布前稳定性验证\n- 整理三篇本地优先架构研读笔记\n"
            : "# Weekly Review\n\n## Highlights\n\n- Completed iPad release stability audit\n- Synthesized three local-first research papers\n"
        try weeklyContent.write(to: root.appendingPathComponent(weeklyName), atomically: true, encoding: .utf8)

        let folderName = isChinese ? "研读笔记" : "Reading Notes"
        let folderURL = root.appendingPathComponent(folderName, isDirectory: true)
        try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        let subNote = isChinese ? "设计原则.md" : "Design Principles.md"
        try (isChinese ? "# 设计原则\n\n克制、清晰、本地优先。\n" : "# Design Principles\n\nCalm, legible, local-first.\n")
            .write(to: folderURL.appendingPathComponent(subNote), atomically: true, encoding: .utf8)

        let pdfName = isChinese ? "本地优先知识管理白皮书.pdf" : "Local-First Knowledge Paper.pdf"
        let pdfBounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        let pdfData = UIGraphicsPDFRenderer(bounds: pdfBounds).pdfData { ctx in
            ctx.beginPage()
            let titleFont = UIFont.boldSystemFont(ofSize: 24)
            let subFont = UIFont.systemFont(ofSize: 13, weight: .medium)
            let headingFont = UIFont.boldSystemFont(ofSize: 16)
            let bodyFont = UIFont.systemFont(ofSize: 12.5)
            let mutedColor = UIColor(white: 0.35, alpha: 1.0)
            let accentColor = UIColor(red: 0.16, green: 0.42, blue: 0.30, alpha: 1.0)

            let title = isChinese ? "本地优先知识软件的长期主义架构" : "Local-First Software for Durable Personal Knowledge"
            (title as NSString).draw(in: CGRect(x: 54, y: 60, width: 504, height: 64), withAttributes: [.font: titleFont, .foregroundColor: UIColor.black])

            let subtitle = isChinese ? "Moretea Research · 2026 年技术白皮书" : "Moretea Research · Technical Monograph 2026"
            (subtitle as NSString).draw(in: CGRect(x: 54, y: 128, width: 504, height: 24), withAttributes: [.font: subFont, .foregroundColor: accentColor])

            ctx.cgContext.setStrokeColor(UIColor(white: 0.85, alpha: 1.0).cgColor)
            ctx.cgContext.setLineWidth(1.0)
            ctx.cgContext.move(to: CGPoint(x: 54, y: 158))
            ctx.cgContext.addLine(to: CGPoint(x: 558, y: 158))
            ctx.cgContext.strokePath()

            ctx.cgContext.setFillColor(UIColor(red: 0.94, green: 0.97, blue: 0.95, alpha: 1.0).cgColor)
            ctx.cgContext.fill(CGRect(x: 54, y: 176, width: 504, height: 96))
            let abstractText = isChinese
                ? "摘要：随着个人知识库跨度延长至十年以上，文件格式的可移植性与离线可用性成为决定工具寿命的核心指标。本文系统分析纯文本 Markdown、PDF 批注与结构化画布的协同模型。"
                : "Abstract: As personal knowledge archives span decades, open file portability and offline durability become decisive architectural properties. We examine how plain Markdown, annotated PDFs, and structured ink canvases interoperate without cloud lock-in."
            (abstractText as NSString).draw(in: CGRect(x: 70, y: 192, width: 472, height: 72), withAttributes: [.font: bodyFont, .foregroundColor: mutedColor])

            let sec1 = isChinese ? "1. 文件即主权（Files Over Apps）" : "1. Files Over Apps"
            (sec1 as NSString).draw(in: CGRect(x: 54, y: 298, width: 504, height: 28), withAttributes: [.font: headingFont, .foregroundColor: UIColor.black])

            let p1 = isChinese
                ? "当笔记以标准 Markdown 与 PDF 形式直接存储在本地目录时，用户可以自由使用任意编辑器、版本控制或同步工具管理资料，而无需担心服务停运或格式迁移成本。\n\n在 iPad 端，结合分屏研读笔记与 Apple Pencil 手写墨迹，既保留纸质阅读的直觉体验，又将所有摘录自动沉淀为可检索的纯文本知识资产。"
                : "Storing notes directly as standard Markdown and PDF files guarantees that your archive remains readable by any editor, backup tool, or sync provider decades from now.\n\nOn iPad, pairing side-by-side Markdown study notes with Apple Pencil annotations preserves the tactile flow of paper while keeping every insight searchable and portable."
            (p1 as NSString).draw(in: CGRect(x: 54, y: 332, width: 504, height: 150), withAttributes: [.font: bodyFont, .foregroundColor: UIColor.darkGray])

            let sec2 = isChinese ? "2. 思维导图与大纲的单一事实源" : "2. Single Source of Truth for Outlines & Mind Maps"
            (sec2 as NSString).draw(in: CGRect(x: 54, y: 496, width: 504, height: 28), withAttributes: [.font: headingFont, .foregroundColor: UIColor.black])

            let p2 = isChinese
                ? "通过将层级列表实时投影为可交互的思维导图画布，Leafspan 让结构化大纲与可视化发散共享同一份 .md 文件，消除重复整理与格式割裂。"
                : "By projecting hierarchical headings and bullet lists directly into an editable mind map canvas, Leafspan unifies linear writing and visual synthesis inside the exact same .md file."
            (p2 as NSString).draw(in: CGRect(x: 54, y: 530, width: 504, height: 120), withAttributes: [.font: bodyFont, .foregroundColor: UIColor.darkGray])

            ctx.beginPage()
            let p2Title = isChinese ? "3. 实验结论与性能指标" : "3. Benchmarks & Offline Reliability"
            (p2Title as NSString).draw(in: CGRect(x: 54, y: 64, width: 504, height: 28), withAttributes: [.font: headingFont, .foregroundColor: UIColor.black])
        }
        try pdfData.write(to: root.appendingPathComponent(pdfName), options: .atomic)

        let handName = isChinese ? "系统架构手绘稿.leafnote" : "System Flow Sketch.leafnote"
        let notePkg = root.appendingPathComponent(handName, isDirectory: true)
        try FileManager.default.createDirectory(at: notePkg, withIntermediateDirectories: true)
        let n1 = isChinese ? "灵感与资料收集" : "Capture & Research"
        let n2 = isChinese ? "Markdown 笔记" : "Markdown Notes"
        let n3 = isChinese ? "PDF 批注研读" : "PDF Annotations"
        let n4 = isChinese ? "思维导图投影" : "Mind Map Canvas"
        let n5 = isChinese ? "本地持久知识库" : "Local-First Vault"
        let cLabel1 = isChinese ? "结构化整理" : "Organize"
        let cLabel2 = isChinese ? "深度批注" : "Annotate"
        let cLabel3 = isChinese ? "实时同步" : "Sync"
        let docJSON = """
        {
          "schemaVersion": 1,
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
            {
              "id": "layer-page-1",
              "pageID": "page-1",
              "payloadFormat": "pencilKitDrawingV1",
              "revision": 1
            }
          ],
          "nodes": [
            { "id": "n1", "pageID": "page-1", "shape": "rounded", "title": "\(n1)", "x": 420, "y": 170, "width": 250, "height": 74, "fillColorHex": "#E3F2EA", "strokeColorHex": "#1F6E4A", "fillStyle": "solid", "fontFamily": "sans" },
            { "id": "n2", "pageID": "page-1", "shape": "rounded", "title": "\(n2)", "x": 220, "y": 380, "width": 220, "height": 70, "fillColorHex": "#F5EFE1", "strokeColorHex": "#8A6228", "fillStyle": "solid", "fontFamily": "sans" },
            { "id": "n3", "pageID": "page-1", "shape": "rounded", "title": "\(n3)", "x": 620, "y": 380, "width": 220, "height": 70, "fillColorHex": "#E6F0FA", "strokeColorHex": "#265E99", "fillStyle": "solid", "fontFamily": "sans" },
            { "id": "n4", "pageID": "page-1", "shape": "diamond", "title": "\(n4)", "x": 420, "y": 600, "width": 250, "height": 100, "fillColorHex": "#EFE9FA", "strokeColorHex": "#5D3E99", "fillStyle": "solid", "fontFamily": "sans" },
            { "id": "n5", "pageID": "page-1", "shape": "rounded", "title": "\(n5)", "x": 420, "y": 830, "width": 270, "height": 78, "fillColorHex": "#DDF0E6", "strokeColorHex": "#195A3C", "fillStyle": "solid", "fontFamily": "sans" }
          ],
          "connectors": [
            { "id": "c1", "pageID": "page-1", "fromNodeID": "n1", "toNodeID": "n2", "label": "\(cLabel1)", "style": "curved", "fontFamily": "sans" },
            { "id": "c2", "pageID": "page-1", "fromNodeID": "n1", "toNodeID": "n3", "label": "\(cLabel2)", "style": "curved", "fontFamily": "sans" },
            { "id": "c3", "pageID": "page-1", "fromNodeID": "n2", "toNodeID": "n4", "style": "curved", "fontFamily": "sans" },
            { "id": "c4", "pageID": "page-1", "fromNodeID": "n3", "toNodeID": "n4", "style": "curved", "fontFamily": "sans" },
            { "id": "c5", "pageID": "page-1", "fromNodeID": "n4", "toNodeID": "n5", "label": "\(cLabel3)", "style": "curved", "fontFamily": "sans" }
          ],
          "recognizedTextByPage": {}
        }
        """
        let jsonData = Data(docJSON.utf8)
        try jsonData.write(to: notePkg.appendingPathComponent("manifest.json"), options: .atomic)
        try jsonData.write(to: notePkg.appendingPathComponent("document.json"), options: .atomic)
    }

    @MainActor
    func testCaptureAppStoreScreenshots() throws {
        guard let outputDirPath = ProcessInfo.processInfo.environment["LEAFSPAN_CAPTURE_DIR"],
              !outputDirPath.isEmpty else {
            throw XCTSkip("Set LEAFSPAN_CAPTURE_DIR to run App Store screenshot capture.")
        }
        let locale = ProcessInfo.processInfo.environment["LEAFSPAN_CAPTURE_LOCALE"] ?? "en-US"
        let mode = ProcessInfo.processInfo.environment["LEAFSPAN_CAPTURE_MODE"] ?? "light5"
        let isChinese = locale.hasPrefix("zh")

        let outDir = URL(fileURLWithPath: outputDirPath, isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let parentTemp = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafspanPromo-\(UUID().uuidString)", isDirectory: true)
        let promoVault = parentTemp.appendingPathComponent(
            isChinese ? "我的知识库" : "My Knowledge Vault",
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: promoVault, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: parentTemp) }
        try seedPromoVault(in: promoVault, isChinese: isChinese)

        XCUIDevice.shared.orientation = (mode == "landscape_split_only") ? .landscapeLeft : .portrait
        defer { XCUIDevice.shared.orientation = .portrait }

        let mdNameArg = isChinese ? "Leafspan 知识库架构指南.md" : "Leafspan Architecture Guide.md"
        let roadmapFileArg = isChinese ? "产品路线图.md" : "Product Roadmap.md"
        let app = XCUIApplication()
        app.launchArguments += [
            "-LEAFSPAN_UITEST_WORKSPACE", promoVault.path,
            "-LEAFSPAN_UITEST_MINDMAP_FILE", roadmapFileArg,
            "-ApplePersistenceIgnoreState", "YES",
            "-AppleLanguages", isChinese ? "(zh-Hans)" : "(en)",
            "-AppleLocale", isChinese ? "zh_Hans_CN" : "en_US"
        ]
        if mode == "landscape_split_only" {
            app.launchArguments += ["-LEAFSPAN_UITEST_SPLIT_FILE", mdNameArg]
        }
        app.launch()

        let mdName = isChinese ? "Leafspan 知识库架构指南.md" : "Leafspan Architecture Guide.md"
        let pdfName = isChinese ? "本地优先知识管理白皮书.pdf" : "Local-First Knowledge Paper.pdf"
        let handName = isChinese ? "系统架构手绘稿.leafnote" : "System Flow Sketch.leafnote"
        let roadmapName = isChinese ? "产品路线图.md" : "Product Roadmap.md"

        func saveShot(_ filename: String) throws {
            let data = XCUIScreen.main.screenshot().pngRepresentation
            try data.write(to: outDir.appendingPathComponent(filename), options: .atomic)
        }

        let firstItem = libraryItem(app, filename: mdName)
        XCTAssertTrue(firstItem.waitForExistence(timeout: 12), "Promo vault should load in Library")

        if mode == "dark_quick_open" {
            // Capture clean Dark Mode Library Hub (no on-screen keyboard clutter)
            Thread.sleep(forTimeInterval: 1.5)
            try saveShot("06_quick_open_dark_mode.png")
            return
        }

        if mode == "mindmap_only" {
            let roadmapItem = libraryItem(app, filename: roadmapName)
            XCTAssertTrue(roadmapItem.waitForExistence(timeout: 10))
            roadmapItem.tap()
            let backButton = app.buttons["leafspan.host.backToLibrary"]
            XCTAssertTrue(backButton.waitForExistence(timeout: 10))
            Thread.sleep(forTimeInterval: 2.0)
            try saveShot("05_editable_mind_maps_pro.png")
            return
        }

        if mode == "landscape_split_only" {
            XCUIDevice.shared.orientation = .landscapeLeft
            firstItem.tap()
            let backButton = app.buttons["leafspan.host.backToLibrary"]
            XCTAssertTrue(backButton.waitForExistence(timeout: 10))
            Thread.sleep(forTimeInterval: 3.5)
            try saveShot("07_landscape_split_studio.png")
            return
        }

        // 1. Library Workspace (Light)
        Thread.sleep(forTimeInterval: 1.5)
        try saveShot("01_library_workspace.png")

        let backButton = app.buttons["leafspan.host.backToLibrary"]

        // 2. Markdown Editorial Reader + Mermaid + KaTeX
        firstItem.tap()
        XCTAssertTrue(backButton.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 3.5)
        try saveShot("02_markdown_editorial_reader.png")
        backButton.tap()

        // 4. Apple Pencil Handwritten & Flowchart Canvas (.leafnote)
        let handItem = libraryItem(app, filename: handName)
        XCTAssertTrue(handItem.waitForExistence(timeout: 10))
        handItem.tap()
        _ = app.buttons["leafspan.handwritten.shapes"].waitForExistence(timeout: 8)
        Thread.sleep(forTimeInterval: 1.5)
        try saveShot("04_apple_pencil_handwritten.png")
        backButton.tap()

        // 5. Editable Mind Map (Pro) — opens directly in .mindMap presentationMode
        let roadmapItem = libraryItem(app, filename: roadmapName)
        XCTAssertTrue(roadmapItem.waitForExistence(timeout: 10))
        roadmapItem.tap()
        XCTAssertTrue(backButton.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 2.0)
        try saveShot("05_editable_mind_maps_pro.png")
        backButton.tap()

        // 3. PDF Reader + Ink Annotation Studio (shows actual PDF paper cleanly!)
        let pdfItem = libraryItem(app, filename: pdfName)
        XCTAssertTrue(pdfItem.waitForExistence(timeout: 10))
        pdfItem.tap()
        let pdfSearch = app.buttons["leafspan.pdf.search"]
        if !pdfSearch.waitForExistence(timeout: 2) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap()
        }
        let pdfInk = app.buttons["leafspan.pdf.ink"]
        let pdfMore = app.buttons["leafspan.pdf.more"]
        if pdfInk.waitForExistence(timeout: 6) {
            pdfInk.tap()
        } else if pdfMore.waitForExistence(timeout: 4) {
            pdfMore.tap()
            let drawItem = app.buttons.matching(
                NSPredicate(format: "label CONTAINS[cd] %@ OR label CONTAINS[cd] %@", "Draw on PDF", "涂鸦")
            ).firstMatch
            if drawItem.waitForExistence(timeout: 4) {
                drawItem.tap()
            }
        }
        Thread.sleep(forTimeInterval: 1.5)
        try saveShot("03_pdf_study_split.png")
    }

    @MainActor
    func testImagePreviewAnnotationAndUndoJourney() throws {
        let imgBounds = CGRect(x: 0, y: 0, width: 800, height: 600)
        let img = UIGraphicsImageRenderer(bounds: imgBounds).image { ctx in
            UIColor(red: 0.96, green: 0.97, blue: 0.98, alpha: 1.0).setFill()
            ctx.fill(imgBounds)
            UIColor.systemBlue.setStroke()
            let box = UIBezierPath(roundedRect: CGRect(x: 140, y: 140, width: 520, height: 320), cornerRadius: 24)
            box.lineWidth = 6
            box.stroke()
            ("Leafspan Image Preview" as NSString).draw(
                at: CGPoint(x: 240, y: 280),
                withAttributes: [.font: UIFont.boldSystemFont(ofSize: 30), .foregroundColor: UIColor.darkGray]
            )
        }
        let pngData = try XCTUnwrap(img.pngData())
        try pngData.write(to: vaultURL.appendingPathComponent("Sample Diagram.png"), options: .atomic)

        let app = launchApp()
        let imgItem = libraryItem(app, filename: "Sample Diagram.png")
        XCTAssertTrue(imgItem.waitForExistence(timeout: 10), "Seeded image should appear in Library")
        imgItem.tap()

        let annotateBtn = app.buttons["leafspan.imagePreview.annotate"]
        let copyBtn = app.buttons["leafspan.imagePreview.copy"]
        XCTAssertTrue(annotateBtn.waitForExistence(timeout: 8), "Annotate pill button should appear on image preview")
        XCTAssertTrue(copyBtn.exists)
        XCTAssertGreaterThanOrEqual(annotateBtn.frame.height, 44)
        XCTAssertGreaterThanOrEqual(copyBtn.frame.width, 44)
        XCTAssertGreaterThanOrEqual(copyBtn.frame.height, 44)

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("image_preview_view.png"), options: .atomic)
        }

        annotateBtn.tap()

        let penTool = app.buttons["leafspan.imagePreview.ink.tool.0"]
        let markerTool = app.buttons["leafspan.imagePreview.ink.tool.1"]
        let eraserTool = app.buttons["leafspan.imagePreview.ink.tool.2"]
        let redSwatch = app.buttons["leafspan.imagePreview.ink.color.0"]
        let blueSwatch = app.buttons["leafspan.imagePreview.ink.color.2"]
        let fineWidth = app.buttons["leafspan.imagePreview.ink.width.0"]
        let undoBtn = app.buttons["leafspan.imagePreview.ink.undo"]
        let saveBtn = app.buttons["leafspan.imagePreview.ink.save"]
        let cancelBtn = app.buttons["leafspan.imagePreview.ink.cancel"]
        XCTAssertTrue(undoBtn.waitForExistence(timeout: 5))
        XCTAssertTrue(penTool.exists)
        XCTAssertTrue(markerTool.exists)
        XCTAssertTrue(eraserTool.exists)
        XCTAssertTrue(redSwatch.exists)
        XCTAssertTrue(blueSwatch.exists)
        XCTAssertTrue(fineWidth.exists)
        XCTAssertTrue(saveBtn.exists)
        XCTAssertTrue(cancelBtn.exists)
        XCTAssertFalse(undoBtn.isEnabled, "Undo should be disabled before drawing")
        XCTAssertFalse(saveBtn.isEnabled, "Save should be disabled before drawing")

        for control in [penTool, markerTool, eraserTool, redSwatch, blueSwatch, fineWidth, undoBtn, cancelBtn, saveBtn] {
            XCTAssertGreaterThanOrEqual(control.frame.width, 44, "Control \(control.identifier) width must be >= 44pt")
            XCTAssertGreaterThanOrEqual(control.frame.height, 44, "Control \(control.identifier) height must be >= 44pt")
        }

        XCTAssertTrue(penTool.isSelected, "Pen should be selected initially")
        XCTAssertFalse(markerTool.isSelected)
        XCTAssertTrue(redSwatch.isSelected, "Red swatch should be selected initially")
        XCTAssertTrue(fineWidth.isSelected, "Fine stroke should be selected initially")

        blueSwatch.tap()
        XCTAssertTrue(blueSwatch.isSelected)
        XCTAssertFalse(redSwatch.isSelected)

        eraserTool.tap()
        XCTAssertTrue(eraserTool.isSelected)
        XCTAssertFalse(blueSwatch.exists, "Swatches should hide while Eraser is active")
        XCTAssertFalse(fineWidth.exists, "Stroke width tiers should hide while Eraser is active")

        penTool.tap()
        XCTAssertTrue(penTool.isSelected)
        XCTAssertTrue(fineWidth.waitForExistence(timeout: 3))

        let fingerDrawBtn = app.buttons["leafspan.imagePreview.ink.fingerDraw"]
        if fingerDrawBtn.exists {
            XCTAssertGreaterThanOrEqual(fingerDrawBtn.frame.width, 44, "Finger draw toggle width must be >= 44pt")
            XCTAssertGreaterThanOrEqual(fingerDrawBtn.frame.height, 44, "Finger draw toggle height must be >= 44pt")
            if !fingerDrawBtn.isSelected {
                fingerDrawBtn.tap()
                XCTAssertTrue(fingerDrawBtn.isSelected, "Tapping Finger Draw toggle should enable finger drawing on iPad")
            }
        }

        // Draw two strokes across the center of the image
        let s1Start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.42))
        let s1End = app.coordinate(withNormalizedOffset: CGVector(dx: 0.62, dy: 0.42))
        s1Start.press(forDuration: 0.05, thenDragTo: s1End)

        let s2Start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.52))
        let s2End = app.coordinate(withNormalizedOffset: CGVector(dx: 0.62, dy: 0.52))
        s2Start.press(forDuration: 0.05, thenDragTo: s2End)

        XCTAssertTrue(undoBtn.isEnabled, "Undo should be enabled after drawing")
        XCTAssertTrue(saveBtn.isEnabled, "Save should be enabled after drawing")

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("image_preview_annotate.png"), options: .atomic)
        }

        // Undo second stroke -> draw a third stroke -> undo third -> undo first -> back to empty
        undoBtn.tap()
        XCTAssertTrue(undoBtn.isEnabled, "First stroke should still remain after undoing second stroke")

        let s3Start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.60))
        let s3End = app.coordinate(withNormalizedOffset: CGVector(dx: 0.62, dy: 0.60))
        s3Start.press(forDuration: 0.05, thenDragTo: s3End)

        undoBtn.tap()
        XCTAssertTrue(undoBtn.isEnabled)
        undoBtn.tap()
        XCTAssertFalse(undoBtn.isEnabled, "Canvas should return cleanly to empty after undoing all remaining strokes")
        XCTAssertFalse(saveBtn.isEnabled)

        cancelBtn.tap()
        XCTAssertTrue(annotateBtn.waitForExistence(timeout: 5), "Cancelling empty annotation should exit cleanly without discard prompt")

        let backButton = app.buttons["leafspan.host.backToLibrary"]
        XCTAssertTrue(backButton.waitForExistence(timeout: 5))
        backButton.tap()
        XCTAssertTrue(imgItem.waitForExistence(timeout: 8), "Back navigation should return to Library")
    }

    @MainActor
    func testEditorialReaderLinksTableAndDividerLoop() throws {
        let readerMD = """
        # Editorial Reader Check

        See [[Sample Paper.pdf#page=2|Paper Page 2]] and [[Welcome Note|Section [2]]].

        Use `[[Code Example]]` in inline code, and compare ![[Architecture Sketch.leafnote#page-1|Sketch p1]].

        Paragraph before underscore divider.
        ___
        Paragraph after underscore divider.

        | Document | Link & Format |
        | --- | --- |
        | [[Welcome Note|Welcome Link]] | **Verified** with `inline code` |
        """
        try readerMD.write(
            to: vaultURL.appendingPathComponent("Editorial Check.md"),
            atomically: true,
            encoding: .utf8
        )

        let app = XCUIApplication()
        app.launchArguments += [
            "-LEAFSPAN_UITEST_WORKSPACE", vaultURL.path,
            "-leafspan.markdownEditorEngineMode", "classicSource",
            "-ApplePersistenceIgnoreState", "YES"
        ]
        app.launch()

        let checkItem = libraryItem(app, filename: "Editorial Check.md")
        XCTAssertTrue(checkItem.waitForExistence(timeout: 10), "Seeded Editorial Check note should appear in Library")
        checkItem.tap()

        let backButton = app.buttons["leafspan.host.backToLibrary"]
        XCTAssertTrue(backButton.waitForExistence(timeout: 10), "Opening Editorial Check should enter Document Studio")

        let paperLink = app.links["Paper Page 2"]
        XCTAssertTrue(paperLink.waitForExistence(timeout: 8), "WikiLink with #page=2 fragment should render as a clickable link in Read mode")

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("editorial_reader_verified.png"), options: .atomic)
        }

        let observedLinks = app.links.allElementsBoundByIndex.map(\.label)
        XCTAssertTrue(app.links["Section [2]"].waitForExistence(timeout: 4), "Bracketed WikiLink alias should render cleanly; observed links: \(observedLinks)")
        XCTAssertTrue(app.links["Sketch p1"].waitForExistence(timeout: 4), "Inline ![[...]] embed should render as a clickable link; observed links: \(observedLinks)")
        XCTAssertTrue(app.links["Welcome Link"].waitForExistence(timeout: 4), "WikiLink inside table cell should render as a clickable link; observed links: \(observedLinks)")

        // Tap #page=2 WikiLink and confirm it navigates to the PDF reader
        paperLink.tap()
        XCTAssertTrue(app.buttons["leafspan.pdf.search"].waitForExistence(timeout: 8), "Tapping Paper Page 2 WikiLink should open Sample Paper.pdf")

        XCTAssertTrue(backButton.waitForExistence(timeout: 5))
        backButton.tap()
        XCTAssertTrue(checkItem.waitForExistence(timeout: 8), "Back navigation should return cleanly to Library")
    }

    @MainActor
    func testManageTagsUTF16PreservationJourney() throws {
        let utf16URL = vaultURL.appendingPathComponent("UTF16 Tag Note.md")
        let initialMarkdown = "---\r\ntitle: UTF16 Tag Note\r\ntags: [existing-tag, 中文标签]\r\n---\r\n\r\nUTF-16 body content."
        var utf16Payload = Data([0xFF, 0xFE])
        utf16Payload.append(contentsOf: Data(initialMarkdown.utf16.flatMap { codeUnit in
            [UInt8(codeUnit & 0xFF), UInt8((codeUnit >> 8) & 0xFF)]
        }))
        try utf16Payload.write(to: utf16URL, options: .atomic)

        let app = launchApp()
        let noteCard = libraryItem(app, filename: "UTF16 Tag Note.md")
        XCTAssertTrue(noteCard.waitForExistence(timeout: 10), "Seeded UTF-16 note should appear in Library")

        noteCard.press(forDuration: 0.85)
        let manageTagsItem = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[cd] %@ OR label CONTAINS[cd] %@", "Manage Tags", "管理标签")
        ).firstMatch
        XCTAssertTrue(manageTagsItem.waitForExistence(timeout: 5), "Context menu should offer Manage Tags")
        manageTagsItem.tap()

        let existingRemove = app.buttons["leafspan.tagEditor.remove.existing-tag"]
        let zhRemove = app.buttons["leafspan.tagEditor.remove.中文标签"]
        XCTAssertTrue(existingRemove.waitForExistence(timeout: 6), "Tag editor must display existing UTF-16 tags")
        XCTAssertTrue(zhRemove.exists, "Tag editor must display existing CJK UTF-16 tags")

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("tag_editor_utf16.png"), options: .atomic)
        }

        let inputField = app.textFields["leafspan.tagEditor.input"]
        XCTAssertTrue(inputField.waitForExistence(timeout: 4))
        inputField.tap()
        inputField.typeText("added-tag")

        let addButton = app.buttons["leafspan.tagEditor.add"]
        XCTAssertTrue(addButton.waitForExistence(timeout: 3))
        addButton.tap()
        XCTAssertTrue(app.buttons["leafspan.tagEditor.remove.added-tag"].waitForExistence(timeout: 4))

        let saveButton = app.buttons["leafspan.tagEditor.save"]
        XCTAssertTrue(saveButton.waitForExistence(timeout: 3))
        XCTAssertTrue(saveButton.isEnabled)
        saveButton.tap()

        XCTAssertFalse(saveButton.waitForExistence(timeout: 4) && saveButton.isHittable, "Tag editor should dismiss after saving")

        let updatedData = try Data(contentsOf: utf16URL)
        XCTAssertTrue(updatedData.starts(with: [0xFF, 0xFE]), "Saving tags must preserve UTF-16LE encoding")
        let decoded = try XCTUnwrap(String(data: updatedData, encoding: .utf16LittleEndian))
        XCTAssertTrue(decoded.contains("existing-tag"), "Existing ASCII tag must be preserved")
        XCTAssertTrue(decoded.contains("中文标签"), "Existing CJK tag must be preserved")
        XCTAssertTrue(decoded.contains("added-tag"), "Newly added tag must be saved")
    }

    @MainActor
    func testLivePreviewSplitViewPreservesEnginePreferenceAcrossExitAndNavigation() throws {
        try "# Secondary Note\n\nSecond note body."
            .write(to: vaultURL.appendingPathComponent("Secondary Note.md"), atomically: true, encoding: .utf8)

        let app = launchApp()
        let welcomeCard = libraryItem(app, filename: "Welcome Note.md")
        XCTAssertTrue(welcomeCard.waitForExistence(timeout: 10), "Seeded Welcome Note should appear in Library")
        welcomeCard.tap()

        let backButton = app.buttons["leafspan.host.backToLibrary"]
        XCTAssertTrue(backButton.waitForExistence(timeout: 8), "Opening Welcome Note should enter Document Studio")

        let readModePill = app.buttons["leafspan.markdown.mode.read"]
        let editModePill = app.buttons["leafspan.markdown.mode.edit"]
        let switcherButton = app.buttons["leafspan.host.documentSwitcher"]
        XCTAssertTrue(switcherButton.waitForExistence(timeout: 4), "Document switcher should remain visible alongside mode pill")
        XCTAssertTrue(editModePill.waitForExistence(timeout: 6), "Live Preview toolbar pill should show Edit")
        XCTAssertFalse(readModePill.exists, "Live Preview toolbar pill should not show Read")
        XCTAssertFalse(
            backButton.frame.intersects(switcherButton.frame),
            "Back to Library (\(backButton.frame)) must not overlap document switcher (\(switcherButton.frame))"
        )
        XCTAssertFalse(
            switcherButton.frame.intersects(editModePill.frame),
            "Document switcher (\(switcherButton.frame)) must not overlap mode pill (\(editModePill.frame))"
        )

        let docMenu = app.buttons["Document"]
        XCTAssertTrue(docMenu.waitForExistence(timeout: 5))
        XCTAssertFalse(
            switcherButton.frame.intersects(docMenu.frame),
            "Document switcher (\(switcherButton.frame)) must not overlap Document menu (\(docMenu.frame))"
        )
        docMenu.tap()

        let splitButton = app.buttons["Split View"]
        XCTAssertTrue(splitButton.waitForExistence(timeout: 5), "Document menu should offer Split View")
        splitButton.tap()

        let splitReaderHeading = app.staticTexts["Welcome Note"]
        XCTAssertTrue(splitReaderHeading.waitForExistence(timeout: 6), "Split View should display rendered Markdown reader")
        XCTAssertFalse(readModePill.exists, "Entering Split View must not corrupt global preference to Classic Source")

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("live_preview_split_view.png"), options: .atomic)
        }

        // Exit Split View via the top mode pill (the old bug left Live Preview permanently stuck in Classic Source).
        editModePill.tap()
        XCTAssertFalse(readModePill.exists, "Exiting Split View via Edit pill must keep Live Preview active")

        // Navigate back to Library and open a second note to verify global preference remained Live Preview.
        backButton.tap()
        let secondaryCard = libraryItem(app, filename: "Secondary Note.md")
        XCTAssertTrue(secondaryCard.waitForExistence(timeout: 8))
        secondaryCard.tap()

        XCTAssertTrue(editModePill.waitForExistence(timeout: 6))
        XCTAssertFalse(readModePill.exists, "Subsequent notes must still open in Live Preview after Split View")
    }

    @MainActor
    func testLivePreviewEditorAllowsMarginScrollingAndClearsBottomBar() throws {
        let fillerLines = (1...48).map { "Paragraph \($0) — testing full-width margin scroll behavior on iPadOS." }.joined(separator: "\n\n")
        let plainLongMarkdown = "# Margin Scroll Test\n\n\(fillerLines)\n\nTAIL_END_MARKER\n"
        try plainLongMarkdown.write(
            to: vaultURL.appendingPathComponent("Long Margin Note.md"),
            atomically: true,
            encoding: .utf8
        )

        let segmentedMarkdown = """
        ---
        tags: [layout, scroll]
        ---
        # Segmented Margin Test

        | Column A | Column B |
        | --- | --- |
        | Alpha | Beta |

        \(fillerLines)

        SEGMENTED_END_MARKER
        """
        try segmentedMarkdown.write(
            to: vaultURL.appendingPathComponent("Segmented Margin Note.md"),
            atomically: true,
            encoding: .utf8
        )

        XCUIDevice.shared.orientation = .landscapeLeft
        let app = launchApp()

        let longCard = libraryItem(app, filename: "Long Margin Note.md")
        XCTAssertTrue(longCard.waitForExistence(timeout: 10))
        longCard.tap()

        let backButton = app.buttons["leafspan.host.backToLibrary"]
        XCTAssertTrue(backButton.waitForExistence(timeout: 8))

        let editor = app.textViews["Markdown Editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 6))
        let windowFrame = app.windows.firstMatch.frame
        XCTAssertGreaterThanOrEqual(
            editor.frame.width,
            windowFrame.width - 4,
            "Live Markdown UITextView must span full viewport width so left/right margins scroll"
        )

        let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"]
        func captureShot(_ name: String) throws {
            guard let shotDir, !shotDir.isEmpty else { return }
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent(name), options: .atomic)
        }

        try captureShot("plain_margin_before.png")
        let leftStart = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 40, dy: windowFrame.height * 0.72))
        let leftEnd = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 40, dy: windowFrame.height * 0.20))
        leftStart.press(forDuration: 0.05, thenDragTo: leftEnd)
        try captureShot("plain_margin_after_left_drag.png")

        backButton.tap()
        let segmentedCard = libraryItem(app, filename: "Segmented Margin Note.md")
        XCTAssertTrue(segmentedCard.waitForExistence(timeout: 8))
        segmentedCard.tap()

        let copyBlockButton = app.buttons["leafspan.liveRichBlock.copy"].firstMatch
        XCTAssertTrue(copyBlockButton.waitForExistence(timeout: 6), "Segmented editor should render inline code block card")
        XCTAssertTrue(copyBlockButton.isHittable, "Inline code block card should be visible before scrolling")
        let initialCodeMinY = copyBlockButton.frame.minY
        try captureShot("segmented_margin_before.png")

        for _ in 0..<3 {
            let rightStart = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: windowFrame.width - 40, dy: windowFrame.height * 0.72))
            let rightEnd = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: windowFrame.width - 40, dy: windowFrame.height * 0.20))
            rightStart.press(forDuration: 0.05, thenDragTo: rightEnd)
        }
        try captureShot("segmented_margin_after_right_drag.png")

        XCTAssertTrue(
            !copyBlockButton.exists || !copyBlockButton.isHittable || copyBlockButton.frame.minY < initialCodeMinY - 250,
            "Dragging vertically in the right margin must scroll the segmented Live Markdown editor past the inline code block"
        )
    }

    @MainActor
    func testHandwrittenManifestDocumentInfoDisplaysPagesShapesAndOCR() throws {
        let notePkg = vaultURL.appendingPathComponent("Manifest Sketch.leafnote", isDirectory: true)
        try FileManager.default.createDirectory(at: notePkg, withIntermediateDirectories: true)
        let manifestJSON = """
        {
          "schemaVersion": 1,
          "canvasMode": "paged",
          "paperPreset": "a4",
          "orientation": "portrait",
          "pages": [
            { "id": "page-1", "coordinateSpace": { "canvasSize": { "width": 840, "height": 1188 } } },
            { "id": "page-2", "coordinateSpace": { "canvasSize": { "width": 840, "height": 1188 } } }
          ],
          "layers": [
            { "id": "layer-page-1", "pageID": "page-1", "payloadFormat": "pencilKitDrawingV1", "revision": 1 }
          ],
          "nodes": [
            { "id": "n1", "pageID": "page-1", "shape": "rounded", "title": "Idea", "x": 120, "y": 140, "width": 160, "height": 64 }
          ],
          "connectors": [],
          "recognizedTextByPage": { "page-1": "Handwritten outline note" }
        }
        """
        try Data(manifestJSON.utf8).write(to: notePkg.appendingPathComponent("manifest.json"), options: .atomic)

        let app = launchApp()
        let sketchCard = libraryItem(app, filename: "Manifest Sketch.leafnote")
        XCTAssertTrue(sketchCard.waitForExistence(timeout: 10), "Seeded .leafnote with manifest.json should appear in Library")
        sketchCard.tap()

        let backButton = app.buttons["leafspan.host.backToLibrary"]
        XCTAssertTrue(backButton.waitForExistence(timeout: 8), "Opening .leafnote should enter Document Studio")

        let docMenu = app.buttons["Document"]
        XCTAssertTrue(docMenu.waitForExistence(timeout: 5))
        docMenu.tap()

        let docInfoButton = app.buttons["Document Info"]
        XCTAssertTrue(docInfoButton.waitForExistence(timeout: 5))
        docInfoButton.tap()

        XCTAssertTrue(app.staticTexts["Pages"].waitForExistence(timeout: 6), "Document Info should show Pages for manifest.json .leafnote")
        XCTAssertTrue(app.staticTexts["2"].waitForExistence(timeout: 4), "Document Info should show 2 pages")
        XCTAssertTrue(app.staticTexts["Shapes"].waitForExistence(timeout: 4), "Document Info should show Shapes")
        XCTAssertTrue(app.staticTexts["1"].waitForExistence(timeout: 4), "Document Info should show 1 shape")
        XCTAssertTrue(app.staticTexts["Handwriting OCR"].waitForExistence(timeout: 4), "Document Info should show Handwriting OCR")
        XCTAssertTrue(app.staticTexts["Indexed"].waitForExistence(timeout: 4), "Document Info should show Indexed OCR status")

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("handwritten_doc_info.png"), options: .atomic)
        }

        let doneButton = app.buttons["Done"]
        XCTAssertTrue(doneButton.waitForExistence(timeout: 4))
        doneButton.tap()

        XCTAssertTrue(backButton.waitForExistence(timeout: 5))
        backButton.tap()
    }

    @MainActor
    func testCompactPDFStudyNoteDrawerDoesNotOverlapActionPill() throws {
        let app = launchApp()
        let pdfCard = libraryItem(app, filename: "Sample Paper.pdf")
        XCTAssertTrue(pdfCard.waitForExistence(timeout: 10))
        pdfCard.tap()

        let pdfSearch = app.buttons["leafspan.pdf.search"]
        if !pdfSearch.waitForExistence(timeout: 2) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap()
        }
        XCTAssertTrue(pdfSearch.waitForExistence(timeout: 8))

        let pdfMore = app.buttons["leafspan.pdf.more"]
        let pdfInk = app.buttons["leafspan.pdf.ink"]
        let backButton = app.buttons["leafspan.host.backToLibrary"]

        if pdfMore.exists && !pdfInk.exists {
            pdfMore.tap()
            let newStudyNote = app.buttons.matching(
                NSPredicate(format: "label CONTAINS[cd] %@ OR label CONTAINS[cd] %@", "New Study Note", "新建研读笔记")
            ).firstMatch
            XCTAssertTrue(newStudyNote.waitForExistence(timeout: 4))
            newStudyNote.tap()

            let drawerDone = app.buttons["leafspan.companion.drawer.done"]
            XCTAssertTrue(drawerDone.waitForExistence(timeout: 8), "Compact study note should present companion drawer")
            if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
                let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
                try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
                try XCUIScreen.main.screenshot().pngRepresentation
                    .write(to: dirURL.appendingPathComponent("compact_study_note_sheet.png"), options: .atomic)
            }
            drawerDone.tap()

            if !pdfMore.waitForExistence(timeout: 2) {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap()
            }
            XCTAssertTrue(pdfMore.waitForExistence(timeout: 5))
            let drawerButton = app.buttons["leafspan.companion.openDrawer"]
            XCTAssertTrue(drawerButton.waitForExistence(timeout: 5))
            XCTAssertTrue(pdfMore.isHittable, "PDF More button must remain hittable above companion drawer")
            XCTAssertTrue(drawerButton.isHittable, "Companion drawer button must remain hittable")
            XCTAssertFalse(
                pdfMore.frame.intersects(drawerButton.frame),
                "PDF action pill More button (\(pdfMore.frame)) must not overlap companion drawer (\(drawerButton.frame))"
            )
            XCTAssertFalse(
                pdfSearch.frame.intersects(drawerButton.frame),
                "PDF action pill Search button (\(pdfSearch.frame)) must not overlap companion drawer (\(drawerButton.frame))"
            )

            if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
                let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
                try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
                try XCUIScreen.main.screenshot().pngRepresentation
                    .write(to: dirURL.appendingPathComponent("compact_pdf_with_drawer_pill.png"), options: .atomic)
            }

            drawerButton.tap()
            XCTAssertTrue(drawerDone.waitForExistence(timeout: 5))
            drawerDone.tap()
        }

        if !backButton.exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap()
        }
        XCTAssertTrue(backButton.waitForExistence(timeout: 5))
        backButton.tap()
        XCTAssertTrue(libraryItem(app, filename: "Sample Paper.pdf").waitForExistence(timeout: 8))
    }

    @MainActor
    func testPDFStudyNoteSideBySideFocusAndSearchLoop() throws {
        let app = launchApp()
        let pdfCard = libraryItem(app, filename: "Sample Paper.pdf")
        XCTAssertTrue(pdfCard.waitForExistence(timeout: 10))
        pdfCard.tap()

        let pdfStudyNote = app.buttons["leafspan.pdf.studyNote"]
        guard pdfStudyNote.waitForExistence(timeout: 5) else {
            // Compact layout uses the More menu instead of the regular Study Note pill.
            return
        }

        pdfStudyNote.tap()
        let welcomeOption = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[cd] %@", "Welcome Note")
        ).firstMatch
        XCTAssertTrue(welcomeOption.waitForExistence(timeout: 5))
        welcomeOption.tap()

        let studyNoteTitle = app.staticTexts["Welcome Note"]
        XCTAssertTrue(studyNoteTitle.waitForExistence(timeout: 6))

        let nextPage = app.buttons.matching(
            NSPredicate(format: "label == %@ OR label == %@", "Next Page", "下一页")
        ).firstMatch
        XCTAssertTrue(nextPage.waitForExistence(timeout: 5))
        nextPage.tap()

        let pdfSearch = app.buttons["leafspan.pdf.search"]
        XCTAssertTrue(pdfSearch.waitForExistence(timeout: 5))
        pdfSearch.tap()

        let searchField = app.textFields["leafspan.pdf.search.field"]
        XCTAssertTrue(searchField.waitForExistence(timeout: 5))

        // Dismiss the search popover by tapping the PDF area, then verify both panes remain active/clean.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.25)).tap()
        XCTAssertTrue(app.staticTexts["2 / 2"].waitForExistence(timeout: 5))

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("ipad_pdf_study_note_split.png"), options: .atomic)
        }

        let backButton = app.buttons["leafspan.host.backToLibrary"]
        XCTAssertTrue(backButton.waitForExistence(timeout: 5))
        backButton.tap()
        XCTAssertTrue(libraryItem(app, filename: "Sample Paper.pdf").waitForExistence(timeout: 8))
    }

    @MainActor
    func testLivePreviewEmbeddedSketchOpenAndSplitJourney() throws {
        try "# Sketch Host\n\n![[Architecture Sketch.leafnote]]\n"
            .write(to: vaultURL.appendingPathComponent("Sketch Host.md"), atomically: true, encoding: .utf8)

        let app = launchApp()
        let hostCard = libraryItem(app, filename: "Sketch Host.md")
        XCTAssertTrue(hostCard.waitForExistence(timeout: 10), "Seeded Sketch Host.md should appear in Library")
        hostCard.tap()

        let splitBtn = app.buttons["leafspan.editorial.sketchCard.split"]
        let openBtn = app.buttons["leafspan.editorial.sketchCard.open"]
        guard splitBtn.waitForExistence(timeout: 8) else {
            // Compact layout uses single-text-view Live Preview rather than segmented rich-block cards.
            let backButton = app.buttons["leafspan.host.backToLibrary"]
            if backButton.waitForExistence(timeout: 3) { backButton.tap() }
            return
        }
        XCTAssertTrue(openBtn.waitForExistence(timeout: 4), "Live Preview embedded sketch card must show Open button")
        XCTAssertTrue(splitBtn.isHittable)
        XCTAssertTrue(openBtn.isHittable)

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("live_preview_leafnote_card.png"), options: .atomic)
        }

        splitBtn.tap()
        let shapesBtn = app.buttons["leafspan.handwritten.shapes"]
        XCTAssertTrue(shapesBtn.waitForExistence(timeout: 8), "Split Edit must open Architecture Sketch side-by-side")
        let closeCompanionBtn = app.buttons.matching(
            NSPredicate(format: "label == %@ OR label == %@", "Close Companion", "关闭分栏")
        ).firstMatch
        XCTAssertTrue(closeCompanionBtn.waitForExistence(timeout: 4))

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("live_preview_leafnote_split.png"), options: .atomic)
        }

        closeCompanionBtn.tap()
        XCTAssertTrue(openBtn.waitForExistence(timeout: 5))
        openBtn.tap()
        XCTAssertTrue(shapesBtn.waitForExistence(timeout: 8), "Open must navigate to Architecture Sketch as primary document")

        let backButton = app.buttons["leafspan.host.backToLibrary"]
        XCTAssertTrue(backButton.waitForExistence(timeout: 5))
        backButton.tap()
        XCTAssertTrue(libraryItem(app, filename: "Sketch Host.md").waitForExistence(timeout: 8))
    }

    @MainActor
    func testCompactMultiTabPDFHidesTabStripInImmersiveChromeWithoutOverlappingBackButton() throws {
        let app = launchApp()

        // 1. Open Welcome Note first so openTabs will have >= 2 tabs when opening Sample Paper.pdf
        let welcomeItem = libraryItem(app, filename: "Welcome Note.md")
        XCTAssertTrue(welcomeItem.waitForExistence(timeout: 10), "Seeded Welcome Note should appear in Library")
        welcomeItem.tap()

        let backButton = app.buttons["leafspan.host.backToLibrary"]
        XCTAssertTrue(backButton.waitForExistence(timeout: 8))
        backButton.tap()

        // 2. Open Sample Paper.pdf (now openTabs.count >= 2)
        let pdfItem = libraryItem(app, filename: "Sample Paper.pdf")
        XCTAssertTrue(pdfItem.waitForExistence(timeout: 8))
        pdfItem.tap()

        XCTAssertTrue(backButton.waitForExistence(timeout: 8))
        XCTAssertTrue(backButton.isHittable, "Floating back button must be hittable in compact PDF immersive mode")
        XCTAssertGreaterThanOrEqual(backButton.frame.width, 44.0, "Floating back button width must meet 44pt target")
        XCTAssertGreaterThanOrEqual(backButton.frame.height, 44.0, "Floating back button height must meet 44pt target")

        let tabClosePredicate = NSPredicate(format: "identifier BEGINSWITH %@", "leafspan.document.tab.close.")
        let anyTabClose = app.buttons.matching(tabClosePredicate).firstMatch
        XCTAssertFalse(
            anyTabClose.exists && anyTabClose.isHittable,
            "Open tabs strip must stay hidden during compact PDF immersive mode so it does not overlap the floating Back button"
        )

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("compact_multitab_pdf_immersive.png"), options: .atomic)
        }

        // 3. Tap PDF center to reveal HUD + nav bar + open tabs strip
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap()
        let pdfSearch = app.buttons["leafspan.pdf.search"]
        XCTAssertTrue(pdfSearch.waitForExistence(timeout: 6), "Tapping PDF should reveal compact PDF action pill")
        XCTAssertTrue(anyTabClose.waitForExistence(timeout: 6), "Revealing compact PDF chrome should show open tabs strip")
        XCTAssertTrue(backButton.waitForExistence(timeout: 6))
        XCTAssertFalse(
            backButton.frame.intersects(anyTabClose.frame),
            "Revealed Back button (\(backButton.frame)) must not overlap open tab strip (\(anyTabClose.frame))"
        )
        XCTAssertGreaterThanOrEqual(anyTabClose.frame.width, 44.0, "Open tab close button width must meet 44pt target")
        XCTAssertGreaterThanOrEqual(anyTabClose.frame.height, 44.0, "Open tab close button height must meet 44pt target")

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("compact_multitab_pdf_hud_revealed.png"), options: .atomic)
        }

        // 4. Switch tab back to Welcome Note and return to Library
        let welcomeTab = app.buttons["leafspan.document.tab.select.Welcome Note.md"]
        let pdfTab = app.buttons["leafspan.document.tab.select.Sample Paper.pdf"]
        XCTAssertTrue(welcomeTab.waitForExistence(timeout: 4))
        XCTAssertTrue(pdfTab.waitForExistence(timeout: 4))
        XCTAssertGreaterThanOrEqual(welcomeTab.frame.height, 44.0, "Open tab chip height must meet 44pt target")
        XCTAssertTrue(pdfTab.isSelected, "Active PDF tab chip must report selected state")
        XCTAssertFalse(welcomeTab.isSelected, "Inactive Welcome Note tab chip must not report selected state")
        welcomeTab.tap()
        XCTAssertTrue(backButton.waitForExistence(timeout: 6))
        backButton.tap()
        XCTAssertTrue(libraryItem(app, filename: "Sample Paper.pdf").waitForExistence(timeout: 8))
    }

    @MainActor
    func testCompactDocumentSwitcherQuickOpenAndDocumentInfoJourney() throws {
        let app = launchApp()

        let welcomeItem = libraryItem(app, filename: "Welcome Note.md")
        XCTAssertTrue(welcomeItem.waitForExistence(timeout: 10), "Seeded Welcome Note should appear in Library")
        welcomeItem.tap()

        let switcherButton = app.buttons["leafspan.host.documentSwitcher"]
        XCTAssertTrue(switcherButton.waitForExistence(timeout: 8))
        XCTAssertGreaterThanOrEqual(switcherButton.frame.width, 43.5, "Document switcher toolbar pill width must meet 44pt target")
        XCTAssertGreaterThanOrEqual(switcherButton.frame.height, 43.5, "Document switcher toolbar pill height must meet 44pt target")
        switcherButton.tap()

        let switcherDone = app.buttons["leafspan.documentSwitcher.done"]
        let quickOpenButton = app.buttons["leafspan.documentSwitcher.quickOpen"]
        let docInfoButton = app.buttons["leafspan.documentSwitcher.documentInfo"]
        XCTAssertTrue(switcherDone.waitForExistence(timeout: 5), "Compact Document Switcher sheet should appear")
        XCTAssertTrue(quickOpenButton.waitForExistence(timeout: 5))
        XCTAssertTrue(docInfoButton.waitForExistence(timeout: 5))
        // Note: iOS .medium sheet detent scales the sheet card by ~0.96x in screen coordinates (44pt -> 42.25pt).
        XCTAssertGreaterThanOrEqual(quickOpenButton.frame.height, 42.0, "Document Switcher Quick Open button must meet 44pt layout target")
        XCTAssertGreaterThanOrEqual(docInfoButton.frame.height, 42.0, "Document Switcher Document Info button must meet 44pt layout target")

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("compact_document_switcher_sheet.png"), options: .atomic)
        }

        // 1. Document Switcher -> Quick Open must present Quick Open sheet cleanly after dismissing
        quickOpenButton.tap()
        let quickOpenSearch = app.textFields["leafspan.quickOpen.searchField"]
        XCTAssertTrue(quickOpenSearch.waitForExistence(timeout: 8), "Quick Open sheet must present after Document Switcher dismisses")

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("compact_switcher_followup_quickopen.png"), options: .atomic)
        }

        let quickOpenClose = app.buttons["leafspan.quickOpen.close"]
        XCTAssertTrue(quickOpenClose.waitForExistence(timeout: 5))
        quickOpenClose.tap()

        // 2. Document Switcher -> Document Info must present Inspector sheet cleanly after dismissing
        XCTAssertTrue(switcherButton.waitForExistence(timeout: 8))
        switcherButton.tap()
        XCTAssertTrue(docInfoButton.waitForExistence(timeout: 5))
        docInfoButton.tap()

        let docInfoDone = app.buttons["leafspan.docInfo.done"]
        XCTAssertTrue(docInfoDone.waitForExistence(timeout: 8), "Document Info sheet must present after Document Switcher dismisses")

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("compact_switcher_followup_docinfo.png"), options: .atomic)
        }

        docInfoDone.tap()

        // 3. Reopen and dismiss via Done without triggering stale follow-ups, then return to Library
        XCTAssertTrue(switcherButton.waitForExistence(timeout: 6))
        switcherButton.tap()
        XCTAssertTrue(switcherDone.waitForExistence(timeout: 5))
        switcherDone.tap()

        let backButton = app.buttons["leafspan.host.backToLibrary"]
        XCTAssertTrue(backButton.waitForExistence(timeout: 6))
        backButton.tap()
        XCTAssertTrue(libraryItem(app, filename: "Welcome Note.md").waitForExistence(timeout: 8))
    }

    @MainActor
    func testPDFNewStudyNoteOpensSplitWhenPreexistingNotePresent() throws {
        try "# Existing Stem Note\n\nAlready in folder."
            .write(to: vaultURL.appendingPathComponent("Sample Paper.md"), atomically: true, encoding: .utf8)

        let app = launchApp()
        let pdfCard = libraryItem(app, filename: "Sample Paper.pdf")
        XCTAssertTrue(pdfCard.waitForExistence(timeout: 10))
        pdfCard.tap()

        let pdfSearch = app.buttons["leafspan.pdf.search"]
        if !pdfSearch.waitForExistence(timeout: 2) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap()
        }
        XCTAssertTrue(pdfSearch.waitForExistence(timeout: 8))

        let studyNoteMenuButton = app.buttons["leafspan.pdf.studyNote"]
        let moreMenuButton = app.buttons["leafspan.pdf.more"]
        if studyNoteMenuButton.exists {
            studyNoteMenuButton.press(forDuration: 0.6)
        } else {
            XCTAssertTrue(moreMenuButton.waitForExistence(timeout: 4))
            moreMenuButton.tap()
        }

        let newStudyNoteItem = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[cd] %@ OR label CONTAINS[cd] %@", "New Study Note", "新建学习笔记")
        ).firstMatch
        XCTAssertTrue(newStudyNoteItem.waitForExistence(timeout: 5))
        newStudyNoteItem.tap()

        let expectedHeader = app.staticTexts["Sample Paper - Notes"]
        XCTAssertTrue(expectedHeader.waitForExistence(timeout: 8), "New Study Note should create and open Sample Paper - Notes.md in split view")

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("pdf_new_study_note_split.png"), options: .atomic)
        }

        let backButton = app.buttons["leafspan.host.backToLibrary"]
        XCTAssertTrue(backButton.waitForExistence(timeout: 6))
        backButton.tap()
        XCTAssertTrue(libraryItem(app, filename: "Sample Paper.pdf").waitForExistence(timeout: 8))
    }

    @MainActor
    func testPDFProjectToMindMapOpensMindMapCanvasInSplitView() throws {
        let app = launchApp()
        let pdfCard = libraryItem(app, filename: "Sample Paper.pdf")
        XCTAssertTrue(pdfCard.waitForExistence(timeout: 10))
        pdfCard.tap()

        let pdfSearch = app.buttons["leafspan.pdf.search"]
        if !pdfSearch.waitForExistence(timeout: 2) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap()
        }
        XCTAssertTrue(pdfSearch.waitForExistence(timeout: 8))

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
        let cancelButton = app.buttons["leafspan.pdf.projectMindMap.cancel"]
        XCTAssertTrue(createButton.waitForExistence(timeout: 5), "Projection options sheet should present Create Mind Map button")
        XCTAssertTrue(cancelButton.exists, "Projection options sheet should present Cancel button")

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("pdf_project_to_mindmap_sheet.png"), options: .atomic)
        }

        // Verify Cancel dismisses cleanly without opening a Mind Map, then reopen and confirm.
        cancelButton.tap()
        XCTAssertFalse(createButton.waitForExistence(timeout: 1))

        if studyNoteMenuButton.exists {
            studyNoteMenuButton.press(forDuration: 0.6)
        } else {
            XCTAssertTrue(moreMenuButton.waitForExistence(timeout: 4))
            moreMenuButton.tap()
        }
        XCTAssertTrue(projectItem.waitForExistence(timeout: 5))
        projectItem.tap()
        XCTAssertTrue(createButton.waitForExistence(timeout: 5))
        createButton.tap()

        let fitCanvas = app.buttons["leafspan.mindmap.canvas.fit"]
        let compactPicker = app.descendants(matching: .any)["leafspan.mindmap.compactModePicker"]
        let openedMindMap = fitCanvas.waitForExistence(timeout: 10) || compactPicker.waitForExistence(timeout: 2)
        XCTAssertTrue(openedMindMap, "Project to Mind Map should open the generated Mind Map directly in Mind Map view")

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("pdf_project_to_mindmap_split.png"), options: .atomic)
        }

        let backButton = app.buttons["leafspan.host.backToLibrary"]
        XCTAssertTrue(backButton.waitForExistence(timeout: 6))
        backButton.tap()
        XCTAssertTrue(libraryItem(app, filename: "Sample Paper.pdf").waitForExistence(timeout: 8))
    }

    @MainActor
    func testPDFCompactHighlightsAndNoteEditorJourney() throws {
        // Seed a highlight with note on Sample Paper.pdf so Highlights has an editable row.
        let pdfURL = vaultURL.appendingPathComponent("Sample Paper.pdf")
        let pdfDoc = try XCTUnwrap(PDFDocument(url: pdfURL))
        let page = try XCTUnwrap(pdfDoc.page(at: 0))
        let highlight = PDFAnnotation(
            bounds: CGRect(x: 64, y: 660, width: 220, height: 24),
            forType: .highlight,
            withProperties: nil
        )
        highlight.color = UIColor.systemYellow.withAlphaComponent(0.45)
        highlight.contents = "Initial highlight note"
        page.addAnnotation(highlight)
        XCTAssertTrue(pdfDoc.write(to: pdfURL))

        let app = launchApp()
        let pdfCard = libraryItem(app, filename: "Sample Paper.pdf")
        XCTAssertTrue(pdfCard.waitForExistence(timeout: 10))
        pdfCard.tap()

        let pdfSearch = app.buttons["leafspan.pdf.search"]
        if !pdfSearch.waitForExistence(timeout: 2) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap()
        }
        XCTAssertTrue(pdfSearch.waitForExistence(timeout: 8))

        // Open Highlights from the compact More menu (avoiding double sheet+popover presentation).
        let moreMenu = app.buttons["leafspan.pdf.more"]
        let highlightButton = app.buttons["leafspan.pdf.highlight"]
        if moreMenu.waitForExistence(timeout: 2) {
            moreMenu.tap()
            let highlightsMenuItem = app.buttons.matching(
                NSPredicate(format: "label CONTAINS[cd] %@ OR label CONTAINS[cd] %@", "Highlights", "高亮")
            ).firstMatch
            XCTAssertTrue(highlightsMenuItem.waitForExistence(timeout: 5))
            highlightsMenuItem.tap()
        } else {
            highlightButton.press(forDuration: 0.6)
            let highlightsMenuItem = app.buttons.matching(
                NSPredicate(format: "label CONTAINS[cd] %@ OR label CONTAINS[cd] %@", "Highlights", "高亮")
            ).firstMatch
            XCTAssertTrue(highlightsMenuItem.waitForExistence(timeout: 5))
            highlightsMenuItem.tap()
        }

        let editNoteButton = app.buttons["leafspan.pdf.highlights.editNote"].firstMatch
        XCTAssertTrue(editNoteButton.waitForExistence(timeout: 8), "Highlights sheet should present cleanly and show Edit Note")
        let quoteButton = app.buttons["leafspan.pdf.highlights.quoteToNote"].firstMatch
        let deleteButton = app.buttons["leafspan.pdf.highlights.delete"].firstMatch
        XCTAssertTrue(quoteButton.waitForExistence(timeout: 5))
        XCTAssertTrue(deleteButton.waitForExistence(timeout: 5))
        // iOS .medium sheet detent scales sheet content slightly (~386/402), so a 44pt target measures ~42.25pt on screen
        for actionButton in [editNoteButton, quoteButton, deleteButton] {
            XCTAssertGreaterThanOrEqual(actionButton.frame.width, 42.0, "Highlight action button must meet 44pt width target")
            XCTAssertGreaterThanOrEqual(actionButton.frame.height, 42.0, "Highlight action button must meet 44pt height target")
        }
        XCTAssertFalse(editNoteButton.frame.intersects(quoteButton.frame), "Edit Note and Quote to Note must not overlap")
        XCTAssertFalse(quoteButton.frame.intersects(deleteButton.frame), "Quote to Note and Delete must not overlap")

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("compact_pdf_highlights_sheet.png"), options: .atomic)
        }

        // Tapping Edit Note must dismiss Highlights and then present the Note Editor sheet cleanly.
        editNoteButton.tap()

        let noteEditorText = app.textViews["leafspan.pdf.noteEditor.text"]
        XCTAssertTrue(noteEditorText.waitForExistence(timeout: 8), "PDF Note Editor sheet must present after Highlights dismisses")

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("compact_pdf_note_editor_sheet.png"), options: .atomic)
        }

        let saveButton = app.buttons["leafspan.pdf.noteEditor.save"]
        XCTAssertTrue(saveButton.waitForExistence(timeout: 5))
        saveButton.tap()

        // Verify returning cleanly to the PDF and back to Library.
        if !pdfSearch.waitForExistence(timeout: 3) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap()
        }
        XCTAssertTrue(pdfSearch.waitForExistence(timeout: 6))

        let backButton = app.buttons["leafspan.host.backToLibrary"]
        if !backButton.waitForExistence(timeout: 2) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap()
        }
        XCTAssertTrue(backButton.waitForExistence(timeout: 6))
        backButton.tap()
        XCTAssertTrue(libraryItem(app, filename: "Sample Paper.pdf").waitForExistence(timeout: 8))
    }

    @MainActor
    func testHandwrittenClearPageAndDeletePageConfirmationJourneys() throws {
        let app = launchApp()
        let handCard = libraryItem(app, filename: "Architecture Sketch.leafnote")
        XCTAssertTrue(handCard.waitForExistence(timeout: 10))
        handCard.tap()

        let shapesMenu = app.buttons["leafspan.handwritten.shapes"]
        let selectShapes = app.buttons["leafspan.handwritten.selectShapes"]
        let penTool = app.buttons["leafspan.handwritten.tool.pen"]
        let highlighterTool = app.buttons["leafspan.handwritten.tool.highlighter"]
        let eraserTool = app.buttons["leafspan.handwritten.tool.eraser"]
        let lassoTool = app.buttons["leafspan.handwritten.tool.lasso"]
        let shareButton = app.buttons["leafspan.handwritten.share"]
        let undoButton = app.buttons["leafspan.handwritten.undo"]
        let prevPageButton = app.buttons["leafspan.handwritten.prevPage"]
        let nextPageButton = app.buttons["leafspan.handwritten.nextPage"]
        let addPageButton = app.buttons["leafspan.handwritten.addPage"]
        let pagesButton = app.buttons["leafspan.handwritten.pages"]
        XCTAssertTrue(shapesMenu.waitForExistence(timeout: 8))
        XCTAssertTrue(selectShapes.waitForExistence(timeout: 4))
        XCTAssertTrue(penTool.waitForExistence(timeout: 4))
        XCTAssertTrue(highlighterTool.exists)
        XCTAssertTrue(eraserTool.exists)
        XCTAssertTrue(lassoTool.exists)
        XCTAssertTrue(shareButton.waitForExistence(timeout: 4))
        XCTAssertTrue(pagesButton.waitForExistence(timeout: 4))
        XCTAssertTrue(prevPageButton.exists)
        XCTAssertTrue(nextPageButton.exists)

        for (name, control) in [
            ("Pen", penTool),
            ("Highlighter", highlighterTool),
            ("Eraser", eraserTool),
            ("Lasso", lassoTool),
            ("Select Shapes", selectShapes),
            ("Shapes", shapesMenu),
            ("Undo", undoButton),
            ("Previous Page", prevPageButton),
            ("Pages", pagesButton),
            ("Next Page", nextPageButton),
            ("Add Page", addPageButton),
            ("Share", shareButton),
        ] {
            XCTAssertGreaterThanOrEqual(control.frame.width, 43.5, "\(name) must meet 44pt width target")
            XCTAssertGreaterThanOrEqual(control.frame.height, 43.5, "\(name) must meet 44pt height target")
        }
        XCTAssertFalse(penTool.frame.intersects(highlighterTool.frame), "Tool buttons must not overlap")
        XCTAssertFalse(selectShapes.frame.intersects(shapesMenu.frame), "Select Shapes and Shapes must not overlap")
        XCTAssertFalse(pagesButton.frame.intersects(nextPageButton.frame), "Pages and Next Page must not overlap")
        let windowFrame = app.windows.firstMatch.frame
        XCTAssertGreaterThanOrEqual(penTool.frame.minX, 0, "Top dock leading edge must stay inside viewport")
        XCTAssertLessThanOrEqual(shareButton.frame.maxX, windowFrame.maxX + 1, "Bottom dock trailing edge must not clip viewport")

        XCTAssertTrue(penTool.isSelected, "Pen tool should start selected")
        XCTAssertFalse(eraserTool.isSelected)
        eraserTool.tap()
        XCTAssertTrue(eraserTool.isSelected, "Tapping Eraser must update selected trait")
        XCTAssertFalse(penTool.isSelected)
        let strokeChip = app.buttons["leafspan.handwritten.eraser.stroke"]
        let precisionChip = app.buttons["leafspan.handwritten.eraser.precision"]
        XCTAssertTrue(strokeChip.waitForExistence(timeout: 3))
        XCTAssertGreaterThanOrEqual(strokeChip.frame.height, 43.5, "Stroke eraser chip must meet 44pt height target")
        XCTAssertTrue(precisionChip.exists)
        XCTAssertGreaterThanOrEqual(precisionChip.frame.height, 43.5, "Precision eraser chip must meet 44pt height target")
        selectShapes.tap()
        XCTAssertTrue(selectShapes.isSelected, "Tapping Select Shapes must update selected trait")
        penTool.tap()
        XCTAssertTrue(penTool.isSelected)
        XCTAssertFalse(selectShapes.isSelected)

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("handwritten_dock_44pt.png"), options: .atomic)
        }

        // Add a shape so the page has diagram content, then clear the Undo stack via page switch or verify Clear Page pushes pageClear undo.
        shapesMenu.tap()
        let decisionItem = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[cd] %@ OR label CONTAINS[cd] %@", "Decision", "判断")
        ).firstMatch
        XCTAssertTrue(decisionItem.waitForExistence(timeout: 5))
        decisionItem.tap()
        XCTAssertTrue(undoButton.isEnabled, "Adding shape should enable Undo")
        // Undo and redo once to make sure diagram state is active, or undo so stack is empty?
        // Actually undo the shape, then add page & switch or keep shape and check undo after clear!
        // Even better: undo -> confirm undo is disabled -> redo -> clear? No: if we clear with a shape on page,
        // Clear Page pushes a pageClear snapshot and leaves undo enabled; undoing Clear Page restores the shape
        // while keeping diagramUndoStack intact (undo remains enabled for the original shape add too).
        // So verify Undo -> Undo disables? Let's verify Clear Page dialog -> confirm -> Undo restores shape!

        // 1. Share -> Clear Page must present the Clear Page confirmation dialog (not shadowed by Delete Page?).
        shareButton.tap()
        let clearPageMenuItem = app.buttons.matching(
            NSPredicate(format: "identifier == %@ OR label CONTAINS[cd] %@ OR label CONTAINS[cd] %@", "leafspan.handwritten.clearPage", "Clear Page", "清空当前页")
        ).firstMatch
        XCTAssertTrue(clearPageMenuItem.waitForExistence(timeout: 5))
        clearPageMenuItem.tap()

        let clearConfirm = app.buttons.matching(
            NSPredicate(format: "identifier == %@ OR label == %@ OR label == %@", "leafspan.handwritten.clearPage.confirm", "Clear Page", "清空当前页")
        ).firstMatch
        XCTAssertTrue(clearConfirm.waitForExistence(timeout: 5), "Clear Page confirmation dialog must present")

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("handwritten_clear_page_dialog.png"), options: .atomic)
        }

        clearConfirm.tap()
        XCTAssertTrue(undoButton.waitForExistence(timeout: 4))
        XCTAssertTrue(undoButton.isEnabled, "Clearing page with shape should keep Undo enabled via pageClear snapshot")
        undoButton.tap()
        // Wait for undo of clearPage to restore the shape so Share -> Copy as Mermaid reappears.
        shareButton.tap()
        let copyMermaidItem = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[cd] %@ OR label CONTAINS[cd] %@", "Mermaid", "Mermaid")
        ).firstMatch
        XCTAssertTrue(copyMermaidItem.waitForExistence(timeout: 4), "Undoing Clear Page should restore the page's diagram node")
        // Dismiss Share menu by tapping canvas center.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()

        // 2. Add a second page, open Pages, verify compact Done button, and delete page cleanly.
        XCTAssertTrue(addPageButton.waitForExistence(timeout: 4))
        addPageButton.tap()
        let insertConfirm = app.buttons["leafspan.handwritten.insertPage.confirm"]
        XCTAssertTrue(insertConfirm.waitForExistence(timeout: 4), "Add Page should present the Insert Page sheet")
        insertConfirm.tap()

        pagesButton.tap()
        let pagesDone = app.buttons["leafspan.handwritten.pages.done"]
        XCTAssertTrue(pagesDone.waitForExistence(timeout: 5), "Compact Pages sheet should expose a Done button")
        let deletePage0 = app.buttons["leafspan.handwritten.pages.delete.0"]
        XCTAssertTrue(deletePage0.waitForExistence(timeout: 6), "Pages sheet/popover should list delete action when multiple pages exist")

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("handwritten_pages_sheet.png"), options: .atomic)
        }

        deletePage0.tap()

        let deleteConfirm = app.buttons.matching(
            NSPredicate(format: "identifier == %@ OR label == %@ OR label == %@", "leafspan.handwritten.deletePage.confirm", "Delete Page", "删除此页")
        ).firstMatch
        XCTAssertTrue(deleteConfirm.waitForExistence(timeout: 6), "Delete Page? confirmation dialog must present cleanly after Pages dismisses")

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("handwritten_delete_page_dialog.png"), options: .atomic)
        }

        deleteConfirm.tap()
        XCTAssertTrue(app.staticTexts["1 / 1"].waitForExistence(timeout: 6), "Deleting one page from a 2-page note should leave 1 / 1")

        let backButton = app.buttons["leafspan.host.backToLibrary"]
        XCTAssertTrue(backButton.waitForExistence(timeout: 5))
        backButton.tap()
        XCTAssertTrue(libraryItem(app, filename: "Architecture Sketch.leafnote").waitForExistence(timeout: 8))
    }

    @MainActor
    func testCompactMarkdownOutlineAndLocalGraphSheetDismiss() throws {
        let app = launchApp()
        let welcomeCard = libraryItem(app, filename: "Welcome Note.md")
        XCTAssertTrue(welcomeCard.waitForExistence(timeout: 10))
        welcomeCard.tap()

        let compactMore = app.buttons["leafspan.markdown.compactMore"]
        guard compactMore.waitForExistence(timeout: 4) else {
            throw XCTSkip("Compact Markdown header menu only appears in compact size class")
        }

        XCTAssertGreaterThanOrEqual(compactMore.frame.width, 44, "Compact More button should meet 44pt hit width")
        XCTAssertGreaterThanOrEqual(compactMore.frame.height, 44, "Compact More button should meet 44pt hit height")

        // 1. Open Outline sheet from compact More menu -> verify Done button -> screenshot -> dismiss.
        compactMore.tap()
        let outlineItem = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[cd] %@ OR label CONTAINS[cd] %@", "Outline", "大纲")
        ).firstMatch
        XCTAssertTrue(outlineItem.waitForExistence(timeout: 5))
        outlineItem.tap()

        let outlineDone = app.buttons["leafspan.markdown.outline.done"]
        XCTAssertTrue(outlineDone.waitForExistence(timeout: 6), "Compact Markdown Outline sheet should expose a Done button")
        let welcomeHeading = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[cd] %@", "Welcome Note")
        ).firstMatch
        XCTAssertTrue(welcomeHeading.waitForExistence(timeout: 4), "Outline sheet should list document heading")

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("compact_markdown_outline_sheet.png"), options: .atomic)
        }

        outlineDone.tap()
        XCTAssertTrue(compactMore.waitForExistence(timeout: 5), "Dismissing Outline should return cleanly to Markdown header")

        // 2. Open Local Graph sheet from compact More menu -> verify Done button -> screenshot -> dismiss.
        compactMore.tap()
        let localGraphItem = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[cd] %@ OR label CONTAINS[cd] %@", "Local Graph", "局部关系图")
        ).firstMatch
        XCTAssertTrue(localGraphItem.waitForExistence(timeout: 5))
        localGraphItem.tap()

        let localGraphDone = app.buttons["leafspan.localGraph.done"]
        XCTAssertTrue(localGraphDone.waitForExistence(timeout: 6), "Compact Local Graph sheet should expose a Done button")

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("compact_markdown_local_graph_sheet.png"), options: .atomic)
        }

        localGraphDone.tap()
        XCTAssertTrue(compactMore.waitForExistence(timeout: 5), "Dismissing Local Graph should return cleanly to Markdown header")

        let backButton = app.buttons["leafspan.host.backToLibrary"]
        XCTAssertTrue(backButton.waitForExistence(timeout: 5))
        backButton.tap()
        XCTAssertTrue(libraryItem(app, filename: "Welcome Note.md").waitForExistence(timeout: 8))
    }

    @MainActor
    func testPDFCompactDictationSheetCancelAndInsertJourney() throws {
        let interruptionToken = addUIInterruptionMonitor(withDescription: "Speech and Microphone Permissions") { alert in
            for title in ["Allow", "OK", "Don't Allow", "允许", "好", "不允许"] {
                let btn = alert.buttons[title].firstMatch
                if btn.exists {
                    btn.tap()
                    return true
                }
            }
            return false
        }
        defer { removeUIInterruptionMonitor(interruptionToken) }

        let app = launchApp()
        let pdfCard = libraryItem(app, filename: "Sample Paper.pdf")
        XCTAssertTrue(pdfCard.waitForExistence(timeout: 10))
        pdfCard.tap()

        let dictateButton = app.buttons["leafspan.pdf.dictate"]
        if !dictateButton.waitForExistence(timeout: 2) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap()
        }
        XCTAssertTrue(dictateButton.waitForExistence(timeout: 8))
        dictateButton.tap()

        // Nudge interruption monitor if a system permission alert appears on first Simulator run.
        app.tap()

        let cancelButton = app.buttons["leafspan.pdf.dictate.cancel"]
        XCTAssertTrue(cancelButton.waitForExistence(timeout: 8), "Dictate Summary sheet must expose a Cancel button even when transcript is empty")
        let transcriptView = app.textViews["leafspan.pdf.dictate.transcript"]
        XCTAssertTrue(transcriptView.waitForExistence(timeout: 5))

        // Dismiss empty sheet via Cancel (handles any first-run Speech/Mic permission prompts).
        cancelButton.tap()
        XCTAssertTrue(dictateButton.waitForExistence(timeout: 6), "Cancelling Dictate Summary should return cleanly to PDF pill")

        // Re-open (permissions already settled), type a summary manually, capture clean screenshot, and insert.
        dictateButton.tap()
        XCTAssertTrue(cancelButton.waitForExistence(timeout: 6))
        XCTAssertTrue(transcriptView.waitForExistence(timeout: 6))
        transcriptView.tap()
        transcriptView.typeText("Key finding verified from page one.")

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("pdf_dictation_sheet.png"), options: .atomic)
        }

        let insertButton = app.buttons["leafspan.pdf.dictate.insert"]
        XCTAssertTrue(insertButton.waitForExistence(timeout: 5))
        XCTAssertTrue(insertButton.isEnabled)
        insertButton.tap()

        // Verify dismissal, dismiss Study Note companion drawer if compact opened it, and return to Library.
        XCTAssertFalse(cancelButton.waitForExistence(timeout: 2))
        let drawerDone = app.buttons["leafspan.companion.drawer.done"]
        if drawerDone.waitForExistence(timeout: 4) {
            drawerDone.tap()
        }
        let backButton = app.buttons["leafspan.host.backToLibrary"]
        if !backButton.waitForExistence(timeout: 2) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap()
        }
        XCTAssertTrue(backButton.waitForExistence(timeout: 6))
        backButton.tap()
        XCTAssertTrue(libraryItem(app, filename: "Sample Paper.pdf").waitForExistence(timeout: 8))
    }

    @MainActor
    func testPDFCompactOutlineSheetAndNavigationJourney() throws {
        let pdfURL = vaultURL.appendingPathComponent("Sample Paper.pdf")
        let objects = [
            "1 0 obj\n<< /Type /Catalog /Pages 2 0 R /Outlines 5 0 R >>\nendobj\n",
            "2 0 obj\n<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 >>\nendobj\n",
            "3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] >>\nendobj\n",
            "4 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] >>\nendobj\n",
            "5 0 obj\n<< /Type /Outlines /First 6 0 R /Last 7 0 R /Count 2 >>\nendobj\n",
            "6 0 obj\n<< /Title (Chapter 1: Foundations) /Parent 5 0 R /Next 7 0 R /Dest [3 0 R /Fit] >>\nendobj\n",
            "7 0 obj\n<< /Title (Chapter 2: Experiments) /Parent 5 0 R /Prev 6 0 R /Dest [4 0 R /Fit] >>\nendobj\n"
        ]
        var pdfString = "%PDF-1.4\n"
        var offsets = ["0000000000 65535 f \n"]
        for obj in objects {
            offsets.append(String(format: "%010d 00000 n \n", pdfString.utf8.count))
            pdfString += obj
        }
        let xrefOffset = pdfString.utf8.count
        pdfString += "xref\n0 \(objects.count + 1)\n" + offsets.joined()
        pdfString += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(xrefOffset)\n%%EOF\n"
        try Data(pdfString.utf8).write(to: pdfURL, options: .atomic)
        let pdfDoc = try XCTUnwrap(PDFDocument(url: pdfURL))
        XCTAssertEqual(pdfDoc.outlineRoot?.numberOfChildren, 2)

        let app = launchApp()
        let pdfCard = libraryItem(app, filename: "Sample Paper.pdf")
        XCTAssertTrue(pdfCard.waitForExistence(timeout: 10))
        pdfCard.tap()

        let pdfSearch = app.buttons["leafspan.pdf.search"]
        if !pdfSearch.waitForExistence(timeout: 2) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap()
        }
        XCTAssertTrue(pdfSearch.waitForExistence(timeout: 8))

        let moreMenu = app.buttons["leafspan.pdf.more"]
        guard moreMenu.waitForExistence(timeout: 2) else {
            throw XCTSkip("Compact PDF More menu only appears in compact size class")
        }
        moreMenu.tap()
        let outlineMenuItem = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[cd] %@ OR label CONTAINS[cd] %@", "Outline", "大纲")
        ).firstMatch
        XCTAssertTrue(outlineMenuItem.waitForExistence(timeout: 5), "Outline item should appear in compact More menu when PDF has an outline")
        outlineMenuItem.tap()

        let outlineDone = app.buttons["leafspan.pdf.outline.done"]
        XCTAssertTrue(outlineDone.waitForExistence(timeout: 6), "Compact PDF Outline sheet must present and expose a Done button")
        let ch2Row = app.buttons["leafspan.pdf.outline.item.1-1"]
        XCTAssertTrue(ch2Row.waitForExistence(timeout: 4), "Outline sheet should list Chapter 2 item")

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("compact_pdf_outline_sheet.png"), options: .atomic)
        }

        // Dismiss via Done and verify action pill remains intact.
        outlineDone.tap()
        XCTAssertTrue(moreMenu.waitForExistence(timeout: 5), "Dismissing Outline via Done should keep PDF action pill available")

        // Re-open Outline and tap Chapter 2 to jump to page 2.
        moreMenu.tap()
        XCTAssertTrue(outlineMenuItem.waitForExistence(timeout: 5))
        outlineMenuItem.tap()
        XCTAssertTrue(ch2Row.waitForExistence(timeout: 6))
        ch2Row.tap()

        XCTAssertFalse(outlineDone.waitForExistence(timeout: 2), "Selecting an outline item should dismiss the Outline sheet")
        if !app.staticTexts["2 / 2"].waitForExistence(timeout: 2) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap()
        }
        XCTAssertTrue(app.staticTexts["2 / 2"].waitForExistence(timeout: 5), "Selecting Chapter 2 outline item should navigate PDF to page 2")

        let backButton = app.buttons["leafspan.host.backToLibrary"]
        if !backButton.waitForExistence(timeout: 2) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap()
        }
        XCTAssertTrue(backButton.waitForExistence(timeout: 6))
        backButton.tap()
        XCTAssertTrue(libraryItem(app, filename: "Sample Paper.pdf").waitForExistence(timeout: 8))
    }

    @MainActor
    func testPDFCompactSearchSheetPresentationAndDismissJourney() throws {
        let app = launchApp()
        let pdfCard = libraryItem(app, filename: "Sample Paper.pdf")
        XCTAssertTrue(pdfCard.waitForExistence(timeout: 10))
        pdfCard.tap()

        let pdfSearch = app.buttons["leafspan.pdf.search"]
        if !pdfSearch.waitForExistence(timeout: 2) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap()
        }
        XCTAssertTrue(pdfSearch.waitForExistence(timeout: 8))

        let moreMenu = app.buttons["leafspan.pdf.more"]
        guard moreMenu.waitForExistence(timeout: 2) else {
            throw XCTSkip("Compact PDF Search sheet verification runs in compact size class")
        }

        pdfSearch.tap()

        let searchField = app.textFields["leafspan.pdf.search.field"]
        let doneButton = app.buttons["leafspan.pdf.search.done"]
        XCTAssertTrue(searchField.waitForExistence(timeout: 6), "Compact PDF search should present as a sheet with search field")
        XCTAssertTrue(doneButton.waitForExistence(timeout: 6), "Compact PDF search sheet must expose a Done button")

        searchField.tap()
        searchField.typeText("Page")

        let clearButton = app.buttons["leafspan.pdf.search.clear"]
        XCTAssertTrue(clearButton.waitForExistence(timeout: 5), "Typing a query should expose the Clear Search button")
        XCTAssertGreaterThanOrEqual(clearButton.frame.width, 43.5, "Clear Search button must meet 44pt width target")
        XCTAssertGreaterThanOrEqual(clearButton.frame.height, 43.5, "Clear Search button must meet 44pt height target")
        let fieldMinYWithClear = searchField.frame.minY
        let fieldHeightWithClear = searchField.frame.height

        let firstHit = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "leafspan.pdf.search.hit.")).firstMatch
        XCTAssertTrue(firstHit.waitForExistence(timeout: 5), "Searching 'Page' should return at least one search hit")
        XCTAssertGreaterThanOrEqual(firstHit.frame.height, 43.5, "PDF search hit row must meet 44pt height target")

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("compact_pdf_search_sheet.png"), options: .atomic)
        }

        clearButton.tap()
        XCTAssertFalse(clearButton.waitForExistence(timeout: 2), "Clear Search button should dismiss after clearing query")
        XCTAssertLessThanOrEqual(abs(searchField.frame.minY - fieldMinYWithClear), 2, "Search field should not jump vertically when Clear Search disappears")
        XCTAssertLessThanOrEqual(abs(searchField.frame.height - fieldHeightWithClear), 2, "Search field height should remain stable when Clear Search disappears")

        doneButton.tap()
        XCTAssertFalse(doneButton.waitForExistence(timeout: 2), "Done should dismiss the compact PDF search sheet")
        XCTAssertTrue(pdfSearch.waitForExistence(timeout: 5), "Dismissing search sheet should keep PDF action pill mounted")
        XCTAssertTrue(moreMenu.waitForExistence(timeout: 5), "Compact More menu should remain accessible after dismissing search sheet")

        // Verify re-opening search sheet works cleanly after dismissal.
        pdfSearch.tap()
        XCTAssertTrue(doneButton.waitForExistence(timeout: 6), "Re-opening compact PDF search sheet should succeed")
        doneButton.tap()
        XCTAssertFalse(doneButton.waitForExistence(timeout: 2))

        let backButton = app.buttons["leafspan.host.backToLibrary"]
        if !backButton.waitForExistence(timeout: 2) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap()
        }
        XCTAssertTrue(backButton.waitForExistence(timeout: 6))
        backButton.tap()
        XCTAssertTrue(libraryItem(app, filename: "Sample Paper.pdf").waitForExistence(timeout: 8))
    }

    @MainActor
    func testPDFCompactQuoteAndDictateToExistingStudyNoteDrawerJourneys() throws {
        // Seed a pre-existing adjacent Study Note and a highlight on Sample Paper.pdf
        // so both Quote to Note and Dictate Insert Summary synchronously target an
        // existing Markdown Study Note (which previously collided with dismissing sheets).
        try "# Sample Paper\n\nExisting study notes.\n"
            .write(to: vaultURL.appendingPathComponent("Sample Paper.md"), atomically: true, encoding: .utf8)

        let pdfURL = vaultURL.appendingPathComponent("Sample Paper.pdf")
        let pdfDoc = try XCTUnwrap(PDFDocument(url: pdfURL))
        let page = try XCTUnwrap(pdfDoc.page(at: 0))
        let highlight = PDFAnnotation(
            bounds: CGRect(x: 64, y: 660, width: 220, height: 24),
            forType: .highlight,
            withProperties: nil
        )
        highlight.color = UIColor.systemYellow.withAlphaComponent(0.45)
        highlight.contents = "Quote test note"
        page.addAnnotation(highlight)
        XCTAssertTrue(pdfDoc.write(to: pdfURL))

        let interruptionToken = addUIInterruptionMonitor(withDescription: "Speech and Microphone Permissions") { alert in
            for title in ["Allow", "OK", "Don't Allow", "允许", "好", "不允许"] {
                let btn = alert.buttons[title].firstMatch
                if btn.exists {
                    btn.tap()
                    return true
                }
            }
            return false
        }
        defer { removeUIInterruptionMonitor(interruptionToken) }

        let app = launchApp()
        let pdfCard = libraryItem(app, filename: "Sample Paper.pdf")
        XCTAssertTrue(pdfCard.waitForExistence(timeout: 10))
        pdfCard.tap()

        let moreMenu = app.buttons["leafspan.pdf.more"]
        guard moreMenu.waitForExistence(timeout: 3) || {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap()
            return moreMenu.waitForExistence(timeout: 4)
        }() else {
            throw XCTSkip("Compact PDF More menu only appears in compact size class")
        }

        // 1. Highlights -> Quote to Note must dismiss Highlights and present Study Note drawer cleanly.
        moreMenu.tap()
        let highlightsMenuItem = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[cd] %@ OR label CONTAINS[cd] %@", "Highlights", "高亮")
        ).firstMatch
        XCTAssertTrue(highlightsMenuItem.waitForExistence(timeout: 5))
        highlightsMenuItem.tap()

        let quoteButton = app.buttons["leafspan.pdf.highlights.quoteToNote"].firstMatch
        XCTAssertTrue(quoteButton.waitForExistence(timeout: 8))
        quoteButton.tap()

        let drawerDone = app.buttons["leafspan.companion.drawer.done"]
        XCTAssertTrue(drawerDone.waitForExistence(timeout: 8), "Compact Study Note drawer must open cleanly after Highlights dismisses")
        let noteEditor = app.textViews.firstMatch
        XCTAssertTrue(noteEditor.waitForExistence(timeout: 6))
        let quotePredicate = NSPredicate(format: "value CONTAINS %@", "Sample Paper.pdf")
        expectation(for: quotePredicate, evaluatedWith: noteEditor)
        waitForExpectations(timeout: 6)

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("compact_pdf_quote_study_drawer.png"), options: .atomic)
        }

        drawerDone.tap()
        XCTAssertFalse(drawerDone.waitForExistence(timeout: 2))

        // 2. Dictate Summary -> Insert Summary must dismiss Dictation sheet and reopen Study Note drawer.
        let dictateButton = app.buttons["leafspan.pdf.dictate"]
        if !dictateButton.waitForExistence(timeout: 2) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap()
        }
        XCTAssertTrue(dictateButton.waitForExistence(timeout: 6))
        dictateButton.tap()
        app.tap()

        let cancelButton = app.buttons["leafspan.pdf.dictate.cancel"]
        XCTAssertTrue(cancelButton.waitForExistence(timeout: 8))
        cancelButton.tap()
        XCTAssertTrue(dictateButton.waitForExistence(timeout: 6))

        dictateButton.tap()
        let transcriptView = app.textViews["leafspan.pdf.dictate.transcript"]
        XCTAssertTrue(transcriptView.waitForExistence(timeout: 6))
        transcriptView.tap()
        transcriptView.typeText("Deferred summary inserted cleanly.")

        let insertButton = app.buttons["leafspan.pdf.dictate.insert"]
        XCTAssertTrue(insertButton.waitForExistence(timeout: 5))
        insertButton.tap()

        XCTAssertFalse(cancelButton.waitForExistence(timeout: 2))
        XCTAssertTrue(drawerDone.waitForExistence(timeout: 8), "Compact Study Note drawer must reopen cleanly after Dictate Summary dismisses")
        let dictateEditor = app.textViews.firstMatch
        XCTAssertTrue(dictateEditor.waitForExistence(timeout: 6))
        let summaryPredicate = NSPredicate(format: "value CONTAINS %@", "Deferred summary inserted cleanly.")
        expectation(for: summaryPredicate, evaluatedWith: dictateEditor)
        waitForExpectations(timeout: 6)

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("compact_pdf_dictate_study_drawer.png"), options: .atomic)
        }

        drawerDone.tap()
        let backButton = app.buttons["leafspan.host.backToLibrary"]
        if !backButton.waitForExistence(timeout: 2) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap()
        }
        XCTAssertTrue(backButton.waitForExistence(timeout: 6))
        backButton.tap()
        XCTAssertTrue(libraryItem(app, filename: "Sample Paper.pdf").waitForExistence(timeout: 8))

        let reopenedNoteCard = libraryItem(app, filename: "Sample Paper.md")
        XCTAssertTrue(reopenedNoteCard.waitForExistence(timeout: 6))
        reopenedNoteCard.tap()
        let reopenedEditor = app.textViews.firstMatch
        XCTAssertTrue(reopenedEditor.waitForExistence(timeout: 6))
        expectation(for: NSPredicate(format: "value CONTAINS %@", "Sample Paper.pdf"), evaluatedWith: reopenedEditor)
        expectation(for: NSPredicate(format: "value CONTAINS %@", "Deferred summary inserted cleanly."), evaluatedWith: reopenedEditor)
        waitForExpectations(timeout: 6)
    }

    @MainActor
    func testCompactMindMapOutlineEditRestructureUndoAndDeleteJourneys() throws {
        let mapFilename = "Compact Outline Map.md"
        try "# Topic\n\n- Alpha\n- Beta\n  - Beta Child\n"
            .write(to: vaultURL.appendingPathComponent(mapFilename), atomically: true, encoding: .utf8)

        let app = XCUIApplication()
        app.launchArguments += [
            "-LEAFSPAN_UITEST_WORKSPACE", vaultURL.path,
            "-LEAFSPAN_UITEST_MINDMAP_FILE", mapFilename,
            "-ApplePersistenceIgnoreState", "YES"
        ]
        app.launch()

        let mapItem = libraryItem(app, filename: mapFilename)
        XCTAssertTrue(mapItem.waitForExistence(timeout: 10))
        mapItem.tap()

        let modePicker = app.descendants(matching: .any)["leafspan.mindmap.compactModePicker"]
        guard modePicker.waitForExistence(timeout: 6) else {
            throw XCTSkip("Compact Mind Map outline test only applies in compact size class")
        }

        let outlineList = app.descendants(matching: .any)["leafspan.mindmap.compactOutline"]
        XCTAssertTrue(outlineList.waitForExistence(timeout: 6))

        let betaToggle = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "leafspan.mindmap.outline.toggle.")
        ).firstMatch
        XCTAssertTrue(betaToggle.waitForExistence(timeout: 4))
        XCTAssertGreaterThanOrEqual(betaToggle.frame.width, 43.5)
        XCTAssertGreaterThanOrEqual(betaToggle.frame.height, 43.5)

        let alphaRow = app.buttons.matching(
            NSPredicate(format: "label == %@", "Alpha")
        ).firstMatch
        XCTAssertTrue(alphaRow.waitForExistence(timeout: 4))
        alphaRow.tap()

        let actionsButton = app.buttons["leafspan.mindmap.outline.actions"]
        XCTAssertTrue(actionsButton.waitForExistence(timeout: 4))
        XCTAssertGreaterThanOrEqual(actionsButton.frame.width, 43.5)
        XCTAssertGreaterThanOrEqual(actionsButton.frame.height, 43.5)
        actionsButton.tap()

        let moveDown = app.buttons["leafspan.mindmap.outline.moveDown"]
        XCTAssertTrue(moveDown.waitForExistence(timeout: 4))
        XCTAssertTrue(moveDown.isEnabled)
        let moveUp = app.buttons["leafspan.mindmap.outline.moveUp"]
        XCTAssertFalse(moveUp.isEnabled)
        moveDown.tap()

        let undoButton = app.buttons["leafspan.mindmap.outline.undo"]
        XCTAssertTrue(undoButton.waitForExistence(timeout: 4), "Undo button must appear in compact outline header after edit")
        XCTAssertGreaterThanOrEqual(undoButton.frame.width, 43.5)
        XCTAssertGreaterThanOrEqual(undoButton.frame.height, 43.5)

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("compact_mindmap_outline_undo.png"), options: .atomic)
        }

        undoButton.tap()
        let redoButton = app.buttons["leafspan.mindmap.outline.redo"]
        XCTAssertTrue(redoButton.waitForExistence(timeout: 4))
        XCTAssertTrue(redoButton.isEnabled)
        redoButton.tap()

        // Select Beta (parent with child) and delete its branch via confirmation dialog
        let betaRow = app.buttons.matching(
            NSPredicate(format: "label == %@", "Beta")
        ).firstMatch
        XCTAssertTrue(betaRow.waitForExistence(timeout: 4))
        betaRow.tap()

        XCTAssertTrue(actionsButton.waitForExistence(timeout: 4))
        actionsButton.tap()

        let deleteNode = app.buttons["leafspan.mindmap.outline.deleteNode"]
        XCTAssertTrue(deleteNode.waitForExistence(timeout: 4))
        XCTAssertFalse(deleteNode.isEnabled, "Parent node cannot be deleted with Delete Leaf")

        let deleteBranch = app.buttons["leafspan.mindmap.outline.deleteBranch"]
        XCTAssertTrue(deleteBranch.isEnabled)
        deleteBranch.tap()

        let confirmDeleteBranch = app.buttons.matching(
            NSPredicate(format: "label == %@ OR label == %@", "Delete Branch", "删除分支")
        ).firstMatch
        XCTAssertTrue(confirmDeleteBranch.waitForExistence(timeout: 4))
        confirmDeleteBranch.tap()

        let betaChild = app.buttons.matching(
            NSPredicate(format: "label == %@", "Beta Child")
        ).firstMatch
        XCTAssertFalse(betaChild.waitForExistence(timeout: 2), "Deleting branch must remove Beta Child")

        let backButton = app.buttons["leafspan.host.backToLibrary"]
        XCTAssertTrue(backButton.waitForExistence(timeout: 4))
        backButton.tap()
    }

    @MainActor
    func testCompactLinksAndCompanionPickerOpenCompanionDrawerAfterDismiss() throws {
        try "# Alpha Note\n\nSee [[Beta Target]] for details.\n"
            .write(to: vaultURL.appendingPathComponent("Alpha Note.md"), atomically: true, encoding: .utf8)
        try "# Beta Target\n\nBack to [[Alpha Note]].\n"
            .write(to: vaultURL.appendingPathComponent("Beta Target.md"), atomically: true, encoding: .utf8)
        try "# Gamma Companion\n\nReference material.\n"
            .write(to: vaultURL.appendingPathComponent("Gamma Companion.md"), atomically: true, encoding: .utf8)

        let app = launchApp()
        let alphaItem = libraryItem(app, filename: "Alpha Note.md")
        XCTAssertTrue(alphaItem.waitForExistence(timeout: 10))
        alphaItem.tap()

        // Skip on regular-width layouts where companion renders side-by-side instead of sheet drawer
        guard app.buttons["leafspan.markdown.compactMore"].waitForExistence(timeout: 6) else {
            throw XCTSkip("Compact companion drawer follow-up test only applies in compact size class")
        }

        let docMenu = app.buttons["leafspan.host.documentMenu"]
        XCTAssertTrue(docMenu.waitForExistence(timeout: 5))
        docMenu.tap()

        let linksItem = app.buttons.matching(
            NSPredicate(format: "label == %@ OR label == %@", "Links & Backlinks", "链接与反向链接")
        ).firstMatch
        XCTAssertTrue(linksItem.waitForExistence(timeout: 4))
        linksItem.tap()

        let splitOutlinkButton = app.buttons["leafspan.docInfo.outlinkSplit.Beta Target.md"]
        XCTAssertTrue(splitOutlinkButton.waitForExistence(timeout: 6))
        // iOS .medium sheet detent scales sheet content slightly (~386/402), so a 44pt target measures ~42.25pt on screen
        XCTAssertGreaterThanOrEqual(splitOutlinkButton.frame.width, 42.0)
        XCTAssertGreaterThanOrEqual(splitOutlinkButton.frame.height, 42.0)
        splitOutlinkButton.tap()

        let drawerDone = app.buttons["leafspan.companion.drawer.done"]
        XCTAssertTrue(drawerDone.waitForExistence(timeout: 8), "Companion drawer must open after Links & Backlinks sheet dismisses")

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("compact_links_split_companion_drawer.png"), options: .atomic)
        }

        drawerDone.tap()
        let openDrawerButton = app.buttons["leafspan.companion.openDrawer"]
        XCTAssertTrue(openDrawerButton.waitForExistence(timeout: 6))
        openDrawerButton.tap()
        XCTAssertTrue(drawerDone.waitForExistence(timeout: 6))
        drawerDone.tap()

        // Now switch companion via Choose Companion… picker sheet
        XCTAssertTrue(docMenu.waitForExistence(timeout: 5))
        docMenu.tap()
        let chooseCompanion = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[cd] %@ OR label CONTAINS[cd] %@", "Choose Companion", "选择伴随文档")
        ).firstMatch
        XCTAssertTrue(chooseCompanion.waitForExistence(timeout: 4))
        chooseCompanion.tap()

        let gammaRow = app.buttons["leafspan.companionPicker.item.Gamma Companion.md"]
        XCTAssertTrue(gammaRow.waitForExistence(timeout: 6))
        gammaRow.tap()

        XCTAssertTrue(drawerDone.waitForExistence(timeout: 8), "Companion drawer must open after Companion Picker sheet dismisses")
        drawerDone.tap()

        // Open Links & Backlinks and navigate primary to Beta Target
        XCTAssertTrue(docMenu.waitForExistence(timeout: 5))
        docMenu.tap()
        XCTAssertTrue(linksItem.waitForExistence(timeout: 4))
        linksItem.tap()

        let outlinkRow = app.buttons["leafspan.docInfo.outlink.Beta Target.md"]
        XCTAssertTrue(outlinkRow.waitForExistence(timeout: 6))
        outlinkRow.tap()

        let backButton = app.buttons["leafspan.host.backToLibrary"]
        XCTAssertTrue(backButton.waitForExistence(timeout: 6))
        backButton.tap()
        XCTAssertTrue(alphaItem.waitForExistence(timeout: 8))
    }

    @MainActor
    func testQuickOpenSplitFromPDFDefersCompactDrawerAndMeets44ptTargets() throws {
        let app = launchApp()

        let pdfItem = libraryItem(app, filename: "Sample Paper.pdf")
        XCTAssertTrue(pdfItem.waitForExistence(timeout: 10))
        pdfItem.tap()

        let switcherButton = app.buttons["leafspan.host.documentSwitcher"]
        if !switcherButton.waitForExistence(timeout: 3) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap()
        }
        XCTAssertTrue(switcherButton.waitForExistence(timeout: 6))
        switcherButton.tap()

        let quickOpenButton = app.buttons["leafspan.documentSwitcher.quickOpen"]
        XCTAssertTrue(quickOpenButton.waitForExistence(timeout: 5))
        quickOpenButton.tap()

        let searchField = app.textFields["leafspan.quickOpen.searchField"]
        XCTAssertTrue(searchField.waitForExistence(timeout: 8), "Quick Open sheet should open after Document Switcher dismisses")
        searchField.tap()
        searchField.typeText("Welcome")

        let clearButton = app.buttons["leafspan.quickOpen.clear"]
        XCTAssertTrue(clearButton.waitForExistence(timeout: 4))
        XCTAssertGreaterThanOrEqual(clearButton.frame.width, 42.0)
        XCTAssertGreaterThanOrEqual(clearButton.frame.height, 42.0)

        let splitButton = app.buttons["leafspan.quickOpen.split.Welcome Note.md"]
        XCTAssertTrue(splitButton.waitForExistence(timeout: 6), "Quick Open should allow opening a companion in Split View from a PDF")
        XCTAssertGreaterThanOrEqual(splitButton.frame.width, 42.0)
        XCTAssertGreaterThanOrEqual(splitButton.frame.height, 42.0)
        splitButton.tap()

        XCTAssertFalse(searchField.waitForExistence(timeout: 4) && searchField.isHittable, "Quick Open should dismiss after choosing Split View")

        let drawerDone = app.buttons["leafspan.companion.drawer.done"]
        if drawerDone.waitForExistence(timeout: 8) {
            if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
                let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
                try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
                try XCUIScreen.main.screenshot().pngRepresentation
                    .write(to: dirURL.appendingPathComponent("compact_quickopen_pdf_split_drawer.png"), options: .atomic)
            }
            drawerDone.tap()
            XCTAssertTrue(app.buttons["leafspan.companion.openDrawer"].waitForExistence(timeout: 6))
        } else {
            XCTAssertTrue(app.staticTexts["Welcome Note"].waitForExistence(timeout: 6), "Regular split should display companion Welcome Note")
            if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
                let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
                try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
                try XCUIScreen.main.screenshot().pngRepresentation
                    .write(to: dirURL.appendingPathComponent("regular_quickopen_pdf_split.png"), options: .atomic)
            }
        }

        let backButton = app.buttons["leafspan.host.backToLibrary"]
        if !backButton.waitForExistence(timeout: 2) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap()
        }
        XCTAssertTrue(backButton.waitForExistence(timeout: 6))
        backButton.tap()
        XCTAssertTrue(pdfItem.waitForExistence(timeout: 8))
    }

    func testQuickOpenPDFContentSearchOpensMatchedPageAndRendersFolderLocation() throws {
        let app = launchApp()

        let searchToggle = app.buttons["leafspan.library.searchToggle"]
        if searchToggle.waitForExistence(timeout: 5) {
            searchToggle.tap()
        } else {
            let welcomeItem = libraryItem(app, filename: "Welcome Note.md")
            XCTAssertTrue(welcomeItem.waitForExistence(timeout: 10))
            welcomeItem.tap()
            let switcherButton = app.buttons["leafspan.host.documentSwitcher"]
            XCTAssertTrue(switcherButton.waitForExistence(timeout: 8))
            switcherButton.tap()
            let quickOpenButton = app.buttons["leafspan.documentSwitcher.quickOpen"]
            XCTAssertTrue(quickOpenButton.waitForExistence(timeout: 5))
            quickOpenButton.tap()
        }

        let searchField = app.textFields["leafspan.quickOpen.searchField"]
        XCTAssertTrue(searchField.waitForExistence(timeout: 8))

        // Allow deferred search index (900ms) to finish populating workspace entries before querying PDF content.
        Thread.sleep(forTimeInterval: 2.2)
        searchField.tap()
        searchField.typeText("Acceptance PDF Page 2")

        let pdfHitTitle = app.staticTexts["Sample Paper"]
        XCTAssertTrue(pdfHitTitle.waitForExistence(timeout: 8), "Quick Open should surface PDF content search hit")
        XCTAssertFalse(app.staticTexts["Local-pdf"].exists)

        let hitShot = XCUIScreen.main.screenshot()
        let hitAttachment = XCTAttachment(screenshot: hitShot)
        hitAttachment.name = "quickopen_pdf_content_hit"
        hitAttachment.lifetime = .keepAlways
        add(hitAttachment)

        pdfHitTitle.tap()
        XCTAssertFalse(searchField.waitForExistence(timeout: 4) && searchField.isHittable, "Quick Open should dismiss after tapping PDF content hit")

        let switcherButton = app.buttons["leafspan.host.documentSwitcher"]
        if !switcherButton.waitForExistence(timeout: 3) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap()
        }
        XCTAssertTrue(switcherButton.waitForExistence(timeout: 8))
        XCTAssertTrue(switcherButton.label.contains("Sample Paper") || app.staticTexts["Sample Paper"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["2 / 2"].waitForExistence(timeout: 5), "Opening PDF content hit should land on matched page 2")

        let openedShot = XCUIScreen.main.screenshot()
        let openedAttachment = XCTAttachment(screenshot: openedShot)
        openedAttachment.name = "quickopen_pdf_opened_page2"
        openedAttachment.lifetime = .keepAlways
        add(openedAttachment)

        let backButton = app.buttons["leafspan.host.backToLibrary"]
        if !backButton.waitForExistence(timeout: 2) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap()
        }
        XCTAssertTrue(backButton.waitForExistence(timeout: 6))
        backButton.tap()
        XCTAssertTrue(libraryItem(app, filename: "Sample Paper.pdf").waitForExistence(timeout: 8))
    }

    @MainActor
    func testLibrarySearchPDFContentOpensMatchedPage() throws {
        let app = launchApp()

        let inlineSearchField = app.textFields["leafspan.library.searchField"]
        guard inlineSearchField.waitForExistence(timeout: 8) else {
            throw XCTSkip("Inline library search bar only appears in regular width; compact routes via Quick Open")
        }

        // Allow deferred search index (900ms) to populate workspace entries before querying PDF content.
        Thread.sleep(forTimeInterval: 2.2)
        inlineSearchField.tap()
        inlineSearchField.typeText("Acceptance PDF Page 2")

        let pdfHitTitle = app.staticTexts["Sample Paper"]
        XCTAssertTrue(pdfHitTitle.waitForExistence(timeout: 8), "Library Search should surface PDF content search hit")
        XCTAssertFalse(app.staticTexts["Local-pdf"].exists)

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("library_search_pdf_content_hit.png"), options: .atomic)
        }

        pdfHitTitle.tap()

        let switcherButton = app.buttons["leafspan.host.documentSwitcher"]
        XCTAssertTrue(switcherButton.waitForExistence(timeout: 8), "Tapping PDF search hit should open Document Studio")
        XCTAssertTrue(app.staticTexts["2 / 2"].waitForExistence(timeout: 5), "Opening PDF content hit from Library Search should land on matched page 2")

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("library_search_pdf_opened_page2.png"), options: .atomic)
        }

        let backButton = app.buttons["leafspan.host.backToLibrary"]
        XCTAssertTrue(backButton.waitForExistence(timeout: 6))
        backButton.tap()
        XCTAssertTrue(inlineSearchField.waitForExistence(timeout: 6))

        let clearBtn = app.buttons["leafspan.library.searchClear"]
        if clearBtn.waitForExistence(timeout: 3) {
            clearBtn.tap()
        }
        XCTAssertTrue(libraryItem(app, filename: "Sample Paper.pdf").waitForExistence(timeout: 8))
    }

    @MainActor
    func testSearchQuickOpenFiltersAndContextualProPaywallJourney() throws {
        let app = XCUIApplication()
        app.launchArguments += [
            "-LEAFSPAN_UITEST_WORKSPACE", vaultURL.path,
            "-LEAFSPAN_UITEST_FREE_TIER",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US",
            "-ApplePersistenceIgnoreState", "YES"
        ]
        app.launch()

        let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"]
        func saveShot(_ name: String) throws {
            guard let shotDir, !shotDir.isEmpty else { return }
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent(name), options: .atomic)
        }

        // 1. Open Quick Open and test Type Filter pills + filtered-empty recovery.
        let searchToggle = app.buttons["leafspan.library.searchToggle"]
        let quickOpenTrigger = searchToggle.waitForExistence(timeout: 6)
            ? searchToggle
            : app.buttons["leafspan.library.quickOpen"]
        XCTAssertTrue(quickOpenTrigger.waitForExistence(timeout: 6))
        quickOpenTrigger.tap()

        let quickOpenField = app.textFields["leafspan.quickOpen.searchField"]
        XCTAssertTrue(quickOpenField.waitForExistence(timeout: 5))
        quickOpenField.tap()
        quickOpenField.typeText("Sample")

        let pdfFilter = app.buttons["leafspan.quickOpen.filter.pdfs"]
        XCTAssertTrue(pdfFilter.waitForExistence(timeout: 5))
        pdfFilter.tap()
        let pdfHit = app.buttons.matching(NSPredicate(format: "label CONTAINS[cd] %@", "Sample Paper")).firstMatch
        XCTAssertTrue(pdfHit.waitForExistence(timeout: 5))
        try saveShot("01_quick_open_filters.png")

        let mindMapFilter = app.buttons["leafspan.quickOpen.filter.mindMaps"]
        XCTAssertTrue(mindMapFilter.waitForExistence(timeout: 4))
        mindMapFilter.tap()
        let resetFilter = app.buttons["leafspan.quickOpen.resetFilter"]
        XCTAssertTrue(resetFilter.waitForExistence(timeout: 5), "Filtered empty state should show one-click reset button")
        resetFilter.tap()
        XCTAssertTrue(pdfHit.waitForExistence(timeout: 5))

        let closeQuickOpen = app.buttons["leafspan.quickOpen.close"]
        XCTAssertTrue(closeQuickOpen.waitForExistence(timeout: 4))
        closeQuickOpen.tap()

        // 2. Open Settings and verify top Leafspan Pro Banner + Paywall.
        let settingsBtn = app.buttons["Settings"]
        if settingsBtn.waitForExistence(timeout: 3) {
            settingsBtn.tap()
        } else {
            let moreBtn = app.buttons["More"]
            XCTAssertTrue(moreBtn.waitForExistence(timeout: 5))
            moreBtn.tap()
            let menuSettings = app.buttons["Settings"]
            XCTAssertTrue(menuSettings.waitForExistence(timeout: 5))
            menuSettings.tap()
        }

        let proBanner = app.buttons["leafspan.settings.proBanner"]
        XCTAssertTrue(proBanner.waitForExistence(timeout: 6), "Free-tier Settings should display top Pro banner")
        try saveShot("02_settings_pro_banner.png")
        proBanner.tap()

        let purchaseBtn = app.buttons["leafspan.ipad.pro.purchase"]
        XCTAssertTrue(purchaseBtn.waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["leafspan.ipad.pro.restore"].exists)
        try saveShot("03_pro_paywall_general.png")

        let closePaywall = app.navigationBars.buttons["Close"]
        XCTAssertTrue(closePaywall.waitForExistence(timeout: 4))
        closePaywall.tap()

        let doneSettings = app.buttons["leafspan.settings.done"]
        XCTAssertTrue(doneSettings.waitForExistence(timeout: 5))
        doneSettings.tap()

        // 3. Trigger contextual Mind Map Pro paywall from New Menu.
        let newMenu = app.buttons["leafspan.library.newMenu"]
        XCTAssertTrue(newMenu.waitForExistence(timeout: 5))
        newMenu.tap()
        let newMindMap = app.buttons["leafspan.library.newMindMap"]
        XCTAssertTrue(newMindMap.waitForExistence(timeout: 5))
        newMindMap.tap()

        let spotlight = app.otherElements["leafspan.ipad.pro.contextualSpotlight"]
        let spotlightText = app.staticTexts["Unlock Editable Mind Maps"]
        XCTAssertTrue(
            spotlight.waitForExistence(timeout: 6) || spotlightText.waitForExistence(timeout: 2),
            "Tapping New Mind Map while Free must open contextual Mind Map spotlight paywall"
        )
        try saveShot("04_pro_paywall_contextual_mindmap.png")
        XCTAssertTrue(closePaywall.waitForExistence(timeout: 4))
        closePaywall.tap()
    }

    @MainActor
    func testSettingsFeatureGuideCreateStarterGuideDismissesSettingsAndOpensWelcomeNote() throws {
        let app = XCUIApplication()
        app.launchArguments += [
            "-LEAFSPAN_UITEST_WORKSPACE", vaultURL.path,
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US",
            "-ApplePersistenceIgnoreState", "YES"
        ]
        app.launch()

        let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"]
        func saveShot(_ name: String) throws {
            guard let shotDir, !shotDir.isEmpty else { return }
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent(name), options: .atomic)
        }

        let settingsBtn = app.buttons["Settings"]
        if settingsBtn.waitForExistence(timeout: 4) {
            settingsBtn.tap()
        } else {
            let moreBtn = app.buttons["More"]
            XCTAssertTrue(moreBtn.waitForExistence(timeout: 5))
            moreBtn.tap()
            let menuSettings = app.buttons["Settings"]
            XCTAssertTrue(menuSettings.waitForExistence(timeout: 5))
            menuSettings.tap()
        }

        let doneSettings = app.buttons["leafspan.settings.done"]
        XCTAssertTrue(doneSettings.waitForExistence(timeout: 5))

        let featureGuideBtn = app.buttons["leafspan.settings.featureGuide"]
        let settingsScrollContainer = app.collectionViews.firstMatch.exists
            ? app.collectionViews.firstMatch
            : app.tables.firstMatch
        for _ in 0..<6 where !featureGuideBtn.exists {
            if settingsScrollContainer.exists {
                settingsScrollContainer.swipeUp()
            } else {
                app.swipeUp()
            }
        }
        XCTAssertTrue(featureGuideBtn.waitForExistence(timeout: 6))
        try saveShot("01_settings_before_feature_guide.png")
        featureGuideBtn.tap()

        let createStarterBtn = app.buttons["leafspan.featureGuide.createStarterGuide"]
        XCTAssertTrue(createStarterBtn.waitForExistence(timeout: 6))
        try saveShot("02_feature_guide_sheet.png")
        createStarterBtn.tap()

        let dismissedExpectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: doneSettings
        )
        XCTAssertEqual(
            XCTWaiter.wait(for: [dismissedExpectation], timeout: 6),
            .completed,
            "Creating Starter Guide from Settings -> Feature Guide must also dismiss the Settings sheet"
        )

        let switcher = app.buttons["leafspan.host.documentSwitcher"]
        let welcomeStatic = app.staticTexts["01-Welcome & Core Workflows"]
        let welcomeNavStatic = app.navigationBars.staticTexts["01-Welcome & Core Workflows"]
        let openedWelcome = (switcher.waitForExistence(timeout: 6) && switcher.label == "01-Welcome & Core Workflows")
            || welcomeStatic.waitForExistence(timeout: 1)
            || welcomeNavStatic.waitForExistence(timeout: 1)
        XCTAssertTrue(
            openedWelcome,
            "Workspace must open the newly created Starter Guide welcome note after Settings dismisses"
        )
        if switcher.exists {
            XCTAssertGreaterThanOrEqual(
                switcher.frame.width,
                140,
                "Document switcher pill must display the active title instead of collapsing in the toolbar"
            )
            let titleText = switcher.staticTexts.firstMatch
            if titleText.exists {
                XCTAssertGreaterThanOrEqual(
                    titleText.frame.width,
                    80,
                    "Document switcher title text must remain visibly wide in the toolbar"
                )
            }
        }
        try saveShot("03_starter_guide_opened.png")
    }

    @MainActor
    func testIPadRegularLocalGraphPopoverRendersImmediatelyAndNavigates() throws {
        try "# Welcome Note\n\nLinks to [[Linked Target]] and [[Missing Followup]]."
            .write(to: vaultURL.appendingPathComponent("Welcome Note.md"), atomically: true, encoding: .utf8)
        try "# Linked Target\n\nReferenced from Welcome Note."
            .write(to: vaultURL.appendingPathComponent("Linked Target.md"), atomically: true, encoding: .utf8)
        try "# Backlink Source\n\nPoints back to [[Welcome Note]]."
            .write(to: vaultURL.appendingPathComponent("Backlink Source.md"), atomically: true, encoding: .utf8)

        let app = XCUIApplication()
        app.launchArguments += [
            "-LEAFSPAN_UITEST_WORKSPACE", vaultURL.path,
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US",
            "-ApplePersistenceIgnoreState", "YES"
        ]
        app.launch()

        let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"]
        func saveShot(_ name: String) throws {
            guard let shotDir, !shotDir.isEmpty else { return }
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent(name), options: .atomic)
        }

        let welcomeCard = libraryItem(app, filename: "Welcome Note.md")
        XCTAssertTrue(welcomeCard.waitForExistence(timeout: 10))
        welcomeCard.tap()

        let graphToolbarButton = app.buttons["leafspan.markdown.localGraph"]
        guard graphToolbarButton.waitForExistence(timeout: 6) else {
            throw XCTSkip("Regular-width Local Graph toolbar button only appears in regular size class")
        }
        graphToolbarButton.tap()

        let graphCanvas = app.otherElements["leafspan.ipad.localGraph"]
        XCTAssertTrue(
            graphCanvas.waitForExistence(timeout: 8),
            "Local Graph canvas must appear immediately inside iPad popover without scrolling or resizing"
        )
        XCTAssertGreaterThan(graphCanvas.frame.width, 200, "Graph canvas must resolve non-zero width on initial presentation")
        XCTAssertGreaterThan(graphCanvas.frame.height, 150, "Graph canvas must resolve full height on initial presentation")

        let searchField = app.textFields["leafspan.localGraph.searchField"]
        XCTAssertTrue(searchField.waitForExistence(timeout: 4), "Inline locate search field must be visible immediately")
        let linkedTargetBtn = app.buttons.matching(NSPredicate(format: "label CONTAINS[cd] %@", "Linked Target")).firstMatch
        let backlinkSourceBtn = app.buttons.matching(NSPredicate(format: "label CONTAINS[cd] %@", "Backlink Source")).firstMatch
        XCTAssertTrue(linkedTargetBtn.waitForExistence(timeout: 4), "Outgoing neighbor must appear immediately")
        XCTAssertTrue(backlinkSourceBtn.waitForExistence(timeout: 4), "Incoming backlink neighbor must appear immediately")

        try saveShot("ipad_local_graph_popover_initial.png")

        // Verify locate search & Reset flow.
        searchField.tap()
        searchField.typeText("Backlink")
        let locateHit = app.buttons.matching(NSPredicate(format: "label CONTAINS[cd] %@", "Backlink Source")).firstMatch
        XCTAssertTrue(locateHit.waitForExistence(timeout: 4))
        locateHit.tap()

        let resetButton = app.buttons["leafspan.localGraph.reset"]
        XCTAssertTrue(resetButton.waitForExistence(timeout: 4), "Focusing a located node must expose Reset")
        try saveShot("ipad_local_graph_popover_focused.png")
        resetButton.tap()
        XCTAssertTrue(graphCanvas.waitForExistence(timeout: 4))
    }

    @MainActor
    func testIPadRegularLocalGraphPopoverShowsAmbiguousCandidatesAndNavigates() throws {
        let workDir = vaultURL.appendingPathComponent("Work", isDirectory: true)
        let personalDir = vaultURL.appendingPathComponent("Personal", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: personalDir, withIntermediateDirectories: true)

        try "# Welcome Note\n\nNeeds disambiguation: [[Meeting]]."
            .write(to: vaultURL.appendingPathComponent("Welcome Note.md"), atomically: true, encoding: .utf8)
        try "# Work Meeting\n\nWork agenda."
            .write(to: workDir.appendingPathComponent("Meeting.md"), atomically: true, encoding: .utf8)
        try "# Personal Meeting\n\nPersonal agenda."
            .write(to: personalDir.appendingPathComponent("Meeting.md"), atomically: true, encoding: .utf8)

        let app = XCUIApplication()
        app.launchArguments += [
            "-LEAFSPAN_UITEST_WORKSPACE", vaultURL.path,
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US",
            "-ApplePersistenceIgnoreState", "YES"
        ]
        app.launch()

        let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"]
        func saveShot(_ name: String) throws {
            guard let shotDir, !shotDir.isEmpty else { return }
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent(name), options: .atomic)
        }

        let welcomeCard = libraryItem(app, filename: "Welcome Note.md")
        XCTAssertTrue(welcomeCard.waitForExistence(timeout: 10))
        welcomeCard.tap()

        let graphToolbarButton = app.buttons["leafspan.markdown.localGraph"]
        guard graphToolbarButton.waitForExistence(timeout: 6) else {
            throw XCTSkip("Regular-width Local Graph toolbar button only appears in regular size class")
        }
        graphToolbarButton.tap()

        let ambiguousSection = app.otherElements["leafspan.localGraph.ambiguousSection"]
        XCTAssertTrue(
            ambiguousSection.waitForExistence(timeout: 8),
            "Ambiguous-only note must display Ambiguous Links diagnostics instead of a blank popover"
        )
        let workCandidate = app.buttons["leafspan.localGraph.ambiguous.Meeting.Work/Meeting.md"]
        let personalCandidate = app.buttons["leafspan.localGraph.ambiguous.Meeting.Personal/Meeting.md"]
        XCTAssertTrue(workCandidate.waitForExistence(timeout: 4))
        XCTAssertTrue(personalCandidate.waitForExistence(timeout: 4))
        XCTAssertGreaterThanOrEqual(workCandidate.frame.height, 44)
        XCTAssertGreaterThanOrEqual(personalCandidate.frame.height, 44)

        try saveShot("ipad_local_graph_ambiguous.png")
        workCandidate.tap()

        let docTitle = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[cd] %@", "Meeting")).firstMatch
        XCTAssertTrue(docTitle.waitForExistence(timeout: 6))
    }

    @MainActor
    func testIPadVaultLinkHealthGatesCreateAndShowsEmptyRelinkState() throws {
        try "# Hub Note\n\nNeeds creation: [[MissingTopic]] and non-markdown: [[Board.leafnote]]."
            .write(to: vaultURL.appendingPathComponent("Hub Note.md"), atomically: true, encoding: .utf8)

        let app = XCUIApplication()
        app.launchArguments += [
            "-LEAFSPAN_UITEST_WORKSPACE", vaultURL.path,
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US",
            "-ApplePersistenceIgnoreState", "YES"
        ]
        app.launch()

        let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"]
        func saveShot(_ name: String) throws {
            guard let shotDir, !shotDir.isEmpty else { return }
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent(name), options: .atomic)
        }

        let hubCard = libraryItem(app, filename: "Hub Note.md")
        XCTAssertTrue(hubCard.waitForExistence(timeout: 10))
        hubCard.tap()

        let graphToolbarButton = app.buttons["leafspan.markdown.localGraph"]
        guard graphToolbarButton.waitForExistence(timeout: 6) else {
            throw XCTSkip("Regular-width Local Graph toolbar button only appears in regular size class")
        }
        graphToolbarButton.tap()

        let healthButton = app.buttons["leafspan.localGraph.health"]
        XCTAssertTrue(healthButton.waitForExistence(timeout: 6))
        healthButton.tap()

        let createMissing = app.buttons["leafspan.linkHealth.create.MissingTopic"]
        let relinkLeafnote = app.buttons["leafspan.linkHealth.relink.Board.leafnote"]
        let createLeafnote = app.buttons["leafspan.linkHealth.create.Board.leafnote"]
        XCTAssertTrue(createMissing.waitForExistence(timeout: 6))
        XCTAssertTrue(relinkLeafnote.waitForExistence(timeout: 4))
        XCTAssertFalse(createLeafnote.exists, "Non-Markdown broken links must not show Create button")

        createMissing.tap()
        let createdBanner = app.staticTexts["Created missing note"]
        XCTAssertTrue(createdBanner.waitForExistence(timeout: 5), "Create in Vault Link Health should keep user in triage with feedback")
        try saveShot("ipad_vault_link_health.png")

        relinkLeafnote.tap()
        let searchField = app.textFields["Search existing notes…"]
        XCTAssertTrue(searchField.waitForExistence(timeout: 4))
        searchField.tap()
        searchField.typeText("zzzzunmatched")
        let emptyState = app.staticTexts["No matching notes found."]
        XCTAssertTrue(emptyState.waitForExistence(timeout: 4))
        try saveShot("ipad_vault_link_health_relink_empty.png")

        let cancelRelink = app.buttons["leafspan.linkHealth.relinkCancel"]
        XCTAssertTrue(cancelRelink.waitForExistence(timeout: 4))
        cancelRelink.tap()

        // Tapping Relink twice on the same row toggles the relink card open and closed.
        relinkLeafnote.tap()
        let toggledSearchField = app.textFields["Search existing notes…"]
        XCTAssertTrue(toggledSearchField.waitForExistence(timeout: 4))
        relinkLeafnote.tap()
        XCTAssertFalse(toggledSearchField.waitForExistence(timeout: 2), "Second tap on active Relink button should toggle card closed")

        relinkLeafnote.tap()
        let secondSearchField = app.textFields["Search existing notes…"]
        XCTAssertTrue(secondSearchField.waitForExistence(timeout: 4))
        secondSearchField.tap()
        secondSearchField.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8) + "MissingTopic")
        let missingCandidate = app.buttons.matching(NSPredicate(format: "label CONTAINS[cd] %@", "MissingTopic")).firstMatch
        XCTAssertTrue(missingCandidate.waitForExistence(timeout: 4))
        missingCandidate.tap()
        let relinkedBanner = app.staticTexts["Relinked link"]
        XCTAssertTrue(relinkedBanner.waitForExistence(timeout: 5), "Relink in Vault Link Health should show confirmation feedback")
        try saveShot("ipad_vault_link_health_relinked.png")
    }

    @MainActor
    func testCompanionPaneHeaderCloseAndSwitcherToggle() throws {
        let app = launchApp()

        func saveShot(_ name: String) throws {
            guard let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty else { return }
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent(name), options: .atomic)
        }

        let welcomeCard = libraryItem(app, filename: "Welcome Note.md")
        XCTAssertTrue(welcomeCard.waitForExistence(timeout: 10))
        welcomeCard.tap()

        let docMenu = app.buttons["leafspan.host.documentMenu"]
        XCTAssertTrue(docMenu.waitForExistence(timeout: 6))
        docMenu.tap()

        let chooseCompanion = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[cd] %@ OR label CONTAINS[cd] %@", "Choose Companion", "选择伴随文档")
        ).firstMatch
        XCTAssertTrue(chooseCompanion.waitForExistence(timeout: 4))
        chooseCompanion.tap()

        let companionItem = app.buttons["leafspan.companionPicker.item.Sample Paper.pdf"]
        guard companionItem.waitForExistence(timeout: 6) else {
            throw XCTSkip("Seeded Sample Paper.pdf not found in companion picker")
        }
        companionItem.tap()

        let companionClose = app.buttons["leafspan.companion.close"]
        XCTAssertTrue(companionClose.waitForExistence(timeout: 8), "Companion pane must expose a dedicated close button")
        XCTAssertTrue(companionClose.isHittable)

        try saveShot("ipad_companion_header_split.png")

        // Verify Document Switcher companion toggle closes active companion
        let switcher = app.buttons["leafspan.host.documentSwitcher"]
        XCTAssertTrue(switcher.waitForExistence(timeout: 4))
        switcher.tap()

        let toggleCompanionBtn = app.buttons["leafspan.documentSwitcher.setCompanion.Sample Paper.pdf"]
        if toggleCompanionBtn.waitForExistence(timeout: 4) {
            toggleCompanionBtn.tap()
            XCTAssertFalse(companionClose.waitForExistence(timeout: 2), "Tapping active companion toggle in Document Switcher must close companion")

            // Re-open via Document Switcher and close directly via companion header X button
            switcher.tap()
            XCTAssertTrue(toggleCompanionBtn.waitForExistence(timeout: 4))
            toggleCompanionBtn.tap()
            XCTAssertTrue(companionClose.waitForExistence(timeout: 6))
        }

        companionClose.tap()
        XCTAssertFalse(companionClose.waitForExistence(timeout: 2), "Tapping companion close button must exit split view")
        try saveShot("ipad_companion_closed.png")
    }

    @MainActor
    func testShortNotesFeedHitTargetsAndSingleNoteMergeGuard() throws {
        let shortNotesDir = vaultURL.appendingPathComponent("Short Notes", isDirectory: true)
        try FileManager.default.createDirectory(at: shortNotesDir, withIntermediateDirectories: true)
        let singleFilename = "2026-12-26-140000.md"
        try """
        ---
        type: short-note
        created: 2026-12-26T06:00:00Z
        pinned: true
        source: voice-ipad
        tags: ["SwiftUI", "DesignSystem"]
        ---

        Single pinned voice short note verifying 44pt Pin/Promote targets and single-note merge guard.
        """.write(to: shortNotesDir.appendingPathComponent(singleFilename), atomically: true, encoding: .utf8)

        let app = launchApp()

        func saveShot(_ name: String) throws {
            guard let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty else { return }
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent(name), options: .atomic)
        }

        let shortNotesSection = app.buttons.matching(
            NSPredicate(format: "label == %@ OR label == %@", "Short Notes", "短笔记")
        ).firstMatch
        XCTAssertTrue(shortNotesSection.waitForExistence(timeout: 10))
        shortNotesSection.tap()

        let card = app.buttons["leafspan.shortNotes.card.\(singleFilename)"]
        XCTAssertTrue(card.waitForExistence(timeout: 8))

        let pinBtn = app.buttons["leafspan.shortNotes.pin.\(singleFilename)"]
        let promoteBtn = app.buttons["leafspan.shortNotes.promote.\(singleFilename)"]
        XCTAssertTrue(pinBtn.waitForExistence(timeout: 4))
        XCTAssertTrue(promoteBtn.waitForExistence(timeout: 4))
        XCTAssertGreaterThanOrEqual(pinBtn.frame.width, 43.5)
        XCTAssertGreaterThanOrEqual(pinBtn.frame.height, 43.5)
        XCTAssertGreaterThanOrEqual(promoteBtn.frame.width, 43.5)
        XCTAssertGreaterThanOrEqual(promoteBtn.frame.height, 43.5)

        let startMergeBtn = app.buttons["leafspan.shortNotes.startMerge"]
        XCTAssertFalse(startMergeBtn.exists, "Merge toolbar button must be hidden when fewer than 2 short notes exist")

        try saveShot("ipad_short_notes_single.png")

        card.press(forDuration: 0.8)
        let pinContextMenuBtn = app.buttons.matching(
            NSPredicate(format: "label == %@ OR label == %@", "Unpin", "取消置顶")
        ).firstMatch
        XCTAssertTrue(pinContextMenuBtn.waitForExistence(timeout: 4))
        let selectToMergeMenuBtn = app.buttons.matching(
            NSPredicate(format: "label == %@ OR label == %@", "Select to Merge", "选择合并")
        ).firstMatch
        XCTAssertFalse(selectToMergeMenuBtn.exists, "Context menu must not offer Select to Merge with only 1 short note")

        // Dismiss context menu and capture a second short note via Quick Note to verify Merge unlocks cleanly
        app.tap()
        let voiceCaptureFAB = app.buttons["leafspan.library.voiceCaptureFAB"]
        if voiceCaptureFAB.waitForExistence(timeout: 3) {
            XCTAssertGreaterThanOrEqual(voiceCaptureFAB.frame.width, 43.5, "Voice Capture FAB must expose button trait and meet 44pt width target")
            XCTAssertGreaterThanOrEqual(voiceCaptureFAB.frame.height, 43.5, "Voice Capture FAB must expose button trait and meet 44pt height target")
        }
        let newMenu = app.buttons["leafspan.library.newMenu"]
        if newMenu.waitForExistence(timeout: 4) {
            newMenu.tap()
            let quickCaptureBtn = app.buttons["leafspan.library.quickCapture"]
            if quickCaptureBtn.waitForExistence(timeout: 4) {
                quickCaptureBtn.tap()
                let textView = app.textViews.firstMatch
                XCTAssertTrue(textView.waitForExistence(timeout: 4))

                for identifier in [
                    "leafspan.quickCapture.voiceToggle",
                    "leafspan.quickCapture.tagsToggle",
                    "leafspan.quickCapture.save",
                    "leafspan.quickCapture.open"
                ] {
                    let btn = app.buttons[identifier]
                    XCTAssertTrue(btn.waitForExistence(timeout: 3), "\(identifier) must exist in Quick Capture bar")
                    XCTAssertGreaterThanOrEqual(btn.frame.width, 43.5, "\(identifier) must meet 44pt width target")
                    XCTAssertGreaterThanOrEqual(btn.frame.height, 43.5, "\(identifier) must meet 44pt height target")
                }
                try saveShot("ipad_quick_capture_44pt.png")

                textView.tap()
                textView.typeText("Second short note #Architecture")
                let saveBtn = app.buttons["leafspan.quickCapture.save"]
                XCTAssertTrue(saveBtn.waitForExistence(timeout: 4))
                saveBtn.tap()
                XCTAssertTrue(startMergeBtn.waitForExistence(timeout: 8), "Merge button must appear once 2 short notes exist")
                try saveShot("ipad_short_notes_multi.png")
            }
        }
    }

    @MainActor
    func testLiveMarkdownTableEditor44ptTargetsAndRoundTrip() throws {
        let tableNote = """
        # Table Audit Note

        | Feature | Status |
        | --- | --- |
        | Table Sheet | Draft |
        """
        try tableNote.write(to: vaultURL.appendingPathComponent("Table Audit.md"), atomically: true, encoding: .utf8)

        let app = launchApp()

        func saveShot(_ name: String) throws {
            guard let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty else { return }
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent(name), options: .atomic)
        }

        let item = libraryItem(app, filename: "Table Audit.md")
        XCTAssertTrue(item.waitForExistence(timeout: 10), "Seeded table note must appear in Library")
        item.tap()

        let editTableBtn = app.buttons["leafspan.liveRichBlock.editTable"]
        XCTAssertTrue(editTableBtn.waitForExistence(timeout: 10), "Edit Table button must appear on live table card")
        XCTAssertGreaterThanOrEqual(editTableBtn.frame.height, 43.5, "Edit Table button must meet 44pt height target")

        let copyBtn = app.buttons["leafspan.liveRichBlock.copy"]
        XCTAssertTrue(copyBtn.exists)
        XCTAssertGreaterThanOrEqual(copyBtn.frame.width, 43.5)
        XCTAssertGreaterThanOrEqual(copyBtn.frame.height, 43.5)

        let sourceBtn = app.buttons["leafspan.liveRichBlock.toggleSource"]
        XCTAssertTrue(sourceBtn.exists)
        XCTAssertGreaterThanOrEqual(sourceBtn.frame.height, 43.5)

        try saveShot("ipad_live_table_card_44pt.png")

        editTableBtn.tap()

        let alignBtn = app.buttons["leafspan.tableEditor.col.align.0"]
        XCTAssertTrue(alignBtn.waitForExistence(timeout: 6), "Visual Table Editor alignment button must appear")

        for identifier in [
            "leafspan.tableEditor.col.align.0",
            "leafspan.tableEditor.col.remove.0",
            "leafspan.tableEditor.removeRow.0"
        ] {
            let btn = app.buttons[identifier]
            XCTAssertTrue(btn.exists, "\(identifier) must exist")
            XCTAssertGreaterThanOrEqual(btn.frame.width, 43.5, "\(identifier) must meet 44pt width target")
            XCTAssertGreaterThanOrEqual(btn.frame.height, 43.5, "\(identifier) must meet 44pt height target")
        }

        let addRowBtn = app.buttons["leafspan.tableEditor.addRow"]
        let addColBtn = app.buttons["leafspan.tableEditor.addColumn"]
        XCTAssertTrue(addRowBtn.exists)
        XCTAssertTrue(addColBtn.exists)
        XCTAssertGreaterThanOrEqual(addRowBtn.frame.height, 43.5)
        XCTAssertGreaterThanOrEqual(addColBtn.frame.height, 43.5)

        alignBtn.tap()
        addRowBtn.tap()
        try saveShot("ipad_table_editor_44pt.png")

        let applyBtn = app.buttons["leafspan.tableEditor.apply"]
        XCTAssertTrue(applyBtn.exists)
        applyBtn.tap()

        XCTAssertTrue(editTableBtn.waitForExistence(timeout: 6), "Inline table card must remain visible after applying edit")
        try saveShot("ipad_live_table_after_apply.png")
    }

    @MainActor
    func testShortNotesFeedEvictedCloudBannerVisibility() throws {
        let shortNotesDir = vaultURL.appendingPathComponent("Short Notes", isDirectory: true)
        try FileManager.default.createDirectory(at: shortNotesDir, withIntermediateDirectories: true)
        let localFilename = "2026-12-28-100000.md"
        try """
        ---
        type: short-note
        created: 2026-12-28T02:00:00Z
        pinned: false
        tags: ["cloud"]
        ---

        Materialized short note visible beside iCloud placeholder banner.
        """.write(to: shortNotesDir.appendingPathComponent(localFilename), atomically: true, encoding: .utf8)
        try Data("icloud-placeholder".utf8).write(
            to: shortNotesDir.appendingPathComponent(".2026-12-28-090000.md.icloud")
        )

        let app = launchApp()

        let shortNotesSection = app.buttons.matching(
            NSPredicate(format: "label == %@ OR label == %@ OR label == %@", "Short Notes", "短笔记", "ショートノート")
        ).firstMatch
        XCTAssertTrue(shortNotesSection.waitForExistence(timeout: 10))
        shortNotesSection.tap()

        let card = app.buttons["leafspan.shortNotes.card.\(localFilename)"]
        XCTAssertTrue(card.waitForExistence(timeout: 8))

        let downloadBtn = app.buttons["leafspan.shortNotes.downloadEvicted"]
        XCTAssertTrue(downloadBtn.waitForExistence(timeout: 8), "Evicted iCloud short note banner must be visible")

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("ipad_short_notes_evicted_banner.png"), options: .atomic)
        }
    }

    @MainActor
    func testVersionHistorySnapshotRestoreAndReload() throws {
        let app = launchApp()

        let welcomeItem = libraryItem(app, filename: "Welcome Note.md")
        XCTAssertTrue(welcomeItem.waitForExistence(timeout: 10))
        welcomeItem.tap()

        let editor = app.textViews["Markdown Editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        let originalText = (editor.value as? String) ?? ""
        XCTAssertTrue(originalText.contains("Seeded workspace note for UI acceptance."))

        let docMenu = app.buttons["Document"]
        XCTAssertTrue(docMenu.waitForExistence(timeout: 5))
        docMenu.tap()

        let docInfoButton = app.buttons["Document Info"]
        XCTAssertTrue(docInfoButton.waitForExistence(timeout: 5))
        docInfoButton.tap()

        let versionHistoryButton = app.buttons["leafspan.docInfo.versionHistory"]
        XCTAssertTrue(versionHistoryButton.waitForExistence(timeout: 5))
        versionHistoryButton.tap()

        let saveSnapshot = app.buttons["leafspan.versionHistory.saveSnapshot"]
        XCTAssertTrue(saveSnapshot.waitForExistence(timeout: 5))
        saveSnapshot.tap()

        let snapshotRow = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH 'leafspan.versionHistory.row.'")
        ).firstMatch
        XCTAssertTrue(snapshotRow.waitForExistence(timeout: 6))

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("ipad_version_history_list.png"), options: .atomic)
        }

        let vhDone = app.buttons["leafspan.versionHistory.done"]
        XCTAssertTrue(vhDone.waitForExistence(timeout: 4))
        vhDone.tap()

        let docInfoDone = app.buttons["leafspan.docInfo.done"]
        XCTAssertTrue(docInfoDone.waitForExistence(timeout: 4))
        docInfoDone.tap()

        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.tap()
        editor.typeText("\nEdited line before restore")
        // Allow autosave or test dirty-draft reload directly
        Thread.sleep(forTimeInterval: 0.8)

        XCTAssertTrue(docMenu.waitForExistence(timeout: 5))
        docMenu.tap()
        XCTAssertTrue(docInfoButton.waitForExistence(timeout: 5))
        docInfoButton.tap()
        XCTAssertTrue(versionHistoryButton.waitForExistence(timeout: 5))
        versionHistoryButton.tap()

        let targetRow = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH 'leafspan.versionHistory.row.'")
        ).allElementsBoundByIndex.last
        XCTAssertNotNil(targetRow)
        targetRow?.tap()

        let restoreButton = app.buttons["leafspan.versionHistory.restore"]
        XCTAssertTrue(restoreButton.waitForExistence(timeout: 5))
        restoreButton.tap()

        let confirmRestore = app.buttons["Restore Version"]
        XCTAssertTrue(confirmRestore.waitForExistence(timeout: 5))
        confirmRestore.tap()

        XCTAssertTrue(vhDone.waitForExistence(timeout: 6))
        vhDone.tap()

        XCTAssertTrue(docInfoDone.waitForExistence(timeout: 5))
        docInfoDone.tap()

        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        let deadline = Date().addingTimeInterval(4)
        var restoredValue = (editor.value as? String) ?? ""
        while restoredValue.contains("Edited line before restore") && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.2)
            restoredValue = (editor.value as? String) ?? ""
        }
        XCTAssertFalse(restoredValue.contains("Edited line before restore"), "Open editor must reload restored version")
        XCTAssertTrue(restoredValue.contains("Seeded workspace note for UI acceptance."))

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("ipad_version_history_restored.png"), options: .atomic)
        }
    }

    @MainActor
    func testAudioTimelineCloudRetryAndDeleteConfirmationLoop() throws {
        let audioDir = vaultURL
            .appendingPathComponent("Architecture Sketch.leafnote", isDirectory: true)
            .appendingPathComponent("audio", isDirectory: true)
        try FileManager.default.createDirectory(at: audioDir, withIntermediateDirectories: true)
        let manifestJSON = """
        {
          "markers": [
            {
              "createdAt": "2026-12-28T10:00:00Z",
              "id": "m-ui-1",
              "label": "Intro",
              "pageIndex": 0,
              "recordingID": "rec-ui-1",
              "timestampSeconds": 12
            }
          ],
          "recordings": [
            {
              "createdAt": "2026-12-28T10:00:00Z",
              "durationSeconds": 45,
              "fileName": "rec-ui-1.m4a",
              "id": "rec-ui-1",
              "title": "Lecture 1"
            }
          ],
          "schemaVersion": 1
        }
        """
        try Data(manifestJSON.utf8).write(to: audioDir.appendingPathComponent("timeline.json"))
        try Data("stub".utf8).write(to: audioDir.appendingPathComponent(".rec-ui-1.m4a.icloud"))

        let app = launchApp()
        let handCard = libraryItem(app, filename: "Architecture Sketch.leafnote")
        XCTAssertTrue(handCard.waitForExistence(timeout: 10))
        handCard.tap()

        let audioToggle = app.buttons["leafspan.handwritten.audioToggle"]
        XCTAssertTrue(audioToggle.waitForExistence(timeout: 8))
        audioToggle.tap()

        let playButton = app.buttons["leafspan.handwritten.audio.play"]
        XCTAssertTrue(playButton.waitForExistence(timeout: 5))
        playButton.tap()

        let retryButton = app.buttons["leafspan.handwritten.audio.retry"]
        XCTAssertTrue(retryButton.waitForExistence(timeout: 5), "Cloud placeholder playback error should expose Retry button")

        let listButton = app.buttons["leafspan.handwritten.audio.list"]
        XCTAssertTrue(listButton.waitForExistence(timeout: 5))
        listButton.tap()

        let deleteButton = app.buttons["leafspan.handwritten.audio.delete.rec-ui-1"]
        XCTAssertTrue(deleteButton.waitForExistence(timeout: 5))

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("audio_timeline_cloud_retry.png"), options: .atomic)
        }

        deleteButton.tap()
        let confirmTitle = app.staticTexts["Delete Recording?"]
        XCTAssertTrue(confirmTitle.waitForExistence(timeout: 4), "Deleting a recording must ask for confirmation first")

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("audio_timeline_delete_confirm.png"), options: .atomic)
        }

        let cancelButton = app.alerts.buttons["Cancel"]
        XCTAssertTrue(cancelButton.waitForExistence(timeout: 3))
        cancelButton.tap()
        XCTAssertTrue(deleteButton.waitForExistence(timeout: 4), "Cancelling delete dialog must keep recording")

        deleteButton.tap()
        let confirmDelete = app.alerts.buttons["Delete"]
        XCTAssertTrue(confirmDelete.waitForExistence(timeout: 4))
        confirmDelete.tap()
        XCTAssertFalse(deleteButton.waitForExistence(timeout: 2), "Confirming delete must remove recording from list")
    }

    @MainActor
    func testPDFPageManagerDeleteConfirmationAndMutationLoop() throws {
        let app = launchApp()
        let pdfCard = libraryItem(app, filename: "Sample Paper.pdf")
        XCTAssertTrue(pdfCard.waitForExistence(timeout: 10), "Seeded Sample Paper.pdf should appear in Library")
        pdfCard.tap()

        let pageManagerButton = app.buttons["leafspan.pdf.pageManager"]
        let moreButton = app.buttons["leafspan.pdf.more"]
        if !pageManagerButton.waitForExistence(timeout: 3) && !moreButton.waitForExistence(timeout: 1) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap()
        }
        let pageManagerHittable = pageManagerButton.waitForExistence(timeout: 6) && (
            pageManagerButton.isHittable
                || XCTWaiter.wait(
                    for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == true"), object: pageManagerButton)],
                    timeout: 4
                ) == .completed
        )
        if pageManagerHittable {
            XCTAssertGreaterThanOrEqual(pageManagerButton.frame.width, 43.5, "Page Manager button must meet 44pt width target")
            XCTAssertGreaterThanOrEqual(pageManagerButton.frame.height, 43.5, "Page Manager button must meet 44pt height target")
            pageManagerButton.tap()
        } else {
            XCTAssertTrue(moreButton.waitForExistence(timeout: 6), "PDF More menu should be reachable")
            moreButton.tap()
            let pageManagerMenuItem = app.buttons["leafspan.pdf.pageManager.menuItem"]
            XCTAssertTrue(pageManagerMenuItem.waitForExistence(timeout: 4))
            pageManagerMenuItem.tap()
        }

        let page1 = app.buttons["leafspan.pdf.pageManager.page.1"]
        let page2 = app.buttons["leafspan.pdf.pageManager.page.2"]
        XCTAssertTrue(page1.waitForExistence(timeout: 5))
        XCTAssertTrue(page2.waitForExistence(timeout: 5))

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("pdf_page_manager_grid.png"), options: .atomic)
        }

        page2.press(forDuration: 0.7)
        let deleteMenuButton = app.buttons["Delete Page"]
        XCTAssertTrue(deleteMenuButton.waitForExistence(timeout: 4), "Context menu should offer Delete Page on multi-page PDF")
        deleteMenuButton.tap()

        let confirmDelete = app.alerts.buttons["leafspan.pdf.pageManager.confirmDelete"].firstMatch
        XCTAssertTrue(confirmDelete.waitForExistence(timeout: 4), "Deleting a PDF page must ask for confirmation first")

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("pdf_page_manager_delete_confirm.png"), options: .atomic)
        }

        let cancelButton = app.alerts.buttons["Cancel"]
        XCTAssertTrue(cancelButton.waitForExistence(timeout: 3))
        cancelButton.tap()
        XCTAssertTrue(page2.waitForExistence(timeout: 4), "Cancelling delete dialog must keep page 2")

        page2.press(forDuration: 0.7)
        XCTAssertTrue(deleteMenuButton.waitForExistence(timeout: 4))
        deleteMenuButton.tap()
        XCTAssertTrue(confirmDelete.waitForExistence(timeout: 4))
        confirmDelete.tap()

        XCTAssertFalse(page2.waitForExistence(timeout: 3), "Confirming delete must remove page 2")
        XCTAssertTrue(page1.exists, "Page 1 must remain after deleting page 2")

        let doneButton = app.buttons["leafspan.pdf.pageManager.done"]
        XCTAssertTrue(doneButton.waitForExistence(timeout: 3))
        doneButton.tap()
        XCTAssertTrue(
            pageManagerButton.waitForExistence(timeout: 5) || moreButton.waitForExistence(timeout: 2),
            "Closing Page Manager must return to PDF reader"
        )
    }

    func testRecentlyDeletedDisplaysLockedBadgeAndNavigatesCleanly() throws {
        let trashRoot = vaultURL
            .appendingPathComponent(".leafspan", isDirectory: true)
            .appendingPathComponent("document-trash", isDirectory: true)
        let lockedID = "11111111-1111-1111-1111-111111111111"
        let publicID = "22222222-2222-2222-2222-222222222222"

        let lockedDir = trashRoot.appendingPathComponent(lockedID, isDirectory: true)
        let publicDir = trashRoot.appendingPathComponent(publicID, isDirectory: true)
        try FileManager.default.createDirectory(at: lockedDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: publicDir, withIntermediateDirectories: true)

        try Data("# Locked Secret\nConfidential".utf8).write(to: lockedDir.appendingPathComponent("Locked Secret.md"))
        try Data("# Public Draft\nOrdinary text".utf8).write(to: publicDir.appendingPathComponent("Public Draft.md"))

        let lockedManifest = """
        {
          "byteSize" : 30,
          "id" : "\(lockedID)",
          "isDirectory" : false,
          "itemName" : "Locked Secret.md",
          "kind" : "markdown",
          "lockedRelativePaths" : [
            ""
          ],
          "originalRelativePath" : "Vault/Locked Secret.md",
          "trashedAt" : "2026-12-29T03:00:00Z"
        }
        """
        let publicManifest = """
        {
          "byteSize" : 28,
          "id" : "\(publicID)",
          "isDirectory" : false,
          "itemName" : "Public Draft.md",
          "kind" : "markdown",
          "originalRelativePath" : "Public Draft.md",
          "trashedAt" : "2026-12-29T02:00:00Z"
        }
        """
        try Data(lockedManifest.utf8).write(to: lockedDir.appendingPathComponent("manifest.json"))
        try Data(publicManifest.utf8).write(to: publicDir.appendingPathComponent("manifest.json"))

        let app = launchApp()
        let settingsBtn = app.buttons["Settings"]
        if settingsBtn.waitForExistence(timeout: 6) {
            settingsBtn.tap()
        } else {
            let moreBtn = app.buttons["More"]
            XCTAssertTrue(moreBtn.waitForExistence(timeout: 5))
            moreBtn.tap()
            let menuSettings = app.buttons["Settings"]
            XCTAssertTrue(menuSettings.waitForExistence(timeout: 5))
            menuSettings.tap()
        }

        let recentlyDeletedCell = app.buttons["leafspan.settings.recentlyDeleted"]
        for _ in 0..<4 where !recentlyDeletedCell.exists || !recentlyDeletedCell.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(recentlyDeletedCell.waitForExistence(timeout: 6), "Recently Deleted row must appear in Settings")
        recentlyDeletedCell.tap()

        let navTitle = app.navigationBars["Recently Deleted"]
        XCTAssertTrue(navTitle.waitForExistence(timeout: 6), "Recently Deleted screen must open")

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("recently_deleted_list.png"), options: .atomic)
        }

        let lockedRowText = app.staticTexts["Locked Secret.md"]
        let publicRowText = app.staticTexts["Public Draft.md"]
        XCTAssertTrue(
            lockedRowText.waitForExistence(timeout: 6),
            "Locked trashed item must be listed; visible texts: \(app.staticTexts.allElementsBoundByIndex.map(\.label))"
        )
        XCTAssertTrue(publicRowText.waitForExistence(timeout: 6), "Unlocked trashed item must be listed")
        XCTAssertTrue(app.images["Locked"].exists, "Locked trashed item must display lock badge")

        let emptyTrashButton = app.buttons["leafspan.trash.empty"]
        XCTAssertTrue(emptyTrashButton.waitForExistence(timeout: 4))
        XCTAssertTrue(emptyTrashButton.isHittable)

        emptyTrashButton.tap()
        let cancelBtn = app.alerts.buttons["Cancel"]
        XCTAssertTrue(cancelBtn.waitForExistence(timeout: 4))
        cancelBtn.tap()

        // Navigate back to Settings and close cleanly.
        let backBtn = app.navigationBars.buttons.element(boundBy: 0)
        XCTAssertTrue(backBtn.waitForExistence(timeout: 4))
        backBtn.tap()
        let doneSettings = app.buttons["leafspan.settings.done"]
        XCTAssertTrue(doneSettings.waitForExistence(timeout: 5))
        doneSettings.tap()
    }

    @MainActor
    func testAppLockCoversRootAndShowsAccessibleUnlockOverlay() throws {
        let app = XCUIApplication()
        app.launchArguments += [
            "-LEAFSPAN_UITEST_WORKSPACE", vaultURL.path,
            "-LEAFSPAN_UITEST_APP_LOCK",
            "-ApplePersistenceIgnoreState", "YES"
        ]
        app.launch()

        let lockedOverlay = app.otherElements["leafspan.appLock.lockedOverlay"]
        let unlockButton = app.buttons["leafspan.appLock.unlockButton"]
        XCTAssertTrue(unlockButton.waitForExistence(timeout: 10), "Window-level App Lock unlock button must appear on cold start when App Lock is enabled")
        XCTAssertTrue(unlockButton.isHittable, "Unlock button in top-level overlay window must be hittable")
        XCTAssertGreaterThanOrEqual(unlockButton.frame.height, 44, "Unlock button must meet 44pt minimum hit target")
        XCTAssertTrue(lockedOverlay.exists || app.staticTexts["Leafspan is Locked"].exists, "Locked screen copy must be visible")

        // Underlying workspace controls must not be hittable through the top-level overlay window.
        let newMenu = app.buttons["leafspan.library.newMenu"]
        XCTAssertFalse(newMenu.isHittable, "Library controls must not be hittable beneath App Lock window")

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("app_lock_overlay_window.png"), options: .atomic)
        }
    }

    @MainActor
    func testMarkdownExportFlushesLiveEditAndRendersSheetCleanly() throws {
        let app = launchApp()

        let welcomeItem = libraryItem(app, filename: "Welcome Note.md")
        XCTAssertTrue(welcomeItem.waitForExistence(timeout: 10))
        welcomeItem.tap()

        let editor = app.textViews["Markdown Editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        editor.tap()
        let liveMarker = "LiveBufferExportToken"
        editor.typeText("\n\(liveMarker)")

        let docMenu = app.buttons["Document"]
        XCTAssertTrue(docMenu.waitForExistence(timeout: 5))
        docMenu.tap()

        let exportMenuButton = app.buttons["leafspan.host.markdownExport"]
        XCTAssertTrue(exportMenuButton.waitForExistence(timeout: 5))
        exportMenuButton.tap()

        let formatPicker = app.segmentedControls["leafspan.markdown.export.format"]
        XCTAssertTrue(formatPicker.waitForExistence(timeout: 5))
        let shareButton = app.buttons["leafspan.markdown.export.shareButton"]
        XCTAssertTrue(shareButton.waitForExistence(timeout: 5))
        let printButton = app.buttons["leafspan.markdown.export.printButton"]
        XCTAssertTrue(printButton.waitForExistence(timeout: 5))
        let doneButton = app.buttons["leafspan.markdown.export.done"]
        XCTAssertTrue(doneButton.waitForExistence(timeout: 5))

        // Switch to HTML format and toggle dark appearance to verify controls respond cleanly.
        let htmlSegment = formatPicker.buttons["HTML"]
        XCTAssertTrue(htmlSegment.waitForExistence(timeout: 3))
        htmlSegment.tap()

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("markdown_export_sheet.png"), options: .atomic)
        }

        XCTAssertTrue(shareButton.isHittable)
        shareButton.tap()

        // Verify activity share sheet appears without export error.
        let closeShare = app.buttons["Close"]
        let activitySheet = app.otherElements["ActivityListView"]
        XCTAssertTrue(
            activitySheet.waitForExistence(timeout: 8) || closeShare.waitForExistence(timeout: 3),
            "HTML export share sheet should present cleanly after flushing live edits"
        )
        if closeShare.exists && closeShare.isHittable {
            closeShare.tap()
        } else {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.1)).tap()
        }

        XCTAssertTrue(doneButton.waitForExistence(timeout: 5))
        doneButton.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
    }

    @MainActor
    func testLockedNoteHidesDocumentInfoInSwitcherAndToolbarMenu() throws {
        let lockedPDFURL = vaultURL.appendingPathComponent("Sample Paper.pdf")
        let app = XCUIApplication()
        app.launchArguments += [
            "-LEAFSPAN_UITEST_WORKSPACE", vaultURL.path,
            "-LEAFSPAN_UITEST_LOCKED_PATHS", lockedPDFURL.path,
            "-ApplePersistenceIgnoreState", "YES"
        ]
        app.launch()

        func saveShot(_ name: String) throws {
            guard let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty else { return }
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent(name), options: .atomic)
        }

        // 1. Unlocked Welcome Note: Document Switcher shows Document Info & Quick Open
        let welcomeItem = libraryItem(app, filename: "Welcome Note.md")
        XCTAssertTrue(welcomeItem.waitForExistence(timeout: 10), "Seeded Welcome Note should appear in Library")
        welcomeItem.tap()

        let switcherButton = app.buttons["leafspan.host.documentSwitcher"]
        XCTAssertTrue(switcherButton.waitForExistence(timeout: 8))
        switcherButton.tap()

        let quickOpenButton = app.buttons["leafspan.documentSwitcher.quickOpen"]
        let docInfoButton = app.buttons["leafspan.documentSwitcher.documentInfo"]
        XCTAssertTrue(quickOpenButton.waitForExistence(timeout: 5))
        XCTAssertTrue(docInfoButton.waitForExistence(timeout: 5), "Unlocked note must expose Document Info in Document Switcher")
        XCTAssertGreaterThanOrEqual(docInfoButton.frame.height, 42.0)
        try saveShot("unlocked_switcher_popover.png")

        // Dismiss popover by tapping outside
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertFalse(quickOpenButton.waitForExistence(timeout: 2))

        // 2. Return to Library and open locked Sample Paper.pdf
        let backButton = app.buttons["leafspan.host.backToLibrary"]
        XCTAssertTrue(backButton.waitForExistence(timeout: 6))
        backButton.tap()

        let lockedPDFItem = libraryItem(app, filename: "Sample Paper.pdf")
        XCTAssertTrue(lockedPDFItem.waitForExistence(timeout: 8))
        lockedPDFItem.tap()
        try saveShot("after_tapping_locked_pdf.png")

        let gateOverlay = app.descendants(matching: .any)["leafspan.noteLock.gateOverlay"]
        let unlockBtn = app.buttons["leafspan.noteLock.unlockButton"]
        XCTAssertTrue(unlockBtn.waitForExistence(timeout: 8) || gateOverlay.waitForExistence(timeout: 4))

        // Document Switcher on locked note must hide Document Info while keeping Quick Open
        XCTAssertTrue(switcherButton.waitForExistence(timeout: 6))
        switcherButton.tap()
        XCTAssertTrue(quickOpenButton.waitForExistence(timeout: 5))
        XCTAssertFalse(docInfoButton.exists, "Locked note must not show Document Info in Document Switcher")
        try saveShot("locked_switcher_popover.png")

        app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertFalse(quickOpenButton.waitForExistence(timeout: 2))

        // Toolbar Document Menu on locked note must also omit Document Info & Links & Backlinks
        let docMenu = app.buttons["leafspan.host.documentMenu"]
        XCTAssertTrue(docMenu.waitForExistence(timeout: 5))
        docMenu.tap()
        XCTAssertFalse(app.buttons["Document Info"].exists, "Locked note toolbar menu must hide Document Info")
        XCTAssertFalse(app.buttons["Links & Backlinks"].exists, "Locked note toolbar menu must hide Links & Backlinks")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()

        XCTAssertTrue(backButton.waitForExistence(timeout: 6))
        backButton.tap()
        XCTAssertTrue(libraryItem(app, filename: "Welcome Note.md").waitForExistence(timeout: 8))
    }

    @MainActor
    func testShortNotesFilteredBatchSelectAllScopesToVisibleNotes() throws {
        let shortNotesDir = vaultURL.appendingPathComponent("Short Notes", isDirectory: true)
        try FileManager.default.createDirectory(at: shortNotesDir, withIntermediateDirectories: true)

        let pinnedFile = "2026-12-29-100000.md"
        let voiceFile = "2026-12-29-100100.md"
        let plainFile = "2026-12-29-100200.md"

        try """
        ---
        type: short-note
        created: 2026-12-29T10:00:00Z
        pinned: true
        tags: ["Work"]
        ---

        Pinned work short note for batch selection scope verification.
        """.write(to: shortNotesDir.appendingPathComponent(pinnedFile), atomically: true, encoding: .utf8)

        try """
        ---
        type: short-note
        created: 2026-12-29T10:01:00Z
        pinned: false
        source: voice-ipad
        tags: ["Inbox"]
        ---

        Voice inbox short note that must remain untouched.
        """.write(to: shortNotesDir.appendingPathComponent(voiceFile), atomically: true, encoding: .utf8)

        try """
        ---
        type: short-note
        created: 2026-12-29T10:02:00Z
        pinned: false
        tags: ["Work"]
        ---

        Unpinned work short note that must remain untouched.
        """.write(to: shortNotesDir.appendingPathComponent(plainFile), atomically: true, encoding: .utf8)

        let app = launchApp()

        func saveShot(_ name: String) throws {
            guard let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty else { return }
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent(name), options: .atomic)
        }

        let shortNotesSection = app.buttons.matching(
            NSPredicate(format: "label == %@ OR label == %@", "Short Notes", "短笔记")
        ).firstMatch
        XCTAssertTrue(shortNotesSection.waitForExistence(timeout: 10))
        shortNotesSection.tap()

        let pinnedCard = app.buttons["leafspan.shortNotes.card.\(pinnedFile)"]
        let voiceCard = app.buttons["leafspan.shortNotes.card.\(voiceFile)"]
        let plainCard = app.buttons["leafspan.shortNotes.card.\(plainFile)"]
        XCTAssertTrue(pinnedCard.waitForExistence(timeout: 8))
        XCTAssertTrue(voiceCard.waitForExistence(timeout: 4))
        XCTAssertTrue(plainCard.waitForExistence(timeout: 4))

        // Filter to Pinned only (1 visible note out of 3)
        let pinnedChip = app.buttons.matching(
            NSPredicate(format: "label == %@ OR label == %@", "Pinned", "已置顶")
        ).firstMatch
        XCTAssertTrue(pinnedChip.waitForExistence(timeout: 4))
        pinnedChip.tap()

        XCTAssertTrue(pinnedCard.waitForExistence(timeout: 4))
        XCTAssertFalse(voiceCard.exists)
        XCTAssertFalse(plainCard.exists)
        try saveShot("short_notes_filtered.png")

        // Enter batch selection mode and tap Select All
        let selectBtn = app.buttons["leafspan.library.selectMode"]
        XCTAssertTrue(selectBtn.waitForExistence(timeout: 4))
        selectBtn.tap()

        let selectAllBtn = app.buttons["leafspan.library.batch.selectAll"]
        XCTAssertTrue(selectAllBtn.waitForExistence(timeout: 4))
        selectAllBtn.tap()

        let countLabel = app.staticTexts["leafspan.library.batch.count"]
        XCTAssertTrue(countLabel.waitForExistence(timeout: 4))
        XCTAssertTrue(
            countLabel.label.contains("1"),
            "Select All while filtered to 1 Pinned note must select 1, got: \(countLabel.label)"
        )
        try saveShot("short_notes_filtered_batch_selected.png")

        // Delete the 1 selected pinned note; the 2 hidden unpinned notes must remain!
        let batchDeleteBtn = app.buttons["leafspan.library.batch.delete"]
        XCTAssertTrue(batchDeleteBtn.waitForExistence(timeout: 4))
        batchDeleteBtn.tap()

        let confirmDeleteBtn = app.alerts.buttons.matching(
            NSPredicate(format: "label == %@ OR label == %@", "Delete", "删除")
        ).firstMatch
        XCTAssertTrue(confirmDeleteBtn.waitForExistence(timeout: 4))
        confirmDeleteBtn.tap()

        // Filter automatically reconciles back to All showing the 2 remaining notes
        XCTAssertTrue(voiceCard.waitForExistence(timeout: 8))
        XCTAssertTrue(plainCard.waitForExistence(timeout: 4))
        XCTAssertFalse(pinnedCard.exists)
        try saveShot("short_notes_after_filtered_batch_delete.png")
    }

    @MainActor
    func testAppearancePopoverAndSettingsCommunityThemeControls() throws {
        let app = XCUIApplication()
        app.launchArguments += [
            "-LEAFSPAN_UITEST_WORKSPACE", vaultURL.path,
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US",
            "-ApplePersistenceIgnoreState", "YES"
        ]
        app.launch()

        let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"]
        func saveShot(_ name: String) throws {
            guard let shotDir, !shotDir.isEmpty else { return }
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent(name), options: .atomic)
        }

        let appearanceButton = app.buttons["Appearance"]
        if appearanceButton.waitForExistence(timeout: 5) {
            appearanceButton.tap()
        } else {
            let moreMenu = app.buttons["leafspan.library.moreMenu"]
            XCTAssertTrue(moreMenu.waitForExistence(timeout: 5))
            moreMenu.tap()
            let appearanceMenuItem = app.buttons["Appearance"]
            XCTAssertTrue(appearanceMenuItem.waitForExistence(timeout: 5))
            appearanceMenuItem.tap()
        }

        let lightButton = app.buttons["Light"]
        if lightButton.waitForExistence(timeout: 3) {
            lightButton.tap()
        }
        let lapisCard = app.buttons["leafspan.appearance.themePreset.lapis"]
        XCTAssertTrue(lapisCard.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["leafspan.appearance.themePreset.newsprint"].exists)
        XCTAssertTrue(app.buttons["leafspan.appearance.themePreset.matcha"].exists)
        XCTAssertTrue(app.buttons["leafspan.appearance.readingScale.comfortable"].isHittable)
        lapisCard.tap()
        try saveShot("appearance_popover_light.png")

        let darkButton = app.buttons["Dark"]
        if darkButton.waitForExistence(timeout: 3) {
            darkButton.tap()
            try saveShot("appearance_popover_dark.png")
        }

        let openSettings = app.buttons["leafspan.appearance.openSettings"]
        XCTAssertTrue(openSettings.waitForExistence(timeout: 5))
        openSettings.tap()

        let importTheme = app.buttons["leafspan.settings.importTheme"]
        XCTAssertTrue(importTheme.waitForExistence(timeout: 6))
        let importTyporaCSS = app.buttons["leafspan.settings.importTyporaCSS"]
        XCTAssertTrue(importTyporaCSS.waitForExistence(timeout: 4))
        let exportStarter = app.buttons["leafspan.settings.exportStarterTheme"]
        XCTAssertTrue(exportStarter.waitForExistence(timeout: 4))
        XCTAssertTrue(importTheme.isHittable)
        XCTAssertTrue(importTyporaCSS.isHittable)
        try saveShot("settings_community_themes.png")

        let doneSettings = app.buttons["leafspan.settings.done"]
        XCTAssertTrue(doneSettings.waitForExistence(timeout: 5))
        doneSettings.tap()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 5) || app.buttons["leafspan.library.moreMenu"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testMarkdownFocusModeEnterAndExitInReadAndEditModes() throws {
        let app = XCUIApplication()
        app.launchArguments += [
            "-LEAFSPAN_UITEST_WORKSPACE", vaultURL.path,
            "-leafspan.markdownEditorEngineMode", "classicSource",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US",
            "-ApplePersistenceIgnoreState", "YES"
        ]
        app.launch()

        let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"]
        func saveShot(_ name: String) throws {
            guard let shotDir, !shotDir.isEmpty else { return }
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent(name), options: .atomic)
        }

        let welcomeItem = libraryItem(app, filename: "Welcome Note.md")
        XCTAssertTrue(welcomeItem.waitForExistence(timeout: 10), "Seeded Welcome Note should appear in Library")
        welcomeItem.tap()

        let backButton = app.buttons["leafspan.host.backToLibrary"]
        XCTAssertTrue(backButton.waitForExistence(timeout: 8))

        let focusToolbar = app.buttons["leafspan.markdown.focus"]
        if focusToolbar.waitForExistence(timeout: 4) {
            focusToolbar.tap()
        } else {
            let compactMore = app.buttons["leafspan.markdown.compactMore"]
            XCTAssertTrue(compactMore.waitForExistence(timeout: 4))
            compactMore.tap()
            let compactFocus = app.buttons["leafspan.markdown.compactFocus"]
            XCTAssertTrue(compactFocus.waitForExistence(timeout: 4))
            compactFocus.tap()
        }

        let exitFocus = app.buttons["leafspan.markdown.focus.exit"]
        XCTAssertTrue(exitFocus.waitForExistence(timeout: 5), "Exit Focus Mode pill must appear in Read mode")
        XCTAssertTrue(exitFocus.isHittable)
        XCTAssertGreaterThanOrEqual(exitFocus.frame.height, 43.5, "Exit Focus Mode pill must meet 44pt tap target")
        try saveShot("focus_mode_read.png")

        exitFocus.tap()
        XCTAssertTrue(backButton.waitForExistence(timeout: 5), "Tapping Exit Focus Mode must restore document navigation bar")
        XCTAssertFalse(exitFocus.exists)
        try saveShot("focus_mode_exited.png")
    }

    @MainActor
    func testAllTagsHeaderButtonVisibleWithTwoNestedTagsAndOpensSheet() throws {
        let taggedURL = vaultURL.appendingPathComponent("SprintTags.md")
        try "---\ntags: [work/ios, work/design]\n---\n\n# Sprint Notes\n\nBody #work/ios\n".write(
            to: taggedURL,
            atomically: true,
            encoding: .utf8
        )

        let app = XCUIApplication()
        app.launchArguments += [
            "-LEAFSPAN_UITEST_WORKSPACE", vaultURL.path,
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US",
            "-ApplePersistenceIgnoreState", "YES"
        ]
        app.launch()

        let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"]
        func saveShot(_ name: String) throws {
            guard let shotDir, !shotDir.isEmpty else { return }
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent(name), options: .atomic)
        }

        let allTagsHeader = app.buttons["leafspan.library.allTagsHeaderButton"]
        XCTAssertTrue(
            allTagsHeader.waitForExistence(timeout: 12),
            "All Tags & Properties header button must appear even when <=16 tags and 0 non-tag frontmatter keys exist"
        )
        XCTAssertTrue(allTagsHeader.isHittable)
        try saveShot("rail_with_tags_header.png")

        allTagsHeader.tap()

        let doneButton = app.buttons["Done"]
        XCTAssertTrue(doneButton.waitForExistence(timeout: 6), "All Tags & Properties sheet must open")
        XCTAssertTrue(app.staticTexts["work"].waitForExistence(timeout: 4))
        try saveShot("all_tags_sheet.png")

        doneButton.tap()
        XCTAssertTrue(allTagsHeader.waitForExistence(timeout: 5))
    }

    @MainActor
    func testFrontmatterFilterUpdatesShelfHeaderAndClearsCleanly() throws {
        let projectDir = vaultURL.appendingPathComponent("Projects", isDirectory: true)
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)
        try "# Inside Project\n".write(
            to: projectDir.appendingPathComponent("Inside.md"),
            atomically: true,
            encoding: .utf8
        )
        try "---\nstatus: active\ntags: [work/ios]\n---\n\n# Active Spec\n".write(
            to: vaultURL.appendingPathComponent("ActiveSpec.md"),
            atomically: true,
            encoding: .utf8
        )

        let app = XCUIApplication()
        app.launchArguments += [
            "-LEAFSPAN_UITEST_WORKSPACE", vaultURL.path,
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US",
            "-ApplePersistenceIgnoreState", "YES"
        ]
        app.launch()

        let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"]
        func saveShot(_ name: String) throws {
            guard let shotDir, !shotDir.isEmpty else { return }
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent(name), options: .atomic)
        }

        let projectsFolder = app.staticTexts["Projects"].firstMatch
        XCTAssertTrue(projectsFolder.waitForExistence(timeout: 12))
        projectsFolder.tap()
        let allFilesBreadcrumb = app.buttons["All Files"].firstMatch
        XCTAssertTrue(allFilesBreadcrumb.waitForExistence(timeout: 6), "Folder breadcrumb must appear inside Projects")

        let allTagsHeader = app.buttons["leafspan.library.allTagsHeaderButton"]
        XCTAssertTrue(allTagsHeader.waitForExistence(timeout: 8))
        allTagsHeader.tap()

        let activeChip = app.buttons["active"].firstMatch
        XCTAssertTrue(activeChip.waitForExistence(timeout: 6), "Frontmatter value chip 'active' must appear in All Tags & Properties")
        activeChip.tap()

        let clearFilterButton = app.buttons["leafspan.library.clearFrontmatterFilter"]
        XCTAssertTrue(clearFilterButton.waitForExistence(timeout: 6), "Shelf header must show Clear Filter button for active frontmatter filter")
        XCTAssertTrue(app.staticTexts["status:active"].firstMatch.waitForExistence(timeout: 4))
        XCTAssertFalse(allFilesBreadcrumb.exists, "Stale folder breadcrumb must not hijack active frontmatter filter header")
        XCTAssertTrue(app.staticTexts["ActiveSpec"].firstMatch.waitForExistence(timeout: 6))
        try saveShot("frontmatter_filter_header.png")

        clearFilterButton.tap()
        XCTAssertFalse(clearFilterButton.waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["All Notes"].firstMatch.waitForExistence(timeout: 6))
        try saveShot("frontmatter_filter_cleared.png")
    }
}
