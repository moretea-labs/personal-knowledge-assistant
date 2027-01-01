import LeafspanShared
import PDFKit
import SwiftUI
import XCTest
@testable import Leafspan

@MainActor
final class LeafspanIPadEditorialReaderTests: XCTestCase {
    private func extractLinks(from attributed: AttributedString) -> [(text: String, url: URL)] {
        attributed.runs.compactMap { run in
            guard let url = run.link else { return nil }
            let text = String(attributed[run.range].characters)
            return (text, url)
        }
    }

    func testEditorialReaderExpandsWikiLinksWithFragmentsToClickableLinks() throws {
        let line = "See [[Study Guide.pdf#page=12]], [[Books/Guide.pdf#page=5|Page 5]], [[Sketch.leafnote#page-2]], and [[Design Doc#Sync]]."
        let attributed = IPadEditorialMarkdownReader.buildInlineAttributed(line)
        let links = extractLinks(from: attributed)

        XCTAssertEqual(links.count, 4)

        XCTAssertEqual(links[0].text, "Study Guide.pdf#page=12")
        XCTAssertEqual(links[0].url.scheme, LeafspanWikiLinkCodec.scheme)
        let decoded0 = try XCTUnwrap(LeafspanWikiLinkCodec.decodeTarget(from: links[0].url))
        XCTAssertEqual(decoded0.target, "Study Guide.pdf")
        XCTAssertEqual(decoded0.fragment, "page=12")

        XCTAssertEqual(links[1].text, "Page 5")
        let decoded1 = try XCTUnwrap(LeafspanWikiLinkCodec.decodeTarget(from: links[1].url))
        XCTAssertEqual(decoded1.target, "Books/Guide.pdf")
        XCTAssertEqual(decoded1.fragment, "page=5")

        XCTAssertEqual(links[2].text, "Sketch.leafnote#page-2")
        let decoded2 = try XCTUnwrap(LeafspanWikiLinkCodec.decodeTarget(from: links[2].url))
        XCTAssertEqual(decoded2.target, "Sketch.leafnote")
        XCTAssertEqual(decoded2.fragment, "page-2")

        XCTAssertEqual(links[3].text, "Design Doc#Sync")
        let decoded3 = try XCTUnwrap(LeafspanWikiLinkCodec.decodeTarget(from: links[3].url))
        XCTAssertEqual(decoded3.target, "Design Doc")
        XCTAssertEqual(decoded3.fragment, "Sync")
    }

    func testEditorialReaderProtectsInlineCodeHandlesInlineEmbedsAndEscapesAliases() throws {
        let line = #"Use `[[Code Example]]` or `` `[[Nested]]` ``, compare ![[Inline Sketch.leafnote#page-2|Sketch p2]], escaped \[[Literal]], and [[Spec|Section [2]]]."#
        let attributed = IPadEditorialMarkdownReader.buildInlineAttributed(line)
        let rendered = String(attributed.characters)
        let links = extractLinks(from: attributed)

        XCTAssertTrue(rendered.contains("[[Code Example]]"))
        XCTAssertTrue(rendered.contains("`[[Nested]]`"))
        XCTAssertTrue(rendered.contains("[[Literal]]"))
        XCTAssertFalse(rendered.contains("leafspan-wikilink://Code"))
        XCTAssertFalse(rendered.contains("!["))

        XCTAssertEqual(links.count, 2)
        XCTAssertEqual(links[0].text, "Sketch p2")
        let decodedSketch = try XCTUnwrap(LeafspanWikiLinkCodec.decodeTarget(from: links[0].url))
        XCTAssertEqual(decodedSketch.target, "Inline Sketch.leafnote")
        XCTAssertEqual(decodedSketch.fragment, "page-2")

        XCTAssertEqual(links[1].text, "Section [2]")
        let decodedSpec = try XCTUnwrap(LeafspanWikiLinkCodec.decodeTarget(from: links[1].url))
        XCTAssertEqual(decodedSpec.target, "Spec")
    }

    func testMarkdownBlockParserHandlesUnderscoreRuleAndWikiLinkAliasesInTables() throws {
        let markdown = """
        First paragraph
        ___
        Second paragraph

        | Reference | Formula `a\\|b` |
        | --- | --- |
        | [[Project Plan#Milestones|Plan Milestones]] | **Verified** |
        """

        let prepared = IPadEditorialMarkdownReader.PreparedContent.build(from: markdown)
        XCTAssertEqual(prepared.items.count, 4)

        guard case .block(let p1) = prepared.items[0],
              case .paragraph(let p1Text) = p1.kind else {
            return XCTFail("Expected first paragraph block")
        }
        XCTAssertEqual(p1Text, "First paragraph")

        guard case .block(let hr) = prepared.items[1],
              case .thematicBreak = hr.kind else {
            return XCTFail("Expected thematicBreak for ___")
        }

        guard case .block(let p2) = prepared.items[2],
              case .paragraph(let p2Text) = p2.kind else {
            return XCTFail("Expected second paragraph block")
        }
        XCTAssertEqual(p2Text, "Second paragraph")

        guard case .block(let tbl) = prepared.items[3],
              case .table(let headers, let rows) = tbl.kind else {
            return XCTFail("Expected table block")
        }
        XCTAssertEqual(headers, ["Reference", "Formula `a|b`"])
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0], ["[[Project Plan#Milestones|Plan Milestones]]", "**Verified**"])

        let cellAttributed = IPadEditorialMarkdownReader.buildInlineAttributed(rows[0][0])
        let cellLinks = extractLinks(from: cellAttributed)
        XCTAssertEqual(cellLinks.count, 1)
        XCTAssertEqual(cellLinks[0].text, "Plan Milestones")
        let decoded = try XCTUnwrap(LeafspanWikiLinkCodec.decodeTarget(from: cellLinks[0].url))
        XCTAssertEqual(decoded.target, "Project Plan")
        XCTAssertEqual(decoded.fragment, "Milestones")
    }

    func testSplitViewTransitionsPreserveLivePreviewPreferenceAndClassicParity() {
        XCTAssertEqual(
            IPadMarkdownSplitTransition.toggledSplitMode(currentMode: .edit, isLivePreviewEngine: true),
            .split
        )
        XCTAssertEqual(
            IPadMarkdownSplitTransition.resolvedMode(requested: .split, isLivePreviewEngine: true),
            .split
        )
        XCTAssertFalse(
            IPadMarkdownSplitTransition.usesLivePreviewEditor(mode: .split, isLivePreviewEngine: true)
        )
        XCTAssertTrue(
            IPadMarkdownSplitTransition.usesLivePreviewEditor(mode: .edit, isLivePreviewEngine: true)
        )
        XCTAssertEqual(
            IPadMarkdownSplitTransition.toggledSplitMode(currentMode: .split, isLivePreviewEngine: true),
            .edit
        )
        XCTAssertEqual(
            IPadMarkdownSplitTransition.resolvedMode(requested: .read, isLivePreviewEngine: true),
            .edit
        )
        XCTAssertEqual(
            IPadMarkdownSplitTransition.resolvedModeAfterOutlineSelection(currentMode: .split, isLivePreviewEngine: true),
            .split
        )

        // Classic Source parity
        XCTAssertEqual(
            IPadMarkdownSplitTransition.toggledSplitMode(currentMode: .read, isLivePreviewEngine: false),
            .split
        )
        XCTAssertEqual(
            IPadMarkdownSplitTransition.toggledSplitMode(currentMode: .split, isLivePreviewEngine: false),
            .read
        )
        XCTAssertEqual(
            IPadMarkdownSplitTransition.resolvedMode(requested: .read, isLivePreviewEngine: false),
            .read
        )
        XCTAssertEqual(
            IPadMarkdownSplitTransition.resolvedModeAfterOutlineSelection(currentMode: .edit, isLivePreviewEngine: false),
            .read
        )
        XCTAssertEqual(
            IPadMarkdownSplitTransition.resolvedModeAfterOutlineSelection(currentMode: .split, isLivePreviewEngine: false),
            .split
        )
    }

    func testExpandedRichBlockPresentsInBothReadAndSplitModesAndResetsAcrossModes() {
        let block = IPadExpandedRichBlock(kind: .mermaid, source: "graph TD\nA-->B")

        XCTAssertTrue(IPadMarkdownSplitTransition.shouldPresentExpandedRichBlock(block, mode: .read))
        XCTAssertTrue(IPadMarkdownSplitTransition.shouldPresentExpandedRichBlock(block, mode: .split))
        XCTAssertFalse(IPadMarkdownSplitTransition.shouldPresentExpandedRichBlock(block, mode: .edit))
        XCTAssertFalse(IPadMarkdownSplitTransition.shouldPresentExpandedRichBlock(block, mode: .mindMap))
        XCTAssertFalse(IPadMarkdownSplitTransition.shouldPresentExpandedRichBlock(nil, mode: .read))
        XCTAssertFalse(IPadMarkdownSplitTransition.shouldPresentExpandedRichBlock(nil, mode: .split))
    }

    func testDocumentInfoLoadsHandwrittenManifestAndLegacyPackagesAndResolvesSymlinkPaths() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-docinfo-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let page1 = LeafspanInkPageID(rawValue: "page-1")
        let page2 = LeafspanInkPageID(rawValue: "page-2")
        let pagedURL = tempRoot.appendingPathComponent("Paged.leafnote", isDirectory: true)
        let pagedDescriptor = LeafspanInkDocumentDescriptor(
            canvasMode: .paged,
            paperPreset: .a4,
            orientation: .portrait,
            pages: [
                LeafspanInkPageDescriptor(id: page1, coordinateSpace: .init(canvasSize: LeafspanInkPaperPreset.a4.canvasSize())),
                LeafspanInkPageDescriptor(id: page2, coordinateSpace: .init(canvasSize: LeafspanInkPaperPreset.a4.canvasSize())),
            ],
            layers: [
                LeafspanInkLayerDescriptor(id: LeafspanInkLayerID(rawValue: "layer-1"), pageID: page1),
            ],
            nodes: [
                LeafspanCanvasNode(pageID: page1, title: "Concept", x: 100, y: 120),
                LeafspanCanvasNode(pageID: page2, title: "Summary", x: 200, y: 160),
            ],
            recognizedTextByPage: [page1.rawValue: "Handwritten note OCR"]
        )
        let store = LeafspanInkPackageStore(rootURL: pagedURL)
        try await store.saveDocument(pagedDescriptor)
        try await store.savePayload(Data("ink".utf8), for: pagedDescriptor.layers[0])

        let pagedMeta = await IPadDocumentInfoMetadataLoader.loadMetadata(for: pagedURL, kind: .handwritten)
        XCTAssertEqual(pagedMeta.metrics.map(\.0), [
            String(localized: "Pages"),
            String(localized: "Shapes"),
            String(localized: "Handwriting OCR"),
        ])
        XCTAssertEqual(pagedMeta.metrics.map(\.1), [
            "2",
            "2",
            String(localized: "Indexed"),
        ])

        let infiniteURL = tempRoot.appendingPathComponent("Board.leafnote", isDirectory: true)
        let infiniteDescriptor = LeafspanInkDocumentDescriptor(
            canvasMode: .infinite,
            paperPreset: .infinite,
            orientation: .landscape,
            pages: [
                LeafspanInkPageDescriptor(id: page1, coordinateSpace: .init(canvasSize: LeafspanInkPaperPreset.infinite.canvasSize())),
            ],
            layers: [
                LeafspanInkLayerDescriptor(id: LeafspanInkLayerID(rawValue: "layer-1"), pageID: page1),
            ],
            nodes: [
                LeafspanCanvasNode(pageID: page1, title: "Node", x: 50, y: 50),
            ],
            recognizedTextByPage: [page1.rawValue: "   "]
        )
        try await LeafspanInkPackageStore(rootURL: infiniteURL).saveDocument(infiniteDescriptor)

        let infiniteMeta = await IPadDocumentInfoMetadataLoader.loadMetadata(for: infiniteURL, kind: .handwritten)
        XCTAssertEqual(infiniteMeta.metrics.map(\.0), [
            String(localized: "Canvas"),
            String(localized: "Shapes"),
        ])
        XCTAssertEqual(infiniteMeta.metrics.map(\.1), [
            String(localized: "Infinite Canvas"),
            "1",
        ])

        let legacyURL = tempRoot.appendingPathComponent("Legacy.leafnote", isDirectory: true)
        try FileManager.default.createDirectory(at: legacyURL, withIntermediateDirectories: true)
        let legacyData = try JSONEncoder().encode(pagedDescriptor)
        try legacyData.write(to: legacyURL.appendingPathComponent("document.json"), options: .atomic)

        let legacyMeta = await IPadDocumentInfoMetadataLoader.loadMetadata(for: legacyURL, kind: .handwritten)
        XCTAssertEqual(legacyMeta.metrics.map(\.0), [
            String(localized: "Pages"),
            String(localized: "Shapes"),
            String(localized: "Handwriting OCR"),
        ])

        let folderURL = tempRoot.appendingPathComponent("Subfolder", isDirectory: true)
        try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        let nestedURL = folderURL.appendingPathComponent("Paged.leafnote", isDirectory: true)
        let canonicalRoot = tempRoot.resolvingSymlinksInPath()
        XCTAssertEqual(
            IPadDocumentInfoMetadataLoader.relativePath(of: nestedURL, in: canonicalRoot),
            "Subfolder/Paged.leafnote"
        )
    }

    func testCoordinatedMarkdownLoadAndSavePreservesUTF8BOMUTF16AndCRLF() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafspanIPadEncoding-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        // 1. UTF-8 BOM + CRLF round-trip through IPadMarkdownSaveCoordinator
        let bomURL = tempRoot.appendingPathComponent("BomCRLF.md")
        let bomInitial = LeafspanTextEncodingPolicy.encode(
            "# Title\nFirst line\n",
            preservingLineEnding: .crlf,
            encoding: .utf8BOM
        )
        try bomInitial.write(to: bomURL)

        var bomState = try IPadCoordinatedFileReader.loadMarkdown(from: bomURL)
        XCTAssertEqual(bomState.textEncoding, .utf8BOM)
        XCTAssertEqual(bomState.lineEnding, .crlf)
        XCTAssertEqual(bomState.draft, "# Title\nFirst line\n")
        XCTAssertFalse(bomState.isDirty)

        bomState.updateDraft("# Title\nFirst line\nSecond line\n")
        IPadMarkdownSaveCoordinator.shared.enqueueSave(bomState, for: bomURL)
        await IPadMarkdownSaveCoordinator.shared.waitForPendingSaves(at: bomURL)

        let bomSaved = try Data(contentsOf: bomURL)
        XCTAssertTrue(bomSaved.starts(with: [0xEF, 0xBB, 0xBF]))
        XCTAssertEqual(
            String(data: Data(bomSaved.dropFirst(3)), encoding: .utf8),
            "# Title\r\nFirst line\r\nSecond line\r\n"
        )

        // 2. UTF-16LE + CRLF with CJK round-trip
        let utf16LEURL = tempRoot.appendingPathComponent("UTF16LE.md")
        let leInitial = LeafspanTextEncodingPolicy.encode(
            "# 笔记\nAlpha\n",
            preservingLineEnding: .crlf,
            encoding: .utf16LittleEndian
        )
        try leInitial.write(to: utf16LEURL)

        var leState = try IPadCoordinatedFileReader.loadMarkdown(from: utf16LEURL)
        XCTAssertEqual(leState.textEncoding, .utf16LittleEndian)
        XCTAssertEqual(leState.lineEnding, .crlf)
        XCTAssertEqual(leState.draft, "# 笔记\nAlpha\n")

        leState.updateDraft("# 笔记\nAlpha\nBeta\n")
        IPadMarkdownSaveCoordinator.shared.enqueueSave(leState, for: utf16LEURL)
        await IPadMarkdownSaveCoordinator.shared.waitForPendingSaves(at: utf16LEURL)

        let leSaved = try Data(contentsOf: utf16LEURL)
        XCTAssertTrue(leSaved.starts(with: [0xFF, 0xFE]))
        XCTAssertEqual(LeafspanTextEncodingPolicy.decode(leSaved), .success(
            LeafspanDecodedText(
                textNormalizedLF: "# 笔记\nAlpha\nBeta\n",
                encoding: .utf16LittleEndian,
                originalLineEnding: .crlf
            )
        ))

        // 3. UTF-16BE + CRLF round-trip
        let utf16BEURL = tempRoot.appendingPathComponent("UTF16BE.md")
        let beInitial = LeafspanTextEncodingPolicy.encode(
            "# 标题\nLine 1\n",
            preservingLineEnding: .crlf,
            encoding: .utf16BigEndian
        )
        try beInitial.write(to: utf16BEURL)

        var beState = try IPadCoordinatedFileReader.loadMarkdown(from: utf16BEURL)
        XCTAssertEqual(beState.textEncoding, .utf16BigEndian)
        XCTAssertEqual(beState.lineEnding, .crlf)
        beState.updateDraft("# 标题\nLine 1\nLine 2\n")
        _ = try LeafspanMarkdownFileIO.save(beState, to: utf16BEURL)

        let beSaved = try Data(contentsOf: utf16BEURL)
        XCTAssertTrue(beSaved.starts(with: [0xFE, 0xFF]))
        XCTAssertEqual(LeafspanTextEncodingPolicy.decode(beSaved), .success(
            LeafspanDecodedText(
                textNormalizedLF: "# 标题\nLine 1\nLine 2\n",
                encoding: .utf16BigEndian,
                originalLineEnding: .crlf
            )
        ))

        // 4. Binary file rejected & GB18030 CRLF fallback preserved
        let binaryURL = tempRoot.appendingPathComponent("Binary.md")
        try Data([0x89, 0x50, 0x4E, 0x47, 0x00, 0x01, 0x02]).write(to: binaryURL)
        XCTAssertThrowsError(try IPadCoordinatedFileReader.loadMarkdown(from: binaryURL)) { error in
            XCTAssertEqual(error as? LeafspanTextEncodingError, .binaryDataDetected)
        }

        let gbURL = tempRoot.appendingPathComponent("LegacyGB.md")
        let gbEncoding = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
            )
        )
        let gbData = try XCTUnwrap("# 中文\r\n内容\r\n".data(using: gbEncoding))
        try gbData.write(to: gbURL)
        let gbState = try IPadCoordinatedFileReader.loadMarkdown(from: gbURL)
        XCTAssertEqual(gbState.draft, "# 中文\n内容\n")
        XCTAssertEqual(gbState.lineEnding, .crlf)
        XCTAssertEqual(gbState.textEncoding, .utf8)
    }

    func testExternalMindMapImportLoaderEnforcesSymlinkBoundsEvictedPlaceholderAndDestinationSafety() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("LeafspanExtMap-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        // 1. Valid OPML loads cleanly
        let opmlURL = tempRoot.appendingPathComponent("Roadmap.opml")
        let opmlXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <opml version="2.0">
          <head><title>Roadmap</title></head>
          <body>
            <outline text="Roadmap">
              <outline text="Phase 1" />
              <outline text="Phase 2" />
            </outline>
          </body>
        </opml>
        """
        try Data(opmlXML.utf8).write(to: opmlURL)
        let loaded = try IPadExternalMindMapImportLoader.loadMarkdown(from: opmlURL)
        XCTAssertEqual(loaded, "# Roadmap\n- Phase 1\n- Phase 2\n")

        // 2. Symlinked OPML is rejected without reading target
        let symlinkURL = tempRoot.appendingPathComponent("Linked.opml")
        try fm.createSymbolicLink(at: symlinkURL, withDestinationURL: opmlURL)
        XCTAssertThrowsError(try IPadExternalMindMapImportLoader.loadMarkdown(from: symlinkURL))

        // 3. Evicted .icloud placeholder rejects without silently swallowing startDownloadingUbiquitousItem errors
        let evictedURL = tempRoot.appendingPathComponent("CloudMap.xmind")
        let hiddenStub = tempRoot.appendingPathComponent(".CloudMap.xmind.icloud")
        try Data("stub".utf8).write(to: hiddenStub)
        XCTAssertThrowsError(try IPadExternalMindMapImportLoader.loadMarkdown(from: evictedURL)) { error in
            guard let loadError = error as? IPadExternalMindMapImportLoader.LoadError else {
                return XCTFail("Expected IPadExternalMindMapImportLoader.LoadError, got \(error)")
            }
            switch loadError {
            case .cloudPlaceholderNotDownloaded:
                break
            case .cloudDownloadFailed(let detail):
                XCTAssertFalse(detail.isEmpty)
            case .unsupported:
                XCTFail("Unexpected unsupported error for evicted .xmind placeholder")
            }
        }

        // 4. Destination chooser skips existing files and broken symlinks
        let brokenMD = tempRoot.appendingPathComponent("Roadmap.md")
        try fm.createSymbolicLink(atPath: brokenMD.path, withDestinationPath: tempRoot.appendingPathComponent("Missing.md").path)
        let firstAvailable = IPadExternalMindMapImportLoader.availableMarkdownDestination(nextTo: opmlURL)
        XCTAssertEqual(firstAvailable.lastPathComponent, "Roadmap Imported.md")
        try Data("# Existing".utf8).write(to: firstAvailable)
        let secondAvailable = IPadExternalMindMapImportLoader.availableMarkdownDestination(nextTo: opmlURL)
        XCTAssertEqual(secondAvailable.lastPathComponent, "Roadmap Imported 2.md")
    }

    func testExternalMindMapImportPreservesEmbeddedXMindImagesRollsBackOnCollisionAndCachesPreviewDrafts() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("LeafspanExtMapImages-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let png = try XCTUnwrap(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR4nGNgYAAAAAMAASsJTYQAAAAASUVORK5CYII="
        ))
        let json = #"""
        [{
          "rootTopic":{
            "id":"root",
            "title":"Topic",
            "image":{"src":"xap:resources/fig.png"},
            "children":{"attached":[{"id":"c1","title":"Branch"}]}
          }
        }]
        """#
        let xmindURL = tempRoot.appendingPathComponent("Visual.xmind")
        try makeStoredZip(entries: [
            ("content.json", Data(json.utf8)),
            ("resources/fig.png", png)
        ]).write(to: xmindURL)

        let loaded = try IPadExternalMindMapImportLoader.loadDocument(from: xmindURL)
        XCTAssertEqual(loaded.images.count, 1)
        let image = try XCTUnwrap(loaded.images.first)
        XCTAssertTrue(loaded.markdown.contains("![XMind image](\(image.marker))"))

        // 1. Preview draft cache preserves uncommitted edits across navigation and clears on discard/import
        IPadExternalMindMapImportDraftCache.shared.save(
            markdown: loaded.markdown + "- Added Note\n",
            baselineMarkdown: loaded.markdown,
            images: loaded.images,
            for: xmindURL
        )
        let cached = try XCTUnwrap(IPadExternalMindMapImportDraftCache.shared.draft(for: xmindURL))
        XCTAssertTrue(cached.markdown.contains("- Added Note\n"))

        let destination = IPadExternalMindMapImportLoader.availableMarkdownDestination(nextTo: xmindURL)
        try IPadExternalMindMapImportLoader.importMarkdownToWorkspace(
            markdown: cached.markdown,
            images: loaded.images,
            destination: destination,
            workspaceRoot: tempRoot
        )
        IPadExternalMindMapImportDraftCache.shared.clear(for: xmindURL)
        XCTAssertNil(IPadExternalMindMapImportDraftCache.shared.draft(for: xmindURL))

        let savedMarkdown = try String(contentsOf: destination, encoding: .utf8)
        XCTAssertFalse(savedMarkdown.contains(image.marker))
        XCTAssertTrue(savedMarkdown.contains("![XMind image](attachments/xmind-image-1.png)"))
        XCTAssertTrue(savedMarkdown.contains("- Added Note\n"))
        XCTAssertEqual(
            try Data(contentsOf: tempRoot.appendingPathComponent("attachments/xmind-image-1.png")),
            png
        )

        // 2. Collision rolls back newly created attachments cleanly
        let collisionDest = destination
        let distinctImage = LeafspanImportedXMindImage(
            marker: "__LEAFSPAN_XMIND_IMAGE_ROLLBACK__",
            stem: "rollback-img",
            pngData: Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        )
        XCTAssertThrowsError(
            try IPadExternalMindMapImportLoader.importMarkdownToWorkspace(
                markdown: "# Collision\n![XMind image](\(distinctImage.marker))\n",
                images: [distinctImage],
                destination: collisionDest,
                workspaceRoot: tempRoot
            )
        )
        XCTAssertFalse(fm.fileExists(atPath: tempRoot.appendingPathComponent("attachments/rollback-img.png").path))
    }

    @MainActor
    func testExternalMindNodeImportPreservesEmbeddedPNGAndRollsBackPDFOnCollision() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent(
            "LeafspanIPadMindNodeImport-\(UUID().uuidString)",
            isDirectory: true
        )
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let png = Data([137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82])
        let plist: [String: Any] = [
            "version": 9,
            "canvas": [
                "mindMaps": [[
                    "mainNode": [
                        "title": ["text": "<p>MindNode Visual</p>"],
                        "attachment": ["fileName": "hero.png"],
                        "subnodes": [[
                            "title": ["text": "<p>Child</p>"]
                        ]]
                    ]
                ]]
            ]
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
        let mindNodeURL = tempRoot.appendingPathComponent("Deck.mindnode", isDirectory: true)
        let resourcesURL = mindNodeURL.appendingPathComponent("resources", isDirectory: true)
        try fm.createDirectory(at: resourcesURL, withIntermediateDirectories: true)
        try plistData.write(to: mindNodeURL.appendingPathComponent("contents.xml"))
        try png.write(to: resourcesURL.appendingPathComponent("hero.png"))

        let loaded = try IPadExternalMindMapImportLoader.loadDocument(from: mindNodeURL)
        XCTAssertEqual(loaded.images.count, 1)
        XCTAssertTrue(loaded.pdfs.isEmpty)
        let image = try XCTUnwrap(loaded.images.first)
        XCTAssertTrue(loaded.markdown.contains("![MindNode image](\(image.marker))"))

        let destination = IPadExternalMindMapImportLoader.availableMarkdownDestination(nextTo: mindNodeURL)
        try IPadExternalMindMapImportLoader.importMarkdownToWorkspace(
            markdown: loaded.markdown,
            images: loaded.images,
            pdfs: loaded.pdfs,
            destination: destination,
            workspaceRoot: tempRoot
        )

        let savedMarkdown = try String(contentsOf: destination, encoding: .utf8)
        XCTAssertFalse(savedMarkdown.contains(image.marker))
        XCTAssertTrue(savedMarkdown.contains("![MindNode image](attachments/mindnode-hero.png)"))
        XCTAssertEqual(
            try Data(contentsOf: tempRoot.appendingPathComponent("attachments/mindnode-hero.png")),
            png
        )

        // Collision rolls back newly created PDF attachments cleanly.
        let rollbackPDF = LeafspanImportedMindNodePDF(
            marker: "__LEAFSPAN_MINDNODE_PDF_ROLLBACK__",
            stem: "rollback-doc",
            pdfData: Data("%PDF-1.4\n%%EOF\n".utf8)
        )
        XCTAssertThrowsError(
            try IPadExternalMindMapImportLoader.importMarkdownToWorkspace(
                markdown: "# Collision\n[PDF attachment](\(rollbackPDF.marker))\n",
                images: [],
                pdfs: [rollbackPDF],
                destination: destination,
                workspaceRoot: tempRoot
            )
        )
        XCTAssertFalse(fm.fileExists(atPath: tempRoot.appendingPathComponent("attachments/rollback-doc.pdf").path))
    }

    private func makeStoredZip(entries: [(name: String, data: Data)]) -> Data {
        func appendU16(_ value: UInt16, to data: inout Data) {
            var v = value.littleEndian
            data.append(Data(bytes: &v, count: 2))
        }
        func appendU32(_ value: UInt32, to data: inout Data) {
            var v = value.littleEndian
            data.append(Data(bytes: &v, count: 4))
        }
        func crc32(_ bytes: Data) -> UInt32 {
            var table = [UInt32](repeating: 0, count: 256)
            for i in 0..<256 {
                var c = UInt32(i)
                for _ in 0..<8 {
                    c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1)
                }
                table[i] = c
            }
            var crc: UInt32 = 0xFFFFFFFF
            for b in bytes {
                crc = table[Int((crc ^ UInt32(b)) & 0xFF)] ^ (crc >> 8)
            }
            return crc ^ 0xFFFFFFFF
        }
        var archive = Data()
        var central = Data()
        for entry in entries {
            let nameData = Data(entry.name.utf8)
            let checksum = crc32(entry.data)
            let localOffset = UInt32(archive.count)
            appendU32(0x04034b50, to: &archive)
            appendU16(20, to: &archive)
            appendU16(0x0800, to: &archive)
            appendU16(0, to: &archive)
            appendU16(0, to: &archive)
            appendU16(0, to: &archive)
            appendU32(checksum, to: &archive)
            appendU32(UInt32(entry.data.count), to: &archive)
            appendU32(UInt32(entry.data.count), to: &archive)
            appendU16(UInt16(nameData.count), to: &archive)
            appendU16(0, to: &archive)
            archive.append(nameData)
            archive.append(entry.data)

            appendU32(0x02014b50, to: &central)
            appendU16(20, to: &central)
            appendU16(20, to: &central)
            appendU16(0x0800, to: &central)
            appendU16(0, to: &central)
            appendU16(0, to: &central)
            appendU16(0, to: &central)
            appendU32(checksum, to: &central)
            appendU32(UInt32(entry.data.count), to: &central)
            appendU32(UInt32(entry.data.count), to: &central)
            appendU16(UInt16(nameData.count), to: &central)
            appendU16(0, to: &central)
            appendU16(0, to: &central)
            appendU16(0, to: &central)
            appendU16(0, to: &central)
            appendU32(0, to: &central)
            appendU32(localOffset, to: &central)
            central.append(nameData)
        }
        let centralOffset = UInt32(archive.count)
        archive.append(central)
        appendU32(0x06054b50, to: &archive)
        appendU16(0, to: &archive)
        appendU16(0, to: &archive)
        appendU16(UInt16(entries.count), to: &archive)
        appendU16(UInt16(entries.count), to: &archive)
        appendU32(UInt32(central.count), to: &archive)
        appendU32(centralOffset, to: &archive)
        appendU16(0, to: &archive)
        return archive
    }

    func testDocumentInfoRejectsSymlinksEvictedPlaceholdersAndEmptyPDFs() async throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("LeafspanDocInfoGuard-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        // 1. UTF-16LE Markdown note returns word & reading time metrics
        let utf16Note = tempRoot.appendingPathComponent("Study.md")
        let utf16Data = try XCTUnwrap("Hello Leafspan world\n笔记记录".data(using: .utf16LittleEndian))
        var bomAndBody = Data([0xFF, 0xFE])
        bomAndBody.append(utf16Data)
        try bomAndBody.write(to: utf16Note)
        let mdMeta = await IPadDocumentInfoMetadataLoader.loadMetadata(for: utf16Note, kind: .markdown)
        XCTAssertNotEqual(mdMeta.size, "—")
        XCTAssertEqual(mdMeta.metrics.map(\.0), [
            String(localized: "Words"),
            String(localized: "Reading Time"),
        ])
        XCTAssertEqual(mdMeta.metrics.first?.1, "7")

        // 2. Valid 2-page PDF returns Pages: 2; corrupt/empty PDF omits Pages metric
        let pdfURL = tempRoot.appendingPathComponent("Paper.pdf")
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 200, height: 200))
        let pdfBytes = renderer.pdfData { ctx in
            ctx.beginPage()
            ctx.beginPage()
        }
        try pdfBytes.write(to: pdfURL)
        let pdfMeta = await IPadDocumentInfoMetadataLoader.loadMetadata(for: pdfURL, kind: .pdf)
        XCTAssertEqual(pdfMeta.metrics.map(\.0), [String(localized: "Pages")])
        XCTAssertEqual(pdfMeta.metrics.map(\.1), ["2"])

        let corruptPDF = tempRoot.appendingPathComponent("Empty.pdf")
        try Data("not a pdf".utf8).write(to: corruptPDF)
        let corruptMeta = await IPadDocumentInfoMetadataLoader.loadMetadata(for: corruptPDF, kind: .pdf)
        XCTAssertTrue(corruptMeta.metrics.isEmpty)

        // 3. Symlinked Markdown, PDF, and .leafnote packages are rejected
        let linkedMD = tempRoot.appendingPathComponent("Linked.md")
        try fm.createSymbolicLink(at: linkedMD, withDestinationURL: utf16Note)
        let linkedMDMeta = await IPadDocumentInfoMetadataLoader.loadMetadata(for: linkedMD, kind: .markdown)
        XCTAssertEqual(linkedMDMeta.size, "—")
        XCTAssertEqual(linkedMDMeta.modified, "—")
        XCTAssertTrue(linkedMDMeta.metrics.isEmpty)

        let linkedPDF = tempRoot.appendingPathComponent("Linked.pdf")
        try fm.createSymbolicLink(at: linkedPDF, withDestinationURL: pdfURL)
        let linkedPDFMeta = await IPadDocumentInfoMetadataLoader.loadMetadata(for: linkedPDF, kind: .pdf)
        XCTAssertEqual(linkedPDFMeta.size, "—")
        XCTAssertEqual(linkedPDFMeta.modified, "—")
        XCTAssertTrue(linkedPDFMeta.metrics.isEmpty)

        // 4. Evicted .icloud placeholders return "—" size and empty metrics without downloading
        let evictedMD = tempRoot.appendingPathComponent("Evicted.md")
        try Data("stub".utf8).write(to: tempRoot.appendingPathComponent(".Evicted.md.icloud"))
        let evictedMDMeta = await IPadDocumentInfoMetadataLoader.loadMetadata(for: evictedMD, kind: .markdown)
        XCTAssertEqual(evictedMDMeta.size, "—")
        XCTAssertTrue(evictedMDMeta.metrics.isEmpty)

        let evictedPDF = tempRoot.appendingPathComponent("Evicted.pdf")
        try Data("stub".utf8).write(to: tempRoot.appendingPathComponent(".Evicted.pdf.icloud"))
        let evictedPDFMeta = await IPadDocumentInfoMetadataLoader.loadMetadata(for: evictedPDF, kind: .pdf)
        XCTAssertEqual(evictedPDFMeta.size, "—")
        XCTAssertTrue(evictedPDFMeta.metrics.isEmpty)

        // 5. .leafnote bundle skips symlinked internal files in byte size and rejects symlinked legacy document.json
        let externalBlob = tempRoot.appendingPathComponent("External1MB.bin")
        try Data(repeating: 0x41, count: 120_000).write(to: externalBlob)

        let legacyPayload = LeafspanInkDocumentDescriptor(
            canvasMode: .paged,
            paperPreset: .a4,
            orientation: .portrait,
            pages: [LeafspanInkPageDescriptor(id: LeafspanInkPageID(rawValue: "p1"), coordinateSpace: .init(canvasSize: LeafspanInkPaperPreset.a4.canvasSize()))],
            layers: [],
            nodes: []
        )
        let outsideDescriptor = tempRoot.appendingPathComponent("outside.json")
        try JSONEncoder().encode(legacyPayload).write(to: outsideDescriptor)

        let bundleURL = tempRoot.appendingPathComponent("Guarded.leafnote", isDirectory: true)
        try fm.createDirectory(at: bundleURL, withIntermediateDirectories: true)
        try Data("ink".utf8).write(to: bundleURL.appendingPathComponent("small.bin"))
        try fm.createSymbolicLink(at: bundleURL.appendingPathComponent("linked-blob.bin"), withDestinationURL: externalBlob)
        try fm.createSymbolicLink(at: bundleURL.appendingPathComponent("document.json"), withDestinationURL: outsideDescriptor)

        let bundleMeta = await IPadDocumentInfoMetadataLoader.loadMetadata(for: bundleURL, kind: .handwritten)
        XCTAssertTrue(bundleMeta.metrics.isEmpty, "Symlinked legacy document.json must not load")
        XCTAssertFalse(bundleMeta.size.contains("120"), "Bundle size must exclude symlinked external files (got \(bundleMeta.size))")

        let linkedBundle = tempRoot.appendingPathComponent("LinkedBundle.leafnote")
        try fm.createSymbolicLink(at: linkedBundle, withDestinationURL: bundleURL)
        let linkedBundleMeta = await IPadDocumentInfoMetadataLoader.loadMetadata(for: linkedBundle, kind: .handwritten)
        XCTAssertEqual(linkedBundleMeta.size, "—")
        XCTAssertEqual(linkedBundleMeta.modified, "—")
        XCTAssertTrue(linkedBundleMeta.metrics.isEmpty)
    }

    func testLivePreviewLeafnoteEmbedActionsOpenAndSplitWithPageAnchor() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("LeafspanLiveLeafnote-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let noteURL = tempRoot.appendingPathComponent("Study Note.md")
        let markdown = "# Study Note\n\n![[Architecture Sketch.leafnote#page-3]]\n"
        try Data(markdown.utf8).write(to: noteURL)

        let sketchURL = tempRoot.appendingPathComponent("Architecture Sketch.leafnote", isDirectory: true)
        try fm.createDirectory(at: sketchURL, withIntermediateDirectories: true)

        let parsed = LeafspanLiveMarkdownEngine.parse(markdown)
        guard case .leafnoteEmbed(let path, let pageIndex, _)? = parsed.richBlocks.first?.kind else {
            return XCTFail("Expected .leafnoteEmbed rich block for embedded sketch")
        }
        XCTAssertEqual(path, "Architecture Sketch.leafnote")
        XCTAssertEqual(pageIndex, 2)

        let workspace = IPadWorkspaceCoordinator()
        workspace.openWorkspaceForUITest(tempRoot)

        let noteDoc = LeafspanDocument(url: noteURL, kind: .markdown)
        let sketchDoc = LeafspanDocument(url: sketchURL, kind: .handwritten)
        let foundation = IPadWorkspaceFoundationState()
        foundation.bindWorkspace(root: tempRoot, documents: [noteDoc, sketchDoc], isFullScanComplete: true)
        foundation.activatePrimary(noteDoc)

        IPadMarkdownLinkResolver.splitLeafnote(sketchDoc, pageIndex: pageIndex, foundation: foundation)
        XCTAssertTrue(foundation.isSplit)
        XCTAssertEqual(foundation.interaction.companionDocumentID, sketchDoc.id)
        XCTAssertEqual(foundation.session(for: sketchDoc).viewport.page, 3)

        foundation.activateCompanion(nil)
        XCTAssertFalse(foundation.isSplit)

        IPadMarkdownLinkResolver.openLeafnote(
            sketchDoc,
            pageIndex: pageIndex,
            workspace: workspace,
            foundation: foundation
        )
        XCTAssertEqual(workspace.selectedDocument?.id, sketchDoc.id)
        XCTAssertEqual(foundation.session(for: sketchDoc).viewport.page, 3)
    }

    func testEditorialReaderLeafnoteAnchorAndAlreadyMountedHandwrittenPageSync() throws {
        // 1. Anchor parsing across valid, shorthand, multi-param, uppercase, non-page, and empty inputs.
        XCTAssertEqual(IPadMarkdownLinkResolver.leafnotePageIndex(fromAnchor: "page-3"), 2)
        XCTAssertEqual(IPadMarkdownLinkResolver.leafnotePageIndex(fromAnchor: " PAGE=4 "), 3)
        XCTAssertEqual(IPadMarkdownLinkResolver.leafnotePageIndex(fromAnchor: "p3"), 2)
        XCTAssertEqual(IPadMarkdownLinkResolver.leafnotePageIndex(fromAnchor: "p-2"), 1)
        XCTAssertEqual(IPadMarkdownLinkResolver.leafnotePageIndex(fromAnchor: "p.5"), 4)
        XCTAssertEqual(IPadMarkdownLinkResolver.leafnotePageIndex(fromAnchor: "3"), 2)
        XCTAssertEqual(IPadMarkdownLinkResolver.leafnotePageIndex(fromAnchor: "page=2&zoom=1.5"), 1)
        XCTAssertNil(IPadMarkdownLinkResolver.leafnotePageIndex(fromAnchor: "diagram"))
        XCTAssertNil(IPadMarkdownLinkResolver.leafnotePageIndex(fromAnchor: "page-0"))
        XCTAssertNil(IPadMarkdownLinkResolver.leafnotePageIndex(fromAnchor: nil))

        let url = try XCTUnwrap(URL(string: "leafspan-wikilink://Sketch%20A#page-5"))
        XCTAssertEqual(IPadMarkdownLinkResolver.leafnotePageNumber(from: url), 5)
        let shorthandURL = try XCTUnwrap(URL(string: "leafspan-wikilink://Sketch%20A#p3"))
        XCTAssertEqual(IPadMarkdownLinkResolver.leafnotePageNumber(from: shorthandURL), 3)

        // 2. Editorial Reader block parser preserves pageAnchor and resolves the 0-based page index.
        let markdown = "# Reader Note\n\n![[Diagram.leafnote#page-3|Flow]]\n\n![[Diagram.leafnote#p.4]]\n\n![[Diagram.leafnote#overview]]\n"
        let prepared = IPadEditorialMarkdownReader.PreparedContent.build(from: markdown)
        let anchors: [String?] = prepared.items.compactMap { item in
            guard case .block(let block) = item,
                  case .leafnoteEmbed(_, _, let pageAnchor) = block.kind else {
                return nil
            }
            return pageAnchor
        }
        XCTAssertEqual(anchors.count, 3)
        XCTAssertEqual(IPadMarkdownLinkResolver.leafnotePageIndex(fromAnchor: anchors[0]), 2)
        XCTAssertEqual(IPadMarkdownLinkResolver.leafnotePageIndex(fromAnchor: anchors[1]), 3)
        XCTAssertNil(IPadMarkdownLinkResolver.leafnotePageIndex(fromAnchor: anchors[2]))

        // 3. Initial restoration prioritizes explicit page, falls back to session, and clamps bounds.
        XCTAssertEqual(
            IPadHandwrittenPageNavigationPolicy.initialPageIndex(explicitPage: 3, sessionPage: 1, pageCount: 4),
            2
        )
        XCTAssertEqual(
            IPadHandwrittenPageNavigationPolicy.initialPageIndex(explicitPage: nil, sessionPage: 99, pageCount: 3),
            2
        )
        XCTAssertEqual(
            IPadHandwrittenPageNavigationPolicy.initialPageIndex(explicitPage: nil, sessionPage: nil, pageCount: 2),
            0
        )

        // 4. Mounted .leafnote jumps when external link/embed updates session page, rejects stale intermediate deliveries.
        XCTAssertEqual(
            IPadHandwrittenPageNavigationPolicy.externalPageIndex(
                requestedPage: 3,
                currentIndex: 0,
                pageCount: 4,
                latestSessionPage: 3
            ),
            2
        )
        XCTAssertNil(
            IPadHandwrittenPageNavigationPolicy.externalPageIndex(
                requestedPage: 2,
                currentIndex: 2,
                pageCount: 4,
                latestSessionPage: 3
            ),
            "Stale intermediate initialPage must not snap user backward during rapid local page turns"
        )
        XCTAssertNil(
            IPadHandwrittenPageNavigationPolicy.externalPageIndex(
                requestedPage: 2,
                currentIndex: 1,
                pageCount: 4,
                latestSessionPage: 2
            ),
            "Already on the requested page should be a no-op"
        )
        XCTAssertEqual(
            IPadHandwrittenPageNavigationPolicy.externalPageIndex(
                requestedPage: 10,
                currentIndex: 0,
                pageCount: 3,
                latestSessionPage: 10
            ),
            2,
            "Out-of-range page anchors must clamp to the final available page"
        )
    }

    @MainActor
    func testMarkdownLinkResolverHandlesDirectFileURLsExtensionlessLinksAndSiblingWikiLinks() async throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("LeafspanLinkResolver-\(UUID().uuidString)", isDirectory: true)
        let outsideDir = fm.temporaryDirectory.appendingPathComponent("LeafspanLinkResolverOutside-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        try fm.createDirectory(at: outsideDir, withIntermediateDirectories: true)
        defer {
            try? fm.removeItem(at: tempRoot)
            try? fm.removeItem(at: outsideDir)
        }

        let archiveDir = tempRoot.appendingPathComponent("Archive", isDirectory: true)
        let subDir = tempRoot.appendingPathComponent("Projects", isDirectory: true)
        try fm.createDirectory(at: archiveDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: subDir, withIntermediateDirectories: true)

        let rootNote = tempRoot.appendingPathComponent("Guide.md")
        let archiveGuide = archiveDir.appendingPathComponent("Guide.md")
        let projectIndex = subDir.appendingPathComponent("Index.md")
        let projectGuide = subDir.appendingPathComponent("Guide.md")
        let markdownExtNote = subDir.appendingPathComponent("Spec.markdown")
        let pdfFile = archiveDir.appendingPathComponent("Manual.pdf")
        let outsideFile = outsideDir.appendingPathComponent("Secret.md")

        try "# Root Guide".write(to: rootNote, atomically: true, encoding: .utf8)
        try "# Archive Guide".write(to: archiveGuide, atomically: true, encoding: .utf8)
        try "# Project Index".write(to: projectIndex, atomically: true, encoding: .utf8)
        try "# Project Guide".write(to: projectGuide, atomically: true, encoding: .utf8)
        try "# Spec".write(to: markdownExtNote, atomically: true, encoding: .utf8)
        try Data("%PDF-1.4\n".utf8).write(to: pdfFile)
        try "# Outside".write(to: outsideFile, atomically: true, encoding: .utf8)

        let workspace = IPadWorkspaceCoordinator()
        workspace.openWorkspaceForUITest(tempRoot)
        for _ in 0..<80 where workspace.document(at: projectGuide) == nil || workspace.document(at: pdfFile) == nil {
            try? await Task.sleep(for: .milliseconds(50))
        }

        // 1. Direct file:// URL with fragment resolves cleanly inside workspace and enqueues PDF navigation without pre-mutating session viewport.
        let foundation = IPadWorkspaceFoundationState()
        let filePDFLink = try XCTUnwrap(URL(string: "\(pdfFile.absoluteString)#page=4"))
        let resolvedPDF = try XCTUnwrap(IPadMarkdownLinkResolver.resolve(link: filePDFLink, sourceURL: projectIndex, workspace: workspace))
        XCTAssertTrue(IPadPDFDocumentHelpers.sameFile(resolvedPDF.url, pdfFile))
        XCTAssertTrue(IPadMarkdownLinkResolver.open(link: filePDFLink, sourceURL: projectIndex, workspace: workspace, foundation: foundation))
        let pendingPDFNav = try XCTUnwrap(foundation.pendingPDFNavigation(for: resolvedPDF))
        XCTAssertEqual(pendingPDFNav.target.page, 4)
        XCTAssertNil(foundation.session(for: resolvedPDF).viewport.page)

        // Direct file:// URL pointing outside workspace must be rejected.
        XCTAssertNil(IPadMarkdownLinkResolver.resolve(link: outsideFile, sourceURL: projectIndex, workspace: workspace))

        // 2. Extensionless relative (.md and .markdown) and root-relative links resolve without requiring .md suffix.
        let relExtensionless = try XCTUnwrap(URL(string: "Guide#overview"))
        XCTAssertEqual(
            IPadMarkdownLinkResolver.resolve(link: relExtensionless, sourceURL: projectIndex, workspace: workspace)?.url.standardizedFileURL,
            projectGuide.standardizedFileURL
        )
        let relMarkdownExt = try XCTUnwrap(URL(string: "Spec"))
        XCTAssertEqual(
            IPadMarkdownLinkResolver.resolve(link: relMarkdownExt, sourceURL: projectIndex, workspace: workspace)?.url.standardizedFileURL,
            markdownExtNote.standardizedFileURL
        )
        let rootRelativeLink = try XCTUnwrap(URL(string: "/Archive/Guide"))
        XCTAssertEqual(
            IPadMarkdownLinkResolver.resolve(link: rootRelativeLink, sourceURL: projectIndex, workspace: workspace)?.url.standardizedFileURL,
            archiveGuide.standardizedFileURL
        )

        // 3. Bare [[Guide]] prefers sibling Guide in source folder, then root Guide when no sibling exists, while [[Archive/Guide]] stays explicit.
        let bareWiki = try XCTUnwrap(LeafspanWikiLinkCodec.wikiLinkURL(for: "Guide"))
        XCTAssertEqual(
            IPadMarkdownLinkResolver.resolve(link: bareWiki, sourceURL: projectIndex, workspace: workspace)?.url.standardizedFileURL,
            projectGuide.standardizedFileURL
        )
        XCTAssertEqual(
            IPadMarkdownLinkResolver.resolve(link: bareWiki, sourceURL: tempRoot.appendingPathComponent("Home.md"), workspace: workspace)?.url.standardizedFileURL,
            rootNote.standardizedFileURL
        )
        let explicitWiki = try XCTUnwrap(LeafspanWikiLinkCodec.wikiLinkURL(for: "Archive/Guide"))
        XCTAssertEqual(
            IPadMarkdownLinkResolver.resolve(link: explicitWiki, sourceURL: projectIndex, workspace: workspace)?.url.standardizedFileURL,
            archiveGuide.standardizedFileURL
        )

        // 4. Same-note empty-path fragment and external links must return nil / false.
        let fragmentOnly = try XCTUnwrap(URL(string: "#overview"))
        XCTAssertNil(IPadMarkdownLinkResolver.resolve(link: fragmentOnly, sourceURL: projectIndex, workspace: workspace))
        let external = try XCTUnwrap(URL(string: "https://example.com"))
        XCTAssertFalse(IPadMarkdownLinkResolver.open(link: external, sourceURL: projectIndex, workspace: workspace, foundation: foundation))
    }

    func testEditorialInlineFormatterPreservesCJKAnchorAndDifferentiatesThreeLinkKinds() throws {
        let line = "外链 [官网](https://moretea-lab.tech) · 锚点 [表格](#5-对齐宽表格与嵌套清单) · 双链 [[01-欢迎与核心工作流|欢迎]]"
        let attributed = IPadEditorialInlineFormatter.buildInlineAttributed(line, accentColor: .blue)
        var kinds: Set<LeafspanLinkKind> = []
        var sawAnchorBackground = false
        var sawInternalBackground = false
        for run in attributed.runs {
            guard let url = run.link else { continue }
            let kind = LeafspanLinkKind.classify(url: url, rawString: url.absoluteString)
            kinds.insert(kind)
            switch kind {
            case .externalWeb:
                XCTAssertNotNil(run.underlineStyle)
            case .sameDocumentAnchor:
                XCTAssertNil(run.underlineStyle)
                sawAnchorBackground = (run.backgroundColor != nil)
            case .internalWorkspace:
                XCTAssertNil(run.underlineStyle)
                sawInternalBackground = (run.backgroundColor != nil)
            }
        }
        XCTAssertEqual(kinds, [.externalWeb, .sameDocumentAnchor, .internalWorkspace])
        XCTAssertFalse(sawAnchorBackground)
        XCTAssertTrue(sawInternalBackground)

        let alwaysUnderlined = IPadEditorialInlineFormatter.buildInlineAttributed(
            line,
            accentColor: .blue,
            linkUnderlinePolicy: .always
        )
        for run in alwaysUnderlined.runs where run.link != nil {
            XCTAssertNotNil(run.underlineStyle)
        }

        let cleanLinks = IPadEditorialInlineFormatter.buildInlineAttributed(
            line,
            accentColor: .blue,
            linkUnderlinePolicy: .hoverOnly
        )
        for run in cleanLinks.runs where run.link != nil {
            XCTAssertNil(run.underlineStyle)
        }

        let headings = LeafspanMarkdownParser.headings(in: "# Title\n\n## 5. 对齐宽表格与嵌套清单\n\n## 6. Wide Aligned Table & Nested Checklists\n")
        let zhAnchor = try XCTUnwrap(URL(string: "#5-%E5%AF%B9%E9%BD%90%E5%AE%BD%E8%A1%A8%E6%A0%BC%E4%B8%8E%E5%B5%8C%E5%A5%97%E6%B8%85%E5%8D%95"))
        let enAnchor = try XCTUnwrap(URL(string: "#6-wide-aligned-table--nested-checklists"))
        XCTAssertEqual(IPadMarkdownLinkResolver.matchingHeadingID(forAnchorURL: zhAnchor, in: headings), headings[1].id)
        XCTAssertEqual(IPadMarkdownLinkResolver.matchingHeadingID(forAnchorURL: enAnchor, in: headings), headings[2].id)
    }

    func testRichWebBlockControllerUsesInteractiveCanvasContractForZoomCropAndSVGInk() {
        for action in ["zoomIn", "zoomOut", "fitToViewport", "resetZoom"] {
            let script = IPadRichWebBlockController.canvasActionScript(for: action)
            XCTAssertTrue(script.contains("window.__leafspanCanvas.\(action)"))
        }
        XCTAssertTrue(IPadRichWebBlockController.contentRectScript.contains("window.__leafspanCanvas.getContentRect"))
        XCTAssertTrue(IPadRichWebBlockController.contentRectScript.contains(".katex-display"))
        XCTAssertTrue(IPadRichWebBlockController.svgPayloadScript.contains("bodyStyle.color"))
    }

    func testHandwrittenOCRGeometryCapsScaleAndRejectsInvalidBounds() throws {
        let normal = try XCTUnwrap(IPadHandwrittenOCRGeometry.renderSpec(for: CGRect(x: 50, y: 60, width: 400, height: 300)))
        XCTAssertEqual(normal.bounds, CGRect(x: 26, y: 36, width: 448, height: 348))
        XCTAssertEqual(normal.scale, 2.0, accuracy: 0.0001)

        let large = try XCTUnwrap(IPadHandwrittenOCRGeometry.renderSpec(for: CGRect(x: 0, y: 0, width: 1952, height: 952)))
        XCTAssertEqual(large.bounds.size, CGSize(width: 2000, height: 1000))
        XCTAssertEqual(large.scale, 1.2, accuracy: 0.0001)

        let veryLarge = try XCTUnwrap(IPadHandwrittenOCRGeometry.renderSpec(for: CGRect(x: 0, y: 0, width: 11_952, height: 5_952)))
        XCTAssertEqual(veryLarge.bounds.size, CGSize(width: 12_000, height: 6_000))
        XCTAssertEqual(veryLarge.scale, 0.2, accuracy: 0.0001)
        XCTAssertLessThanOrEqual(veryLarge.bounds.width * veryLarge.scale, 2400.0001)

        XCTAssertNil(IPadHandwrittenOCRGeometry.renderSpec(for: .null))
        XCTAssertNil(IPadHandwrittenOCRGeometry.renderSpec(for: .infinite))
        XCTAssertNil(IPadHandwrittenOCRGeometry.renderSpec(for: CGRect(x: CGFloat.nan, y: 0, width: 100, height: 100)))
        XCTAssertNil(IPadHandwrittenOCRGeometry.renderSpec(for: CGRect(x: 0, y: 0, width: CGFloat.infinity, height: 100)))
        XCTAssertNil(IPadHandwrittenOCRGeometry.renderSpec(for: CGRect(x: 0, y: 0, width: CGFloat.greatestFiniteMagnitude, height: 100)))
        XCTAssertNil(IPadHandwrittenOCRGeometry.renderSpec(for: CGRect(x: 0, y: 0, width: 19_960, height: 100)))
        XCTAssertNil(IPadHandwrittenOCRGeometry.renderSpec(for: CGRect(x: 0, y: 0, width: 100, height: 100), padding: -1))
        XCTAssertNil(IPadHandwrittenOCRGeometry.renderSpec(for: CGRect(x: 0, y: 0, width: 100, height: 100), preferredScale: .nan))
        XCTAssertNil(IPadHandwrittenOCRGeometry.renderSpec(for: CGRect(x: 0, y: 0, width: 100, height: 100), maxPixelDimension: 0))
        XCTAssertNil(IPadHandwrittenOCRGeometry.renderSpec(for: CGRect(x: 0, y: 0, width: 100, height: 100), maxPointDimension: -1))
    }

    func testMakeStudyReferenceCardBoundsAndTruncation() {
        let pageID = LeafspanInkPageID(rawValue: "page-1")
        let card = IPadHandwrittenOCRGeometry.makeStudyReferenceCard(
            text: "See [Paper.pdf](leafspan://pdf?path=Paper.pdf#page=3)",
            pageID: pageID,
            existingCount: 0,
            zoomScale: 1.0,
            contentOffset: .zero,
            canvasSize: CGSize(width: 794, height: 1123),
            isInfiniteCanvas: false
        )
        XCTAssertEqual(card.pageID, pageID)
        XCTAssertEqual(card.shape, .sticky)
        XCTAssertEqual(card.width, 240)
        XCTAssertGreaterThanOrEqual(card.height, 108)
        XCTAssertLessThanOrEqual(card.height, 220)
        XCTAssertGreaterThanOrEqual(card.x, 120)
        XCTAssertLessThanOrEqual(card.x, 654)

        let longText = String(repeating: "A", count: 400)
        let clamped = IPadHandwrittenOCRGeometry.makeStudyReferenceCard(
            text: longText,
            pageID: pageID,
            existingCount: 99,
            zoomScale: 0.0,
            contentOffset: CGPoint(x: 50000, y: 50000),
            canvasSize: CGSize(width: 794, height: 1123),
            isInfiniteCanvas: false
        )
        XCTAssertEqual(clamped.title.count, 240)
        XCTAssertLessThanOrEqual(clamped.x, 654)
        XCTAssertLessThanOrEqual(clamped.y, 1023)
    }

    func testExtractFirstPDFReferenceAndPreserveBacklinkOnTruncation() {
        let bareRef = "[Paper.pdf · p. 12](/docs/Paper.pdf#page=12)"
        let parsed = IPadHandwrittenOCRGeometry.extractFirstPDFReference(from: bareRef)
        XCTAssertEqual(parsed?.page, 12)
        XCTAssertEqual(parsed?.url.absoluteString, "/docs/Paper.pdf#page=12")

        let excerpt = "![excerpt](assets/crop.png)\n\n[Guide.pdf · p. 5](/Guide.pdf#page=5&quote=abc)"
        let excerptParsed = IPadHandwrittenOCRGeometry.extractFirstPDFReference(from: excerpt)
        XCTAssertEqual(excerptParsed?.page, 5)
        XCTAssertEqual(excerptParsed?.url.path, "/Guide.pdf")

        let leafspanScheme = "See [Paper.pdf](leafspan://pdf?path=Paper.pdf#page=3)"
        let schemeParsed = IPadHandwrittenOCRGeometry.extractFirstPDFReference(from: leafspanScheme)
        XCTAssertEqual(schemeParsed?.page, 3)

        XCTAssertNil(IPadHandwrittenOCRGeometry.extractFirstPDFReference(from: "Plain note card"))
        XCTAssertNil(IPadHandwrittenOCRGeometry.extractFirstPDFReference(from: "[Web](https://example.com#page=2)"))

        let pageID = LeafspanInkPageID(rawValue: "page-1")
        let longExcerpt = String(repeating: "B", count: 280) + "\n" + bareRef
        let card = IPadHandwrittenOCRGeometry.makeStudyReferenceCard(
            text: longExcerpt,
            pageID: pageID,
            existingCount: 0,
            zoomScale: 1.0,
            contentOffset: .zero,
            canvasSize: CGSize(width: 794, height: 1123),
            isInfiniteCanvas: false
        )
        XCTAssertLessThanOrEqual(card.title.count, 240)
        XCTAssertTrue(card.title.contains(bareRef))
        XCTAssertEqual(IPadHandwrittenOCRGeometry.extractFirstPDFReference(from: card.title)?.page, 12)
    }

    func testMermaidCanvasBridgeInsertsBelowFenceLocalizesJapaneseAndDeduplicatesRepeatConversion() async throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory
            .appendingPathComponent("LeafspanIPadMermaidBridge-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        let noteURL = dir.appendingPathComponent("Architecture.md")
        let mermaid = "flowchart LR\n    A[Input] --> B[Output]"
        let initialMarkdown = """
        # Overview

        ```mermaid
        \(mermaid)
        ```

        # Trailing Section
        """
        try Data(initialMarkdown.utf8).write(to: noteURL)

        let first = try await IPadMermaidCanvasBridge.convert(
            mermaidSource: mermaid,
            sourceMarkdownURL: noteURL,
            currentMarkdown: initialMarkdown,
            language: .japanese,
            fileManager: fm
        )
        XCTAssertTrue(first.createdNew)
        XCTAssertEqual(first.document.url.lastPathComponent, "Architecture フローチャート.leafnote")
        XCTAssertEqual(first.embedWikilink, "![[Architecture フローチャート.leafnote]]")

        let embed = try XCTUnwrap(first.embedWikilink)
        let updatedMarkdown = LeafspanMermaidEmbedHelper.insertingEmbed(
            embed,
            afterMermaid: mermaid,
            in: initialMarkdown
        )
        let embedIndex = try XCTUnwrap(updatedMarkdown.range(of: embed)?.lowerBound)
        let trailingIndex = try XCTUnwrap(updatedMarkdown.range(of: "# Trailing Section")?.lowerBound)
        XCTAssertLessThan(embedIndex, trailingIndex)

        let second = try await IPadMermaidCanvasBridge.convert(
            mermaidSource: mermaid,
            sourceMarkdownURL: noteURL,
            currentMarkdown: updatedMarkdown,
            language: .japanese,
            fileManager: fm
        )
        XCTAssertFalse(second.createdNew)
        XCTAssertNil(second.embedWikilink)
        XCTAssertEqual(second.document.url.standardizedFileURL, first.document.url.standardizedFileURL)

        let leafnoteCount = try fm.contentsOfDirectory(atPath: dir.path)
            .filter { $0.hasSuffix(".leafnote") }
            .count
        XCTAssertEqual(leafnoteCount, 1)
    }

    func testLinkedSketchEmbedAndMermaidConvertInheritAppLockAndGuardSwitches() async throws {
        let fm = FileManager.default
        let rootA = fm.temporaryDirectory.appendingPathComponent("LeafspanIPadMarkdownAppLockA-\(UUID().uuidString)", isDirectory: true)
        let rootB = fm.temporaryDirectory.appendingPathComponent("LeafspanIPadMarkdownAppLockB-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: rootA, withIntermediateDirectories: true)
        try fm.createDirectory(at: rootB, withIntermediateDirectories: true)
        defer {
            try? fm.removeItem(at: rootA)
            try? fm.removeItem(at: rootB)
        }

        let noteURL = rootA.appendingPathComponent("Secret.md").standardizedFileURL
        let mermaid = "flowchart LR\n    A[Start] --> B[End]"
        let initialMarkdown = """
        # Secret

        ```mermaid
        \(mermaid)
        ```
        """
        try Data(initialMarkdown.utf8).write(to: noteURL)

        let suiteName = "leafspan.tests.editorial.applock.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let evaluator = StubEditorialLockEvaluator()
        let appLock = IPadAppLockController(defaults: defaults, evaluator: evaluator)
        let locked = await appLock.setNoteLocked(true, for: noteURL, title: "Secret")
        XCTAssertTrue(locked)
        XCTAssertTrue(appLock.isNoteContentProtected(noteURL))

        let workspace = IPadWorkspaceCoordinator()
        workspace.openWorkspaceForUITest(rootA)
        let foundation = IPadWorkspaceFoundationState()
        let purchases = LeafspanProPurchases(isLocalQA: true)

        // Blocked while source note is content-protected.
        XCTAssertNil(
            IPadMarkdownPreviewActionRouter.insertLinkedSketch(
                template: .flowchart,
                sourceURL: noteURL,
                language: .english,
                workspace: workspace,
                foundation: foundation,
                appLock: appLock,
                appendSnippet: { _ in XCTFail("Should not append when source note is protected") }
            )
        )
        XCTAssertNil(
            IPadMarkdownPreviewActionRouter.convertMermaidToInteractiveCanvas(
                mermaid,
                sourceURL: noteURL,
                currentMarkdown: { initialMarkdown },
                language: .english,
                isCompact: false,
                workspace: workspace,
                foundation: foundation,
                purchases: purchases,
                appLock: appLock,
                showProPaywall: { XCTFail("LocalQA should allow whiteboardStudio") },
                commitEdit: { _, _ in XCTFail("Should not edit when source note is protected") },
                onError: { XCTFail("Unexpected error: \($0)") }
            )
        )

        // Unlock source note for session, then test inheritance across all three creation paths.
        let unlocked = await appLock.unlockNote(at: noteURL, title: "Secret")
        XCTAssertTrue(unlocked)

        var appendedSnippets: [String] = []
        let sketchTask = IPadMarkdownPreviewActionRouter.insertLinkedSketch(
            template: .flowchart,
            sourceURL: noteURL,
            language: .english,
            workspace: workspace,
            foundation: foundation,
            appLock: appLock,
            appendSnippet: { appendedSnippets.append($0) }
        )
        await sketchTask?.value
        XCTAssertEqual(appSnippetsCount(appendedSnippets), 1)
        let sketchID = try XCTUnwrap(foundation.interaction.companionDocumentID)
        let sketchURL = URL(fileURLWithPath: sketchID).standardizedFileURL
        XCTAssertTrue(appLock.isNoteLocked(sketchURL))
        XCTAssertFalse(appLock.isNoteContentProtected(sketchURL))

        var updatedMarkdown = initialMarkdown
        let mermaidTask = IPadMarkdownPreviewActionRouter.convertMermaidToInteractiveCanvas(
            mermaid,
            sourceURL: noteURL,
            currentMarkdown: { updatedMarkdown },
            language: .english,
            isCompact: false,
            workspace: workspace,
            foundation: foundation,
            purchases: purchases,
            appLock: appLock,
            showProPaywall: { XCTFail("LocalQA should allow whiteboardStudio") },
            commitEdit: { _, after in updatedMarkdown = after },
            onError: { XCTFail("Unexpected error: \($0)") }
        )
        await mermaidTask?.value
        XCTAssertTrue(updatedMarkdown.contains("![["))
        let diagramID = try XCTUnwrap(foundation.interaction.companionDocumentID)
        let diagramURL = URL(fileURLWithPath: diagramID).standardizedFileURL
        XCTAssertNotEqual(diagramURL, sketchURL)
        XCTAssertTrue(appLock.isNoteLocked(diagramURL))

        var openedFromEmbed: [LeafspanDocument] = []
        let embedTask = IPadMarkdownPreviewActionRouter.createLinkedSketchFromEmbed(
            target: "EmbedDiagram.leafnote",
            sourceURL: noteURL,
            workspace: workspace,
            appLock: appLock,
            onOpen: { openedFromEmbed.append($0) },
            onSplit: nil
        )
        await embedTask?.value
        XCTAssertEqual(openedFromEmbed.count, 1)
        let embedURL = try XCTUnwrap(openedFromEmbed.first?.url.standardizedFileURL)
        XCTAssertTrue(appLock.isNoteLocked(embedURL))

        // Locking all notes immediately protects every derived sketch/diagram.
        appLock.lockAllNotesNow()
        XCTAssertTrue(appLock.isNoteContentProtected(sketchURL))
        XCTAssertTrue(appLock.isNoteContentProtected(diagramURL))
        XCTAssertTrue(appLock.isNoteContentProtected(embedURL))

        // Workspace switch mid-flight must still inherit lock on created file without mutating new workspace UI.
        _ = await appLock.unlockNote(at: noteURL, title: "Secret")
        var staleCallbacks = 0
        let staleTask = IPadMarkdownPreviewActionRouter.createLinkedSketchFromEmbed(
            target: "StaleSwitch.leafnote",
            sourceURL: noteURL,
            workspace: workspace,
            appLock: appLock,
            onOpen: { _ in staleCallbacks += 1 },
            onSplit: { _ in staleCallbacks += 1 }
        )
        workspace.openWorkspaceForUITest(rootB)
        await staleTask?.value
        XCTAssertEqual(staleCallbacks, 0)
        XCTAssertTrue(appLock.isNoteLocked(rootA.appendingPathComponent("StaleSwitch.leafnote").standardizedFileURL))
    }

    func testEditorialReaderStylesInlineCodeChipsWithoutClobberingLinks() throws {
        let codeTint = Color.orange
        let codeBg = Color.gray.opacity(0.2)
        let attributed = IPadEditorialMarkdownReader.buildInlineAttributed(
            "Run `swift test` or visit [docs](https://example.com) and [[Local Note]].",
            accentColor: .brown,
            linkColor: .blue,
            linkUnderlinePolicy: .subtle,
            inlineCodeColor: codeTint,
            codeBackgroundColor: codeBg
        )

        let codeRun = try XCTUnwrap(attributed.runs.first { String(attributed[$0.range].characters) == "swift test" })
        XCTAssertEqual(codeRun.foregroundColor, codeTint)
        XCTAssertEqual(codeRun.backgroundColor, codeBg)

        let externalRun = try XCTUnwrap(attributed.runs.first { String(attributed[$0.range].characters) == "docs" })
        XCTAssertEqual(externalRun.foregroundColor, .blue)
        XCTAssertNil(externalRun.backgroundColor)

        let internalRun = try XCTUnwrap(attributed.runs.first { String(attributed[$0.range].characters) == "Local Note" })
        XCTAssertEqual(internalRun.foregroundColor, .brown)
    }

    func testMarkdownFocusModePolicyShowsExitOverlayAcrossReadEditSplitAndClearsInMindMapOrLoadFailure() {
        for mode in [IPadMarkdownMode.read, .edit, .split] {
            XCTAssertTrue(
                IPadMarkdownFocusModePolicy.hidesNavigationBar(
                    isFocusMode: true,
                    presentation: .document,
                    mode: mode,
                    loadFailed: false
                ),
                "Focus mode must hide navigation bar in \(mode) mode"
            )
            XCTAssertTrue(
                IPadMarkdownFocusModePolicy.showsExitOverlay(
                    isFocusMode: true,
                    presentation: .document,
                    mode: mode,
                    loadFailed: false
                ),
                "Exit Focus Mode overlay must remain visible in \(mode) mode so user is never trapped"
            )
        }

        // Mind map, studyNote, load failure, and inactive focus mode must never hide chrome or orphan exit overlay
        XCTAssertFalse(
            IPadMarkdownFocusModePolicy.hidesNavigationBar(
                isFocusMode: true,
                presentation: .document,
                mode: .mindMap,
                loadFailed: false
            )
        )
        XCTAssertFalse(
            IPadMarkdownFocusModePolicy.showsExitOverlay(
                isFocusMode: true,
                presentation: .document,
                mode: .mindMap,
                loadFailed: false
            )
        )
        XCTAssertFalse(
            IPadMarkdownFocusModePolicy.showsExitOverlay(
                isFocusMode: true,
                presentation: .studyNote,
                mode: .read,
                loadFailed: false
            )
        )
        XCTAssertFalse(
            IPadMarkdownFocusModePolicy.showsExitOverlay(
                isFocusMode: true,
                presentation: .document,
                mode: .read,
                loadFailed: true
            )
        )
        XCTAssertFalse(
            IPadMarkdownFocusModePolicy.showsExitOverlay(
                isFocusMode: false,
                presentation: .document,
                mode: .read,
                loadFailed: false
            )
        )

        XCTAssertFalse(IPadMarkdownFocusModePolicy.resolvedFocusMode(current: true, nextMode: .mindMap))
        XCTAssertTrue(IPadMarkdownFocusModePolicy.resolvedFocusMode(current: true, nextMode: .read))
        XCTAssertTrue(IPadMarkdownFocusModePolicy.resolvedFocusMode(current: true, nextMode: .split))
        XCTAssertFalse(IPadMarkdownFocusModePolicy.resolvedFocusModeOnLoadFailure(current: true, loadFailed: true))
    }

    func testEditorialReaderAppliesCodeFontNameMonospacedFallbackAndHeadingWeightsAcrossCacheHits() throws {
        let sample = "See `config.json` and [`api()`](https://example.com) in [Docs](https://example.com)."
        let bodyCodeSize = IPadEditorialMarkdownReader.inlineCodeFontSize(bodyPointSize: 16)
        XCTAssertEqual(bodyCodeSize, 14.4, accuracy: 0.01)

        // First render warms the inline parse cache with Menlo and heading=false.
        let menloBody = IPadEditorialMarkdownReader.buildInlineAttributed(
            sample,
            accentColor: .brown,
            linkColor: .blue,
            linkUnderlinePolicy: .subtle,
            inlineCodeColor: .orange,
            codeBackgroundColor: .gray.opacity(0.15),
            codeFontName: "Menlo",
            codeFontSize: bodyCodeSize,
            isHeading: false
        )
        let menloRun = try XCTUnwrap(menloBody.runs.first { String(menloBody[$0.range].characters) == "config.json" })
        XCTAssertEqual(menloRun.font, IPadEditorialInlineFormatter.resolvedInlineCodeFont(codeFontName: "Menlo", size: bodyCodeSize, weight: .regular))
        XCTAssertEqual(menloRun.foregroundColor, .orange)

        let codeLinkRun = try XCTUnwrap(menloBody.runs.first { String(menloBody[$0.range].characters) == "api()" })
        XCTAssertEqual(codeLinkRun.foregroundColor, .blue)
        XCTAssertNotNil(codeLinkRun.underlineStyle)

        // Subsequent render of the identical markdown with monospaced fallback + heading weight must not reuse Menlo styling.
        let headingCodeSize = IPadEditorialMarkdownReader.inlineCodeFontSize(bodyPointSize: 16, headingScale: 1.5)
        let monospacedHeading = IPadEditorialMarkdownReader.buildInlineAttributed(
            sample,
            accentColor: .brown,
            linkColor: .teal,
            linkUnderlinePolicy: .always,
            inlineCodeColor: .indigo,
            codeBackgroundColor: .gray.opacity(0.2),
            codeFontName: nil,
            codeFontSize: headingCodeSize,
            isHeading: true
        )
        let fallbackRun = try XCTUnwrap(monospacedHeading.runs.first { String(monospacedHeading[$0.range].characters) == "config.json" })
        XCTAssertEqual(fallbackRun.font, IPadEditorialInlineFormatter.resolvedInlineCodeFont(codeFontName: nil, size: headingCodeSize, weight: .semibold))
        XCTAssertEqual(fallbackRun.foregroundColor, .indigo)
    }

    func testEditorialReaderHeadingScalesAndTrackingRespectV3Tokens() throws {
        let base = LeafspanCommunityTheme.starterTemplate()
        let v3Theme = LeafspanCommunityTheme(
            formatVersion: 3,
            id: "editorial-h4-h6-test",
            name: "Editorial H4-H6 Test",
            colors: base.colors,
            chrome: base.chrome,
            syntax: nil,
            typography: LeafspanCommunityTheme.Typography(
                fontDesign: "default",
                heading1: 1.85,
                heading2: 1.45,
                heading3: 1.24,
                headingLetterSpacing: 0.03,
                bodyLetterSpacing: 0.02,
                heading4: 1.14,
                heading5: 1.07,
                heading6: 0.99
            ),
            blocks: base.blocks
        )
        let active = IPadActiveTheme.from(community: v3Theme)

        XCTAssertEqual(IPadEditorialMarkdownReader.headingScale(for: 1, theme: active), 1.85, accuracy: 0.001)
        XCTAssertEqual(IPadEditorialMarkdownReader.headingScale(for: 2, theme: active), 1.45, accuracy: 0.001)
        XCTAssertEqual(IPadEditorialMarkdownReader.headingScale(for: 3, theme: active), 1.24, accuracy: 0.001)
        XCTAssertEqual(IPadEditorialMarkdownReader.headingScale(for: 4, theme: active), 1.14, accuracy: 0.001)
        XCTAssertEqual(IPadEditorialMarkdownReader.headingScale(for: 5, theme: active), 1.07, accuracy: 0.001)
        XCTAssertEqual(IPadEditorialMarkdownReader.headingScale(for: 6, theme: active), 0.99, accuracy: 0.001)

        XCTAssertEqual(
            IPadEditorialMarkdownReader.headingTracking(for: 2, theme: active, bodyPointSize: 16),
            0.03 * 16 * 1.45,
            accuracy: 0.001
        )
        XCTAssertEqual(
            IPadEditorialMarkdownReader.headingTracking(for: 4, theme: active, bodyPointSize: 16),
            0,
            accuracy: 0.001
        )
    }

    func testEditorialReaderHeadingTransformAndInlineCodeScaleRespectV3Tokens() throws {
        let base = LeafspanCommunityTheme.starterTemplate()
        let v3Theme = LeafspanCommunityTheme(
            formatVersion: 3,
            id: "editorial-transform-scale-test",
            name: "Editorial Transform Scale",
            colors: base.colors,
            chrome: base.chrome,
            syntax: nil,
            typography: LeafspanCommunityTheme.Typography(
                fontDesign: "default",
                heading1: 1.8,
                headingTransform: "uppercase"
            ),
            blocks: LeafspanCommunityTheme.Blocks(
                inlineCodeScale: 0.78
            )
        )
        let active = IPadActiveTheme.from(community: v3Theme)

        XCTAssertEqual(IPadEditorialMarkdownReader.headingTextCase(for: 1, theme: active), .uppercase)
        XCTAssertEqual(IPadEditorialMarkdownReader.headingTextCase(for: 2, theme: active), .uppercase)
        XCTAssertEqual(IPadEditorialMarkdownReader.headingTextCase(for: 3, theme: active), .uppercase)
        XCTAssertNil(IPadEditorialMarkdownReader.headingTextCase(for: 4, theme: active))
        XCTAssertNil(IPadEditorialMarkdownReader.headingTextCase(for: 1, theme: IPadActiveTheme.from(preset: .leafspan)))

        let scaledBody = IPadEditorialMarkdownReader.inlineCodeFontSize(
            bodyPointSize: 20,
            inlineCodeScale: active.inlineCodeScale
        )
        XCTAssertEqual(scaledBody, 15.6, accuracy: 0.01)

        let scaledHeading = IPadEditorialMarkdownReader.inlineCodeFontSize(
            bodyPointSize: 20,
            headingScale: active.heading1Scale,
            inlineCodeScale: active.inlineCodeScale
        )
        XCTAssertEqual(scaledHeading, (20 * active.heading1Scale).rounded() * 0.78, accuracy: 0.01)

        XCTAssertEqual(
            IPadEditorialMarkdownReader.codeBlockFontSize(bodyPointSize: 20, codeBlockScale: 0.80),
            16,
            accuracy: 0.01
        )
        XCTAssertEqual(
            IPadEditorialMarkdownReader.codeBlockFontSize(bodyPointSize: 12, codeBlockScale: 0.75),
            11,
            accuracy: 0.01
        )
    }

    private func appSnippetsCount(_ snippets: [String]) -> Int {
        snippets.count
    }
}

private final class StubEditorialLockEvaluator: IPadAppLockAuthEvaluating {
    var biometryKind: IPadBiometryKind { .faceID }
    var nextResult: IPadAppLockAuthResult = .authenticated

    func canAuthenticate() -> (available: Bool, errorMessage: String?) {
        (true, nil)
    }

    func evaluate(reason: String) async -> IPadAppLockAuthResult {
        nextResult
    }
}
