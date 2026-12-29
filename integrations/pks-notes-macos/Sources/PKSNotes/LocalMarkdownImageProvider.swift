import AppKit
import Darwin
import Foundation
import LeafspanShared
import ImageIO
import MarkdownUI
import PencilKit
import SwiftUI

/// Reads only attachments within the active Markdown workspace.
struct LocalMarkdownImageProvider: ImageProvider {
    let note: URL?
    let root: URL?

    @ViewBuilder
    func makeImage(url: URL?) -> some View {
        if let url, let note, let root,
           let localURL = Self.resolveLocalAttachment(url, from: note, in: root) {
            if localURL.pathExtension.lowercased() == "leafnote" {
                LocalLeafnoteEmbedPreview(
                    file: localURL,
                    pageIndex: LeafspanMarkdownLeafnoteEmbeds.pageIndex(fromFragment: url.fragment)
                )
            } else {
                LocalAttachmentImage(file: localURL)
            }
        } else if let url, ["https", "http"].contains(url.scheme?.lowercased() ?? "") {
            DefaultImageProvider.default.makeImage(url: url)
        } else {
            Label(AppLanguage.current.text("Attachment unavailable"), systemImage: "photo.badge.exclamationmark")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private static let resolvedLeafnoteCache: NSCache<NSString, NSString> = {
        let cache = NSCache<NSString, NSString>()
        cache.countLimit = 128
        return cache
    }()

    /// Normalizes a Markdown image or `.leafnote` destination string into a URL
    /// without double-encoding already percent-encoded paths or angle-bracket destinations.
    static func attachmentURL(for rawPath: String) -> URL? {
        var trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("<"), trimmed.hasSuffix(">"), trimmed.count >= 2 {
            trimmed = String(trimmed.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !trimmed.isEmpty, !trimmed.contains("\0") else { return nil }
        if trimmed.contains("://"), let direct = URL(string: trimmed) {
            return direct
        }
        if let hashIndex = trimmed.firstIndex(of: "#") {
            let pathPart = String(trimmed[..<hashIndex])
            let fragmentPart = String(trimmed[trimmed.index(after: hashIndex)...])
            let normalizedPath = pathPart.removingPercentEncoding ?? pathPart
            guard !normalizedPath.isEmpty,
                  let encodedPath = normalizedPath.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
                return nil
            }
            return URL(string: "\(encodedPath)#\(fragmentPart)")
        }
        let normalized = trimmed.removingPercentEncoding ?? trimmed
        return normalized.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed).flatMap(URL.init(string:))
    }

    static func resolveLocalPath(_ rawPath: String, from note: URL, in root: URL) -> URL? {
        guard let url = attachmentURL(for: rawPath) else { return nil }
        return resolveLocalAttachment(url, from: note, in: root)
    }

    static func resolveLocalAttachment(_ url: URL, from note: URL, in root: URL) -> URL? {
        let canonicalRoot = root.standardizedFileURL.resolvingSymlinksInPath().standardizedFileURL
        let decodedName = url.lastPathComponent.removingPercentEncoding ?? url.lastPathComponent
        let ext = (decodedName as NSString).pathExtension.lowercased()
        let isLeafnote = ext == "leafnote"

        if let scheme = url.scheme?.lowercased(), !scheme.isEmpty {
            guard scheme == "file",
                  let direct = WorkspaceFiles.resolve(url, from: note, in: canonicalRoot) else {
                return nil
            }
            return validateContainedCandidate(direct, in: canonicalRoot, allowDirectory: isLeafnote)
        }

        let decodedRel = url.relativePath.removingPercentEncoding ?? url.relativePath
        if !decodedRel.isEmpty {
            let rawDirect = (decodedRel.hasPrefix("/")
                ? canonicalRoot.appendingPathComponent(String(decodedRel.dropFirst()))
                : note.deletingLastPathComponent().appendingPathComponent(decodedRel)
            ).standardizedFileURL
            var rawStat = Darwin.stat()
            if rawDirect.path.withCString({ Darwin.lstat($0, &rawStat) }) == 0,
               (rawStat.st_mode & mode_t(S_IFMT)) == mode_t(S_IFLNK) {
                return nil
            }
        }

        if let direct = WorkspaceFiles.resolve(url, from: note, in: canonicalRoot) {
            if let validated = validateContainedCandidate(direct, in: canonicalRoot, allowDirectory: isLeafnote) {
                return validated
            }
            // Reject symlink/containment escapes directly (including dangling symlinks
            // where fileExists returns false); only fall back when no filesystem entry exists.
            var statBuf = Darwin.stat()
            if direct.path.withCString({ Darwin.lstat($0, &statBuf) }) == 0 {
                return nil
            }
        }

        // Fallback for workspace-wide `![[Name.leafnote]]` wikilink embeds,
        // bare-filename image embeds, and PDF region excerpts saved under a
        // subfolder's `assets/` directory when referenced from another folder.
        let relComponents = decodedRel.split(separator: "/").map(String.init)
        let isAssetsImage = relComponents.count >= 2
            && relComponents[relComponents.count - 2].caseInsensitiveCompare("assets") == .orderedSame
            && LocalAttachmentImageMetadata.supportedExtensions.contains(ext)
        let isBareImage = relComponents.count == 1
            && !decodedRel.contains("/")
            && LocalAttachmentImageMetadata.supportedExtensions.contains(ext)
        guard (isLeafnote || isAssetsImage || isBareImage),
              !decodedName.isEmpty,
              !decodedName.contains("/") else {
            return nil
        }

        let scopeTag = isAssetsImage ? "assets" : (isBareImage ? "bare" : "leafnote")
        let cacheKey = "\(canonicalRoot.path)|\(scopeTag)|\(decodedName.lowercased())" as NSString
        if let cachedPath = resolvedLeafnoteCache.object(forKey: cacheKey) as String? {
            if let validated = validateContainedCandidate(
                URL(fileURLWithPath: cachedPath),
                in: canonicalRoot,
                allowDirectory: isLeafnote
            ) {
                return validated
            }
            resolvedLeafnoteCache.removeObject(forKey: cacheKey)
        }
        guard let enumerator = FileManager.default.enumerator(
            at: canonicalRoot,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else {
            return nil
        }
        var inspected = 0
        let maxInspected = 4_000
        for case let candidate as URL in enumerator {
            inspected += 1
            if inspected > maxInspected { break }
            if candidate.lastPathComponent.caseInsensitiveCompare(decodedName) == .orderedSame {
                if isAssetsImage,
                   candidate.deletingLastPathComponent().lastPathComponent.caseInsensitiveCompare("assets") != .orderedSame {
                    continue
                }
                if let validated = validateContainedCandidate(
                    candidate,
                    in: canonicalRoot,
                    allowDirectory: isLeafnote
                ) {
                    resolvedLeafnoteCache.setObject(validated.path as NSString, forKey: cacheKey)
                    return validated
                }
            }
        }
        return nil
    }

    private static func validateContainedCandidate(
        _ candidate: URL,
        in canonicalRoot: URL,
        allowDirectory: Bool
    ) -> URL? {
        guard case .success(let validated) = LeafspanPathSecurity.validateContainedURL(
            candidate,
            in: canonicalRoot,
            allowSymlinks: false
        ) else {
            return nil
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: validated.path, isDirectory: &isDirectory) else {
            return nil
        }
        if !allowDirectory && isDirectory.boolValue {
            return nil
        }
        return validated
    }
}

struct LocalAttachmentImageMetadata: Equatable, Sendable {
    static let maxByteCount = 30_000_000
    static let supportedExtensions = Set(["png", "jpg", "jpeg", "gif", "tif", "tiff", "webp", "heic"])

    let cacheKey: String
    let byteCount: Int

    static func inspect(_ file: URL) -> LocalAttachmentImageMetadata? {
        guard supportedExtensions.contains(file.pathExtension.lowercased()) else { return nil }
        var info = Darwin.stat()
        guard file.path.withCString({ Darwin.lstat($0, &info) }) == 0,
              (info.st_flags & UInt32(SF_DATALESS)) == 0,
              !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: file),
              info.st_size >= 0,
              info.st_size <= off_t(maxByteCount) else { return nil }

        let bytes = Int(info.st_size)
        let modified = "\(info.st_mtimespec.tv_sec):\(info.st_mtimespec.tv_nsec)"
        let changed = "\(info.st_ctimespec.tv_sec):\(info.st_ctimespec.tv_nsec)"
        return LocalAttachmentImageMetadata(
            cacheKey: "\(file.path)#\(bytes)#\(modified)#\(changed)",
            byteCount: bytes
        )
    }
}

struct LocalAttachmentDecodedRaster: @unchecked Sendable {
    let image: CGImage
    let cost: Int
}

enum LocalAttachmentImageDecoder {
    static let maxPixelSize = 1_600

    static func decodeStatic(_ file: URL) -> LocalAttachmentDecodedRaster? {
        guard file.pathExtension.lowercased() != "gif",
              !LeafspanCloudFileInspector.isDataless(file),
              let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return LocalAttachmentDecodedRaster(
            image: image,
            cost: image.bytesPerRow * image.height
        )
    }
}

@MainActor
enum LocalAttachmentImageCache {
    static let images: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 24
        cache.totalCostLimit = 96 * 1024 * 1024
        LeafspanResourceGovernor.shared.registerCache(id: "macos_local_attachment_image") { scale in
            Task { @MainActor in
                if scale <= 0 {
                    LocalAttachmentImageCache.images.removeAllObjects()
                } else {
                    LocalAttachmentImageCache.images.totalCostLimit = max(1024 * 1024, Int(Double(96 * 1024 * 1024) * scale))
                    LocalAttachmentImageCache.images.countLimit = max(4, Int(Double(24) * scale))
                }
            }
        }
        return cache
    }()

    static func image(for key: String) -> NSImage? {
        images.object(forKey: key as NSString)
    }

    static func store(_ image: NSImage, key: String, cost: Int) {
        images.setObject(image, forKey: key as NSString, cost: cost)
    }
}

private struct LocalAttachmentImage: View {
    let file: URL
    @Environment(\.notesLanguage) private var language
    @Environment(\.leafspanRichBlockExpand) private var expandRichBlock
    @State private var image: NSImage?
    @State private var isHovering = false

    var body: some View {
        Group {
            if let image {
                ZStack(alignment: .topTrailing) {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 760)
                        .accessibilityLabel(file.lastPathComponent)
                        .onTapGesture(count: 2) {
                            expandRichBlock(.image(url: file, title: file.lastPathComponent))
                        }

                    Button {
                        expandRichBlock(.image(url: file, title: file.lastPathComponent))
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .symbolRenderingMode(.monochrome)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Color.primary.opacity(0.76))
                            .frame(width: 26, height: 26)
                            .background(.ultraThinMaterial, in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .padding(6)
                    .opacity(isHovering ? 1 : 0.45)
                    .help(language.localized(en: "Expand image", zh: "放大查看图片", ja: "画像を拡大表示"))
                    .accessibilityLabel(language.localized(en: "Expand image", zh: "放大查看图片", ja: "画像を拡大表示"))
                    .accessibilityIdentifier("leafspan.image.expand")
                }
                .onHover { hovering in
                    isHovering = hovering
                }
            } else {
                Label(language.text("Loading or missing attachment"), systemImage: "photo")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .task(id: file) {
            image = nil
            let url = file
            let metadata = await Task.detached(priority: .utility) {
                LocalAttachmentImageMetadata.inspect(url)
            }.value
            guard !Task.isCancelled, let metadata else { return }

            if let cached = LocalAttachmentImageCache.image(for: metadata.cacheKey) {
                image = cached
                return
            }

            if let raster = await Task.detached(priority: .utility, operation: {
                LocalAttachmentImageDecoder.decodeStatic(url)
            }).value {
                guard !Task.isCancelled else { return }
                let decoded = NSImage(cgImage: raster.image, size: .zero)
                LocalAttachmentImageCache.store(
                    decoded,
                    key: metadata.cacheKey,
                    cost: raster.cost
                )
                image = decoded
                return
            }

            // Preserve animated GIF behavior; static formats are pre-decoded and
            // downsampled above so their first draw cannot stall the scroll thread.
            guard url.pathExtension.lowercased() == "gif" else { return }
            let loaded: Data? = await Task.detached(priority: .utility) {
                guard !WorkspaceFiles.isDataless(url),
                      !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: url) else { return nil }
                return try? LeafspanCoordinatedFileIO.coordinatedRead(from: url)
            }.value
            guard !Task.isCancelled,
                  let loaded,
                  loaded.count == metadata.byteCount,
                  let decoded = NSImage(data: loaded) else { return }

            LocalAttachmentImageCache.store(
                decoded,
                key: metadata.cacheKey,
                cost: loaded.count
            )
            image = decoded
        }
    }
}

struct LocalLeafnoteEmbedPreview: View {
    @Environment(\.notesLanguage) private var language
    @Environment(\.openURL) private var openURL
    @Environment(\.openInSecondarySplitPane) private var openInSecondarySplitPane
    let file: URL
    let pageIndex: Int

    @State private var renderedImage: NSImage?
    @State private var pageCount: Int = 1
    @State private var nodeCount: Int = 0
    @State private var loadFailed = false
    @State private var refreshNonce = 0

    nonisolated static func nodeCountLabel(count: Int, language: AppLanguage) -> String {
        language.localized(en: "\(count) nodes", zh: "\(count) 个节点", ja: "\(count) ノード")
    }

    private var displayTitle: String {
        file.deletingPathExtension().lastPathComponent
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group {
                if let renderedImage {
                    Image(nsImage: renderedImage)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 760, maxHeight: 460)
                        .frame(maxWidth: .infinity)
                        .background(Color.white)
                } else if loadFailed {
                    HStack(spacing: 8) {
                        Image(systemName: "pencil.and.scribble")
                            .foregroundStyle(.secondary)
                        Text(language.text("Unable to render .leafnote preview"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 96)
                    .background(Color.primary.opacity(0.03))
                } else {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(displayTitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 110)
                    .background(Color.primary.opacity(0.025))
                }
            }

            Divider()

            HStack(spacing: 10) {
                Image(systemName: "pencil.and.scribble")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(displayTitle)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if pageCount > 1 {
                    Text("p.\(min(pageIndex + 1, pageCount))/\(pageCount)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if nodeCount > 0 {
                    Text(Self.nodeCountLabel(count: nodeCount, language: language))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button {
                    refreshNonce += 1
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help(language.localized(en: "Refresh flowchart preview", zh: "刷新流程图预览", ja: "フローチャートプレビューを更新"))
                .accessibilityLabel(language.localized(en: "Refresh flowchart preview", zh: "刷新流程图预览", ja: "フローチャートプレビューを更新"))
                .accessibilityIdentifier("leafspan.flowchart.preview.refresh")

                if let openInSecondarySplitPane {
                    Button {
                        openInSecondarySplitPane(file)
                    } label: {
                        Label(
                            language.localized(en: "Edit Side by Side", zh: "分屏编辑", ja: "並べて編集"),
                            systemImage: "rectangle.split.2x1"
                        )
                        .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
                }

                Button {
                    openURL(file)
                } label: {
                    Label(language.text("Open"), systemImage: "arrow.up.right.square")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.primary.opacity(0.025))
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75)
        )
        .frame(maxWidth: 760, alignment: .leading)
        .padding(.vertical, 4)
        .task(id: "\(file.path)#\(pageIndex)#\(refreshNonce)") {
            await loadPreview()
        }
    }

    @MainActor
    private func loadPreview() async {
        loadFailed = false
        let manifestURL = file.appendingPathComponent("document.json")
        let cacheKey = Self.cacheKey(manifestURL: manifestURL, pageIndex: pageIndex)

        let store = LeafspanInkPackageStore(rootURL: file)
        guard let descriptor = try? await store.loadDocument(), !descriptor.pages.isEmpty else {
            loadFailed = true
            return
        }
        guard !Task.isCancelled else { return }

        let clampedIndex = max(0, min(pageIndex, descriptor.pages.count - 1))
        let page = descriptor.pages[clampedIndex]
        let pageNodes = descriptor.nodes.filter { $0.pageID == page.id }
        let pageConnectors = descriptor.connectors.filter { $0.pageID == page.id }
        pageCount = descriptor.pages.count
        nodeCount = pageNodes.count

        if let key = cacheKey, let cached = LocalAttachmentImageCache.image(for: key) {
            renderedImage = cached
            return
        }

        var inkImage: NSImage?
        if let layer = descriptor.layers.first(where: { $0.pageID == page.id }),
           let payload = try? await store.loadPayload(for: layer),
           let drawing = try? PKDrawing(data: payload),
           !drawing.bounds.isEmpty {
            let rect = CGRect(
                x: 0,
                y: 0,
                width: max(320, page.coordinateSpace.canvasSize.width),
                height: max(320, page.coordinateSpace.canvasSize.height)
            )
            inkImage = drawing.image(from: rect, scale: 2.0)
        }
        guard !Task.isCancelled else { return }

        guard let pngData = LeafnoteCanvasExporter.pngData(
            page: page,
            inkImage: inkImage,
            nodes: pageNodes,
            connectors: pageConnectors
        ), let decoded = NSImage(data: pngData) else {
            loadFailed = true
            return
        }

        if let key = cacheKey {
            LocalAttachmentImageCache.store(decoded, key: key, cost: pngData.count)
        }
        renderedImage = decoded
    }

    private static func cacheKey(manifestURL: URL, pageIndex: Int) -> String? {
        var info = Darwin.stat()
        guard manifestURL.path.withCString({ Darwin.lstat($0, &info) }) == 0 else { return nil }
        return "leafnote:\(manifestURL.path)#\(pageIndex)#\(info.st_size)#\(info.st_mtimespec.tv_sec):\(info.st_mtimespec.tv_nsec)"
    }
}

