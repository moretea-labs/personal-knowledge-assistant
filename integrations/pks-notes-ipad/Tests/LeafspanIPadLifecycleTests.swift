import Foundation
import LeafspanShared
import PDFKit
import PencilKit
import UIKit
import XCTest
@testable import Leafspan

@MainActor
final class LeafspanIPadLifecycleTests: XCTestCase {
    private var tempWorkspace: URL!

    override func setUp() async throws {
        try await super.setUp()
        tempWorkspace = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafspanIPadTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempWorkspace, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        if let tempWorkspace {
            try? FileManager.default.removeItem(at: tempWorkspace)
        }
        try await super.tearDown()
    }

    private func waitUntilScanned(_ coordinator: IPadWorkspaceCoordinator) async {
        for _ in 0..<200 {
            if !coordinator.isLoadingWorkspace && !coordinator.documents.isEmpty {
                return
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    func testWorkspaceFullCRUDCascadeAndFoundationMigration() async throws {
        let initialSeed = tempWorkspace.appendingPathComponent("Seed.md")
        try "# Seed".write(to: initialSeed, atomically: true, encoding: .utf8)

        let coordinator = IPadWorkspaceCoordinator()
        let foundation = IPadWorkspaceFoundationState()
        coordinator.onDocumentLocationChanged = { [weak foundation] oldURL, newURL in
            foundation?.migrateDocumentLocation(from: oldURL, to: newURL)
        }
        coordinator.openWorkspaceForUITest(tempWorkspace)
        await waitUntilScanned(coordinator)
        foundation.bindWorkspace(root: tempWorkspace, documents: coordinator.documents)

        // Create folder + note with dot in name + handwritten starter flowchart
        guard let folder = coordinator.createNewFolder(name: "Projects") else {
            return XCTFail("Expected folder creation")
        }
        guard let note = coordinator.createNewNote(title: "v1.0 Notes", inDirectory: folder.url) else {
            return XCTFail("Expected note creation")
        }
        guard await coordinator.createNewHandwrittenNote(
            title: "System Flow",
            canvasMode: .paged,
            paperPreset: .a4,
            orientation: .portrait,
            starterTemplate: .flowchart,
            inDirectory: folder.url,
            selectImmediately: false
        ) != nil else {
            return XCTFail("Expected handwritten flowchart creation")
        }

        foundation.bindWorkspace(root: tempWorkspace, documents: coordinator.documents)
        foundation.activatePrimary(note)
        coordinator.toggleFavorite(note)
        XCTAssertTrue(coordinator.isFavorite(note))
        XCTAssertEqual(coordinator.selectedDocument?.id, note.id)

        // Rename note preserving dots and .md extension
        coordinator.renameDocument(note, to: "v1.2 Spec")
        guard let renamedNote = coordinator.selectedDocument else {
            return XCTFail("Expected selectedDocument after rename")
        }
        XCTAssertEqual(renamedNote.url.lastPathComponent, "v1.2 Spec.md")
        XCTAssertTrue(coordinator.isFavorite(renamedNote))
        XCTAssertEqual(foundation.interaction.primaryDocumentID, renamedNote.id)

        // Rename parent folder -> cascade migrates selectedDocument, favorites, openTabs, and foundation session
        guard let liveFolder = coordinator.document(at: folder.url) else {
            return XCTFail("Expected folder in coordinator tree")
        }
        coordinator.renameDocument(liveFolder, to: "Archive")
        let archiveFolderURL = tempWorkspace.appendingPathComponent("Archive", isDirectory: true)
        let migratedNoteURL = archiveFolderURL.appendingPathComponent("v1.2 Spec.md")
        let migratedFlowURL = archiveFolderURL.appendingPathComponent("System Flow.leafnote")
        XCTAssertEqual(coordinator.selectedDocument?.url.standardizedFileURL, migratedNoteURL.standardizedFileURL)
        XCTAssertEqual(foundation.interaction.primaryDocumentID, migratedNoteURL.standardizedFileURL.path)
        XCTAssertTrue(coordinator.openTabs.contains(where: { $0.url.standardizedFileURL == migratedNoteURL.standardizedFileURL }))
        XCTAssertTrue(FileManager.default.fileExists(atPath: migratedFlowURL.path))

        // Duplicate note
        guard let liveNote = coordinator.document(at: migratedNoteURL) else {
            return XCTFail("Expected migrated note")
        }
        coordinator.duplicateDocument(liveNote)
        let copyURL = archiveFolderURL.appendingPathComponent("v1.2 Spec Copy.md")
        XCTAssertTrue(FileManager.default.fileExists(atPath: copyURL.path))

        // Delete folder -> prunes selection, openTabs, favorites, and foundation primaryDocumentID
        guard let archiveFolder = coordinator.document(at: archiveFolderURL) else {
            return XCTFail("Expected Archive folder")
        }
        coordinator.deleteDocument(archiveFolder)
        XCTAssertNil(coordinator.selectedDocument)
        XCTAssertNil(foundation.interaction.primaryDocumentID)
        XCTAssertFalse(coordinator.openTabs.contains(where: { $0.url.path.hasPrefix(archiveFolderURL.path) }))
    }

    func testBacklinksDetectWikiAndEncodedMarkdownLinks() async throws {
        let targetURL = tempWorkspace.appendingPathComponent("Design Architecture.md")
        let referrerURL = tempWorkspace.appendingPathComponent("Daily Log.md")
        let unrelatedURL = tempWorkspace.appendingPathComponent("Scratch.md")
        try "# Design Architecture".write(to: targetURL, atomically: true, encoding: .utf8)
        try "Linked from [[Design Architecture#Intro]] today.".write(to: referrerURL, atomically: true, encoding: .utf8)
        try "No links here.".write(to: unrelatedURL, atomically: true, encoding: .utf8)

        let coordinator = IPadWorkspaceCoordinator()
        coordinator.openWorkspaceForUITest(tempWorkspace)
        await waitUntilScanned(coordinator)

        guard let targetDoc = coordinator.document(at: targetURL) else {
            return XCTFail("Target doc missing")
        }
        let hits = await coordinator.backlinks(for: targetDoc)
        XCTAssertEqual(hits.map(\.url.lastPathComponent), ["Daily Log.md"])
    }

    func testPDFAnnotationLifecycleAndDiskRoundTrip() throws {
        let pdfURL = tempWorkspace.appendingPathComponent("Annotated.pdf")
        let bounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        let data = UIGraphicsPDFRenderer(bounds: bounds).pdfData { ctx in
            ctx.beginPage()
            ("Leafspan PDF Acceptance Line One" as NSString).draw(
                at: CGPoint(x: 72, y: 120),
                withAttributes: [.font: UIFont.systemFont(ofSize: 18)]
            )
            ctx.beginPage()
            ("Page Two Content" as NSString).draw(
                at: CGPoint(x: 72, y: 120),
                withAttributes: [.font: UIFont.systemFont(ofSize: 18)]
            )
        }
        try data.write(to: pdfURL, options: .atomic)

        guard let doc = PDFDocument(url: pdfURL), let page1 = doc.page(at: 0) else {
            return XCTFail("Unable to open generated PDF")
        }

        // Highlight + Note + Quadratic Bezier Ink annotation
        let highlight = PDFAnnotation(bounds: CGRect(x: 70, y: 640, width: 220, height: 24), forType: .highlight, withProperties: nil)
        highlight.color = UIColor.systemYellow.withAlphaComponent(0.45)
        highlight.contents = "Important claim"
        page1.addAnnotation(highlight)

        let sticky = PDFAnnotation(bounds: CGRect(x: 320, y: 500, width: 28, height: 28), forType: .text, withProperties: nil)
        sticky.color = UIColor.systemOrange
        sticky.contents = "Follow up on experiment setup"
        page1.addAnnotation(sticky)

        let ink = PDFAnnotation(bounds: CGRect(x: 100, y: 400, width: 120, height: 60), forType: .ink, withProperties: nil)
        let border = PDFBorder()
        border.lineWidth = 3
        ink.border = border
        ink.color = UIColor.systemBlue
        let path = UIBezierPath()
        path.move(to: CGPoint(x: 10, y: 10))
        path.addQuadCurve(to: CGPoint(x: 100, y: 45), controlPoint: CGPoint(x: 55, y: 5))
        ink.add(path)
        page1.addAnnotation(ink)

        XCTAssertTrue(doc.write(to: pdfURL))

        guard let reopened = PDFDocument(url: pdfURL), let reopenedPage1 = reopened.page(at: 0) else {
            return XCTFail("Failed reopening saved PDF")
        }
        XCTAssertEqual(reopened.pageCount, 2)
        let types = Set(reopenedPage1.annotations.compactMap(\.type))
        XCTAssertTrue(types.contains("Highlight"))
        XCTAssertTrue(types.contains("Text"))
        XCTAssertTrue(types.contains("Ink"))
        XCTAssertTrue(reopenedPage1.annotations.contains(where: { $0.contents == "Follow up on experiment setup" }))
    }

    func testPencilKitPreviewRendererAndCGContextSketchDiagram() async throws {
        let renderer = IPadPencilKitInkPreviewRenderer()
        let page = LeafspanInkPageDescriptor(
            id: LeafspanInkPageID(rawValue: "page-1"),
            coordinateSpace: LeafspanInkCoordinateSpace(canvasSize: LeafspanInkCanvasSize(width: 600, height: 800))
        )
        let pngData = try await renderer.render(
            payload: Data(),
            format: .pencilKitDrawingV1,
            page: page,
            output: .png
        )
        XCTAssertEqual(Array(pngData.prefix(4)), [0x89, 0x50, 0x4E, 0x47])

        let starter = LeafspanHandwrittenStarterTemplate.starterDiagram(
            for: .flowchart,
            pageID: page.id,
            canvasSize: page.coordinateSpace.canvasSize
        )
        let composite = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 800)).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 600, height: 800))
            LeafspanSketchCGContextRenderer.drawDiagram(
                nodes: starter.nodes,
                connectors: starter.connectors,
                in: ctx.cgContext,
                scale: 1.0,
                originOffset: .zero,
                compactThumbnail: false
            )
        }
        let diagramPNG = try XCTUnwrap(composite.pngData())
        XCTAssertGreaterThan(diagramPNG.count, 500)
    }

    func testProPurchasesGatingAndBadgeVisibilityOnIPad() {
        let lockedPurchases = LeafspanProPurchases(isLocalQA: false)
        XCTAssertFalse(lockedPurchases.unlocked)
        for feature in LeafspanProFeature.allCases {
            XCTAssertFalse(lockedPurchases.allows(feature))
            XCTAssertTrue(lockedPurchases.shouldShowProBadge(for: feature))
        }

        let qaPurchases = LeafspanProPurchases(isLocalQA: true)
        for feature in LeafspanProFeature.allCases {
            XCTAssertTrue(qaPurchases.allows(feature))
            XCTAssertFalse(qaPurchases.shouldShowProBadge(for: feature))
        }
        XCTAssertEqual(LeafspanProAccess.productID, "com.moretea.pks.notes.pro")
    }

    func testStreamingCGContextMultiPagePDFExportRoundTrip() throws {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-streaming-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let pageSizes: [CGSize] = [
            CGSize(width: 600, height: 800),
            CGSize(width: 800, height: 600),
            CGSize(width: 600, height: 800)
        ]

        let pdfContext = try XCTUnwrap(CGContext(tempURL as CFURL, mediaBox: nil, nil))
        for (idx, size) in pageSizes.enumerated() {
            let pageID = LeafspanInkPageID(rawValue: "page-\(idx + 1)")
            let canvasSize = LeafspanInkCanvasSize(width: Double(size.width), height: Double(size.height))
            let starter = LeafspanHandwrittenStarterTemplate.starterDiagram(
                for: .flowchart,
                pageID: pageID,
                canvasSize: canvasSize
            )
            let pageRect = CGRect(origin: .zero, size: size)
            autoreleasepool {
                var mediaBox = pageRect
                let boxData = Data(bytes: &mediaBox, count: MemoryLayout<CGRect>.size)
                pdfContext.beginPDFPage([kCGPDFContextMediaBox as String: boxData] as CFDictionary)
                pdfContext.saveGState()
                pdfContext.translateBy(x: 0, y: size.height)
                pdfContext.scaleBy(x: 1, y: -1)
                UIGraphicsPushContext(pdfContext)
                UIColor.white.setFill()
                pdfContext.fill(pageRect)
                LeafspanSketchCGContextRenderer.drawDiagram(
                    nodes: starter.nodes,
                    connectors: starter.connectors,
                    in: pdfContext,
                    scale: 1.0,
                    originOffset: .zero,
                    compactThumbnail: false
                )
                UIGraphicsPopContext()
                pdfContext.restoreGState()
                pdfContext.endPDFPage()
            }
        }
        pdfContext.closePDF()

        let reopened = try XCTUnwrap(PDFDocument(url: tempURL))
        XCTAssertEqual(reopened.pageCount, pageSizes.count)
        for (idx, expectedSize) in pageSizes.enumerated() {
            let page = try XCTUnwrap(reopened.page(at: idx))
            let bounds = page.bounds(for: .mediaBox)
            XCTAssertEqual(bounds.width, expectedSize.width, accuracy: 0.5)
            XCTAssertEqual(bounds.height, expectedSize.height, accuracy: 0.5)
        }
    }

    func testVerifyWorkspaceIntegrityDetectsConflictsAndDatalessPlaceholders() async throws {
        try "# Live Note".write(
            to: tempWorkspace.appendingPathComponent("Live.md"),
            atomically: true,
            encoding: .utf8
        )
        try "# Conflict Copy".write(
            to: tempWorkspace.appendingPathComponent("Live (Conflict 2026-12-10).md"),
            atomically: true,
            encoding: .utf8
        )
        try Data().write(to: tempWorkspace.appendingPathComponent(".Evicted.md.icloud"))

        let coordinator = IPadWorkspaceCoordinator()
        coordinator.openWorkspaceForUITest(tempWorkspace)
        await waitUntilScanned(coordinator)

        await coordinator.verifyWorkspaceIntegrity()
        XCTAssertEqual(coordinator.maintenanceStatus.lastIntegrityStatus, .healthy)
        XCTAssertEqual(coordinator.maintenanceStatus.deferredCount, 1)
        let hasEvicted = coordinator.unresolvedCloudConflicts.contains(where: { $0.kind == .evictedPlaceholder })
        let hasConflictCopy = coordinator.unresolvedCloudConflicts.contains(where: { $0.kind == .conflictCopy })
        XCTAssertTrue(hasEvicted)
        XCTAssertTrue(hasConflictCopy)
        XCTAssertNotNil(coordinator.maintenanceStatus.lastIntegrityCheckAt)
        XCTAssertNotNil(coordinator.storageInventory)
    }

    func testResolveCloudConflictPostsDidRestoreAndClearsConflictList() async throws {
        let orig = tempWorkspace.appendingPathComponent("Synced.md")
        let copy = tempWorkspace.appendingPathComponent("Synced (Conflict 2026-12-28 12-00-00).md")
        try "Local body".write(to: orig, atomically: true, encoding: .utf8)
        try "Conflict body".write(to: copy, atomically: true, encoding: .utf8)

        let coordinator = IPadWorkspaceCoordinator()
        coordinator.openWorkspaceForUITest(tempWorkspace)
        await waitUntilScanned(coordinator)
        await coordinator.refreshCloudConflicts()
        let item = try XCTUnwrap(coordinator.unresolvedCloudConflicts.first(where: { $0.kind == .conflictCopy }))

        let expectation = XCTestExpectation(description: "DidRestore posted for conflict replacement")
        let token = NotificationCenter.default.addObserver(
            forName: .leafspanDocumentDidRestore,
            object: nil,
            queue: .main
        ) { note in
            if let restoredURL = note.object as? URL,
               restoredURL.standardizedFileURL.resolvingSymlinksInPath().path
                == orig.standardizedFileURL.resolvingSymlinksInPath().path {
                expectation.fulfill()
            }
        }
        defer { NotificationCenter.default.removeObserver(token) }

        let archived = try await coordinator.resolveCloudConflict(
            item,
            strategy: .keepConflictCopyAndArchiveCurrent(conflictCopyURL: copy)
        )
        await fulfillment(of: [expectation], timeout: 2.0)

        XCTAssertNotNil(archived)
        XCTAssertEqual(try String(contentsOf: orig, encoding: .utf8), "Conflict body")
        XCTAssertTrue(coordinator.unresolvedCloudConflicts.isEmpty)
    }

    func testRichAssetSchemeHandlerResolvesBundledAssetsAndRejectsTraversal() throws {
        let assetsDir = try XCTUnwrap(
            LeafspanRichRenderAssets.directoryURL,
            "LeafspanShared RichRender bundle directory must be present on iPad"
        )
        let mermaidURL = try XCTUnwrap(
            IPadRichAssetSchemeHandler.resolveAssetURL(for: "/mermaid.min.js", in: assetsDir)
        )
        let katexCSSURL = try XCTUnwrap(
            IPadRichAssetSchemeHandler.resolveAssetURL(for: "/katex.min.css", in: assetsDir)
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: mermaidURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: katexCSSURL.path))

        XCTAssertNil(IPadRichAssetSchemeHandler.resolveAssetURL(for: "", in: assetsDir))
        XCTAssertNil(IPadRichAssetSchemeHandler.resolveAssetURL(for: "/", in: assetsDir))
        XCTAssertNil(IPadRichAssetSchemeHandler.resolveAssetURL(for: "/../Info.plist", in: assetsDir))
        XCTAssertNil(IPadRichAssetSchemeHandler.resolveAssetURL(for: "/../../etc/passwd", in: assetsDir))

        XCTAssertEqual(IPadRichAssetSchemeHandler.mimeType(for: "js"), "application/javascript; charset=utf-8")
        XCTAssertEqual(IPadRichAssetSchemeHandler.mimeType(for: "css"), "text/css; charset=utf-8")
        XCTAssertEqual(IPadRichAssetSchemeHandler.mimeType(for: "woff2"), "font/woff2")
        XCTAssertEqual(IPadRichAssetSchemeHandler.mimeType(for: "svg"), "image/svg+xml")
    }

    func testRichAssetSchemeHandlerSkipsEvictedPlaceholdersAndInvalidatesCacheOnChange() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent(
            "leafspan-rich-asset-cache-\(UUID().uuidString)",
            isDirectory: true
        )
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let assetURL = tempDir.appendingPathComponent("diagram.svg")
        let initialData = Data("<svg>v1</svg>".utf8)
        try initialData.write(to: assetURL, options: .atomic)
        XCTAssertEqual(IPadRichAssetSchemeHandler.cachedAssetData(at: assetURL), initialData)

        let updatedData = Data("<svg>version-2</svg>".utf8)
        try updatedData.write(to: assetURL, options: .atomic)
        XCTAssertEqual(IPadRichAssetSchemeHandler.cachedAssetData(at: assetURL), updatedData)

        let evictedURL = tempDir.appendingPathComponent("evicted.svg")
        let placeholderURL = tempDir.appendingPathComponent(".evicted.svg.icloud")
        try Data("placeholder".utf8).write(to: placeholderURL, options: .atomic)
        XCTAssertNil(IPadRichAssetSchemeHandler.cachedAssetData(at: evictedURL))
    }

    func testReleaseBundleInfoPlistAndPrivacyManifestInvariants() throws {
        let bundle = Bundle.main
        let info = try XCTUnwrap(bundle.infoDictionary)

        XCTAssertEqual(info["CFBundleShortVersionString"] as? String, "1.5")
        let orientations = try XCTUnwrap(info["UISupportedInterfaceOrientations"] as? [String])
        XCTAssertTrue(orientations.contains("UIInterfaceOrientationPortrait"))
        let buildNumber = try XCTUnwrap(info["CFBundleVersion"] as? String)
        XCTAssertFalse(buildNumber.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        XCTAssertEqual(info["ITSAppUsesNonExemptEncryption"] as? Bool, false)
        XCTAssertEqual(info["LSApplicationCategoryType"] as? String, "public.app-category.productivity")

        let localizations = try XCTUnwrap(info["CFBundleLocalizations"] as? [String])
        XCTAssertTrue(localizations.contains("en"))
        XCTAssertTrue(localizations.contains("zh-Hans"))

        let launchScreen = try XCTUnwrap(info["UILaunchScreen"] as? [String: Any])
        XCTAssertEqual(launchScreen["UIColorName"] as? String, "LaunchBackground")

        let privacyURL = try XCTUnwrap(
            bundle.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"),
            "PrivacyInfo.xcprivacy must be bundled in Leafspan.app"
        )
        try assertValidPrivacyManifest(at: privacyURL, label: "Leafspan.app")

        if let plugInsURL = bundle.builtInPlugInsURL {
            let widgetURL = plugInsURL.appendingPathComponent("LeafspanWidget.appex")
            if FileManager.default.fileExists(atPath: widgetURL.path) {
                let widgetPrivacyURL = widgetURL.appendingPathComponent("PrivacyInfo.xcprivacy")
                XCTAssertTrue(
                    FileManager.default.fileExists(atPath: widgetPrivacyURL.path),
                    "PrivacyInfo.xcprivacy must be bundled in LeafspanWidget.appex"
                )
                try assertValidPrivacyManifest(at: widgetPrivacyURL, label: "LeafspanWidget.appex")
            }
        }
    }

    private func assertValidPrivacyManifest(at url: URL, label: String) throws {
        let data = try Data(contentsOf: url)
        let plist = try XCTUnwrap(
            try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
            "\(label) PrivacyInfo.xcprivacy must be a dictionary"
        )
        XCTAssertEqual(plist["NSPrivacyTracking"] as? Bool, false, "\(label) must not enable tracking")
        let collected = try XCTUnwrap(plist["NSPrivacyCollectedDataTypes"] as? [[String: Any]])
        XCTAssertTrue(collected.isEmpty, "\(label) must not declare collected data types")

        let apiTypes = try XCTUnwrap(plist["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        var reasonsByCategory: [String: Set<String>] = [:]
        for entry in apiTypes {
            if let category = entry["NSPrivacyAccessedAPIType"] as? String,
               let reasons = entry["NSPrivacyAccessedAPITypeReasons"] as? [String] {
                reasonsByCategory[category, default: []].formUnion(reasons)
            }
        }

        let expected: [String: [String]] = [
            "NSPrivacyAccessedAPICategoryUserDefaults": ["CA92.1"],
            "NSPrivacyAccessedAPICategoryFileTimestamp": ["C617.1", "3B52.1"],
            "NSPrivacyAccessedAPICategorySystemBootTime": ["35F9.1"],
            "NSPrivacyAccessedAPICategoryDiskSpace": ["E174.1"]
        ]
        for (category, requiredReasons) in expected {
            let actualReasons = reasonsByCategory[category] ?? []
            for reason in requiredReasons {
                XCTAssertTrue(
                    actualReasons.contains(reason),
                    "\(label) PrivacyInfo.xcprivacy missing \(category) reason \(reason)"
                )
            }
        }
    }

    func testLiveMarkdownStylerFocusAwareCollapseAndExpandedKeywords() throws {
        let accent = UIColor(red: 0.12, green: 0.45, blue: 0.88, alpha: 1)
        let theme = IPadLiveMarkdownTheme(
            bodyFontSize: 16,
            lineSpacing: 6,
            useSerifFont: false,
            inkColor: .label,
            mutedInkColor: .secondaryLabel,
            syntaxRevealColor: .tertiaryLabel,
            accentColor: accent,
            linkColor: .systemBlue,
            codeBackgroundColor: .secondarySystemBackground,
            codeTextColor: .label,
            highlightBackgroundColor: .systemYellow
        )
        let sample = "# Heading\n\n```java\npublic sealed class Demo implements Runnable {\n    override synchronized void run() {}\n}\n```"
        let storage = NSTextStorage(string: sample)

        IPadLiveMarkdownStyler.applyLiveStyling(
            to: storage,
            selection: NSRange(location: 0, length: 0),
            theme: theme,
            isFocused: false
        )
        let unfocusedPrefixFont = try XCTUnwrap(storage.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)
        XCTAssertLessThan(unfocusedPrefixFont.pointSize, 1.0, "Unfocused live editor should collapse heading syntax prefix")

        let nsSample = sample as NSString
        for kw in ["sealed", "implements", "override", "synchronized", "void"] {
            let range = nsSample.range(of: kw)
            XCTAssertNotEqual(range.location, NSNotFound)
            let color = storage.attribute(.foregroundColor, at: range.location, effectiveRange: nil) as? UIColor
            XCTAssertEqual(color, accent, "Expected expanded v1.5 keyword '\(kw)' to be highlighted")
        }

        IPadLiveMarkdownStyler.applyLiveStyling(
            to: storage,
            selection: NSRange(location: 0, length: 0),
            theme: theme,
            isFocused: true
        )
        let focusedPrefixFont = try XCTUnwrap(storage.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)
        XCTAssertGreaterThan(focusedPrefixFont.pointSize, 1.0, "Focused live editor should reveal active heading syntax prefix")
    }

    func testIPadMarkdownModeResolvedDefaultRespectsLivePreviewEngine() {
        let key = LeafspanMarkdownEditorEngineMode.userDefaultsKey
        let previous = UserDefaults.standard.object(forKey: key)
        defer {
            if let previous {
                UserDefaults.standard.set(previous, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }

        UserDefaults.standard.set(LeafspanMarkdownEditorEngineMode.livePreview.rawValue, forKey: key)
        XCTAssertEqual(IPadMarkdownMode.resolvedDefault(sharedMode: .read), .edit)
        XCTAssertEqual(IPadMarkdownMode.resolvedDefault(sharedMode: nil), .edit)
        XCTAssertEqual(IPadMarkdownMode.resolvedDefault(sharedMode: .mindMap), .mindMap)

        UserDefaults.standard.set(LeafspanMarkdownEditorEngineMode.classicSource.rawValue, forKey: key)
        XCTAssertEqual(IPadMarkdownMode.resolvedDefault(sharedMode: .read), .read)
        XCTAssertEqual(IPadMarkdownMode.resolvedDefault(sharedMode: .edit), .edit)
        XCTAssertEqual(IPadMarkdownMode.resolvedDefault(sharedMode: .mindMap), .mindMap)
    }

    func testResolveWorkspaceLinkSupportsStudyNoteRelativePaths() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let booksDir = root.appendingPathComponent("Books", isDirectory: true)
        let notesDir = root.appendingPathComponent("Notes", isDirectory: true)
        try fm.createDirectory(at: booksDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: notesDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let pdfURL = booksDir.appendingPathComponent("Paper.pdf")
        let studyNoteURL = notesDir.appendingPathComponent("Paper Study.md")
        try Data("%PDF-1.4\n".utf8).write(to: pdfURL)
        try "# Study".write(to: studyNoteURL, atomically: true, encoding: .utf8)

        let relativeLink = try XCTUnwrap(URL(string: "../Books/Paper.pdf#page=4"))
        let resolved = IPadPDFDocumentHelpers.resolveWorkspaceLink(
            relativeLink,
            root: root,
            relativeTo: studyNoteURL
        )
        XCTAssertNotNil(resolved)
        if let resolved {
            XCTAssertTrue(IPadPDFDocumentHelpers.sameFile(resolved, pdfURL))
        }

        let rootLink = try XCTUnwrap(URL(string: "Books/Paper.pdf#page=4"))
        let rootResolved = IPadPDFDocumentHelpers.resolveWorkspaceLink(
            rootLink,
            root: root,
            relativeTo: studyNoteURL
        )
        XCTAssertNotNil(rootResolved)
        if let rootResolved {
            XCTAssertTrue(IPadPDFDocumentHelpers.sameFile(rootResolved, pdfURL))
        }
    }

    func testWikiLinkCodecAndIPadResolverPreservePDFFragmentsAndFolders() async throws {
        let encodedURL = try XCTUnwrap(
            LeafspanWikiLinkCodec.wikiLinkURL(for: "Books/Study Guide.pdf#page=5")
        )
        XCTAssertEqual(encodedURL.scheme, LeafspanWikiLinkCodec.scheme)
        XCTAssertEqual(encodedURL.fragment, "page=5")

        let decoded = try XCTUnwrap(LeafspanWikiLinkCodec.decodeTarget(from: encodedURL))
        XCTAssertEqual(decoded.target, "Books/Study Guide.pdf")
        XCTAssertEqual(decoded.fragment, "page=5")

        let booksDir = tempWorkspace.appendingPathComponent("Books", isDirectory: true)
        try FileManager.default.createDirectory(at: booksDir, withIntermediateDirectories: true)
        let pdfURL = booksDir.appendingPathComponent("Study Guide.pdf")
        let noteURL = tempWorkspace.appendingPathComponent("Index.md")
        try Data("%PDF-1.4\n".utf8).write(to: pdfURL)
        try "# Index".write(to: noteURL, atomically: true, encoding: .utf8)

        let coordinator = IPadWorkspaceCoordinator()
        coordinator.openWorkspaceForUITest(tempWorkspace)
        await waitUntilScanned(coordinator)
        for _ in 0..<60 where coordinator.document(at: pdfURL) == nil {
            try? await Task.sleep(for: .milliseconds(50))
        }

        let resolvedDoc = try XCTUnwrap(
            IPadMarkdownLinkResolver.resolve(
                link: encodedURL,
                sourceURL: noteURL,
                workspace: coordinator
            )
        )
        XCTAssertTrue(IPadPDFDocumentHelpers.sameFile(resolvedDoc.url, pdfURL))

        let foundation = IPadWorkspaceFoundationState()
        XCTAssertTrue(
            IPadMarkdownLinkResolver.open(
                link: encodedURL,
                sourceURL: noteURL,
                workspace: coordinator,
                foundation: foundation
            )
        )
        let pendingNav = try XCTUnwrap(foundation.pendingPDFNavigation(for: resolvedDoc))
        XCTAssertEqual(pendingNav.target.page, 5)
        XCTAssertNil(foundation.session(for: resolvedDoc).viewport.page)
    }

    func testLivePreviewInternalLinkFilterAndHeadingOffsetMapping() throws {
        XCTAssertTrue(IPadLiveMarkdownEditor.isInternalNoteLink(try XCTUnwrap(URL(string: "leafspan-wikilink://Note"))))
        XCTAssertTrue(IPadLiveMarkdownEditor.isInternalNoteLink(try XCTUnwrap(URL(string: "Books/Paper.pdf#page=3"))))
        XCTAssertTrue(IPadLiveMarkdownEditor.isInternalNoteLink(URL(fileURLWithPath: "/tmp/note.md")))
        XCTAssertFalse(IPadLiveMarkdownEditor.isInternalNoteLink(try XCTUnwrap(URL(string: "https://example.com"))))
        XCTAssertFalse(IPadLiveMarkdownEditor.isInternalNoteLink(try XCTUnwrap(URL(string: "mailto:test@example.com"))))

        let markdown = "# Intro\n\nBody text\n\n## 第二节\nMore text"
        let headings = LeafspanMarkdownParser.headings(in: markdown)
        XCTAssertEqual(headings.count, 2)
        let second = try XCTUnwrap(headings.last)
        let ns = markdown as NSString
        XCTAssertTrue(ns.substring(from: second.utf16Offset).hasPrefix("## 第二节"))
    }

    func testHandwrittenCanvasZoomedOutCentersInsetsAndReadOnlyBlocksFingerDrawing() {
        let insets = IPadPencilKitInkCanvas.centeredContentInsets(
            viewportSize: CGSize(width: 393, height: 852),
            documentSize: CGSize(width: 794, height: 1123),
            zoomScale: 0.31,
            isInfiniteCanvas: false,
            isReadOnly: false,
            hidesToolbars: false
        )
        XCTAssertGreaterThan(insets.left, 12)
        XCTAssertEqual(insets.left, insets.right, accuracy: 0.5)
        XCTAssertGreaterThan(insets.top, 116)
        XCTAssertEqual(
            IPadPencilKitInkCanvas.effectiveDrawingPolicy(isReadOnly: true, fingerDraws: true),
            .pencilOnly
        )
        XCTAssertEqual(
            IPadPencilKitInkCanvas.effectiveDrawingPolicy(isReadOnly: false, fingerDraws: true),
            .anyInput
        )
    }

    func testPalmRejectionAutoEnableAndImageAnnotationPolicy() {
        XCTAssertTrue(
            IPadPencilKitInkCanvas.shouldAutoEnablePalmRejection(
                isPad: true,
                isReadOnly: false,
                fingerDraws: true,
                alreadySuggested: false
            )
        )
        XCTAssertFalse(
            IPadPencilKitInkCanvas.shouldAutoEnablePalmRejection(
                isPad: true,
                isReadOnly: false,
                fingerDraws: true,
                alreadySuggested: true
            )
        )
        XCTAssertFalse(
            IPadPencilKitInkCanvas.shouldAutoEnablePalmRejection(
                isPad: false,
                isReadOnly: false,
                fingerDraws: true,
                alreadySuggested: false
            )
        )
        XCTAssertFalse(
            IPadPencilKitInkCanvas.shouldAutoEnablePalmRejection(
                isPad: true,
                isReadOnly: false,
                fingerDraws: false,
                alreadySuggested: false
            )
        )
        XCTAssertFalse(
            IPadPencilKitInkCanvas.shouldAutoEnablePalmRejection(
                isPad: true,
                isReadOnly: true,
                fingerDraws: true,
                alreadySuggested: false
            )
        )
        XCTAssertEqual(
            IPadPencilKitInkCanvas.effectiveImageAnnotationDrawingPolicy(isPhone: true, fingerDraws: false),
            .anyInput
        )
        XCTAssertEqual(
            IPadPencilKitInkCanvas.effectiveImageAnnotationDrawingPolicy(isPhone: false, fingerDraws: false),
            .pencilOnly
        )
        XCTAssertEqual(
            IPadPencilKitInkCanvas.effectiveImageAnnotationDrawingPolicy(isPhone: false, fingerDraws: true),
            .anyInput
        )
    }

    func testEraserAutoReturnPolicyAndHostStateRestoresPreviousTool() {
        XCTAssertTrue(
            IPadPencilKitInkCanvas.shouldAutoReturnFromEraser(
                autoReturnEnabled: true,
                currentToolKind: .eraser,
                isReadOnly: false,
                isApplyingExternalDrawing: false,
                isUndoOrRedo: false
            )
        )
        XCTAssertFalse(
            IPadPencilKitInkCanvas.shouldAutoReturnFromEraser(
                autoReturnEnabled: false,
                currentToolKind: .eraser,
                isReadOnly: false,
                isApplyingExternalDrawing: false,
                isUndoOrRedo: false
            )
        )
        XCTAssertFalse(
            IPadPencilKitInkCanvas.shouldAutoReturnFromEraser(
                autoReturnEnabled: true,
                currentToolKind: .pen,
                isReadOnly: false,
                isApplyingExternalDrawing: false,
                isUndoOrRedo: false
            )
        )
        XCTAssertFalse(
            IPadPencilKitInkCanvas.shouldAutoReturnFromEraser(
                autoReturnEnabled: true,
                currentToolKind: .eraser,
                isReadOnly: false,
                isApplyingExternalDrawing: false,
                isUndoOrRedo: true
            )
        )

        let host = IPadInkHostState()
        let baseColor = LeafspanInkToolState.defaultPen.color
        let highlighter = LeafspanInkToolState(kind: .highlighter, color: baseColor, width: 12)
        host.tool = highlighter
        host.tool = LeafspanInkToolState(kind: .eraser, color: baseColor, width: 12)
        host.autoReturnFromEraser = true

        let restoredExpectation = expectation(description: "Auto-returned to highlighter")
        var restoredTool: LeafspanInkToolState?
        host.onEraserAutoReturned = { tool in
            restoredTool = tool
            restoredExpectation.fulfill()
        }

        host.acceptCanvasDrawing(PKDrawing(), undoManager: UndoManager())
        wait(for: [restoredExpectation], timeout: 1.0)
        XCTAssertEqual(restoredTool, highlighter)
        XCTAssertEqual(host.tool, highlighter)
    }

    func testHandwrittenCanvasIsolatesUndoManagerAndClearsOnPageSwitch() {
        let canvasA = LeafspanPKCanvasView()
        let canvasB = LeafspanPKCanvasView()
        let externalWindowUndo = UndoManager()

        guard let undoA = canvasA.undoManager, let undoB = canvasB.undoManager else {
            return XCTFail("Expected dedicated UndoManager on LeafspanPKCanvasView")
        }
        XCTAssertFalse(undoA === undoB)
        XCTAssertFalse(undoA === externalWindowUndo)

        // Register an unrelated action on an external UndoManager (e.g., Mind Map / Markdown pane)
        var externalValue = 0
        externalWindowUndo.registerUndo(withTarget: canvasB) { _ in
            externalValue = 99
        }
        XCTAssertTrue(externalWindowUndo.canUndo)

        // Simulate ink stroke undo registration on Page 1 of canvasA
        let host = IPadInkHostState()
        host.bindUndoManager(undoA)
        var pageOneStrokePresent = true
        undoA.registerUndo(withTarget: canvasA) { _ in
            pageOneStrokePresent = false
        }
        let dummyStrokePayload = Data([0x01, 0x02, 0x03])
        host.acceptCanvasChange(dummyStrokePayload, undoManager: undoA)

        XCTAssertTrue(host.canUndo)
        XCTAssertFalse(host.canRedo)

        // Switching to Page 2 calls replaceDrawingPayload(_:) — must clear ink undo/redo
        // immediately so Page 1's undo stack cannot replay onto Page 2, while leaving
        // externalWindowUndo untouched.
        host.replaceDrawingPayload(Data())
        XCTAssertFalse(host.canUndo)
        XCTAssertFalse(host.canRedo)
        XCTAssertFalse(undoA.canUndo)
        XCTAssertFalse(undoA.canRedo)
        XCTAssertTrue(pageOneStrokePresent)
        XCTAssertTrue(externalWindowUndo.canUndo)
        XCTAssertEqual(externalValue, 0)
    }

    func testHandwrittenCanvasPerPageUndoScopesPreserveHistoryAcrossPageSwitches() {
        let canvas = LeafspanPKCanvasView()
        let host = IPadInkHostState()

        canvas.switchUndoScope(to: "page-1")
        guard let undoPage1 = canvas.undoManager else {
            return XCTFail("Expected UndoManager for page-1")
        }
        var page1StrokePresent = true
        undoPage1.registerUndo(withTarget: canvas) { _ in
            page1StrokePresent = false
        }
        host.bindUndoManager(undoPage1)
        XCTAssertTrue(undoPage1.canUndo)

        // Switching to page-2 isolates its undo stack without wiping page-1.
        canvas.switchUndoScope(to: "page-2")
        guard let undoPage2 = canvas.undoManager else {
            return XCTFail("Expected UndoManager for page-2")
        }
        XCTAssertFalse(undoPage1 === undoPage2)
        host.bindUndoManager(undoPage2)
        XCTAssertFalse(undoPage2.canUndo)

        var page2StrokePresent = true
        undoPage2.registerUndo(withTarget: canvas) { _ in
            page2StrokePresent = false
        }
        XCTAssertTrue(undoPage2.canUndo)

        // Returning to page-1 restores its preserved undo stack untouched.
        canvas.switchUndoScope(to: "page-1")
        guard let restoredPage1 = canvas.undoManager else {
            return XCTFail("Expected restored UndoManager for page-1")
        }
        XCTAssertTrue(restoredPage1 === undoPage1)
        XCTAssertTrue(restoredPage1.canUndo)

        restoredPage1.undo()
        XCTAssertFalse(page1StrokePresent)
        XCTAssertTrue(page2StrokePresent)

        // Removing page-1 drops its scope while preserving page-2.
        canvas.removeUndoScope(for: "page-1")
        canvas.switchUndoScope(to: "page-2")
        XCTAssertTrue(canvas.undoManager === undoPage2)
        XCTAssertTrue(undoPage2.canUndo)

        canvas.resetAllUndoScopes()
        XCTAssertFalse(undoPage2.canUndo)
    }

    func testInkHostStateReplaceDrawingPayloadCanPreserveUndo() {
        let host = IPadInkHostState()
        let undoManager = UndoManager()
        let target = NSObject()
        undoManager.registerUndo(withTarget: target) { _ in }
        host.acceptCanvasChange(Data([0x01]), undoManager: undoManager)
        XCTAssertTrue(host.canUndo)

        host.replaceDrawingPayload(Data(), clearsUndo: false)
        XCTAssertFalse(host.shouldClearUndoOnExternalLoad)
        XCTAssertTrue(undoManager.canUndo)
        XCTAssertTrue(host.canUndo)

        host.replaceDrawingPayload(Data())
        XCTAssertTrue(host.shouldClearUndoOnExternalLoad)
        XCTAssertFalse(undoManager.canUndo)
        XCTAssertFalse(host.canUndo)
    }

    func testInkHostStateCoalescesViewportUpdatesAndPreservesNonNilSize() {
        let host = IPadInkHostState()
        let initialSize = CGSize(width: 1024, height: 768)

        host.updateViewport(offset: CGPoint(x: 12, y: 24), zoom: 1.5, viewport: initialSize)
        host.updateViewport(offset: CGPoint(x: 48, y: 96), zoom: 2.0, viewport: nil)

        // Updates are coalesced onto the next main runloop turn rather than applied synchronously.
        XCTAssertEqual(host.contentOffset, .zero)
        XCTAssertEqual(host.zoomScale, 1.0)

        let flushed = expectation(description: "coalesced viewport update flushed")
        DispatchQueue.main.async {
            flushed.fulfill()
        }
        wait(for: [flushed], timeout: 1.0)

        XCTAssertEqual(host.contentOffset.x, 48, accuracy: 0.01)
        XCTAssertEqual(host.contentOffset.y, 96, accuracy: 0.01)
        XCTAssertEqual(host.zoomScale, 2.0, accuracy: 0.001)
        XCTAssertEqual(host.viewportSize.width, 1024, accuracy: 0.01)
        XCTAssertEqual(host.viewportSize.height, 768, accuracy: 0.01)
    }

    func testInkHostStateAcceptCanvasChangeAvoidsRedundantObjectWillChange() {
        let host = IPadInkHostState()
        let undoManager = UndoManager()
        let target = NSObject()
        undoManager.registerUndo(withTarget: target) { _ in }
        host.acceptCanvasChange(Data([0x01]), undoManager: undoManager)

        var notifications = 0
        let cancellable = host.objectWillChange.sink { notifications += 1 }
        var callbackPayload: Data?
        host.onDrawingChange = { callbackPayload = $0 }

        let nextPayload = Data([0x01, 0x02, 0x03])
        host.acceptCanvasChange(nextPayload, undoManager: undoManager)

        XCTAssertEqual(host.drawingPayload, nextPayload)
        XCTAssertEqual(callbackPayload, nextPayload)
        XCTAssertEqual(notifications, 0)
        cancellable.cancel()
    }

    func testInkHostStateDefersPayloadSerializationUntilRequestedOrCached() {
        let host = IPadInkHostState()
        let undoManager = UndoManager()
        let strokePoints = [
            PKStrokePoint(location: CGPoint(x: 10, y: 10), timeOffset: 0, size: CGSize(width: 3, height: 3), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2),
            PKStrokePoint(location: CGPoint(x: 40, y: 24), timeOffset: 0.05, size: CGSize(width: 3, height: 3), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2),
        ]
        let path = PKStrokePath(controlPoints: strokePoints, creationDate: Date())
        let stroke = PKStroke(ink: PKInk(.pen, color: .black), path: path)
        let drawing = PKDrawing(strokes: [stroke])

        var revisionCallbacks = 0
        var eagerDataCallbacks = 0
        host.onDrawingRevisionChange = { revisionCallbacks += 1 }
        host.onDrawingChange = { _ in eagerDataCallbacks += 1 }

        let initialRevision = host.drawingRevision
        host.acceptCanvasDrawing(drawing, undoManager: undoManager)
        XCTAssertEqual(revisionCallbacks, 1)
        XCTAssertEqual(eagerDataCallbacks, 0)
        XCTAssertEqual(host.drawingRevision, initialRevision + 1)
        XCTAssertTrue(host.hasPendingDrawingPayloadSerialization)
        XCTAssertNil(host.cachedPayloadIfClean)

        // Materializing once caches the encoded bytes and clears the dirty flag.
        let encoded = host.drawingPayload
        XCTAssertFalse(encoded.isEmpty)
        XCTAssertFalse(host.hasPendingDrawingPayloadSerialization)
        XCTAssertEqual(host.cachedPayloadIfClean, encoded)

        // A stale background revision cache write must never clobber a newer stroke.
        host.acceptCanvasDrawing(PKDrawing(), undoManager: undoManager)
        XCTAssertTrue(host.hasPendingDrawingPayloadSerialization)
        host.cacheSerializedPayload(encoded, forRevision: initialRevision + 1)
        XCTAssertTrue(host.hasPendingDrawingPayloadSerialization)
        XCTAssertNil(host.cachedPayloadIfClean)
        host.cacheSerializedPayload(Data(), forRevision: host.drawingRevision)
        XCTAssertFalse(host.hasPendingDrawingPayloadSerialization)
        XCTAssertEqual(host.cachedPayloadIfClean, Data())
    }

    func testPencilKitInkCanvasShouldApplyInsetsIgnoresSubPixelDrift() {
        let current = UIEdgeInsets(top: 74, left: 32, bottom: 92, right: 32)
        let subPixel = UIEdgeInsets(top: 74.2, left: 31.8, bottom: 92.1, right: 32.3)
        let meaningful = UIEdgeInsets(top: 74, left: 34, bottom: 92, right: 32)
        XCTAssertFalse(IPadPencilKitInkCanvas.shouldApplyInsets(current: current, target: subPixel))
        XCTAssertTrue(IPadPencilKitInkCanvas.shouldApplyInsets(current: current, target: meaningful))
    }

    func testPencilKitInkCanvasDefersInsetMutationDuringActiveScrollOrZoom() {
        XCTAssertTrue(
            IPadPencilKitInkCanvas.canMutateCenteredInsets(
                isZooming: false,
                isZoomBouncing: false,
                isDragging: false,
                isDecelerating: false
            )
        )
        XCTAssertFalse(
            IPadPencilKitInkCanvas.canMutateCenteredInsets(
                isZooming: true,
                isZoomBouncing: false
            )
        )
        XCTAssertFalse(
            IPadPencilKitInkCanvas.canMutateCenteredInsets(
                isZooming: false,
                isZoomBouncing: true
            )
        )
        XCTAssertFalse(
            IPadPencilKitInkCanvas.canMutateCenteredInsets(
                isZooming: false,
                isZoomBouncing: false,
                isDragging: true
            )
        )
        XCTAssertFalse(
            IPadPencilKitInkCanvas.canMutateCenteredInsets(
                isZooming: false,
                isZoomBouncing: false,
                isDecelerating: true
            )
        )
    }

    func testWorkspaceSwitchClearsStaleStateAndSanitizesMindMapAndStarterGuide() async throws {
        let workspaceA = tempWorkspace.appendingPathComponent("WorkspaceA", isDirectory: true)
        let workspaceB = tempWorkspace.appendingPathComponent("WorkspaceB", isDirectory: true)
        let missingWorkspace = tempWorkspace.appendingPathComponent("MissingWorkspace", isDirectory: true)
        try FileManager.default.createDirectory(at: workspaceA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: workspaceB, withIntermediateDirectories: true)

        let noteA = workspaceA.appendingPathComponent("Alpha.md")
        try "# Alpha\n\n#alpha-tag".write(to: noteA, atomically: true, encoding: .utf8)

        let coordinator = IPadWorkspaceCoordinator()
        coordinator.openWorkspaceForUITest(workspaceA)
        await waitUntilScanned(coordinator)
        let docA = try XCTUnwrap(coordinator.document(at: noteA))
        coordinator.selectedDocument = docA
        coordinator.toggleFavorite(docA)
        _ = coordinator.quickCapture(text: "Alpha short note", tags: ["inbox"])

        // 1. Switching to an empty Workspace B must clear Workspace A's state immediately.
        coordinator.openWorkspaceForUITest(workspaceB)
        XCTAssertEqual(coordinator.root?.standardizedFileURL, workspaceB.standardizedFileURL)
        XCTAssertTrue(coordinator.documents.isEmpty)
        XCTAssertTrue(coordinator.flattenedOpenableDocuments.isEmpty)
        XCTAssertTrue(coordinator.openTabs.isEmpty)
        XCTAssertNil(coordinator.selectedDocument)
        XCTAssertTrue(coordinator.favoriteDocuments.isEmpty)
        XCTAssertTrue(coordinator.shortNotes.isEmpty)
        XCTAssertEqual(coordinator.workspaceStats.notes, 0)

        for _ in 0..<40 {
            if !coordinator.isLoadingWorkspace { break }
            try? await Task.sleep(for: .milliseconds(30))
        }
        XCTAssertTrue(coordinator.documents.isEmpty)

        // 2. Mind map creation must sanitize traversal/dot titles and handle collisions.
        let dotdotMap = try XCTUnwrap(coordinator.createNewMindMap(title: ".."))
        XCTAssertFalse(dotdotMap.url.lastPathComponent.hasPrefix("."))
        XCTAssertEqual(dotdotMap.url.deletingLastPathComponent().standardizedFileURL, workspaceB.standardizedFileURL)

        let slashMap1 = try XCTUnwrap(coordinator.createNewMindMap(title: "Systems/Phase: 1"))
        let slashMap2 = try XCTUnwrap(coordinator.createNewMindMap(title: "Systems/Phase: 1"))
        XCTAssertNotEqual(slashMap1.url, slashMap2.url)
        XCTAssertTrue(FileManager.default.fileExists(atPath: slashMap1.url.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: slashMap2.url.path))

        // 3. Starter guide creation must immediately return and select the Welcome note.
        let welcomeDoc = await coordinator.createStarterGuide()
        XCTAssertNotNil(welcomeDoc)
        XCTAssertEqual(coordinator.selectedDocument?.id, welcomeDoc?.id)
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(welcomeDoc).url.path))

        // 4. Switching to a missing directory must clear prior workspace state when root becomes nil.
        coordinator.openWorkspaceForUITest(missingWorkspace)
        XCTAssertNil(coordinator.root)
        XCTAssertTrue(coordinator.documents.isEmpty)
        XCTAssertNil(coordinator.selectedDocument)
        XCTAssertNotNil(coordinator.errorMessage)
    }

    func testShortNoteServiceHandlesUTF16FrontmatterScanPinPromoteAndMigration() throws {
        let shortNotesDir = tempWorkspace.appendingPathComponent("Short Notes", isDirectory: true)
        try FileManager.default.createDirectory(at: shortNotesDir, withIntermediateDirectories: true)

        // 1. UTF-16LE + CRLF short note inside Short Notes/
        let utf16LEText = """
        ---
        type: short-note
        created: 2026-12-20T08:00:00Z
        tags: [utf16, 中文]
        ---

        第一条 UTF-16LE 闪念
        """
        let utf16LEData = LeafspanTextEncodingPolicy.encode(
            utf16LEText,
            preservingLineEnding: .crlf,
            encoding: .utf16LittleEndian
        )
        let folderNoteURL = shortNotesDir.appendingPathComponent("utf16-folder.md")
        try utf16LEData.write(to: folderNoteURL, options: .atomic)

        // 2. UTF-16BE short note outside Short Notes/ with >600-char frontmatter before `type: short-note`
        let longSummary = String(repeating: "context ", count: 90)
        let utf16BEText = """
        ---
        title: Deep Note
        summary: "\(longSummary)"
        type: short-note
        created: 2026-12-21T09:00:00Z
        ---

        Outer UTF-16BE short note body
        """
        let utf16BEData = LeafspanTextEncodingPolicy.encode(
            utf16BEText,
            preservingLineEnding: .lf,
            encoding: .utf16BigEndian
        )
        let outerNoteURL = tempWorkspace.appendingPathComponent("outer-utf16.md")
        try utf16BEData.write(to: outerNoteURL, options: .atomic)

        let docs = [
            LeafspanDocument(url: folderNoteURL, kind: .markdown, modifiedAt: Date()),
            LeafspanDocument(url: outerNoteURL, kind: .markdown, modifiedAt: Date())
        ]
        let collected = IPadShortNoteService.collectShortNotes(from: docs, workspaceRoot: tempWorkspace)
        XCTAssertEqual(collected.notes.count, 2)
        XCTAssertTrue(collected.notes.contains { $0.body.contains("第一条 UTF-16LE 闪念") })
        XCTAssertTrue(collected.notes.contains { $0.body.contains("Outer UTF-16BE short note body") })

        // Pinning UTF-16LE note must preserve UTF-16LE encoding, CRLF line endings, and CJK text.
        let pinned = try IPadShortNoteService.togglePin(at: folderNoteURL)
        XCTAssertTrue(pinned)
        let pinnedRaw = try Data(contentsOf: folderNoteURL)
        let pinnedDecoded = try LeafspanTextEncodingPolicy.decode(pinnedRaw).get()
        XCTAssertEqual(pinnedDecoded.encoding, .utf16LittleEndian)
        XCTAssertEqual(pinnedDecoded.originalLineEnding, .crlf)
        XCTAssertTrue(pinnedDecoded.textNormalizedLF.contains("pinned: true"))
        XCTAssertTrue(pinnedDecoded.textNormalizedLF.contains("第一条 UTF-16LE 闪念"))

        // Promoting UTF-16BE note must preserve UTF-16BE encoding and text without replacement characters.
        let promotedURL = try IPadShortNoteService.promoteToLongNote(at: outerNoteURL, workspaceRoot: tempWorkspace)
        XCTAssertFalse(FileManager.default.fileExists(atPath: outerNoteURL.path))
        let promotedRaw = try Data(contentsOf: promotedURL)
        let promotedDecoded = try LeafspanTextEncodingPolicy.decode(promotedRaw).get()
        XCTAssertEqual(promotedDecoded.encoding, .utf16BigEndian)
        XCTAssertFalse(promotedDecoded.textNormalizedLF.contains("type: short-note"))
        XCTAssertTrue(promotedDecoded.textNormalizedLF.contains("Outer UTF-16BE short note body"))

        // Migrating UTF-16LE Quick Capture.md must decode cleanly and archive original.
        let legacyURL = tempWorkspace.appendingPathComponent("Quick Capture.md")
        let legacyContent = """
        # Quick Capture

        - **2026-12-22 10:15** Legacy UTF-16 条目 #archive
        """
        let legacyData = LeafspanTextEncodingPolicy.encode(
            legacyContent,
            preservingLineEnding: .crlf,
            encoding: .utf16LittleEndian
        )
        try legacyData.write(to: legacyURL, options: .atomic)
        XCTAssertTrue(IPadShortNoteService.hasLegacyQuickCapture(in: tempWorkspace))
        let migratedCount = try IPadShortNoteService.migrateLegacyQuickCaptureIfNeeded(workspaceRoot: tempWorkspace)
        XCTAssertEqual(migratedCount, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacyURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: tempWorkspace.appendingPathComponent("Quick Capture (Migrated).md").path))
    }

    func testShortNoteServiceRejectsSymlinksAndEvictedPlaceholders() throws {
        let outsideDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafspanOutside-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: outsideDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: outsideDir) }

        let outsideNote = outsideDir.appendingPathComponent("secret.md")
        try "---\ntype: short-note\n---\n\nSecret".write(to: outsideNote, atomically: true, encoding: .utf8)

        let shortNotesDir = tempWorkspace.appendingPathComponent("Short Notes", isDirectory: true)
        try FileManager.default.createDirectory(at: shortNotesDir, withIntermediateDirectories: true)
        let symlinkNote = shortNotesDir.appendingPathComponent("link.md")
        try FileManager.default.createSymbolicLink(at: symlinkNote, withDestinationURL: outsideNote)

        let collected = IPadShortNoteService.collectShortNotes(
            from: [LeafspanDocument(url: symlinkNote, kind: .markdown, modifiedAt: Date())],
            workspaceRoot: tempWorkspace
        )
        XCTAssertTrue(collected.notes.isEmpty)
        XCTAssertThrowsError(try IPadShortNoteService.togglePin(at: symlinkNote))
        XCTAssertThrowsError(try IPadShortNoteService.promoteToLongNote(at: symlinkNote, workspaceRoot: tempWorkspace))

        let legacySymlink = tempWorkspace.appendingPathComponent("Quick Capture.md")
        try FileManager.default.createSymbolicLink(at: legacySymlink, withDestinationURL: outsideNote)
        XCTAssertFalse(IPadShortNoteService.hasLegacyQuickCapture(in: tempWorkspace))
        XCTAssertThrowsError(try IPadShortNoteService.migrateLegacyQuickCaptureIfNeeded(workspaceRoot: tempWorkspace))

        let evictedNote = shortNotesDir.appendingPathComponent("cloud-only.md")
        let placeholder = LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: evictedNote)
        try Data("placeholder".utf8).write(to: placeholder, options: .atomic)
        XCTAssertThrowsError(try IPadShortNoteService.togglePin(at: evictedNote)) { error in
            XCTAssertEqual(error as? LeafspanFrontmatterTagError, .evictedPlaceholder)
        }
        XCTAssertThrowsError(try IPadShortNoteService.promoteToLongNote(at: evictedNote, workspaceRoot: tempWorkspace)) { error in
            XCTAssertEqual(error as? LeafspanFrontmatterTagError, .evictedPlaceholder)
        }
    }

    func testOCRLinkedNoteCreationKeepsPrimaryHandwrittenNoteAndGuardsSelfCompanion() async throws {
        let nestedDir = tempWorkspace
            .appendingPathComponent("Courses", isDirectory: true)
            .appendingPathComponent("Math", isDirectory: true)
        try FileManager.default.createDirectory(at: nestedDir, withIntermediateDirectories: true)

        let coordinator = IPadWorkspaceCoordinator()
        let foundation = IPadWorkspaceFoundationState()
        coordinator.openWorkspaceForUITest(tempWorkspace)
        await waitUntilScanned(coordinator)

        guard let handwritten = await coordinator.createNewHandwrittenNote(
            title: "Calculus Lecture",
            inDirectory: nestedDir,
            selectImmediately: true
        ) else {
            return XCTFail("Expected handwritten note creation")
        }
        foundation.bindWorkspace(root: tempWorkspace, documents: coordinator.documents)
        foundation.activatePrimary(handwritten)
        XCTAssertEqual(coordinator.selectedDocument?.id, handwritten.id)

        // Defensive guard: activating the primary document as its own companion must be ignored.
        foundation.activateCompanion(handwritten)
        XCTAssertFalse(foundation.isSplit)
        XCTAssertNil(foundation.interaction.companionDocumentID)

        // Creating a linked OCR Markdown note with selectImmediately: false keeps the handwritten
        // note selected even in a deeply nested directory and opens the new note in companion split.
        let ocrMarkdown = LeafspanInkDocumentDescriptor.linkedOCRMarkdown(
            noteTitleBase: "Calculus Lecture",
            leafnoteFilename: handwritten.url.lastPathComponent,
            pageIndex: 1,
            recognizedText: "  Integral theorem notes  \n"
        )
        XCTAssertEqual(
            ocrMarkdown,
            "# Calculus Lecture\n\n![[Calculus Lecture.leafnote#page-2]]\n\nIntegral theorem notes\n"
        )
        XCTAssertEqual(
            LeafspanInkDocumentDescriptor.linkedOCRMarkdown(
                noteTitleBase: "Calculus Lecture",
                leafnoteFilename: handwritten.url.lastPathComponent,
                pageIndex: -1,
                recognizedText: "Page one"
            ),
            "# Calculus Lecture\n\n![[Calculus Lecture.leafnote#page-1]]\n\nPage one\n"
        )

        guard let linkedNote = coordinator.createNewNote(
            title: "Calculus Lecture Notes",
            inDirectory: nestedDir,
            initialContent: ocrMarkdown,
            selectImmediately: false
        ) else {
            return XCTFail("Expected linked OCR Markdown note creation")
        }

        // Wait briefly for any deep-refresh triggered by nested folder insertion.
        try? await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(coordinator.selectedDocument?.url.standardizedFileURL, handwritten.url.standardizedFileURL)
        XCTAssertEqual(try String(contentsOf: linkedNote.url, encoding: .utf8), ocrMarkdown)

        foundation.activateCompanion(linkedNote)
        XCTAssertTrue(foundation.isSplit)
        XCTAssertEqual(foundation.interaction.primaryDocumentID, handwritten.id)
        XCTAssertEqual(foundation.interaction.companionDocumentID, linkedNote.id)
    }

    func testFoundationSplitSwapAndPrimaryCompanionConflictInvariants() async throws {
        let docAURL = tempWorkspace.appendingPathComponent("Alpha.md")
        let docBURL = tempWorkspace.appendingPathComponent("Beta.md")
        let docCURL = tempWorkspace.appendingPathComponent("Gamma.md")
        try "# Alpha".write(to: docAURL, atomically: true, encoding: .utf8)
        try "# Beta".write(to: docBURL, atomically: true, encoding: .utf8)
        try "# Gamma".write(to: docCURL, atomically: true, encoding: .utf8)

        let docA = LeafspanDocument(url: docAURL, kind: .markdown)
        let docB = LeafspanDocument(url: docBURL, kind: .markdown)
        let docC = LeafspanDocument(url: docCURL, kind: .markdown)

        let foundation = IPadWorkspaceFoundationState()
        foundation.bindWorkspace(root: tempWorkspace, documents: [docA, docB, docC])
        foundation.activatePrimary(docA)
        foundation.activateCompanion(docB)
        XCTAssertTrue(foundation.isSplit)
        XCTAssertEqual(foundation.interaction.primaryDocumentID, docA.id)
        XCTAssertEqual(foundation.interaction.companionDocumentID, docB.id)

        // Swapping panes preserves split and atomically flips primary <-> companion.
        foundation.swapPrimaryAndCompanion()
        XCTAssertTrue(foundation.isSplit)
        XCTAssertEqual(foundation.interaction.primaryDocumentID, docB.id)
        XCTAssertEqual(foundation.interaction.companionDocumentID, docA.id)
        XCTAssertEqual(foundation.interaction.focusedPane, .primary)

        // Swapping back restores A as primary and B as companion.
        foundation.swapPrimaryAndCompanion()
        XCTAssertTrue(foundation.isSplit)
        XCTAssertEqual(foundation.interaction.primaryDocumentID, docA.id)
        XCTAssertEqual(foundation.interaction.companionDocumentID, docB.id)

        // Selecting the active companion document as primary clears the companion split
        // so switching to a third document later does not resurrect the old companion.
        foundation.activatePrimary(docB)
        XCTAssertFalse(foundation.isSplit)
        XCTAssertEqual(foundation.interaction.primaryDocumentID, docB.id)
        XCTAssertNil(foundation.interaction.companionDocumentID)
        XCTAssertEqual(foundation.interaction.layout, .browse)

        foundation.activatePrimary(docC)
        XCTAssertFalse(foundation.isSplit)
        XCTAssertNil(foundation.interaction.companionDocumentID)

        // Clearing primary (e.g. closing last tab / returning to Library) clears companion too.
        foundation.activateCompanion(docB)
        XCTAssertTrue(foundation.isSplit)
        foundation.activatePrimary(nil)
        XCTAssertFalse(foundation.isSplit)
        XCTAssertNil(foundation.interaction.primaryDocumentID)
        XCTAssertNil(foundation.interaction.companionDocumentID)

        // Deleting the primary file while split is active clears the orphaned companion.
        foundation.activatePrimary(docA)
        foundation.activateCompanion(docB)
        XCTAssertTrue(foundation.isSplit)
        foundation.migrateDocumentLocation(from: docAURL, to: nil)
        XCTAssertFalse(foundation.isSplit)
        XCTAssertNil(foundation.interaction.primaryDocumentID)
        XCTAssertNil(foundation.interaction.companionDocumentID)

        // Wait past the 250ms debounce so persistence writes, then verify restore drops
        // any orphan companion when primary disappears on disk before reopen.
        foundation.activatePrimary(docA)
        foundation.activateCompanion(docB)
        try? await Task.sleep(for: .milliseconds(350))

        let rehydrated = IPadWorkspaceFoundationState()
        let restoredPrimary = rehydrated.bindWorkspace(root: tempWorkspace, documents: [docB, docC])
        XCTAssertNil(restoredPrimary)
        XCTAssertFalse(rehydrated.isSplit)
        XCTAssertNil(rehydrated.interaction.primaryDocumentID)
        XCTAssertNil(rehydrated.interaction.companionDocumentID)
        XCTAssertEqual(rehydrated.interaction.layout, .browse)
    }

    func testShortNotePromotionMigratesTabsFavoritesCompanionAndGuardsInvalidTargets() async throws {
        let primaryURL = tempWorkspace.appendingPathComponent("Primary.md")
        try "# Primary".write(to: primaryURL, atomically: true, encoding: .utf8)

        let coordinator = IPadWorkspaceCoordinator()
        let foundation = IPadWorkspaceFoundationState()
        coordinator.onDocumentLocationChanged = { [weak foundation] oldURL, newURL in
            foundation?.migrateDocumentLocation(from: oldURL, to: newURL)
        }
        coordinator.openWorkspaceForUITest(tempWorkspace)
        await waitUntilScanned(coordinator)
        foundation.bindWorkspace(root: tempWorkspace, documents: coordinator.documents)

        let primaryDoc = try XCTUnwrap(coordinator.document(at: primaryURL))
        let shortDoc = try XCTUnwrap(
            coordinator.quickCapture(
                text: "Quick insight to promote",
                title: "Promoted Insight",
                tags: ["focus"],
                openAfterSave: true
            )
        )
        coordinator.toggleFavorite(shortDoc)
        XCTAssertTrue(coordinator.isFavorite(shortDoc))

        // Open Primary as active primary and the Short Note as split-view companion with custom session state.
        coordinator.selectedDocument = primaryDoc
        foundation.activatePrimary(primaryDoc)
        foundation.activateCompanion(shortDoc)
        foundation.updateSession(document: shortDoc) { $0.presentationMode = .edit }
        XCTAssertTrue(coordinator.openTabs.contains(where: { $0.id == shortDoc.id }))
        XCTAssertEqual(foundation.interaction.companionDocumentID, shortDoc.id)

        // Promote from Library Short Notes feed (selectImmediately: false so caller animates opening).
        coordinator.selectedDocument = nil
        let promotedResult = await coordinator.promoteShortNote(shortDoc, selectImmediately: false)
        let promoted = try XCTUnwrap(promotedResult)
        XCTAssertEqual(promoted.url.deletingLastPathComponent().standardizedFileURL, tempWorkspace.standardizedFileURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: shortDoc.url.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: promoted.url.path))

        // Open tabs, favorites, recents, workspace lookup, and foundation split/session all migrate in-place.
        XCTAssertNil(coordinator.document(at: shortDoc.url))
        XCTAssertEqual(coordinator.document(at: promoted.url)?.id, promoted.id)
        XCTAssertFalse(coordinator.openTabs.contains(where: { $0.id == shortDoc.id }))
        XCTAssertEqual(coordinator.openTabs.filter { $0.id == promoted.id }.count, 1)
        XCTAssertTrue(coordinator.isFavorite(promoted))
        XCTAssertFalse(coordinator.isFavorite(shortDoc))
        XCTAssertTrue(coordinator.recentPaths.contains(promoted.id))
        XCTAssertFalse(coordinator.recentPaths.contains(shortDoc.id))
        XCTAssertEqual(foundation.interaction.companionDocumentID, promoted.id)
        XCTAssertEqual(foundation.session(for: promoted).presentationMode, .edit)

        // Wait briefly for refreshShortNotes() and ensure the promoted note is no longer listed as a short note.
        for _ in 0..<40 {
            if !coordinator.shortNoteDocuments.contains(where: { $0.id == shortDoc.id }) { break }
            try? await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertFalse(coordinator.shortNoteDocuments.contains(where: { $0.id == shortDoc.id }))
        XCTAssertFalse(coordinator.shortNotes.contains(where: { $0.relativePath.hasSuffix(shortDoc.url.lastPathComponent) }))

        // Selecting the promoted doc afterwards must not duplicate its migrated tab.
        coordinator.selectedDocument = promoted
        XCTAssertEqual(coordinator.openTabs.filter { $0.id == promoted.id }.count, 1)

        // Promoting an evicted/missing short note must fail safely without corrupting state.
        let evictedURL = tempWorkspace
            .appendingPathComponent(LeafspanShortNoteParser.folderName, isDirectory: true)
            .appendingPathComponent("evicted-note.md")
        let placeholder = LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: evictedURL)
        try Data("placeholder".utf8).write(to: placeholder, options: .atomic)
        let evictedDoc = LeafspanDocument(url: evictedURL, kind: .markdown)
        let failedPromotion = await coordinator.promoteShortNote(evictedDoc, selectImmediately: false)
        XCTAssertNil(failedPromotion)
        XCTAssertNotNil(coordinator.errorMessage)
        XCTAssertTrue(coordinator.isFavorite(promoted))

        // Merging multiple short notes and registering the output immediately makes it resolvable
        // in workspace lookups without overwriting selection.
        let s1 = try XCTUnwrap(coordinator.quickCapture(text: "First fragment", openAfterSave: false))
        let s2 = try XCTUnwrap(coordinator.quickCapture(text: "Second fragment", openAfterSave: false))
        let mergedURL = try LeafspanShortNoteStore.mergeToLongNote(
            urls: [s1.url, s2.url],
            title: "Merged Insight",
            workspaceRoot: tempWorkspace,
            removeOriginals: false
        )
        coordinator.selectedDocument = nil
        coordinator.registerCreatedDocument(at: mergedURL, kind: .markdown, selectImmediately: false)
        XCTAssertNil(coordinator.selectedDocument)
        XCTAssertEqual(coordinator.document(at: mergedURL)?.url.standardizedFileURL, mergedURL.standardizedFileURL)
    }

    func testPDFStudyNoteCompanionSyncAndRelocationLifecycle() async throws {
        let pdfURL = tempWorkspace.appendingPathComponent("Paper.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: pdfURL)

        let studyNoteURL = try IPadPDFDocumentHelpers.createStudyNote(for: pdfURL)
        let otherNoteURL = tempWorkspace.appendingPathComponent("Other.md")
        try "# Other".write(to: otherNoteURL, atomically: true, encoding: .utf8)

        let prefKey = IPadPDFDocumentHelpers.studyNotePreferenceKey(for: pdfURL)
        UserDefaults.standard.removeObject(forKey: prefKey)
        defer { UserDefaults.standard.removeObject(forKey: prefKey) }

        // Adjacent "<Title> - Notes.md" is discovered even when no preference key is stored yet.
        let discovered = IPadPDFDocumentHelpers.resolveStudyNoteURL(for: pdfURL, storedStudyNotePath: nil)
        XCTAssertEqual(discovered?.standardizedFileURL, studyNoteURL.standardizedFileURL)

        let coordinator = IPadWorkspaceCoordinator()
        let foundation = IPadWorkspaceFoundationState()
        coordinator.onDocumentLocationChanged = { [weak foundation] oldURL, newURL in
            foundation?.migrateDocumentLocation(from: oldURL, to: newURL)
        }
        coordinator.openWorkspaceForUITest(tempWorkspace)
        await waitUntilScanned(coordinator)
        foundation.bindWorkspace(root: tempWorkspace, documents: coordinator.documents)

        let pdfDoc = try XCTUnwrap(coordinator.document(at: pdfURL))
        let studyDoc = try XCTUnwrap(coordinator.document(at: studyNoteURL))
        let otherDoc = try XCTUnwrap(coordinator.document(at: otherNoteURL))

        coordinator.selectedDocument = pdfDoc
        foundation.activatePrimary(pdfDoc)
        foundation.activateCompanion(studyDoc)
        UserDefaults.standard.set(studyDoc.url.standardizedFileURL.path, forKey: prefKey)

        // 1. Active Study Mode with matching companion remains open.
        let activeSync = IPadPDFDocumentHelpers.reconcileStudyNoteState(
            pdfURL: pdfURL,
            currentStudyNoteURL: studyDoc.url,
            showsStudyNote: true,
            companionDocumentID: foundation.interaction.companionDocumentID,
            storedStudyNotePath: UserDefaults.standard.string(forKey: prefKey)
        )
        XCTAssertTrue(activeSync.shouldShowStudyNote)
        XCTAssertEqual(activeSync.studyNoteURL?.standardizedFileURL, studyDoc.url.standardizedFileURL)

        // 2. Renaming the study note migrates preference + companion ID so Study Mode stays bound.
        coordinator.renameDocument(studyDoc, to: "Paper Seminar Notes")
        let renamedURL = tempWorkspace.appendingPathComponent("Paper Seminar Notes.md")
        defer {
            let renamedPref = IPadPDFDocumentHelpers.studyNotePreferenceKey(for: pdfURL)
            UserDefaults.standard.removeObject(forKey: renamedPref)
        }
        let renamedSync = IPadPDFDocumentHelpers.reconcileStudyNoteState(
            pdfURL: pdfURL,
            currentStudyNoteURL: studyDoc.url,
            showsStudyNote: true,
            companionDocumentID: foundation.interaction.companionDocumentID,
            storedStudyNotePath: UserDefaults.standard.string(forKey: prefKey)
        )
        XCTAssertTrue(renamedSync.shouldShowStudyNote)
        XCTAssertEqual(renamedSync.studyNoteURL?.standardizedFileURL, renamedURL.standardizedFileURL)

        // 3. Switching companion to another document exits PDF Study Mode instead of nesting a 3-pane split.
        foundation.activateCompanion(otherDoc)
        let switchedSync = IPadPDFDocumentHelpers.reconcileStudyNoteState(
            pdfURL: pdfURL,
            currentStudyNoteURL: renamedURL,
            showsStudyNote: true,
            companionDocumentID: foundation.interaction.companionDocumentID,
            storedStudyNotePath: UserDefaults.standard.string(forKey: prefKey)
        )
        XCTAssertFalse(switchedSync.shouldShowStudyNote)
        XCTAssertEqual(switchedSync.studyNoteURL?.standardizedFileURL, renamedURL.standardizedFileURL)

        // 4. Closing companion via menu/tab clears Study Mode while preserving remembered study note URL.
        foundation.activateCompanion(nil)
        let closedSync = IPadPDFDocumentHelpers.reconcileStudyNoteState(
            pdfURL: pdfURL,
            currentStudyNoteURL: renamedURL,
            showsStudyNote: true,
            companionDocumentID: foundation.interaction.companionDocumentID,
            storedStudyNotePath: UserDefaults.standard.string(forKey: prefKey)
        )
        XCTAssertFalse(closedSync.shouldShowStudyNote)
        XCTAssertEqual(closedSync.studyNoteURL?.standardizedFileURL, renamedURL.standardizedFileURL)

        // 5. Deleting the study note clears stale studyNoteURL instead of keeping a dead file reference.
        let renamedDoc = try XCTUnwrap(coordinator.document(at: renamedURL))
        XCTAssertTrue(coordinator.deleteDocument(renamedDoc))
        let deletedSync = IPadPDFDocumentHelpers.reconcileStudyNoteState(
            pdfURL: pdfURL,
            currentStudyNoteURL: renamedURL,
            showsStudyNote: true,
            companionDocumentID: foundation.interaction.companionDocumentID,
            storedStudyNotePath: UserDefaults.standard.string(forKey: prefKey)
        )
        XCTAssertFalse(deletedSync.shouldShowStudyNote)
        XCTAssertNil(deletedSync.studyNoteURL)
    }

    func testSwitchingDocumentClearsPDFBoundStudyNoteCompanionWithoutDisturbingGenericSplit() async throws {
        let pdfURL = tempWorkspace.appendingPathComponent("Paper.pdf")
        let studyURL = tempWorkspace.appendingPathComponent("Paper Notes.md")
        let otherURL = tempWorkspace.appendingPathComponent("Other Note.md")
        try Data("%PDF-1.4\n".utf8).write(to: pdfURL)
        try "# Paper Notes".write(to: studyURL, atomically: true, encoding: .utf8)
        try "# Other".write(to: otherURL, atomically: true, encoding: .utf8)

        let coordinator = IPadWorkspaceCoordinator()
        let foundation = IPadWorkspaceFoundationState()
        coordinator.openWorkspaceForUITest(tempWorkspace)
        await waitUntilScanned(coordinator)
        foundation.bindWorkspace(root: tempWorkspace, documents: coordinator.documents)

        let pdfDoc = try XCTUnwrap(coordinator.document(at: pdfURL))
        let studyDoc = try XCTUnwrap(coordinator.document(at: studyURL))
        let otherDoc = try XCTUnwrap(coordinator.document(at: otherURL))

        // 1. Opening PDF Study Note binds companion to the primary PDF.
        foundation.activatePrimary(pdfDoc)
        foundation.activateCompanion(studyDoc, isPDFStudyNote: true)
        XCTAssertTrue(foundation.isSplit)
        XCTAssertTrue(foundation.isCompanionBoundToPrimaryStudyNote)

        // 2. Activating the same PDF again (e.g. clicking a [p.2] citation link inside Study Note) keeps Study Note open.
        foundation.activatePrimary(pdfDoc)
        XCTAssertTrue(foundation.isSplit)
        XCTAssertEqual(foundation.interaction.companionDocumentID, studyDoc.id)
        XCTAssertEqual(foundation.interaction.focusedPane, .primary)
        XCTAssertTrue(foundation.isCompanionBoundToPrimaryStudyNote)

        // 3. Switching to another primary document clears the PDF-bound Study Note instead of leaking a zombie split.
        foundation.activatePrimary(otherDoc)
        XCTAssertFalse(foundation.isSplit)
        XCTAssertNil(foundation.interaction.companionDocumentID)
        XCTAssertFalse(foundation.isCompanionBoundToPrimaryStudyNote)

        // 4. Re-opening PDF Study Note then swapping panes promotes it to a generic split cleanly.
        foundation.activatePrimary(pdfDoc)
        foundation.activateCompanion(studyDoc, isPDFStudyNote: true)
        foundation.swapPrimaryAndCompanion()
        XCTAssertTrue(foundation.isSplit)
        XCTAssertFalse(foundation.isCompanionBoundToPrimaryStudyNote)
        XCTAssertEqual(foundation.interaction.primaryDocumentID, studyDoc.id)
        XCTAssertEqual(foundation.interaction.companionDocumentID, pdfDoc.id)

        // 5. Generic companion splits stay pinned across primary document switches.
        foundation.activatePrimary(otherDoc)
        XCTAssertTrue(foundation.isSplit)
        XCTAssertEqual(foundation.interaction.companionDocumentID, pdfDoc.id)
    }

    func testTwoPhaseScanPreservesSubfolderSessionsAndDeepLinkResolution() async throws {
        let projectsDir = tempWorkspace.appendingPathComponent("Projects", isDirectory: true)
        let pdfsDir = tempWorkspace.appendingPathComponent("PDFs", isDirectory: true)
        let shortNotesDir = tempWorkspace.appendingPathComponent(LeafspanShortNoteParser.folderName, isDirectory: true)
        try FileManager.default.createDirectory(at: projectsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: pdfsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: shortNotesDir, withIntermediateDirectories: true)

        let topURL = tempWorkspace.appendingPathComponent("Top.md")
        let specURL = projectsDir.appendingPathComponent("Spec.md")
        let pdfURL = pdfsDir.appendingPathComponent("Paper.pdf")
        let shortURL = shortNotesDir.appendingPathComponent("2026-12-23.md")
        try "# Top".write(to: topURL, atomically: true, encoding: .utf8)
        try "# Spec".write(to: specURL, atomically: true, encoding: .utf8)
        try Data("%PDF-1.4\n".utf8).write(to: pdfURL)
        try "# Short Note".write(to: shortURL, atomically: true, encoding: .utf8)

        let topDoc = LeafspanDocument(url: topURL, kind: .markdown)
        let specDoc = LeafspanDocument(url: specURL, kind: .markdown)
        let pdfDoc = LeafspanDocument(url: pdfURL, kind: .pdf)

        let shallowDocs = [
            LeafspanDocument(url: projectsDir, kind: .folder, children: []),
            LeafspanDocument(url: pdfsDir, kind: .folder, children: []),
            topDoc
        ]
        let fullDocs = [
            LeafspanDocument(url: projectsDir, kind: .folder, children: [specDoc]),
            LeafspanDocument(url: pdfsDir, kind: .folder, children: [pdfDoc]),
            topDoc
        ]

        let studyPrefKey = IPadPDFDocumentHelpers.studyNotePreferenceKey(for: pdfURL)
        UserDefaults.standard.set(specURL.standardizedFileURL.path, forKey: studyPrefKey)
        defer { UserDefaults.standard.removeObject(forKey: studyPrefKey) }

        let initial = IPadWorkspaceFoundationState()
        initial.bindWorkspace(root: tempWorkspace, documents: fullDocs, isFullScanComplete: true)
        initial.activatePrimary(specDoc)
        initial.activateCompanion(pdfDoc)
        initial.updateSession(document: specDoc) { $0.presentationMode = .edit }
        initial.updateSession(document: pdfDoc) { $0.viewport.page = 4 }
        try? await Task.sleep(for: .milliseconds(350))

        // Phase 1 shallow scan must not drop subfolder sessions, split panes, or PDF study-note keys.
        let rehydrated = IPadWorkspaceFoundationState()
        XCTAssertNil(rehydrated.bindWorkspace(root: tempWorkspace, documents: [], isFullScanComplete: false))
        XCTAssertNil(rehydrated.bindWorkspace(root: tempWorkspace, documents: shallowDocs, isFullScanComplete: false))
        try? await Task.sleep(for: .milliseconds(300))

        // Phase 2 full scan restores the subfolder primary/companion split and viewport/mode state.
        let restored = rehydrated.bindWorkspace(root: tempWorkspace, documents: fullDocs, isFullScanComplete: true)
        XCTAssertEqual(restored?.id, specDoc.id)
        XCTAssertTrue(rehydrated.isSplit)
        XCTAssertEqual(rehydrated.interaction.primaryDocumentID, specDoc.id)
        XCTAssertEqual(rehydrated.interaction.companionDocumentID, pdfDoc.id)
        XCTAssertEqual(rehydrated.session(for: specDoc).presentationMode, .edit)
        XCTAssertEqual(rehydrated.session(for: pdfDoc).viewport.page, 4)
        XCTAssertEqual(UserDefaults.standard.string(forKey: studyPrefKey), specURL.standardizedFileURL.path)

        // Live selection made during Phase 1 must survive Phase 2 completion without clobbering.
        let liveUser = IPadWorkspaceFoundationState()
        _ = liveUser.bindWorkspace(root: tempWorkspace, documents: shallowDocs, isFullScanComplete: false)
        liveUser.activatePrimary(topDoc)
        _ = liveUser.bindWorkspace(root: tempWorkspace, documents: fullDocs, isFullScanComplete: true)
        XCTAssertEqual(liveUser.interaction.primaryDocumentID, topDoc.id)
        XCTAssertEqual(liveUser.session(for: pdfDoc).viewport.page, 4)

        // Deep links to subfolder short notes wait for full scan completion, then resolve or drop missing.
        let coordinator = IPadWorkspaceCoordinator()
        coordinator.openWorkspaceForUITest(tempWorkspace)
        let shortRelPath = "\(LeafspanShortNoteParser.folderName)/2026-12-23.md"
        XCTAssertEqual(
            IPadDeepLinkOpenResolution.evaluate(relativePath: shortRelPath, in: coordinator),
            .waitForFullScan
        )

        for _ in 0..<80 {
            if coordinator.hasCompletedFullScan { break }
            try? await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(coordinator.hasCompletedFullScan)
        if case .open(let matchedShort) = IPadDeepLinkOpenResolution.evaluate(
            relativePath: shortRelPath,
            in: coordinator
        ) {
            XCTAssertEqual(matchedShort.url.standardizedFileURL, shortURL.standardizedFileURL)
        } else {
            XCTFail("Expected subfolder deep link to resolve after full scan completion")
        }
        XCTAssertEqual(
            IPadDeepLinkOpenResolution.evaluate(
                relativePath: "\(LeafspanShortNoteParser.folderName)/does-not-exist.md",
                in: coordinator
            ),
            .dropMissing
        )
    }

    func testShelfThumbnailCachePruneStaleEntriesEvictsDeletedItemsAcrossSymlinkedRoots() async throws {
        let cache = IPadShelfThumbnailCache.shared
        cache.clearMemoryCaches()

        let otherWorkspace = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafspanOtherThumbRoot-\(UUID().uuidString)", isDirectory: true)
        let symlinkRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafspanSymlinkThumbRoot-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: otherWorkspace, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: symlinkRoot, withDestinationURL: tempWorkspace)
        defer {
            try? FileManager.default.removeItem(at: otherWorkspace)
            try? FileManager.default.removeItem(at: symlinkRoot)
            cache.clearMemoryCaches()
        }

        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40))
        let pngData = renderer.pngData { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
        }

        let keptImageURL = tempWorkspace.appendingPathComponent("Kept.png")
        let staleImageURL = tempWorkspace.appendingPathComponent("Deleted.png")
        let keptNoteURL = tempWorkspace.appendingPathComponent("KeptNote.md")
        let staleNoteURL = tempWorkspace.appendingPathComponent("DeletedNote.md")
        let otherImageURL = otherWorkspace.appendingPathComponent("Other.png")

        try pngData.write(to: keptImageURL)
        try pngData.write(to: staleImageURL)
        try pngData.write(to: otherImageURL)
        try "# Kept Note\nBody preview line.".write(to: keptNoteURL, atomically: true, encoding: .utf8)
        try "# Deleted Note\nStale preview line.".write(to: staleNoteURL, atomically: true, encoding: .utf8)

        let keptImageDoc = LeafspanDocument(url: keptImageURL, kind: .image)
        let staleImageDoc = LeafspanDocument(url: staleImageURL, kind: .image)
        let keptNoteDoc = LeafspanDocument(url: keptNoteURL, kind: .markdown)
        let staleNoteDoc = LeafspanDocument(url: staleNoteURL, kind: .markdown)
        let otherImageDoc = LeafspanDocument(url: otherImageURL, kind: .image)

        let loadedKeptImg = await cache.loadThumbnail(for: keptImageDoc)
        let loadedStaleImg = await cache.loadThumbnail(for: staleImageDoc)
        let loadedOtherImg = await cache.loadThumbnail(for: otherImageDoc)
        let loadedKeptExcerpt = await cache.loadMarkdownExcerpt(for: keptNoteDoc)
        let loadedStaleExcerpt = await cache.loadMarkdownExcerpt(for: staleNoteDoc)

        XCTAssertNotNil(loadedKeptImg)
        XCTAssertNotNil(loadedStaleImg)
        XCTAssertNotNil(loadedOtherImg)
        XCTAssertNotNil(loadedKeptExcerpt)
        XCTAssertNotNil(loadedStaleExcerpt)

        // Delete stale files and prune via symlinked root using canonical valid paths.
        try FileManager.default.removeItem(at: staleImageURL)
        try FileManager.default.removeItem(at: staleNoteURL)
        let validPaths: Set<String> = [
            keptImageURL.resolvingSymlinksInPath().standardizedFileURL.path,
            keptNoteURL.resolvingSymlinksInPath().standardizedFileURL.path
        ]
        let prunedCount = cache.pruneStaleEntries(
            underRoot: symlinkRoot.path,
            keepingPaths: validPaths
        )

        XCTAssertEqual(prunedCount, 2)
        XCTAssertNil(cache.cachedImage(for: staleImageURL))
        XCTAssertNil(cache.cachedExcerpt(for: staleNoteURL))
        XCTAssertNotNil(cache.cachedImage(for: keptImageURL))
        XCTAssertNotNil(cache.cachedExcerpt(for: keptNoteURL))
        XCTAssertNotNil(cache.cachedImage(for: otherImageURL))
    }

    func testShelfThumbnailExcerptStripsFrontmatterAndSplitsLinesOnCRLF() async throws {
        let cache = IPadShelfThumbnailCache.shared
        cache.clearMemoryCaches()
        defer { cache.clearMemoryCaches() }

        let noteURL = tempWorkspace.appendingPathComponent("CRLFExcerptNote.md")
        let content = "---\r\ntitle: Secret Frontmatter\r\ntags: [hidden]\r\n---\r\n# Heading Line\r\nSecond line content.\r\nThird line content."
        try content.write(to: noteURL, atomically: true, encoding: .utf8)

        let doc = LeafspanDocument(url: noteURL, kind: .markdown)
        let excerpt = await cache.loadMarkdownExcerpt(for: doc)

        XCTAssertEqual(excerpt, "Heading Line\nSecond line content.\nThird line content.")
    }

    func testShelfThumbnailSkipsEvictedPlaceholderAndLockedPDF() async throws {
        let cache = IPadShelfThumbnailCache.shared
        cache.clearMemoryCaches()
        defer { cache.clearMemoryCaches() }

        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 160, height: 200))
        let pdfBytes = renderer.pdfData { ctx in
            ctx.beginPage()
            UIColor.black.setFill()
            ctx.fill(CGRect(x: 16, y: 16, width: 80, height: 24))
        }

        // 1. Evicted iCloud PDF placeholder (sibling .icloud without materialized file) must not render a thumbnail.
        let evictedPDF = tempWorkspace.appendingPathComponent("EvictedShelf.pdf")
        try Data("stub".utf8).write(to: tempWorkspace.appendingPathComponent(".EvictedShelf.pdf.icloud"))
        XCTAssertTrue(IPadCoordinatedFileReader.isEvictedPlaceholder(at: evictedPDF))
        let evictedDoc = LeafspanDocument(url: evictedPDF, kind: .pdf)
        let evictedThumb = await cache.loadThumbnail(for: evictedDoc)
        XCTAssertNil(evictedThumb)
        XCTAssertNil(cache.cachedImage(for: evictedPDF))

        // 2. Evicted iCloud image placeholder (sibling .icloud without materialized file) must not trigger loadDownsampledImage.
        let evictedImage = tempWorkspace.appendingPathComponent("EvictedShelf.png")
        try Data("stub".utf8).write(to: tempWorkspace.appendingPathComponent(".EvictedShelf.png.icloud"))
        XCTAssertTrue(IPadCoordinatedFileReader.isEvictedPlaceholder(at: evictedImage))
        let evictedImageDoc = LeafspanDocument(url: evictedImage, kind: .image)
        let evictedImageThumb = await cache.loadThumbnail(for: evictedImageDoc)
        XCTAssertNil(evictedImageThumb)
        XCTAssertNil(cache.cachedImage(for: evictedImage))

        // 3. Password-locked PDF must be skipped by both shelf thumbnail cache and document info metrics.
        let unlockedPDF = try XCTUnwrap(PDFDocument(data: pdfBytes))
        let lockedPDFURL = tempWorkspace.appendingPathComponent("LockedShelf.pdf")
        let wroteLocked = unlockedPDF.write(
            to: lockedPDFURL,
            withOptions: [
                .ownerPasswordOption: "owner-secret",
                .userPasswordOption: "user-secret"
            ]
        )
        XCTAssertTrue(wroteLocked)
        let lockedDoc = LeafspanDocument(url: lockedPDFURL, kind: .pdf)
        let lockedThumb = await cache.loadThumbnail(for: lockedDoc)
        XCTAssertNil(lockedThumb)
        let lockedMeta = await IPadDocumentInfoMetadataLoader.loadMetadata(for: lockedPDFURL, kind: .pdf)
        XCTAssertTrue(lockedMeta.metrics.isEmpty)
    }

    func testBrokenLinkNoteCreationAndSelectDocumentAcrossSymlinkedWorkspace() async throws {
        let symlinkRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafspanLinkGraphSymlink-\(UUID().uuidString)", isDirectory: true)
        let outsideFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafspanOutside-\(UUID().uuidString).md")
        try FileManager.default.createSymbolicLink(at: symlinkRoot, withDestinationURL: tempWorkspace)
        try "# Outside".write(to: outsideFile, atomically: true, encoding: .utf8)
        defer {
            try? FileManager.default.removeItem(at: symlinkRoot)
            try? FileManager.default.removeItem(at: outsideFile)
        }

        let sourceURL = tempWorkspace.appendingPathComponent("Source.md")
        try "# Source\nSee [[Missing Topic]] and [[Projects/Deep Missing]].".write(
            to: sourceURL,
            atomically: true,
            encoding: .utf8
        )

        let coordinator = IPadWorkspaceCoordinator()
        coordinator.openWorkspaceForUITest(symlinkRoot)
        for _ in 0..<80 {
            if coordinator.hasCompletedFullScan { break }
            try? await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(coordinator.hasCompletedFullScan)

        // Canonical centerURL vs symlinked workspaceRoot must still resolve relative path.
        let canonicalSourceURL = sourceURL.resolvingSymlinksInPath().standardizedFileURL
        XCTAssertEqual(
            IPadLocalGraphPopover.relativePath(of: canonicalSourceURL, in: symlinkRoot),
            "Source.md"
        )
        let canonicalMissing = try LeafspanBrokenLinkNoteCreator.createMissingNote(
            for: "Missing Topic",
            relativeTo: canonicalSourceURL,
            workspaceRoot: symlinkRoot
        )
        coordinator.selectDocument(at: canonicalMissing)
        XCTAssertNotNil(coordinator.selectedDocument)
        XCTAssertEqual(
            coordinator.selectedDocument?.url.standardizedFileURL.path,
            symlinkRoot.appendingPathComponent("Missing Topic.md").standardizedFileURL.path
        )
        XCTAssertNotNil(coordinator.document(at: canonicalMissing))

        // Nested subfolder broken link creation also registers and selects immediately.
        let nestedCreated = try LeafspanBrokenLinkNoteCreator.createMissingNote(
            for: "Projects/Deep Missing",
            relativeTo: canonicalSourceURL,
            workspaceRoot: symlinkRoot
        )
        coordinator.selectDocument(at: nestedCreated)
        XCTAssertEqual(
            coordinator.selectedDocument?.url.standardizedFileURL.path,
            symlinkRoot.appendingPathComponent("Projects/Deep Missing.md").standardizedFileURL.path
        )

        // Security & edge cases: out-of-workspace, interior symlink, folder, and missing files are rejected.
        let interiorSymlink = tempWorkspace.appendingPathComponent("EscapeLink.md")
        try FileManager.default.createSymbolicLink(at: interiorSymlink, withDestinationURL: outsideFile)
        XCTAssertNil(IPadWorkspaceURLResolver.openableDocumentCandidate(at: outsideFile, in: symlinkRoot))
        XCTAssertNil(IPadWorkspaceURLResolver.openableDocumentCandidate(at: interiorSymlink, in: symlinkRoot))
        XCTAssertNil(IPadWorkspaceURLResolver.openableDocumentCandidate(
            at: symlinkRoot.appendingPathComponent("Projects", isDirectory: true),
            in: symlinkRoot
        ))
        XCTAssertNil(IPadWorkspaceURLResolver.openableDocumentCandidate(
            at: symlinkRoot.appendingPathComponent("DoesNotExist.md"),
            in: symlinkRoot
        ))

        coordinator.selectDocument(at: outsideFile)
        XCTAssertNil(coordinator.selectedDocument)
    }

    func testMarkdownSaveCoordinatorSerializesSavesDetectsFirstSaveConflictsAndPreservesTagEdits() async throws {
        IPadMarkdownMemoryCache.shared.evictAll()
        let noteURL = tempWorkspace.appendingPathComponent("PersistenceRace.md")
        try "# Initial Title\n\nBody v1".write(to: noteURL, atomically: true, encoding: .utf8)

        // 1. IPadCoordinatedFileReader.loadMarkdown captures diskModifiedAt so first-save external edits conflict safely.
        var state1 = try IPadCoordinatedFileReader.loadMarkdown(from: noteURL)
        let loadedMod = try XCTUnwrap(state1.diskModifiedAt)

        // 2. Two rapid back-to-back saves prime cache immediately, serialize FIFO, and chain mtime without false conflicts.
        state1.updateDraft("# Initial Title\n\nBody v2")
        var state2 = state1
        state2.updateDraft("# Initial Title\n\nBody v3")

        var completions: [Result<LeafspanMarkdownDocumentState, Error>] = []
        IPadMarkdownSaveCoordinator.shared.enqueueSave(state1, for: noteURL) { completions.append($0) }
        IPadMarkdownSaveCoordinator.shared.enqueueSave(state2, for: noteURL) { completions.append($0) }

        // Synchronously primed fast cache reflects latest draft before background disk write finishes.
        XCTAssertEqual(IPadMarkdownMemoryCache.shared.cachedFast(for: noteURL)?.draft, "# Initial Title\n\nBody v3")

        await IPadMarkdownSaveCoordinator.shared.waitForPendingSaves(at: noteURL)
        XCTAssertEqual(completions.count, 2)
        for result in completions {
            let saved = try result.get()
            XCTAssertNil(saved.lastConflictCopyURL)
            XCTAssertFalse(saved.isDirty)
        }
        let diskAfterChain = try String(contentsOf: noteURL, encoding: .utf8)
        XCTAssertEqual(diskAfterChain, "# Initial Title\n\nBody v3")
        XCTAssertEqual(IPadMarkdownMemoryCache.shared.cachedFast(for: noteURL)?.draft, "# Initial Title\n\nBody v3")

        // 3. Tag mutation queued behind an in-flight body save preserves both body edits and new frontmatter tags.
        var state3 = try IPadCoordinatedFileReader.loadMarkdown(from: noteURL)
        state3.updateDraft("# Initial Title\n\nBody v4 before tag")
        IPadMarkdownSaveCoordinator.shared.enqueueSave(state3, for: noteURL)

        let taggedContent = try await IPadMarkdownSaveCoordinator.shared.performSerializedMutation(at: noteURL) { url in
            try LeafspanFrontmatterTagEditor.saveTags(["release", "qa"], to: url)
        }
        XCTAssertTrue(taggedContent.contains("Body v4 before tag"))
        XCTAssertTrue(taggedContent.contains("release"))
        XCTAssertTrue(taggedContent.contains("qa"))
        let reloadedAfterTag = try IPadCoordinatedFileReader.loadMarkdown(from: noteURL)
        XCTAssertTrue(reloadedAfterTag.draft.contains("Body v4 before tag"))
        XCTAssertTrue(reloadedAfterTag.draft.contains("release"))

        // 4. First save after an external modification (using stale diskModifiedAt) writes a conflict copy instead of overwriting.
        var staleOpen = try IPadCoordinatedFileReader.loadMarkdown(from: noteURL)
        let baseMod = try XCTUnwrap(staleOpen.diskModifiedAt)
        try "# External Update\n\nFrom another device".write(to: noteURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.modificationDate: max(baseMod, loadedMod).addingTimeInterval(20)],
            ofItemAtPath: noteURL.path
        )
        staleOpen.updateDraft("# Local Unsaved Edit")
        var conflictResult: LeafspanMarkdownDocumentState?
        IPadMarkdownSaveCoordinator.shared.enqueueSave(staleOpen, for: noteURL) { result in
            conflictResult = try? result.get()
        }
        await IPadMarkdownSaveCoordinator.shared.waitForPendingSaves(at: noteURL)
        let conflictURL = try XCTUnwrap(conflictResult?.lastConflictCopyURL)
        XCTAssertEqual(try String(contentsOf: noteURL, encoding: .utf8), "# External Update\n\nFrom another device")
        XCTAssertEqual(try String(contentsOf: conflictURL, encoding: .utf8), "# Local Unsaved Edit")
    }

    func testInkPackageSaveCoordinatorSerializesWritesAndBlocksReopenReads() async throws {
        let bundleURL = tempWorkspace.appendingPathComponent("SwapRace.leafnote", isDirectory: true)
        let store = LeafspanInkPackageStore(rootURL: bundleURL)
        let pageID = LeafspanInkPageID(rawValue: "page-1")
        let layer = LeafspanInkLayerDescriptor(id: LeafspanInkLayerID(rawValue: "layer-page-1"), pageID: pageID)
        let doc = LeafspanInkDocumentDescriptor(
            pages: [
                LeafspanInkPageDescriptor(
                    id: pageID,
                    coordinateSpace: LeafspanInkCoordinateSpace(
                        canvasSize: LeafspanInkCanvasSize(width: 1024, height: 1366)
                    )
                )
            ],
            layers: [layer]
        )
        try await store.saveDocument(doc)
        try await store.savePayload(Data("stroke-v1".utf8), for: layer)

        // Simulate outgoing view `onDisappear` flushing stroke-v2 slowly while a
        // freshly mounted view (reopen or Swap Panes) waits before reading back.
        IPadInkPackageSaveCoordinator.shared.enqueueWrite(for: bundleURL) {
            try await Task.sleep(for: .milliseconds(60))
            try await store.savePayload(Data("stroke-v2".utf8), for: layer)
            try await store.saveDocument(doc)
        }
        IPadInkPackageSaveCoordinator.shared.enqueueWrite(for: bundleURL) {
            try await store.savePayload(Data("stroke-v3".utf8), for: layer)
        }

        await IPadInkPackageSaveCoordinator.shared.waitForPendingWrites(at: bundleURL)
        let loadedData = try await store.loadPayload(for: layer)
        let reloaded = try XCTUnwrap(loadedData)
        XCTAssertEqual(String(data: reloaded, encoding: .utf8), "stroke-v3")
    }

    func testDeleteDocumentCancelsPendingMarkdownSaveClearsMemoryCacheAndAllowsRecreation() async throws {
        IPadMarkdownMemoryCache.shared.evictAll()
        let coordinator = IPadWorkspaceCoordinator()
        coordinator.openWorkspaceForUITest(tempWorkspace)
        await waitUntilScanned(coordinator)

        let folder = try XCTUnwrap(coordinator.createNewFolder(name: "Projects"))
        let note = try XCTUnwrap(coordinator.createNewNote(title: "Draft", inDirectory: folder.url, initialContent: "# v0"))
        var state1 = try IPadCoordinatedFileReader.loadMarkdown(from: note.url)
        state1.updateDraft("# v1 in-flight")
        var state2 = state1
        state2.updateDraft("# v2 queued")

        // Queue two saves (second stays queued behind first) and delete the parent folder immediately.
        IPadMarkdownSaveCoordinator.shared.enqueueSave(state1, for: note.url)
        IPadMarkdownSaveCoordinator.shared.enqueueSave(state2, for: note.url)
        XCTAssertNotNil(IPadMarkdownMemoryCache.shared.cachedFast(for: note.url))

        XCTAssertTrue(coordinator.deleteDocument(folder))
        XCTAssertNil(IPadMarkdownMemoryCache.shared.cachedFast(for: note.url))

        await IPadMarkdownSaveCoordinator.shared.waitForPendingSaves(at: note.url)
        try await Task.sleep(for: .milliseconds(80))

        XCTAssertFalse(FileManager.default.fileExists(atPath: note.url.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.url.path))
        XCTAssertNil(IPadMarkdownMemoryCache.shared.cachedFast(for: note.url))

        // Delete a single file with an in-flight save, then immediately recreate a file at the same path.
        let recreatedTarget = try XCTUnwrap(coordinator.createNewNote(title: "Reborn", initialContent: "# Old"))
        var oldEdit = try IPadCoordinatedFileReader.loadMarkdown(from: recreatedTarget.url)
        oldEdit.updateDraft("# Stale Old Edit")
        IPadMarkdownSaveCoordinator.shared.enqueueSave(oldEdit, for: recreatedTarget.url)
        XCTAssertTrue(coordinator.deleteDocument(recreatedTarget))
        let fresh = try XCTUnwrap(coordinator.createNewNote(title: "Reborn", initialContent: "# Fresh Content"))

        await IPadMarkdownSaveCoordinator.shared.waitForPendingSaves(at: fresh.url)
        try await Task.sleep(for: .milliseconds(80))

        XCTAssertTrue(FileManager.default.fileExists(atPath: fresh.url.path))
        XCTAssertEqual(try String(contentsOf: fresh.url, encoding: .utf8), "# Fresh Content")
    }

    func testRenameAndFolderMoveWithPendingMarkdownSavePreservesEditsWithoutGhostFiles() async throws {
        IPadMarkdownMemoryCache.shared.evictAll()
        let coordinator = IPadWorkspaceCoordinator()
        coordinator.openWorkspaceForUITest(tempWorkspace)
        await waitUntilScanned(coordinator)

        let folderA = try XCTUnwrap(coordinator.createNewFolder(name: "FolderA"))
        let note = try XCTUnwrap(coordinator.createNewNote(title: "Note", inDirectory: folderA.url, initialContent: "# Initial"))
        let originalNoteURL = note.url

        var state1 = try IPadCoordinatedFileReader.loadMarkdown(from: originalNoteURL)
        state1.updateDraft("# Edit v1")
        var state2 = state1
        state2.updateDraft("# Edit v2")

        var staleCallbacks = 0
        IPadMarkdownSaveCoordinator.shared.enqueueSave(state1, for: originalNoteURL) { result in
            if case .failure = result { staleCallbacks += 1 }
        }
        IPadMarkdownSaveCoordinator.shared.enqueueSave(state2, for: originalNoteURL) { result in
            if case .failure = result { staleCallbacks += 1 }
        }

        // Immediately rename the note and then rename its parent folder while saves are in flight.
        coordinator.renameDocument(note, to: "Renamed")
        let renamedURL = folderA.url.appendingPathComponent("Renamed.md")
        let renamedDoc = try XCTUnwrap(coordinator.document(at: renamedURL))
        coordinator.renameDocument(folderA, to: "FolderB")

        let folderBURL = tempWorkspace.appendingPathComponent("FolderB", isDirectory: true)
        let finalURL = folderBURL.appendingPathComponent("Renamed.md")

        await IPadMarkdownSaveCoordinator.shared.waitForPendingSaves(at: originalNoteURL)
        await IPadMarkdownSaveCoordinator.shared.waitForPendingSaves(at: renamedURL)
        await IPadMarkdownSaveCoordinator.shared.waitForPendingSaves(at: finalURL)
        try await Task.sleep(for: .milliseconds(80))

        XCTAssertEqual(staleCallbacks, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: originalNoteURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folderA.url.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folderBURL.appendingPathComponent("Note.md").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: finalURL.path))
        XCTAssertEqual(try String(contentsOf: finalURL, encoding: .utf8), "# Edit v2")
        XCTAssertNil(IPadMarkdownMemoryCache.shared.cachedFast(for: originalNoteURL))
        XCTAssertEqual(IPadMarkdownMemoryCache.shared.cachedFast(for: finalURL)?.draft, "# Edit v2")
        XCTAssertEqual(renamedDoc.name, "Renamed")
    }

    func testInkPackageDeleteAndRenameFenceInFlightWrites() async throws {
        let coordinator = IPadWorkspaceCoordinator()
        coordinator.openWorkspaceForUITest(tempWorkspace)
        await waitUntilScanned(coordinator)

        let eraseDocRaw = await coordinator.createNewHandwrittenNote(title: "EraseMe", selectImmediately: false)
        let eraseDoc = try XCTUnwrap(eraseDocRaw)
        let pageID = LeafspanInkPageID(rawValue: "page-1")
        let layer = LeafspanInkLayerDescriptor(id: LeafspanInkLayerID(rawValue: "layer-page-1"), pageID: pageID)

        IPadInkPackageSaveCoordinator.shared.enqueueWrite(for: eraseDoc.url) { resolvedURL in
            try await Task.sleep(for: .milliseconds(50))
            try await LeafspanInkPackageStore(rootURL: resolvedURL).savePayload(Data("resurrect-attempt".utf8), for: layer)
        }
        XCTAssertTrue(coordinator.deleteDocument(eraseDoc))
        await IPadInkPackageSaveCoordinator.shared.waitForPendingWrites(at: eraseDoc.url)
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertFalse(FileManager.default.fileExists(atPath: eraseDoc.url.path))

        let sketchDocRaw = await coordinator.createNewHandwrittenNote(title: "Sketch", selectImmediately: false)
        let sketchDoc = try XCTUnwrap(sketchDocRaw)
        IPadInkPackageSaveCoordinator.shared.enqueueWrite(for: sketchDoc.url) { resolvedURL in
            try await Task.sleep(for: .milliseconds(50))
            try await LeafspanInkPackageStore(rootURL: resolvedURL).savePayload(Data("stroke-after-rename".utf8), for: layer)
        }
        coordinator.renameDocument(sketchDoc, to: "Final Sketch")

        let finalURL = tempWorkspace.appendingPathComponent("Final Sketch.leafnote", isDirectory: true)
        await IPadInkPackageSaveCoordinator.shared.waitForPendingWrites(at: sketchDoc.url)
        await IPadInkPackageSaveCoordinator.shared.waitForPendingWrites(at: finalURL)
        try await Task.sleep(for: .milliseconds(80))

        XCTAssertFalse(FileManager.default.fileExists(atPath: sketchDoc.url.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: finalURL.path))
        let loaded = try await LeafspanInkPackageStore(rootURL: finalURL).loadPayload(for: layer)
        XCTAssertEqual(String(data: try XCTUnwrap(loaded), encoding: .utf8), "stroke-after-rename")
    }

    func testPDFStudyNoteTargetDetectsMissingDiskFilesAndSessionHandlesSaveAndSearch() async throws {
        let mdURL = tempWorkspace.appendingPathComponent("Paper Notes.md")
        let inkURL = tempWorkspace.appendingPathComponent("Paper Sketch.leafnote", isDirectory: true)
        try "# Notes".write(to: mdURL, atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: inkURL, withIntermediateDirectories: true)

        XCTAssertEqual(IPadPDFStudyNoteTarget.resolve(currentURL: mdURL), .markdown(mdURL))
        XCTAssertEqual(IPadPDFStudyNoteTarget.resolve(currentURL: inkURL), .handwritten(inkURL))
        XCTAssertEqual(IPadPDFStudyNoteTarget.resolve(currentURL: nil), .needsCreate)

        try FileManager.default.removeItem(at: mdURL)
        try FileManager.default.removeItem(at: inkURL)
        XCTAssertEqual(IPadPDFStudyNoteTarget.resolve(currentURL: mdURL), .needsCreate)
        XCTAssertEqual(IPadPDFStudyNoteTarget.resolve(currentURL: inkURL), .needsCreate)

        let pdfURL = tempWorkspace.appendingPathComponent("Sample.pdf")
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 300, height: 400))
        let pdfData = renderer.pdfData { ctx in
            ctx.beginPage()
            NSAttributedString(string: "Leafspan Quantum Search Token").draw(at: CGPoint(x: 24, y: 24))
        }
        try pdfData.write(to: pdfURL)
        let pdfDoc = try XCTUnwrap(PDFDocument(data: pdfData))

        let session = IPadPDFAnnotationSession()
        var milestoneCount = 0
        session.scheduleSave(pdfDoc, to: pdfURL, debounceMilliseconds: 500, persist: { _, _ in true }, onMilestone: {
            milestoneCount += 1
        })
        XCTAssertTrue(session.hasPendingSave)

        session.flushPendingSave(pdfDoc, to: pdfURL, persist: { _, _ in false })
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertTrue(session.hasPendingSave)
        XCTAssertNotNil(session.saveErrorMessage)

        session.saveErrorMessage = nil
        session.scheduleSave(pdfDoc, to: pdfURL, debounceMilliseconds: 10, persist: { _, _ in true }, onMilestone: {
            milestoneCount += 1
        })
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertFalse(session.hasPendingSave)
        XCTAssertNil(session.saveErrorMessage)
        XCTAssertEqual(milestoneCount, 1)

        let search = IPadPDFSearchSession()
        search.query = "Quantum"
        search.runSearch(in: pdfDoc, query: "Quantum")
        for _ in 0..<200 where search.hits.isEmpty {
            try await Task.sleep(for: .milliseconds(30))
        }
        XCTAssertFalse(search.hits.isEmpty)
        search.reset()
        XCTAssertEqual(search.query, "")
        XCTAssertTrue(search.hits.isEmpty)
    }

    func testRootPromptRenameValidationRejectsEmptyDotAndExtensionOnlyNames() {
        let noteURL = tempWorkspace.appendingPathComponent("Alpha.md")
        let noteDoc = LeafspanDocument(url: noteURL, kind: .markdown)
        XCTAssertFalse(IPadRootPromptValidation.canConfirmRename("", document: noteDoc))
        XCTAssertFalse(IPadRootPromptValidation.canConfirmRename("   \n ", document: noteDoc))
        XCTAssertFalse(IPadRootPromptValidation.canConfirmRename(".", document: noteDoc))
        XCTAssertFalse(IPadRootPromptValidation.canConfirmRename("..", document: noteDoc))
        XCTAssertFalse(IPadRootPromptValidation.canConfirmRename(".md", document: noteDoc))
        XCTAssertTrue(IPadRootPromptValidation.canConfirmRename("Beta", document: noteDoc))
        XCTAssertTrue(IPadRootPromptValidation.canConfirmRename("Beta.md", document: noteDoc))

        let folderURL = tempWorkspace.appendingPathComponent("Folder", isDirectory: true)
        let folderDoc = LeafspanDocument(url: folderURL, kind: .folder)
        XCTAssertFalse(IPadRootPromptValidation.canConfirmRename("", document: folderDoc))
        XCTAssertFalse(IPadRootPromptValidation.canConfirmRename("..", document: folderDoc))
        XCTAssertTrue(IPadRootPromptValidation.canConfirmRename("Projects", document: folderDoc))
    }

    func testPDFAnnotationSessionSaveGenerationIgnoresStaleFailureAndTracksFlush() async throws {
        let pdfURL = tempWorkspace.appendingPathComponent("Gen.pdf")
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 300, height: 400))
        let pdfData = renderer.pdfData { ctx in
            ctx.beginPage()
            NSAttributedString(string: "Leafspan Save Gen").draw(at: CGPoint(x: 24, y: 24))
        }
        try pdfData.write(to: pdfURL)
        let pdfDoc = try XCTUnwrap(PDFDocument(data: pdfData))

        let session = IPadPDFAnnotationSession()
        var milestoneCount = 0

        // Save #1 enters persist and fails later after Save #2 supersedes it and succeeds.
        session.scheduleSave(pdfDoc, to: pdfURL, debounceMilliseconds: 0, persist: { _, _ in
            try? await Task.sleep(for: .milliseconds(90))
            return false
        }, onMilestone: {
            milestoneCount += 1
        })
        try await Task.sleep(for: .milliseconds(15))
        session.scheduleSave(pdfDoc, to: pdfURL, debounceMilliseconds: 0, persist: { _, _ in
            true
        }, onMilestone: {
            milestoneCount += 1
        })
        try await Task.sleep(for: .milliseconds(130))
        XCTAssertFalse(session.hasPendingSave)
        XCTAssertNil(session.saveErrorMessage)
        XCTAssertEqual(milestoneCount, 1)

        // Flush #1 fails late after a newer save #3 supersedes it and succeeds.
        session.scheduleSave(pdfDoc, to: pdfURL, debounceMilliseconds: 500, persist: { _, _ in true }, onMilestone: {
            milestoneCount += 1
        })
        session.flushPendingSave(pdfDoc, to: pdfURL, persist: { _, _ in
            try? await Task.sleep(for: .milliseconds(90))
            return false
        })
        try await Task.sleep(for: .milliseconds(15))
        session.scheduleSave(pdfDoc, to: pdfURL, debounceMilliseconds: 0, persist: { _, _ in
            true
        }, onMilestone: {
            milestoneCount += 1
        })
        try await Task.sleep(for: .milliseconds(130))
        XCTAssertFalse(session.hasPendingSave)
        XCTAssertNil(session.saveErrorMessage)
        XCTAssertEqual(milestoneCount, 2)
    }

    private final class LockedTestValue<Value: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var storage: Value

        init(_ initialValue: Value) {
            self.storage = initialValue
        }

        func withLock<R>(_ body: (inout Value) -> R) -> R {
            lock.lock()
            defer { lock.unlock() }
            return body(&storage)
        }

        var value: Value {
            lock.lock()
            defer { lock.unlock() }
            return storage
        }
    }

    func testPDFAnnotationSessionResetCancelsPendingSaveAndGuardsCrossURLFlush() async throws {
        let pdfURLA = tempWorkspace.appendingPathComponent("DocA.pdf")
        let pdfURLB = tempWorkspace.appendingPathComponent("DocB.pdf")
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 300, height: 400))
        let pdfData = renderer.pdfData { ctx in
            ctx.beginPage()
            NSAttributedString(string: "Leafspan Save Reset").draw(at: CGPoint(x: 24, y: 24))
        }
        try pdfData.write(to: pdfURLA)
        try pdfData.write(to: pdfURLB)
        let pdfDocA = try XCTUnwrap(PDFDocument(data: pdfData))
        let pdfDocB = try XCTUnwrap(PDFDocument(data: pdfData))

        let session = IPadPDFAnnotationSession()
        let persistCount = LockedTestValue(0)

        // 1. reset() cancels a pending debounced save and clears hasPendingSave.
        session.scheduleSave(pdfDocA, to: pdfURLA, debounceMilliseconds: 80, persist: { _, _ in
            persistCount.withLock { $0 += 1 }
            return true
        }, onMilestone: {})
        XCTAssertTrue(session.hasPendingSave)
        session.reset(highlights: [])
        XCTAssertFalse(session.hasPendingSave)
        XCTAssertNil(session.saveErrorMessage)
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertEqual(persistCount.value, 0)

        // 2. reset() ignores a late in-flight failure from before the reset.
        session.scheduleSave(pdfDocA, to: pdfURLA, debounceMilliseconds: 0, persist: { _, _ in
            try? await Task.sleep(for: .milliseconds(60))
            return false
        }, onMilestone: {})
        try await Task.sleep(for: .milliseconds(15))
        session.reset(highlights: [])
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertFalse(session.hasPendingSave)
        XCTAssertNil(session.saveErrorMessage)

        // 3. flushPendingSave refuses to flush a pending save for DocA using DocB's URL.
        session.scheduleSave(pdfDocA, to: pdfURLA, debounceMilliseconds: 500, persist: { _, _ in
            persistCount.withLock { $0 += 1 }
            return true
        }, onMilestone: {})
        let flushedURLs = LockedTestValue<[String]>([])
        session.flushPendingSave(pdfDocB, to: pdfURLB, persist: { _, url in
            flushedURLs.withLock { $0.append(url.lastPathComponent) }
            return true
        })
        try await Task.sleep(for: .milliseconds(25))
        XCTAssertTrue(flushedURLs.value.isEmpty)
        XCTAssertTrue(session.hasPendingSave)

        session.flushPendingSave(pdfDocA, to: pdfURLA, persist: { _, url in
            flushedURLs.withLock { $0.append(url.lastPathComponent) }
            return true
        })
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertEqual(flushedURLs.value, ["DocA.pdf"])
        XCTAssertFalse(session.hasPendingSave)
        XCTAssertNil(session.saveErrorMessage)
    }

    func testPDFAnnotationSessionFlushPersistsAfterDeallocationAndReset() async throws {
        let pdfURLA = tempWorkspace.appendingPathComponent("DeallocDocA.pdf")
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 300, height: 400))
        let pdfData = renderer.pdfData { ctx in
            ctx.beginPage()
            NSAttributedString(string: "Leafspan Flush Dealloc").draw(at: CGPoint(x: 24, y: 24))
        }
        try pdfData.write(to: pdfURLA)
        let pdfDocA = try XCTUnwrap(PDFDocument(data: pdfData))

        let persisted = LockedTestValue<[String]>([])

        // 1. Flush on SwiftUI @StateObject teardown (session deallocated immediately after flush).
        var ephemeralSession: IPadPDFAnnotationSession? = IPadPDFAnnotationSession()
        ephemeralSession?.scheduleSave(pdfDocA, to: pdfURLA, debounceMilliseconds: 500, persist: { _, _ in
            false
        }, onMilestone: {})
        ephemeralSession?.flushPendingSave(pdfDocA, to: pdfURLA, persist: { _, url in
            persisted.withLock { $0.append(url.lastPathComponent) }
            return true
        })
        ephemeralSession = nil
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(persisted.value, ["DeallocDocA.pdf"])

        // 2. Flush followed immediately by reset() (same view reused across PDF switch) still persists DocA.
        let reusedSession = IPadPDFAnnotationSession()
        reusedSession.scheduleSave(pdfDocA, to: pdfURLA, debounceMilliseconds: 500, persist: { _, _ in
            false
        }, onMilestone: {})
        reusedSession.flushPendingSave(pdfDocA, to: pdfURLA, persist: { _, url in
            persisted.withLock { $0.append("reset:\(url.lastPathComponent)") }
            return true
        })
        reusedSession.reset(highlights: [])
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(persisted.value, ["DeallocDocA.pdf", "reset:DeallocDocA.pdf"])
        XCTAssertFalse(reusedSession.hasPendingSave)
        XCTAssertNil(reusedSession.saveErrorMessage)

        // 3. Flush for DocA superseded immediately by debounced save for DocB preserves DocB's hasPendingSave.
        let pdfURLB = tempWorkspace.appendingPathComponent("DeallocDocB.pdf")
        try pdfData.write(to: pdfURLB)
        let pdfDocB = try XCTUnwrap(PDFDocument(data: pdfData))
        let supersededSession = IPadPDFAnnotationSession()
        supersededSession.scheduleSave(pdfDocA, to: pdfURLA, debounceMilliseconds: 500, persist: { _, _ in
            false
        }, onMilestone: {})
        supersededSession.flushPendingSave(pdfDocA, to: pdfURLA, persist: { _, url in
            persisted.withLock { $0.append("superseded:\(url.lastPathComponent)") }
            return true
        })
        supersededSession.scheduleSave(pdfDocB, to: pdfURLB, debounceMilliseconds: 120, persist: { _, url in
            persisted.withLock { $0.append("next:\(url.lastPathComponent)") }
            return true
        }, onMilestone: {})
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertTrue(supersededSession.hasPendingSave)
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertFalse(supersededSession.hasPendingSave)
        XCTAssertNil(supersededSession.saveErrorMessage)
        XCTAssertEqual(persisted.value, ["DeallocDocA.pdf", "reset:DeallocDocA.pdf", "superseded:DeallocDocA.pdf", "next:DeallocDocB.pdf"])
    }

    func testPDFAnnotationSessionDoubleFlushSameTurnPersistsOnce() async throws {
        let pdfURL = tempWorkspace.appendingPathComponent("DoubleFlush.pdf")
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 300, height: 400))
        let pdfData = renderer.pdfData { ctx in
            ctx.beginPage()
            NSAttributedString(string: "Leafspan Double Flush").draw(at: CGPoint(x: 24, y: 24))
        }
        try pdfData.write(to: pdfURL)
        let pdfDoc = try XCTUnwrap(PDFDocument(data: pdfData))

        let session = IPadPDFAnnotationSession()
        let persisted = LockedTestValue<[String]>([])
        session.scheduleSave(pdfDoc, to: pdfURL, debounceMilliseconds: 500, persist: { _, _ in
            false
        }, onMilestone: {})
        XCTAssertTrue(session.hasPendingSave)

        session.flushPendingSave(pdfDoc, to: pdfURL, persist: { _, url in
            persisted.withLock { $0.append("first:\(url.lastPathComponent)") }
            return true
        })
        XCTAssertFalse(session.hasPendingSave)
        session.flushPendingSave(pdfDoc, to: pdfURL, persist: { _, url in
            persisted.withLock { $0.append("second:\(url.lastPathComponent)") }
            return true
        })
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(persisted.value, ["first:DoubleFlush.pdf"])
        XCTAssertFalse(session.hasPendingSave)
        XCTAssertNil(session.saveErrorMessage)
    }

    func testCompanionHostSideBySideBreakpointMatchesCompactPortraitAndLandscapeRules() {
        XCTAssertFalse(
            IPadCompanionLayoutPolicy.shouldUseSideBySide(
                size: CGSize(width: 393, height: 852),
                isCompact: true,
                splitThreshold: 820
            )
        )
        XCTAssertTrue(
            IPadCompanionLayoutPolicy.shouldUseSideBySide(
                size: CGSize(width: 852, height: 393),
                isCompact: true,
                splitThreshold: 820
            )
        )
        XCTAssertFalse(
            IPadCompanionLayoutPolicy.shouldUseSideBySide(
                size: CGSize(width: 500, height: 1024),
                isCompact: true,
                splitThreshold: 820
            )
        )
        XCTAssertTrue(
            IPadCompanionLayoutPolicy.shouldUseSideBySide(
                size: CGSize(width: 820, height: 1024),
                isCompact: false,
                splitThreshold: 820
            )
        )
    }

    func testCompanionHostDrawerPresentationResetsOnSideBySideTransition() {
        XCTAssertFalse(
            IPadCompanionLayoutPolicy.resolvedDrawerPresentation(
                useSideBySide: true,
                activePane: .companion,
                isCurrentlyPresented: true
            )
        )
        XCTAssertFalse(
            IPadCompanionLayoutPolicy.resolvedDrawerPresentation(
                useSideBySide: true,
                activePane: .primary,
                isCurrentlyPresented: true
            )
        )
        XCTAssertTrue(
            IPadCompanionLayoutPolicy.resolvedDrawerPresentation(
                useSideBySide: false,
                activePane: .companion,
                isCurrentlyPresented: false
            )
        )
        XCTAssertTrue(
            IPadCompanionLayoutPolicy.resolvedDrawerPresentation(
                useSideBySide: false,
                activePane: .primary,
                isCurrentlyPresented: true
            )
        )
        XCTAssertFalse(
            IPadCompanionLayoutPolicy.resolvedDrawerPresentation(
                useSideBySide: false,
                activePane: .primary,
                isCurrentlyPresented: false
            )
        )
    }

    func testCompanionHostActivePaneMatchesDrawerPresentationInCompactAndPreservesSideBySide() {
        XCTAssertEqual(
            IPadCompanionLayoutPolicy.resolvedActivePane(
                useSideBySide: false,
                isDrawerPresented: true,
                currentPane: .primary
            ),
            .companion
        )
        XCTAssertEqual(
            IPadCompanionLayoutPolicy.resolvedActivePane(
                useSideBySide: false,
                isDrawerPresented: false,
                currentPane: .companion
            ),
            .primary
        )
        XCTAssertEqual(
            IPadCompanionLayoutPolicy.resolvedActivePane(
                useSideBySide: true,
                isDrawerPresented: false,
                currentPane: .companion
            ),
            .companion
        )
        XCTAssertEqual(
            IPadCompanionLayoutPolicy.resolvedActivePane(
                useSideBySide: true,
                isDrawerPresented: true,
                currentPane: .primary
            ),
            .primary
        )
    }

    func testPDFStudyNotePaneFocusPolicySwitchesBetweenPrimaryAndCompanion() {
        XCTAssertTrue(
            IPadPDFDocumentHelpers.isPDFPaneActive(
                hostActive: true,
                showsStudyNote: false,
                studyPane: .companion
            )
        )
        XCTAssertFalse(
            IPadPDFDocumentHelpers.isPDFPaneActive(
                hostActive: true,
                showsStudyNote: true,
                studyPane: .companion
            )
        )
        XCTAssertTrue(
            IPadPDFDocumentHelpers.isCompanionPaneActive(
                hostActive: true,
                showsStudyNote: true,
                studyPane: .companion
            )
        )
        XCTAssertFalse(
            IPadPDFDocumentHelpers.isCompanionPaneActive(
                hostActive: false,
                showsStudyNote: true,
                studyPane: .companion
            )
        )

        let afterPrimaryTap = IPadPDFDocumentHelpers.paneForPrimaryInteraction(
            current: .companion,
            showsStudyNote: true
        )
        XCTAssertEqual(afterPrimaryTap, .primary)
        XCTAssertTrue(
            IPadPDFDocumentHelpers.isPDFPaneActive(
                hostActive: true,
                showsStudyNote: true,
                studyPane: afterPrimaryTap
            )
        )
        XCTAssertFalse(
            IPadPDFDocumentHelpers.isCompanionPaneActive(
                hostActive: true,
                showsStudyNote: true,
                studyPane: afterPrimaryTap
            )
        )

        let afterCompanionTap = IPadPDFDocumentHelpers.paneForCompanionInteraction(
            current: afterPrimaryTap,
            showsStudyNote: true
        )
        XCTAssertEqual(afterCompanionTap, .companion)
        XCTAssertFalse(
            IPadPDFDocumentHelpers.isPDFPaneActive(
                hostActive: true,
                showsStudyNote: true,
                studyPane: afterCompanionTap
            )
        )
        XCTAssertTrue(
            IPadPDFDocumentHelpers.isCompanionPaneActive(
                hostActive: true,
                showsStudyNote: true,
                studyPane: afterCompanionTap
            )
        )
    }

    func testCompactPDFChromeHidesOpenTabsStripToAvoidFloatingBackButtonOverlapAndSyncsSplitExit() {
        let hiddenCompactPDF = IPadDocumentHostChromePolicy.shouldHideCompactPDFChrome(
            isCompact: true,
            documentKind: .pdf,
            isCompactChromeVisible: false,
            isPDFStudyNoteActive: false,
            isSplit: false
        )
        XCTAssertTrue(hiddenCompactPDF)
        XCTAssertFalse(
            IPadDocumentHostChromePolicy.shouldShowOpenTabsStrip(
                openTabCount: 2,
                hidesCompactPDFChrome: hiddenCompactPDF
            )
        )

        let revealedCompactPDF = IPadDocumentHostChromePolicy.shouldHideCompactPDFChrome(
            isCompact: true,
            documentKind: .pdf,
            isCompactChromeVisible: true,
            isPDFStudyNoteActive: false,
            isSplit: false
        )
        XCTAssertFalse(revealedCompactPDF)
        XCTAssertTrue(
            IPadDocumentHostChromePolicy.shouldShowOpenTabsStrip(
                openTabCount: 2,
                hidesCompactPDFChrome: revealedCompactPDF
            )
        )
        XCTAssertFalse(
            IPadDocumentHostChromePolicy.shouldShowOpenTabsStrip(
                openTabCount: 1,
                hidesCompactPDFChrome: revealedCompactPDF
            )
        )

        XCTAssertFalse(
            IPadDocumentHostChromePolicy.shouldHideCompactPDFChrome(
                isCompact: true,
                documentKind: .pdf,
                isCompactChromeVisible: false,
                isPDFStudyNoteActive: true,
                isSplit: false
            )
        )
        XCTAssertFalse(
            IPadDocumentHostChromePolicy.shouldHideCompactPDFChrome(
                isCompact: true,
                documentKind: .pdf,
                isCompactChromeVisible: false,
                isPDFStudyNoteActive: false,
                isSplit: true
            )
        )
        XCTAssertFalse(
            IPadDocumentHostChromePolicy.shouldHideCompactPDFChrome(
                isCompact: true,
                documentKind: .markdown,
                isCompactChromeVisible: false,
                isPDFStudyNoteActive: false,
                isSplit: false
            )
        )
        XCTAssertFalse(
            IPadDocumentHostChromePolicy.shouldHideCompactPDFChrome(
                isCompact: false,
                documentKind: .pdf,
                isCompactChromeVisible: false,
                isPDFStudyNoteActive: false,
                isSplit: false
            )
        )

        XCTAssertFalse(
            IPadDocumentHostChromePolicy.resolvedCompactChromeVisibilityAfterSplitChange(
                isCompactChromeVisible: true,
                isSplit: false
            )
        )
        XCTAssertTrue(
            IPadDocumentHostChromePolicy.resolvedCompactChromeVisibilityAfterSplitChange(
                isCompactChromeVisible: true,
                isSplit: true
            )
        )
    }

    func testNavigationBarTitleAndSwitcherPolicyPreventDuplicateTitleAndCapsuleOverlap() {
        XCTAssertEqual(IPadDocumentHostChromePolicy.navigationBarTitle(hasDocument: true), "")
        XCTAssertEqual(IPadDocumentHostChromePolicy.navigationBarTitle(hasDocument: false), "Leafspan")
        XCTAssertFalse(IPadDocumentHostChromePolicy.showsBackToLibraryText(isCompact: true))
        XCTAssertTrue(IPadDocumentHostChromePolicy.showsBackToLibraryText(isCompact: false))
        XCTAssertLessThanOrEqual(
            IPadDocumentHostChromePolicy.documentSwitcherMaxWidth(isCompact: true, isSplit: false),
            200
        )
        XCTAssertLessThan(
            IPadDocumentHostChromePolicy.documentSwitcherMaxWidth(isCompact: false, isSplit: true),
            IPadDocumentHostChromePolicy.documentSwitcherMaxWidth(isCompact: false, isSplit: false)
        )
        XCTAssertLessThan(
            IPadDocumentHostChromePolicy.documentSwitcherTitleMaxChars(isCompact: false, isSplit: true),
            IPadDocumentHostChromePolicy.documentSwitcherTitleMaxChars(isCompact: false, isSplit: false)
        )
        XCTAssertFalse(IPadDocumentHostChromePolicy.shouldDrawCustomSwitcherCapsule(usesSystemGlassToolbar: true))
        XCTAssertTrue(IPadDocumentHostChromePolicy.shouldDrawCustomSwitcherCapsule(usesSystemGlassToolbar: false))

        let regularMin = IPadDocumentHostChromePolicy.documentSwitcherMinTitleWidth(isCompact: false, isSplit: false)
        let regularMax = IPadDocumentHostChromePolicy.documentSwitcherMaxTitleWidth(isCompact: false, isSplit: false)
        let splitMin = IPadDocumentHostChromePolicy.documentSwitcherMinTitleWidth(isCompact: false, isSplit: true)
        let compactMin = IPadDocumentHostChromePolicy.documentSwitcherMinTitleWidth(isCompact: true, isSplit: false)
        let compactMax = IPadDocumentHostChromePolicy.documentSwitcherMaxTitleWidth(isCompact: true, isSplit: false)
        XCTAssertGreaterThan(regularMin, 100)
        XCTAssertLessThanOrEqual(regularMin, regularMax)
        XCTAssertLessThan(splitMin, regularMin)
        XCTAssertLessThan(compactMin, regularMin)
        XCTAssertLessThanOrEqual(compactMin, compactMax)

        // Compressed toolbar proposals must preserve a readable floor for long titles without padding short titles.
        XCTAssertEqual(
            IPadDocumentHostChromePolicy.clampedTitleWidth(
                idealWidth: 220,
                proposedWidth: 0,
                minFloor: regularMin,
                maxWidth: regularMax
            ),
            regularMin
        )
        XCTAssertEqual(
            IPadDocumentHostChromePolicy.clampedTitleWidth(
                idealWidth: 220,
                proposedWidth: nil,
                minFloor: regularMin,
                maxWidth: regularMax
            ),
            regularMax
        )
        XCTAssertEqual(
            IPadDocumentHostChromePolicy.clampedTitleWidth(
                idealWidth: 32,
                proposedWidth: 0,
                minFloor: regularMin,
                maxWidth: regularMax
            ),
            32
        )
    }

    func testDocumentSwitcherFollowUpPolicyDefersCompactSheetsAndConsumesOnce() {
        let companionDoc = LeafspanDocument(
            url: URL(fileURLWithPath: "/tmp/Companion.md"),
            kind: .markdown,
            modifiedAt: Date()
        )

        let compactQuickOpen = IPadDocumentSwitcherFollowUpPolicy.planRequest(.quickOpen, isCompact: true)
        XCTAssertTrue(compactQuickOpen.shouldDismissSwitcher)
        XCTAssertEqual(compactQuickOpen.pendingFollowUp, .quickOpen)
        XCTAssertNil(compactQuickOpen.immediateFollowUp)
        XCTAssertFalse(compactQuickOpen.shouldSchedulePopoverFollowUp)

        let compactInfo = IPadDocumentSwitcherFollowUpPolicy.planRequest(.documentInfo, isCompact: true)
        XCTAssertTrue(compactInfo.shouldDismissSwitcher)
        XCTAssertEqual(compactInfo.pendingFollowUp, .documentInfo)
        XCTAssertNil(compactInfo.immediateFollowUp)
        XCTAssertFalse(compactInfo.shouldSchedulePopoverFollowUp)

        let compactSplit = IPadDocumentSwitcherFollowUpPolicy.planRequest(.setCompanion(companionDoc), isCompact: true)
        XCTAssertTrue(compactSplit.shouldDismissSwitcher)
        XCTAssertEqual(compactSplit.pendingFollowUp, .setCompanion(companionDoc))
        XCTAssertNil(compactSplit.immediateFollowUp)
        XCTAssertFalse(compactSplit.shouldSchedulePopoverFollowUp)

        let regularSplit = IPadDocumentSwitcherFollowUpPolicy.planRequest(.setCompanion(companionDoc), isCompact: false)
        XCTAssertTrue(regularSplit.shouldDismissSwitcher)
        XCTAssertNil(regularSplit.pendingFollowUp)
        XCTAssertEqual(regularSplit.immediateFollowUp, .setCompanion(companionDoc))
        XCTAssertFalse(regularSplit.shouldSchedulePopoverFollowUp)

        let regularQuickOpen = IPadDocumentSwitcherFollowUpPolicy.planRequest(.quickOpen, isCompact: false)
        XCTAssertTrue(regularQuickOpen.shouldDismissSwitcher)
        XCTAssertEqual(regularQuickOpen.pendingFollowUp, .quickOpen)
        XCTAssertNil(regularQuickOpen.immediateFollowUp)
        XCTAssertTrue(regularQuickOpen.shouldSchedulePopoverFollowUp)

        var pending = compactInfo.pendingFollowUp
        XCTAssertEqual(IPadDocumentSwitcherFollowUpPolicy.consumePending(&pending), .documentInfo)
        XCTAssertNil(pending)
        XCTAssertNil(IPadDocumentSwitcherFollowUpPolicy.consumePending(&pending))

        let compactClear = IPadDocumentSwitcherFollowUpPolicy.planRequest(.clearCompanion, isCompact: true)
        XCTAssertTrue(compactClear.shouldDismissSwitcher)
        XCTAssertEqual(compactClear.pendingFollowUp, .clearCompanion)
        XCTAssertNil(compactClear.immediateFollowUp)
        XCTAssertFalse(compactClear.shouldSchedulePopoverFollowUp)

        let regularClear = IPadDocumentSwitcherFollowUpPolicy.planRequest(.clearCompanion, isCompact: false)
        XCTAssertTrue(regularClear.shouldDismissSwitcher)
        XCTAssertNil(regularClear.pendingFollowUp)
        XCTAssertEqual(regularClear.immediateFollowUp, .clearCompanion)
        XCTAssertFalse(regularClear.shouldSchedulePopoverFollowUp)
    }

    func testDocumentSwitcherControlPolicyTargetsAndSelectionStates() {
        XCTAssertGreaterThanOrEqual(
            IPadDocumentSwitcherControlPolicy.minimumInteractiveTarget,
            44
        )
        XCTAssertTrue(IPadDocumentSwitcherControlPolicy.isPrimaryRow("doc-a", currentID: "doc-a"))
        XCTAssertFalse(IPadDocumentSwitcherControlPolicy.isPrimaryRow("doc-b", currentID: "doc-a"))

        XCTAssertTrue(
            IPadDocumentSwitcherControlPolicy.isCompanionRow(
                "doc-b",
                companionID: "doc-b",
                isSplit: true
            )
        )
        XCTAssertFalse(
            IPadDocumentSwitcherControlPolicy.isCompanionRow(
                "doc-b",
                companionID: "doc-b",
                isSplit: false
            )
        )
        XCTAssertFalse(
            IPadDocumentSwitcherControlPolicy.isCompanionRow(
                "doc-a",
                companionID: "doc-b",
                isSplit: true
            )
        )

        XCTAssertTrue(IPadDocumentSwitcherControlPolicy.isTabActive("doc-a", activeDocumentID: "doc-a"))
        XCTAssertFalse(IPadDocumentSwitcherControlPolicy.isTabActive("doc-b", activeDocumentID: "doc-a"))
        XCTAssertFalse(IPadDocumentSwitcherControlPolicy.isTabActive("doc-a", activeDocumentID: nil))
    }

    func testCompanionHeaderPolicyCoversSideBySideAndCompactCloseVisibility() {
        XCTAssertTrue(
            IPadCompanionHeaderPolicy.shouldShowSideBySideHeader(
                useSideBySide: true,
                showsSideBySideCompanionHeader: true,
                hasCloseAction: true
            )
        )
        XCTAssertFalse(
            IPadCompanionHeaderPolicy.shouldShowSideBySideHeader(
                useSideBySide: true,
                showsSideBySideCompanionHeader: false,
                hasCloseAction: true
            )
        )
        XCTAssertFalse(
            IPadCompanionHeaderPolicy.shouldShowSideBySideHeader(
                useSideBySide: true,
                showsSideBySideCompanionHeader: true,
                hasCloseAction: false
            )
        )
        XCTAssertFalse(
            IPadCompanionHeaderPolicy.shouldShowSideBySideHeader(
                useSideBySide: false,
                showsSideBySideCompanionHeader: true,
                hasCloseAction: true
            )
        )
        XCTAssertTrue(
            IPadCompanionHeaderPolicy.shouldShowCompactCloseButton(
                useSideBySide: false,
                hasCloseAction: true
            )
        )
        XCTAssertFalse(
            IPadCompanionHeaderPolicy.shouldShowCompactCloseButton(
                useSideBySide: true,
                hasCloseAction: true
            )
        )
        XCTAssertFalse(
            IPadCompanionHeaderPolicy.shouldShowCompactCloseButton(
                useSideBySide: false,
                hasCloseAction: false
            )
        )
    }

    func testHandwrittenPagesFollowUpPolicySeparatesCompactSheetAndRegularPopover() {
        XCTAssertEqual(IPadHandwrittenPagesFollowUpPolicy.presentationKind(isCompact: true), .sheet)
        XCTAssertEqual(IPadHandwrittenPagesFollowUpPolicy.presentationKind(isCompact: false), .popover)

        let compactPlan = IPadHandwrittenPagesFollowUpPolicy.planDeletePage(at: 1, isCompact: true)
        XCTAssertTrue(compactPlan.shouldDismissPages)
        XCTAssertEqual(compactPlan.pendingConfirmation, .deletePage(index: 1))
        XCTAssertFalse(compactPlan.shouldSchedulePopoverFollowUp)

        let regularPlan = IPadHandwrittenPagesFollowUpPolicy.planDeletePage(at: 0, isCompact: false)
        XCTAssertTrue(regularPlan.shouldDismissPages)
        XCTAssertEqual(regularPlan.pendingConfirmation, .deletePage(index: 0))
        XCTAssertTrue(regularPlan.shouldSchedulePopoverFollowUp)

        var pending = compactPlan.pendingConfirmation
        XCTAssertEqual(IPadHandwrittenPagesFollowUpPolicy.consumePending(&pending), .deletePage(index: 1))
        XCTAssertNil(pending)
        XCTAssertNil(IPadHandwrittenPagesFollowUpPolicy.consumePending(&pending))
    }

    @MainActor
    func testHandwrittenPagesFollowUpControllerDefersCompactDeleteUntilDismissAndCancelsCleanly() async throws {
        let controller = IPadHandwrittenPagesFollowUpController()
        var dismissedPages = false
        var presented: [IPadHandwrittenPageConfirmation] = []

        controller.requestDeletePage(
            at: 1,
            isCompact: true,
            dismissPages: { dismissedPages = true },
            presentConfirmation: { presented.append($0) }
        )

        XCTAssertTrue(dismissedPages)
        XCTAssertTrue(controller.hasPendingConfirmation)
        XCTAssertTrue(presented.isEmpty, "Compact Delete Page dialog must wait until Pages sheet dismisses")

        controller.handlePagesDismissed()
        XCTAssertFalse(controller.hasPendingConfirmation)
        XCTAssertEqual(presented, [.deletePage(index: 1)])

        // Repeated dismiss callbacks must not re-present.
        controller.handlePagesDismissed()
        XCTAssertEqual(presented.count, 1)

        // Regular popover schedules follow-up, and cancelPending prevents stale presentation.
        controller.requestDeletePage(
            at: 0,
            isCompact: false,
            dismissPages: {},
            presentConfirmation: { presented.append($0) }
        )
        XCTAssertTrue(controller.hasPendingConfirmation)
        controller.cancelPending()
        XCTAssertFalse(controller.hasPendingConfirmation)

        try await Task.sleep(for: .milliseconds(320))
        XCTAssertEqual(presented.count, 1, "Cancelled Delete Page follow-up must not fire")
    }

    func testMarkdownCompactModalPolicyShowsDoneAndSeparatesResetOnCompact() {
        XCTAssertTrue(IPadMarkdownCompactModalPolicy.shouldShowDoneButton(isCompact: true))
        XCTAssertFalse(IPadMarkdownCompactModalPolicy.shouldShowDoneButton(isCompact: false))
        XCTAssertEqual(IPadMarkdownCompactModalPolicy.localGraphResetPlacement(isCompact: true), .topBarLeading)
        XCTAssertEqual(IPadMarkdownCompactModalPolicy.localGraphResetPlacement(isCompact: false), .topBarTrailing)
        XCTAssertGreaterThanOrEqual(IPadMarkdownCompactModalPolicy.compactMoreHitTarget, 44)
    }

    func testMarkdownCompactModalCoordinatorDefersCompactFollowUpsUntilDismissal() {
        var coordinator = IPadMarkdownCompactModalCoordinator()

        let compactGraphPlan = coordinator.requestLocalGraphFollowUp(
            .selectGraphDocument(path: "/tmp/note-a.md"),
            isCompact: true
        )
        XCTAssertTrue(compactGraphPlan.shouldDismissModal)
        XCTAssertNil(compactGraphPlan.immediateFollowUp)
        XCTAssertEqual(compactGraphPlan.pendingFollowUp, .selectGraphDocument(path: "/tmp/note-a.md"))
        XCTAssertEqual(coordinator.consumeLocalGraphDismissal(), .selectGraphDocument(path: "/tmp/note-a.md"))
        XCTAssertNil(coordinator.consumeLocalGraphDismissal())

        let regularGraphPlan = coordinator.requestLocalGraphFollowUp(
            .openGraphSideBySide(path: "/tmp/note-b.md"),
            isCompact: false
        )
        XCTAssertTrue(regularGraphPlan.shouldDismissModal)
        XCTAssertNil(regularGraphPlan.pendingFollowUp)
        XCTAssertEqual(regularGraphPlan.immediateFollowUp, .openGraphSideBySide(path: "/tmp/note-b.md"))
        XCTAssertNil(coordinator.consumeLocalGraphDismissal())

        let compactOutlinePlan = coordinator.requestOutlineFollowUp(
            .selectOutlineHeading(index: 3),
            isCompact: true
        )
        XCTAssertTrue(compactOutlinePlan.shouldDismissModal)
        XCTAssertNil(compactOutlinePlan.immediateFollowUp)
        XCTAssertEqual(compactOutlinePlan.pendingFollowUp, .selectOutlineHeading(index: 3))
        XCTAssertEqual(coordinator.consumeOutlineDismissal(), .selectOutlineHeading(index: 3))
        XCTAssertNil(coordinator.consumeOutlineDismissal())

        _ = coordinator.requestOutlineFollowUp(.selectOutlineHeading(index: 1), isCompact: true)
        _ = coordinator.requestLocalGraphFollowUp(.selectGraphDocument(path: "/tmp/note-c.md"), isCompact: true)
        coordinator.clearAll()
        XCTAssertNil(coordinator.consumeOutlineDismissal())
        XCTAssertNil(coordinator.consumeLocalGraphDismissal())
    }

    func testCompactMindMapOutlineHeaderPolicyAndNodeActionParity() throws {
        XCTAssertFalse(
            IPadCompactMindMapHeaderPolicy.shouldShowOutlineUndoControls(
                displayModeIsOutline: true,
                canUndo: false,
                canRedo: false
            )
        )
        XCTAssertTrue(
            IPadCompactMindMapHeaderPolicy.shouldShowOutlineUndoControls(
                displayModeIsOutline: true,
                canUndo: true,
                canRedo: false
            )
        )
        XCTAssertTrue(
            IPadCompactMindMapHeaderPolicy.shouldShowOutlineUndoControls(
                displayModeIsOutline: true,
                canUndo: false,
                canRedo: true
            )
        )
        XCTAssertFalse(
            IPadCompactMindMapHeaderPolicy.shouldShowOutlineUndoControls(
                displayModeIsOutline: false,
                canUndo: true,
                canRedo: true
            )
        )
        XCTAssertGreaterThanOrEqual(IPadCompactMindMapHeaderPolicy.minimumControlTarget, 44)

        let source = "# Topic\n\n- Alpha\n- Beta\n  - Beta Child\n"
        let nodes = LeafspanMindMapProjection.nodes(in: source)
        let alpha = try XCTUnwrap(nodes.first(where: { $0.title == "Alpha" }))
        let beta = try XCTUnwrap(nodes.first(where: { $0.title == "Beta" }))

        let alphaAvail = LeafspanMindMapEditing.actionAvailability(in: source, nodeID: alpha.id)
        XCTAssertFalse(alphaAvail.canMoveUp)
        XCTAssertTrue(alphaAvail.canMoveDown)
        XCTAssertFalse(alphaAvail.canPromote)
        XCTAssertFalse(alphaAvail.canDemote)
        XCTAssertTrue(alphaAvail.canDeleteLeaf)

        let betaAvail = LeafspanMindMapEditing.actionAvailability(in: source, nodeID: beta.id)
        XCTAssertTrue(betaAvail.canMoveUp)
        XCTAssertFalse(betaAvail.canMoveDown)
        XCTAssertTrue(betaAvail.canDemote)
        XCTAssertFalse(betaAvail.canDeleteLeaf)
        XCTAssertNotNil(LeafspanMindMapEditing.deleteNodeSubtree(in: source, nodeID: beta.id))

        let undoTarget = IPadMindMapUndoTarget()
        var appliedSources: [String] = []
        undoTarget.apply = { appliedSources.append($0.afterSource) }
        let moved = try XCTUnwrap(
            LeafspanMindMapEditing.moveNodeToAdjacentSibling(
                in: source,
                nodeID: alpha.id,
                direction: .down
            )
        )
        let tx = try XCTUnwrap(
            LeafspanMindMapEditTransaction(
                beforeSource: source,
                afterSource: moved.source,
                beforeSelectionID: alpha.id,
                afterSelectionID: moved.movedNodeID,
                action: .move
            )
        )
        undoTarget.registerUndo(for: tx, undoManager: nil, actionName: "Move")
        XCTAssertTrue(undoTarget.canUndo)
        XCTAssertFalse(undoTarget.canRedo)

        undoTarget.undo(using: nil)
        XCTAssertEqual(appliedSources.last, source)
        XCTAssertFalse(undoTarget.canUndo)
        XCTAssertTrue(undoTarget.canRedo)

        undoTarget.redo(using: nil)
        XCTAssertEqual(appliedSources.last, moved.source)
        XCTAssertTrue(undoTarget.canUndo)
    }

    func testDocumentHostModalFollowUpPolicyDefersCompactModalTransitionsAndConsumesOnce() {
        let targetDoc = LeafspanDocument(
            url: URL(fileURLWithPath: "/tmp/Target.md"),
            kind: .markdown,
            modifiedAt: Date()
        )

        let compactSplit = IPadDocumentHostModalFollowUpPolicy.planRequest(.openSplit(targetDoc), isCompact: true)
        XCTAssertTrue(compactSplit.shouldDismissModal)
        XCTAssertEqual(compactSplit.pendingFollowUp, .openSplit(targetDoc))
        XCTAssertNil(compactSplit.immediateFollowUp)

        let compactPrimary = IPadDocumentHostModalFollowUpPolicy.planRequest(.openPrimary(targetDoc), isCompact: true)
        XCTAssertTrue(compactPrimary.shouldDismissModal)
        XCTAssertEqual(compactPrimary.pendingFollowUp, .openPrimary(targetDoc))
        XCTAssertNil(compactPrimary.immediateFollowUp)

        let regularSplit = IPadDocumentHostModalFollowUpPolicy.planRequest(.openSplit(targetDoc), isCompact: false)
        XCTAssertTrue(regularSplit.shouldDismissModal)
        XCTAssertNil(regularSplit.pendingFollowUp)
        XCTAssertEqual(regularSplit.immediateFollowUp, .openSplit(targetDoc))

        let regularPrimary = IPadDocumentHostModalFollowUpPolicy.planRequest(.openPrimary(targetDoc), isCompact: false)
        XCTAssertTrue(regularPrimary.shouldDismissModal)
        XCTAssertNil(regularPrimary.pendingFollowUp)
        XCTAssertEqual(regularPrimary.immediateFollowUp, .openPrimary(targetDoc))

        var pending = compactSplit.pendingFollowUp
        XCTAssertEqual(IPadDocumentHostModalFollowUpPolicy.consumePending(&pending), .openSplit(targetDoc))
        XCTAssertNil(pending)
        XCTAssertNil(IPadDocumentHostModalFollowUpPolicy.consumePending(&pending))
    }

    func testQuickOpenFollowUpPolicyDefersCompactSplitAndAllowsPDFPrimary() {
        let pdfDoc = LeafspanDocument(
            url: URL(fileURLWithPath: "/tmp/Paper.pdf"),
            kind: .pdf,
            modifiedAt: Date()
        )
        let noteDoc = LeafspanDocument(
            url: URL(fileURLWithPath: "/tmp/Study.md"),
            kind: .markdown,
            modifiedAt: Date()
        )

        XCTAssertEqual(IPadQuickOpenSplitPolicy.minimumTargetSize, LeafspanDesignMetrics.minimumInteractiveTarget)
        XCTAssertTrue(IPadQuickOpenSplitPolicy.canOpenInSplitView(selectedPrimary: pdfDoc, candidate: noteDoc))
        XCTAssertFalse(IPadQuickOpenSplitPolicy.canOpenInSplitView(selectedPrimary: pdfDoc, candidate: pdfDoc))
        XCTAssertFalse(IPadQuickOpenSplitPolicy.canOpenInSplitView(selectedPrimary: nil, candidate: noteDoc))

        let compactPlan = IPadQuickOpenFollowUpPolicy.planRequest(.openSplit(noteDoc), isCompact: true)
        XCTAssertTrue(compactPlan.shouldDismissSheet)
        XCTAssertEqual(compactPlan.pendingFollowUp, .openSplit(noteDoc))
        XCTAssertNil(compactPlan.immediateFollowUp)

        let regularPlan = IPadQuickOpenFollowUpPolicy.planRequest(.openSplit(noteDoc), isCompact: false)
        XCTAssertTrue(regularPlan.shouldDismissSheet)
        XCTAssertNil(regularPlan.pendingFollowUp)
        XCTAssertEqual(regularPlan.immediateFollowUp, .openSplit(noteDoc))

        var pending = compactPlan.pendingFollowUp
        XCTAssertEqual(IPadQuickOpenFollowUpPolicy.consumePending(&pending), .openSplit(noteDoc))
        XCTAssertNil(pending)
        XCTAssertNil(IPadQuickOpenFollowUpPolicy.consumePending(&pending))
    }

    @MainActor
    func testHandwrittenOCRFollowUpControllerDefersLinkedNoteUntilDismissAndCancelsCleanly() async throws {
        let controller = IPadHandwrittenOCRFollowUpController()
        let coordinator = IPadWorkspaceCoordinator()
        let foundation = IPadWorkspaceFoundationState()
        coordinator.openWorkspaceForUITest(tempWorkspace)
        await waitUntilScanned(coordinator)

        guard let handwritten = await coordinator.createNewHandwrittenNote(
            title: "Geometry",
            inDirectory: tempWorkspace,
            selectImmediately: true
        ) else {
            return XCTFail("Expected handwritten note creation")
        }
        foundation.bindWorkspace(root: tempWorkspace, documents: coordinator.documents)
        foundation.activatePrimary(handwritten)

        var dismissed = false
        controller.requestCreateLinkedNote(
            draft: "  Pythagorean theorem  \n",
            pageIndex: 1,
            dismissSheet: { dismissed = true },
            perform: { request in
                let baseName = handwritten.url.deletingPathExtension().lastPathComponent
                let markdown = LeafspanInkDocumentDescriptor.linkedOCRMarkdown(
                    noteTitleBase: baseName,
                    leafnoteFilename: handwritten.url.lastPathComponent,
                    pageIndex: request.pageIndex,
                    recognizedText: request.draft
                )
                if let created = coordinator.createNewNote(
                    title: baseName + " Notes",
                    inDirectory: handwritten.url.deletingLastPathComponent(),
                    initialContent: markdown,
                    selectImmediately: false
                ) {
                    foundation.activateCompanion(created)
                }
            }
        )

        XCTAssertTrue(dismissed)
        XCTAssertTrue(controller.hasPendingRequest)
        XCTAssertFalse(foundation.isSplit, "Compact companion drawer must not activate before OCR sheet dismisses")
        XCTAssertEqual(foundation.interaction.focusedPane, .primary)
        XCTAssertFalse(
            IPadCompanionLayoutPolicy.resolvedDrawerPresentation(
                useSideBySide: false,
                activePane: foundation.interaction.focusedPane == .companion ? .companion : .primary,
                isCurrentlyPresented: false
            )
        )

        controller.handleSheetDismissed()
        XCTAssertFalse(controller.hasPendingRequest)
        XCTAssertEqual(coordinator.selectedDocument?.id, handwritten.id)
        XCTAssertTrue(foundation.isSplit)
        XCTAssertEqual(foundation.interaction.focusedPane, .companion)
        XCTAssertTrue(
            IPadCompanionLayoutPolicy.resolvedDrawerPresentation(
                useSideBySide: false,
                activePane: foundation.interaction.focusedPane == .companion ? .companion : .primary,
                isCurrentlyPresented: false
            )
        )
        let linkedURL = tempWorkspace.appendingPathComponent("Geometry Notes.md")
        XCTAssertTrue(FileManager.default.fileExists(atPath: linkedURL.path))
        let linkedText = try String(contentsOf: linkedURL, encoding: .utf8)
        XCTAssertEqual(linkedText, "# Geometry\n\n![[Geometry.leafnote#page-2]]\n\nPythagorean theorem\n")

        // Repeated dismiss callbacks must remain idempotent.
        controller.handleSheetDismissed()
        XCTAssertFalse(FileManager.default.fileExists(atPath: tempWorkspace.appendingPathComponent("Geometry Notes 2.md").path))

        // Cancel / Close / Disappear clears pending requests, and whitespace-only drafts do not enqueue.
        var staleCount = 0
        controller.requestCreateLinkedNote(
            draft: "Stale draft",
            pageIndex: 0,
            dismissSheet: {},
            perform: { _ in staleCount += 1 }
        )
        XCTAssertTrue(controller.hasPendingRequest)
        controller.cancelPending()
        XCTAssertFalse(controller.hasPendingRequest)
        controller.handleSheetDismissed()
        XCTAssertEqual(staleCount, 0)

        controller.requestCreateLinkedNote(
            draft: "   \n\t ",
            pageIndex: 0,
            dismissSheet: { dismissed = true },
            perform: { _ in staleCount += 1 }
        )
        XCTAssertFalse(controller.hasPendingRequest)
        controller.handleSheetDismissed()
        XCTAssertEqual(staleCount, 0)
    }

    @MainActor
    func testQuickOpenPDFContentSearchHitOpensDocumentAndExtractsMatchedPage() async throws {
        let pdfData = try LeafspanStarterGuideKit.generateSamplePDFData(isChinese: false)
        let pdfURL = tempWorkspace.appendingPathComponent("Consensus.pdf")
        try pdfData.write(to: pdfURL)

        let coordinator = IPadWorkspaceCoordinator()
        coordinator.openWorkspaceForUITest(tempWorkspace)
        await waitUntilScanned(coordinator)

        let entry = LeafspanSearchEntry(
            item: LeafspanSearchDocument(url: pdfURL, name: "Consensus", isMarkdown: false),
            insertionOrder: 0
        )
        let hits = LeafspanPDFSearchNavigator.searchWorkspacePDFs(
            entries: [entry],
            root: tempWorkspace,
            query: "jump-back"
        )
        let hit = try XCTUnwrap(hits.first)
        XCTAssertEqual(hit.sourceType, "local-pdf")
        XCTAssertEqual(hit.localFileURL, pdfURL.standardizedFileURL)

        let matchedPage = IPadQuickOpenSplitPolicy.matchedPDFPage(for: hit, resolvedKind: .pdf)
        XCTAssertNotNil(matchedPage)
        XCTAssertEqual(
            IPadQuickOpenSplitPolicy.matchedPDFPage(for: hit, resolvedKind: .markdown),
            nil
        )

        coordinator.openSearchHit(hit)
        XCTAssertEqual(coordinator.selectedDocument?.url.standardizedFileURL, pdfURL.standardizedFileURL)
    }

    @MainActor
    func testLibraryUpdateSearchSurfacesPDFContentHitWithoutDuplicateFilenameHits() async throws {
        let pdfData = try LeafspanStarterGuideKit.generateSamplePDFData(isChinese: false)
        let pdfURL = tempWorkspace.appendingPathComponent("LibraryPDF.pdf")
        try pdfData.write(to: pdfURL)

        let coordinator = IPadWorkspaceCoordinator()
        coordinator.openWorkspaceForUITest(tempWorkspace)
        await waitUntilScanned(coordinator)

        coordinator.updateSearch("jump-back")
        let deadline = Date().addingTimeInterval(3.0)
        while Date() < deadline {
            if !coordinator.isSearching && !coordinator.searchResult.hits.isEmpty {
                break
            }
            try await Task.sleep(for: .milliseconds(50))
        }

        let hit = try XCTUnwrap(coordinator.searchResult.hits.first)
        XCTAssertEqual(hit.localFileURL, pdfURL.standardizedFileURL)
        XCTAssertEqual(LeafspanPDFSearchNavigator.matchedPDFPage(for: hit, isPDF: true), 2)

        let doc = try XCTUnwrap(coordinator.document(at: pdfURL))
        let foundation = IPadWorkspaceFoundationState()
        foundation.bindWorkspace(root: tempWorkspace, documents: coordinator.documents)
        if let matchedPage = LeafspanPDFSearchNavigator.matchedPDFPage(for: hit, isPDF: doc.kind == .pdf) {
            foundation.updateSession(document: doc) { $0.viewport.page = matchedPage }
        }
        XCTAssertEqual(foundation.session(for: doc).viewport.page, 2)

        coordinator.updateSearch("")
        XCTAssertTrue(coordinator.searchResult.hits.isEmpty)
        XCTAssertFalse(coordinator.isSearching)
    }

    @MainActor
    func testQuickOpenSearchPolicyFallsBackToDocumentsBeforeIndexBuildsAndPreservesUnindexedInstantHits() async throws {
        let pdfData = try LeafspanStarterGuideKit.generateSamplePDFData(isChinese: false)
        let pdfURL = tempWorkspace.appendingPathComponent("Paper.pdf")
        try pdfData.write(to: pdfURL)

        let noteURL = tempWorkspace.appendingPathComponent("Alpha.md")
        try "# Alpha\n\nBody keyword quantum.\n".write(to: noteURL, atomically: true, encoding: .utf8)

        let coordinator = IPadWorkspaceCoordinator()
        coordinator.openWorkspaceForUITest(tempWorkspace)
        await waitUntilScanned(coordinator)

        // Before delayed background indexing finishes, searchEntries is still empty;
        // Quick Open must fall back to workspace.documents so PDF/note content searches work.
        let fallbackEntries = IPadQuickOpenSearchPolicy.resolvedEntries(
            indexedEntries: [],
            fallbackDocuments: coordinator.documents
        )
        XCTAssertEqual(Set(fallbackEntries.map(\.id)), Set([pdfURL.standardizedFileURL.path, noteURL.standardizedFileURL.path]))

        let pdfContentHits = LeafspanPDFSearchNavigator.searchWorkspaceWithPDFs(
            entries: fallbackEntries,
            root: tempWorkspace,
            query: "jump-back"
        ).hits
        let pdfHit = try XCTUnwrap(pdfContentHits.first(where: { $0.localFileURL == pdfURL.standardizedFileURL }))
        XCTAssertEqual(IPadQuickOpenSplitPolicy.matchedPDFPage(for: pdfHit, resolvedKind: .pdf), 2)

        // When a newly created document has not entered a stale searchEntries snapshot yet,
        // mergeHits must keep its instant filename hit alongside indexed content hits without duplicating already-searched entries.
        let freshDocURL = tempWorkspace.appendingPathComponent("Quantum Draft.md")
        let freshInstantHit = LeafspanSearchHit(
            documentId: freshDocURL.standardizedFileURL.path,
            chunkId: nil,
            title: "Quantum Draft",
            uri: freshDocURL.standardizedFileURL.path,
            sourceType: "local",
            snippet: nil,
            score: 1.0,
            headingPath: nil
        )
        let alreadyIndexedInstantHit = LeafspanSearchHit(
            documentId: pdfURL.standardizedFileURL.path,
            chunkId: nil,
            title: "Paper.pdf",
            uri: pdfURL.standardizedFileURL.path,
            sourceType: "local",
            snippet: nil,
            score: 1.0,
            headingPath: nil
        )
        let contentHit = LeafspanSearchHit(
            documentId: noteURL.standardizedFileURL.path,
            chunkId: noteURL.standardizedFileURL.path,
            title: "Alpha",
            uri: noteURL.standardizedFileURL.path,
            sourceType: "local",
            snippet: "Body keyword quantum.",
            score: 0.9,
            headingPath: nil
        )

        let merged = IPadQuickOpenSearchPolicy.mergeHits(
            searchHits: [contentHit],
            instantHits: [freshInstantHit, alreadyIndexedInstantHit],
            searchedEntryURIs: Set(fallbackEntries.map(\.id))
        )
        XCTAssertEqual(merged.map(\.uri), [freshDocURL.standardizedFileURL.path, noteURL.standardizedFileURL.path])

        // When content search returns no hits (e.g. short 1-char query), keep instant filename hits.
        let fallbackToInstant = IPadQuickOpenSearchPolicy.mergeHits(
            searchHits: [],
            instantHits: [freshInstantHit],
            searchedEntryURIs: Set(fallbackEntries.map(\.id))
        )
        XCTAssertEqual(fallbackToInstant.map(\.uri), [freshInstantHit.uri])

        // Metadata hits rank first and merge with instant/content hits without duplicates.
        let metaHit = LeafspanSearchHit(
            documentId: noteURL.standardizedFileURL.path,
            chunkId: "meta:\(noteURL.standardizedFileURL.path)",
            title: "Alpha",
            uri: noteURL.standardizedFileURL.path,
            sourceType: "local",
            snippet: "#leafspan",
            score: 1.2,
            headingPath: nil
        )
        let mergedWithMetadata = IPadQuickOpenSearchPolicy.mergeHits(
            metadataHits: [metaHit],
            searchHits: [contentHit],
            instantHits: [freshInstantHit, alreadyIndexedInstantHit],
            searchedEntryURIs: Set(fallbackEntries.map(\.id))
        )
        XCTAssertEqual(
            mergedWithMetadata.map(\.uri),
            [noteURL.standardizedFileURL.path, freshDocURL.standardizedFileURL.path]
        )
        XCTAssertEqual(mergedWithMetadata.first?.chunkId, metaHit.chunkId)

        // Suppress Create Note for #tag and key:value metadata syntax.
        XCTAssertFalse(IPadQuickOpenSearchPolicy.shouldOfferCreateNote(for: ""))
        XCTAssertFalse(IPadQuickOpenSearchPolicy.shouldOfferCreateNote(for: "#nonexistent"))
        XCTAssertFalse(IPadQuickOpenSearchPolicy.shouldOfferCreateNote(for: "status:ready"))
        XCTAssertTrue(IPadQuickOpenSearchPolicy.shouldOfferCreateNote(for: "Meeting Notes"))
    }

    @MainActor
    func testImportAndDuplicateRejectSymlinksAndEvictedPlaceholdersAndAvoidCollisions() async throws {
        let fm = FileManager.default
        let externalDir = fm.temporaryDirectory
            .appendingPathComponent("leafspan-ipad-import-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: externalDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: externalDir) }

        let coordinator = IPadWorkspaceCoordinator()
        coordinator.openWorkspaceForUITest(tempWorkspace)
        await waitUntilScanned(coordinator)

        // 1. Import sanitizes filename and skips hidden evicted `.icloud` placeholder slots.
        let evictedSlot = tempWorkspace.appendingPathComponent(".Report-2026.md.icloud")
        try Data("stub".utf8).write(to: evictedSlot)
        let sourceWithColon = externalDir.appendingPathComponent("Report:2026.md")
        try "# Imported\n".write(to: sourceWithColon, atomically: true, encoding: .utf8)

        let imported = coordinator.importDocument(from: sourceWithColon, inDirectory: tempWorkspace)
        XCTAssertEqual(imported?.url.lastPathComponent, "Report-2026 2.md")
        XCTAssertEqual(coordinator.selectedDocument?.id, imported?.id)
        XCTAssertNil(coordinator.errorMessage)

        // 2. Import rejects symlinked source file without creating a symlink inside workspace.
        let secretOutside = externalDir.appendingPathComponent("secret.md")
        try "secret".write(to: secretOutside, atomically: true, encoding: .utf8)
        let symlinkSource = externalDir.appendingPathComponent("LinkedNote.md")
        try fm.createSymbolicLink(at: symlinkSource, withDestinationURL: secretOutside)

        let rejectedSymlink = coordinator.importDocument(from: symlinkSource, inDirectory: tempWorkspace)
        XCTAssertNil(rejectedSymlink)
        XCTAssertNotNil(coordinator.errorMessage)
        XCTAssertFalse(fm.fileExists(atPath: tempWorkspace.appendingPathComponent("LinkedNote.md").path))

        // 3. Import rejects evicted `.icloud` placeholder source with localized iCloud message.
        coordinator.errorMessage = nil
        let evictedExternal = externalDir.appendingPathComponent("Remote.md")
        try Data("stub".utf8).write(to: LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: evictedExternal))
        let rejectedCloud = coordinator.importDocument(from: evictedExternal, inDirectory: tempWorkspace)
        XCTAssertNil(rejectedCloud)
        XCTAssertEqual(
            coordinator.errorMessage,
            String(localized: "This file is stored in iCloud and has not finished downloading.")
        )

        // 4. Duplicate avoids evicted `.icloud` copy slot and rejects symlinked document.
        coordinator.errorMessage = nil
        let baseNote = try XCTUnwrap(imported)
        let evictedDupSlot = tempWorkspace.appendingPathComponent(".Report-2026 2 Copy.md.icloud")
        try Data("stub".utf8).write(to: evictedDupSlot)
        coordinator.duplicateDocument(baseNote)
        XCTAssertNil(coordinator.errorMessage)
        let expectedDupURL = tempWorkspace.appendingPathComponent("Report-2026 2 Copy 2.md")
        XCTAssertTrue(fm.fileExists(atPath: expectedDupURL.path))

        let workspaceSymlink = tempWorkspace.appendingPathComponent("Sneaky.md")
        try fm.createSymbolicLink(at: workspaceSymlink, withDestinationURL: secretOutside)
        coordinator.duplicateDocument(LeafspanDocument(url: workspaceSymlink, kind: .markdown))
        XCTAssertNotNil(coordinator.errorMessage)
        XCTAssertFalse(fm.fileExists(atPath: tempWorkspace.appendingPathComponent("Sneaky Copy.md").path))
    }

    @MainActor
    func testRefreshSelectionPolicyProtectsLiveNavigationAcrossTwoPhaseScan() async throws {
        let noteAURL = tempWorkspace.appendingPathComponent("NoteA.md")
        let noteBURL = tempWorkspace.appendingPathComponent("NoteB.md")
        let deepDir = tempWorkspace.appendingPathComponent("Subfolder", isDirectory: true)
        let deepURL = deepDir.appendingPathComponent("Deep.md")
        try FileManager.default.createDirectory(at: deepDir, withIntermediateDirectories: true)
        try "# Note A\n".write(to: noteAURL, atomically: true, encoding: .utf8)
        try "# Note B\n".write(to: noteBURL, atomically: true, encoding: .utf8)
        try "# Deep\n".write(to: deepURL, atomically: true, encoding: .utf8)

        let noteA = LeafspanDocument(url: noteAURL, kind: .markdown)
        let noteB = LeafspanDocument(url: noteBURL, kind: .markdown)
        let deep = LeafspanDocument(url: deepURL, kind: .markdown)
        let byPath = [noteA.id: noteA, noteB.id: noteB, deep.id: deep]

        // 1. Pure policy: nil explicit target never switches selection even if user changed selection.
        XCTAssertNil(
            IPadWorkspaceRefreshSelectionPolicy.resolvedTargetSelection(
                explicitTargetPath: nil,
                baselineRevision: 1,
                currentSelection: nil,
                currentRevision: 2,
                availableByPath: byPath
            )
        )
        XCTAssertNil(
            IPadWorkspaceRefreshSelectionPolicy.resolvedTargetSelection(
                explicitTargetPath: deep.id,
                baselineRevision: 1,
                currentSelection: noteB,
                currentRevision: 2,
                availableByPath: byPath
            )
        )
        XCTAssertEqual(
            IPadWorkspaceRefreshSelectionPolicy.resolvedTargetSelection(
                explicitTargetPath: deep.id,
                baselineRevision: 1,
                currentSelection: nil,
                currentRevision: 1,
                availableByPath: byPath
            )?.id,
            deep.id
        )

        // 2. Integration: returning to Library during background refresh() stays at Library (nil).
        let waitFullScan: (IPadWorkspaceCoordinator) async -> Void = { target in
            for _ in 0..<80 {
                if target.hasCompletedFullScan { return }
                try? await Task.sleep(for: .milliseconds(25))
            }
        }
        let coordinator = IPadWorkspaceCoordinator()
        coordinator.openWorkspaceForUITest(tempWorkspace)
        await waitFullScan(coordinator)
        XCTAssertTrue(coordinator.hasCompletedFullScan)

        let loadedA = try XCTUnwrap(coordinator.document(at: noteAURL))
        let loadedB = try XCTUnwrap(coordinator.document(at: noteBURL))
        coordinator.selectedDocument = loadedA
        coordinator.refresh()
        coordinator.selectedDocument = nil
        await waitFullScan(coordinator)
        XCTAssertTrue(coordinator.hasCompletedFullScan)
        XCTAssertNil(coordinator.selectedDocument, "Background refresh must not reopen NoteA after user returned to Library")

        // 3. Integration: switching to NoteB during background refresh() stays on NoteB.
        coordinator.selectedDocument = loadedA
        coordinator.refresh()
        coordinator.selectedDocument = loadedB
        await waitFullScan(coordinator)
        XCTAssertTrue(coordinator.hasCompletedFullScan)
        XCTAssertEqual(coordinator.selectedDocument?.id, loadedB.id)

        // 4. Integration: explicit refresh(selecting: deepURL) selects deep note when user stayed put.
        coordinator.selectedDocument = nil
        coordinator.refresh(selecting: deepURL)
        await waitFullScan(coordinator)
        XCTAssertTrue(coordinator.hasCompletedFullScan)
        XCTAssertEqual(coordinator.selectedDocument?.id, deep.id)

        // 5. Integration: explicit refresh(selecting: deepURL) does not override later user navigation.
        coordinator.selectedDocument = nil
        coordinator.refresh(selecting: deepURL)
        coordinator.selectedDocument = loadedB
        await waitFullScan(coordinator)
        XCTAssertTrue(coordinator.hasCompletedFullScan)
        XCTAssertEqual(coordinator.selectedDocument?.id, loadedB.id)
    }

    func testSettingsFeatureGuideFollowUpPlannerTransitionsAndConsumesOnce() {
        var pending: IPadSettingsFeatureGuideFollowUp? = nil
        XCTAssertNil(
            IPadSettingsFeatureGuideFollowUpPlanner.consumeFollowUp(&pending, hasWorkspaceRoot: true)
        )

        pending = .createStarterGuide
        XCTAssertEqual(
            IPadSettingsFeatureGuideFollowUpPlanner.consumeFollowUp(&pending, hasWorkspaceRoot: true),
            .createStarterGuideAndDismissSettings
        )
        XCTAssertNil(pending)
        XCTAssertNil(
            IPadSettingsFeatureGuideFollowUpPlanner.consumeFollowUp(&pending, hasWorkspaceRoot: true)
        )

        pending = .createStarterGuide
        XCTAssertEqual(
            IPadSettingsFeatureGuideFollowUpPlanner.consumeFollowUp(&pending, hasWorkspaceRoot: false),
            .dismissSettingsAndOpenWorkspacePicker
        )
        XCTAssertNil(pending)

        pending = .showProPaywall
        XCTAssertEqual(
            IPadSettingsFeatureGuideFollowUpPlanner.consumeFollowUp(&pending, hasWorkspaceRoot: false),
            .presentProPaywall
        )
        XCTAssertNil(pending)
    }

    func testLocalGraphCanvasLayoutInsetsEdgeNodesAndDisplayStatePreventsEmptyFlash() {
        let size = CGSize(width: 352, height: 210)
        let center = IPadLocalGraphCanvasLayout.point(for: CGPoint(x: 0.5, y: 0.5), in: size)
        XCTAssertEqual(center.x, size.width / 2, accuracy: 0.5)
        XCTAssertEqual(center.y, size.height / 2, accuracy: 0.5)

        let leftEdge = IPadLocalGraphCanvasLayout.point(for: CGPoint(x: 0.06, y: 0.5), in: size)
        let rightEdge = IPadLocalGraphCanvasLayout.point(for: CGPoint(x: 0.94, y: 0.5), in: size)
        let topEdge = IPadLocalGraphCanvasLayout.point(for: CGPoint(x: 0.5, y: 0.10), in: size)
        let bottomEdge = IPadLocalGraphCanvasLayout.point(for: CGPoint(x: 0.5, y: 0.90), in: size)
        XCTAssertGreaterThanOrEqual(leftEdge.x, 40, "Left ring node must keep room for half of 76pt label")
        XCTAssertLessThanOrEqual(rightEdge.x, size.width - 40, "Right ring node must keep room for half of 76pt label")
        XCTAssertGreaterThanOrEqual(topEdge.y, 24)
        XCTAssertLessThanOrEqual(bottomEdge.y, size.height - 24)
        XCTAssertEqual(IPadLocalGraphCanvasLayout.point(for: CGPoint(x: 0.5, y: 0.5), in: .zero), .zero)

        // While workspaceIndex is still nil on first open, show loading instead of empty state.
        XCTAssertEqual(
            IPadLocalGraphDisplayState.resolve(
                locateQuery: "",
                hasWorkspaceRoot: true,
                hasWorkspaceIndex: false,
                documentGraph: nil
            ),
            .loading
        )
        XCTAssertEqual(
            IPadLocalGraphDisplayState.resolve(
                locateQuery: "note",
                hasWorkspaceRoot: true,
                hasWorkspaceIndex: false,
                documentGraph: nil
            ),
            .locateResults
        )

        let nonEmptyGraph = LeafspanDocumentLinkGraph(
            workspaceRootPath: "/tmp/vault",
            indexRevision: 1,
            centerRelativePath: "a.md",
            nodes: [],
            edges: [
                LeafspanDocumentLinkEdge(
                    id: "a.md->b.md",
                    fromRelativePath: "a.md",
                    toRelativePath: "b.md",
                    direction: .outgoing,
                    headingAnchors: [],
                    referenceCount: 1
                )
            ],
            brokenLinks: [],
            ambiguousLinks: []
        )
        XCTAssertEqual(
            IPadLocalGraphDisplayState.resolve(
                locateQuery: "   ",
                hasWorkspaceRoot: true,
                hasWorkspaceIndex: true,
                documentGraph: nonEmptyGraph
            ),
            .graph(nonEmptyGraph)
        )

        let emptyGraph = LeafspanDocumentLinkGraph(
            workspaceRootPath: "/tmp/vault",
            indexRevision: 1,
            centerRelativePath: "a.md",
            nodes: [],
            edges: [],
            brokenLinks: [],
            ambiguousLinks: []
        )
        XCTAssertEqual(
            IPadLocalGraphDisplayState.resolve(
                locateQuery: "",
                hasWorkspaceRoot: true,
                hasWorkspaceIndex: true,
                documentGraph: emptyGraph
            ),
            .empty
        )

        let ambiguousOnlyGraph = LeafspanDocumentLinkGraph(
            workspaceRootPath: "/tmp/vault",
            indexRevision: 1,
            centerRelativePath: "a.md",
            nodes: [],
            edges: [],
            brokenLinks: [],
            ambiguousLinks: [
                LeafspanResolvedLink(
                    sourceRelativePath: "a.md",
                    link: LeafspanIndexedLink(
                        rawTarget: "dup",
                        targetPathComponent: "dup",
                        headingAnchor: nil,
                        displayLabel: nil,
                        lineNumber: 2,
                        contextSnippet: "[[dup]]",
                        sourceKind: .wikilink
                    ),
                    status: .ambiguous(candidates: ["folder1/dup.md", "folder2/dup.md"])
                )
            ]
        )
        XCTAssertEqual(
            IPadLocalGraphDisplayState.resolve(
                locateQuery: "",
                hasWorkspaceRoot: true,
                hasWorkspaceIndex: true,
                documentGraph: ambiguousOnlyGraph
            ),
            .graph(ambiguousOnlyGraph)
        )
        XCTAssertFalse(IPadLocalGraphDisplayState.shouldShowCanvas(for: ambiguousOnlyGraph))
        XCTAssertTrue(IPadLocalGraphDisplayState.hasVisibleContent(for: ambiguousOnlyGraph))
        XCTAssertFalse(IPadLocalGraphDisplayState.hasVisibleContent(for: emptyGraph))
    }

    func testHandwrittenDockLayoutPolicyEnforces44ptTargetAndIdentifiers() {
        XCTAssertGreaterThanOrEqual(IPadHandwrittenDockLayoutPolicy.minimumInteractiveTarget, 44)
        XCTAssertEqual(IPadHandwrittenDockLayoutPolicy.topToolSpacing(isCompact: true), 2)
        XCTAssertEqual(IPadHandwrittenDockLayoutPolicy.topToolSpacing(isCompact: false), 0)
        XCTAssertEqual(IPadHandwrittenDockLayoutPolicy.toolAccessibilityIdentifier(for: .pen), "leafspan.handwritten.tool.pen")
        XCTAssertEqual(IPadHandwrittenDockLayoutPolicy.toolAccessibilityIdentifier(for: .highlighter), "leafspan.handwritten.tool.highlighter")
        XCTAssertEqual(IPadHandwrittenDockLayoutPolicy.toolAccessibilityIdentifier(for: .eraser), "leafspan.handwritten.tool.eraser")
        XCTAssertEqual(IPadHandwrittenDockLayoutPolicy.toolAccessibilityIdentifier(for: .lasso), "leafspan.handwritten.tool.lasso")
    }

    func testLocalGraphIndexBuilderOverlaysUnsavedDraftAndEnforces44ptAccessibility() throws {
        XCTAssertGreaterThanOrEqual(IPadLocalGraphCanvasLayout.minimumInteractiveTarget, 44)

        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("leafspan-local-graph-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)

        let centerURL = root.appendingPathComponent("Alpha.md")
        let targetURL = root.appendingPathComponent("Beta.md")
        try "# Alpha\nNo links yet.\n".write(to: centerURL, atomically: true, encoding: .utf8)
        try "# Beta\nTarget body.\n".write(to: targetURL, atomically: true, encoding: .utf8)

        let liveDraft = "# Alpha\nSee [[Beta]] and [[Missing Note]].\n"
        let index = IPadLocalGraphIndexBuilder.buildIndex(
            workspaceRoot: root,
            centerURL: centerURL,
            centerMarkdown: liveDraft
        )
        let graph = LeafspanDocumentLinkGraphBuilder.build(
            from: index,
            centeredAt: "Alpha.md",
            expandedPaths: [],
            maxNodes: 28
        )
        XCTAssertEqual(graph.nodes.map(\.relativePath).sorted(), ["Alpha.md", "Beta.md"])
        XCTAssertEqual(graph.edges.count, 1)
        XCTAssertEqual(graph.edges.first?.toRelativePath, "Beta.md")
        XCTAssertEqual(graph.brokenLinks.map(\.link.rawTarget), ["Missing Note"])

        let centerNode = try XCTUnwrap(graph.nodes.first(where: { $0.isCenter }))
        let neighborNode = try XCTUnwrap(graph.nodes.first(where: { !$0.isCenter }))
        XCTAssertEqual(IPadLocalGraphPopover.accessibilityLabel(for: centerNode), centerNode.title)
        let neighborLabel = IPadLocalGraphPopover.accessibilityLabel(for: neighborNode)
        XCTAssertTrue(neighborLabel.hasPrefix("\(neighborNode.title), "))
        XCTAssertGreaterThan(neighborLabel.count, neighborNode.title.count + 2)

        // Broken-links-only draft should hide the empty 210pt canvas box and update in-memory
        let brokenOnlyIndex = IPadLocalGraphIndexBuilder.overlayCenterDraft(
            into: index,
            workspaceRoot: root,
            centerURL: centerURL,
            centerMarkdown: "# Alpha\nOnly [[Still Missing]].\n"
        )
        let brokenOnlyGraph = LeafspanDocumentLinkGraphBuilder.build(
            from: brokenOnlyIndex,
            centeredAt: "Alpha.md",
            expandedPaths: [],
            maxNodes: 28
        )
        XCTAssertTrue(IPadLocalGraphDisplayState.shouldShowCanvas(for: graph))
        XCTAssertFalse(IPadLocalGraphDisplayState.shouldShowCanvas(for: brokenOnlyGraph))
        XCTAssertEqual(brokenOnlyGraph.brokenLinks.map(\.link.rawTarget), ["Still Missing"])
        XCTAssertNotNil(brokenOnlyIndex.document(at: "Beta.md"))

        // Mismatched workspace root should leave the existing index untouched
        let wrongRoot = root.appendingPathComponent("OtherWorkspace", isDirectory: true)
        let unchanged = IPadLocalGraphIndexBuilder.overlayCenterDraft(
            into: index,
            workspaceRoot: wrongRoot,
            centerURL: centerURL,
            centerMarkdown: "# Alpha\nShould not apply.\n"
        )
        XCTAssertEqual(unchanged.outgoingLinks(from: "Alpha.md").count, index.outgoingLinks(from: "Alpha.md").count)
    }

    func testTableEditorLayoutEnforces44ptTargetsAlignmentAccessibilityAndRoundTrip() throws {
        XCTAssertGreaterThanOrEqual(IPadTableEditorLayout.minimumInteractiveTarget, 44)
        XCTAssertGreaterThanOrEqual(IPadTableEditorLayout.columnWidth, 180)

        let alignments: [LeafspanTableAlignment] = [.none, .left, .center, .right]
        let labels = alignments.map { IPadTableEditorLayout.alignmentAccessibilityValue(for: $0) }
        XCTAssertEqual(Set(labels).count, alignments.count)
        XCTAssertTrue(labels.allSatisfy { !$0.isEmpty })

        let symbols = alignments.map { IPadTableEditorLayout.alignmentSymbolName(for: $0) }
        XCTAssertEqual(Set(symbols).count, alignments.count)

        XCTAssertFalse(IPadTableEditorLayout.headerAccessibilityLabel(columnIndex: 0).isEmpty)
        XCTAssertFalse(IPadTableEditorLayout.cellAccessibilityLabel(rowIndex: 0, columnIndex: 1).isEmpty)

        let source = "Intro\n\n| Name | Score |\n| --- | --- |\n| Alpha | 10 |\n\nOutro"
        let parsed = LeafspanLiveMarkdownEngine.parse(source)
        guard case .table(let initialTable)? = parsed.richBlocks.first?.kind else {
            return XCTFail("Expected parsed GFM table block")
        }

        let edited = initialTable
            .cyclingAlignment(at: 0)
            .updatingHeader(at: 0, to: "A | B")
            .addingRow()
            .updatingCell(row: 1, column: 1, to: "20")
            .addingColumn(title: "Note")
            .removingRow(at: 0)

        let replaced = edited.replacing(in: source)
        XCTAssertTrue(replaced.hasPrefix("Intro\n\n| A \\| B | Score | Note |"))
        XCTAssertTrue(replaced.contains("| :--- | --- | --- |"))
        XCTAssertTrue(replaced.contains("|   | 20 |   |"))
        XCTAssertTrue(replaced.hasSuffix("\n\nOutro"))
    }

    func testLiveMarkdownIncrementalStylingTouchesOnlyEditedLine() {
        let theme = IPadLiveMarkdownUITextViewRepresentable.makeLiveTheme(
            theme: IPadActiveTheme.from(preset: .leafspan),
            fontSize: 16,
            lineSpacing: 6,
            useSerifFont: false
        )
        let original = """
        # Heading

        First paragraph stays untouched.

        Second paragraph is **bold** here.

        Third paragraph stays untouched.
        """
        let storage = NSTextStorage(string: original)
        let initialSelection = NSRange(location: 0, length: 0)
        var restyledCount = 0
        let initialDoc = IPadLiveMarkdownStyler.applyLiveStyling(
            to: storage,
            selection: initialSelection,
            theme: theme,
            isFocused: true,
            lastRestyledLineCount: &restyledCount
        )
        XCTAssertNotNil(initialDoc)

        // Insert plain characters inside the first paragraph while keeping the caret on the same line.
        let editLoc = (original as NSString).range(of: "untouched").location
        storage.replaceCharacters(in: NSRange(location: editLoc, length: 0), with: "totally ")
        let editedSelection = NSRange(location: editLoc + 8, length: 0)
        var incrementalCount = 0
        let updatedDoc = IPadLiveMarkdownStyler.applyLiveStyling(
            to: storage,
            selection: editedSelection,
            theme: theme,
            isFocused: true,
            previousDocument: initialDoc,
            previousSelection: initialSelection,
            previousIsFocused: true,
            previousThemeSignature: "sig-v1",
            themeSignature: "sig-v1",
            lastRestyledLineCount: &incrementalCount
        )
        XCTAssertNotNil(updatedDoc)
        XCTAssertLessThanOrEqual(incrementalCount, 2, "Single-line typing should only restyle the edited line and any newly deactivated line")
        XCTAssertLessThan(incrementalCount, updatedDoc?.lines.count ?? 0)
    }

    func testLiveMarkdownIncrementalStylingRestylesLinesAfterCodeFenceToggle() {
        let theme = IPadLiveMarkdownUITextViewRepresentable.makeLiveTheme(
            theme: IPadActiveTheme.from(preset: .leafspan),
            fontSize: 16,
            lineSpacing: 6,
            useSerifFont: false
        )
        let initial = "Intro\n```swift\nlet value = 1\n```\nOutro"
        let storage = NSTextStorage(string: initial)
        let initialDoc = IPadLiveMarkdownStyler.applyLiveStyling(
            to: storage,
            selection: NSRange(location: 0, length: 0),
            theme: theme,
            isFocused: false
        )
        XCTAssertNotNil(initialDoc)

        // Change fence language from swift to python -> code line below must be included in incremental changes.
        let langRange = (initial as NSString).range(of: "swift")
        storage.replaceCharacters(in: langRange, with: "python")
        let nextDoc = LeafspanLiveMarkdownEngine.parse(storage.string)
        let changes = IPadLiveMarkdownIncrementalDiff.changedLines(
            oldDocument: initialDoc!,
            oldSelection: NSRange(location: 0, length: 0),
            oldIsFocused: false,
            newDocument: nextDoc,
            newSelection: NSRange(location: 0, length: 0),
            newIsFocused: false
        )
        XCTAssertNotNil(changes)
        let changedIndices = Set(changes!.map { ch in
            nextDoc.lines.firstIndex(where: { $0.lineRange == ch.line.lineRange }) ?? -1
        })
        XCTAssertTrue(changedIndices.contains(1), "Fence opening line must be restyled")
        XCTAssertTrue(changedIndices.contains(2), "Code line inside fence must be restyled when language changes")
    }

    func testMarkdownMemoryCacheCachedIfFreshValidatesMtimeSizeAndSkipsEvictedPlaceholder() async throws {
        IPadMarkdownMemoryCache.shared.evictAll()
        let noteURL = tempWorkspace.appendingPathComponent("FreshCacheCheck.md")
        try "# Cached\n\nBody v1".write(to: noteURL, atomically: true, encoding: .utf8)

        let state = try IPadCoordinatedFileReader.loadMarkdown(from: noteURL)
        IPadMarkdownMemoryCache.shared.store(state, for: noteURL)
        XCTAssertEqual(IPadMarkdownMemoryCache.shared.cachedIfFresh(for: noteURL)?.draft, "# Cached\n\nBody v1")
        let fastLoad = try await IPadMarkdownDocumentLoader.load(from: noteURL, bypassCache: false)
        XCTAssertTrue(fastLoad.usedFreshCache)
        XCTAssertEqual(fastLoad.state.draft, "# Cached\n\nBody v1")
        let forcedLoad = try await IPadMarkdownDocumentLoader.load(from: noteURL, bypassCache: true)
        XCTAssertFalse(forcedLoad.usedFreshCache)
        XCTAssertEqual(forcedLoad.state.draft, "# Cached\n\nBody v1")

        // Changing byte size invalidates the fresh-cache hit even if mtime rounds to the same ms.
        try "# Cached\n\nBody v2 with more bytes".write(to: noteURL, atomically: true, encoding: .utf8)
        XCTAssertNil(IPadMarkdownMemoryCache.shared.cachedIfFresh(for: noteURL))

        // Re-store updated state, then bump mtime with identical bytes -> must miss.
        let updated = try IPadCoordinatedFileReader.loadMarkdown(from: noteURL)
        IPadMarkdownMemoryCache.shared.store(updated, for: noteURL)
        XCTAssertEqual(IPadMarkdownMemoryCache.shared.cachedIfFresh(for: noteURL)?.draft, "# Cached\n\nBody v2 with more bytes")

        let baseDate = try XCTUnwrap(updated.diskModifiedAt)
        try FileManager.default.setAttributes(
            [.modificationDate: baseDate.addingTimeInterval(5)],
            ofItemAtPath: noteURL.path
        )
        XCTAssertNil(IPadMarkdownMemoryCache.shared.cachedIfFresh(for: noteURL))

        // An evicted .icloud placeholder must never satisfy cachedIfFresh.
        let evictedURL = tempWorkspace.appendingPathComponent("EvictedCache.md")
        let placeholderURL = tempWorkspace.appendingPathComponent(".EvictedCache.md.icloud")
        try Data("placeholder".utf8).write(to: placeholderURL, options: [.atomic])
        IPadMarkdownMemoryCache.shared.store(
            LeafspanMarkdownDocumentState(fileURL: evictedURL, draft: "# Ghost"),
            for: evictedURL
        )
        XCTAssertNil(IPadMarkdownMemoryCache.shared.cachedIfFresh(for: evictedURL))
        IPadMarkdownMemoryCache.shared.evictAll()
    }

    @MainActor
    func testCloudStatusRefreshCoalescerDebouncesBurstsAndCancelsCleanly() async {
        let coalescer = IPadCloudStatusRefreshCoalescer(delay: .milliseconds(30))
        var runs: [Int] = []

        for i in 1...5 {
            coalescer.schedule { runs.append(i) }
        }
        XCTAssertEqual(coalescer.scheduledCount, 5)
        try? await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(coalescer.executedCount, 1)
        XCTAssertEqual(runs, [5])

        coalescer.schedule { runs.append(99) }
        coalescer.cancel()
        try? await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(coalescer.executedCount, 1)
        XCTAssertEqual(runs, [5])
    }

    func testPDFDocumentCacheInvalidatesWhenMtimeChangesOnReusedURL() throws {
        IPadPDFDocumentMemoryCache.shared.evictAll()
        let pdfURL = tempWorkspace.appendingPathComponent("ReusedCache.pdf")
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 200, height: 200))
        let pdfData = renderer.pdfData { ctx in
            ctx.beginPage()
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
        }
        try pdfData.write(to: pdfURL, options: [.atomic])

        XCTAssertNotNil(IPadPDFDocumentMemoryCache.shared.load(url: pdfURL))
        XCTAssertNotNil(IPadPDFDocumentMemoryCache.shared.cachedDocument(for: pdfURL))

        let attrs = try FileManager.default.attributesOfItem(atPath: pdfURL.path)
        let originalDate = try XCTUnwrap(attrs[.modificationDate] as? Date)
        try FileManager.default.setAttributes(
            [.modificationDate: originalDate.addingTimeInterval(10)],
            ofItemAtPath: pdfURL.path
        )
        // Reusing the exact same URL instance must miss stale cached metadata.
        XCTAssertNil(IPadPDFDocumentMemoryCache.shared.cachedDocument(for: pdfURL))
        IPadPDFDocumentMemoryCache.shared.evictAll()
    }

    func testCoordinatedFileReaderSkipsDirectReadForEvictedPlaceholder() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafspanCloudReaderTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let targetNote = dir.appendingPathComponent("RemoteNote.md")
        let placeholder = dir.appendingPathComponent(".RemoteNote.md.icloud")
        try Data().write(to: placeholder)

        XCTAssertTrue(IPadCoordinatedFileReader.isEvictedPlaceholder(at: targetNote))
        XCTAssertTrue(IPadCoordinatedFileReader.shouldSkipDirectRead(isEvicted: true))
        XCTAssertFalse(IPadCoordinatedFileReader.shouldSkipDirectRead(isEvicted: false))

        let localNote = dir.appendingPathComponent("LocalNote.md")
        try Data("# Hello\r\nWorld".utf8).write(to: localNote)
        XCTAssertFalse(IPadCoordinatedFileReader.isEvictedPlaceholder(at: localNote))
        let loaded = try IPadCoordinatedFileReader.loadMarkdown(from: localNote)
        XCTAssertEqual(loaded.draft, "# Hello\nWorld")
    }

    func testLiveMarkdownEditorResolveSegmentedDisplayStateUsesSyncedTextFastPath() {
        let source = "Intro\n\n```swift\nlet a = 1\n```\n\nOutro"
        let blocks = LeafspanLiveMarkdownEngine.parse(source).richBlocks
        let segments = LeafspanLiveDocumentSegment.split(text: source, richBlocks: blocks)

        // Intentionally pass bogus hash/length: syncedText O(1) COW equality must hit cache directly.
        let resolved = IPadLiveMarkdownEditor.resolveSegmentedDisplayState(
            for: source,
            isCompact: false,
            cachedRichBlocks: blocks,
            cachedSegments: segments,
            syncedText: source,
            syncedTextHash: 0,
            syncedTextLength: -1
        )
        XCTAssertEqual(resolved.richBlocks, blocks)
        XCTAssertEqual(resolved.segments, segments)
    }

    func testPDFSupportGuardsLockedPDFMetadataAndSearch() async throws {
        IPadPDFDocumentMemoryCache.shared.evictAll()
        defer { IPadPDFDocumentMemoryCache.shared.evictAll() }

        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 200, height: 200))
        let pdfData = renderer.pdfData { ctx in
            ctx.beginPage()
            let text = "Leafspan Locked Search Token" as NSString
            text.draw(at: CGPoint(x: 16, y: 24), withAttributes: [.font: UIFont.systemFont(ofSize: 12)])
        }

        let unlocked = try XCTUnwrap(PDFDocument(data: pdfData))
        let lockedURL = tempWorkspace.appendingPathComponent("LockedSupport.pdf")
        let ownerSecret = "owner-lock-key"
        let userSecret = "user-lock-key"
        let wrote = unlocked.write(
            to: lockedURL,
            withOptions: [
                .ownerPasswordOption: ownerSecret,
                .userPasswordOption: userSecret
            ]
        )
        XCTAssertTrue(wrote)

        let loadedResult = IPadPDFLoadHelper.loadDocumentAndMetadata(
            url: lockedURL,
            workspaceRoot: tempWorkspace,
            storedStudyNotePath: nil
        )
        let lockedDoc = try XCTUnwrap(loadedResult.document)
        XCTAssertTrue(lockedDoc.isLocked)
        XCTAssertTrue(loadedResult.outlines.isEmpty)
        XCTAssertTrue(loadedResult.highlights.isEmpty)
        XCTAssertTrue(IPadPDFOutlineItem.extract(from: lockedDoc).isEmpty)
        XCTAssertTrue(IPadPDFHighlightItem.extract(from: lockedDoc).isEmpty)
        XCTAssertTrue(IPadPDFDocumentHelpers.search(in: lockedDoc, query: "Leafspan").isEmpty)
        XCTAssertTrue(IPadPDFDocumentHelpers.clearInk(onPage: 1, in: lockedDoc).isEmpty)
        let cleanData = await MainActor.run { IPadPDFDocumentHelpers.cleanDataRepresentation(of: lockedDoc) }
        XCTAssertNil(cleanData)
        let persisted = await IPadPDFDocumentHelpers.persistPDFDocument(lockedDoc, to: lockedURL)
        XCTAssertFalse(persisted)
    }

    func testPDFInkEffectiveWidthPreservesPressureVariationForPenAndUniformForMarker() {
        let light = IPadPDFInkStrokeProcessor.effectiveWidth(
            size: CGSize(width: 4, height: 4),
            force: 0.2,
            fallbackLineWidth: 2.5,
            scaleFactor: 1.0,
            isMarker: false
        )
        let heavy = IPadPDFInkStrokeProcessor.effectiveWidth(
            size: CGSize(width: 4, height: 4),
            force: 1.5,
            fallbackLineWidth: 2.5,
            scaleFactor: 1.0,
            isMarker: false
        )
        XCTAssertLessThan(light, heavy)

        let markerLight = IPadPDFInkStrokeProcessor.effectiveWidth(
            size: CGSize(width: 12, height: 12),
            force: 0.2,
            fallbackLineWidth: 12,
            scaleFactor: 1.0,
            isMarker: true
        )
        let markerHeavy = IPadPDFInkStrokeProcessor.effectiveWidth(
            size: CGSize(width: 12, height: 12),
            force: 1.8,
            fallbackLineWidth: 12,
            scaleFactor: 1.0,
            isMarker: true
        )
        XCTAssertEqual(markerLight, markerHeavy, accuracy: 0.001)

        let scaledDown = IPadPDFInkStrokeProcessor.effectiveWidth(
            size: CGSize(width: 4, height: 4),
            force: 1.0,
            fallbackLineWidth: 4,
            scaleFactor: 2.0,
            isMarker: false
        )
        XCTAssertEqual(scaledDown, 2.0, accuracy: 0.001)
    }

    func testPDFInkSplitSamplesByPageSplitsCrossPageStrokesContiguously() {
        let samples: [IPadPDFInkStrokeProcessor.PageSample] = [
            .init(pageIndex: 0, point: CGPoint(x: 10, y: 10), width: 2),
            .init(pageIndex: 0, point: CGPoint(x: 12, y: 5), width: 2.5),
            .init(pageIndex: 1, point: CGPoint(x: 14, y: 780), width: 3),
            .init(pageIndex: 1, point: CGPoint(x: 18, y: 760), width: 2.2),
            .init(pageIndex: 1, point: CGPoint(x: 20, y: 740), width: 1.8)
        ]
        let groups = IPadPDFInkStrokeProcessor.splitSamplesByPage(samples)
        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(groups[0].pageIndex, 0)
        XCTAssertEqual(groups[0].samples.count, 2)
        XCTAssertEqual(groups[1].pageIndex, 1)
        XCTAssertEqual(groups[1].samples.count, 3)
    }

    func testPDFPressureInkAnnotationRibbonPathAndDraw() {
        let ribbon = IPadPDFInkStrokeProcessor.makeVariableWidthRibbonPath(from: [
            (point: CGPoint(x: 4, y: 4), width: 1.5),
            (point: CGPoint(x: 24, y: 12), width: 6.0),
            (point: CGPoint(x: 48, y: 18), width: 2.0)
        ])
        XCTAssertNotNil(ribbon)
        let dotRibbon = IPadPDFInkStrokeProcessor.makeVariableWidthRibbonPath(from: [
            (point: CGPoint(x: 10, y: 10), width: 4.0)
        ])
        XCTAssertNotNil(dotRibbon)

        let bounds = CGRect(x: 0, y: 0, width: 64, height: 32)
        let annotation = IPadPressureInkAnnotation(bounds: bounds, forType: .ink, withProperties: nil)
        annotation.color = .systemBlue
        annotation.localRibbonPath = ribbon
        let renderer = UIGraphicsImageRenderer(size: bounds.size)
        let img = renderer.image { ctx in
            annotation.draw(with: .cropBox, in: ctx.cgContext)
        }
        XCTAssertEqual(img.size.width, 64, accuracy: 0.5)
        XCTAssertEqual(img.size.height, 32, accuracy: 0.5)
    }

    func testInkPagePayloadCacheLRUAndNeighborIndices() {
        var cache = IPadInkPagePayloadCache(maxEntries: 3)
        let l1 = LeafspanInkLayerID(rawValue: "layer-1")
        let l2 = LeafspanInkLayerID(rawValue: "layer-2")
        let l3 = LeafspanInkLayerID(rawValue: "layer-3")
        let l4 = LeafspanInkLayerID(rawValue: "layer-4")

        cache.set(Data([1]), for: l1)
        cache.set(Data([2]), for: l2)
        cache.set(Data([3]), for: l3)
        XCTAssertEqual(cache.payload(for: l1), Data([1])) // touches l1; l2 is now LRU

        cache.set(Data([4]), for: l4)
        XCTAssertFalse(cache.contains(layerID: l2))
        XCTAssertEqual(cache.payload(for: l1), Data([1]))
        XCTAssertEqual(cache.payload(for: l3), Data([3]))
        XCTAssertEqual(cache.payload(for: l4), Data([4]))

        cache.remove(layerID: l3)
        XCTAssertFalse(cache.contains(layerID: l3))
        cache.removeAll()
        XCTAssertFalse(cache.contains(layerID: l1))

        XCTAssertEqual(IPadInkPagePayloadCache.neighborIndices(around: 0, pageCount: 3), [1])
        XCTAssertEqual(IPadInkPagePayloadCache.neighborIndices(around: 1, pageCount: 3), [0, 2])
        XCTAssertEqual(IPadInkPagePayloadCache.neighborIndices(around: 2, pageCount: 3), [1])
        XCTAssertEqual(IPadInkPagePayloadCache.neighborIndices(around: 0, pageCount: 1), [])
    }

    func testInkPagePayloadLoaderDoesNotPoisonCacheOrClearIntegrityOnFailure() async throws {
        var cache = IPadInkPagePayloadCache(maxEntries: 4)
        let layerID = LeafspanInkLayerID(rawValue: "layer-evicted")
        let pageID = LeafspanInkPageID(rawValue: "page-evicted")
        let layer = LeafspanInkLayerDescriptor(id: layerID, pageID: pageID)

        // 1. Genuine nil (missing layer file for empty page) resolves to empty Data.
        let emptyResult = await IPadInkPagePayloadLoader.fetchPayload { nil }
        XCTAssertEqual(emptyResult, .loaded(Data()))

        // 2. Evicted placeholder error returns cloud-evicted failure and never caches Data().
        let evictedResult = await IPadInkPagePayloadLoader.fetchPayload {
            throw LeafspanInkPackageStore.Failure.cloudPlaceholderEvicted
        }
        guard case .failed(_, let isEvicted) = evictedResult else {
            return XCTFail("Expected .failed for cloudPlaceholderEvicted")
        }
        XCTAssertTrue(isEvicted)
        XCTAssertFalse(cache.contains(layerID: layerID))

        // 3. Generic read error returns non-evicted failure and never caches Data().
        let ioResult = await IPadInkPagePayloadLoader.fetchPayload {
            throw CocoaError(.fileReadCorruptFile)
        }
        guard case .failed(_, let isGenericEvicted) = ioResult else {
            return XCTFail("Expected .failed for corrupt read error")
        }
        XCTAssertFalse(isGenericEvicted)
        XCTAssertFalse(cache.contains(layerID: layerID))

        // 4. Real store with an evicted .icloud placeholder rejects load and leaves placeholder intact.
        let packageURL = tempWorkspace.appendingPathComponent("EvictedNote.leafnote", isDirectory: true)
        let layersDir = packageURL.appendingPathComponent("layers", isDirectory: true)
        try FileManager.default.createDirectory(at: layersDir, withIntermediateDirectories: true)
        let encodedLayerName = Data(layerID.rawValue.utf8)
            .base64EncodedString()
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "=", with: "")
        let placeholderURL = layersDir.appendingPathComponent(".\(encodedLayerName).ink.icloud")
        let marker = Data("icloud-placeholder-marker".utf8)
        try marker.write(to: placeholderURL)

        let store = LeafspanInkPackageStore(rootURL: packageURL)
        let storeResult = await IPadInkPagePayloadLoader.fetchPayload {
            try await store.loadPayload(for: layer)
        }
        if case .loaded = storeResult {
            XCTFail("Expected real evicted .icloud placeholder to fail load instead of returning Data()")
        } else if case .failed(_, let cloudEvicted) = storeResult {
            XCTAssertTrue(cloudEvicted)
            XCTAssertEqual(try Data(contentsOf: placeholderURL), marker)
        }

        // 5. Integrity report is only cleared after re-verification confirms completeness.
        let incompleteReport = LeafspanInkPackageIntegrityReport(
            manifestPresent: true,
            missingLayerIDs: [],
            evictedLayerIDs: [layerID],
            hasUnresolvedConflicts: false
        )
        let completeReport = LeafspanInkPackageIntegrityReport(
            manifestPresent: true,
            missingLayerIDs: [],
            evictedLayerIDs: [],
            hasUnresolvedConflicts: false
        )
        XCTAssertFalse(IPadInkPagePayloadLoader.shouldClearIntegrityReport(currentReport: incompleteReport, reverifiedReport: nil))
        XCTAssertFalse(IPadInkPagePayloadLoader.shouldClearIntegrityReport(currentReport: incompleteReport, reverifiedReport: incompleteReport))
        XCTAssertTrue(IPadInkPagePayloadLoader.shouldClearIntegrityReport(currentReport: incompleteReport, reverifiedReport: completeReport))
    }

    func testHandwrittenPageTurnPolicySwipeAndPullToAdd() {
        XCTAssertEqual(
            IPadHandwrittenPageTurnPolicy.resolveHorizontalSwipe(
                translationX: -120,
                translationY: 10,
                predictedTranslationX: -160,
                currentIndex: 0,
                pageCount: 3,
                canAppendPage: true,
                isInfiniteCanvas: true
            ),
            .none
        )
        XCTAssertEqual(
            IPadHandwrittenPageTurnPolicy.resolveHorizontalSwipe(
                translationX: -90,
                translationY: 100,
                predictedTranslationX: -150,
                currentIndex: 0,
                pageCount: 3,
                canAppendPage: true,
                isInfiniteCanvas: false
            ),
            .none
        )
        XCTAssertEqual(
            IPadHandwrittenPageTurnPolicy.resolveHorizontalSwipe(
                translationX: 80,
                translationY: 10,
                predictedTranslationX: 90,
                currentIndex: 2,
                pageCount: 3,
                canAppendPage: true,
                isInfiniteCanvas: false
            ),
            .previousPage(targetIndex: 1)
        )
        XCTAssertEqual(
            IPadHandwrittenPageTurnPolicy.resolveHorizontalSwipe(
                translationX: 80,
                translationY: 10,
                predictedTranslationX: 90,
                currentIndex: 0,
                pageCount: 3,
                canAppendPage: true,
                isInfiniteCanvas: false
            ),
            .none
        )
        XCTAssertEqual(
            IPadHandwrittenPageTurnPolicy.resolveHorizontalSwipe(
                translationX: -80,
                translationY: 5,
                predictedTranslationX: -100,
                currentIndex: 0,
                pageCount: 3,
                canAppendPage: true,
                isInfiniteCanvas: false
            ),
            .nextPage(targetIndex: 1)
        )
        XCTAssertEqual(
            IPadHandwrittenPageTurnPolicy.resolveHorizontalSwipe(
                translationX: -110,
                translationY: 5,
                predictedTranslationX: -160,
                currentIndex: 2,
                pageCount: 3,
                canAppendPage: false,
                isInfiniteCanvas: false
            ),
            .none
        )
        XCTAssertEqual(
            IPadHandwrittenPageTurnPolicy.resolveHorizontalSwipe(
                translationX: -80,
                translationY: 5,
                predictedTranslationX: -90,
                currentIndex: 2,
                pageCount: 3,
                canAppendPage: true,
                isInfiniteCanvas: false
            ),
            .none
        )
        XCTAssertEqual(
            IPadHandwrittenPageTurnPolicy.resolveHorizontalSwipe(
                translationX: -100,
                translationY: 10,
                predictedTranslationX: -120,
                currentIndex: 2,
                pageCount: 3,
                canAppendPage: true,
                isInfiniteCanvas: false
            ),
            .appendNewPage
        )
        XCTAssertEqual(
            IPadHandwrittenPageTurnPolicy.edgePullProgress(
                translationX: -48,
                translationY: 4,
                currentIndex: 2,
                pageCount: 3,
                canAppendPage: true,
                isInfiniteCanvas: false
            ),
            0.5,
            accuracy: 0.001
        )
        XCTAssertEqual(
            IPadHandwrittenPageTurnPolicy.edgePullProgress(
                translationX: -140,
                translationY: 4,
                currentIndex: 2,
                pageCount: 3,
                canAppendPage: true,
                isInfiniteCanvas: false
            ),
            1.0,
            accuracy: 0.001
        )
        XCTAssertEqual(
            IPadHandwrittenPageTurnPolicy.edgePullProgress(
                translationX: -48,
                translationY: 4,
                currentIndex: 1,
                pageCount: 3,
                canAppendPage: true,
                isInfiniteCanvas: false
            ),
            0.0,
            accuracy: 0.001
        )
    }

    func testInfiniteCanvasResolvedDocumentSizeDynamicallyExpandsBeyond2400() {
        let paged = IPadPencilKitInkCanvas.resolvedDocumentSize(
            canvasSize: CGSize(width: 768, height: 1024),
            isInfiniteCanvas: false,
            drawingBounds: CGRect(x: 0, y: 0, width: 4000, height: 5000)
        )
        XCTAssertEqual(paged.width, 768, accuracy: 0.5)
        XCTAssertEqual(paged.height, 1024, accuracy: 0.5)

        let baseInfinite = IPadPencilKitInkCanvas.resolvedDocumentSize(
            canvasSize: CGSize(width: 1024, height: 768),
            isInfiniteCanvas: true,
            drawingBounds: CGRect(x: 100, y: 100, width: 300, height: 300)
        )
        XCTAssertEqual(baseInfinite.width, 2400, accuracy: 0.5)
        XCTAssertEqual(baseInfinite.height, 2400, accuracy: 0.5)

        let expanded = IPadPencilKitInkCanvas.resolvedDocumentSize(
            canvasSize: CGSize(width: 1024, height: 768),
            isInfiniteCanvas: true,
            drawingBounds: CGRect(x: 2100, y: 2200, width: 400, height: 500),
            currentDocumentSize: baseInfinite
        )
        XCTAssertGreaterThan(expanded.width, 2400)
        XCTAssertGreaterThan(expanded.height, 2400)
        XCTAssertEqual(expanded.width, 3000, accuracy: 0.5)
        XCTAssertEqual(expanded.height, 3600, accuracy: 0.5)

        // Never shrinks below previously expanded canvas size
        let retained = IPadPencilKitInkCanvas.resolvedDocumentSize(
            canvasSize: CGSize(width: 1024, height: 768),
            isInfiniteCanvas: true,
            drawingBounds: CGRect(x: 100, y: 100, width: 100, height: 100),
            currentDocumentSize: expanded
        )
        XCTAssertEqual(retained.width, expanded.width, accuracy: 0.5)
        XCTAssertEqual(retained.height, expanded.height, accuracy: 0.5)
    }

    func testInfiniteCanvasPreservedFocalOffsetKeepsDocumentCenterOnResize() {
        let contentSize = CGSize(width: 3600, height: 3600)
        let zoom: CGFloat = 1.5
        let previousViewport = CGSize(width: 1000, height: 700)
        let previousOffset = CGPoint(x: 1200, y: 900)
        let previousCenterDocX = (previousOffset.x + previousViewport.width / 2) / zoom
        let previousCenterDocY = (previousOffset.y + previousViewport.height / 2) / zoom

        let newViewport = CGSize(width: 600, height: 900)
        let nextOffset = IPadPencilKitInkCanvas.preservedFocalOffset(
            previousOffset: previousOffset,
            previousViewport: previousViewport,
            newViewport: newViewport,
            zoomScale: zoom,
            contentSize: contentSize
        )
        let nextCenterDocX = (nextOffset.x + newViewport.width / 2) / zoom
        let nextCenterDocY = (nextOffset.y + newViewport.height / 2) / zoom

        XCTAssertEqual(nextCenterDocX, previousCenterDocX, accuracy: 0.5)
        XCTAssertEqual(nextCenterDocY, previousCenterDocY, accuracy: 0.5)
    }

    @MainActor
    func testPDFAnnotationSessionInvalidateForPageMutationClearsUndoRedoAndSelection() throws {
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 300, height: 400))
        let pdfData = renderer.pdfData { ctx in
            ctx.beginPage()
            ctx.beginPage()
        }
        let doc = try XCTUnwrap(PDFDocument(data: pdfData))
        let page = try XCTUnwrap(doc.page(at: 0))
        let annotation = PDFAnnotation(bounds: CGRect(x: 20, y: 20, width: 60, height: 20), forType: .highlight, withProperties: nil)
        page.addAnnotation(annotation)

        let session = IPadPDFAnnotationSession()
        session.pushUndo(.added([(page, annotation)]))
        session.undo(in: doc, onSave: { _ in })
        XCTAssertTrue(session.canRedo)
        session.pushUndo(.added([(page, annotation)]))
        session.selectedAnnotation = IPadSelectedPDFAnnotation(page: page, annotation: annotation, excerpt: "Quote")
        let initialSelectionRevision = session.selectionRevision

        session.invalidateForPageMutation()

        XCTAssertFalse(session.canUndo)
        XCTAssertFalse(session.canRedo)
        XCTAssertNil(session.selectedAnnotation)
        XCTAssertEqual(session.selectionRevision, initialSelectionRevision &+ 1)
    }

    func testWorkspacePreferenceMigrationRebasesAndDeletesPDFBookmarks() {
        let pdfURL = tempWorkspace.appendingPathComponent("Books/Guide.pdf").standardizedFileURL
        let renamedURL = tempWorkspace.appendingPathComponent("Books/Guide-Renamed.pdf").standardizedFileURL
        let bookmarks = [LeafspanPDFBookmark(pageNumber: 5, label: "Chapter 2", createdAt: 42)]

        LeafspanPDFBookmarkStore.shared.saveBookmarks(bookmarks, for: pdfURL)
        defer {
            LeafspanPDFBookmarkStore.shared.saveBookmarks([], for: pdfURL)
            LeafspanPDFBookmarkStore.shared.saveBookmarks([], for: renamedURL)
        }

        IPadWorkspaceSaveLifecycle.migrateStudyNotePreferences(fromPath: pdfURL.path, toPath: renamedURL.path)
        XCTAssertTrue(LeafspanPDFBookmarkStore.shared.loadBookmarks(for: pdfURL).isEmpty)
        XCTAssertEqual(LeafspanPDFBookmarkStore.shared.loadBookmarks(for: renamedURL).map(\.pageNumber), [5])
        XCTAssertEqual(LeafspanPDFBookmarkStore.shared.loadBookmarks(for: renamedURL).first?.label, "Chapter 2")

        IPadWorkspaceSaveLifecycle.migrateStudyNotePreferences(fromPath: renamedURL.path, toPath: nil)
        XCTAssertTrue(LeafspanPDFBookmarkStore.shared.loadBookmarks(for: renamedURL).isEmpty)
    }

    func testDocumentLocationChangeMatcherHandlesExactSubtreeRelocationAndDeletion() {
        let folderA = tempWorkspace.appendingPathComponent("FolderA", isDirectory: true)
        let folderB = tempWorkspace.appendingPathComponent("FolderB", isDirectory: true)
        let noteURL = folderA.appendingPathComponent("Sub/Note.md")
        let siblingURL = tempWorkspace.appendingPathComponent("FolderA-Sibling/Note.md")

        let flushRelocation = Notification(
            name: .leafspanDocumentFlushPendingEdits,
            object: folderA.standardizedFileURL,
            userInfo: ["isRelocation": true]
        )
        let noteFlush = IPadDocumentLocationChange.matchesFlushNotification(flushRelocation, documentURL: noteURL)
        XCTAssertTrue(noteFlush.matches)
        XCTAssertTrue(noteFlush.isRelocation)
        XCTAssertFalse(IPadDocumentLocationChange.matchesFlushNotification(flushRelocation, documentURL: siblingURL).matches)

        let relocateNote = Notification(
            name: .leafspanDocumentLocationDidChange,
            object: nil,
            userInfo: ["oldURL": folderA.standardizedFileURL, "newURL": folderB.standardizedFileURL]
        )
        let matchedRelocation = IPadDocumentLocationChange.match(from: relocateNote, documentURL: noteURL)
        XCTAssertEqual(matchedRelocation?.rebasedURL, folderB.appendingPathComponent("Sub/Note.md").standardizedFileURL)
        XCTAssertNil(IPadDocumentLocationChange.match(from: relocateNote, documentURL: siblingURL))

        let deleteNote = Notification(
            name: .leafspanDocumentLocationDidChange,
            object: nil,
            userInfo: ["oldURL": folderA.standardizedFileURL]
        )
        let matchedDeletion = IPadDocumentLocationChange.match(from: deleteNote, documentURL: noteURL)
        XCTAssertNotNil(matchedDeletion)
        XCTAssertNil(matchedDeletion?.newURL)
        XCTAssertNil(matchedDeletion?.rebasedURL)
    }

    func testFolderRelocationFlushesDirtyMarkdownSubscriberBeforeMoveWithoutGhostFile() async throws {
        IPadMarkdownMemoryCache.shared.evictAll()
        let coordinator = IPadWorkspaceCoordinator()
        coordinator.openWorkspaceForUITest(tempWorkspace)
        await waitUntilScanned(coordinator)

        let folderA = try XCTUnwrap(coordinator.createNewFolder(name: "FolderA"))
        let note = try XCTUnwrap(coordinator.createNewNote(title: "Note", inDirectory: folderA.url, initialContent: "# Disk Initial"))
        let originalURL = note.url
        var dirtyState = try IPadCoordinatedFileReader.loadMarkdown(from: originalURL)
        dirtyState.updateDraft("# Unsaved Editor Draft")
        var suppressDisappearSave = false

        let flushObserver = NotificationCenter.default.addObserver(
            forName: .leafspanDocumentFlushPendingEdits,
            object: nil,
            queue: nil
        ) { notification in
            guard IPadDocumentLocationChange.matchesFlushNotification(notification, documentURL: originalURL).matches,
                  !suppressDisappearSave else { return }
            IPadMarkdownSaveCoordinator.shared.enqueueSave(dirtyState, for: originalURL)
        }
        let locationObserver = NotificationCenter.default.addObserver(
            forName: .leafspanDocumentLocationDidChange,
            object: nil,
            queue: nil
        ) { notification in
            guard IPadDocumentLocationChange.match(from: notification, documentURL: originalURL) != nil else { return }
            suppressDisappearSave = true
        }
        defer {
            NotificationCenter.default.removeObserver(flushObserver)
            NotificationCenter.default.removeObserver(locationObserver)
        }

        coordinator.renameDocument(folderA, to: "FolderB")
        XCTAssertTrue(suppressDisappearSave)

        // Simulate SwiftUI tearing down the stale view after relocation.
        if !suppressDisappearSave {
            IPadMarkdownSaveCoordinator.shared.enqueueSave(dirtyState, for: originalURL)
        }

        let finalURL = tempWorkspace.appendingPathComponent("FolderB/Note.md")
        await IPadMarkdownSaveCoordinator.shared.waitForPendingSaves(at: originalURL)
        await IPadMarkdownSaveCoordinator.shared.waitForPendingSaves(at: finalURL)
        try await Task.sleep(for: .milliseconds(80))

        XCTAssertFalse(FileManager.default.fileExists(atPath: originalURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folderA.url.path))
        XCTAssertEqual(try String(contentsOf: finalURL, encoding: .utf8), "# Unsaved Editor Draft")

        // Now verify deleting the moved folder suppresses stale disappear save and does not resurrect.
        suppressDisappearSave = false
        var secondDirty = try IPadCoordinatedFileReader.loadMarkdown(from: finalURL)
        secondDirty.updateDraft("# Should Not Resurrect")
        let deleteLocationObserver = NotificationCenter.default.addObserver(
            forName: .leafspanDocumentLocationDidChange,
            object: nil,
            queue: nil
        ) { notification in
            guard IPadDocumentLocationChange.match(from: notification, documentURL: finalURL) != nil else { return }
            suppressDisappearSave = true
        }
        defer { NotificationCenter.default.removeObserver(deleteLocationObserver) }

        let folderB = try XCTUnwrap(coordinator.document(at: tempWorkspace.appendingPathComponent("FolderB", isDirectory: true)))
        XCTAssertTrue(coordinator.deleteDocument(folderB))
        XCTAssertTrue(suppressDisappearSave)
        if !suppressDisappearSave {
            IPadMarkdownSaveCoordinator.shared.enqueueSave(secondDirty, for: finalURL)
        }
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertFalse(FileManager.default.fileExists(atPath: finalURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folderB.url.path))
    }

    func testHandwrittenRelocationAndDeletionGuardsPreventGhostAndResurrection() async throws {
        let coordinator = IPadWorkspaceCoordinator()
        coordinator.openWorkspaceForUITest(tempWorkspace)
        await waitUntilScanned(coordinator)

        let folderA = try XCTUnwrap(coordinator.createNewFolder(name: "InkFolderA"))
        let sketchRaw = await coordinator.createNewHandwrittenNote(title: "Sketch", inDirectory: folderA.url, selectImmediately: false)
        let sketch = try XCTUnwrap(sketchRaw)
        let originalURL = sketch.url
        let pageID = LeafspanInkPageID(rawValue: "page-1")
        let layer = LeafspanInkLayerDescriptor(id: LeafspanInkLayerID(rawValue: "layer-page-1"), pageID: pageID)
        var suppressDisappearSave = false

        let flushObserver = NotificationCenter.default.addObserver(
            forName: .leafspanDocumentFlushPendingEdits,
            object: nil,
            queue: nil
        ) { notification in
            guard IPadDocumentLocationChange.matchesFlushNotification(notification, documentURL: originalURL).matches,
                  !suppressDisappearSave else { return }
            IPadInkPackageSaveCoordinator.shared.enqueueWrite(for: originalURL) { resolvedURL in
                try await LeafspanInkPackageStore(rootURL: resolvedURL).savePayload(Data("flushed-ink".utf8), for: layer)
            }
        }
        let locationObserver = NotificationCenter.default.addObserver(
            forName: .leafspanDocumentLocationDidChange,
            object: nil,
            queue: nil
        ) { notification in
            guard IPadDocumentLocationChange.match(from: notification, documentURL: originalURL) != nil else { return }
            suppressDisappearSave = true
        }
        defer {
            NotificationCenter.default.removeObserver(flushObserver)
            NotificationCenter.default.removeObserver(locationObserver)
        }

        coordinator.renameDocument(folderA, to: "InkFolderB")
        XCTAssertTrue(suppressDisappearSave)

        let movedURL = tempWorkspace.appendingPathComponent("InkFolderB/Sketch.leafnote", isDirectory: true)
        await IPadInkPackageSaveCoordinator.shared.waitForPendingWrites(at: originalURL)
        await IPadInkPackageSaveCoordinator.shared.waitForPendingWrites(at: movedURL)
        try await Task.sleep(for: .milliseconds(80))

        XCTAssertFalse(FileManager.default.fileExists(atPath: originalURL.path))
        let loaded = try await LeafspanInkPackageStore(rootURL: movedURL).loadPayload(for: layer)
        XCTAssertEqual(String(data: try XCTUnwrap(loaded), encoding: .utf8), "flushed-ink")

        // Delete the moved package and verify teardown write is suppressed.
        suppressDisappearSave = false
        let deleteObserver = NotificationCenter.default.addObserver(
            forName: .leafspanDocumentLocationDidChange,
            object: nil,
            queue: nil
        ) { notification in
            guard IPadDocumentLocationChange.match(from: notification, documentURL: movedURL) != nil else { return }
            suppressDisappearSave = true
        }
        defer { NotificationCenter.default.removeObserver(deleteObserver) }

        let movedDoc = try XCTUnwrap(coordinator.document(at: movedURL))
        XCTAssertTrue(coordinator.deleteDocument(movedDoc))
        XCTAssertTrue(suppressDisappearSave)
        if !suppressDisappearSave {
            IPadInkPackageSaveCoordinator.shared.enqueueWrite(for: movedURL) { resolvedURL in
                try await LeafspanInkPackageStore(rootURL: resolvedURL).savePayload(Data("resurrected".utf8), for: layer)
            }
        }
        await IPadInkPackageSaveCoordinator.shared.waitForPendingWrites(at: movedURL)
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertFalse(FileManager.default.fileExists(atPath: movedURL.path))
    }

    @MainActor
    func testPDFAnnotationSessionDiscardAndRebaseAcrossDeleteAndRelocation() async throws {
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 300, height: 400))
        let pdfData = renderer.pdfData { ctx in ctx.beginPage() }
        let doc = try XCTUnwrap(PDFDocument(data: pdfData))
        let oldFolder = tempWorkspace.appendingPathComponent("PDFFolderA", isDirectory: true)
        let newFolder = tempWorkspace.appendingPathComponent("PDFFolderB", isDirectory: true)
        try FileManager.default.createDirectory(at: oldFolder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: newFolder, withIntermediateDirectories: true)

        let oldPDF = oldFolder.appendingPathComponent("Paper.pdf")
        let newPDF = newFolder.appendingPathComponent("Paper.pdf")
        let writtenURLsLock = NSLock()
        var writtenURLs: [URL] = []
        let recordWrite: @Sendable (PDFDocument, URL) async -> Bool = { _, target in
            writtenURLsLock.lock()
            writtenURLs.append(target)
            writtenURLsLock.unlock()
            return true
        }

        let session = IPadPDFAnnotationSession()
        session.scheduleSave(
            doc,
            to: oldPDF,
            debounceMilliseconds: 500,
            persist: recordWrite,
            onMilestone: {}
        )
        XCTAssertTrue(session.hasPendingSave)

        session.discardPendingSave()
        XCTAssertFalse(session.hasPendingSave)
        session.flushPendingSave(doc, to: oldPDF, persist: recordWrite)
        try await Task.sleep(for: .milliseconds(60))
        writtenURLsLock.lock()
        let writesAfterDiscard = writtenURLs
        writtenURLsLock.unlock()
        XCTAssertTrue(writesAfterDiscard.isEmpty)

        session.scheduleSave(
            doc,
            to: oldPDF,
            debounceMilliseconds: 500,
            persist: recordWrite,
            onMilestone: {}
        )
        let rebased = session.rebasePendingSave(from: oldFolder, to: newFolder)
        XCTAssertEqual(rebased?.standardizedFileURL, newPDF.standardizedFileURL)
        session.flushPendingSave(doc, to: try XCTUnwrap(rebased), persist: recordWrite)
        await IPadPDFPendingFlushCoordinator.shared.waitForPendingFlushes(at: newPDF)
        writtenURLsLock.lock()
        let finalWrites = writtenURLs
        writtenURLsLock.unlock()
        XCTAssertEqual(finalWrites.map(\.standardizedFileURL), [newPDF.standardizedFileURL])
        XCTAssertFalse(session.hasPendingSave)
    }

    @MainActor
    func testPDFRelocationClearsSuppressDisappearSaveWhenFlushFailsSoRetrySucceeds() async throws {
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 300, height: 400))
        let pdfData = renderer.pdfData { ctx in ctx.beginPage() }
        let doc = try XCTUnwrap(PDFDocument(data: pdfData))
        let oldFolder = tempWorkspace.appendingPathComponent("RelocFailA", isDirectory: true)
        let newFolder = tempWorkspace.appendingPathComponent("RelocFailB", isDirectory: true)
        try FileManager.default.createDirectory(at: oldFolder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: newFolder, withIntermediateDirectories: true)

        let oldPDF = oldFolder.appendingPathComponent("Paper.pdf")
        let newPDF = newFolder.appendingPathComponent("Paper.pdf")
        let session = IPadPDFAnnotationSession()
        session.scheduleSave(doc, to: oldPDF, debounceMilliseconds: 500, persist: { _, _ in true }, onMilestone: {})
        XCTAssertTrue(session.hasPendingSave)

        var loadedDocumentURL: URL? = oldPDF
        var suppressDisappearSave = false
        let relocateChange = IPadDocumentLocationChange(oldURL: oldFolder, newURL: newFolder, rebasedURL: newPDF)

        IPadPDFDocumentLocationModifier.handleLocationDidChange(
            relocateChange,
            document: doc,
            annotations: session,
            persist: { _, _ in false },
            currentLoadedDocumentURL: { loadedDocumentURL },
            setLoadedDocumentURL: { loadedDocumentURL = $0 },
            setSuppressDisappearSave: { suppressDisappearSave = $0 }
        )

        XCTAssertEqual(loadedDocumentURL?.standardizedFileURL, newPDF.standardizedFileURL)
        XCTAssertTrue(suppressDisappearSave)

        await IPadPDFPendingFlushCoordinator.shared.waitForPendingFlushes(at: newPDF)
        try await Task.sleep(for: .milliseconds(30))

        XCTAssertTrue(session.hasPendingSave)
        XCTAssertNotNil(session.saveErrorMessage)
        XCTAssertFalse(suppressDisappearSave)

        var retriedTargets: [URL] = []
        session.flushPendingSave(doc, to: try XCTUnwrap(loadedDocumentURL), persist: { _, target in
            retriedTargets.append(target)
            return true
        })
        await IPadPDFPendingFlushCoordinator.shared.waitForPendingFlushes(at: newPDF)
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(retriedTargets.map(\.standardizedFileURL), [newPDF.standardizedFileURL])
        XCTAssertFalse(session.hasPendingSave)
        XCTAssertNil(session.saveErrorMessage)

        // Verify deletion keeps suppressDisappearSave=true and discards pending save.
        session.scheduleSave(doc, to: newPDF, debounceMilliseconds: 500, persist: { _, _ in true }, onMilestone: {})
        let deleteChange = IPadDocumentLocationChange(oldURL: newFolder, newURL: nil, rebasedURL: nil)
        IPadPDFDocumentLocationModifier.handleLocationDidChange(
            deleteChange,
            document: doc,
            annotations: session,
            currentLoadedDocumentURL: { loadedDocumentURL },
            setLoadedDocumentURL: { loadedDocumentURL = $0 },
            setSuppressDisappearSave: { suppressDisappearSave = $0 }
        )
        XCTAssertTrue(suppressDisappearSave)
        XCTAssertFalse(session.hasPendingSave)
    }

    func testLocalGraphActiveSourceAndContainmentGuards() throws {
        let root = tempWorkspace.appendingPathComponent("GraphRoot", isDirectory: true)
        let otherRoot = tempWorkspace.appendingPathComponent("OtherGraphRoot", isDirectory: true)
        let subfolder = root.appendingPathComponent("Sub", isDirectory: true)
        try FileManager.default.createDirectory(at: subfolder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: otherRoot, withIntermediateDirectories: true)

        let centerURL = root.appendingPathComponent("RootNote.md")
        let focusedURL = subfolder.appendingPathComponent("Focused.md")
        let escapedURL = otherRoot.appendingPathComponent("Secret.md")
        try Data("# Root\n".utf8).write(to: centerURL)
        try Data("# Focused\n".utf8).write(to: focusedURL)
        try Data("# Secret\n".utf8).write(to: escapedURL)

        let symlinkURL = root.appendingPathComponent("EscapeLink.md")
        try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: escapedURL)

        // When unfocused, activeSourceURL keeps centerURL.
        XCTAssertEqual(
            IPadLocalGraphIndexBuilder.activeSourceURL(
                centerURL: centerURL,
                focusedRelativePath: nil,
                workspaceRoot: root
            ).standardizedFileURL,
            centerURL.standardizedFileURL
        )

        // When focused on a nested note, broken-link creation resolves relative to that subfolder.
        let activeFocused = IPadLocalGraphIndexBuilder.activeSourceURL(
            centerURL: centerURL,
            focusedRelativePath: "Sub/Focused.md",
            workspaceRoot: root
        )
        XCTAssertEqual(
            LeafspanWorkspaceIdentity.canonicalRoot(activeFocused),
            LeafspanWorkspaceIdentity.canonicalRoot(focusedURL)
        )

        // Traversal and escaping symlinks are rejected and fall back safely.
        XCTAssertNil(
            IPadLocalGraphIndexBuilder.containedDocumentURL(
                forRelativePath: "../OtherGraphRoot/Secret.md",
                in: root
            )
        )
        XCTAssertNil(
            IPadLocalGraphIndexBuilder.containedDocumentURL(
                forRelativePath: "EscapeLink.md",
                in: root
            )
        )
        XCTAssertEqual(
            IPadLocalGraphIndexBuilder.activeSourceURL(
                centerURL: centerURL,
                focusedRelativePath: "../OtherGraphRoot/Secret.md",
                workspaceRoot: root
            ).standardizedFileURL,
            centerURL.standardizedFileURL
        )

        XCTAssertTrue(
            IPadLocalGraphIndexBuilder.shouldApplyRebuiltIndex(
                capturedRootURL: root,
                currentWorkspaceRoot: root
            )
        )
        XCTAssertFalse(
            IPadLocalGraphIndexBuilder.shouldApplyRebuiltIndex(
                capturedRootURL: root,
                currentWorkspaceRoot: otherRoot
            )
        )
        XCTAssertFalse(
            IPadLocalGraphIndexBuilder.shouldApplyRebuiltIndex(
                capturedRootURL: root,
                currentWorkspaceRoot: nil
            )
        )
    }

    func testQuickOpenSearchResultGuardRejectsStaleWorkspaceAndQuery() throws {
        let rootA = tempWorkspace.appendingPathComponent("QuickOpenA", isDirectory: true)
        let rootB = tempWorkspace.appendingPathComponent("QuickOpenB", isDirectory: true)
        try FileManager.default.createDirectory(at: rootA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: rootB, withIntermediateDirectories: true)

        XCTAssertTrue(
            IPadQuickOpenSearchPolicy.shouldApplySearchResult(
                capturedRootURL: rootA,
                currentRootURL: rootA,
                capturedQuery: "design",
                currentQuery: "  design  "
            )
        )
        XCTAssertFalse(
            IPadQuickOpenSearchPolicy.shouldApplySearchResult(
                capturedRootURL: rootA,
                currentRootURL: rootB,
                capturedQuery: "design",
                currentQuery: "design"
            )
        )
        XCTAssertFalse(
            IPadQuickOpenSearchPolicy.shouldApplySearchResult(
                capturedRootURL: rootA,
                currentRootURL: nil,
                capturedQuery: "design",
                currentQuery: "design"
            )
        )
        XCTAssertFalse(
            IPadQuickOpenSearchPolicy.shouldApplySearchResult(
                capturedRootURL: rootA,
                currentRootURL: rootA,
                capturedQuery: "design",
                currentQuery: "designs"
            )
        )
    }

    func testHoldVoiceCaptureGateRecoversFromEngineErrorsWithoutTapFallback() {
        var gate = IPadHoldVoiceCaptureGate()

        // 1. Quick tap without holding opens voice capture sheet.
        XCTAssertEqual(gate.handlePressRelease(), .openVoiceNote)

        // 2. Engine error while finger is still held aborts HUD and suppresses tap fallback on release.
        XCTAssertTrue(gate.beginHold())
        gate.transcript = "Partial words"
        XCTAssertTrue(gate.handleEngineError())
        XCTAssertFalse(gate.isRecording)
        XCTAssertFalse(gate.isFinalizing)
        XCTAssertEqual(gate.transcript, "")
        XCTAssertTrue(gate.suppressTapOnRelease)

        // Releasing after an in-hold error must NOT trigger openVoiceNote or finish.
        XCTAssertEqual(gate.handlePressRelease(), .none)
        XCTAssertFalse(gate.suppressTapOnRelease)
        XCTAssertTrue(gate.canArmPress)

        // Subsequent tap works cleanly once the failed press ended.
        XCTAssertEqual(gate.handlePressRelease(), .openVoiceNote)

        // 3. Engine error during grace-period finalization aborts cleanly without suppressing future taps.
        XCTAssertTrue(gate.beginHold())
        gate.transcript = "Pending flush"
        XCTAssertEqual(gate.handlePressRelease(), .finish(cancelled: false))
        XCTAssertEqual(gate.beginFinish(cancelled: false), .finalize)
        XCTAssertTrue(gate.handleEngineError())
        XCTAssertFalse(gate.isFinalizing)
        XCTAssertFalse(gate.suppressTapOnRelease)
        XCTAssertEqual(gate.transcript, "")
        XCTAssertTrue(gate.canArmPress)

        // 4. Repeated error callback from idle is a no-op.
        XCTAssertFalse(gate.handleEngineError())
    }

    func testSettingsDiagnosticsExportRejectsSymlinkAndWritesRegularFile() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("LeafspanSettingsTests-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let targetURL = try IPadSettingsMaintenanceHelper.writeDiagnostics("Leafspan Diagnostics OK", to: tempDir)
        XCTAssertEqual(targetURL.lastPathComponent, IPadSettingsMaintenanceHelper.diagnosticsFilename)
        XCTAssertEqual(try String(contentsOf: targetURL, encoding: .utf8), "Leafspan Diagnostics OK")

        // Replace diagnostics file with a symlink pointing to a victim file and verify it is rejected.
        let victimURL = tempDir.appendingPathComponent("victim.txt")
        try "original-content".write(to: victimURL, atomically: true, encoding: .utf8)
        try fm.removeItem(at: targetURL)
        try fm.createSymbolicLink(at: targetURL, withDestinationURL: victimURL)

        XCTAssertThrowsError(try IPadSettingsMaintenanceHelper.writeDiagnostics("should-not-overwrite", to: tempDir)) { error in
            XCTAssertEqual(error as? IPadSettingsMaintenanceHelper.DiagnosticsExportError, .symlinkTargetRejected)
        }
        XCTAssertEqual(try String(contentsOf: victimURL, encoding: .utf8), "original-content")
    }

    func testSettingsClearedCacheMessageFormatting() {
        let zeroMessage = IPadSettingsMaintenanceHelper.formattedClearedCacheMessage(reclaimedBytes: 0)
        XCTAssertEqual(zeroMessage, String(localized: "Cleared thumbnail cache"))

        let nonZeroMessage = IPadSettingsMaintenanceHelper.formattedClearedCacheMessage(reclaimedBytes: 2 * 1024 * 1024)
        XCTAssertFalse(nonZeroMessage.isEmpty)
        XCTAssertNotEqual(nonZeroMessage, zeroMessage)
    }
}
