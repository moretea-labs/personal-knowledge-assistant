import Foundation
import LeafspanShared
import UIKit
import XCTest
@testable import Leafspan

@MainActor
final class LeafspanIPadImageEmbedTests: XCTestCase {
    private func makeTempWorkspace() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-ipad-img-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeTinyPNGData() -> Data {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8))
        return renderer.pngData { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
    }

    func testBlockParserParsesMarkdownImagesAndWikiImageEmbedsWithoutBreakingLeafnotes() {
        let md = """
        Intro paragraph
        ![excerpt](assets/Paper-p3-123.png)

        ![Figure 1](<images/my figure (1).png> "Optional Title")

        ![[diagram.png|Architecture]]

        ![[Sketch.leafnote#page-2|Handwritten]]

        Inline text with ![badge](assets/inline.png) stays a paragraph.
        """

        let blocks = IPadMarkdownBlockParser.parse(md, baseID: "img-test")
        XCTAssertEqual(blocks.count, 6)

        guard case .paragraph(let intro) = blocks[0].kind else {
            return XCTFail("Expected intro paragraph")
        }
        XCTAssertEqual(intro, "Intro paragraph")

        guard case .image(let alt1, let path1) = blocks[1].kind else {
            return XCTFail("Expected .image for PDF excerpt")
        }
        XCTAssertEqual(alt1, "excerpt")
        XCTAssertEqual(path1, "assets/Paper-p3-123.png")

        guard case .image(let alt2, let path2) = blocks[2].kind else {
            return XCTFail("Expected .image for angle-bracket path with parens and title")
        }
        XCTAssertEqual(alt2, "Figure 1")
        XCTAssertEqual(path2, "images/my figure (1).png")

        guard case .image(let alt3, let path3) = blocks[3].kind else {
            return XCTFail("Expected .image for wiki image embed")
        }
        XCTAssertEqual(alt3, "Architecture")
        XCTAssertEqual(path3, "diagram.png")

        guard case .leafnoteEmbed(let target, let caption, let anchor) = blocks[4].kind else {
            return XCTFail("Expected .leafnoteEmbed for .leafnote target")
        }
        XCTAssertEqual(target, "Sketch.leafnote")
        XCTAssertEqual(caption, "Handwritten")
        XCTAssertEqual(anchor, "page-2")

        guard case .paragraph(let inlineLine) = blocks[5].kind else {
            return XCTFail("Expected non-standalone image line to stay paragraph")
        }
        XCTAssertTrue(inlineLine.contains("Inline text"))
    }

    func testLocalImageResolverHandlesSubfolderAssetsFallbackAndRejectsSymlinkEscapes() throws {
        let root = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }

        let outside = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: outside) }

        let papersDir = root.appendingPathComponent("Papers", isDirectory: true)
        let papersAssets = papersDir.appendingPathComponent("assets", isDirectory: true)
        let draftsDir = root.appendingPathComponent("Drafts", isDirectory: true)
        try FileManager.default.createDirectory(at: papersAssets, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: draftsDir, withIntermediateDirectories: true)

        let png = makeTinyPNGData()
        let excerptURL = papersAssets.appendingPathComponent("Paper-p4-999.png")
        try png.write(to: excerptURL)

        let noteInDrafts = draftsDir.appendingPathComponent("Study.md")
        try "# Study".write(to: noteInDrafts, atomically: true, encoding: .utf8)

        // Cross-folder assets/ resolution from Drafts/Study.md -> Papers/assets/Paper-p4-999.png
        let resolved = IPadLocalImageResolver.resolveLocalURL(
            path: "assets/Paper-p4-999.png",
            noteURL: noteInDrafts,
            workspaceRoot: root
        )
        XCTAssertEqual(
            resolved?.standardizedFileURL.resolvingSymlinksInPath().path,
            excerptURL.standardizedFileURL.resolvingSymlinksInPath().path
        )

        // Remote URLs are classified separately from local files.
        XCTAssertEqual(
            IPadLocalImageResolver.remoteURL(from: "https://example.com/chart.png")?.absoluteString,
            "https://example.com/chart.png"
        )
        XCTAssertNil(
            IPadLocalImageResolver.resolveLocalURL(
                path: "https://example.com/chart.png",
                noteURL: noteInDrafts,
                workspaceRoot: root
            )
        )

        // Symlink pointing outside workspaceRoot must be rejected.
        let outsideSecret = outside.appendingPathComponent("secret.png")
        try png.write(to: outsideSecret)
        let symlinkInside = draftsDir.appendingPathComponent("escape.png")
        try FileManager.default.createSymbolicLink(at: symlinkInside, withDestinationURL: outsideSecret)
        XCTAssertNil(
            IPadLocalImageResolver.resolveLocalURL(
                path: "escape.png",
                noteURL: noteInDrafts,
                workspaceRoot: root
            )
        )
        XCTAssertNil(
            IPadLocalImageResolver.resolveLocalURL(
                path: "../../secret.png",
                noteURL: noteInDrafts,
                workspaceRoot: root
            )
        )

        // Dangling symlink (even when an asset with the same name exists elsewhere) must be rejected.
        let shadowedAsset = papersAssets.appendingPathComponent("dangling-target.png")
        try png.write(to: shadowedAsset)
        let danglingSymlink = draftsDir.appendingPathComponent("dangling-target.png")
        try FileManager.default.createSymbolicLink(
            at: danglingSymlink,
            withDestinationURL: outside.appendingPathComponent("missing.png")
        )
        XCTAssertNil(
            IPadLocalImageResolver.resolveLocalURL(
                path: "dangling-target.png",
                noteURL: noteInDrafts,
                workspaceRoot: root
            )
        )

        // Internal symlink inside workspace must also be rejected (allowSymlinks: false).
        let internalSymlink = draftsDir.appendingPathComponent("internal-link.png")
        try FileManager.default.createSymbolicLink(at: internalSymlink, withDestinationURL: excerptURL)
        XCTAssertNil(
            IPadLocalImageResolver.resolveLocalURL(
                path: "internal-link.png",
                noteURL: noteInDrafts,
                workspaceRoot: root
            )
        )
    }

    func testLocalImageResolverSupportsCrossFolderRelativeAssetsAndScopesCacheByAssetsFolder() throws {
        let root = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }

        let papersAssets = root.appendingPathComponent("Archive/Papers/assets", isDirectory: true)
        let nestedNotes = root.appendingPathComponent("Notes/Reading", isDirectory: true)
        try FileManager.default.createDirectory(at: papersAssets, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: nestedNotes, withIntermediateDirectories: true)

        let png = makeTinyPNGData()
        let excerptURL = papersAssets.appendingPathComponent("Paper 1-p4-123.png")
        let looseImageURL = nestedNotes.appendingPathComponent("shared.png")
        let assetsSharedURL = papersAssets.appendingPathComponent("shared.png")
        try png.write(to: excerptURL)
        try png.write(to: looseImageURL)
        try png.write(to: assetsSharedURL)

        let noteInSubfolder = nestedNotes.appendingPathComponent("Study.md")
        try "# Study".write(to: noteInSubfolder, atomically: true, encoding: .utf8)

        // Cross-folder ../<folder>/assets/... with percent-encoded space resolves to Archive/Papers/assets/.
        let crossFolderResolved = IPadLocalImageResolver.resolveLocalURL(
            path: "../Papers/assets/Paper%201-p4-123.png",
            noteURL: noteInSubfolder,
            workspaceRoot: root
        )
        XCTAssertEqual(
            crossFolderResolved?.standardizedFileURL.resolvingSymlinksInPath().path,
            excerptURL.standardizedFileURL.resolvingSymlinksInPath().path
        )

        // Folder-prefixed <folder>/assets/... resolves even if nested under Archive/.
        let prefixedResolved = IPadLocalImageResolver.resolveLocalURL(
            path: "Papers/assets/Paper 1-p4-123.png",
            noteURL: noteInSubfolder,
            workspaceRoot: root
        )
        XCTAssertEqual(
            prefixedResolved?.standardizedFileURL.resolvingSymlinksInPath().path,
            excerptURL.standardizedFileURL.resolvingSymlinksInPath().path
        )

        // assets/ scope prefers assets/shared.png and does not collide with bare shared.png in cache.
        let bareResolved = IPadLocalImageResolver.resolveLocalURL(
            path: "shared.png",
            noteURL: noteInSubfolder,
            workspaceRoot: root
        )
        let assetsResolved = IPadLocalImageResolver.resolveLocalURL(
            path: "assets/shared.png",
            noteURL: noteInSubfolder,
            workspaceRoot: root
        )
        XCTAssertEqual(
            bareResolved?.standardizedFileURL.resolvingSymlinksInPath().path,
            looseImageURL.standardizedFileURL.resolvingSymlinksInPath().path
        )
        XCTAssertEqual(
            assetsResolved?.standardizedFileURL.resolvingSymlinksInPath().path,
            assetsSharedURL.standardizedFileURL.resolvingSymlinksInPath().path
        )
    }

    func testEditorialReaderPreparedContentPreservesImageBlocks() {
        let md = """
        # Reading Notes

        > [Paper · p.4](/Papers/Paper.pdf#page=4)

        ![excerpt](assets/Paper-p4-999.png)
        """
        let prepared = IPadEditorialMarkdownReader.PreparedContent.build(from: md)
        let hasImageBlock = prepared.items.contains { item in
            if case .block(let block) = item,
               case .image(let alt, let path) = block.kind {
                return alt == "excerpt" && path == "assets/Paper-p4-999.png"
            }
            return false
        }
        XCTAssertTrue(hasImageBlock)
    }

    func testBlockParserAndResolverSupportAngleBracketLeafnotesFragmentsAndDecodedCJKNames() async throws {
        let md = """
        ![Sketch](<./My%20Sketch.leafnote#page-2> "Optional Title")

        ![CJK](assets/%E5%9B%BE%201.png)
        """
        let blocks = IPadMarkdownBlockParser.parse(md, baseID: "angle-leafnote-test")
        XCTAssertEqual(blocks.count, 2)

        guard case .leafnoteEmbed(let target, let caption, let anchor) = blocks[0].kind else {
            return XCTFail("Expected .leafnoteEmbed for angle-bracketed Markdown .leafnote embed with title")
        }
        XCTAssertEqual(target, "./My%20Sketch.leafnote")
        XCTAssertEqual(caption, "Sketch")
        XCTAssertEqual(anchor, "page-2")

        guard case .image(let alt, let path) = blocks[1].kind else {
            return XCTFail("Expected .image for percent-encoded CJK image")
        }
        XCTAssertEqual(alt, "CJK")
        XCTAssertEqual(path, "assets/%E5%9B%BE%201.png")

        let root = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }
        let outside = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: outside) }

        let papersAssets = root.appendingPathComponent("Papers/assets", isDirectory: true)
        let notesDir = root.appendingPathComponent("Notes", isDirectory: true)
        let sketchURL = notesDir.appendingPathComponent("My Sketch.leafnote")
        let outsideSketchURL = outside.appendingPathComponent("Outside.leafnote")
        try FileManager.default.createDirectory(at: papersAssets, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: notesDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sketchURL, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outsideSketchURL, withIntermediateDirectories: true)

        let png = makeTinyPNGData()
        let cjkImage = papersAssets.appendingPathComponent("图 1.png")
        try png.write(to: cjkImage)
        let noteURL = notesDir.appendingPathComponent("Study.md")
        try md.write(to: noteURL, atomically: true, encoding: .utf8)

        // Angle brackets + #fragment + percent-encoded CJK all resolve cleanly inside workspace.
        let resolvedImage = IPadLocalImageResolver.resolveLocalURL(
            path: "<../Papers/assets/%E5%9B%BE%201.png#zoom>",
            noteURL: noteURL,
            workspaceRoot: root
        )
        XCTAssertEqual(
            resolvedImage?.standardizedFileURL.resolvingSymlinksInPath().path,
            cjkImage.standardizedFileURL.resolvingSymlinksInPath().path
        )
        XCTAssertEqual(
            IPadLocalImageResolver.remoteURL(from: "<https://example.com/chart.png>")?.absoluteString,
            "https://example.com/chart.png"
        )
        XCTAssertNil(
            IPadLocalImageResolver.resolveLocalURL(
                path: "<https://example.com/chart.png>",
                noteURL: noteURL,
                workspaceRoot: root
            )
        )
        XCTAssertEqual(
            LeafspanMarkdownAttachmentDestination.decodedDisplayFileName("assets/%E5%9B%BE%201.png"),
            "图 1.png"
        )
        XCTAssertEqual(
            LeafspanMarkdownAttachmentDestination.decodedDisplayFileName("<./My%20Sketch.leafnote#page-2>", strippingExtension: true),
            "My Sketch"
        )

        let coordinator = IPadWorkspaceCoordinator()
        coordinator.openWorkspaceForUITest(root)
        for _ in 0..<200 where coordinator.isLoadingWorkspace || coordinator.documents.isEmpty {
            try? await Task.sleep(for: .milliseconds(25))
        }
        let resolvedSketch = coordinator.resolveLeafnoteDocument(
            target: "<./My%20Sketch.leafnote#page-2>",
            relativeTo: noteURL
        )
        XCTAssertEqual(
            resolvedSketch?.url.standardizedFileURL.resolvingSymlinksInPath().path,
            sketchURL.standardizedFileURL.resolvingSymlinksInPath().path
        )
        XCTAssertNil(
            coordinator.resolveLeafnoteDocument(
                target: "../../\(outside.lastPathComponent)/Outside.leafnote",
                relativeTo: noteURL
            )
        )
    }
}
