import AppKit
import XCTest
@testable import PKSNotes

final class ImageImportAsyncTests: XCTestCase {
    @MainActor
    func testAsyncFileImageImportStoresPNGAndReturnsPortableMarkdown() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Async-Image-(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Workspace", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let note = root.appendingPathComponent("Note.md")
        try "# Note".write(to: note, atomically: true, encoding: .utf8)

        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 2,
            pixelsHigh: 2,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        bitmap.setColor(.systemBlue, atX: 0, y: 0)
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let source = base.appendingPathComponent("source.png")
        try png.write(to: source)

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(root))
        model.openNote(note)
        await waitForNote(model, note)

        let markdown = await model.importImageAsync(from: source)
        XCTAssertEqual(markdown, "![Image](attachments/image.png)")

        let attachment = root.appendingPathComponent("attachments/image.png")
        XCTAssertTrue(FileManager.default.fileExists(atPath: attachment.path))
        XCTAssertNotNil(NSImage(contentsOf: attachment))
        XCTAssertEqual(try String(contentsOf: note, encoding: .utf8), "# Note")
    }

    @MainActor
    func testAsyncFileImageImportRejectsInvalidImageWithoutAttachment() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Async-Invalid-Image-(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Workspace", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let note = root.appendingPathComponent("Note.md")
        let invalid = base.appendingPathComponent("invalid.bin")
        try "# Note".write(to: note, atomically: true, encoding: .utf8)
        try Data("not image data".utf8).write(to: invalid)

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(root))
        model.openNote(note)
        await waitForNote(model, note)

        let imported = await model.importImageAsync(from: invalid)
        XCTAssertNil(imported)
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: root.appendingPathComponent("attachments", isDirectory: true).path
            )
        )
    }

    @MainActor
    func testFileImageImportRejectsEvictedICloudPlaceholderWithoutAttachment() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Evicted-Image-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Workspace", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let note = root.appendingPathComponent("Note.md")
        try "# Note".write(to: note, atomically: true, encoding: .utf8)

        let evicted = base.appendingPathComponent("evicted.png")
        let placeholder = base.appendingPathComponent(".evicted.png.icloud")
        try Data("placeholder".utf8).write(to: placeholder)

        XCTAssertTrue(WorkspaceImageImporter.isCloudEvicted(evicted))

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(root))
        model.openNote(note)
        await waitForNote(model, note)

        let asyncImported = await model.importImageAsync(from: evicted)
        XCTAssertNil(asyncImported)
        XCTAssertNil(model.importImage(from: evicted))
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: root.appendingPathComponent("attachments", isDirectory: true).path
            )
        )
    }

    @MainActor
    func testFileImageImportRejectsSymbolicLinkWithoutAttachment() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Symlink-Image-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Workspace", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let note = root.appendingPathComponent("Note.md")
        try "# Note".write(to: note, atomically: true, encoding: .utf8)

        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 2,
            pixelsHigh: 2,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        bitmap.setColor(.systemGreen, atX: 0, y: 0)
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let realSource = base.appendingPathComponent("real.png")
        try png.write(to: realSource)

        let symlink = base.appendingPathComponent("link.png")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: realSource)

        XCTAssertFalse(WorkspaceImageImporter.isReadableRegularImageSource(symlink))

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(root))
        model.openNote(note)
        await waitForNote(model, note)

        let asyncImported = await model.importImageAsync(from: symlink)
        XCTAssertNil(asyncImported)
        XCTAssertNil(model.importImage(from: symlink))
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: root.appendingPathComponent("attachments", isDirectory: true).path
            )
        )
    }

    @MainActor
    private func waitForNote(_ model: NotesModel, _ url: URL) async {
        for _ in 0..<150 {
            if model.selected == url && !model.loadingNote { return }
            try? await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("Timed out waiting for Markdown note to open: \(url.path)")
    }
}
