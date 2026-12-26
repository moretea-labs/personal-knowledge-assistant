import Foundation
import XCTest
@testable import LeafspanShared

final class LinkClassificationTests: XCTestCase {
    func testClassifyURLStringDistinguishesAllThreeKinds() {
        XCTAssertEqual(LeafspanLinkKind.classify(urlString: "https://moretea-lab.tech"), .externalWeb)
        XCTAssertEqual(LeafspanLinkKind.classify(urlString: "http://example.com/docs"), .externalWeb)
        XCTAssertEqual(LeafspanLinkKind.classify(urlString: "mailto:hi@moretea-lab.tech"), .externalWeb)
        XCTAssertEqual(LeafspanLinkKind.classify(urlString: "  HTTPS://EXAMPLE.COM "), .externalWeb)

        XCTAssertEqual(LeafspanLinkKind.classify(urlString: "#section-1"), .sameDocumentAnchor)
        XCTAssertEqual(LeafspanLinkKind.classify(urlString: "  #中文标题"), .sameDocumentAnchor)

        XCTAssertEqual(LeafspanLinkKind.classify(urlString: "01-欢迎使用 Leafspan"), .internalWorkspace)
        XCTAssertEqual(LeafspanLinkKind.classify(urlString: "folder/note.md#heading"), .internalWorkspace)
        XCTAssertEqual(LeafspanLinkKind.classify(urlString: "leafspan-wikilink://Note"), .internalWorkspace)
    }

    func testClassifyParsedURLMatchesURLStringBehavior() {
        XCTAssertEqual(
            LeafspanLinkKind.classify(url: URL(string: "https://moretea-lab.tech"), rawString: "https://moretea-lab.tech"),
            .externalWeb
        )
        XCTAssertEqual(
            LeafspanLinkKind.classify(url: URL(string: "#overview"), rawString: "#overview"),
            .sameDocumentAnchor
        )
        XCTAssertEqual(
            LeafspanLinkKind.classify(url: LeafspanWikiLinkCodec.wikiLinkURL(for: "Guide#page-1"), rawString: "Guide#page-1"),
            .internalWorkspace
        )
    }

    func testMarkdownLinkNormalizerEncodesCJKAnchorsAndSkipsCodeSpans() {
        let input = "Keep `[code](foo bar)` and link [章节](#5-对齐宽表格与嵌套清单) and [path](notes/my file.md)"
        let normalized = LeafspanMarkdownLinkNormalizer.normalizeLinkDestinations(in: input)
        XCTAssertTrue(normalized.contains("`[code](foo bar)`"))
        XCTAssertTrue(normalized.contains("[章节](#5-%E5%AF%B9%E9%BD%90%E5%AE%BD%E8%A1%A8%E6%A0%BC%E4%B8%8E%E5%B5%8C%E5%A5%97%E6%B8%85%E5%8D%95)"))
        XCTAssertTrue(normalized.contains("[path](notes/my%20file.md)"))
    }

    func testStarterGuideShowcaseAnchorsResolveToActualHeadingsInBothLanguages() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-ShowcaseAnchor-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let regex = try NSRegularExpression(pattern: #"\]\((#[^)]+)\)"#)
        for lang in [LeafspanStarterGuideKit.Language.simplifiedChinese, .english] {
            let result = try await LeafspanStarterGuideKit.createStarterGuide(in: root, language: lang)
            let showcaseURL = try XCTUnwrap(result.showcaseNoteURL)
            let showcase = try String(contentsOf: showcaseURL, encoding: .utf8)
            let parsed = LeafspanWorkspaceIndexParser.parseMarkdown(showcase, fallbackTitle: "Showcase")
            let headingSlugs = Set(parsed.headings.map(\.slug))
            let ns = showcase as NSString
            let matches = regex.matches(in: showcase, range: NSRange(location: 0, length: ns.length))
            XCTAssertGreaterThanOrEqual(matches.count, 1, "Expected at least one same-doc anchor in \(lang) showcase")
            for match in matches {
                let rawAnchor = ns.substring(with: match.range(at: 1))
                let targetSlug = LeafspanWorkspaceIndexParser.headingSlug(String(rawAnchor.dropFirst()))
                XCTAssertTrue(
                    headingSlugs.contains(targetSlug),
                    "Broken showcase anchor '\(rawAnchor)' (slug '\(targetSlug)') in \(lang); available slugs: \(headingSlugs)"
                )
            }
        }
    }
}
