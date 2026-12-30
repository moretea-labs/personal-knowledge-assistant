import AppKit
import Darwin
import Foundation
import LeafspanShared

/// Owns clipboard and file-based image attachment import for macOS notes (`ARCH-03`).
@MainActor
struct WorkspaceImageImporter {
    struct Host {
        let root: () -> URL?
        let selected: () -> URL?
        let registerAddedAttachment: (URL, [URL]) -> Void
    }

    nonisolated static func isCloudEvicted(_ url: URL) -> Bool {
        WorkspaceFiles.isDataless(url) || LeafspanCloudFileInspector.hasEvictedPlaceholder(at: url)
    }

    nonisolated static func isReadableRegularImageSource(_ url: URL) -> Bool {
        let target = url.standardizedFileURL
        guard !isCloudEvicted(target) else { return false }
        var info = Darwin.stat()
        guard target.path.withCString({ Darwin.lstat($0, &info) }) == 0,
              (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
              (info.st_flags & UInt32(SF_DATALESS)) == 0 else {
            return false
        }
        return true
    }

    func importClipboardImageAsync(for targetNote: URL? = nil, host: Host) async -> String? {
        guard let root = host.root() else { return nil }
        let resolvedNote = (targetNote ?? host.selected())?.standardizedFileURL
        guard let expectedNote = resolvedNote else { return nil }
        let expectedRoot = root.standardizedFileURL
        guard WorkspaceFiles.contains(expectedNote, in: expectedRoot) else { return nil }
        let requireSelectedMatch = (targetNote == nil)
        let pasteboard = NSPasteboard.general
        let sourceData: Data?
        if let png = pasteboard.data(forType: .png) {
            sourceData = png
        } else if let tiff = pasteboard.data(forType: .tiff) {
            sourceData = tiff
        } else {
            sourceData = NSImage(pasteboard: pasteboard)?.tiffRepresentation
        }
        guard let sourceData else { return nil }

        let stored = await Task.detached(priority: .userInitiated) {
            WorkspaceFiles.storePNGImageAttachment(
                sourceData,
                for: expectedNote,
                in: expectedRoot,
                stem: "pasted-image"
            )
        }.value
        return await finalizeAsyncImageImport(
            stored,
            expectedRoot: expectedRoot,
            expectedNote: expectedNote,
            altText: "Pasted image",
            requireSelectedMatch: requireSelectedMatch,
            host: host
        )
    }

    func importImageAsync(from sourceURL: URL, host: Host) async -> String? {
        guard let root = host.root(), let selected = host.selected(), sourceURL.isFileURL else { return nil }
        let expectedRoot = root.standardizedFileURL
        let expectedNote = selected.standardizedFileURL
        let acquiredScope = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if acquiredScope { sourceURL.stopAccessingSecurityScopedResource() }
        }

        let stored = await Task.detached(priority: .userInitiated) {
            () -> StoredWorkspaceImageAttachment? in
            guard Self.isReadableRegularImageSource(sourceURL),
                  let sourceData = try? LeafspanCoordinatedFileIO.coordinatedRead(from: sourceURL) else { return nil }
            return WorkspaceFiles.storePNGImageAttachment(
                sourceData,
                for: expectedNote,
                in: expectedRoot,
                stem: "image"
            )
        }.value
        return await finalizeAsyncImageImport(
            stored,
            expectedRoot: expectedRoot,
            expectedNote: expectedNote,
            altText: "Image",
            host: host
        )
    }

    func importClipboardImage(host: Host) -> String? {
        guard host.root() != nil, host.selected() != nil else { return nil }
        let pasteboard = NSPasteboard.general
        let image: NSImage?
        if let data = pasteboard.data(forType: .png) {
            image = NSImage(data: data)
        } else {
            image = NSImage(pasteboard: pasteboard)
        }
        guard let image else { return nil }
        return importImage(image, stem: "pasted-image", altText: "Pasted image", host: host)
    }

    func importImage(from sourceURL: URL, host: Host) -> String? {
        guard host.root() != nil, host.selected() != nil, sourceURL.isFileURL else { return nil }
        let acquiredScope = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if acquiredScope { sourceURL.stopAccessingSecurityScopedResource() }
        }
        guard Self.isReadableRegularImageSource(sourceURL),
              let data = try? LeafspanCoordinatedFileIO.coordinatedRead(from: sourceURL),
              let image = NSImage(data: data) else { return nil }
        return importImage(image, stem: "image", altText: "Image", host: host)
    }

    private func finalizeAsyncImageImport(
        _ stored: StoredWorkspaceImageAttachment?,
        expectedRoot: URL,
        expectedNote: URL,
        altText: String,
        requireSelectedMatch: Bool = true,
        host: Host
    ) async -> String? {
        guard let stored else { return nil }
        guard LeafspanWorkspacePathUtilities.isSamePath(host.root(), expectedRoot),
              (!requireSelectedMatch || host.selected()?.standardizedFileURL == expectedNote) else {
            let orphan = stored.fileURL
            await Task.detached(priority: .utility) {
                try? LeafspanCoordinatedFileIO.coordinatedRemove(at: orphan)
            }.value
            return nil
        }

        let parent = expectedNote.deletingLastPathComponent()
        let attachmentFolder = parent.appendingPathComponent("attachments", isDirectory: true)
        host.registerAddedAttachment(stored.fileURL, [parent, attachmentFolder])
        return "![\(altText)](\(stored.relativePath))"
    }

    private func importImage(
        _ image: NSImage,
        stem: String,
        altText: String,
        host: Host
    ) -> String? {
        guard let root = host.root(),
              let selected = host.selected(),
              let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:]),
              let relative = WorkspaceFiles.storeAttachment(
                  png, for: selected, in: root, stem: stem, fileExtension: "png"
              ) else {
            return nil
        }
        let parent = selected.deletingLastPathComponent()
        let attachmentFolder = parent.appendingPathComponent("attachments", isDirectory: true)
        let attachmentURL = parent.appendingPathComponent(relative).standardizedFileURL
        host.registerAddedAttachment(attachmentURL, [parent, attachmentFolder])
        return "![\(altText)](\(relative))"
    }
}
