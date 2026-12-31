import Foundation
import XCTest
@testable import LeafspanShared

final class TagHierarchyAndLifecycleTests: XCTestCase {
    func testTagTreeBuildsHierarchyAndPreservesAncestorsOnFilter() {
        let index = LeafspanTagIndex.build(fromContentsByPath: [
            "/vault/a.md": "---\ntags: [project/alpha, project/beta]\nstatus: active\n---\nBody #work/q1",
            "/vault/b.md": "Notes #project/alpha #personal",
            "/vault/c.md": "---\nstatus: draft\npriority: high\n---\nPlain #personal"
        ])

        let fullTree = index.tagTree()
        let projectNode = fullTree.first(where: { $0.id == "project" })
        XCTAssertNotNil(projectNode)
        XCTAssertEqual(projectNode?.documentCount, 2)
        XCTAssertEqual(projectNode?.children.map(\.segment), ["alpha", "beta"])
        XCTAssertEqual(projectNode?.children.first?.depth, 1)
        XCTAssertEqual(projectNode?.children.first?.documentCount, 2)

        let filtered = index.tagTree(matching: "beta")
        XCTAssertEqual(filtered.map(\.id), ["project"])
        XCTAssertEqual(filtered.first?.children.map(\.fullPath), ["project/beta"])

        let keySummaries = index.frontmatterKeySummaries()
        XCTAssertEqual(keySummaries.first?.key, "status")
        XCTAssertEqual(keySummaries.first?.documentCount, 2)
        XCTAssertTrue(keySummaries.first?.sampleValues.contains("active") == true)
    }

    func testTransformRenameUpdatesFrontmatterAndInlineWhileSkippingCodeAndLinks() {
        let input = """
        ---
        title: Spec
        tags: [work, work/q1, personal]
        ---
        Track #work and #work/q1 today.
        Keep `#work` in code, [[#work]], [link](https://example.com/#work), and \\#work untouched.
        ```swift
        // #work inside fence
        ```
        """

        let result = LeafspanVaultTagMutator.transform(
            markdown: input,
            operation: .rename(from: "work", to: "projects", includeChildren: true)
        )

        XCTAssertTrue(result.changed)
        XCTAssertTrue(result.markdown.contains("tags: [projects, projects/q1, personal]"))
        XCTAssertTrue(result.markdown.contains("Track #projects and #projects/q1 today."))
        XCTAssertTrue(result.markdown.contains("Keep `#work` in code"))
        XCTAssertTrue(result.markdown.contains("[[#work]]"))
        XCTAssertTrue(result.markdown.contains("https://example.com/#work"))
        XCTAssertTrue(result.markdown.contains("\\#work"))
        XCTAssertTrue(result.markdown.contains("// #work inside fence"))
    }

    func testTransformMergeDeduplicatesFrontmatterAndInlineTags() {
        let input = """
        ---
        tags: [todo, tasks]
        ---
        Finish #todo and #tasks soon.
        """

        let result = LeafspanVaultTagMutator.transform(
            markdown: input,
            operation: .merge(from: "todo", into: "tasks", includeChildren: true)
        )

        XCTAssertTrue(result.changed)
        XCTAssertTrue(result.markdown.contains("tags: [tasks]"))
        XCTAssertTrue(result.markdown.contains("Finish and #tasks soon."))
    }

    func testTransformDeleteRemovesFrontmatterAndInlineCleanly() {
        let input = """
        ---
        tags: [archive/2025]
        ---
        Done with #archive/2025.
        """

        let result = LeafspanVaultTagMutator.transform(
            markdown: input,
            operation: .delete(tag: "archive", includeChildren: true)
        )

        XCTAssertTrue(result.changed)
        XCTAssertFalse(result.markdown.contains("tags:"))
        XCTAssertFalse(result.markdown.contains("#archive"))
        XCTAssertEqual(result.markdown.trimmingCharacters(in: .whitespacesAndNewlines), "Done with.")
    }

    func testApplyMutatesVaultFilesCoordinatedAndPreservesCRLF() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-tag-mutator-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let noteA = tempRoot.appendingPathComponent("a.md")
        let noteB = tempRoot.appendingPathComponent("b.md")
        try "Line 1 #old/sub\r\nLine 2\r\n".write(to: noteA, atomically: true, encoding: .utf8)
        try "Untouched #other\n".write(to: noteB, atomically: true, encoding: .utf8)

        let report = LeafspanVaultTagMutator.apply(
            .rename(from: "old", to: "new", includeChildren: true),
            in: tempRoot
        )

        XCTAssertEqual(report.updatedPaths, [noteA.standardizedFileURL.path])
        XCTAssertTrue(report.skippedCloudPaths.isEmpty)
        XCTAssertTrue(report.failedFiles.isEmpty)

        let updatedA = try String(contentsOf: noteA, encoding: .utf8)
        XCTAssertEqual(updatedA, "Line 1 #new/sub\r\nLine 2\r\n")
        let unchangedB = try String(contentsOf: noteB, encoding: .utf8)
        XCTAssertEqual(unchangedB, "Untouched #other\n")
    }
}
