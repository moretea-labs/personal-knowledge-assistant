import Foundation
import LeafspanShared
import XCTest

final class CoreDomainTests: XCTestCase {
    func testMarkdownParserIgnoresHeadingsInsideCodeFences() {
        let md = """
        # Real Title

        ```markdown
        # Not A Heading
        ## Also Not A Heading
        ```

        ## Real Section
        ### Real Subsection
        """

        let presentation = LeafspanMarkdownParser.presentation(in: md)
        XCTAssertEqual(presentation.documentTitle, "Real Title")
        XCTAssertEqual(presentation.headings.map(\.title), ["Real Title", "Real Section", "Real Subsection"])
        XCTAssertEqual(presentation.headings.map(\.level), [1, 2, 3])
    }

    func testMarkdownParserSkipsYAMLFrontmatterCommentsAndSplitsBodyCleanly() {
        let md = [
            "---",
            "# YAML comment that looks like H1",
            "type: short-note",
            "tags: [swift, ios]",
            "---",
            "",
            "# Actual Document Heading",
            "## Subheading"
        ].joined(separator: "\r\n")

        let split = LeafspanLiveFrontmatterSummary.split(in: md)
        XCTAssertEqual(split.summary?.tags, ["swift", "ios"])
        XCTAssertEqual(split.bodyStartLineIndex, 5)
        XCTAssertTrue(split.body.hasPrefix("\r\n# Actual Document Heading"))

        let headings = LeafspanMarkdownParser.headings(in: md)
        XCTAssertEqual(headings.map(\.title), ["Actual Document Heading", "Subheading"])
        XCTAssertEqual(headings.map(\.id), [0, 1])
        XCTAssertEqual(headings.map(\.sectionID), [1, 2])

        let withBOM = "\u{FEFF}---\ntags: [bom]\n---\n# BOM Heading"
        let bomSplit = LeafspanLiveFrontmatterSummary.split(in: withBOM)
        XCTAssertEqual(bomSplit.summary?.tags, ["bom"])
        XCTAssertEqual(bomSplit.body, "# BOM Heading")

        let unclosed = "---\ntitle: Not Closed\n# Real Heading"
        let unclosedSplit = LeafspanLiveFrontmatterSummary.split(in: unclosed)
        XCTAssertNil(unclosedSplit.summary)
        XCTAssertEqual(unclosedSplit.bodyStartLineIndex, 0)
        XCTAssertEqual(LeafspanMarkdownParser.headings(in: unclosed).map(\.title), ["Real Heading"])

        let bomOnlyHeading = "\u{FEFF}# BOM Only Heading\n## Child"
        XCTAssertEqual(
            LeafspanMarkdownParser.headings(in: bomOnlyHeading).map(\.title),
            ["BOM Only Heading", "Child"]
        )
    }

    func testMindMapCreateAndStructuralEditing() {
        let initial = LeafspanMindMapEditing.createMap(title: "Product Plan")
        let nodes = LeafspanMindMapProjection.nodes(in: initial)
        XCTAssertFalse(nodes.isEmpty)
        XCTAssertEqual(nodes.first?.title, "Product Plan")

        guard let rootID = nodes.first?.id,
              let updated = LeafspanMindMapEditing.addChild(in: initial, parentID: rootID, title: "iPad UI") else {
            return XCTFail("Expected addChild to succeed")
        }
        let afterNodes = LeafspanMindMapProjection.nodes(in: updated)
        XCTAssertTrue(afterNodes.contains(where: { $0.title == "iPad UI" }))
    }

    func testPDFPageReferenceFormattingAndReverseParsing() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-pdf-ref-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }

        let pdfURL = root.appendingPathComponent("Books/Design.pdf")
        try FileManager.default.createDirectory(at: pdfURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("%PDF-1.4".utf8).write(to: pdfURL)

        let reference = LeafspanPDFPageReference.markdown(for: pdfURL, page: 14, root: root)
        XCTAssertNotNil(reference)
        XCTAssertTrue(reference?.contains("#page=14") == true)

        let targetURL = URL(string: "Books/Design.pdf#page=14")!
        XCTAssertEqual(LeafspanPDFPageReference.page(from: targetURL), 14)
    }

    func testWorkspaceSearchMatchesFilenameAndBody() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-search-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let noteA = root.appendingPathComponent("Architecture.md")
        let noteB = root.appendingPathComponent("Journal.md")
        try Data("# Architecture\nPencilKit ink package persistence.".utf8).write(to: noteA)
        try Data("# Journal\nQuiet editorial studio.".utf8).write(to: noteB)

        let docs = try LeafspanWorkspaceScanner.scan(root: root)
        let entries = LeafspanSearchEntry.entries(from: docs)
        let result = LeafspanWorkspaceSearch.search(entries: entries, root: root, query: "PencilKit")

        XCTAssertEqual(result.hits.count, 1)
        XCTAssertEqual(result.hits.first?.title, "Architecture")
    }

    func testAdaptiveLayoutBreakpoints() {
        XCTAssertEqual(LeafspanAdaptiveLayout.resolve(width: 500).paneClass, .compact)
        XCTAssertEqual(LeafspanAdaptiveLayout.resolve(width: 820).paneClass, .balanced)
        XCTAssertEqual(LeafspanAdaptiveLayout.resolve(width: 1180).paneClass, .expanded)
        XCTAssertTrue(LeafspanAdaptiveLayout.resolve(width: 1366).supportsInspectorBesideContent)
    }

    func testWorkspacePathUtilitiesRenameAndCascadeRebasing() {
        let root = URL(fileURLWithPath: "/tmp/Workspace", isDirectory: true)
        let oldFolder = root.appendingPathComponent("Projects", isDirectory: true)
        let renamedFolder = root.appendingPathComponent("Archive/Projects", isDirectory: true)
        let childNote = oldFolder.appendingPathComponent("Sub/Spec.md")

        XCTAssertTrue(LeafspanWorkspacePathUtilities.isContained(childNote, in: root))
        XCTAssertTrue(LeafspanWorkspacePathUtilities.isDescendant(childNote, ofFolder: oldFolder))
        XCTAssertFalse(LeafspanWorkspacePathUtilities.isDescendant(oldFolder, ofFolder: oldFolder))

        XCTAssertEqual(
            LeafspanWorkspacePathUtilities.relativeLocator(for: childNote, in: root),
            "Projects/Sub/Spec.md"
        )
        XCTAssertEqual(
            LeafspanWorkspacePathUtilities.rebasedURL(for: childNote, oldRoot: oldFolder, newRoot: renamedFolder)?.path,
            "/tmp/Workspace/Archive/Projects/Sub/Spec.md"
        )
        XCTAssertNil(
            LeafspanWorkspacePathUtilities.rebasedURL(for: childNote, oldRoot: oldFolder, newRoot: nil)
        )
        XCTAssertEqual(
            LeafspanWorkspacePathUtilities.rebasedLocator("Projects/Sub/Spec.md", oldLocator: "Projects", newLocator: "Archive"),
            "Archive/Sub/Spec.md"
        )
        XCTAssertNil(
            LeafspanWorkspacePathUtilities.rebasedLocator("Projects/Sub/Spec.md", oldLocator: "Projects", newLocator: nil)
        )

        // Preserves dots inside stem during rename, rejects empty/dot-only stems & null bytes
        XCTAssertEqual(
            LeafspanWorkspacePathUtilities.sanitizedRenameFilename("v1.2 Release Notes", originalFilename: "Draft.md", isFolder: false),
            "v1.2 Release Notes.md"
        )
        XCTAssertEqual(
            LeafspanWorkspacePathUtilities.sanitizedRenameFilename("v1.2.0", originalFilename: "Folder", isFolder: true),
            "v1.2.0"
        )
        XCTAssertNil(
            LeafspanWorkspacePathUtilities.sanitizedRenameFilename(".md", originalFilename: "Draft.md", isFolder: false)
        )
        XCTAssertNil(
            LeafspanWorkspacePathUtilities.sanitizedRenameFilename("  .MD  ", originalFilename: "Draft.md", isFolder: false)
        )
        XCTAssertNil(
            LeafspanWorkspacePathUtilities.sanitizedRenameFilename("..md", originalFilename: "Draft.md", isFolder: false)
        )
        XCTAssertNil(
            LeafspanWorkspacePathUtilities.sanitizedRenameFilename("...md", originalFilename: "Draft.md", isFolder: false)
        )
        XCTAssertEqual(
            LeafspanWorkspacePathUtilities.sanitizedRenameFilename("Clean\0Name", originalFilename: "Draft.md", isFolder: false),
            "CleanName.md"
        )
        XCTAssertEqual(
            LeafspanWorkspacePathUtilities.sanitizedPathComponent("Alpha\0Beta"),
            "AlphaBeta"
        )
    }

    func testWorkspacePathUtilitiesMatchCanonicalAndSymlinkedRoots() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("leafspan-path-utils-\(UUID().uuidString)", isDirectory: true)
        let realRoot = base.appendingPathComponent("real", isDirectory: true)
        let linkRoot = base.appendingPathComponent("link", isDirectory: true)
        let projectsDir = realRoot.appendingPathComponent("Projects", isDirectory: true)
        let subDir = projectsDir.appendingPathComponent("Sub", isDirectory: true)
        let noteURL = subDir.appendingPathComponent("Spec.md")
        try fm.createDirectory(at: subDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }
        try Data("# Spec".utf8).write(to: noteURL)
        try fm.createSymbolicLink(at: linkRoot, withDestinationURL: realRoot)

        let linkProjects = linkRoot.appendingPathComponent("Projects", isDirectory: true)
        let linkArchiveProjects = linkRoot.appendingPathComponent("Archive/Projects", isDirectory: true)
        let canonicalNote = noteURL.resolvingSymlinksInPath()

        XCTAssertTrue(LeafspanWorkspacePathUtilities.isDescendant(canonicalNote, ofFolder: linkProjects))
        XCTAssertFalse(LeafspanWorkspacePathUtilities.isDescendant(linkProjects.resolvingSymlinksInPath(), ofFolder: linkProjects))
        XCTAssertEqual(
            LeafspanWorkspacePathUtilities.relativeLocator(for: canonicalNote, in: linkRoot),
            "Projects/Sub/Spec.md"
        )
        XCTAssertEqual(
            LeafspanWorkspacePathUtilities.rebasedURL(for: canonicalNote, oldRoot: linkProjects, newRoot: linkArchiveProjects)?.standardizedFileURL.path,
            linkArchiveProjects.appendingPathComponent("Sub/Spec.md").standardizedFileURL.path
        )
        XCTAssertNil(
            LeafspanWorkspacePathUtilities.rebasedURL(for: canonicalNote, oldRoot: linkProjects, newRoot: nil)
        )
        XCTAssertNil(
            LeafspanWorkspacePathUtilities.rebasedURL(for: projectsDir.resolvingSymlinksInPath(), oldRoot: linkProjects, newRoot: nil)
        )
    }

    func testBacklinkAndOutlinkScannersExtractNestedBadgeLinks() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("leafspan-nested-links-\(UUID().uuidString)", isDirectory: true)
        let docsDir = root.appendingPathComponent("notes", isDirectory: true)
        let assetsDir = root.appendingPathComponent("assets", isDirectory: true)
        try fm.createDirectory(at: docsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: assetsDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let hubURL = root.appendingPathComponent("Hub.md")
        let specURL = docsDir.appendingPathComponent("Spec.md")
        let thumbURL = assetsDir.appendingPathComponent("thumb.png")
        let innerURL = docsDir.appendingPathComponent("Inner.md")
        let outerURL = docsDir.appendingPathComponent("Outer.md")

        try Data("PNG".utf8).write(to: thumbURL)
        try Data("# Spec".utf8).write(to: specURL)
        try Data("# Inner".utf8).write(to: innerURL)
        try Data("# Outer".utf8).write(to: outerURL)
        try Data("""
        [![diagram](assets/thumb.png)](notes/Spec.md#Overview)
        [Section [Inner](notes/Inner.md) text](notes/Outer.md)
        """.utf8).write(to: hubURL)

        let hubDoc = LeafspanDocument(url: hubURL, kind: .markdown)
        let specDoc = LeafspanDocument(url: specURL, kind: .markdown)
        let thumbDoc = LeafspanDocument(url: thumbURL, kind: .image)
        let innerDoc = LeafspanDocument(url: innerURL, kind: .markdown)
        let outerDoc = LeafspanDocument(url: outerURL, kind: .markdown)
        let candidates = [hubDoc, specDoc, thumbDoc, innerDoc, outerDoc]

        let backlinksToSpec = await LeafspanBacklinkScanner.scan(target: specDoc, candidates: candidates, workspaceRoot: root)
        XCTAssertEqual(backlinksToSpec.map(\.url.lastPathComponent), ["Hub.md"])

        let backlinksToInner = await LeafspanBacklinkScanner.scan(target: innerDoc, candidates: candidates, workspaceRoot: root)
        XCTAssertEqual(backlinksToInner.map(\.url.lastPathComponent), ["Hub.md"])

        let outlinks = await LeafspanOutlinkScanner.scan(source: hubDoc, candidates: candidates, workspaceRoot: root)
        XCTAssertEqual(
            Set(outlinks.documents.map(\.url.lastPathComponent)),
            ["Spec.md", "thumb.png", "Inner.md", "Outer.md"]
        )
    }

    func testBacklinkScannerMatchesWikiAndRelativeLinks() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("leafspan-backlink-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let targetURL = root.appendingPathComponent("System Design.md")
        let citingWikiURL = root.appendingPathComponent("Index.md")
        let citingEncodedURL = root.appendingPathComponent("Reading List.md")
        let unrelatedURL = root.appendingPathComponent("Random.md")

        try Data("# System Design".utf8).write(to: targetURL)
        try Data("See [[System Design#Overview]] for details.".utf8).write(to: citingWikiURL)
        try Data("Read [doc](System%20Design.md) today.".utf8).write(to: citingEncodedURL)
        try Data("Nothing related here.".utf8).write(to: unrelatedURL)

        let targetDoc = LeafspanDocument(url: targetURL, kind: .markdown)
        let candidates = [
            targetDoc,
            LeafspanDocument(url: citingWikiURL, kind: .markdown),
            LeafspanDocument(url: citingEncodedURL, kind: .markdown),
            LeafspanDocument(url: unrelatedURL, kind: .markdown),
        ]
        let hits = await LeafspanBacklinkScanner.scan(target: targetDoc, candidates: candidates)
        let hitPaths = Set(hits.map(\.url.lastPathComponent))
        XCTAssertEqual(hitPaths, ["Index.md", "Reading List.md"])
    }

    func testRebasedSubtreeUpdatesNestedDescendantsAcrossFolderRenameAndMove() {
        let oldFolder = URL(fileURLWithPath: "/tmp/vault/OldFolder", isDirectory: true)
        let newFolder = URL(fileURLWithPath: "/tmp/vault/Archive/NewFolder", isDirectory: true)
        let leafNote = LeafspanDocument(
            url: oldFolder.appendingPathComponent("Sub/DeepNote.md"),
            kind: .markdown
        )
        let leafSketch = LeafspanDocument(
            url: oldFolder.appendingPathComponent("Sub/Diagram.leafnote", isDirectory: true),
            kind: .handwritten
        )
        let subFolder = LeafspanDocument(
            url: oldFolder.appendingPathComponent("Sub", isDirectory: true),
            kind: .folder,
            children: [leafNote, leafSketch]
        )
        let topPDF = LeafspanDocument(
            url: oldFolder.appendingPathComponent("Paper.pdf"),
            kind: .pdf
        )

        let rebased = LeafspanWorkspacePathUtilities.rebasedSubtree(
            [subFolder, topPDF],
            oldRoot: oldFolder,
            newRoot: newFolder
        )

        XCTAssertEqual(rebased.count, 2)
        XCTAssertEqual(rebased[0].url.path, "/tmp/vault/Archive/NewFolder/Sub")
        XCTAssertEqual(rebased[0].children.map(\.url.path), [
            "/tmp/vault/Archive/NewFolder/Sub/DeepNote.md",
            "/tmp/vault/Archive/NewFolder/Sub/Diagram.leafnote",
        ])
        XCTAssertEqual(rebased[1].url.path, "/tmp/vault/Archive/NewFolder/Paper.pdf")
    }

    func testWorkspaceSearchCacheHitsInvalidatesAndPrunesStaleEntries() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("leafspan-search-cache-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let noteA = root.appendingPathComponent("Alpha.md")
        let noteB = root.appendingPathComponent("Beta.md")
        try "Initial quantum cache note".write(to: noteA, atomically: true, encoding: .utf8)
        try "Secondary orbit note".write(to: noteB, atomically: true, encoding: .utf8)

        let docs = [
            LeafspanDocument(url: noteA, kind: .markdown),
            LeafspanDocument(url: noteB, kind: .markdown),
        ]
        let entries = LeafspanSearchEntry.entries(from: docs)
        let cache = LeafspanWorkspaceSearchCache(maxEntries: 100, maxTotalBytes: 1024 * 1024, ttl: 60)

        let first = LeafspanWorkspaceSearch.search(entries: entries, root: root, query: "quantum", cache: cache)
        XCTAssertEqual(first.hits.count, 1)
        XCTAssertEqual(cache.count, 2)
        XCTAssertEqual(cache.hits, 0)
        XCTAssertEqual(cache.misses, 2)

        let second = LeafspanWorkspaceSearch.search(entries: entries, root: root, query: "orbit", cache: cache)
        XCTAssertEqual(second.hits.count, 1)
        XCTAssertEqual(cache.hits, 2)
        XCTAssertEqual(cache.misses, 2)

        // Modify noteA (both size & mtime change) -> invalidates cached entry for noteA
        try "Updated astrophysics payload with longer content".write(to: noteA, atomically: true, encoding: .utf8)
        let third = LeafspanWorkspaceSearch.search(entries: entries, root: root, query: "astrophysics", cache: cache)
        XCTAssertEqual(third.hits.count, 1)
        XCTAssertEqual(cache.misses, 3)

        // Prune deleted/removed file (noteB)
        let pruned = cache.prune(underRoot: root.path, keepingPaths: [noteA.standardizedFileURL.path])
        XCTAssertEqual(pruned, 1)
        XCTAssertEqual(cache.count, 1)

        // TTL expiry cleanup
        let expired = cache.pruneExpired(now: Date().addingTimeInterval(120))
        XCTAssertEqual(expired, 1)
        XCTAssertEqual(cache.count, 0)
        XCTAssertEqual(cache.totalBytes, 0)
    }

    func testIncrementalSearchEntriesReuseUnchangedAndDropDeleted() {
        let urlA = URL(fileURLWithPath: "/tmp/vault/One.md")
        let urlB = URL(fileURLWithPath: "/tmp/vault/Two.md")
        let urlC = URL(fileURLWithPath: "/tmp/vault/Three.md")

        let initial = LeafspanSearchEntry.entries(from: [
            LeafspanDocument(url: urlA, kind: .markdown),
            LeafspanDocument(url: urlB, kind: .markdown),
        ])
        XCTAssertEqual(initial.count, 2)

        let updated = LeafspanSearchEntry.entries(
            from: [
                LeafspanDocument(url: urlA, kind: .markdown),
                LeafspanDocument(url: urlC, kind: .markdown),
            ],
            reusing: initial
        )
        XCTAssertEqual(updated.map(\.item.name), ["One", "Three"])
        XCTAssertEqual(updated.first(where: { $0.item.name == "One" })?.foldedName, initial.first(where: { $0.item.name == "One" })?.foldedName)
    }

    func testOutlinkScannerExtractsWikilinksRelativeLinksAndWebLinks() {
        let root = URL(fileURLWithPath: "/tmp/vault")
        let source = LeafspanDocument(url: root.appendingPathComponent("Index.md"), kind: .markdown)
        let targetNote = LeafspanDocument(url: root.appendingPathComponent("Notes/Alpha.md"), kind: .markdown)
        let targetPDF = LeafspanDocument(url: root.appendingPathComponent("Papers/Paper.pdf"), kind: .pdf)
        let targetSketch = LeafspanDocument(url: root.appendingPathComponent("Sketch.leafnote"), kind: .handwritten)

        let markdown = """
        # Index
        See [[Alpha|Alpha Alias]] and [[Alpha#Section 2]] and ![[Sketch.leafnote#page-1]].
        Also read [Paper p.4](Papers/Paper.pdf#page=4) and [Apple Docs](https://developer.apple.com/documentation).
        Self link [[Index]] should be ignored.
        Bare link: https://example.com/guide.
        """

        let result = LeafspanOutlinkScanner.extract(
            from: markdown,
            source: source,
            candidates: [source, targetNote, targetPDF, targetSketch],
            workspaceRoot: root
        )

        XCTAssertEqual(result.documents.map(\.url.lastPathComponent), ["Alpha.md", "Sketch.leafnote", "Paper.pdf"])
        XCTAssertEqual(result.webLinks.map(\.url.absoluteString), [
            "https://developer.apple.com/documentation",
            "https://example.com/guide",
        ])
        XCTAssertEqual(result.webLinks.first?.label, "Apple Docs")
    }

    func testCommunityThemeStoreImportLoadAndDelete() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-theme-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let store = LeafspanCommunityThemeStore(directoryURL: tempDir.appendingPathComponent("Themes", isDirectory: true))
        let starter = LeafspanCommunityTheme.starterTemplate()
        XCTAssertTrue(starter.isValid)

        let exportedURL = tempDir.appendingPathComponent("starter.leafspan-theme")
        try store.export(starter, to: exportedURL)

        let imported = try store.importFile(exportedURL)
        XCTAssertEqual(imported.id, starter.id)
        XCTAssertEqual(store.installed().map(\.id), [starter.id])
        XCTAssertEqual(store.load(id: starter.id)?.name, starter.name)

        try store.delete(id: starter.id)
        XCTAssertTrue(store.installed().isEmpty)
    }

    func testCommunityThemeStoreRejectsTraversalSymlinksOversizeAndUnknownKeys() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-theme-sec-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let themesDir = tempDir.appendingPathComponent("Themes", isDirectory: true)
        try FileManager.default.createDirectory(at: themesDir, withIntermediateDirectories: true)

        let store = LeafspanCommunityThemeStore(directoryURL: themesDir)
        let starter = LeafspanCommunityTheme.starterTemplate()
        let encoded = try JSONEncoder().encode(starter)

        // Path traversal must not read or delete files outside Themes/
        let outsideFile = tempDir.appendingPathComponent("escape.leafspan-theme")
        try encoded.write(to: outsideFile, options: .atomic)
        XCTAssertNil(store.load(id: "../escape"))
        XCTAssertThrowsError(try store.delete(id: "../escape")) { error in
            XCTAssertEqual(error as? LeafspanCommunityThemeError, .invalidIdentifier)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: outsideFile.path))

        // Unknown top-level keys and oversized payloads must be rejected
        var payload = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        payload["assets"] = ["../../evil"]
        let unknownKeyData = try JSONSerialization.data(withJSONObject: payload)
        XCTAssertThrowsError(try LeafspanCommunityThemeStore.decode(unknownKeyData)) { error in
            XCTAssertEqual(error as? LeafspanCommunityThemeError, .invalidJSON)
        }
        XCTAssertThrowsError(try LeafspanCommunityThemeStore.decode(Data())) { error in
            XCTAssertEqual(error as? LeafspanCommunityThemeError, .invalidJSON)
        }
        XCTAssertThrowsError(try LeafspanCommunityThemeStore.decode(Data(repeating: 65, count: LeafspanCommunityThemeStore.maxBytes + 1))) { error in
            XCTAssertEqual(error as? LeafspanCommunityThemeError, .fileTooLarge)
        }

        // Symlink, directory, unsupported extension, and oversized files must be rejected before decoding
        let symlink = tempDir.appendingPathComponent("linked.leafspan-theme")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: outsideFile)
        XCTAssertThrowsError(try store.importFile(symlink)) { error in
            XCTAssertEqual(error as? LeafspanCommunityThemeError, .invalidFile)
        }

        let directory = tempDir.appendingPathComponent("folder.leafspan-theme", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        XCTAssertThrowsError(try store.importFile(directory)) { error in
            XCTAssertEqual(error as? LeafspanCommunityThemeError, .invalidFile)
        }

        let wrongExt = tempDir.appendingPathComponent("theme.txt")
        try encoded.write(to: wrongExt, options: .atomic)
        XCTAssertThrowsError(try store.importFile(wrongExt)) { error in
            XCTAssertEqual(error as? LeafspanCommunityThemeError, .invalidFile)
        }

        let oversizeFile = tempDir.appendingPathComponent("huge.leafspan-theme")
        try Data(repeating: 65, count: LeafspanCommunityThemeStore.maxBytes + 1).write(to: oversizeFile, options: .atomic)
        XCTAssertThrowsError(try store.importFile(oversizeFile)) { error in
            XCTAssertEqual(error as? LeafspanCommunityThemeError, .fileTooLarge)
        }

        // .json import is supported, while installed() ignores filename/id mismatches
        let jsonImport = tempDir.appendingPathComponent("custom.json")
        try encoded.write(to: jsonImport, options: .atomic)
        let imported = try store.importFile(jsonImport)
        XCTAssertEqual(imported.id, starter.id)

        let mismatched = themesDir.appendingPathComponent("wrong-stem.leafspan-theme")
        try encoded.write(to: mismatched, options: .atomic)
        XCTAssertEqual(store.installed().map(\.id), [starter.id])
    }

    func testCommunityThemeStoreSupportsBOMAndUTF16AndGuardsSymlinkedStoreAndPlaceholders() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory
            .appendingPathComponent("leafspan-theme-hardening-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempDir) }
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let starter = LeafspanCommunityTheme.starterTemplate()
        let encoded = try JSONEncoder().encode(starter)
        let jsonText = try XCTUnwrap(String(data: encoded, encoding: .utf8))

        // UTF-8 BOM and UTF-16LE BOM payloads decode and import cleanly; binary NUL payloads are rejected
        var utf8BOMData = Data([0xEF, 0xBB, 0xBF])
        utf8BOMData.append(contentsOf: jsonText.utf8)
        let utf8BOMDecoded = try LeafspanCommunityThemeStore.decode(utf8BOMData)
        XCTAssertEqual(utf8BOMDecoded.id, starter.id)

        var utf16LEData = Data([0xFF, 0xFE])
        utf16LEData.append(try XCTUnwrap(jsonText.data(using: .utf16LittleEndian)))
        let utf16File = tempDir.appendingPathComponent("utf16-theme.json")
        try utf16LEData.write(to: utf16File, options: .atomic)

        let themesDir = tempDir.appendingPathComponent("Themes", isDirectory: true)
        try fm.createDirectory(at: themesDir, withIntermediateDirectories: true)
        let store = LeafspanCommunityThemeStore(directoryURL: themesDir)
        let importedUTF16 = try store.importFile(utf16File)
        XCTAssertEqual(importedUTF16.id, starter.id)
        XCTAssertEqual(store.load(id: starter.id)?.name, starter.name)

        let binaryPayload = Data("{\"id\":\0\"bad\"}".utf8)
        XCTAssertThrowsError(try LeafspanCommunityThemeStore.decode(binaryPayload)) { error in
            XCTAssertEqual(error as? LeafspanCommunityThemeError, .invalidJSON)
        }

        // Evicted iCloud placeholders must not be read or surfaced
        let evictedPlaceholder = themesDir.appendingPathComponent(".evicted-theme.leafspan-theme.icloud")
        try Data("bplist00".utf8).write(to: evictedPlaceholder, options: .atomic)
        let missingMaterialized = themesDir.appendingPathComponent("evicted-theme.leafspan-theme")
        XCTAssertNil(store.load(id: "evicted-theme"))
        XCTAssertThrowsError(try store.importFile(evictedPlaceholder)) { error in
            XCTAssertEqual(error as? LeafspanCommunityThemeError, .invalidFile)
        }
        XCTAssertThrowsError(try store.importFile(missingMaterialized)) { error in
            XCTAssertEqual(error as? LeafspanCommunityThemeError, .invalidFile)
        }
        XCTAssertEqual(store.installed().map(\.id), [starter.id])

        // Symlinked theme entries inside Themes/ and symlinked export targets must never overwrite or delete outside files
        let outsideFile = tempDir.appendingPathComponent("outside.leafspan-theme")
        try Data("keep-me".utf8).write(to: outsideFile, options: .atomic)
        let linkedStored = themesDir.appendingPathComponent("linked-stored.leafspan-theme")
        try fm.createSymbolicLink(at: linkedStored, withDestinationURL: outsideFile)
        XCTAssertNil(store.load(id: "linked-stored"))
        XCTAssertThrowsError(try store.delete(id: "linked-stored")) { error in
            XCTAssertEqual(error as? LeafspanCommunityThemeError, .invalidFile)
        }
        XCTAssertThrowsError(try store.export(starter, to: linkedStored)) { error in
            XCTAssertEqual(error as? LeafspanCommunityThemeError, .invalidFile)
        }
        XCTAssertEqual(try String(contentsOf: outsideFile, encoding: .utf8), "keep-me")

        // Symlinked Themes directory itself must be rejected
        let realOutsideDir = tempDir.appendingPathComponent("OutsideThemes", isDirectory: true)
        try fm.createDirectory(at: realOutsideDir, withIntermediateDirectories: true)
        try encoded.write(
            to: realOutsideDir.appendingPathComponent("\(starter.id).leafspan-theme"),
            options: .atomic
        )
        let symlinkedThemesDir = tempDir.appendingPathComponent("LinkedThemes", isDirectory: true)
        try fm.createSymbolicLink(at: symlinkedThemesDir, withDestinationURL: realOutsideDir)
        let symlinkedStore = LeafspanCommunityThemeStore(directoryURL: symlinkedThemesDir)
        XCTAssertTrue(symlinkedStore.installed().isEmpty)
        XCTAssertNil(symlinkedStore.load(id: starter.id))
        XCTAssertThrowsError(try symlinkedStore.importFile(utf16File)) { error in
            XCTAssertEqual(error as? LeafspanCommunityThemeError, .invalidFile)
        }
    }

    func testSanitizeSnippetMarkdownStripsLinksHeadingsAndWikiFragments() {
        XCTAssertEqual(
            LeafspanWorkspaceSearch.sanitizeSnippetMarkdown("## Intro [[folder/Target|Alias]] and [[dir/Note]]"),
            "Intro Alias and Note"
        )
        XCTAssertEqual(
            LeafspanWorkspaceSearch.sanitizeSnippetMarkdown("See [Docs](https://example.com/guide) and ### **Bold** `code` __item__"),
            "See Docs and Bold code item"
        )
        XCTAssertEqual(
            LeafspanWorkspaceSearch.sanitizeSnippetMarkdown("Truncated [Guide](https://example.com/part"),
            "Truncated Guide"
        )
        XCTAssertEqual(
            LeafspanWorkspaceSearch.sanitizeSnippetMarkdown("Trailing [[notes/Design|Draft"),
            "Trailing Draft"
        )
        XCTAssertEqual(
            LeafspanWorkspaceSearch.sanitizeSnippetMarkdown("Trailing [[notes/Design"),
            "Trailing Design"
        )
        XCTAssertEqual(
            LeafspanWorkspaceSearch.sanitizeSnippetMarkdown("##### Heading   with   spacing"),
            "Heading with spacing"
        )
    }

    func testBacklinkScannerIsolatesCodeBlocksFrontmatterSubstringsAndFolderPaths() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("leafspan-backlink-edge-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root.appendingPathComponent("Work", isDirectory: true), withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appendingPathComponent("Personal", isDirectory: true), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let workSpec = root.appendingPathComponent("Work/Spec.md")
        let personalSpec = root.appendingPathComponent("Personal/Spec.md")
        let codeAndProse = root.appendingPathComponent("FalsePositives.md")
        let folderLink = root.appendingPathComponent("Work/Index.md")
        let encodedLink = root.appendingPathComponent("Personal/Notes.md")

        try "# Work Spec".write(to: workSpec, atomically: true, encoding: .utf8)
        try "# Personal Spec".write(to: personalSpec, atomically: true, encoding: .utf8)

        let falsePositiveContent = """
        \u{FEFF}---\r
        title: Notes\r
        related: "[[Spec]]"\r
        ---\r
        Plain prose mentioning MySpec.md or Spec.md without a link.\r
        Inline code `[[Spec]]` and ``[doc](Spec.md)`` should be ignored.\r
        Escaped \\[[Spec]] and \\[doc](Spec.md) should be ignored.\r
        ````markdown\r
        ```md\r
        [[Work/Spec]]\r
        [spec](Spec.md)\r
        ```\r
        ````\r
        """
        try Data(falsePositiveContent.utf8).write(to: codeAndProse)
        try "See [[Work/Spec | Architecture]] and [local](./Spec.md).".write(to: folderLink, atomically: true, encoding: .utf8)
        try "Check [personal](../Personal/Spec) and [also](<../Personal/Spec.md#goals>).".write(to: encodedLink, atomically: true, encoding: .utf8)

        let workSpecDoc = LeafspanDocument(url: workSpec, kind: .markdown)
        let personalSpecDoc = LeafspanDocument(url: personalSpec, kind: .markdown)
        let candidates = [
            workSpecDoc,
            personalSpecDoc,
            LeafspanDocument(url: codeAndProse, kind: .markdown),
            LeafspanDocument(url: folderLink, kind: .markdown),
            LeafspanDocument(url: encodedLink, kind: .markdown),
        ]

        let workHits = await LeafspanBacklinkScanner.scan(target: workSpecDoc, candidates: candidates)
        XCTAssertEqual(Set(workHits.map(\.url.lastPathComponent)), ["Index.md"])

        let personalHits = await LeafspanBacklinkScanner.scan(target: personalSpecDoc, candidates: candidates)
        XCTAssertEqual(Set(personalHits.map(\.url.lastPathComponent)), ["Notes.md"])
    }

    func testOutlinkScannerHandlesCodeIsolationBalancedParensAngleBracketsAndSchemes() {
        let root = URL(fileURLWithPath: "/tmp/vault")
        let source = LeafspanDocument(url: root.appendingPathComponent("Index.md"), kind: .markdown)
        let specDoc = LeafspanDocument(url: root.appendingPathComponent("Docs/Spec_(v1).md"), kind: .markdown)
        let csharpDoc = LeafspanDocument(url: root.appendingPathComponent("Docs/C#.md"), kind: .markdown)
        let telDoc = LeafspanDocument(url: root.appendingPathComponent("12345.md"), kind: .markdown)

        let markdown = """
        \u{FEFF}---\r
        title: Index\r
        url: https://ignored-frontmatter.example.com\r
        ---\r
        Inline `[[Spec_(v1)]] https://ignored-inline.example.com` and \\[[Spec_(v1)]].\r
        ```md\r
        [Ignored](Docs/Spec_(v1).md)\r
        https://ignored-fence.example.com\r
        ```\r
        Real docs: [Spec](<Docs/Spec_(v1).md#top> "Spec Title") and [C#](Docs/C%23.md#intro).\r
        Non-local schemes: [Call](tel:12345) and [Mail](mailto:12345@example.com).\r
        Web links: [Wiki](https://en.wikipedia.org/wiki/Markdown_(markup)), <https://example.com/auto>, (https://example.com/paren), and https://en.wikipedia.org/wiki/Foo_(bar).\r
        """

        let result = LeafspanOutlinkScanner.extract(
            from: markdown,
            source: source,
            candidates: [source, specDoc, csharpDoc, telDoc],
            workspaceRoot: root
        )

        XCTAssertEqual(result.documents.map(\.url.lastPathComponent), ["Spec_(v1).md", "C#.md"])
        XCTAssertEqual(result.webLinks.map(\.url.absoluteString), [
            "https://en.wikipedia.org/wiki/Markdown_(markup)",
            "https://example.com/auto",
            "https://example.com/paren",
            "https://en.wikipedia.org/wiki/Foo_(bar)",
        ])
    }

    func testWorkspaceSearchSupportsSymlinkedWorkspaceRootWithScannedCanonicalEntries() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("LeafspanSearchSymlink-\(UUID().uuidString)", isDirectory: true)
        let realRoot = base.appendingPathComponent("RealVault", isDirectory: true)
        let linkRoot = base.appendingPathComponent("VaultLink", isDirectory: true)
        let sub = realRoot.appendingPathComponent("Research", isDirectory: true)
        let outside = base.appendingPathComponent("Outside", isDirectory: true)
        try fm.createDirectory(at: sub, withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: linkRoot, withDestinationURL: realRoot)
        defer { try? fm.removeItem(at: base) }

        let note = sub.appendingPathComponent("Architecture.md")
        try "Body token: SYMLINK_ROOT_VERIFIED".write(to: note, atomically: true, encoding: .utf8)

        let outsideNote = outside.appendingPathComponent("Secret.md")
        try "SYMLINK_ROOT_VERIFIED".write(to: outsideNote, atomically: true, encoding: .utf8)
        let escapeSymlink = realRoot.appendingPathComponent("Escape.md")
        try fm.createSymbolicLink(at: escapeSymlink, withDestinationURL: outsideNote)

        let scanned = try LeafspanWorkspaceScanner.scan(root: linkRoot)
        let entries = LeafspanSearchEntry.entries(from: scanned) + [
            LeafspanSearchEntry(
                item: LeafspanSearchDocument(url: escapeSymlink, name: "Escape", isMarkdown: true),
                insertionOrder: 99
            )
        ]

        let bodyResult = LeafspanWorkspaceSearch.search(entries: entries, root: linkRoot, query: "SYMLINK_ROOT_VERIFIED")
        XCTAssertEqual(bodyResult.hits.map(\.title), ["Architecture"])

        let pathResult = LeafspanWorkspaceSearch.search(entries: entries, root: linkRoot, query: "Research Architecture", searchBodies: false)
        XCTAssertEqual(pathResult.hits.map(\.title), ["Architecture"])

        // Unsaved draft opened via symlinked root still overrides canonical scanned disk file.
        let draftSymlinkURL = linkRoot.appendingPathComponent("Research/Architecture.md")
        let draftResult = LeafspanWorkspaceSearch.search(
            entries: entries,
            root: linkRoot,
            query: "UNSAVED_DRAFT_SYMLINK_TOKEN",
            draftURL: draftSymlinkURL,
            draft: "Live draft UNSAVED_DRAFT_SYMLINK_TOKEN"
        )
        XCTAssertEqual(draftResult.hits.map(\.title), ["Architecture"])
        XCTAssertTrue(draftResult.hits.first?.snippet?.contains("UNSAVED_DRAFT_SYMLINK_TOKEN") == true)

        // Merging local and remote hits deduplicates across symlinked vs canonical paths.
        let localHit = LeafspanSearchHit(
            documentId: "workspace:\(draftSymlinkURL.path)",
            chunkId: nil,
            title: "Architecture",
            uri: draftSymlinkURL.path,
            sourceType: "local",
            snippet: "local",
            score: nil,
            headingPath: nil
        )
        let remoteHit = LeafspanSearchHit(
            documentId: "remote-1",
            chunkId: "c1",
            title: "Architecture",
            uri: note.standardizedFileURL.path,
            sourceType: "managed",
            snippet: "managed",
            score: 0.9,
            headingPath: nil
        )
        let merged = LeafspanWorkspaceSearch.merging(local: [localHit], remote: [remoteHit])
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged.first?.sourceType, "managed")

        // Search cache invalidate and prune work across symlinked vs canonical root aliases.
        let cache = LeafspanWorkspaceSearchCache()
        _ = LeafspanWorkspaceSearch.search(
            entries: entries,
            root: linkRoot,
            query: "SYMLINK_ROOT_VERIFIED",
            cache: cache
        )
        XCTAssertEqual(cache.count, 1)
        let prunedKeep = cache.prune(underRoot: linkRoot.path, keepingPaths: [draftSymlinkURL.path])
        XCTAssertEqual(prunedKeep, 0)
        XCTAssertEqual(cache.count, 1)
        cache.invalidate(path: draftSymlinkURL.path)
        XCTAssertEqual(cache.count, 0)

        _ = LeafspanWorkspaceSearch.search(
            entries: entries,
            root: linkRoot,
            query: "SYMLINK_ROOT_VERIFIED",
            cache: cache
        )
        XCTAssertEqual(cache.count, 1)
        let prunedRemoved = cache.prune(underRoot: linkRoot.path, keepingPaths: [])
        XCTAssertEqual(prunedRemoved, 1)
        XCTAssertEqual(cache.count, 0)

        _ = LeafspanWorkspaceSearch.search(
            entries: entries,
            root: linkRoot,
            query: "SYMLINK_ROOT_VERIFIED",
            cache: cache
        )
        XCTAssertEqual(cache.count, 1)
        cache.invalidateSubtree(path: linkRoot.appendingPathComponent("Research").path)
        XCTAssertEqual(cache.count, 0)
    }

    func testWorkspaceSearchDecodesUTF16AndUTF8BOMNotesAndSkipsBinaryDisguisedMarkdown() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("LeafspanSearchEncoding-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let utf16LENote = root.appendingPathComponent("NotesLE.md")
        let utf16BENote = root.appendingPathComponent("NotesBE.md")
        let utf8BOMNote = root.appendingPathComponent("NotesBOM.md")
        let binaryNote = root.appendingPathComponent("Corrupt.md")

        let leData = LeafspanTextEncodingPolicy.encode("UTF16_LE_TOKEN 中文笔记", encoding: .utf16LittleEndian)
        let beData = LeafspanTextEncodingPolicy.encode("UTF16_BE_TOKEN 笔记", encoding: .utf16BigEndian)
        let bomData = LeafspanTextEncodingPolicy.encode("UTF8_BOM_TOKEN hello", encoding: .utf8BOM)
        let binData = Data([0x41, 0x00, 0x42, 0x43]) + Data("UTF_SHARED_TOKEN".utf8)

        try leData.write(to: utf16LENote)
        try beData.write(to: utf16BENote)
        try bomData.write(to: utf8BOMNote)
        try binData.write(to: binaryNote)

        let entries = LeafspanSearchEntry.entries(from: [
            LeafspanDocument(url: utf16LENote, kind: .markdown),
            LeafspanDocument(url: utf16BENote, kind: .markdown),
            LeafspanDocument(url: utf8BOMNote, kind: .markdown),
            LeafspanDocument(url: binaryNote, kind: .markdown)
        ])

        let leResult = LeafspanWorkspaceSearch.search(entries: entries, root: root, query: "UTF16_LE_TOKEN")
        XCTAssertEqual(leResult.hits.map(\.title), ["NotesLE"])

        let beResult = LeafspanWorkspaceSearch.search(entries: entries, root: root, query: "UTF16_BE_TOKEN")
        XCTAssertEqual(beResult.hits.map(\.title), ["NotesBE"])

        let bomResult = LeafspanWorkspaceSearch.search(entries: entries, root: root, query: "UTF8_BOM_TOKEN")
        XCTAssertEqual(bomResult.hits.map(\.title), ["NotesBOM"])
        XCTAssertFalse(bomResult.hits.first?.snippet?.contains("\u{FEFF}") ?? true)

        let binResult = LeafspanWorkspaceSearch.search(entries: entries, root: root, query: "UTF_SHARED_TOKEN")
        XCTAssertTrue(binResult.hits.isEmpty)
    }

    func testBacklinkAndOutlinkScannersDecodeUTF16AndBOMAndGuardSymlinksAndPlaceholders() async throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("LeafspanLinkScannerHardening-\(UUID().uuidString)", isDirectory: true)
        let realRoot = base.appendingPathComponent("RealVault", isDirectory: true)
        let linkRoot = base.appendingPathComponent("VaultLink", isDirectory: true)
        let sub = realRoot.appendingPathComponent("Docs", isDirectory: true)
        let outside = base.appendingPathComponent("Outside", isDirectory: true)
        try fm.createDirectory(at: sub, withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: linkRoot, withDestinationURL: realRoot)
        defer { try? fm.removeItem(at: base) }

        let targetReal = sub.appendingPathComponent("Target.md")
        let targetViaLink = linkRoot.appendingPathComponent("Docs/Target.md")
        try LeafspanTextEncodingPolicy.encode(
            "# Target\nSelf link [self](./Target.md) and [[Target]] should never match self.",
            encoding: .utf8
        ).write(to: targetReal)

        let utf16LERef = realRoot.appendingPathComponent("RefLE.md")
        let utf16BERef = realRoot.appendingPathComponent("RefBE.md")
        let utf8BOMRef = sub.appendingPathComponent("RefBOM.md")
        let binaryRef = realRoot.appendingPathComponent("Binary.md")

        try LeafspanTextEncodingPolicy.encode(
            "See [target](Docs/Target.md) and https://example.com/le",
            preservingLineEnding: .crlf,
            encoding: .utf16LittleEndian
        ).write(to: utf16LERef)
        try LeafspanTextEncodingPolicy.encode(
            "Wiki [[Target]]",
            preservingLineEnding: .cr,
            encoding: .utf16BigEndian
        ).write(to: utf16BERef)
        try LeafspanTextEncodingPolicy.encode(
            "Relative [same](./Target.md) and [up](../RefLE.md)",
            encoding: .utf8BOM
        ).write(to: utf8BOMRef)
        try (Data([0x41, 0x00, 0x42]) + Data("[[Target]]".utf8)).write(to: binaryRef)

        let outsideSecret = outside.appendingPathComponent("Secret.md")
        try Data("Links to [[Target]]".utf8).write(to: outsideSecret)
        let symlinkFile = realRoot.appendingPathComponent("Escape.md")
        try fm.createSymbolicLink(at: symlinkFile, withDestinationURL: outsideSecret)

        let linkedDir = realRoot.appendingPathComponent("LinkedSub", isDirectory: true)
        try fm.createSymbolicLink(at: linkedDir, withDestinationURL: outside)
        let insideLinkedDir = linkedDir.appendingPathComponent("Secret.md")

        let evictedPlaceholder = realRoot.appendingPathComponent(".Evicted.md.icloud")
        try Data("bplist00".utf8).write(to: evictedPlaceholder)
        let evictedVirtualDoc = realRoot.appendingPathComponent("Evicted.md")

        let scannedTree = try LeafspanWorkspaceScanner.scan(root: linkRoot)
        func flatten(_ docs: [LeafspanDocument]) -> [LeafspanDocument] {
            docs.flatMap { $0.kind == .folder ? flatten($0.children) : [$0] }
        }
        let candidates = flatten(scannedTree) + [
            LeafspanDocument(url: symlinkFile, kind: .markdown),
            LeafspanDocument(url: insideLinkedDir, kind: .markdown),
            LeafspanDocument(url: evictedVirtualDoc, kind: .markdown),
        ]

        // BacklinkScanner: target via symlinked root aligns with canonical scanned candidates,
        // decodes UTF-16LE/BE & UTF-8 BOM, excludes self, and skips binary/symlinks/placeholders.
        let backlinks = await LeafspanBacklinkScanner.scan(
            target: LeafspanDocument(url: targetViaLink, kind: .markdown),
            candidates: candidates,
            workspaceRoot: linkRoot
        )
        XCTAssertEqual(Set(backlinks.map(\.url.lastPathComponent)), ["RefLE.md", "RefBE.md", "RefBOM.md"])

        // Custom readContent is never invoked for symlinks, outside-contained paths, or .icloud placeholders.
        final class VisitedPaths: @unchecked Sendable {
            private let lock = NSLock()
            var paths: [String] = []
            func append(_ path: String) {
                lock.lock()
                paths.append(path)
                lock.unlock()
            }
        }
        let visited = VisitedPaths()
        _ = await LeafspanBacklinkScanner.scan(
            target: LeafspanDocument(url: targetViaLink, kind: .markdown),
            candidates: [
                LeafspanDocument(url: symlinkFile, kind: .markdown),
                LeafspanDocument(url: insideLinkedDir, kind: .markdown),
                LeafspanDocument(url: evictedVirtualDoc, kind: .markdown),
            ],
            workspaceRoot: linkRoot,
            readContent: { url in
                visited.append(url.path)
                return "[[Target]]"
            }
        )
        XCTAssertTrue(visited.paths.isEmpty)

        // OutlinkScanner: decodes UTF-16LE/BOM sources, aligns symlinked root paths, and skips symlinks/placeholders.
        let outlinksLE = await LeafspanOutlinkScanner.scan(
            source: LeafspanDocument(url: linkRoot.appendingPathComponent("RefLE.md"), kind: .markdown),
            candidates: candidates,
            workspaceRoot: linkRoot
        )
        XCTAssertEqual(outlinksLE.documents.map(\.url.lastPathComponent), ["Target.md"])
        XCTAssertEqual(outlinksLE.webLinks.map(\.url.absoluteString), ["https://example.com/le"])

        let outlinksBOM = await LeafspanOutlinkScanner.scan(
            source: LeafspanDocument(url: linkRoot.appendingPathComponent("Docs/RefBOM.md"), kind: .markdown),
            candidates: candidates,
            workspaceRoot: linkRoot
        )
        XCTAssertEqual(Set(outlinksBOM.documents.map(\.url.lastPathComponent)), ["Target.md", "RefLE.md"])

        let selfOutlinks = await LeafspanOutlinkScanner.scan(
            source: LeafspanDocument(url: targetViaLink, kind: .markdown),
            candidates: candidates,
            workspaceRoot: linkRoot
        )
        XCTAssertTrue(selfOutlinks.documents.isEmpty)

        let symlinkOutlinks = await LeafspanOutlinkScanner.scan(
            source: LeafspanDocument(url: symlinkFile, kind: .markdown),
            candidates: candidates,
            workspaceRoot: linkRoot
        )
        XCTAssertTrue(symlinkOutlinks.isEmpty)

        let evictedOutlinks = await LeafspanOutlinkScanner.scan(
            source: LeafspanDocument(url: evictedVirtualDoc, kind: .markdown),
            candidates: candidates,
            workspaceRoot: linkRoot,
            readContent: { _ in
                XCTFail("Custom reader must not run for evicted placeholder")
                return "[[Target]]"
            }
        )
        XCTAssertTrue(evictedOutlinks.isEmpty)
    }
}
