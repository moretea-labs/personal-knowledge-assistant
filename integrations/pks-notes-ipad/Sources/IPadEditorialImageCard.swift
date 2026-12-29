import Darwin
import LeafspanShared
import SwiftUI
import UIKit

enum IPadLocalImageLoadResult {
    case remote(URL)
    case locked(URL)
    case image(UIImage)
    case unavailable
}

enum IPadLocalImageResolver {
    static let supportedExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "tif", "tiff", "webp", "heic"
    ]

    private static let resolvedAssetCache: NSCache<NSString, NSString> = {
        let cache = NSCache<NSString, NSString>()
        cache.countLimit = 128
        return cache
    }()

    private enum DirectFileResolution {
        case found(URL)
        case blocked
        case missing
    }

    static func remoteURL(from path: String) -> URL? {
        let normalized = LeafspanMarkdownAttachmentDestination.normalizedDestination(path)
        guard !normalized.isEmpty,
              let url = URL(string: normalized),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return nil
        }
        return url
    }

    static func resolveLocalURL(
        path: String,
        noteURL: URL?,
        workspaceRoot: URL?
    ) -> URL? {
        let trimmed = LeafspanMarkdownAttachmentDestination.normalizedDestination(path)
        guard !trimmed.isEmpty else { return nil }

        let canonicalRoot = workspaceRoot?.standardizedFileURL.resolvingSymlinksInPath().standardizedFileURL
        let canonicalNoteDir = noteURL?.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath().standardizedFileURL

        if let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), !scheme.isEmpty {
            guard url.isFileURL else { return nil }
            let containmentRoot = canonicalRoot ?? canonicalNoteDir
            guard let containmentRoot else { return nil }
            if case .found(let resolved) = resolveDirectFile(url, insideCanonicalRoot: containmentRoot) {
                return resolved
            }
            return nil
        }

        let (pathPart, _) = LeafspanMarkdownAttachmentDestination.splitPathAndFragment(trimmed)
        let decoded = pathPart.removingPercentEncoding ?? pathPart
        guard !decoded.isEmpty else { return nil }

        if !decoded.hasPrefix("/"), let noteDir = noteURL?.deletingLastPathComponent() {
            let candidate = noteDir.appendingPathComponent(decoded)
            if let containmentRoot = canonicalRoot ?? canonicalNoteDir {
                switch resolveDirectFile(candidate, insideCanonicalRoot: containmentRoot) {
                case .found(let valid):
                    return valid
                case .blocked:
                    return nil
                case .missing:
                    break
                }
            }
        }

        guard let canonicalRoot else { return nil }
        let rootRelative = decoded.hasPrefix("/") ? String(decoded.dropFirst()) : decoded
        let rootSegments = rootRelative.split(separator: "/").map(String.init)
        if !rootRelative.isEmpty, !rootSegments.contains("..") {
            let rootCandidate = canonicalRoot.appendingPathComponent(rootRelative)
            switch resolveDirectFile(rootCandidate, insideCanonicalRoot: canonicalRoot) {
            case .found(let valid):
                return valid
            case .blocked:
                return nil
            case .missing:
                break
            }
        }

        return resolveCrossFolderAsset(rootRelative: rootRelative, insideCanonicalRoot: canonicalRoot)
    }

    private static func resolveCrossFolderAsset(
        rootRelative: String,
        insideCanonicalRoot canonicalRoot: URL
    ) -> URL? {
        // Cross-folder fallback for `assets/...` / `../<folder>/assets/...` excerpts and `![[image.png]]` embeds.
        let normalizedRel = rootRelative.hasPrefix("./") ? String(rootRelative.dropFirst(2)) : rootRelative
        let relComponents = normalizedRel.split(separator: "/").map(String.init)
        let fileName = relComponents.last ?? ""
        let ext = (fileName as NSString).pathExtension.lowercased()
        let isAssetsRelative = relComponents.count >= 2
            && relComponents[relComponents.count - 2].caseInsensitiveCompare("assets") == .orderedSame
        let isBareFilename = relComponents.count == 1 && !normalizedRel.contains("/")
        guard (isAssetsRelative || isBareFilename),
              !fileName.isEmpty,
              supportedExtensions.contains(ext) else {
            return nil
        }

        let scopeTag = isAssetsRelative ? "assets" : "bare"
        let cacheKey = "\(canonicalRoot.path)|\(scopeTag)|\(fileName.lowercased())" as NSString
        if let cachedPath = resolvedAssetCache.object(forKey: cacheKey) as String?,
           case .found(let valid) = resolveDirectFile(URL(fileURLWithPath: cachedPath), insideCanonicalRoot: canonicalRoot),
           !isAssetsRelative || valid.deletingLastPathComponent().lastPathComponent.caseInsensitiveCompare("assets") == .orderedSame {
            return valid
        }
        resolvedAssetCache.removeObject(forKey: cacheKey)

        return scanWorkspaceAsset(
            fileName: fileName,
            requireAssetsParent: isAssetsRelative,
            cacheKey: cacheKey,
            insideCanonicalRoot: canonicalRoot
        )
    }

    private static func scanWorkspaceAsset(
        fileName: String,
        requireAssetsParent: Bool,
        cacheKey: NSString,
        insideCanonicalRoot canonicalRoot: URL
    ) -> URL? {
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
            guard candidate.lastPathComponent.caseInsensitiveCompare(fileName) == .orderedSame else { continue }
            if requireAssetsParent,
               candidate.deletingLastPathComponent().lastPathComponent.caseInsensitiveCompare("assets") != .orderedSame {
                continue
            }
            if case .found(let valid) = resolveDirectFile(candidate, insideCanonicalRoot: canonicalRoot) {
                resolvedAssetCache.setObject(valid.path as NSString, forKey: cacheKey)
                return valid
            }
        }
        return nil
    }

    static func loadDownsampledImage(
        path: String,
        noteURL: URL?,
        workspaceRoot: URL?,
        maxPixelSize: Int = 1_600
    ) -> UIImage? {
        guard let fileURL = resolveLocalURL(path: path, noteURL: noteURL, workspaceRoot: workspaceRoot) else {
            return nil
        }
        return loadDownsampledImage(resolvedFileURL: fileURL, maxPixelSize: maxPixelSize)
    }

    static func loadImageRespectingPrivacy(
        path: String,
        noteURL: URL?,
        workspaceRoot: URL?,
        protectedPaths: Set<String>,
        maxPixelSize: Int = 1_600
    ) -> IPadLocalImageLoadResult {
        if let remote = remoteURL(from: path) {
            return .remote(remote)
        }
        guard let fileURL = resolveLocalURL(path: path, noteURL: noteURL, workspaceRoot: workspaceRoot) else {
            return .unavailable
        }
        if IPadLockedNotePrivacyPolicy.isProtectedURL(fileURL, protectedPaths: protectedPaths) {
            return .locked(fileURL)
        }
        guard let image = loadDownsampledImage(resolvedFileURL: fileURL, maxPixelSize: maxPixelSize) else {
            return .unavailable
        }
        return .image(image)
    }

    private static func loadDownsampledImage(
        resolvedFileURL fileURL: URL,
        maxPixelSize: Int
    ) -> UIImage? {
        guard !IPadCoordinatedFileReader.isEvictedPlaceholder(at: fileURL) else {
            return nil
        }
        let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path)
        let modified = attrs?[.modificationDate] as? Date
        let mtimeMs = Int64(((modified?.timeIntervalSince1970 ?? 0) * 1000).rounded())
        let size = (attrs?[.size] as? NSNumber)?.intValue ?? 0
        let cacheKey = "\(fileURL.path)#\(mtimeMs)#\(size)#\(maxPixelSize)"
        if let cached = IPadLocalImageCache.image(for: cacheKey) {
            return cached
        }
        guard let loaded = IPadCoordinatedFileReader.loadDownsampledImage(from: fileURL, maxPixelSize: CGFloat(maxPixelSize)) else {
            return nil
        }
        IPadLocalImageCache.store(loaded, for: cacheKey)
        return loaded
    }

    private static func resolveDirectFile(
        _ candidate: URL,
        insideCanonicalRoot canonicalRoot: URL
    ) -> DirectFileResolution {
        switch LeafspanPathSecurity.validateContainedURL(
            candidate,
            in: canonicalRoot,
            allowSymlinks: false
        ) {
        case .failure(.symlinkDetected), .failure(.escapesWorkspaceRoot):
            return .blocked
        case .failure:
            return .missing
        case .success(let validated):
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: validated.path, isDirectory: &isDirectory) {
                return isDirectory.boolValue ? .blocked : .found(validated)
            }
            var statBuf = Darwin.stat()
            if candidate.standardizedFileURL.path.withCString({ Darwin.lstat($0, &statBuf) }) == 0 {
                return .blocked
            }
            return .missing
        }
    }
}

enum IPadLocalImageCache {
    static let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 32
        c.totalCostLimit = 48 * 1024 * 1024
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak c] _ in
            c?.removeAllObjects()
        }
        return c
    }()

    static func image(for key: String) -> UIImage? {
        cache.object(forKey: key as NSString)
    }

    static func store(_ image: UIImage, for key: String) {
        let cost = max(1, Int(image.size.width * image.scale * image.size.height * image.scale * 4))
        cache.setObject(image, forKey: key as NSString, cost: cost)
    }

    static func removeAll() {
        cache.removeAllObjects()
    }
}

struct IPadLockedEmbedPlaceholder: View {
    let iconSize: CGFloat
    let minHeight: CGFloat
    let accessibilityID: String

    @EnvironmentObject private var appearance: IPadAppearanceStore

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "lock.fill")
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(appearance.theme.accent)
            Text(String(localized: "Locked"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(appearance.theme.ink)
            Text(String(localized: "Unlock to preview"))
                .font(.caption2)
                .foregroundStyle(appearance.theme.mutedInk)
        }
        .frame(maxWidth: .infinity, minHeight: minHeight)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(accessibilityID)
    }
}

struct IPadEditorialImageCard: View {
    let alt: String
    let path: String
    let sourceURL: URL?
    let workspaceRoot: URL?

    @EnvironmentObject private var appearance: IPadAppearanceStore
    @EnvironmentObject private var appLock: IPadAppLockController
    @State private var localImage: UIImage?
    @State private var remoteURL: URL?
    @State private var isLockedImage = false
    @State private var isLoading = false
    @State private var isExpanded = false
    @State private var privacyRevision = 0

    private var loadKey: String {
        "\(path)|\(sourceURL?.standardizedFileURL.path ?? "")|\(workspaceRoot?.standardizedFileURL.path ?? "")#\(privacyRevision)"
    }

    private var captionText: String? {
        let trimmed = alt.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Group {
                if let localImage {
                    Image(uiImage: localImage)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: 440)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .contentShape(Rectangle())
                        .accessibilityIdentifier("leafspan.editorial.imageCard.image")
                        .onTapGesture {
                            isExpanded = true
                        }
                        .accessibilityAddTraits(.isButton)
                        .contextMenu {
                            Button {
                                UIPasteboard.general.image = localImage
                            } label: {
                                Label(String(localized: "Copy Image"), systemImage: "doc.on.doc")
                            }
                            Button {
                                isExpanded = true
                            } label: {
                                Label(String(localized: "Expand"), systemImage: "arrow.up.left.and.arrow.down.right")
                            }
                        }
                } else if let remoteURL {
                    AsyncImage(url: remoteURL) { phase in
                        switch phase {
                        case .success(let image):
                            image
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: .infinity, maxHeight: 440)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        case .failure:
                            unavailablePlaceholder
                        default:
                            ProgressView()
                                .frame(maxWidth: .infinity, minHeight: 120)
                        }
                    }
                } else if isLockedImage {
                    lockedPlaceholder
                } else if isLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 120)
                } else {
                    unavailablePlaceholder
                }
            }
            .frame(maxWidth: .infinity)
            .padding(8)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(appearance.theme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(appearance.theme.hairline, lineWidth: 0.75)
            )

            if let captionText {
                Text(captionText)
                    .font(.caption)
                    .foregroundStyle(appearance.theme.secondaryInk)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("leafspan.editorial.imageCard")
        .sheet(isPresented: $isExpanded) {
            if let localImage {
                let sheetTitle = captionText ?? LeafspanMarkdownAttachmentDestination.decodedDisplayFileName(path)
                IPadEditorialExpandedImageSheet(image: localImage, title: sheetTitle) {
                    isExpanded = false
                }
            }
        }
        .onChange(of: appLock.contentProtectedNotePaths) { _, _ in
            privacyRevision &+= 1
        }
        .task(id: loadKey) {
            if let note = sourceURL, appLock.isNoteContentProtected(note) {
                isExpanded = false
            }
            localImage = nil
            remoteURL = nil
            isLockedImage = false
            isLoading = true
            let targetPath = path
            let note = sourceURL
            let root = workspaceRoot
            let protectedPaths = appLock.contentProtectedNotePaths
            let outcome = await Task.detached(priority: .utility) {
                IPadLocalImageResolver.loadImageRespectingPrivacy(
                    path: targetPath,
                    noteURL: note,
                    workspaceRoot: root,
                    protectedPaths: protectedPaths,
                    maxPixelSize: 1_600
                )
            }.value
            guard !Task.isCancelled else { return }
            switch outcome {
            case .remote(let url):
                remoteURL = url
            case .locked:
                isExpanded = false
                isLockedImage = true
            case .image(let decoded):
                localImage = decoded
            case .unavailable:
                break
            }
            isLoading = false
        }
    }

    private var lockedPlaceholder: some View {
        IPadLockedEmbedPlaceholder(
            iconSize: 22,
            minHeight: 112,
            accessibilityID: "leafspan.editorial.imageCard.locked"
        )
    }

    private var unavailablePlaceholder: some View {
        VStack(spacing: 6) {
            Image(systemName: "photo.badge.exclamationmark")
                .font(.system(size: 22))
                .foregroundStyle(appearance.theme.mutedInk)
            Text(String(localized: "Image unavailable"))
                .font(.caption.weight(.medium))
                .foregroundStyle(appearance.theme.secondaryInk)
            let fallbackDetail = LeafspanMarkdownAttachmentDestination.decodedDisplayFileName(path)
            if let detail = captionText ?? (fallbackDetail.isEmpty ? nil : fallbackDetail) {
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(appearance.theme.mutedInk)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 112)
        .accessibilityIdentifier("leafspan.editorial.imageCard.unavailable")
    }
}

private struct IPadEditorialExpandedImageSheet: View {
    let image: UIImage
    let title: String
    let onClose: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView([.horizontal, .vertical]) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .padding(20)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Done")) {
                        onClose()
                    }
                }
            }
        }
    }
}
