import CoreGraphics
import Foundation
import LeafspanShared
import XCTest

final class StarterGuideKitBoundaryTests: XCTestCase {
    private func makeTempRoot(_ label: String) throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-StarterGuideBoundary-\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    func testLanguageFromPreferredLanguagesBoundaries() {
        XCTAssertEqual(LeafspanStarterGuideKit.Language.fromPreferredLanguages([]), .english)
        XCTAssertEqual(LeafspanStarterGuideKit.Language.fromPreferredLanguages(["en-US", "zh-Hans"]), .english)
        XCTAssertEqual(LeafspanStarterGuideKit.Language.fromPreferredLanguages(["ja-JP", "zh-Hans"]), .japanese)
        XCTAssertEqual(LeafspanStarterGuideKit.Language.fromPreferredLanguages(["fr-FR", "zh-Hans"]), .english)
        XCTAssertEqual(LeafspanStarterGuideKit.Language.fromPreferredLanguages(["zh-Hans-CN"]), .simplifiedChinese)
        XCTAssertEqual(LeafspanStarterGuideKit.Language.fromPreferredLanguages(["ZH-Hant-TW"]), .simplifiedChinese)
        XCTAssertEqual(LeafspanStarterGuideKit.Language.fromPreferredLanguages(["zh"]), .simplifiedChinese)
    }

    func testCreateStarterGuideSkipsDanglingSymlinkFolderEnglish() async throws {
        let root = try makeTempRoot("dangling-en")
        defer { try? FileManager.default.removeItem(at: root) }

        let fm = FileManager.default
        let symlinkURL = root.appendingPathComponent("Leafspan Starter Guide", isDirectory: true)
        let missingTarget = root.appendingPathComponent("does-not-exist-target", isDirectory: true)
        try fm.createSymbolicLink(at: symlinkURL, withDestinationURL: missingTarget)

        // Precondition: fileExists returns false for dangling symlinks, but lstat detects it.
        XCTAssertFalse(fm.fileExists(atPath: symlinkURL.path))
        XCTAssertNotNil(try? fm.attributesOfItem(atPath: symlinkURL.path))

        let result = try await LeafspanStarterGuideKit.createStarterGuide(in: root, language: .english)
        XCTAssertEqual(result.folderURL.lastPathComponent, "Leafspan Starter Guide 2")
        XCTAssertTrue(fm.fileExists(atPath: result.welcomeNoteURL.path))
        XCTAssertTrue(fm.fileExists(atPath: result.samplePDFURL.path))
        XCTAssertFalse(fm.fileExists(atPath: missingTarget.path))
    }

    func testCreateStarterGuideSkipsDanglingSymlinkAndExistingFoldersChinese() async throws {
        let root = try makeTempRoot("dangling-zh")
        defer { try? FileManager.default.removeItem(at: root) }

        let fm = FileManager.default
        let firstSymlink = root.appendingPathComponent("Leafspan 上手指南", isDirectory: true)
        let missingTarget = root.appendingPathComponent("missing-zh-target", isDirectory: true)
        try fm.createSymbolicLink(at: firstSymlink, withDestinationURL: missingTarget)

        let secondFile = root.appendingPathComponent("Leafspan 上手指南 2", isDirectory: false)
        try Data("occupied".utf8).write(to: secondFile)

        let result = try await LeafspanStarterGuideKit.createStarterGuide(in: root, language: .simplifiedChinese)
        XCTAssertEqual(result.folderURL.lastPathComponent, "Leafspan 上手指南 3")
        XCTAssertTrue(fm.fileExists(atPath: result.welcomeNoteURL.path))
        XCTAssertTrue(fm.fileExists(atPath: result.shortcutsNoteURL.path))
        XCTAssertEqual(try Data(contentsOf: secondFile), Data("occupied".utf8))
        XCTAssertFalse(fm.fileExists(atPath: missingTarget.path))
    }

    func testCreateStarterGuideSkipsLiveSymlinkWithoutModifyingTarget() async throws {
        let root = try makeTempRoot("live-symlink")
        defer { try? FileManager.default.removeItem(at: root) }

        let fm = FileManager.default
        let externalDir = root.appendingPathComponent("external-dir", isDirectory: true)
        try fm.createDirectory(at: externalDir, withIntermediateDirectories: true)
        let sentinel = externalDir.appendingPathComponent("keep.txt")
        try Data("keep".utf8).write(to: sentinel)

        let symlinkURL = root.appendingPathComponent("Leafspan Starter Guide", isDirectory: true)
        try fm.createSymbolicLink(at: symlinkURL, withDestinationURL: externalDir)

        let result = try await LeafspanStarterGuideKit.createStarterGuide(in: root, language: .english)
        XCTAssertEqual(result.folderURL.lastPathComponent, "Leafspan Starter Guide 2")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: externalDir.path), ["keep.txt"])
    }

    func testCreateStarterGuideGeneratesNonEmptyEncodedLinksAndFlowchartIntegrity() async throws {
        let root = try makeTempRoot("content-integrity")
        defer { try? FileManager.default.removeItem(at: root) }

        let result = try await LeafspanStarterGuideKit.createStarterGuide(in: root, language: .english)
        let pdfData = try Data(contentsOf: result.samplePDFURL)
        let provider = try XCTUnwrap(CGDataProvider(data: pdfData as CFData))
        let pdfDoc = try XCTUnwrap(CGPDFDocument(provider))
        XCTAssertEqual(pdfDoc.numberOfPages, 2)

        let shortcutsText = try String(contentsOf: result.shortcutsNoteURL, encoding: .utf8)
        XCTAssertTrue(shortcutsText.contains("[[01-Welcome & Core Workflows]]"))
        XCTAssertTrue(shortcutsText.contains("[[03-PDF Study Notes Sample]]"))

        let flowStore = LeafspanInkPackageStore(rootURL: result.flowchartURL)
        let flow = try await flowStore.loadDocument()
        let doc = try XCTUnwrap(flow)
        XCTAssertEqual(doc.pages.count, 1)
        XCTAssertEqual(doc.layers.count, 1)
        XCTAssertEqual(doc.nodes.count, 5)
        XCTAssertEqual(doc.connectors.count, 4)
        let flowIntegrity = try await flowStore.verifyPackageIntegrity()
        XCTAssertTrue(flowIntegrity.isComplete)
        XCTAssertTrue(flowIntegrity.missingLayerIDs.isEmpty)

        let welcomeText = try String(contentsOf: result.welcomeNoteURL, encoding: .utf8)
        XCTAssertTrue(welcomeText.contains("[pdf-1]: 02-PDF%20Annotation%20&%20Citation%20Sample.pdf#page=1"))
        XCTAssertTrue(welcomeText.contains("![[04-Product Thinking Flow.leafnote#page-1|Product Thinking Flow]]"))
        XCTAssertTrue(welcomeText.contains("[[03-PDF Study Notes Sample]]"))
        XCTAssertTrue(welcomeText.contains("[[05-Shortcuts & Advanced Workflows]]"))
        XCTAssertTrue(welcomeText.contains("[^1]:"))

        let studyText = try String(contentsOf: result.studyNoteURL, encoding: .utf8)
        XCTAssertTrue(studyText.contains("[pdf-1]: 02-PDF%20Annotation%20&%20Citation%20Sample.pdf#page=1"))
        XCTAssertTrue(studyText.contains("[pdf-2]: 02-PDF%20Annotation%20&%20Citation%20Sample.pdf#page=2"))
    }

    func testCreateStarterGuideChineseIntegrityAndPDFPages() async throws {
        let root = try makeTempRoot("content-integrity-zh")
        defer { try? FileManager.default.removeItem(at: root) }

        let result = try await LeafspanStarterGuideKit.createStarterGuide(in: root, language: .simplifiedChinese)
        XCTAssertEqual(result.folderURL.lastPathComponent, "Leafspan 上手指南")

        let pdfData = try Data(contentsOf: result.samplePDFURL)
        let provider = try XCTUnwrap(CGDataProvider(data: pdfData as CFData))
        let pdfDoc = try XCTUnwrap(CGPDFDocument(provider))
        XCTAssertEqual(pdfDoc.numberOfPages, 2)

        let encodedPDF = try XCTUnwrap(
            "02-PDF批注与引文样本.pdf".addingPercentEncoding(withAllowedCharacters: CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "#?%")))
        )
        let welcomeText = try String(contentsOf: result.welcomeNoteURL, encoding: .utf8)
        XCTAssertTrue(welcomeText.contains("[pdf-1]: \(encodedPDF)#page=1"))
        XCTAssertTrue(welcomeText.contains("![[04-产品思考流程.leafnote#page-1|产品思考流程]]"))
        XCTAssertTrue(welcomeText.contains("[[03-PDF阅读学习笔记]]"))
        XCTAssertTrue(welcomeText.contains("[[05-快捷键与进阶能力]]"))
        XCTAssertTrue(welcomeText.contains("[^1]:"))

        let studyText = try String(contentsOf: result.studyNoteURL, encoding: .utf8)
        XCTAssertTrue(studyText.contains("[pdf-1]: \(encodedPDF)#page=1"))
        XCTAssertTrue(studyText.contains("[pdf-2]: \(encodedPDF)#page=2"))

        let shortcutsText = try String(contentsOf: result.shortcutsNoteURL, encoding: .utf8)
        XCTAssertTrue(shortcutsText.contains("[[01-欢迎与核心工作流]]"))
        XCTAssertTrue(shortcutsText.contains("[[03-PDF阅读学习笔记]]"))

        let flowStore = LeafspanInkPackageStore(rootURL: result.flowchartURL)
        let flow = try await flowStore.loadDocument()
        let doc = try XCTUnwrap(flow)
        XCTAssertEqual(doc.pages.count, 1)
        XCTAssertEqual(doc.layers.count, 1)
        XCTAssertEqual(doc.nodes.count, 5)
        XCTAssertEqual(doc.connectors.count, 4)
        let flowIntegrity = try await flowStore.verifyPackageIntegrity()
        XCTAssertTrue(flowIntegrity.isComplete)
        XCTAssertTrue(flowIntegrity.missingLayerIDs.isEmpty)
    }

    func testCreateStarterGuideConcurrentCallsAllocateDistinctFolders() async throws {
        let root = try makeTempRoot("concurrent")
        defer { try? FileManager.default.removeItem(at: root) }

        let results = try await withThrowingTaskGroup(of: LeafspanStarterGuideKit.Result.self) { group in
            for _ in 0..<4 {
                group.addTask {
                    try await LeafspanStarterGuideKit.createStarterGuide(in: root, language: .english)
                }
            }
            var collected: [LeafspanStarterGuideKit.Result] = []
            for try await item in group {
                collected.append(item)
            }
            return collected
        }

        let uniqueFolders = Set(results.map(\.folderURL.lastPathComponent))
        XCTAssertEqual(uniqueFolders.count, 4)
        for item in results {
            XCTAssertTrue(FileManager.default.fileExists(atPath: item.welcomeNoteURL.path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: item.samplePDFURL.path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: item.studyNoteURL.path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: item.flowchartURL.path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: item.shortcutsNoteURL.path))
        }
    }

    func testCreateStarterGuideCreatesMissingRootDirectory() async throws {
        let parent = try makeTempRoot("missing-root-parent")
        defer { try? FileManager.default.removeItem(at: parent) }

        let nestedRoot = parent.appendingPathComponent("deep/nested/workspace", isDirectory: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: nestedRoot.path))

        let result = try await LeafspanStarterGuideKit.createStarterGuide(in: nestedRoot, language: .english)
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.folderURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.welcomeNoteURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.samplePDFURL.path))
    }
}
