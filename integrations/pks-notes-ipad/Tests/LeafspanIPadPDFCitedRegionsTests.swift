import LeafspanShared
import PDFKit
import UIKit
import XCTest
@testable import Leafspan

@MainActor
final class LeafspanIPadPDFCitedRegionsTests: XCTestCase {
    private func makePDF(at url: URL, pages pageTexts: [String]) throws -> PDFDocument {
        let pageRect = CGRect(x: 0, y: 0, width: 612, height: 792)
        let data = UIGraphicsPDFRenderer(bounds: pageRect).pdfData { ctx in
            for text in pageTexts {
                ctx.beginPage()
                (text as NSString).draw(
                    in: CGRect(x: 56, y: 72, width: 500, height: 200),
                    withAttributes: [
                        .font: UIFont.systemFont(ofSize: 16),
                        .foregroundColor: UIColor.black
                    ]
                )
            }
        }
        try data.write(to: url)
        guard let doc = PDFDocument(url: url) else {
            throw NSError(domain: "LeafspanIPadPDFCitedRegionsTests", code: 1)
        }
        return doc
    }

    func testCitedOverlayRendererSyncsReplacesAndExcludesTransientOverlaysFromHighlights() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-cited-sync-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }

        let pdfURL = dir.appendingPathComponent("Paper.pdf")
        let doc = try makePDF(at: pdfURL, pages: ["Intro", "Cited passage on page two."])
        guard let page2 = doc.page(at: 1),
              let sel = doc.findString("Cited passage", withOptions: .caseInsensitive).first,
              let anchor = IPadPDFAnchorHelper.sourceAnchor(for: page2, bounds: sel.bounds(for: page2), pageNumber: 2) else {
            return XCTFail("Expected selection anchor")
        }

        // Add a real user highlight on page 1.
        let userHighlight = PDFAnnotation(bounds: CGRect(x: 56, y: 700, width: 120, height: 18), forType: .highlight, withProperties: nil)
        userHighlight.color = .systemYellow.withAlphaComponent(0.45)
        doc.page(at: 0)?.addAnnotation(userHighlight)

        let region = LeafspanPDFCitedRegion(
            id: "note:1",
            sourceNote: dir.appendingPathComponent("Notes.md"),
            sourceTitle: "Notes",
            lineIndex: 1,
            anchor: anchor,
            excerpt: "Cited passage on page two."
        )
        let counts = IPadPDFCitedOverlayRenderer.sync(citedRegions: [region], in: doc)
        XCTAssertEqual(counts, [2: 1])
        XCTAssertTrue(
            page2.annotations.contains { $0.userName == "\(LeafspanPDFAnnotationInterop.citedRegionPrefix)note:1" }
        )

        // User highlights list must exclude transient cited overlays.
        let extracted = IPadPDFHighlightItem.extract(from: doc)
        XCTAssertEqual(extracted.count, 1)
        XCTAssertEqual(extracted.first?.pageNumber, 1)

        // Re-syncing with empty regions removes transient overlays cleanly.
        let cleared = IPadPDFCitedOverlayRenderer.sync(citedRegions: [], in: doc)
        XCTAssertTrue(cleared.isEmpty)
        XCTAssertFalse(
            page2.annotations.contains { ($0.userName ?? "").hasPrefix(LeafspanPDFAnnotationInterop.citedRegionPrefix) }
        )
    }

    func testPersistPDFDocumentStripsTransientCitedOverlaysOnDiskWhileKeepingThemInMemory() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-cited-persist-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }

        let pdfURL = dir.appendingPathComponent("Paper.pdf")
        let doc = try makePDF(at: pdfURL, pages: ["Intro", "Energy conservation holds."])
        guard let page2 = doc.page(at: 1),
              let sel = doc.findString("Energy conservation", withOptions: .caseInsensitive).first,
              let anchor = IPadPDFAnchorHelper.sourceAnchor(for: page2, bounds: sel.bounds(for: page2), pageNumber: 2) else {
            return XCTFail("Expected anchor")
        }

        // Add one real user highlight + one transient cited overlay.
        let userHighlight = PDFAnnotation(bounds: CGRect(x: 60, y: 680, width: 100, height: 16), forType: .highlight, withProperties: nil)
        userHighlight.color = .systemYellow.withAlphaComponent(0.45)
        doc.page(at: 0)?.addAnnotation(userHighlight)

        let region = LeafspanPDFCitedRegion(
            id: "note:2",
            sourceNote: dir.appendingPathComponent("Notes.md"),
            sourceTitle: "Notes",
            lineIndex: 2,
            anchor: anchor
        )
        IPadPDFCitedOverlayRenderer.sync(citedRegions: [region], in: doc)

        let saved = await IPadPDFDocumentHelpers.persistPDFDocument(doc, to: pdfURL)
        XCTAssertTrue(saved)

        // In-memory document keeps transient overlays visible.
        XCTAssertTrue(
            page2.annotations.contains { $0.userName == "\(LeafspanPDFAnnotationInterop.citedRegionPrefix)note:2" }
        )

        // On-disk PDF must contain user highlight and zero transient overlays.
        guard let reloaded = PDFDocument(url: pdfURL) else {
            return XCTFail("Expected reloaded PDF")
        }
        XCTAssertEqual(reloaded.page(at: 0)?.annotations.count, 1)
        let page2Tags = reloaded.page(at: 1)?.annotations.compactMap(\.userName) ?? []
        XCTAssertFalse(page2Tags.contains { $0.hasPrefix(LeafspanPDFAnnotationInterop.citedRegionPrefix) })
    }

    func testRemoveMarkupAnnotationsPreservesTransientCitedAndSidecarOverlays() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-cited-remove-guard-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }

        let pdfURL = dir.appendingPathComponent("Paper.pdf")
        let doc = try makePDF(at: pdfURL, pages: ["Intro", "Cited passage on page two."])
        guard let page2 = doc.page(at: 1),
              let sel = doc.findString("Cited passage", withOptions: .caseInsensitive).first,
              let anchor = IPadPDFAnchorHelper.sourceAnchor(for: page2, bounds: sel.bounds(for: page2), pageNumber: 2) else {
            return XCTFail("Expected selection anchor")
        }

        let region = LeafspanPDFCitedRegion(
            id: "note:3",
            sourceNote: dir.appendingPathComponent("Notes.md"),
            sourceTitle: "Notes",
            lineIndex: 3,
            anchor: anchor
        )
        IPadPDFCitedOverlayRenderer.sync(citedRegions: [region], in: doc)

        let sidecarOverlay = PDFAnnotation(bounds: sel.bounds(for: page2), forType: .underline, withProperties: nil)
        sidecarOverlay.userName = "\(LeafspanPDFAnnotationInterop.sidecarOverlayPrefix)side-1"
        page2.addAnnotation(sidecarOverlay)

        // Removing markup over a selection containing only transient overlays must leave them intact.
        let removedWithoutUserMarkup = IPadPDFCitedOverlayRenderer.removeUserMarkupAnnotations(in: sel)
        XCTAssertTrue(removedWithoutUserMarkup.isEmpty)
        XCTAssertTrue(page2.annotations.contains { ($0.userName ?? "").hasPrefix(LeafspanPDFAnnotationInterop.citedRegionPrefix) })
        XCTAssertTrue(page2.annotations.contains { $0 === sidecarOverlay })

        // Adding a real user highlight on the same cited passage and removing must only remove the user highlight.
        let userHighlight = PDFAnnotation(bounds: sel.bounds(for: page2), forType: .highlight, withProperties: nil)
        userHighlight.color = .systemYellow.withAlphaComponent(0.45)
        page2.addAnnotation(userHighlight)

        let removed = IPadPDFCitedOverlayRenderer.removeUserMarkupAnnotations(in: sel)
        XCTAssertEqual(removed.count, 1)
        XCTAssertTrue(removed.first?.1 === userHighlight)
        XCTAssertFalse(page2.annotations.contains { $0 === userHighlight })
        XCTAssertTrue(page2.annotations.contains { ($0.userName ?? "").hasPrefix(LeafspanPDFAnnotationInterop.citedRegionPrefix) })
        XCTAssertTrue(page2.annotations.contains { $0 === sidecarOverlay })
    }

    func testClearInkPreservesTransientOverlayAnnotations() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-cited-clear-ink-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }

        let pdfURL = dir.appendingPathComponent("Paper.pdf")
        let doc = try makePDF(at: pdfURL, pages: ["Page one"])
        guard let page1 = doc.page(at: 0) else {
            return XCTFail("Expected page 1")
        }

        let userInk = PDFAnnotation(bounds: CGRect(x: 40, y: 40, width: 60, height: 20), forType: .ink, withProperties: nil)
        let transientInk = PDFAnnotation(bounds: CGRect(x: 40, y: 80, width: 60, height: 20), forType: .ink, withProperties: nil)
        transientInk.userName = "\(LeafspanPDFAnnotationInterop.sidecarOverlayPrefix)ink-1"
        page1.addAnnotation(userInk)
        page1.addAnnotation(transientInk)

        let cleared = IPadPDFDocumentHelpers.clearInk(onPage: 1, in: doc)
        XCTAssertEqual(cleared.count, 1)
        XCTAssertTrue(cleared.first?.1 === userInk)
        XCTAssertFalse(page1.annotations.contains { $0 === userInk })
        XCTAssertTrue(page1.annotations.contains { $0 === transientInk })
    }

    func testMarkdownSaveNotifiesAndSyncsCitedRegionsWithWorkspaceContainment() async throws {
        IPadMarkdownMemoryCache.shared.evictAll()
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-cited-save-sync-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Workspace", isDirectory: true)
        let sub = root.appendingPathComponent("Notes", isDirectory: true)
        let outside = base.appendingPathComponent("Outside", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: base) }

        let pdfURL = root.appendingPathComponent("Paper.pdf")
        let doc = try makePDF(at: pdfURL, pages: ["Quantum tunneling across barrier."])
        guard let page1 = doc.page(at: 0),
              let sel = doc.findString("Quantum tunneling", withOptions: .caseInsensitive).first,
              let anchor = IPadPDFAnchorHelper.sourceAnchor(for: page1, bounds: sel.bounds(for: page1), pageNumber: 1) else {
            return XCTFail("Expected selection anchor")
        }

        let noteURL = sub.appendingPathComponent("Study Notes.md")
        try "# Study Notes\n\nInitial text.\n".write(to: noteURL, atomically: true, encoding: .utf8)

        let outsideNote = outside.appendingPathComponent("External.md")
        try "# External\n".write(to: outsideNote, atomically: true, encoding: .utf8)
        let symlinkEscape = root.appendingPathComponent("Escape.md")
        try FileManager.default.createSymbolicLink(at: symlinkEscape, withDestinationURL: outsideNote)

        XCTAssertTrue(IPadPDFCitedRegionsSyncPolicy.shouldRescan(savedURL: noteURL, workspaceRoot: root))
        XCTAssertFalse(IPadPDFCitedRegionsSyncPolicy.shouldRescan(savedURL: nil, workspaceRoot: root))
        XCTAssertFalse(IPadPDFCitedRegionsSyncPolicy.shouldRescan(savedURL: outsideNote, workspaceRoot: root))
        XCTAssertFalse(IPadPDFCitedRegionsSyncPolicy.shouldRescan(savedURL: symlinkEscape, workspaceRoot: root))

        var savedNotifications: [URL] = []
        let token = NotificationCenter.default.addObserver(
            forName: .leafspanMarkdownDidSave,
            object: nil,
            queue: .main
        ) { notification in
            if let url = notification.object as? URL {
                savedNotifications.append(url.standardizedFileURL)
            }
        }
        defer { NotificationCenter.default.removeObserver(token) }

        let citation = IPadPDFDocumentHelpers.formattedCitation(
            url: pdfURL,
            workspaceRoot: root,
            excerpt: "Quantum tunneling",
            pageNumber: 1,
            anchor: anchor
        )
        var state = try IPadCoordinatedFileReader.loadMarkdown(from: noteURL)
        state.updateDraft("# Study Notes\n\n\(citation)\n")
        IPadMarkdownSaveCoordinator.shared.enqueueSave(state, for: noteURL)
        await IPadMarkdownSaveCoordinator.shared.waitForPendingSaves(at: noteURL)

        XCTAssertTrue(savedNotifications.contains(noteURL.standardizedFileURL))

        var appliedRegions: [LeafspanPDFCitedRegion] = []
        var appliedPageCounts: [Int: Int] = [:]
        await IPadPDFCitedOverlayRenderer.scanAndApplyCitedRegions(
            pdfURL: pdfURL,
            workspaceRoot: root,
            noteSources: [(noteURL, "Study Notes")],
            document: doc,
            isCurrentDocument: { true }
        ) { regions, pageCounts in
            appliedRegions = regions
            appliedPageCounts = pageCounts
        }
        XCTAssertEqual(appliedRegions.count, 1)
        XCTAssertEqual(appliedPageCounts, [1: 1])
        XCTAssertTrue(page1.annotations.contains { ($0.userName ?? "").hasPrefix(LeafspanPDFAnnotationInterop.citedRegionPrefix) })

        let countBeforeMutation = savedNotifications.count
        _ = try await IPadMarkdownSaveCoordinator.shared.performSerializedMutation(at: noteURL) { target in
            try "# Study Notes\n\nCitation removed.\n".write(to: target, atomically: true, encoding: .utf8)
            return true
        }
        XCTAssertGreaterThan(savedNotifications.count, countBeforeMutation)

        await IPadPDFCitedOverlayRenderer.scanAndApplyCitedRegions(
            pdfURL: pdfURL,
            workspaceRoot: root,
            noteSources: [(noteURL, "Study Notes")],
            document: doc,
            isCurrentDocument: { true }
        ) { regions, pageCounts in
            appliedRegions = regions
            appliedPageCounts = pageCounts
        }
        XCTAssertTrue(appliedRegions.isEmpty)
        XCTAssertTrue(appliedPageCounts.isEmpty)
        XCTAssertFalse(page1.annotations.contains { ($0.userName ?? "").hasPrefix(LeafspanPDFAnnotationInterop.citedRegionPrefix) })
    }

    func testRegionExcerptGeometryCapsScaleAndRejectsInvalidBounds() {
        XCTAssertEqual(
            IPadPDFRegionExcerptGeometry.effectiveScale(for: CGSize(width: 400, height: 300)),
            2.0
        )
        XCTAssertEqual(
            IPadPDFRegionExcerptGeometry.effectiveScale(for: CGSize(width: 4000, height: 2000)),
            0.75
        )
        XCTAssertEqual(
            IPadPDFRegionExcerptGeometry.effectiveScale(for: CGSize(width: 1500, height: 6000)),
            0.5
        )
        XCTAssertNil(IPadPDFRegionExcerptGeometry.effectiveScale(for: CGSize(width: 7, height: 100)))
        XCTAssertNil(IPadPDFRegionExcerptGeometry.effectiveScale(for: CGSize(width: 100, height: 0)))
        XCTAssertNil(IPadPDFRegionExcerptGeometry.effectiveScale(for: CGSize(width: -50, height: 100)))
        XCTAssertNil(IPadPDFRegionExcerptGeometry.effectiveScale(for: CGSize(width: CGFloat.nan, height: 100)))
        XCTAssertNil(IPadPDFRegionExcerptGeometry.effectiveScale(for: CGSize(width: 100, height: CGFloat.infinity)))
        XCTAssertNil(IPadPDFRegionExcerptGeometry.effectiveScale(for: CGSize(width: CGFloat.greatestFiniteMagnitude, height: 100)))
        XCTAssertNil(IPadPDFRegionExcerptGeometry.effectiveScale(for: CGSize(width: 25_000, height: 100)))
        XCTAssertNil(
            IPadPDFRegionExcerptGeometry.effectiveScale(
                for: CGSize(width: 200, height: 200),
                preferredScale: .nan
            )
        )
        XCTAssertNil(
            IPadPDFRegionExcerptGeometry.effectiveScale(
                for: CGSize(width: 200, height: 200),
                maxPixelDimension: 0
            )
        )
        XCTAssertNil(
            IPadPDFRegionExcerptGeometry.effectiveScale(
                for: CGSize(width: 200, height: 200),
                maxPointDimension: -1
            )
        )
    }

    func testRegionExcerptHandleHitTestingAndResizeClamping() {
        let rect = CGRect(x: 100, y: 120, width: 200, height: 140)
        let bounds = CGRect(x: 0, y: 0, width: 500, height: 600)

        XCTAssertEqual(IPadPDFRegionExcerptGeometry.hitTest(point: CGPoint(x: 102, y: 122), in: rect), .topLeft)
        XCTAssertEqual(IPadPDFRegionExcerptGeometry.hitTest(point: CGPoint(x: 200, y: 120), in: rect), .top)
        XCTAssertEqual(IPadPDFRegionExcerptGeometry.hitTest(point: CGPoint(x: 300, y: 260), in: rect), .bottomRight)
        XCTAssertEqual(IPadPDFRegionExcerptGeometry.hitTest(point: CGPoint(x: 200, y: 190), in: rect), .interior)
        XCTAssertNil(IPadPDFRegionExcerptGeometry.hitTest(point: CGPoint(x: 420, y: 420), in: rect))

        // Shrinking beyond minSelectionDimension clamps cleanly.
        let shrunk = IPadPDFRegionExcerptGeometry.resizedRect(
            from: rect,
            handle: .topLeft,
            delta: CGPoint(x: 300, y: 300),
            bounds: bounds
        )
        XCTAssertEqual(shrunk.width, IPadPDFRegionExcerptGeometry.minSelectionDimension)
        XCTAssertEqual(shrunk.height, IPadPDFRegionExcerptGeometry.minSelectionDimension)
        XCTAssertEqual(shrunk.maxX, rect.maxX)
        XCTAssertEqual(shrunk.maxY, rect.maxY)

        // Moving interior clamps to outer bounds.
        let moved = IPadPDFRegionExcerptGeometry.resizedRect(
            from: rect,
            handle: .interior,
            delta: CGPoint(x: 400, y: -300),
            bounds: bounds
        )
        XCTAssertEqual(moved.maxX, bounds.maxX)
        XCTAssertEqual(moved.minY, bounds.minY)
        XCTAssertEqual(moved.size, rect.size)

        // Action bar places below by default and flips above when near bottom edge.
        let barSize = CGSize(width: 240, height: 40)
        let centerBelow = IPadPDFRegionExcerptGeometry.actionBarCenter(for: rect, barSize: barSize, in: bounds)
        XCTAssertGreaterThan(centerBelow.y, rect.maxY)

        let bottomRect = CGRect(x: 100, y: 500, width: 200, height: 80)
        let centerAbove = IPadPDFRegionExcerptGeometry.actionBarCenter(for: bottomRect, barSize: barSize, in: bounds)
        XCTAssertLessThan(centerAbove.y, bottomRect.minY)
    }

    func testCitedOverlayRendererRedactsLockedCitingNotesAndReconcilesWhenUnlocked() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-cited-lock-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }

        let pdfURL = root.appendingPathComponent("Paper.pdf")
        let doc = try makePDF(at: pdfURL, pages: ["Locked passage on page one."])
        guard let page1 = doc.page(at: 0),
              let sel = doc.findString("Locked passage", withOptions: .caseInsensitive).first,
              let anchor = IPadPDFAnchorHelper.sourceAnchor(for: page1, bounds: sel.bounds(for: page1), pageNumber: 1) else {
            return XCTFail("Expected anchor")
        }

        let secretNote = root.appendingPathComponent("Secret.md").standardizedFileURL
        let publicNote = root.appendingPathComponent("Public.md").standardizedFileURL
        try "Secret quote [p.1](Paper.pdf#\(anchor.fragment))\n".write(to: secretNote, atomically: true, encoding: .utf8)
        try "Public quote [p.1](Paper.pdf#\(anchor.fragment))\n".write(to: publicNote, atomically: true, encoding: .utf8)

        let protectedPaths: Set<String> = [
            secretNote.resolvingSymlinksInPath().standardizedFileURL.path
        ]
        let sources: [(url: URL, title: String)] = [
            (secretNote, "Secret"),
            (publicNote, "Public")
        ]

        var appliedRegions: [LeafspanPDFCitedRegion] = []
        var appliedPageCounts: [Int: Int] = [:]
        await IPadPDFCitedOverlayRenderer.scanAndApplyCitedRegions(
            pdfURL: pdfURL,
            workspaceRoot: root,
            noteSources: sources,
            protectedNotePaths: protectedPaths,
            document: doc,
            isCurrentDocument: { true }
        ) { regions, pageCounts in
            appliedRegions = regions
            appliedPageCounts = pageCounts
        }

        XCTAssertEqual(appliedRegions.map(\.sourceTitle), ["Public"])
        XCTAssertEqual(appliedPageCounts, [1: 1])

        // Unlocking (clearing protectedPaths) restores both citing notes cleanly.
        await IPadPDFCitedOverlayRenderer.scanAndApplyCitedRegions(
            pdfURL: pdfURL,
            workspaceRoot: root,
            noteSources: sources,
            protectedNotePaths: [],
            document: doc,
            isCurrentDocument: { true }
        ) { regions, pageCounts in
            appliedRegions = regions
            appliedPageCounts = pageCounts
        }

        XCTAssertEqual(Set(appliedRegions.map(\.sourceTitle)), ["Public", "Secret"])
        XCTAssertEqual(appliedPageCounts, [1: 2])
    }
}
