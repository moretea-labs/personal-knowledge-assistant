import Foundation
import LeafspanShared
import XCTest
@testable import Leafspan

@MainActor
final class LeafspanIPadMarkdownExportTests: XCTestCase {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-md-export-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testSanitizedBaseNameReplacesPathSeparatorsAndHandlesEmpty() {
        XCTAssertEqual(
            IPadMarkdownExportService.sanitizedBaseName(title: "Project/Spec:v1", sourceURL: nil),
            "Project-Spec-v1"
        )
        XCTAssertEqual(
            IPadMarkdownExportService.sanitizedBaseName(title: "   ", sourceURL: nil),
            "Leafspan-Document"
        )
        let url = URL(fileURLWithPath: "/tmp/Research Notes.md")
        XCTAssertEqual(
            IPadMarkdownExportService.sanitizedBaseName(title: "Fallback", sourceURL: url),
            "Research Notes"
        )
    }

    func testRenderStandaloneHTMLIncludesContentAndEscapesTitle() {
        let html = IPadMarkdownExportService.renderStandaloneHTML(
            markdown: "# Hello Leafspan\n\n- [x] Export parity\n\n| A | B |\n| --- | --- |\n| 1 | 2 |",
            title: "Note <1>",
            sourceURL: URL(fileURLWithPath: "/tmp/note.md"),
            theme: nil,
            isDark: false
        )
        XCTAssertTrue(html.contains("<title>Note &lt;1&gt;</title>"))
        XCTAssertTrue(html.contains("Hello Leafspan"))
        XCTAssertTrue(html.contains("Export parity"))
        XCTAssertTrue(html.contains("<table>"))
        XCTAssertTrue(html.contains("data-leafspan-inline-ready") || html.contains("<!doctype html>"))
    }

    func testExportHTMLWritesUTF8FileToRequestedDirectory() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let sourceURL = dir.appendingPathComponent("Quarterly Review.md")
        let outputURL = try IPadMarkdownExportService.exportHTML(
            markdown: "## Summary\n\nShipped **Markdown** export.",
            title: "Quarterly Review",
            sourceURL: sourceURL,
            theme: nil,
            isDark: true,
            outputDirectory: dir
        )

        XCTAssertEqual(outputURL.lastPathComponent, "Quarterly Review.html")
        XCTAssertTrue(FileManager.default.fileExists(atPath: outputURL.path))
        let content = try String(contentsOf: outputURL, encoding: .utf8)
        XCTAssertTrue(content.contains("Summary"))
        XCTAssertTrue(content.contains("<strong>Markdown</strong>"))
        XCTAssertTrue(content.contains("#111318"))
    }
}
