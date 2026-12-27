import Foundation
import PDFKit
import UIKit
import XCTest

/// Automated pairwise UI geometry tree overlap audit for Leafspan iPad & iPhone.
///
/// Inspects the live `XCUIElementSnapshot` hierarchy across core screens and orientations
/// to catch overlapping buttons, navigation titles, switcher capsules, and toolbar controls
/// without relying on hardcoded element pairs.
final class LeafspanIPadUIOverlapAuditUITests: XCTestCase {
    private struct AuditNode {
        let id: Int
        let ancestorIDs: Set<Int>
        let elementType: XCUIElement.ElementType
        let identifier: String
        let label: String
        let frame: CGRect
        let inChromeBar: Bool

        var displayName: String {
            let typeName = LeafspanIPadUIOverlapAuditUITests.elementTypeName(elementType)
            let idPart = identifier.isEmpty ? "-" : identifier
            let labelPart = label.isEmpty ? "-" : String(label.prefix(40))
            let rect = String(
                format: "(%.1f,%.1f %.1fx%.1f)",
                frame.minX, frame.minY, frame.width, frame.height
            )
            return "\(typeName)[\(idPart)|\(labelPart)] \(rect)"
        }
    }

    private struct OverlapFinding {
        let first: AuditNode
        let second: AuditNode
        let intersection: CGRect

        var area: CGFloat {
            intersection.width * intersection.height
        }

        var description: String {
            let inter = String(
                format: "(%.1f,%.1f %.1fx%.1f area=%.0f)",
                intersection.minX, intersection.minY,
                intersection.width, intersection.height,
                area
            )
            return "\(first.displayName) <-> \(second.displayName) overlap=\(inter)"
        }
    }

    private static let auditedControlTypes: Set<XCUIElement.ElementType> = [
        .button,
        .segmentedControl,
        .switch,
        .searchField,
        .textField,
        .slider,
        .stepper,
        .picker,
        .popUpButton
    ]

    private static let ignoredAncestorTypes: Set<XCUIElement.ElementType> = [
        .keyboard,
        .statusBar,
        .pickerWheel
    ]

    private static let chromeBarTypes: Set<XCUIElement.ElementType> = [
        .navigationBar,
        .toolbar,
        .tabBar
    ]

    private let longMarkdownFilename = "Very Long Architecture Design Specification Note For Testing Navbar.md"
    private let samplePDFFilename = "Sample Paper.pdf"
    private let sampleCanvasFilename = "Architecture Sketch.leafnote"

    private var vaultURL: URL!

    override func setUpWithError() throws {
        continueAfterFailure = true
        vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafspanOverlapAudit-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: vaultURL, withIntermediateDirectories: true)
        try seedFixtures(in: vaultURL)
    }

    override func tearDownWithError() throws {
        XCUIDevice.shared.orientation = .portrait
        if let vaultURL {
            try? FileManager.default.removeItem(at: vaultURL)
        }
    }

    private func seedFixtures(in root: URL) throws {
        try """
        # Very Long Architecture Design Specification

        Seeded Markdown note used to stress-test top bar, document switcher, and toolbar layout.

        - Paragraph 1
        - Paragraph 2
        - Paragraph 3
        """
        .write(to: root.appendingPathComponent(longMarkdownFilename), atomically: true, encoding: .utf8)

        let pdfBounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        let pdfData = UIGraphicsPDFRenderer(bounds: pdfBounds).pdfData { ctx in
            ctx.beginPage()
            ("Leafspan Overlap Audit PDF Page 1" as NSString).draw(
                at: CGPoint(x: 64, y: 96),
                withAttributes: [.font: UIFont.systemFont(ofSize: 20)]
            )
            ctx.beginPage()
            ("Leafspan Overlap Audit PDF Page 2" as NSString).draw(
                at: CGPoint(x: 64, y: 96),
                withAttributes: [.font: UIFont.systemFont(ofSize: 20)]
            )
        }
        try pdfData.write(to: root.appendingPathComponent(samplePDFFilename), options: .atomic)

        let notePkg = root.appendingPathComponent(sampleCanvasFilename, isDirectory: true)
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
          "nodes": [],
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

    private func waitForStability(_ seconds: TimeInterval = 1.0) {
        Thread.sleep(forTimeInterval: seconds)
    }

    private func attachScreenshot(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func auditOverlaps(
        in app: XCUIApplication,
        screenName: String,
        minOverlapDimension: CGFloat = 2.5,
        minOverlapArea: CGFloat = 20.0
    ) throws {
        let windowFrame = app.windows.firstMatch.exists ? app.windows.firstMatch.frame : app.frame
        let rootSnapshot = try app.snapshot()

        var nextID = 0
        var nodes: [AuditNode] = []

        func walk(
            _ snapshot: XCUIElementSnapshot,
            ancestors: Set<Int>,
            inChromeBar: Bool,
            inIgnoredRegion: Bool
        ) {
            let currentID = nextID
            nextID += 1

            let type = snapshot.elementType
            let ignored = inIgnoredRegion || Self.ignoredAncestorTypes.contains(type)
            if ignored { return }

            let insideBar = inChromeBar || Self.chromeBarTypes.contains(type)
            let frame = snapshot.frame
            let validFrame = !frame.isEmpty
                && !frame.isNull
                && !frame.isInfinite
                && frame.width >= 4
                && frame.height >= 4
                && windowFrame.intersects(frame)
            let isContainerButton = type == .button && (frame.width >= windowFrame.width * 0.9 && frame.height >= windowFrame.height * 0.7)

            let shouldAudit = validFrame && !isContainerButton && (
                Self.auditedControlTypes.contains(type)
                || (type == .staticText && insideBar)
            )

            if shouldAudit {
                nodes.append(
                    AuditNode(
                        id: currentID,
                        ancestorIDs: ancestors,
                        elementType: type,
                        identifier: snapshot.identifier,
                        label: snapshot.label,
                        frame: frame,
                        inChromeBar: insideBar
                    )
                )
            }

            var childAncestors = ancestors
            childAncestors.insert(currentID)
            for child in snapshot.children {
                walk(child, ancestors: childAncestors, inChromeBar: insideBar, inIgnoredRegion: ignored)
            }
        }

        walk(rootSnapshot, ancestors: [], inChromeBar: false, inIgnoredRegion: false)

        var findings: [OverlapFinding] = []
        for i in 0..<nodes.count {
            let a = nodes[i]
            for j in (i + 1)..<nodes.count {
                let b = nodes[j]
                if a.ancestorIDs.contains(b.id) || b.ancestorIDs.contains(a.id) {
                    continue
                }
                let intersection = a.frame.intersection(b.frame)
                if intersection.isNull || intersection.isEmpty {
                    continue
                }
                if intersection.width > minOverlapDimension
                    && intersection.height > minOverlapDimension
                    && (intersection.width * intersection.height) > minOverlapArea {
                    findings.append(OverlapFinding(first: a, second: b, intersection: intersection))
                }
            }
        }

        if !findings.isEmpty {
            attachScreenshot(app, name: "overlap-\(screenName)")
            let summary = findings
                .prefix(20)
                .map { "  - \($0.description)" }
                .joined(separator: "\n")
            XCTFail(
                "[\(screenName)] Detected \(findings.count) UI control overlap(s) across \(nodes.count) audited node(s):\n\(summary)"
            )
        }
    }

    private func navigateBackToLibrary(_ app: XCUIApplication) {
        let back = app.buttons["leafspan.host.backToLibrary"]
        if back.waitForExistence(timeout: 3) && back.isHittable {
            back.tap()
        } else if app.navigationBars.buttons.firstMatch.exists {
            app.navigationBars.buttons.firstMatch.tap()
        }
        waitForStability(0.8)
    }

    @MainActor
    func testCoreScreensHaveNoControlOverlapsInPortraitAndLandscape() throws {
        let app = launchApp()

        // 1. Library Hub - Portrait
        XCTAssertTrue(
            libraryItem(app, filename: longMarkdownFilename).waitForExistence(timeout: 12),
            "Seeded long-filename Markdown note should appear in Library"
        )
        waitForStability(1.0)
        try auditOverlaps(in: app, screenName: "library-portrait")

        // 2. Long-filename Markdown document - Portrait
        libraryItem(app, filename: longMarkdownFilename).tap()
        waitForStability(1.2)
        try auditOverlaps(in: app, screenName: "markdown-portrait")

        // 3. Long-filename Markdown document - Landscape
        XCUIDevice.shared.orientation = .landscapeLeft
        waitForStability(1.2)
        try auditOverlaps(in: app, screenName: "markdown-landscape")
        XCUIDevice.shared.orientation = .portrait
        waitForStability(1.0)
        navigateBackToLibrary(app)

        // 4. PDF study reader - Portrait & Landscape
        let pdfItem = libraryItem(app, filename: samplePDFFilename)
        XCTAssertTrue(pdfItem.waitForExistence(timeout: 8), "Seeded PDF should appear in Library")
        pdfItem.tap()
        waitForStability(1.2)
        try auditOverlaps(in: app, screenName: "pdf-portrait")

        XCUIDevice.shared.orientation = .landscapeLeft
        waitForStability(1.2)
        try auditOverlaps(in: app, screenName: "pdf-landscape")
        XCUIDevice.shared.orientation = .portrait
        waitForStability(1.0)
        navigateBackToLibrary(app)

        // 5. Handwritten .leafnote canvas - Portrait & Landscape
        let canvasItem = libraryItem(app, filename: sampleCanvasFilename)
        XCTAssertTrue(canvasItem.waitForExistence(timeout: 8), "Seeded .leafnote canvas should appear in Library")
        canvasItem.tap()
        waitForStability(1.5)
        try auditOverlaps(in: app, screenName: "leafnote-portrait")

        XCUIDevice.shared.orientation = .landscapeLeft
        waitForStability(1.2)
        try auditOverlaps(in: app, screenName: "leafnote-landscape")
    }

    private static func elementTypeName(_ type: XCUIElement.ElementType) -> String {
        switch type {
        case .button: return "button"
        case .segmentedControl: return "segmented"
        case .switch: return "switch"
        case .searchField: return "searchField"
        case .textField: return "textField"
        case .slider: return "slider"
        case .stepper: return "stepper"
        case .picker: return "picker"
        case .popUpButton: return "popUpButton"
        case .staticText: return "staticText"
        default: return "el(\(type.rawValue))"
        }
    }
}
