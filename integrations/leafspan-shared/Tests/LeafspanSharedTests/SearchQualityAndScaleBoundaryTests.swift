import Foundation
import XCTest
#if canImport(PDFKit)
import PDFKit
#endif
@testable import LeafspanShared

final class SearchQualityAndScaleBoundaryTests: XCTestCase {
    private final class LockedBox<Value>: @unchecked Sendable {
        private let lock = NSLock()
        private var storage: Value

        init(_ initialValue: Value) {
            self.storage = initialValue
        }

        func withLock<T>(_ body: (inout Value) -> T) -> T {
            lock.lock()
            defer { lock.unlock() }
            return body(&storage)
        }

        var value: Value {
            withLock { $0 }
        }
    }

    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafspanSearchQualityBoundary-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    private func writeFile(_ relativePath: String, contents: Data = Data("%PDF-1.4\n".utf8)) throws -> URL {
        let url = tempDir.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try contents.write(to: url)
        return url
    }

    // MARK: - LeafspanPDFContentScopePolicy

    func testPolicyClampsNonPositiveLimits() {
        let policy = LeafspanPDFContentScopePolicy(
            enabled: true,
            maxFileSizeBytes: 0,
            maxPagesPerDocument: -5,
            maxExtractedTextBytes: 0,
            ocrMaxPagesPerDocument: -3,
            ocrMinimumNativeCharsPerPage: -1
        )
        XCTAssertEqual(policy.maxFileSizeBytes, 1)
        XCTAssertEqual(policy.maxPagesPerDocument, 1)
        XCTAssertEqual(policy.maxExtractedTextBytes, 1)
        XCTAssertEqual(policy.ocrMaxPagesPerDocument, 0)
        XCTAssertEqual(policy.ocrMinimumNativeCharsPerPage, 0)
    }

    // MARK: - LeafspanPDFContentExtractor Validation Boundaries

    func testExtractDisabledPolicyReturnsMetadataOnlyWithoutCallingProviders() throws {
        let pdfURL = try writeFile("doc.pdf")
        let nativeCalled = LockedBox(false)
        let result = LeafspanPDFContentExtractor.extract(
            from: pdfURL,
            workspaceRoot: tempDir,
            policy: .disabled,
            nativePageProvider: { _, _ in
                nativeCalled.withLock { $0 = true }
                return (1, ["should not run"])
            }
        )
        XCTAssertFalse(nativeCalled.value)
        XCTAssertNil(result.text)
        XCTAssertEqual(result.indexStatus, .disabledMetadataOnly)
        XCTAssertEqual(result.pageCount, 0)
    }

    func testExtractRejectsNonFileURLAsUnsafePath() {
        let webURL = URL(string: "https://example.com/file.pdf")!
        let result = LeafspanPDFContentExtractor.extract(
            from: webURL,
            policy: .nativeOnly,
            nativePageProvider: { _, _ in (1, ["remote"]) }
        )
        XCTAssertNil(result.text)
        XCTAssertEqual(result.indexStatus, .skippedUnsafePath)
    }

    func testExtractSkipsDatalessFlagWithoutTouchingProvider() throws {
        let pdfURL = try writeFile("cloud.pdf")
        let nativeCalled = LockedBox(false)
        let result = LeafspanPDFContentExtractor.extract(
            from: pdfURL,
            workspaceRoot: tempDir,
            policy: .nativeOnly,
            isDataless: true,
            nativePageProvider: { _, _ in
                nativeCalled.withLock { $0 = true }
                return (1, ["nope"])
            }
        )
        XCTAssertFalse(nativeCalled.value)
        XCTAssertNil(result.text)
        XCTAssertEqual(result.indexStatus, .skippedDataless)
    }

    func testExtractRejectsSymlinkPDFAsUnsafePath() throws {
        let targetURL = try writeFile("real.pdf")
        let linkURL = tempDir.appendingPathComponent("link.pdf")
        try FileManager.default.createSymbolicLink(at: linkURL, withDestinationURL: targetURL)

        let result = LeafspanPDFContentExtractor.extract(
            from: linkURL,
            workspaceRoot: tempDir,
            policy: .nativeOnly,
            nativePageProvider: { _, _ in (1, ["secret"]) }
        )
        XCTAssertNil(result.text)
        XCTAssertEqual(result.indexStatus, .skippedUnsafePath)
    }

    func testExtractRejectsPDFOutsideWorkspaceRoot() throws {
        let outsideDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafspanOutside-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: outsideDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: outsideDir) }

        let outsidePDF = outsideDir.appendingPathComponent("outside.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: outsidePDF)

        let result = LeafspanPDFContentExtractor.extract(
            from: outsidePDF,
            workspaceRoot: tempDir,
            policy: .nativeOnly,
            nativePageProvider: { _, _ in (1, ["outside"]) }
        )
        XCTAssertNil(result.text)
        XCTAssertEqual(result.indexStatus, .skippedUnsafePath)
    }

    func testExtractReturnsMetadataOnlyForDirectoryOrEmptyOrMissingFile() throws {
        let dirURL = tempDir.appendingPathComponent("folder.pdf", isDirectory: true)
        try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        let dirResult = LeafspanPDFContentExtractor.extract(
            from: dirURL,
            workspaceRoot: tempDir,
            policy: .nativeOnly,
            nativePageProvider: { _, _ in (1, ["dir"]) }
        )
        XCTAssertEqual(dirResult.indexStatus, .noExtractableTextMetadataOnly)

        let emptyURL = try writeFile("empty.pdf", contents: Data())
        let emptyResult = LeafspanPDFContentExtractor.extract(
            from: emptyURL,
            workspaceRoot: tempDir,
            policy: .nativeOnly,
            nativePageProvider: { _, _ in (1, ["empty"]) }
        )
        XCTAssertEqual(emptyResult.indexStatus, .noExtractableTextMetadataOnly)

        let missingURL = tempDir.appendingPathComponent("missing.pdf")
        let missingResult = LeafspanPDFContentExtractor.extract(
            from: missingURL,
            workspaceRoot: tempDir,
            policy: .nativeOnly,
            nativePageProvider: { _, _ in (1, ["missing"]) }
        )
        XCTAssertEqual(missingResult.indexStatus, .noExtractableTextMetadataOnly)
    }

    func testExtractSkipsOversizeByHintAndActualFileSize() throws {
        let smallURL = try writeFile("small.pdf", contents: Data(repeating: 0x41, count: 64))
        let policy = LeafspanPDFContentScopePolicy(enabled: true, maxFileSizeBytes: 32)

        let actualOversize = LeafspanPDFContentExtractor.extract(
            from: smallURL,
            workspaceRoot: tempDir,
            policy: policy,
            nativePageProvider: { _, _ in (1, ["too big"]) }
        )
        XCTAssertEqual(actualOversize.indexStatus, .skippedOversize)

        let hintedPolicy = LeafspanPDFContentScopePolicy(enabled: true, maxFileSizeBytes: 128)
        let hintedOversize = LeafspanPDFContentExtractor.extract(
            from: smallURL,
            workspaceRoot: tempDir,
            policy: hintedPolicy,
            fileSizeBytes: 256,
            nativePageProvider: { _, _ in (1, ["hint too big"]) }
        )
        XCTAssertEqual(hintedOversize.indexStatus, .skippedOversize)
    }

    // MARK: - LeafspanPDFContentExtractor Extraction & OCR Boundaries

    func testExtractRespectsMaxPagesAndByteBudgetWithoutSplittingUTF8() throws {
        let pdfURL = try writeFile("multi.pdf")
        let cjkBlock = String(repeating: "知识管理", count: 20)
        let policy = LeafspanPDFContentScopePolicy(
            enabled: true,
            indexNativeText: true,
            ocrEnabled: false,
            maxPagesPerDocument: 2,
            maxExtractedTextBytes: 80
        )

        let result = LeafspanPDFContentExtractor.extract(
            from: pdfURL,
            workspaceRoot: tempDir,
            policy: policy,
            nativePageProvider: { _, _ in
                (5, [cjkBlock, "Second page text", "Third page ignored"])
            }
        )
        XCTAssertEqual(result.indexStatus, .indexedNative)
        XCTAssertEqual(result.pageCount, 5)
        XCTAssertTrue(result.truncated)
        let text = try XCTUnwrap(result.text)
        XCTAssertTrue(text.hasPrefix("[Page 1]\n"))
        XCTAssertLessThanOrEqual(text.lengthOfBytes(using: .utf8), 80)
        XCTAssertEqual(String(data: Data(text.utf8), encoding: .utf8), text)
    }

    func testExtractRespectsOCRPageCapAndNativeThreshold() throws {
        let pdfURL = try writeFile("scanned.pdf")
        let ocrCalls = LockedBox<[Int]>([])
        let policy = LeafspanPDFContentScopePolicy(
            enabled: true,
            indexNativeText: true,
            ocrEnabled: true,
            ocrMaxPagesPerDocument: 1,
            ocrMinimumNativeCharsPerPage: 10
        )

        let result = LeafspanPDFContentExtractor.extract(
            from: pdfURL,
            workspaceRoot: tempDir,
            policy: policy,
            nativePageProvider: { _, _ in
                (3, ["This native page has enough characters.", "short", "also"])
            },
            ocrPageHandler: { _, pageIndex, _ in
                ocrCalls.withLock { $0.append(pageIndex) }
                return "OCR page \(pageIndex + 1)"
            }
        )
        XCTAssertEqual(ocrCalls.value, [1])
        XCTAssertEqual(result.indexStatus, .indexedOCR)
        XCTAssertEqual(result.nativePagesExtracted, 2)
        XCTAssertEqual(result.ocrPagesProcessed, 1)
        let text = try XCTUnwrap(result.text)
        XCTAssertTrue(text.contains("OCR page 2"))
        XCTAssertFalse(text.contains("OCR page 3"))
    }

    func testExtractWithNativeDisabledAndOCRDisabledReturnsNoExtractableText() throws {
        let pdfURL = try writeFile("no-mode.pdf")
        let policy = LeafspanPDFContentScopePolicy(enabled: true, indexNativeText: false, ocrEnabled: false)
        let result = LeafspanPDFContentExtractor.extract(
            from: pdfURL,
            workspaceRoot: tempDir,
            policy: policy,
            nativePageProvider: { _, _ in (1, ["Native content"]) }
        )
        XCTAssertNil(result.text)
        XCTAssertEqual(result.indexStatus, .noExtractableTextMetadataOnly)
    }

    #if canImport(PDFKit)
    func testExtractSkipsLockedPDFWithoutTriggeringOCR() throws {
        let sampleData = try LeafspanStarterGuideKit.generateSamplePDFData(isChinese: false)
        let unlockedDoc = try XCTUnwrap(PDFDocument(data: sampleData))
        let lockedURL = tempDir.appendingPathComponent("locked.pdf")
        let wrote = unlockedDoc.write(to: lockedURL, withOptions: [
            .userPasswordOption: "user-secret",
            .ownerPasswordOption: "owner-secret"
        ])
        XCTAssertTrue(wrote)

        let ocrCalls = LockedBox<Int>(0)
        let policy = LeafspanPDFContentScopePolicy(
            enabled: true,
            indexNativeText: true,
            ocrEnabled: true,
            ocrMaxPagesPerDocument: 4
        )
        let result = LeafspanPDFContentExtractor.extract(
            from: lockedURL,
            workspaceRoot: tempDir,
            policy: policy,
            ocrPageHandler: { _, _, _ in
                ocrCalls.withLock { $0 += 1 }
                return "should not run"
            }
        )
        XCTAssertNil(result.text)
        XCTAssertEqual(result.indexStatus, .noExtractableTextMetadataOnly)
        XCTAssertEqual(result.ocrPagesProcessed, 0)
        XCTAssertEqual(ocrCalls.value, 0)
    }
    #endif

    // MARK: - LeafspanChineseTokenizer Boundaries

    func testTokenizerContainsHanAndEmptyInput() {
        XCTAssertFalse(LeafspanChineseTokenizer.containsHan(""))
        XCTAssertFalse(LeafspanChineseTokenizer.containsHan("Swift 6.0"))
        XCTAssertTrue(LeafspanChineseTokenizer.containsHan("笔记"))
        XCTAssertTrue(LeafspanChineseTokenizer.containsHan("\u{3400}"))
        XCTAssertTrue(LeafspanChineseTokenizer.containsHan("\u{F900}"))
        XCTAssertEqual(LeafspanChineseTokenizer.tokenize("   \n\t  "), [])
    }

    func testTokenizerFiltersStopWordsSingleCharLatinAndRespectsMaxTokens() {
        let filtered = LeafspanChineseTokenizer.tokenize("的 和 a b Swift knowledge")
        XCTAssertFalse(filtered.contains("的"))
        XCTAssertFalse(filtered.contains("和"))
        XCTAssertFalse(filtered.contains("a"))
        XCTAssertFalse(filtered.contains("b"))
        XCTAssertTrue(filtered.contains("swift"))
        XCTAssertTrue(filtered.contains("knowledge"))

        let withStopWords = LeafspanChineseTokenizer.tokenize(
            "a Swift 的",
            includeStopWords: true,
            includeSingleCharacterNonHan: true
        )
        XCTAssertTrue(withStopWords.contains("a"))
        XCTAssertTrue(withStopWords.contains("的"))

        let capped = LeafspanChineseTokenizer.tokenize(
            "alpha beta gamma delta epsilon zeta",
            maxTokens: 3
        )
        XCTAssertEqual(capped.count, 3)
        XCTAssertEqual(capped, ["alpha", "beta", "gamma"])
    }

    func testTokenizerEmitsBigramsForCompoundHanWords() {
        let withBigrams = LeafspanChineseTokenizer.tokenize("人工智能技术", includeBigramsForCompoundHan: true)
        XCTAssertTrue(withBigrams.contains("人工"))
        XCTAssertTrue(withBigrams.contains("智能"))
    }

    // MARK: - LeafspanIncrementalBacklinkIndex Boundaries

    func testExtractTargetKeysSkipsWebAndNonWebURISchemes() {
        let markdown = """
        See [[Target Note]] and [local](folder/Sub%20Doc.md).
        Ignore [web](https://example.com) and [mail](mailto:test@example.com).
        """
        let keys = LeafspanIncrementalBacklinkIndex.extractTargetKeys(from: markdown)
        XCTAssertTrue(keys.contains("target note"))
        XCTAssertTrue(keys.contains("sub doc"))
        XCTAssertFalse(keys.contains { $0.contains("example.com") })
        XCTAssertFalse(keys.contains { $0.contains("mailto:") })
    }

    func testIncrementalBacklinkIndexExcludesSelfLinksAndUpdatesLinks() {
        let index = LeafspanIncrementalBacklinkIndex(maxIndexedFiles: 10)
        let alpha = tempDir.appendingPathComponent("Alpha.md")
        let beta = tempDir.appendingPathComponent("Beta.md")
        let gamma = tempDir.appendingPathComponent("Gamma.md")
        let stamp1 = LeafspanFileStamp(modifiedTimeInterval: 1, fileSize: 10)
        let stamp2 = LeafspanFileStamp(modifiedTimeInterval: 2, fileSize: 20)

        index.updateFile(source: alpha, stamp: stamp1, content: "[[Alpha]] [[Beta]]")
        XCTAssertEqual(index.candidateSources(forTarget: alpha), [])
        XCTAssertEqual(index.candidateSources(forTarget: beta), [alpha.standardizedFileURL.path])

        index.updateFile(source: alpha, stamp: stamp2, content: "[[Gamma]]")
        XCTAssertEqual(index.candidateSources(forTarget: beta), [])
        XCTAssertEqual(index.candidateSources(forTarget: gamma), [alpha.standardizedFileURL.path])

        index.removeFile(source: alpha)
        XCTAssertEqual(index.indexedFileCount, 0)
        XCTAssertEqual(index.candidateSources(forTarget: gamma), [])
    }

    func testIncrementalBacklinkIndexEvictsOldestAtCapacity() {
        let index = LeafspanIncrementalBacklinkIndex(maxIndexedFiles: 2)
        let one = tempDir.appendingPathComponent("One.md")
        let two = tempDir.appendingPathComponent("Two.md")
        let three = tempDir.appendingPathComponent("Three.md")
        let target = tempDir.appendingPathComponent("Hub.md")
        let stamp = LeafspanFileStamp(modifiedTimeInterval: 1, fileSize: 5)

        index.updateFile(source: one, stamp: stamp, content: "[[Hub]]")
        index.updateFile(source: two, stamp: stamp, content: "[[Hub]]")
        index.updateFile(source: three, stamp: stamp, content: "[[Hub]]")

        XCTAssertEqual(index.indexedFileCount, 2)
        let candidates = index.candidateSources(forTarget: target)
        XCTAssertFalse(candidates.contains(one.standardizedFileURL.path))
        XCTAssertTrue(candidates.contains(two.standardizedFileURL.path))
        XCTAssertTrue(candidates.contains(three.standardizedFileURL.path))
    }

    func testReconcileSkipsUnchangedParsesModifiedAndRemovesDeleted() {
        let index = LeafspanIncrementalBacklinkIndex(maxIndexedFiles: 10)
        let a = tempDir.appendingPathComponent("A.md")
        let b = tempDir.appendingPathComponent("B.md")
        let c = tempDir.appendingPathComponent("C.md")
        let hub = tempDir.appendingPathComponent("Hub.md")

        let s1 = LeafspanFileStamp(modifiedTimeInterval: 10, fileSize: 10)
        let s2 = LeafspanFileStamp(modifiedTimeInterval: 20, fileSize: 20)

        var contents: [URL: String] = [
            a: "[[Hub]]",
            b: "no link"
        ]
        let firstStats = index.reconcile(
            files: [(a, s1), (b, s1)],
            readContent: { contents[$0] }
        )
        XCTAssertEqual(firstStats.parsedCount, 2)
        XCTAssertEqual(firstStats.skippedUnchangedCount, 0)
        XCTAssertEqual(firstStats.removedCount, 0)
        XCTAssertEqual(firstStats.totalIndexedFiles, 2)

        contents[c] = "[[Hub]]"
        let secondStats = index.reconcile(
            files: [(a, s1), (c, s2)],
            readContent: { contents[$0] }
        )
        XCTAssertEqual(secondStats.parsedCount, 1)
        XCTAssertEqual(secondStats.skippedUnchangedCount, 1)
        XCTAssertEqual(secondStats.removedCount, 1)
        XCTAssertEqual(secondStats.totalIndexedFiles, 2)
        XCTAssertEqual(
            index.candidateSources(forTarget: hub),
            [a.standardizedFileURL.path, c.standardizedFileURL.path]
        )
    }

    #if canImport(CoreGraphics)
    func testOCRPixelSizeGuardsNonFiniteAndOverflowBounds() {
        let normal = LeafspanPDFContentExtractor.ocrPixelSize(for: CGRect(x: 0, y: 0, width: 612, height: 792))
        XCTAssertEqual(normal?.width, 1224)
        XCTAssertEqual(normal?.height, 1584)

        let huge = LeafspanPDFContentExtractor.ocrPixelSize(for: CGRect(x: 0, y: 0, width: 1e20, height: 1e20))
        XCTAssertEqual(huge?.width, 3000)
        XCTAssertEqual(huge?.height, 3000)

        XCTAssertNil(LeafspanPDFContentExtractor.ocrPixelSize(for: CGRect(x: 0, y: 0, width: 1, height: 100)))
        XCTAssertNil(LeafspanPDFContentExtractor.ocrPixelSize(for: CGRect(x: 0, y: 0, width: CGFloat.nan, height: 100)))
        XCTAssertNil(LeafspanPDFContentExtractor.ocrPixelSize(for: CGRect(x: 0, y: 0, width: CGFloat.infinity, height: 100)))
        XCTAssertNil(LeafspanPDFContentExtractor.ocrPixelSize(for: CGRect(x: CGFloat.infinity, y: 0, width: 100, height: 100)))
        XCTAssertNil(LeafspanPDFContentExtractor.ocrPixelSize(for: CGRect(x: 0, y: 0, width: CGFloat.greatestFiniteMagnitude, height: 100)))
        XCTAssertNil(LeafspanPDFContentExtractor.ocrPixelSize(for: CGRect(x: 0, y: 0, width: 100, height: 100), scale: .nan))
        XCTAssertNil(LeafspanPDFContentExtractor.ocrPixelSize(for: CGRect(x: 0, y: 0, width: 100, height: 100), maxDimension: 0))
    }
    #endif
}
