import Foundation
import XCTest
@testable import PKSNotes

@MainActor
final class DocumentJourneyTests: XCTestCase {
    private var root: URL!
    private var store: AnonymousDraftStore!
    private var model: NotesModel!
    private var savedDefaults: [String: Any] = [:]
    private let keys = ["PKSNotesWorkspace", "PKSNotesWorkspaceBookmark", "PKSNotesLastOpenedMarkdown",
                        "LeafspanActiveAnonymousDraftID", "LeafspanAnonymousDraftFolders", "LeafspanAnonymousDraftWorkspaces"]

    override func setUp() async throws {
        let defaults = UserDefaults.standard
        for key in keys {
            savedDefaults[key] = defaults.object(forKey: key)
            defaults.removeObject(forKey: key)
        }
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        store = AnonymousDraftStore(directory: root.appendingPathComponent("DraftStore"))
        model = NotesModel(anonymousDraftStore: store)
        XCTAssertTrue(model.openWorkspace(root))
    }

    override func tearDown() async throws {
        _ = model.confirmLeavingNote()
        model = nil
        try? FileManager.default.removeItem(at: root)
        for key in keys {
            if let value = savedDefaults[key] { UserDefaults.standard.set(value, forKey: key) }
            else { UserDefaults.standard.removeObject(forKey: key) }
        }
    }

    func testBackForwardAndNewNavigationReplaceForwardBranch() async throws {
        let a = try note("A"), b = try note("B"), c = try note("C")
        try await open(a); try await open(b)
        XCTAssertEqual(model.backDestinationName, "A")
        model.navigateBack()
        try await settled(a)
        XCTAssertFalse(model.canNavigateBack)
        XCTAssertEqual(model.forwardDestinationName, "B")
        model.navigateForward()
        try await settled(b)
        model.navigateBack()
        try await settled(a)
        try await open(c)
        XCTAssertFalse(model.canNavigateForward)
        XCTAssertEqual(model.navigationVisits.map(\.url), [a, c])
    }

    func testFailedAndCancelledBackKeepHistoryAndDocument() async throws {
        let a = try note("A"), b = try note("B")
        try await open(a); try await open(b)
        model.draft = "# Keep this edit"
        model.navigateBack(navigationDecision: .cancel)
        XCTAssertEqual(model.selected, b)
        XCTAssertEqual(model.navigationIndex, 1)
        XCTAssertEqual(model.draft, "# Keep this edit")
        try FileManager.default.removeItem(at: a)
        model.navigateBack(navigationDecision: .discard)
        XCTAssertEqual(model.selected, b)
        XCTAssertEqual(model.navigationIndex, 1)
        XCTAssertEqual(model.navigationVisits.count, 2)
        try Data([0xff, 0xfe, 0xff]).write(to: a)
        model.navigateBack(navigationDecision: .discard)
        try await settled(b)
        XCTAssertEqual(model.navigationIndex, 1, "A failed asynchronous read must not move the cursor.")
        XCTAssertEqual(model.navigationVisits.count, 2)
    }

    func testPDFReturnAndWorkspaceIsolation() async throws {
        let a = try note("A")
        let pdf = root.appendingPathComponent("Source.pdf")
        try Data("%PDF-1.4".utf8).write(to: pdf)
        try await open(a)
        model.openFile(pdf, pdfPage: 3)
        XCTAssertEqual(model.previewPDF, pdf)
        model.navigateBack()
        try await settled(a)
        XCTAssertNil(model.previewPDF)
        model.navigateForward()
        XCTAssertEqual(model.previewPDF, pdf)
        XCTAssertEqual(model.previewPDFPage, 3)
        let other = root.appendingPathComponent("Other")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        XCTAssertTrue(model.openWorkspace(other))
        XCTAssertFalse(model.canNavigateBack)
        XCTAssertFalse(model.canNavigateForward)
    }

    func testImageOpensInsideLeafspanAndParticipatesInHistory() async throws {
        let note = try note("Image History")
        let image = root.appendingPathComponent("Pixel.png")
        let png = try XCTUnwrap(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="))
        try png.write(to: image)

        XCTAssertTrue(WorkspaceFiles.isSupportedImage(image))
        try await open(note)
        model.openFile(image)
        XCTAssertEqual(model.previewImage, image.standardizedFileURL)
        XCTAssertNil(model.selected)
        XCTAssertNil(model.previewPDF)
        XCTAssertEqual(model.navigationVisits.map(\.url), [note, image])

        model.navigateBack()
        try await settled(note)
        XCTAssertNil(model.previewImage)

        model.navigateForward()
        XCTAssertEqual(model.previewImage, image.standardizedFileURL)
        XCTAssertNil(model.selected)
    }

    func testInternalOpenPolicyMatchesMarkdownPDFImageAndUnsupportedFiles() throws {
        let markdown = root.appendingPathComponent("Note.md")
        let pdf = root.appendingPathComponent("Paper.pdf")
        let image = root.appendingPathComponent("Picture.png")
        let unsupported = root.appendingPathComponent("Archive.zip")
        try "# Note".write(to: markdown, atomically: true, encoding: .utf8)
        try Data("%PDF-1.4".utf8).write(to: pdf)
        let png = try XCTUnwrap(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="))
        try png.write(to: image)
        try Data("zip".utf8).write(to: unsupported)

        XCTAssertTrue(WorkspaceFiles.opensInsideLeafspan(markdown))
        XCTAssertTrue(WorkspaceFiles.opensInsideLeafspan(pdf))
        XCTAssertTrue(WorkspaceFiles.opensInsideLeafspan(image))
        XCTAssertFalse(WorkspaceFiles.opensInsideLeafspan(unsupported))
    }

    func testImageOpenHonorsDirtyMarkdownCancellation() async throws {
        let note = try note("Dirty Image")
        let image = root.appendingPathComponent("Dirty.png")
        let png = try XCTUnwrap(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="))
        try png.write(to: image)

        try await open(note)
        model.draft = "# Unsaved local edit"
        model.openFile(image, navigationDecision: .cancel)

        XCTAssertEqual(model.selected, note)
        XCTAssertNil(model.previewImage)
        XCTAssertEqual(model.draft, "# Unsaved local edit")
    }

    func testDiscardActiveAndInactiveDraftWithoutDeletingSavedNotes() async throws {
        XCTAssertTrue(model.beginAnonymousDraft())
        let first = try XCTUnwrap(model.anonymousDraftID)
        model.draft = "# First draft"
        XCTAssertTrue(model.confirmLeavingNote())
        XCTAssertTrue(model.beginAnonymousDraft())
        let active = try XCTUnwrap(model.anonymousDraftID)
        model.draft = "# Pending autosave"
        XCTAssertTrue(model.discardSavedDraft(first))
        XCTAssertEqual(model.anonymousDraftID, active)
        XCTAssertEqual(model.draft, "# Pending autosave")
        let saved = try note("Saved")
        XCTAssertTrue(model.discardSavedDraft(active))
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertNil(model.anonymousDraftID)
        XCTAssertTrue(store.summaries().isEmpty)
        XCTAssertThrowsError(try store.load(active))
        XCTAssertEqual(try String(contentsOf: saved, encoding: .utf8), "# Saved")
    }

    func testReloadUnmodifiedNoteIfOpenForcesReloadWhenRestoredFromDirtyDraft() async throws {
        let a = try note("Restored")
        try await open(a)
        model.draft = "# Unsaved local edit"
        XCTAssertTrue(model.isDirty)

        try "# Restored from history\n".write(to: a, atomically: true, encoding: .utf8)
        model.reloadUnmodifiedNoteIfOpen(at: a)
        try await settled(a)
        XCTAssertEqual(model.draft, "# Unsaved local edit", "Default guard must protect dirty drafts.")

        model.reloadUnmodifiedNoteIfOpen(at: a, forceIfDirty: true)
        try await settled(a)
        XCTAssertEqual(model.draft, "# Restored from history\n")
        XCTAssertFalse(model.isDirty)
    }

    private func note(_ title: String) throws -> URL {
        let url = root.appendingPathComponent(title + ".md")
        try ("# " + title).write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private func open(_ url: URL) async throws {
        model.openFile(url)
        try await settled(url)
    }

    private func settled(_ url: URL) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while model.loadingNote && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(model.loadingNote)
        XCTAssertEqual(model.selected, url)
    }
}
