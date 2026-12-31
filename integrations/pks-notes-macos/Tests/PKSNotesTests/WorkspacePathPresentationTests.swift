import Foundation
import XCTest
@testable import PKSNotes

final class WorkspacePathPresentationTests: XCTestCase {
    func testNestedPathShowsWorkspaceAndFoldersWithoutFilename() throws {
        let root = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }

        let directory = root.appendingPathComponent("Notes/Reference", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("Spring Upgrade.md")
        try "# Spring".write(to: file, atomically: true, encoding: .utf8)

        let presentation = try XCTUnwrap(
            WorkspacePathPresentation.make(file: file, in: root, workspaceName: "Learning")
        )

        XCTAssertEqual(presentation.breadcrumb, "Learning › Notes › Reference")
        XCTAssertFalse(presentation.breadcrumb.contains("Spring Upgrade.md"))
        XCTAssertEqual(
            presentation.fullPath,
            directory.resolvingSymlinksInPath().standardizedFileURL.path
        )
    }

    func testRootLevelFileShowsOnlyWorkspaceName() throws {
        let root = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }

        let file = root.appendingPathComponent("Start Here.md")
        try "# Start".write(to: file, atomically: true, encoding: .utf8)

        let presentation = try XCTUnwrap(
            WorkspacePathPresentation.make(file: file, in: root, workspaceName: "Learning")
        )

        XCTAssertEqual(presentation.breadcrumb, "Learning")
        XCTAssertFalse(presentation.breadcrumb.contains("Start Here.md"))
    }

    func testSymlinkedWorkspaceRootKeepsCanonicalBreadcrumb() throws {
        let root = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }

        let directory = root.appendingPathComponent("Notes/Reference", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("Spring Upgrade.md")
        try "# Spring".write(to: file, atomically: true, encoding: .utf8)

        let alias = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Workspace-Alias-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: root)
        defer { try? FileManager.default.removeItem(at: alias) }

        let aliasedFile = alias.appendingPathComponent("Notes/Reference/Spring Upgrade.md")
        let presentation = try XCTUnwrap(
            WorkspacePathPresentation.make(file: aliasedFile, in: alias, workspaceName: "Learning")
        )

        XCTAssertEqual(presentation.breadcrumb, "Learning › Notes › Reference")
        XCTAssertEqual(presentation.fullPath, directory.resolvingSymlinksInPath().standardizedFileURL.path)
    }

    func testFilesystemRootContainmentAndRelativePaths() {
        let root = URL(fileURLWithPath: "/", isDirectory: true)
        // Use a stable, non-symlink system directory: the temporary directory
        // can retain symlinked ancestors even after resolving its final URL.
        let child = URL(fileURLWithPath: "/System/Library/Frameworks", isDirectory: true)

        XCTAssertTrue(WorkspaceFiles.contains(child, in: root))
        XCTAssertFalse(WorkspaceFiles.contains(root, in: root))
        XCTAssertEqual(
            NoteNavigationStore.relativePath(URL(fileURLWithPath: "/private/tmp/Leafspan.md"), in: root),
            "private/tmp/Leafspan.md"
        )
        XCTAssertNil(NoteNavigationStore.relativePath(root, in: root))
    }

    func testCompactBreadcrumbCollapsesMiddleFoldersAtSegmentBoundariesForCJKAndDeepPaths() throws {
        let root = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }

        let directory = root.appendingPathComponent("01-后端/02-微服务/05-Spring Batch", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("Overview.md")
        try "# Overview".write(to: file, atomically: true, encoding: .utf8)

        let presentation = try XCTUnwrap(
            WorkspacePathPresentation.make(file: file, in: root, workspaceName: "技术笔记")
        )

        XCTAssertEqual(presentation.breadcrumb, "技术笔记 › 01-后端 › 02-微服务 › 05-Spring Batch")
        XCTAssertEqual(
            presentation.compactBreadcrumb(maxDisplayUnits: 30),
            "技术笔记 › … › 05-Spring Batch"
        )
        XCTAssertEqual(
            presentation.compactBreadcrumb(maxDisplayUnits: 64),
            presentation.breadcrumb
        )
    }

    func testCompactBreadcrumbFallsBackToTailSegmentWhenTwoLongSegmentsExceedBudget() {
        let compact = WorkspacePathPresentation.compactBreadcrumb(
            from: "Personal Knowledge Studio › 05-Spring Batch",
            maxDisplayUnits: 24
        )
        XCTAssertEqual(compact, "… › 05-Spring Batch")
    }

    func testFileOutsideWorkspaceHasNoPathPresentation() throws {
        let root = try makeWorkspace()
        let outside = root.deletingLastPathComponent()
            .appendingPathComponent("Outside-\(UUID().uuidString).md")
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: outside)
        }
        try "# Outside".write(to: outside, atomically: true, encoding: .utf8)

        XCTAssertNil(
            WorkspacePathPresentation.make(file: outside, in: root, workspaceName: "Learning")
        )
    }

    private func makeWorkspace() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Path-Presentation-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }
}

final class WorkspacePathPresentationCanonicalPathTests: XCTestCase {
    func testCanonicalAbsolutePathResolvesSymbolicLinkToTarget() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Canonical-Path-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let target = root.appendingPathComponent("actual/Reference Note.md")
        try FileManager.default.createDirectory(
            at: target.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try "# Reference".write(to: target, atomically: true, encoding: .utf8)

        let alias = root.appendingPathComponent("alias.md")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: target)

        XCTAssertEqual(
            WorkspacePathPresentation.canonicalAbsolutePath(for: alias),
            target.standardizedFileURL.resolvingSymlinksInPath().path
        )
    }
}
