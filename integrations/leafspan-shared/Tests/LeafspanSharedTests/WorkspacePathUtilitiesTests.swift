import Foundation
import XCTest
@testable import LeafspanShared

final class WorkspacePathUtilitiesTests: XCTestCase {
    func testIsSamePathIgnoresTrailingSlashAndHandlesOptionalsAndSymlinks() throws {
        let dirWithSlash = URL(fileURLWithPath: "/virtual/leafspan-root", isDirectory: true)
        let dirWithoutSlash = URL(fileURLWithPath: "/virtual/leafspan-root", isDirectory: false)
        let other = URL(fileURLWithPath: "/virtual/leafspan-other", isDirectory: true)

        XCTAssertTrue(LeafspanWorkspacePathUtilities.isSamePath(dirWithSlash, dirWithoutSlash))
        XCTAssertFalse(LeafspanWorkspacePathUtilities.isSamePath(dirWithSlash, other))
        XCTAssertTrue(LeafspanWorkspacePathUtilities.isSamePath(nil, nil))
        XCTAssertFalse(LeafspanWorkspacePathUtilities.isSamePath(dirWithSlash, nil))
        XCTAssertFalse(LeafspanWorkspacePathUtilities.isSamePath(nil, dirWithoutSlash))

        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("LeafspanSamePath-\(UUID().uuidString)", isDirectory: true)
        let realDir = tmp.appendingPathComponent("real", isDirectory: true)
        let linkDir = tmp.appendingPathComponent("link", isDirectory: true)
        try fm.createDirectory(at: realDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }
        try fm.createSymbolicLink(at: linkDir, withDestinationURL: realDir)
        let linkNoSlash = URL(fileURLWithPath: linkDir.path, isDirectory: false)

        XCTAssertFalse(LeafspanWorkspacePathUtilities.isSamePath(realDir, linkNoSlash))
        XCTAssertTrue(LeafspanWorkspacePathUtilities.isSamePath(realDir, linkNoSlash, resolveSymlinks: true))
    }

    func testRelativeLocatorAndDescendantHandleNilAndSameFolder() {
        let root = URL(fileURLWithPath: "/virtual/leafspan-root", isDirectory: true)
        let sibling = URL(fileURLWithPath: "/virtual/leafspan-root-other/note.md")

        XCTAssertFalse(LeafspanWorkspacePathUtilities.isDescendant(nil, ofFolder: root))
        XCTAssertFalse(LeafspanWorkspacePathUtilities.isDescendant(root, ofFolder: root))
        XCTAssertFalse(LeafspanWorkspacePathUtilities.isDescendant(sibling, ofFolder: root))

        XCTAssertFalse(LeafspanWorkspacePathUtilities.isSameOrDescendant(nil, of: root))
        XCTAssertTrue(LeafspanWorkspacePathUtilities.isSameOrDescendant(root, of: root))
        XCTAssertTrue(LeafspanWorkspacePathUtilities.isSameOrDescendant(root.appendingPathComponent("sub/note.md"), of: root))
        XCTAssertFalse(LeafspanWorkspacePathUtilities.isSameOrDescendant(sibling, of: root))

        XCTAssertNil(LeafspanWorkspacePathUtilities.relativeLocator(for: root, in: nil))
        XCTAssertNil(LeafspanWorkspacePathUtilities.relativeLocator(for: root, in: root))
        XCTAssertNil(LeafspanWorkspacePathUtilities.relativeLocator(for: sibling, in: root))
    }

    func testRebasedPathHandlesRootEqualityDescendantSiblingAndDeletion() {
        XCTAssertEqual(
            LeafspanWorkspacePathUtilities.rebasedPath("/a/b", oldRootPath: "/a/b", newRootPath: "/x/y"),
            "/x/y"
        )
        XCTAssertNil(
            LeafspanWorkspacePathUtilities.rebasedPath("/a/b", oldRootPath: "/a/b", newRootPath: nil)
        )
        XCTAssertEqual(
            LeafspanWorkspacePathUtilities.rebasedPath("/a/b/sub/doc.md", oldRootPath: "/a/b", newRootPath: "/x/y"),
            "/x/y/sub/doc.md"
        )
        XCTAssertEqual(
            LeafspanWorkspacePathUtilities.rebasedPath("/a/b/sub/doc.md", oldRootPath: "/a/b/", newRootPath: "/x/y/"),
            "/x/y/sub/doc.md"
        )
        XCTAssertNil(
            LeafspanWorkspacePathUtilities.rebasedPath("/a/b/sub/doc.md", oldRootPath: "/a/b", newRootPath: nil)
        )
        XCTAssertEqual(
            LeafspanWorkspacePathUtilities.rebasedPath("/a/bc/doc.md", oldRootPath: "/a/b", newRootPath: "/x/y"),
            "/a/bc/doc.md"
        )
        XCTAssertEqual(
            LeafspanWorkspacePathUtilities.rebasedPath("/sub/doc.md", oldRootPath: "/", newRootPath: "/archive"),
            "/archive/sub/doc.md"
        )
    }

    func testRebasedLocatorHandlesEqualityTrailingSlashSiblingAndDeletion() {
        XCTAssertEqual(
            LeafspanWorkspacePathUtilities.rebasedLocator("Notes", oldLocator: "Notes", newLocator: "Archive/Notes"),
            "Archive/Notes"
        )
        XCTAssertNil(
            LeafspanWorkspacePathUtilities.rebasedLocator("Notes", oldLocator: "Notes", newLocator: nil)
        )
        XCTAssertEqual(
            LeafspanWorkspacePathUtilities.rebasedLocator("Notes/a/b.md", oldLocator: "Notes/", newLocator: "Done/"),
            "Done/a/b.md"
        )
        XCTAssertEqual(
            LeafspanWorkspacePathUtilities.rebasedLocator("NotesExtra/a.md", oldLocator: "Notes", newLocator: "Done"),
            "NotesExtra/a.md"
        )
    }

    func testSanitizedPathComponentReplacesSeparatorsAndFallsBackOnInvalidNames() {
        XCTAssertEqual(LeafspanWorkspacePathUtilities.sanitizedPathComponent("  "), "Untitled")
        XCTAssertEqual(LeafspanWorkspacePathUtilities.sanitizedPathComponent("   ", fallback: "Note"), "Note")
        XCTAssertEqual(LeafspanWorkspacePathUtilities.sanitizedPathComponent("."), "Untitled")
        XCTAssertEqual(LeafspanWorkspacePathUtilities.sanitizedPathComponent(".."), "Untitled")
        XCTAssertEqual(LeafspanWorkspacePathUtilities.sanitizedPathComponent("a/b:c"), "a-b-c")
        XCTAssertEqual(LeafspanWorkspacePathUtilities.sanitizedPathComponent("  /\0:  "), "--")
        XCTAssertEqual(LeafspanWorkspacePathUtilities.sanitizedPathComponent("\0"), "Untitled")
    }

    func testSanitizedRenameFilenameHandlesExtensionsSeparatorsAndFolders() {
        XCTAssertNil(LeafspanWorkspacePathUtilities.sanitizedRenameFilename("   ", originalFilename: "Draft.md", isFolder: false))
        XCTAssertNil(LeafspanWorkspacePathUtilities.sanitizedRenameFilename(".", originalFilename: "Draft.md", isFolder: false))
        XCTAssertNil(LeafspanWorkspacePathUtilities.sanitizedRenameFilename("..", originalFilename: "Draft.md", isFolder: true))
        XCTAssertEqual(
            LeafspanWorkspacePathUtilities.sanitizedRenameFilename("A/B:C", originalFilename: "README", isFolder: false),
            "A-B-C"
        )
        XCTAssertEqual(
            LeafspanWorkspacePathUtilities.sanitizedRenameFilename("Report.MD", originalFilename: "Draft.md", isFolder: false),
            "Report.MD"
        )
        XCTAssertEqual(
            LeafspanWorkspacePathUtilities.sanitizedRenameFilename("Q4/Plan:Final", originalFilename: "Draft.md", isFolder: false),
            "Q4-Plan-Final.md"
        )
        XCTAssertEqual(
            LeafspanWorkspacePathUtilities.sanitizedRenameFilename("Folder/Name", originalFilename: "Old", isFolder: true),
            "Folder-Name"
        )
    }

    func testUniqueDestinationURLAvoidsCollisionsWithAndWithoutExtension() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("leafspan-wpu-dest-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        let first = LeafspanWorkspacePathUtilities.uniqueDestinationURL(
            directory: dir,
            baseName: "Doc/Title",
            pathExtension: "md",
            fileManager: fm
        )
        XCTAssertEqual(first.lastPathComponent, "Doc-Title.md")
        try Data("one".utf8).write(to: first)

        let second = LeafspanWorkspacePathUtilities.uniqueDestinationURL(
            directory: dir,
            baseName: "Doc/Title",
            pathExtension: "md",
            fileManager: fm
        )
        XCTAssertEqual(second.lastPathComponent, "Doc-Title 2.md")
        try Data("two".utf8).write(to: second)

        let third = LeafspanWorkspacePathUtilities.uniqueDestinationURL(
            directory: dir,
            baseName: "Doc/Title",
            pathExtension: "md",
            fileManager: fm
        )
        XCTAssertEqual(third.lastPathComponent, "Doc-Title 3.md")

        let noExt1 = LeafspanWorkspacePathUtilities.uniqueDestinationURL(
            directory: dir,
            baseName: "Folder",
            pathExtension: "  ",
            fileManager: fm
        )
        XCTAssertEqual(noExt1.lastPathComponent, "Folder")
        try fm.createDirectory(at: noExt1, withIntermediateDirectories: true)

        let noExt2 = LeafspanWorkspacePathUtilities.uniqueDestinationURL(
            directory: dir,
            baseName: "Folder",
            pathExtension: nil,
            fileManager: fm
        )
        XCTAssertEqual(noExt2.lastPathComponent, "Folder 2")
    }

    func testUniqueDuplicateURLAvoidsCollisionsWithCustomSuffixAndNoExtension() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("leafspan-wpu-dup-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        let source = dir.appendingPathComponent("Plan.md")
        try Data("orig".utf8).write(to: source)

        let dup1 = LeafspanWorkspacePathUtilities.uniqueDuplicateURL(for: source, fileManager: fm)
        XCTAssertEqual(dup1.lastPathComponent, "Plan copy.md")
        try Data("dup1".utf8).write(to: dup1)

        let dup2 = LeafspanWorkspacePathUtilities.uniqueDuplicateURL(for: source, fileManager: fm)
        XCTAssertEqual(dup2.lastPathComponent, "Plan copy 2.md")

        let plainSource = dir.appendingPathComponent("README")
        try Data("readme".utf8).write(to: plainSource)
        let plainDup1 = LeafspanWorkspacePathUtilities.uniqueDuplicateURL(
            for: plainSource,
            copySuffix: "bak",
            fileManager: fm
        )
        XCTAssertEqual(plainDup1.lastPathComponent, "README bak")
        try Data("bak1".utf8).write(to: plainDup1)

        let plainDup2 = LeafspanWorkspacePathUtilities.uniqueDuplicateURL(
            for: plainSource,
            copySuffix: "bak",
            fileManager: fm
        )
        XCTAssertEqual(plainDup2.lastPathComponent, "README bak 2")
    }
}
