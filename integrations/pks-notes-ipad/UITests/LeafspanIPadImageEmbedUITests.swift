import Foundation
import UIKit
import XCTest

final class LeafspanIPadImageEmbedUITests: XCTestCase {
    private var vaultURL: URL!

    override func setUpWithError() throws {
        continueAfterFailure = false
        vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafspanImgUITest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: vaultURL, withIntermediateDirectories: true)

        let assetsDir = vaultURL
            .appendingPathComponent("Papers", isDirectory: true)
            .appendingPathComponent("assets", isDirectory: true)
        try FileManager.default.createDirectory(at: assetsDir, withIntermediateDirectories: true)

        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 420, height: 180))
        let pngData = renderer.pngData { ctx in
            UIColor(red: 0.94, green: 0.97, blue: 0.98, alpha: 1.0).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 420, height: 180))
            UIColor(red: 0.14, green: 0.45, blue: 0.52, alpha: 1.0).setStroke()
            let border = UIBezierPath(roundedRect: CGRect(x: 6, y: 6, width: 408, height: 168), cornerRadius: 12)
            border.lineWidth = 4
            border.stroke()
            ("Leafspan PDF Box Excerpt · p. 4" as NSString).draw(
                at: CGPoint(x: 28, y: 32),
                withAttributes: [
                    .font: UIFont.boldSystemFont(ofSize: 22),
                    .foregroundColor: UIColor(red: 0.10, green: 0.30, blue: 0.36, alpha: 1.0)
                ]
            )
            ("Cross-folder assets/ resolution verified" as NSString).draw(
                at: CGPoint(x: 28, y: 78),
                withAttributes: [
                    .font: UIFont.systemFont(ofSize: 16),
                    .foregroundColor: UIColor.darkGray
                ]
            )
        }
        try pngData.write(to: assetsDir.appendingPathComponent("Excerpt-p4.png"), options: .atomic)

        let noteMD = """
        # PDF Excerpt & Image Verification

        > Attention is all you need. ([Attention Paper · p.4](/Papers/Attention.pdf#page=4))

        ![Box Excerpt from Page 4](assets/Excerpt-p4.png)

        ![Missing Asset Check](assets/nonexistent.png)
        """
        try noteMD.write(
            to: vaultURL.appendingPathComponent("Excerpt Check.md"),
            atomically: true,
            encoding: .utf8
        )
    }

    override func tearDownWithError() throws {
        if let vaultURL {
            try? FileManager.default.removeItem(at: vaultURL)
        }
    }

    private func libraryItem(_ app: XCUIApplication, filename: String) -> XCUIElement {
        let card = app.buttons["leafspan.library.card.\(filename)"]
        if card.exists { return card }
        return app.buttons["leafspan.library.row.\(filename)"]
    }

    @MainActor
    func testEditorialReaderRendersCrossFolderExcerptImageAndExpandSheet() throws {
        let app = XCUIApplication()
        app.launchArguments += [
            "-LEAFSPAN_UITEST_WORKSPACE", vaultURL.path,
            "-leafspan.markdownEditorEngineMode", "classicSource",
            "-ApplePersistenceIgnoreState", "YES"
        ]
        app.launch()

        let noteCard = libraryItem(app, filename: "Excerpt Check.md")
        XCTAssertTrue(noteCard.waitForExistence(timeout: 10), "Seeded Excerpt Check note should appear in Library")
        noteCard.tap()

        let backButton = app.buttons["leafspan.host.backToLibrary"]
        XCTAssertTrue(backButton.waitForExistence(timeout: 10), "Opening Excerpt Check should enter Document Studio")

        let loadedImage = app.descendants(matching: .any)["leafspan.editorial.imageCard.image"].firstMatch
        XCTAssertTrue(loadedImage.waitForExistence(timeout: 8), "Valid cross-folder image should render in Read mode")

        let caption = app.staticTexts["Box Excerpt from Page 4"]
        XCTAssertTrue(caption.waitForExistence(timeout: 4), "Image card caption should render in Read mode")

        let unavailableLabels = app.staticTexts.matching(identifier: "Image unavailable")
        let missingCaption = app.staticTexts["Missing Asset Check"]
        XCTAssertTrue(missingCaption.waitForExistence(timeout: 6), "Missing asset caption should render")
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "leafspan.editorial.imageCard.image").count, 1)
        XCTAssertTrue(
            app.staticTexts["Image unavailable"].waitForExistence(timeout: 4)
                || app.staticTexts["图片不可用"].waitForExistence(timeout: 2),
            "Missing local image should show localized unavailable placeholder"
        )
        _ = unavailableLabels

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("ipad_editorial_image_verified.png"), options: .atomic)
        }

        // Verify tap-to-expand sheet opens and dismisses cleanly
        loadedImage.tap()
        let doneButton = app.buttons["Done"].firstMatch
        let zhDoneButton = app.buttons["完成"].firstMatch
        let expandedOpened = doneButton.waitForExistence(timeout: 4) || zhDoneButton.waitForExistence(timeout: 1)
        XCTAssertTrue(expandedOpened, "Tapping loaded image should open fullscreen preview sheet")
        if doneButton.exists { doneButton.tap() } else if zhDoneButton.exists { zhDoneButton.tap() }

        // Verify back navigation cleanly returns to Library
        XCTAssertTrue(backButton.waitForExistence(timeout: 5))
        backButton.tap()
        XCTAssertTrue(noteCard.waitForExistence(timeout: 8), "Back navigation should return to Library")
    }

    @MainActor
    func testEditorialReaderRedactsLockedEmbeddedImageAndLeafnote() throws {
        let lockedImageURL = vaultURL
            .appendingPathComponent("Papers", isDirectory: true)
            .appendingPathComponent("assets", isDirectory: true)
            .appendingPathComponent("Excerpt-p4.png")

        let sketchPackageURL = vaultURL.appendingPathComponent("SecretSketch.leafnote", isDirectory: true)
        try FileManager.default.createDirectory(at: sketchPackageURL, withIntermediateDirectories: true)
        let manifestJSON = """
        {
          "formatVersion": 1,
          "title": "SecretSketch",
          "canvasMode": "paged",
          "pages": [{ "id": "page-1", "index": 0, "paperPreset": "a4", "orientation": "portrait" }],
          "layers": [],
          "nodes": [],
          "connectors": []
        }
        """
        try Data(manifestJSON.utf8).write(to: sketchPackageURL.appendingPathComponent("manifest.json"))

        let hostNoteMD = """
        # Public Host Note

        ![Locked Excerpt](assets/Excerpt-p4.png)

        ![[SecretSketch.leafnote]]
        """
        try hostNoteMD.write(
            to: vaultURL.appendingPathComponent("Public Host Note.md"),
            atomically: true,
            encoding: .utf8
        )

        let app = XCUIApplication()
        app.launchArguments += [
            "-LEAFSPAN_UITEST_WORKSPACE", vaultURL.path,
            "-LEAFSPAN_UITEST_LOCKED_PATHS", "\(lockedImageURL.path);\(sketchPackageURL.path)",
            "-leafspan.markdownEditorEngineMode", "classicSource",
            "-ApplePersistenceIgnoreState", "YES"
        ]
        app.launch()

        let noteCard = libraryItem(app, filename: "Public Host Note.md")
        XCTAssertTrue(noteCard.waitForExistence(timeout: 10), "Public Host Note should appear in Library")
        noteCard.tap()

        let backButton = app.buttons["leafspan.host.backToLibrary"]
        XCTAssertTrue(backButton.waitForExistence(timeout: 10), "Opening Public Host Note should enter Document Studio")

        let lockedImagePlaceholder = app.staticTexts["Unlock to preview"].firstMatch
        XCTAssertTrue(
            app.otherElements["leafspan.editorial.imageCard.locked"].waitForExistence(timeout: 8)
                || lockedImagePlaceholder.waitForExistence(timeout: 4),
            "Locked embedded image must render locked placeholder instead of image content"
        )
        XCTAssertFalse(
            app.descendants(matching: .any)["leafspan.editorial.imageCard.image"].exists,
            "Locked embedded image must not render image"
        )

        let lockedSketchCard = app.otherElements["leafspan.editorial.sketchCard.locked"]
        XCTAssertTrue(
            lockedSketchCard.waitForExistence(timeout: 6)
                || app.staticTexts.matching(NSPredicate(format: "label == %@", "Unlock to preview")).count >= 2,
            "Locked embedded leafnote must render locked placeholder"
        )

        if let shotDir = ProcessInfo.processInfo.environment["LEAFSPAN_UI_SHOT_DIR"], !shotDir.isEmpty {
            let dirURL = URL(fileURLWithPath: shotDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: dirURL.appendingPathComponent("locked_embeds_redacted.png"), options: .atomic)
        }

        backButton.tap()
        XCTAssertTrue(noteCard.waitForExistence(timeout: 8), "Back navigation should return to Library")
    }
}
