import Foundation
import LeafspanShared
import PDFKit
import XCTest

final class PDFSearchNavigatorTests: XCTestCase {
    func testExtractPageNumberParsesExtractorMarkerAndFallbackFormats() {
        XCTAssertEqual(LeafspanPDFSearchNavigator.extractPageNumber(fromSnippet: "[Page 7]\nLocal-first knowledge"), 7)
        XCTAssertEqual(LeafspanPDFSearchNavigator.extractPageNumber(fromSnippet: "...context [Page 14] more text..."), 14)
        XCTAssertEqual(LeafspanPDFSearchNavigator.extractPageNumber(fromSnippet: "/Papers/Guide.pdf#page=3&sel=0.1"), 3)
        XCTAssertEqual(LeafspanPDFSearchNavigator.extractPageNumber(fromSnippet: "See quote on p. 9 for details"), 9)
        XCTAssertNil(LeafspanPDFSearchNavigator.extractPageNumber(fromSnippet: "No page indicator here"))
        XCTAssertNil(LeafspanPDFSearchNavigator.extractPageNumber(fromSnippet: "[Page 0] invalid"))
    }

    func testSearchPagesAndWorkspacePDFsLocateExactPagesInRuntimeSamplePDF() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-pdf-search-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let pdfData = try LeafspanStarterGuideKit.generateSamplePDFData(isChinese: false)
        let pdfURL = root.appendingPathComponent("Leafspan-Sample.pdf")
        try pdfData.write(to: pdfURL)

        let doc = try XCTUnwrap(PDFDocument(data: pdfData))
        let page1Matches = LeafspanPDFSearchNavigator.searchPages(query: "local-first", in: doc)
        XCTAssertEqual(page1Matches.first?.page, 1)
        XCTAssertTrue(page1Matches.first?.snippet.hasPrefix("[Page 1]") == true)

        // Page 2 of the starter sample PDF covers citations & jump-back workflow.
        let page2Match = LeafspanPDFSearchNavigator.findFirstMatchingPage(for: "jump-back", in: doc)
            ?? LeafspanPDFSearchNavigator.findFirstMatchingPage(for: "citation", in: doc)
        XCTAssertNotNil(page2Match)

        let entry = LeafspanSearchEntry(item: LeafspanSearchDocument(url: pdfURL, name: "Leafspan-Sample", isMarkdown: false), insertionOrder: 0)
        let hits = LeafspanPDFSearchNavigator.searchWorkspacePDFs(
            entries: [entry],
            root: root,
            query: "local-first"
        )
        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits[0].title, "Leafspan-Sample")
        XCTAssertEqual(LeafspanPDFSearchNavigator.extractPageNumber(fromSnippet: hits[0].snippet ?? ""), 1)
    }

    func testPageMatchNormalizesIDAndSearchWorkspaceRespectsBoundsAndExclusions() throws {
        let clamped = LeafspanPDFPageMatch(page: 0, snippet: "sample", matchCount: 0)
        XCTAssertEqual(clamped.page, 1)
        XCTAssertEqual(clamped.id, "p-1")
        XCTAssertEqual(clamped.matchCount, 1)

        XCTAssertEqual(LeafspanPDFSearchNavigator.extractPageNumber(fromSnippet: "  [page   12]\r\n"), 12)
        XCTAssertEqual(LeafspanPDFSearchNavigator.extractPageNumber(fromSnippet: "file.pdf#PAGE=5"), 5)
        XCTAssertEqual(LeafspanPDFSearchNavigator.extractPageNumber(fromSnippet: "p.4"), 4)
        XCTAssertNil(LeafspanPDFSearchNavigator.extractPageNumber(fromSnippet: "   \n\t  "))

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-pdf-bounds-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let pdfData = try LeafspanStarterGuideKit.generateSamplePDFData(isChinese: false)
        let pdfURL = root.appendingPathComponent("Bounded-Sample.pdf")
        try pdfData.write(to: pdfURL)

        XCTAssertNil(LeafspanPDFSearchNavigator.findFirstMatchingPage(for: "local-first", in: pdfURL, maxFileSizeBytes: 0))
        XCTAssertNil(LeafspanPDFSearchNavigator.findFirstMatchingPage(for: "local-first", in: pdfURL, maxPages: 0))

        let entry = LeafspanSearchEntry(item: LeafspanSearchDocument(url: pdfURL, name: "Bounded-Sample", isMarkdown: false), insertionOrder: 0)
        XCTAssertTrue(LeafspanPDFSearchNavigator.searchWorkspacePDFs(entries: [entry], root: root, query: "local-first", maxFileSizeBytes: 0).isEmpty)
        XCTAssertTrue(LeafspanPDFSearchNavigator.searchWorkspacePDFs(entries: [entry], root: root, query: "local-first", maxPagesPerPDF: 0).isEmpty)
        XCTAssertTrue(LeafspanPDFSearchNavigator.searchWorkspacePDFs(entries: [entry], root: root, query: "local-first", excludingURIs: [pdfURL.standardizedFileURL.path]).isEmpty)

        // Unstandardized exclusion path should still exclude the matching PDF.
        let unstandardizedPath = root.appendingPathComponent("sub").appendingPathComponent("..").appendingPathComponent("Bounded-Sample.pdf").path
        XCTAssertTrue(LeafspanPDFSearchNavigator.searchWorkspacePDFs(entries: [entry], root: root, query: "local-first", excludingURIs: [unstandardizedPath]).isEmpty)

        // Directory named *.pdf must be skipped rather than treated as a regular PDF file.
        let dirPDF = root.appendingPathComponent("Folder.pdf", isDirectory: true)
        try FileManager.default.createDirectory(at: dirPDF, withIntermediateDirectories: true)
        XCTAssertNil(LeafspanPDFSearchNavigator.findFirstMatchingPage(for: "local-first", in: dirPDF))
        let dirEntry = LeafspanSearchEntry(item: LeafspanSearchDocument(url: dirPDF, name: "Folder", isMarkdown: false), insertionOrder: 1)
        XCTAssertTrue(LeafspanPDFSearchNavigator.searchWorkspacePDFs(entries: [dirEntry], root: root, query: "local-first").isEmpty)
    }

    func testSearchPagesNormalizesWhitespaceInPhraseQuery() throws {
        let pdfData = try LeafspanStarterGuideKit.generateSamplePDFData(isChinese: false)
        let doc = try XCTUnwrap(PDFDocument(data: pdfData))
        let matches = LeafspanPDFSearchNavigator.searchPages(query: "  local-first\n\t ", in: doc)
        XCTAssertEqual(matches.first?.page, 1)
    }

    func testFileURLExclusionAndSymlinkEscapeAndLockedPDFGuards() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-pdf-hardening-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("vault", isDirectory: true)
        let outside = base.appendingPathComponent("outside", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let pdfData = try LeafspanStarterGuideKit.generateSamplePDFData(isChinese: false)
        let insidePDF = root.appendingPathComponent("Inside.pdf")
        let outsidePDF = outside.appendingPathComponent("Secret.pdf")
        try pdfData.write(to: insidePDF)
        try pdfData.write(to: outsidePDF)

        // file:// exclusion URI should exclude the matching PDF.
        let insideEntry = LeafspanSearchEntry(item: LeafspanSearchDocument(url: insidePDF, name: "Inside", isMarkdown: false), insertionOrder: 0)
        XCTAssertTrue(
            LeafspanPDFSearchNavigator.searchWorkspacePDFs(
                entries: [insideEntry],
                root: root,
                query: "local-first",
                excludingURIs: [insidePDF.standardizedFileURL.absoluteString]
            ).isEmpty
        )

        // Symlink inside vault pointing outside vault must be rejected.
        let symlinkPDF = root.appendingPathComponent("Escape.pdf")
        try FileManager.default.createSymbolicLink(at: symlinkPDF, withDestinationURL: outsidePDF)
        let symlinkEntry = LeafspanSearchEntry(item: LeafspanSearchDocument(url: symlinkPDF, name: "Escape", isMarkdown: false), insertionOrder: 1)
        XCTAssertTrue(
            LeafspanPDFSearchNavigator.searchWorkspacePDFs(
                entries: [symlinkEntry],
                root: root,
                query: "local-first"
            ).isEmpty
        )

        // Locked PDF must return no matches without crashing.
        let unlockedDoc = try XCTUnwrap(PDFDocument(data: pdfData))
        let lockedURL = root.appendingPathComponent("Locked.pdf")
        let written = unlockedDoc.write(to: lockedURL, withOptions: [
            .userPasswordOption: "user-secret",
            .ownerPasswordOption: "owner-secret"
        ])
        XCTAssertTrue(written)
        let lockedDoc = try XCTUnwrap(PDFDocument(url: lockedURL))
        XCTAssertTrue(lockedDoc.isLocked)
        XCTAssertTrue(LeafspanPDFSearchNavigator.searchPages(query: "local-first", in: lockedDoc).isEmpty)
        XCTAssertNil(LeafspanPDFSearchNavigator.findFirstMatchingPage(for: "local-first", in: lockedURL))
    }

    func testCancelledTaskReturnsEmptyResults() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-pdf-cancel-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let pdfData = try LeafspanStarterGuideKit.generateSamplePDFData(isChinese: false)
        let pdfURL = root.appendingPathComponent("Cancel-Sample.pdf")
        try pdfData.write(to: pdfURL)
        let entry = LeafspanSearchEntry(item: LeafspanSearchDocument(url: pdfURL, name: "Cancel-Sample", isMarkdown: false), insertionOrder: 0)

        let task = Task { () -> (Int?, [LeafspanSearchHit]) in
            withUnsafeCurrentTask { $0?.cancel() }
            let page = LeafspanPDFSearchNavigator.findFirstMatchingPage(for: "local-first", in: pdfURL)
            let hits = LeafspanPDFSearchNavigator.searchWorkspacePDFs(entries: [entry], root: root, query: "local-first")
            return (page, hits)
        }
        let (page, hits) = await task.value
        XCTAssertNil(page)
        XCTAssertTrue(hits.isEmpty)
    }

    func testNonFileURLAndCaseInsensitiveFileSchemeExclusionGuards() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-pdf-scheme-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let pdfData = try LeafspanStarterGuideKit.generateSamplePDFData(isChinese: false)
        let pdfURL = root.appendingPathComponent("Scheme-Sample.pdf")
        try pdfData.write(to: pdfURL)

        let remoteURL = try XCTUnwrap(URL(string: "https://example.com/Scheme-Sample.pdf"))
        XCTAssertNil(LeafspanPDFSearchNavigator.findFirstMatchingPage(for: "local-first", in: remoteURL))

        let remoteEntry = LeafspanSearchEntry(
            item: LeafspanSearchDocument(url: remoteURL, name: "Remote", isMarkdown: false),
            insertionOrder: 0
        )
        XCTAssertTrue(
            LeafspanPDFSearchNavigator.searchWorkspacePDFs(
                entries: [remoteEntry],
                root: root,
                query: "local-first"
            ).isEmpty
        )

        let uppercaseFileURI = pdfURL.standardizedFileURL.absoluteString.replacingOccurrences(
            of: "file://",
            with: "FILE://"
        )
        let localEntry = LeafspanSearchEntry(
            item: LeafspanSearchDocument(url: pdfURL, name: "Scheme-Sample", isMarkdown: false),
            insertionOrder: 1
        )
        XCTAssertTrue(
            LeafspanPDFSearchNavigator.searchWorkspacePDFs(
                entries: [localEntry],
                root: root,
                query: "local-first",
                excludingURIs: [uppercaseFileURI]
            ).isEmpty
        )
    }

    func testCanonicalizedExclusionMatchesSymlinkedRootAlias() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-pdf-symroot-\(UUID().uuidString)", isDirectory: true)
        let realRoot = base.appendingPathComponent("real-vault", isDirectory: true)
        let aliasRoot = base.appendingPathComponent("alias-vault", isDirectory: true)
        try FileManager.default.createDirectory(at: realRoot, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: aliasRoot, withDestinationURL: realRoot)
        defer { try? FileManager.default.removeItem(at: base) }

        let pdfData = try LeafspanStarterGuideKit.generateSamplePDFData(isChinese: false)
        let realPDF = realRoot.appendingPathComponent("Alias-Sample.pdf")
        try pdfData.write(to: realPDF)
        let aliasPDF = aliasRoot.appendingPathComponent("Alias-Sample.pdf")

        let entry = LeafspanSearchEntry(
            item: LeafspanSearchDocument(url: aliasPDF, name: "Alias-Sample", isMarkdown: false),
            insertionOrder: 0
        )

        // Excluding via canonical path must suppress the hit found under the symlinked root alias.
        XCTAssertTrue(
            LeafspanPDFSearchNavigator.searchWorkspacePDFs(
                entries: [entry],
                root: aliasRoot,
                query: "local-first",
                excludingURIs: [realPDF.standardizedFileURL.resolvingSymlinksInPath().path]
            ).isEmpty
        )

        // Excluding via padded file:// URI targeting canonical path must also suppress it.
        let paddedFileURI = "  " + realPDF.standardizedFileURL.absoluteString + "\n"
        XCTAssertTrue(
            LeafspanPDFSearchNavigator.searchWorkspacePDFs(
                entries: [entry],
                root: aliasRoot,
                query: "local-first",
                excludingURIs: [paddedFileURI]
            ).isEmpty
        )
    }

    func testSingleIdeographQuerySearchesWorkspacePDFsWhileSingleLatinOrPunctuationIsGated() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-pdf-cjk-single-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let pdfData = try LeafspanStarterGuideKit.generateSamplePDFData(isChinese: true)
        let pdfURL = root.appendingPathComponent("Chinese-Sample.pdf")
        try pdfData.write(to: pdfURL)

        let entry = LeafspanSearchEntry(
            item: LeafspanSearchDocument(url: pdfURL, name: "Chinese-Sample", isMarkdown: false),
            insertionOrder: 0
        )

        // Single Han ideograph appearing only on page 2 ("碎" in "从碎片划线到结构化知识沉淀") must match page 2.
        let ideographHits = LeafspanPDFSearchNavigator.searchWorkspacePDFs(
            entries: [entry],
            root: root,
            query: "  碎\n "
        )
        XCTAssertEqual(ideographHits.count, 1)
        XCTAssertEqual(ideographHits[0].title, "Chinese-Sample")
        XCTAssertEqual(LeafspanPDFSearchNavigator.extractPageNumber(fromSnippet: ideographHits[0].snippet ?? ""), 2)

        // Single ASCII letter or single punctuation character must remain gated to avoid noisy full-PDF scans.
        XCTAssertTrue(LeafspanPDFSearchNavigator.searchWorkspacePDFs(entries: [entry], root: root, query: "P").isEmpty)
        XCTAssertTrue(LeafspanPDFSearchNavigator.searchWorkspacePDFs(entries: [entry], root: root, query: "，").isEmpty)
    }

    func testFindFirstMatchingPageRejectsSymlinksOutsidePathsEmptyFilesAndEvictedPlaceholders() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-pdf-nav-guards-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("vault", isDirectory: true)
        let aliasRoot = base.appendingPathComponent("alias-vault", isDirectory: true)
        let outside = base.appendingPathComponent("outside", isDirectory: true)
        let symlinkSubdir = root.appendingPathComponent("SymSubdir", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: aliasRoot, withDestinationURL: root)
        try FileManager.default.createSymbolicLink(at: symlinkSubdir, withDestinationURL: outside)
        defer { try? FileManager.default.removeItem(at: base) }

        let pdfData = try LeafspanStarterGuideKit.generateSamplePDFData(isChinese: false)
        let insidePDF = root.appendingPathComponent("Inside.pdf")
        let outsidePDF = outside.appendingPathComponent("Outside.pdf")
        let emptyPDF = root.appendingPathComponent("Empty.pdf")
        let leafSymlinkPDF = root.appendingPathComponent("Escape.pdf")
        let evictedTargetPDF = root.appendingPathComponent("Evicted.pdf")
        let evictedPlaceholder = LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: evictedTargetPDF)

        try pdfData.write(to: insidePDF)
        try pdfData.write(to: outsidePDF)
        try Data().write(to: emptyPDF)
        try FileManager.default.createSymbolicLink(at: leafSymlinkPDF, withDestinationURL: outsidePDF)
        try Data("bplist00_placeholder".utf8).write(to: evictedPlaceholder)

        // 1. Regular inside PDF resolves cleanly, including through a symlinked workspace root alias.
        XCTAssertEqual(
            LeafspanPDFSearchNavigator.findFirstMatchingPage(for: "local-first", in: insidePDF, workspaceRoot: root),
            1
        )
        let aliasedInsidePDF = aliasRoot.appendingPathComponent("Inside.pdf")
        XCTAssertEqual(
            LeafspanPDFSearchNavigator.findFirstMatchingPage(for: "local-first", in: aliasedInsidePDF, workspaceRoot: aliasRoot),
            1
        )

        // 2. Leaf symlinks, nested directory symlinks, and outside-root PDFs must all be rejected.
        XCTAssertNil(LeafspanPDFSearchNavigator.findFirstMatchingPage(for: "local-first", in: leafSymlinkPDF))
        XCTAssertNil(LeafspanPDFSearchNavigator.findFirstMatchingPage(for: "local-first", in: leafSymlinkPDF, workspaceRoot: root))
        XCTAssertNil(
            LeafspanPDFSearchNavigator.findFirstMatchingPage(
                for: "local-first",
                in: symlinkSubdir.appendingPathComponent("Outside.pdf"),
                workspaceRoot: root
            )
        )
        XCTAssertNil(LeafspanPDFSearchNavigator.findFirstMatchingPage(for: "local-first", in: outsidePDF, workspaceRoot: root))

        // 3. Empty 0-byte PDF and evicted .icloud placeholder must return nil / empty without crashing.
        XCTAssertNil(LeafspanPDFSearchNavigator.findFirstMatchingPage(for: "local-first", in: emptyPDF, workspaceRoot: root))
        XCTAssertNil(LeafspanPDFSearchNavigator.findFirstMatchingPage(for: "local-first", in: evictedTargetPDF, workspaceRoot: root))

        let evictedEntry = LeafspanSearchEntry(
            item: LeafspanSearchDocument(url: evictedTargetPDF, name: "Evicted", isMarkdown: false),
            insertionOrder: 0
        )
        XCTAssertTrue(
            LeafspanPDFSearchNavigator.searchWorkspacePDFs(
                entries: [evictedEntry],
                root: root,
                query: "local-first"
            ).isEmpty
        )
    }

    func testWorkspacePDFSearchHitsResolveLocalFileURLSourceLabelsAndDistinctIDsAcrossSamePageMatches() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-pdf-hit-id-\(UUID().uuidString)", isDirectory: true)
        let folder = root.appendingPathComponent("Research", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let pdfData = try LeafspanStarterGuideKit.generateSamplePDFData(isChinese: false)
        let firstPDF = folder.appendingPathComponent("PaperAlpha.pdf")
        let secondPDF = folder.appendingPathComponent("PaperBeta.pdf")
        try pdfData.write(to: firstPDF)
        try pdfData.write(to: secondPDF)

        let entries = [
            LeafspanSearchEntry(item: LeafspanSearchDocument(url: firstPDF, name: "PaperAlpha", isMarkdown: false), insertionOrder: 0),
            LeafspanSearchEntry(item: LeafspanSearchDocument(url: secondPDF, name: "PaperBeta", isMarkdown: false), insertionOrder: 1),
        ]
        let hits = LeafspanPDFSearchNavigator.searchWorkspacePDFs(
            entries: entries,
            root: root,
            query: "local-first"
        )
        XCTAssertEqual(hits.count, 2)
        XCTAssertEqual(Set(hits.map(\.id)).count, 2, "Hits across different PDFs on the same page must have unique IDs")
        XCTAssertEqual(hits.compactMap(\.localFileURL), [firstPDF.standardizedFileURL, secondPDF.standardizedFileURL])
        XCTAssertEqual(hits[0].sourceLabel, "Local file")
        XCTAssertEqual(hits[0].sourceLocation, "Research")
        XCTAssertEqual(hits[1].sourceLabel, "Local file")
        XCTAssertEqual(hits[1].sourceLocation, "Research")

        let iCloudLikeHit = LeafspanSearchHit(
            documentId: "/Users/test/Library/Mobile Documents/com~apple~CloudDocs/Leafspan/Guide.pdf",
            chunkId: "/Users/test/Library/Mobile Documents/com~apple~CloudDocs/Leafspan/Guide.pdf#pdf-p2",
            title: "Guide",
            uri: "/Users/test/Library/Mobile Documents/com~apple~CloudDocs/Leafspan/Guide.pdf",
            sourceType: "local-pdf",
            snippet: "[Page 2] excerpt",
            score: 0.72,
            headingPath: "Page 2"
        )
        XCTAssertEqual(iCloudLikeHit.localFileURL?.lastPathComponent, "Guide.pdf")
        XCTAssertEqual(iCloudLikeHit.sourceLabel, "iCloud Drive")
        XCTAssertEqual(iCloudLikeHit.sourceLocation, "Leafspan")
    }

    func testSearchWorkspaceWithPDFsMergesMarkdownAndPDFAndExtractsMatchedPage() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-merged-search-\(UUID().uuidString)", isDirectory: true)
        let folder = root.appendingPathComponent("Papers", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let noteURL = root.appendingPathComponent("Study Overview.md")
        try "# Study Overview\n\nCovers local-first note workflows.\n".write(to: noteURL, atomically: true, encoding: .utf8)

        let pdfData = try LeafspanStarterGuideKit.generateSamplePDFData(isChinese: false)
        let pdfURL = folder.appendingPathComponent("Leafspan-Starter.pdf")
        try pdfData.write(to: pdfURL)

        let entries = [
            LeafspanSearchEntry(item: LeafspanSearchDocument(url: noteURL, name: "Study Overview", isMarkdown: true), insertionOrder: 0),
            LeafspanSearchEntry(item: LeafspanSearchDocument(url: pdfURL, name: "Leafspan-Starter", isMarkdown: false), insertionOrder: 1),
        ]

        // 1. Query appearing in both Markdown and PDF surfaces both hits with matched PDF page metadata.
        let sharedResult = LeafspanPDFSearchNavigator.searchWorkspaceWithPDFs(
            entries: entries,
            root: root,
            query: "local-first",
            cache: nil
        )
        XCTAssertEqual(Set(sharedResult.hits.map(\.title)), ["Study Overview", "Leafspan-Starter"])
        let pdfHit = try XCTUnwrap(sharedResult.hits.first { $0.title == "Leafspan-Starter" })
        XCTAssertEqual(LeafspanPDFSearchNavigator.matchedPDFPage(for: pdfHit, isPDF: true), 1)
        XCTAssertNil(LeafspanPDFSearchNavigator.matchedPDFPage(for: pdfHit, isPDF: false))
        XCTAssertEqual(pdfHit.sourceLocation, "Papers")

        // 2. Query matching the PDF filename must not emit a duplicate PDF content hit.
        let filenameResult = LeafspanPDFSearchNavigator.searchWorkspaceWithPDFs(
            entries: entries,
            root: root,
            query: "Leafspan-Starter",
            cache: nil
        )
        XCTAssertEqual(filenameResult.hits.filter { $0.localFileURL == pdfURL.standardizedFileURL }.count, 1)

        // 3. Page-2-only PDF content query must surface the PDF hit with page 2 extracted.
        let page2Result = LeafspanPDFSearchNavigator.searchWorkspaceWithPDFs(
            entries: entries,
            root: root,
            query: "jump-back",
            cache: nil
        )
        let page2Hit = try XCTUnwrap(page2Result.hits.first)
        XCTAssertEqual(page2Hit.title, "Leafspan-Starter")
        XCTAssertEqual(LeafspanPDFSearchNavigator.matchedPDFPage(for: page2Hit, isPDF: true), 2)
    }
}
