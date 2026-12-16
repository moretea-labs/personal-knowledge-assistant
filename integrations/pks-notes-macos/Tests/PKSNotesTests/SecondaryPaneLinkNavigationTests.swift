import LeafspanShared
import XCTest
@testable import PKSNotes

/// #45: links clicked in the secondary (dual-pane) note resolve from that note,
/// not from whichever note is open in the primary pane.
@MainActor
final class SecondaryPaneLinkNavigationTests: XCTestCase {
    func testRelativeLinkResolvesFromExplicitSourceNoteDirectory() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let nested = root.appendingPathComponent("Course/Week1", isDirectory: true)
        try fm.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let primary = root.appendingPathComponent("Primary.md")
        let secondary = nested.appendingPathComponent("Lecture.md")
        let nestedTarget = nested.appendingPathComponent("Sibling.md")
        let rootDecoy = root.appendingPathComponent("Sibling.md")
        let parentTarget = root.appendingPathComponent("Course/Overview.md")
        try "# Primary".write(to: primary, atomically: true, encoding: .utf8)
        try "# Lecture\n[s](Sibling.md)".write(to: secondary, atomically: true, encoding: .utf8)
        try "# Nested sibling".write(to: nestedTarget, atomically: true, encoding: .utf8)
        try "# Root decoy".write(to: rootDecoy, atomically: true, encoding: .utf8)
        try "# Overview".write(to: parentTarget, atomically: true, encoding: .utf8)

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(root))
        model.openNote(primary)
        await waitForNote(model, primary)

        // Clicked inside the secondary note: must open Course/Week1/Sibling.md,
        // not the root-level Sibling.md next to the primary note.
        XCTAssertTrue(model.openInternalLink(URL(string: "Sibling.md")!, relativeTo: secondary))
        await waitForNote(model, nestedTarget)

        model.openNote(primary)
        await waitForNote(model, primary)
        XCTAssertTrue(model.openInternalLink(URL(string: "../Overview.md")!, relativeTo: secondary))
        await waitForNote(model, parentTarget)

        // Without an explicit source the primary-note behaviour is unchanged.
        model.openNote(primary)
        await waitForNote(model, primary)
        XCTAssertTrue(model.openInternalLink(URL(string: "Sibling.md")!))
        await waitForNote(model, rootDecoy)
    }

    func testOpenInternalLinkCallbackPreservesPDFFragmentAndParsesAnchor() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let note = root.appendingPathComponent("Notes.md")
        let pdf = root.appendingPathComponent("Study Guide.pdf")
        try "# Notes".write(to: note, atomically: true, encoding: .utf8)
        try Data("%PDF-1.4\n".utf8).write(to: pdf)

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(root))
        model.openNote(note)
        await waitForNote(model, note)

        var capturedURL: URL?
        var capturedFragment: String?
        let linkURL = try XCTUnwrap(URL(string: "Study%20Guide.pdf#page=7"))
        XCTAssertTrue(model.openInternalLink(linkURL, relativeTo: note, openResolved: { resolved, fragment in
            capturedURL = resolved
            capturedFragment = fragment
        }))

        XCTAssertEqual(capturedURL?.standardizedFileURL.resolvingSymlinksInPath(), pdf.standardizedFileURL.resolvingSymlinksInPath())
        XCTAssertEqual(capturedFragment, "page=7")
        let target = WorkspaceRelationshipCoordinator.pdfTarget(fromFragment: capturedFragment)
        XCTAssertEqual(target.page, 7)
        XCTAssertNil(target.anchor)

        let sampleAnchor = try XCTUnwrap(PDFSourceAnchor(
            page: 12,
            normalizedRects: [CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4)],
            fingerprint: "0123456789abcdef"
        ))
        let anchored = WorkspaceRelationshipCoordinator.pdfTarget(fromFragment: sampleAnchor.fragment)
        XCTAssertEqual(anchored.page, 12)
        XCTAssertEqual(anchored.anchor?.page, 12)
        XCTAssertEqual(anchored.anchor?.normalizedRects.count, 1)
    }

    func testWikiLinkCodecPreservesFolderAndPDFFragmentForInternalLinkNavigation() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let booksDir = root.appendingPathComponent("Books", isDirectory: true)
        try fm.createDirectory(at: booksDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let note = root.appendingPathComponent("Notes.md")
        let pdf = booksDir.appendingPathComponent("Study Guide.pdf")
        try "# Notes".write(to: note, atomically: true, encoding: .utf8)
        try Data("%PDF-1.4\n".utf8).write(to: pdf)

        let wikiURL = try XCTUnwrap(LeafspanWikiLinkCodec.wikiLinkURL(for: "Books/Study Guide.pdf#page=9"))
        XCTAssertEqual(wikiURL.fragment, "page=9")
        let relativeURL = try XCTUnwrap(LeafspanWikiLinkCodec.relativeURL(fromWikiLink: wikiURL))
        XCTAssertEqual(relativeURL.fragment, "page=9")

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(root))
        model.openNote(note)
        await waitForNote(model, note)

        var capturedURL: URL?
        var capturedFragment: String?
        XCTAssertTrue(model.openInternalLink(relativeURL, relativeTo: note, openResolved: { resolved, fragment in
            capturedURL = resolved
            capturedFragment = fragment
        }))
        XCTAssertEqual(capturedURL?.standardizedFileURL.resolvingSymlinksInPath(), pdf.standardizedFileURL.resolvingSymlinksInPath())
        XCTAssertEqual(capturedFragment, "page=9")
    }

    private func waitForNote(_ model: NotesModel, _ url: URL) async {
        let wanted = url.standardizedFileURL.resolvingSymlinksInPath()
        for _ in 0..<200 {
            if model.selected?.standardizedFileURL.resolvingSymlinksInPath() == wanted,
               !model.loadingNote { return }
            try? await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("Timed out waiting for Markdown to open: \(url.path); selected=\(model.selected?.path ?? "nil")")
    }
}
