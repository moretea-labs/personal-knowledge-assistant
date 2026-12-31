import CoreGraphics
import Foundation
import LeafspanShared
import XCTest

final class StarterGuideKitTests: XCTestCase {
    func testCreateStarterGuideChineseCreatesCompleteFiveFileKitWithValidTwoPagePDF() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-StarterGuide-ZH-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let result = try await LeafspanStarterGuideKit.createStarterGuide(in: root, language: .simplifiedChinese)

        XCTAssertTrue(FileManager.default.fileExists(atPath: result.welcomeNoteURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.samplePDFURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.studyNoteURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.flowchartURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.shortcutsNoteURL.path))

        // Verify valid 2-page PDF
        let pdfData = try Data(contentsOf: result.samplePDFURL)
        XCTAssertTrue(pdfData.starts(with: Data("%PDF-".utf8)))
        let provider = try XCTUnwrap(CGDataProvider(data: pdfData as CFData))
        let pdfDoc = try XCTUnwrap(CGPDFDocument(provider))
        XCTAssertEqual(pdfDoc.numberOfPages, 2)

        // Verify Welcome note covers PDF, KaTeX, Mermaid, Mind Map, and wikilinks
        let welcomeText = try String(contentsOf: result.welcomeNoteURL, encoding: .utf8)
        XCTAssertTrue(welcomeText.contains("PDF 精读、批注与双向引文闭环"))
        XCTAssertTrue(welcomeText.contains("```mermaid"))
        XCTAssertTrue(welcomeText.contains("$$"))
        XCTAssertTrue(welcomeText.contains("[p.1][pdf-1]"))
        XCTAssertTrue(welcomeText.contains("[[03-PDF阅读学习笔记]]"))
        XCTAssertTrue(welcomeText.contains("> [!TIP]"))
        XCTAssertTrue(welcomeText.contains("[^1]:"))

        // Verify Study note links to both Page 1 and Page 2 of the sample PDF
        let studyText = try String(contentsOf: result.studyNoteURL, encoding: .utf8)
        XCTAssertTrue(studyText.contains("[p.1][pdf-1]"))
        XCTAssertTrue(studyText.contains("[p.2][pdf-2]"))
        XCTAssertTrue(studyText.contains("#page=1"))
        XCTAssertTrue(studyText.contains("#page=2"))

        // Verify Flowchart .leafnote
        let loadedFlow = try await LeafspanInkPackageStore(rootURL: result.flowchartURL).loadDocument()
        let flow = try XCTUnwrap(loadedFlow)
        XCTAssertEqual(flow.canvasMode, .infinite)
        XCTAssertEqual(flow.nodes.count, 5)
        XCTAssertEqual(flow.connectors.count, 4)

        // Non-destructive second call
        let second = try await LeafspanStarterGuideKit.createStarterGuide(in: root, language: .simplifiedChinese)
        XCTAssertNotEqual(result.folderURL.path, second.folderURL.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.samplePDFURL.path))
    }

    func testCreateStarterGuideEnglishCreatesValidTwoPagePDFAndReferences() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-StarterGuide-EN-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let result = try await LeafspanStarterGuideKit.createStarterGuide(in: root, language: .english)

        let pdfData = try Data(contentsOf: result.samplePDFURL)
        let provider = try XCTUnwrap(CGDataProvider(data: pdfData as CFData))
        let pdfDoc = try XCTUnwrap(CGPDFDocument(provider))
        XCTAssertEqual(pdfDoc.numberOfPages, 2)

        let welcomeText = try String(contentsOf: result.welcomeNoteURL, encoding: .utf8)
        XCTAssertTrue(welcomeText.contains("PDF Reading, Annotations & Evidence Citations"))
        XCTAssertTrue(welcomeText.contains("[p.1][pdf-1]"))
        XCTAssertTrue(welcomeText.contains("```mermaid"))
        XCTAssertTrue(welcomeText.contains("> [!TIP]"))
        XCTAssertTrue(welcomeText.contains("[^1]:"))

        let studyText = try String(contentsOf: result.studyNoteURL, encoding: .utf8)
        XCTAssertTrue(studyText.contains("02-PDF%20Annotation%20&%20Citation%20Sample.pdf#page=1"))
        XCTAssertTrue(studyText.contains("02-PDF%20Annotation%20&%20Citation%20Sample.pdf#page=2"))
    }

    func testCreateStarterGuideJapaneseCreatesCompleteSixFileKitWithValidTwoPagePDF() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-StarterGuide-JA-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        XCTAssertEqual(LeafspanStarterGuideKit.Language.fromPreferredLanguages(["ja-JP"]), .japanese)
        XCTAssertEqual(LeafspanStarterGuideKit.Language(studyLanguage: .japanese), .japanese)

        let result = try await LeafspanStarterGuideKit.createStarterGuide(in: root, language: .japanese)
        XCTAssertEqual(result.folderURL.lastPathComponent, "Leafspan スタートガイド")
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.welcomeNoteURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.samplePDFURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.studyNoteURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.flowchartURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.shortcutsNoteURL.path))
        let showcaseURL = try XCTUnwrap(result.showcaseNoteURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: showcaseURL.path))

        let pdfData = try Data(contentsOf: result.samplePDFURL)
        XCTAssertTrue(pdfData.starts(with: Data("%PDF-".utf8)))
        let provider = try XCTUnwrap(CGDataProvider(data: pdfData as CFData))
        let pdfDoc = try XCTUnwrap(CGPDFDocument(provider))
        XCTAssertEqual(pdfDoc.numberOfPages, 2)

        let welcomeText = try String(contentsOf: result.welcomeNoteURL, encoding: .utf8)
        XCTAssertTrue(welcomeText.contains("Leafspan へようこそ"))
        XCTAssertTrue(welcomeText.contains("[[03-PDF学習ノートサンプル]]"))
        XCTAssertTrue(welcomeText.contains("[p.1][pdf-1]"))
        XCTAssertTrue(welcomeText.contains("```mermaid"))
        XCTAssertTrue(welcomeText.contains("> [!TIP]"))
        XCTAssertTrue(welcomeText.contains("[^1]:"))

        let studyText = try String(contentsOf: result.studyNoteURL, encoding: .utf8)
        XCTAssertTrue(studyText.contains("[p.1][pdf-1]"))
        XCTAssertTrue(studyText.contains("[p.2][pdf-2]"))
        XCTAssertTrue(studyText.contains("#page=1"))
        XCTAssertTrue(studyText.contains("#page=2"))

        let loadedFlow = try await LeafspanInkPackageStore(rootURL: result.flowchartURL).loadDocument()
        let flow = try XCTUnwrap(loadedFlow)
        XCTAssertEqual(flow.nodes.count, 5)
        XCTAssertEqual(flow.connectors.count, 4)
        XCTAssertTrue(flow.nodes.contains { $0.title.contains("PDF 精読") })
        XCTAssertTrue(flow.connectors.contains { $0.label == "マインドマップ" })
    }

    func testFeatureGuideCatalogCoversV14BilingualCards() {
        let cards = LeafspanFeatureGuideCatalog.cards
        XCTAssertGreaterThanOrEqual(cards.count, 7)
        for card in cards {
            XCTAssertFalse(card.title(chinese: true).isEmpty)
            XCTAssertFalse(card.title(chinese: false).isEmpty)
            XCTAssertFalse(card.summary(chinese: true).isEmpty)
            XCTAssertFalse(card.summary(chinese: false).isEmpty)
        }
        XCTAssertTrue(cards.contains { $0.badge(chinese: true) == "v1.4 新增" })
        XCTAssertTrue(cards.contains { $0.badge(chinese: true) == "v1.5 新增" })
        XCTAssertTrue(cards.contains { $0.id == "livePreview" && $0.summary(chinese: true).contains("GFM") })
        XCTAssertTrue(cards.contains { $0.isPro })
        XCTAssertTrue(cards.contains { !$0.isPro })
    }
}
