import Foundation
import LeafspanShared
import XCTest

final class WorkspaceAccessTests: XCTestCase {
    private func makeTempWorkspace() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafspanWorkspaceAccessTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    func testScanFiltersIgnoredDirectoriesHiddenFilesSymlinksAndNonLeafspanFiles() throws {
        let fm = FileManager.default
        let root = try makeTempWorkspace()
        let external = try makeTempWorkspace()
        defer {
            try? fm.removeItem(at: root)
            try? fm.removeItem(at: external)
        }

        // Valid files
        try Data("# Hello".utf8).write(to: root.appendingPathComponent("note.md"))
        try Data("%PDF-1.4".utf8).write(to: root.appendingPathComponent("paper.pdf"))
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: root.appendingPathComponent("diagram.png"))

        // Non-Leafspan files (should be excluded)
        try Data("print('hi')".utf8).write(to: root.appendingPathComponent("script.py"))
        try Data("plain".utf8).write(to: root.appendingPathComponent("notes.txt"))
        try Data("{}".utf8).write(to: root.appendingPathComponent("config.json"))

        // Hidden file and hidden directory (should be excluded)
        try Data("secret".utf8).write(to: root.appendingPathComponent(".hidden.md"))
        let hiddenDir = root.appendingPathComponent(".git", isDirectory: true)
        try fm.createDirectory(at: hiddenDir, withIntermediateDirectories: true)
        try Data("ignored".utf8).write(to: hiddenDir.appendingPathComponent("readme.md"))

        // Built-in ignored directory names (should be excluded)
        for ignored in ["node_modules", ".build", "DerivedData", "__pycache__", "Pods", "venv", "dist", "build", "target", "Caches"] {
            let dir = root.appendingPathComponent(ignored, isDirectory: true)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data("ignored".utf8).write(to: dir.appendingPathComponent("inside.md"))
        }

        // External file and symlink pointing outside workspace (should be excluded)
        let outsideFile = external.appendingPathComponent("outside.md")
        try Data("outside".utf8).write(to: outsideFile)
        try fm.createSymbolicLink(at: root.appendingPathComponent("escape.md"), withDestinationURL: outsideFile)

        // Internal symlink pointing inside workspace (should also be excluded)
        try fm.createSymbolicLink(
            at: root.appendingPathComponent("alias.md"),
            withDestinationURL: root.appendingPathComponent("note.md")
        )

        let docs = try LeafspanWorkspaceScanner.scan(root: root)
        let names = docs.map(\.name)
        XCTAssertEqual(names, ["diagram.png", "note", "paper.pdf"])
        XCTAssertEqual(docs.map(\.kind), [.image, .markdown, .pdf])
    }

    func testScanRespectsRecursiveFalseAndMaxDepth() throws {
        let fm = FileManager.default
        let root = try makeTempWorkspace()
        defer { try? fm.removeItem(at: root) }

        let d1 = root.appendingPathComponent("level1", isDirectory: true)
        let d2 = d1.appendingPathComponent("level2", isDirectory: true)
        let d3 = d2.appendingPathComponent("level3", isDirectory: true)
        try fm.createDirectory(at: d3, withIntermediateDirectories: true)

        try Data("l1".utf8).write(to: d1.appendingPathComponent("a.md"))
        try Data("l2".utf8).write(to: d2.appendingPathComponent("b.md"))
        try Data("l3".utf8).write(to: d3.appendingPathComponent("c.md"))

        // Non-recursive: returns level1 folder with empty children
        let shallow = try LeafspanWorkspaceScanner.scan(root: root, recursive: false)
        XCTAssertEqual(shallow.count, 1)
        XCTAssertEqual(shallow[0].kind, .folder)
        XCTAssertEqual(shallow[0].name, "level1")
        XCTAssertTrue(shallow[0].children.isEmpty)

        // maxDepth: 0 behaves like non-recursive at depth 0
        let depth0 = try LeafspanWorkspaceScanner.scan(root: root, recursive: true, maxDepth: 0)
        XCTAssertEqual(depth0.count, 1)
        XCTAssertTrue(depth0[0].children.isEmpty)

        // maxDepth: 1 descends into level1 (sees a.md and level2 folder, but level2 has no children)
        let depth1 = try LeafspanWorkspaceScanner.scan(root: root, recursive: true, maxDepth: 1)
        let l1Children = depth1[0].children
        XCTAssertEqual(l1Children.map(\.name), ["level2", "a"])
        XCTAssertTrue(l1Children[0].children.isEmpty)

        // maxDepth: 2 descends into level2 (sees b.md and level3 folder with no children)
        let depth2 = try LeafspanWorkspaceScanner.scan(root: root, recursive: true, maxDepth: 2)
        let l2Children = depth2[0].children[0].children
        XCTAssertEqual(l2Children.map(\.name), ["level3", "b"])
        XCTAssertTrue(l2Children[0].children.isEmpty)
    }

    func testScanTreatsMindMapAndHandwrittenPackagesAsLeafDocuments() throws {
        let fm = FileManager.default
        let root = try makeTempWorkspace()
        defer { try? fm.removeItem(at: root) }

        let leafnotePkg = root.appendingPathComponent("Sketch.leafnote", isDirectory: true)
        let mindnodePkg = root.appendingPathComponent("Map.mindnode", isDirectory: true)
        try fm.createDirectory(at: leafnotePkg, withIntermediateDirectories: true)
        try fm.createDirectory(at: mindnodePkg, withIntermediateDirectories: true)
        try Data("inner".utf8).write(to: leafnotePkg.appendingPathComponent("canvas.json"))
        try Data("inner".utf8).write(to: mindnodePkg.appendingPathComponent("contents.xml"))

        let docs = try LeafspanWorkspaceScanner.scan(root: root)
        XCTAssertEqual(docs.count, 2)

        let byName = Dictionary(uniqueKeysWithValues: docs.map { ($0.name, $0) })
        let mindMap = try XCTUnwrap(byName["Map.mindnode"])
        XCTAssertEqual(mindMap.kind, .mindMap)
        XCTAssertTrue(mindMap.children.isEmpty)

        let handwritten = try XCTUnwrap(byName["Sketch"])
        XCTAssertEqual(handwritten.kind, .handwritten)
        XCTAssertTrue(handwritten.children.isEmpty)
    }

    func testScanSortsFoldersFirstThenLocalizedStandardCompare() throws {
        let fm = FileManager.default
        let root = try makeTempWorkspace()
        defer { try? fm.removeItem(at: root) }

        try fm.createDirectory(at: root.appendingPathComponent("Folder10", isDirectory: true), withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appendingPathComponent("Folder2", isDirectory: true), withIntermediateDirectories: true)
        try Data("10".utf8).write(to: root.appendingPathComponent("note10.md"))
        try Data("2".utf8).write(to: root.appendingPathComponent("note2.md"))
        try Data("a".utf8).write(to: root.appendingPathComponent("alpha.md"))

        let docs = try LeafspanWorkspaceScanner.scan(root: root)
        XCTAssertEqual(docs.map(\.name), ["Folder2", "Folder10", "alpha", "note2", "note10"])
        XCTAssertEqual(docs.prefix(2).map(\.kind), [.folder, .folder])
        XCTAssertEqual(docs.dropFirst(2).map(\.kind), [.markdown, .markdown, .markdown])
    }

    func testScanAppliesLeafspanIgnoreRulesForFilesAndDirectories() throws {
        let fm = FileManager.default
        let root = try makeTempWorkspace()
        defer { try? fm.removeItem(at: root) }

        let ignoreContent = """
        # Ignore scratch folder and draft markdown files
        scratch/
        draft-*.md
        """
        try Data(ignoreContent.utf8).write(to: root.appendingPathComponent(".leafspanignore"))

        let scratchDir = root.appendingPathComponent("scratch", isDirectory: true)
        try fm.createDirectory(at: scratchDir, withIntermediateDirectories: true)
        try Data("temp".utf8).write(to: scratchDir.appendingPathComponent("note.md"))
        try Data("draft".utf8).write(to: root.appendingPathComponent("draft-1.md"))
        try Data("keep".utf8).write(to: root.appendingPathComponent("final.md"))

        let docs = try LeafspanWorkspaceScanner.scan(root: root)
        XCTAssertEqual(docs.map(\.name), ["final"])
    }
}
