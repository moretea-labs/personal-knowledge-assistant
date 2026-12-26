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

    func testWorkspaceFileIndexSnapshotSharesResolveAndBacklinkMatchSemantics() throws {
        let root = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }

        let source = root.appendingPathComponent("Source.md")
        let local = root.appendingPathComponent("Notes/Target.md")
        let other = root.appendingPathComponent("Archive/Target.md")
        try write("# Source", to: source)
        try write("# Local", to: local)
        try write("# Other", to: other)

        let index = WorkspaceFileIndexSnapshot(
            root: root,
            markdownFiles: [source, local, other]
        )

        XCTAssertNil(index.resolve("Target", from: source))
        XCTAssertEqual(
            index.resolve("Notes/Target.md", from: source)?.standardizedFileURL.path,
            local.standardizedFileURL.path
        )
        XCTAssertTrue(index.matches("Notes/Target.md", from: source, target: local))
        XCTAssertFalse(index.matches("Notes/Target.md", from: source, target: other))
        XCTAssertEqual(
            index.resolve("/Archive/Target.md", from: source)?.standardizedFileURL.path,
            other.standardizedFileURL.path
        )
        XCTAssertTrue(index.matches("/Archive/Target.md", from: source, target: other))
    }

    func testWorkspaceFileIndexSnapshotPatchesLocalFilesystemMutationsInMemory() throws {
        let root = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }

        let folder = root.appendingPathComponent("Notes", isDirectory: true)
        let movedFolder = root.appendingPathComponent("Renamed", isDirectory: true)
        let note = folder.appendingPathComponent("Alpha.md")
        let pdf = folder.appendingPathComponent("Guide.pdf")
        try write("# Alpha", to: note)
        try FileManager.default.createDirectory(
            at: pdf.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data([37, 80, 68, 70]).write(to: pdf)

        let entries = NoteTreePresentation.quickOpenEntries([
            NoteItem(url: note, children: nil),
            NoteItem(url: pdf, children: nil)
        ])
        let snapshot = WorkspaceFileIndexSnapshot(
            root: root,
            quickOpenEntries: entries,
            markdownFiles: [note]
        )

        let rebased = snapshot.applying(
            .init(oldURL: folder, newURL: movedFolder)
        )
        let movedNote = movedFolder.appendingPathComponent("Alpha.md")
        let movedPDF = movedFolder.appendingPathComponent("Guide.pdf")
        XCTAssertEqual(
            Set(rebased.quickOpenEntries.map { $0.item.url.standardizedFileURL.path }),
            Set([movedNote.path, movedPDF.path])
        )
        XCTAssertEqual(rebased.markdownFiles.map(\.path), [movedNote.path])

        let copiedFolder = root.appendingPathComponent("Copied", isDirectory: true)
        let copied = rebased.copyingSubtree(from: movedFolder, to: copiedFolder)
        XCTAssertEqual(copied.quickOpenEntries.count, 4)
        XCTAssertNil(copied.resolve("Alpha", from: root.appendingPathComponent("Source.md")))

        let removed = copied.removing(.init(url: movedFolder))
        XCTAssertEqual(
            Set(removed.quickOpenEntries.map { $0.item.url.standardizedFileURL.path }),
            Set([
                copiedFolder.appendingPathComponent("Alpha.md").path,
                copiedFolder.appendingPathComponent("Guide.pdf").path
            ])
        )

        let extra = root.appendingPathComponent("Extra.md")
        let added = removed.adding([extra, extra])
        XCTAssertEqual(added.quickOpenEntries.count, 3)
        XCTAssertEqual(added.markdownFiles.count, 2)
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

    func testLocalMarkdownImageProviderResolvesCrossFolderAssetsExcerptAndRejectsSymlinks() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Img-Resolve-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Workspace", isDirectory: true)
        let note = root.appendingPathComponent("Drafts/Summary.md")
        let excerpt = root.appendingPathComponent("Reading/assets/excerpt-1.png")
        let decoy = root.appendingPathComponent("Other/excerpt-1.png")
        let outside = base.appendingPathComponent("secret.png")
        let symlinkExcerpt = root.appendingPathComponent("Reading/assets/evil.png")
        let directSymlink = root.appendingPathComponent("Drafts/assets/escape.png")
        try write("# Summary", to: note)
        try write("png-bytes", to: excerpt)
        try write("decoy-bytes", to: decoy)
        try write("secret-bytes", to: outside)
        try FileManager.default.createSymbolicLink(at: symlinkExcerpt, withDestinationURL: outside)
        try FileManager.default.createDirectory(at: directSymlink.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: directSymlink, withDestinationURL: outside)
        defer { try? FileManager.default.removeItem(at: base) }

        let resolved = LocalMarkdownImageProvider.resolveLocalAttachment(
            URL(string: "assets/excerpt-1.png")!,
            from: note,
            in: root
        )
        XCTAssertEqual(
            resolved?.resolvingSymlinksInPath().standardizedFileURL.path,
            excerpt.resolvingSymlinksInPath().standardizedFileURL.path
        )

        let dotRelative = LocalMarkdownImageProvider.resolveLocalAttachment(
            URL(string: "./assets/excerpt-1.png")!,
            from: note,
            in: root
        )
        XCTAssertEqual(
            dotRelative?.resolvingSymlinksInPath().standardizedFileURL.path,
            excerpt.resolvingSymlinksInPath().standardizedFileURL.path
        )

        let parentRelative = LocalMarkdownImageProvider.resolveLocalAttachment(
            URL(string: "../OtherFolder/assets/excerpt-1.png")!,
            from: note,
            in: root
        )
        XCTAssertEqual(
            parentRelative?.resolvingSymlinksInPath().standardizedFileURL.path,
            excerpt.resolvingSymlinksInPath().standardizedFileURL.path
        )

        // A dangling symlink at the direct path must be rejected rather than falling through.
        let danglingDirect = root.appendingPathComponent("Drafts/assets/excerpt-1.png")
        try FileManager.default.createSymbolicLink(
            at: danglingDirect,
            withDestinationURL: base.appendingPathComponent("nonexistent-target.png")
        )
        XCTAssertNil(LocalMarkdownImageProvider.resolveLocalAttachment(
            URL(string: "assets/excerpt-1.png")!,
            from: note,
            in: root
        ))

        XCTAssertNil(LocalMarkdownImageProvider.resolveLocalAttachment(
            URL(string: "assets/evil.png")!,
            from: note,
            in: root
        ))
        XCTAssertNil(LocalMarkdownImageProvider.resolveLocalAttachment(
            URL(string: "assets/escape.png")!,
            from: note,
            in: root
        ))
    }

    func testResolveLocalPathHandlesPercentEncodedSpaceCJKAngleBracketsAndBareCrossFolderImages() throws {
        let base = try makeWorkspace()
        let root = base.appendingPathComponent("Vault", isDirectory: true)
        let outside = base.appendingPathComponent("outside.png")
        let note = root.appendingPathComponent("Notes/Study.md")
        let encodedExcerpt = root.appendingPathComponent("Papers/assets/My Paper p1.png")
        let cjkExcerpt = root.appendingPathComponent("Papers/assets/图 1.png")
        let bareDiagram = root.appendingPathComponent("Attachments/diagram.png")
        let leafnote = root.appendingPathComponent("Sketches/My Sketch.leafnote")
        try write("# Study", to: note)
        try write("png-bytes", to: encodedExcerpt)
        try write("cjk-bytes", to: cjkExcerpt)
        try write("bare-bytes", to: bareDiagram)
        try write("outside", to: outside)
        try FileManager.default.createDirectory(at: leafnote, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        // Already percent-encoded paths must not be double-encoded into %2520.
        let resolvedEncoded = LocalMarkdownImageProvider.resolveLocalPath(
            "assets/My%20Paper%20p1.png",
            from: note,
            in: root
        )
        XCTAssertEqual(
            resolvedEncoded?.resolvingSymlinksInPath().standardizedFileURL.path,
            encodedExcerpt.resolvingSymlinksInPath().standardizedFileURL.path
        )

        let resolvedCJK = LocalMarkdownImageProvider.resolveLocalPath(
            "assets/%E5%9B%BE%201.png",
            from: note,
            in: root
        )
        XCTAssertEqual(
            resolvedCJK?.resolvingSymlinksInPath().standardizedFileURL.path,
            cjkExcerpt.resolvingSymlinksInPath().standardizedFileURL.path
        )

        // Angle-bracketed raw paths and encoded .leafnote embeds resolve cleanly.
        let resolvedAngle = LocalMarkdownImageProvider.resolveLocalPath(
            "<../Papers/assets/My Paper p1.png>",
            from: note,
            in: root
        )
        XCTAssertEqual(
            resolvedAngle?.resolvingSymlinksInPath().standardizedFileURL.path,
            encodedExcerpt.resolvingSymlinksInPath().standardizedFileURL.path
        )

        let resolvedLeafnote = LocalMarkdownImageProvider.resolveLocalPath(
            "My%20Sketch.leafnote#page-2",
            from: note,
            in: root
        )
        XCTAssertEqual(
            resolvedLeafnote?.resolvingSymlinksInPath().standardizedFileURL.path,
            leafnote.resolvingSymlinksInPath().standardizedFileURL.path
        )

        // Bare image filename embeds (e.g. authored on iPad across folders) resolve inside root.
        let resolvedBare = LocalMarkdownImageProvider.resolveLocalPath(
            "diagram.png",
            from: note,
            in: root
        )
        XCTAssertEqual(
            resolvedBare?.resolvingSymlinksInPath().standardizedFileURL.path,
            bareDiagram.resolvingSymlinksInPath().standardizedFileURL.path
        )

        // Non-file schemes and outside file:// URLs must never fall back to workspace scan.
        XCTAssertNil(LocalMarkdownImageProvider.resolveLocalPath(
            "https://example.com/assets/My%20Paper%20p1.png",
            from: note,
            in: root
        ))
        XCTAssertNil(LocalMarkdownImageProvider.resolveLocalPath(
            outside.absoluteString,
            from: note,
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
