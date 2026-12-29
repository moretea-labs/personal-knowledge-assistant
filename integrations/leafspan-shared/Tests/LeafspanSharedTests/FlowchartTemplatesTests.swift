import Foundation
import XCTest
@testable import LeafspanShared

final class FlowchartTemplatesTests: XCTestCase {
    func testAllMermaidTemplatesProduceFencedMermaidBlocks() {
        for template in LeafspanMermaidTemplate.allCases {
            for language in LeafspanStudyLanguage.allCases {
                let snippet = template.markdownSnippet(language: language)
                XCTAssertTrue(snippet.hasPrefix("```mermaid\n"), "Missing opening fence for \(template)")
                XCTAssertTrue(snippet.hasSuffix("\n```"), "Missing closing fence for \(template)")
                XCTAssertFalse(template.localizedTitle(language: language).isEmpty)
            }
        }
        XCTAssertEqual(LeafspanMermaidTemplate.menuTitle(language: .japanese), "Mermaid 図テンプレート")
        XCTAssertTrue(LeafspanMermaidTemplate.flowchart.markdownSnippet(language: .japanese).contains("開始"))
    }

    func testCrossDocumentWikilinkFormatsByFileType() {
        XCTAssertEqual(
            LeafspanCrossDocumentLinkBuilder.wikilink(for: URL(fileURLWithPath: "/tmp/Arch.leafnote")),
            "![[Arch.leafnote]]"
        )
        XCTAssertEqual(
            LeafspanCrossDocumentLinkBuilder.wikilink(for: URL(fileURLWithPath: "/tmp/Spec.md")),
            "[[Spec]]"
        )
        XCTAssertEqual(
            LeafspanCrossDocumentLinkBuilder.wikilink(for: URL(fileURLWithPath: "/tmp/Paper.pdf")),
            "[[Paper.pdf]]"
        )
    }

    func testCreateEmbeddedFlowchartPackageCreatesSeededNonCollidingPackages() async throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("leafspan-flow-embed-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let first = try await LeafspanCrossDocumentLinkBuilder.createEmbeddedFlowchartPackage(
            baseTitle: "登录流程",
            in: tempDir,
            chinese: true
        )
        let second = try await LeafspanCrossDocumentLinkBuilder.createEmbeddedFlowchartPackage(
            baseTitle: "登录流程",
            in: tempDir,
            chinese: true
        )

        XCTAssertEqual(first.lastPathComponent, "登录流程.leafnote")
        XCTAssertEqual(second.lastPathComponent, "登录流程 2.leafnote")

        let store = LeafspanInkPackageStore(rootURL: first)
        let loadedOptional = try await store.loadDocument()
        let loaded = try XCTUnwrap(loadedOptional)
        XCTAssertEqual(loaded.canvasMode, .infinite)
        XCTAssertEqual(loaded.paperPreset, .infinite)
        XCTAssertEqual(loaded.orientation, .landscape)
        XCTAssertFalse(loaded.nodes.isEmpty)
        XCTAssertFalse(loaded.connectors.isEmpty)
        XCTAssertEqual(loaded.nodes.first?.title, "开始")
        let integrity = try await store.verifyPackageIntegrity()
        XCTAssertTrue(integrity.isComplete)
        XCTAssertTrue(integrity.missingLayerIDs.isEmpty)
    }

    func testCreateEmbeddedFlowchartPackageSanitizesDotAndControlTitles() async throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("leafspan-flow-sanitize-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let dotTitle = try await LeafspanCrossDocumentLinkBuilder.createEmbeddedFlowchartPackage(
            baseTitle: "..",
            in: tempDir,
            chinese: false
        )
        XCTAssertEqual(dotTitle.lastPathComponent, "Flowchart.leafnote")

        let hiddenTitle = try await LeafspanCrossDocumentLinkBuilder.createEmbeddedFlowchartPackage(
            baseTitle: ".secret\\flow\nline",
            in: tempDir,
            chinese: false
        )
        XCTAssertEqual(hiddenTitle.lastPathComponent, "secret-flow line.leafnote")
        XCTAssertFalse(hiddenTitle.lastPathComponent.hasPrefix("."))
    }

    func testCreateEmbeddedFlowchartPackageSkipsEvictedPlaceholderAndSymlinksAndRejectsUnsafeDirectory() async throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("leafspan-flow-safety-\(UUID().uuidString)", isDirectory: true)
        let dir = base.appendingPathComponent("Notes", isDirectory: true)
        let outside = base.appendingPathComponent("Outside", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }

        // 1. Evicted iCloud placeholder `.Roadmap.leafnote.icloud` must advance suffix to `Roadmap 2.leafnote`.
        let evictedPlaceholder = dir.appendingPathComponent(".Roadmap.leafnote.icloud", isDirectory: false)
        try Data("bplist00".utf8).write(to: evictedPlaceholder)

        // 2. Dangling symlink at `Roadmap 2.leafnote` must also be treated as occupied -> `Roadmap 3.leafnote`.
        let danglingSymlink = dir.appendingPathComponent("Roadmap 2.leafnote", isDirectory: false)
        try fm.createSymbolicLink(at: danglingSymlink, withDestinationURL: outside.appendingPathComponent("Missing.leafnote"))

        let created = try await LeafspanCrossDocumentLinkBuilder.createEmbeddedFlowchartPackage(
            baseTitle: "Roadmap",
            in: dir,
            chinese: false
        )
        XCTAssertEqual(created.lastPathComponent, "Roadmap 3.leafnote")
        let integrity = try await LeafspanInkPackageStore(rootURL: created).verifyPackageIntegrity()
        XCTAssertTrue(integrity.isComplete)

        // 3. Symlinked destination directory must be rejected without writing outside.
        let symlinkDir = base.appendingPathComponent("LinkedNotes", isDirectory: true)
        try fm.createSymbolicLink(at: symlinkDir, withDestinationURL: outside)
        do {
            _ = try await LeafspanCrossDocumentLinkBuilder.createEmbeddedFlowchartPackage(
                baseTitle: "Escape",
                in: symlinkDir,
                chinese: false
            )
            XCTFail("Expected symlinked directory to fail")
        } catch {
            XCTAssertFalse(fm.fileExists(atPath: outside.appendingPathComponent("Escape.leafnote").path))
        }

        // 4. Evicted destination directory placeholder `.Archived.icloud` must be rejected.
        let evictedDirTarget = base.appendingPathComponent("Archived", isDirectory: true)
        try Data("bplist00".utf8).write(to: base.appendingPathComponent(".Archived.icloud", isDirectory: false))
        do {
            _ = try await LeafspanCrossDocumentLinkBuilder.createEmbeddedFlowchartPackage(
                baseTitle: "Nested",
                in: evictedDirTarget,
                chinese: false
            )
            XCTFail("Expected evicted directory placeholder to fail")
        } catch {
            XCTAssertFalse(fm.fileExists(atPath: evictedDirTarget.path))
        }
    }
}
