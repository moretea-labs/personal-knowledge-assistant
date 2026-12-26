import Foundation
import XCTest
@testable import LeafspanShared

final class WorkspacePathUtilitiesBoundaryTests: XCTestCase {
    private func makeTempDir(_ label: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-wpu-boundary-\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testUniqueDestinationURLSkipsDanglingAndLiveSymlinks() throws {
        let fm = FileManager.default
        let dir = try makeTempDir("dest-symlink")
        defer { try? fm.removeItem(at: dir) }

        let missingTarget = dir.appendingPathComponent("missing-target.md")
        let dangling = dir.appendingPathComponent("Draft.md")
        try fm.createSymbolicLink(at: dangling, withDestinationURL: missingTarget)
        XCTAssertFalse(fm.fileExists(atPath: dangling.path))
        XCTAssertNotNil(try? fm.attributesOfItem(atPath: dangling.path))

        let liveTarget = dir.appendingPathComponent("outside.md")
        try Data("keep".utf8).write(to: liveTarget)
        let secondSymlink = dir.appendingPathComponent("Draft 2.md")
        try fm.createSymbolicLink(at: secondSymlink, withDestinationURL: liveTarget)

        let candidate = LeafspanWorkspacePathUtilities.uniqueDestinationURL(
            directory: dir,
            baseName: "Draft",
            pathExtension: "md",
            fileManager: fm
        )
        XCTAssertEqual(candidate.lastPathComponent, "Draft 3.md")
        XCTAssertEqual(try Data(contentsOf: liveTarget), Data("keep".utf8))
        XCTAssertFalse(fm.fileExists(atPath: missingTarget.path))
    }

    func testUniqueDuplicateURLSkipsDanglingSymlinkWithDefaultAndCustomSuffix() throws {
        let fm = FileManager.default
        let dir = try makeTempDir("dup-symlink")
        defer { try? fm.removeItem(at: dir) }

        let source = dir.appendingPathComponent("Spec.md")
        try Data("spec".utf8).write(to: source)

        let missingTarget = dir.appendingPathComponent("nonexistent.md")
        let danglingDup = dir.appendingPathComponent("Spec copy.md")
        try fm.createSymbolicLink(at: danglingDup, withDestinationURL: missingTarget)

        let dup = LeafspanWorkspacePathUtilities.uniqueDuplicateURL(for: source, fileManager: fm)
        XCTAssertEqual(dup.lastPathComponent, "Spec copy 2.md")
        XCTAssertFalse(fm.fileExists(atPath: missingTarget.path))

        let noExtSource = dir.appendingPathComponent("Makefile")
        try Data("all:".utf8).write(to: noExtSource)
        let danglingNoExt = dir.appendingPathComponent("Makefile bak")
        try fm.createSymbolicLink(at: danglingNoExt, withDestinationURL: missingTarget)

        let noExtDup = LeafspanWorkspacePathUtilities.uniqueDuplicateURL(
            for: noExtSource,
            copySuffix: "bak",
            fileManager: fm
        )
        XCTAssertEqual(noExtDup.lastPathComponent, "Makefile bak 2")
    }

    func testSanitizedRenameFilenamePreservesDotsAndRejectsEmptyStem() {
        XCTAssertEqual(
            LeafspanWorkspacePathUtilities.sanitizedRenameFilename(
                "v1.2 Release Notes",
                originalFilename: "Draft.md",
                isFolder: false
            ),
            "v1.2 Release Notes.md"
        )
        XCTAssertNil(
            LeafspanWorkspacePathUtilities.sanitizedRenameFilename(
                ".md",
                originalFilename: "Draft.md",
                isFolder: false
            )
        )
        XCTAssertNil(
            LeafspanWorkspacePathUtilities.sanitizedRenameFilename(
                "..md",
                originalFilename: "Draft.md",
                isFolder: false
            )
        )
        XCTAssertNil(
            LeafspanWorkspacePathUtilities.sanitizedRenameFilename(
                "...md",
                originalFilename: "Draft.md",
                isFolder: false
            )
        )
    }

    func testRebasedSubtreeAndIsContainedBoundaryCases() throws {
        let fm = FileManager.default
        let root = try makeTempDir("rebase")
        defer { try? fm.removeItem(at: root) }

        let oldFolder = root.appendingPathComponent("Old", isDirectory: true)
        let newFolder = root.appendingPathComponent("New", isDirectory: true)
        let siblingFolder = root.appendingPathComponent("OldExtra", isDirectory: true)
        let nestedNote = oldFolder.appendingPathComponent("Sub/Note.md")
        let siblingNote = siblingFolder.appendingPathComponent("Keep.md")
        try fm.createDirectory(at: nestedNote.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createDirectory(at: siblingFolder, withIntermediateDirectories: true)
        try Data("n".utf8).write(to: nestedNote)
        try Data("s".utf8).write(to: siblingNote)

        XCTAssertTrue(LeafspanWorkspacePathUtilities.isContained(nestedNote, in: oldFolder))
        XCTAssertFalse(LeafspanWorkspacePathUtilities.isContained(siblingNote, in: oldFolder))

        let tree = [
            LeafspanDocument(
                url: oldFolder.appendingPathComponent("Sub", isDirectory: true),
                kind: .folder,
                children: [LeafspanDocument(url: nestedNote, kind: .markdown)]
            ),
            LeafspanDocument(url: siblingNote, kind: .markdown)
        ]

        let rebased = LeafspanWorkspacePathUtilities.rebasedSubtree(tree, oldRoot: oldFolder, newRoot: newFolder)
        XCTAssertEqual(rebased[0].url.standardizedFileURL.path, newFolder.appendingPathComponent("Sub").standardizedFileURL.path)
        XCTAssertEqual(rebased[0].children[0].url.standardizedFileURL.path, newFolder.appendingPathComponent("Sub/Note.md").standardizedFileURL.path)
        XCTAssertEqual(rebased[1].url.standardizedFileURL.path, siblingNote.standardizedFileURL.path)

        XCTAssertNil(LeafspanWorkspacePathUtilities.rebasedURL(for: nestedNote, oldRoot: oldFolder, newRoot: nil))
        XCTAssertEqual(
            LeafspanWorkspacePathUtilities.rebasedURL(for: siblingNote, oldRoot: oldFolder, newRoot: nil)?.path,
            siblingNote.standardizedFileURL.path
        )
    }

    func testUniqueDestinationAndDuplicateSkipHiddenICloudPlaceholders() throws {
        let fm = FileManager.default
        let dir = try makeTempDir("icloud-slot")
        defer { try? fm.removeItem(at: dir) }

        let evictedNotePlaceholder = dir.appendingPathComponent(".Draft.md.icloud")
        try Data("stub".utf8).write(to: evictedNotePlaceholder)
        let noteCandidate = LeafspanWorkspacePathUtilities.uniqueDestinationURL(
            directory: dir,
            baseName: "Draft",
            pathExtension: "md",
            fileManager: fm
        )
        XCTAssertEqual(noteCandidate.lastPathComponent, "Draft 2.md")

        let evictedFolderPlaceholder = dir.appendingPathComponent(".Projects.icloud")
        try Data("stub".utf8).write(to: evictedFolderPlaceholder)
        let folderCandidate = LeafspanWorkspacePathUtilities.uniqueDestinationURL(
            directory: dir,
            baseName: "Projects",
            pathExtension: nil,
            fileManager: fm
        )
        XCTAssertEqual(folderCandidate.lastPathComponent, "Projects 2")

        let source = dir.appendingPathComponent("Spec.md")
        try Data("spec".utf8).write(to: source)
        let evictedDupPlaceholder = dir.appendingPathComponent(".Spec Copy.md.icloud")
        try Data("stub".utf8).write(to: evictedDupPlaceholder)
        let dupCandidate = LeafspanWorkspacePathUtilities.uniqueDuplicateURL(
            for: source,
            copySuffix: "Copy",
            fileManager: fm
        )
        XCTAssertEqual(dupCandidate.lastPathComponent, "Spec Copy 2.md")
    }
}
