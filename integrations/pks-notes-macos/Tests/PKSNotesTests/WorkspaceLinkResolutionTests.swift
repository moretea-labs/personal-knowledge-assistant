import Foundation
import XCTest
@testable import PKSNotes

final class WorkspaceLinkResolutionTests: XCTestCase {
    func testRootRelativeLinkPrefersDirectoryRootOverNestedSourcePath() throws {
        let root = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }

        let source = root.appendingPathComponent("Notes/Source.md")
        let nestedDecoy = root.appendingPathComponent("Notes/References/Target.md")
        let rootTarget = root.appendingPathComponent("References/Target.md")
        try write("# Source", to: source)
        try write("# Nested decoy", to: nestedDecoy)
        try write("# Root target", to: rootTarget)

        let resolved = WorkspaceFiles.resolveLinkedTarget(
            "/References/Target.md#Overview",
            from: source,
            in: root
        )
        XCTAssertEqual(resolved?.standardizedFileURL.path, rootTarget.standardizedFileURL.path)

        let candidates = [nestedDecoy, rootTarget]
        let basenames = Dictionary(grouping: candidates, by: {
            $0.deletingPathExtension().lastPathComponent
        })
        XCTAssertTrue(WorkspaceFiles.linkedTargetMatches(
            "/References/Target.md#Overview",
            from: source,
            target: rootTarget,
            in: root,
            candidateBasenames: basenames
        ))
        XCTAssertFalse(WorkspaceFiles.linkedTargetMatches(
            "/References/Target.md#Overview",
            from: source,
            target: nestedDecoy,
            in: root,
            candidateBasenames: basenames
        ))
    }

    func testRelativeSubpathPrefersSourceDirectoryThenSupportsParentTraversal() throws {
        let root = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }

        let source = root.appendingPathComponent("Notes/Deep/Source.md")
        let localTarget = root.appendingPathComponent("Notes/Deep/References/Target.md")
        let rootTarget = root.appendingPathComponent("References/Target.md")
        try write("# Source", to: source)
        try write("# Local target", to: localTarget)
        try write("# Root target", to: rootTarget)

        let local = WorkspaceFiles.resolveLinkedTarget(
            "References/Target.md",
            from: source,
            in: root
        )
        XCTAssertEqual(local?.standardizedFileURL.path, localTarget.standardizedFileURL.path)

        let parentRelative = WorkspaceFiles.resolveLinkedTarget(
            "../../References/Target.md",
            from: source,
            in: root
        )
        XCTAssertEqual(parentRelative?.standardizedFileURL.path, rootTarget.standardizedFileURL.path)
    }

    func testEncodedExtensionlessSubpathResolvesMarkdownAndIgnoresFragment() throws {
        let root = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }

        let source = root.appendingPathComponent("Notes/Deep/Source.md")
        let target = root.appendingPathComponent("Notes/Shared Folder/Target Note.md")
        try write("# Source", to: source)
        try write("# Target", to: target)

        let resolved = WorkspaceFiles.resolveKnowledgeTarget(
            "../Shared%20Folder/Target%20Note#Section",
            from: source,
            in: root
        )
        XCTAssertEqual(resolved?.standardizedFileURL.path, target.standardizedFileURL.path)
    }

    func testRelativePDFSubpathWithEncodedSpacesResolvesInsideDirectory() throws {
        let root = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }

        let source = root.appendingPathComponent("Notes/Source.md")
        let pdf = root.appendingPathComponent("Attachments/Reference Guide.pdf")
        try write("# Source", to: source)
        try FileManager.default.createDirectory(
            at: pdf.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data([37, 80, 68, 70]).write(to: pdf)

        let resolved = WorkspaceFiles.resolveLinkedTarget(
            "../Attachments/Reference%20Guide.pdf#page=4",
            from: source,
            in: root
        )
        XCTAssertEqual(resolved?.standardizedFileURL.path, pdf.standardizedFileURL.path)
    }

    func testRelativeLinkCannotEscapeSelectedDirectory() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Link-Containment-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Workspace", isDirectory: true)
        let source = root.appendingPathComponent("Notes/Source.md")
        let outside = base.appendingPathComponent("Outside.md")
        try write("# Source", to: source)
        try write("# Outside", to: outside)
        defer { try? FileManager.default.removeItem(at: base) }

        XCTAssertNil(WorkspaceFiles.resolveLinkedTarget(
            "../../Outside.md",
            from: source,
            in: root
        ))
    }

    private func makeWorkspace() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Link-Resolution-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func write(_ contents: String, to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try contents.write(to: url, atomically: true, encoding: .utf8)
    }
}
