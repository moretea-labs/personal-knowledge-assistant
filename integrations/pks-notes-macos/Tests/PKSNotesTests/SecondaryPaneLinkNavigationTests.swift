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
