import Foundation
import Darwin
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import OSLog
import LeafspanShared

typealias SearchHit = LeafspanSearchHit

struct ReadResponse: Decodable {
    let content: String
    let truncated: Bool?
}

struct StoredWorkspaceImageAttachment: Equatable, Sendable {
    let relativePath: String
    let fileURL: URL
}

struct NoteItem: Identifiable, Hashable, Sendable {
    let url: URL
    let children: [NoteItem]?
    let knownHasChildren: Bool
    let isCloudOnly: Bool

    init(url: URL, children: [NoteItem]?, hasChildren: Bool? = nil, isCloudOnly: Bool = false) {
        self.url = url
        self.children = children
        self.isCloudOnly = isCloudOnly
        if let hasChildren {
            self.knownHasChildren = hasChildren
        } else if let children {
            self.knownHasChildren = !children.isEmpty
        } else {
            self.knownHasChildren = false
        }
    }

    var id: String { url.path }
    var isFolder: Bool { children != nil }
    var hasChildren: Bool { isFolder && knownHasChildren }
    var isMindMapPackage: Bool { !isFolder && ["mindnode", "xmind"].contains(url.pathExtension.lowercased()) }
    var isMarkdown: Bool { !isFolder && ["md", "markdown"].contains(url.pathExtension.lowercased()) }
    var isPDF: Bool { !isFolder && url.pathExtension.lowercased() == "pdf" }
    var isImage: Bool { !isFolder && WorkspaceFiles.isSupportedImage(url) }
    var isLeafnote: Bool { !isFolder && url.pathExtension.lowercased() == "leafnote" }
    var name: String { isFolder ? url.lastPathComponent : (isMarkdown || isLeafnote) ? url.deletingPathExtension().lastPathComponent : url.lastPathComponent }
    var iconName: String {
        isFolder ? "folder" : isPDF ? "doc.richtext" : isMarkdown ? "doc.text"
            : isLeafnote ? "pencil.and.scribble"
            : isImage ? "photo" : isMindMapPackage ? "point.3.connected.trianglepath.dotted" : "doc"
    }

    static func == (lhs: NoteItem, rhs: NoteItem) -> Bool { lhs.url == rhs.url }
    func hash(into hasher: inout Hasher) { hasher.combine(url) }
}

struct WorkspaceFileStamp: Equatable, Sendable {
    let device: UInt64
    let inode: UInt64
    let size: Int64
    let modificationSeconds: Int64
    let modificationNanoseconds: Int64
    let changeSeconds: Int64
    let changeNanoseconds: Int64

    init(
        device: UInt64,
        inode: UInt64,
        size: Int64,
        modificationSeconds: Int64,
        modificationNanoseconds: Int64,
        changeSeconds: Int64,
        changeNanoseconds: Int64
    ) {
        self.device = device
        self.inode = inode
        self.size = size
        self.modificationSeconds = modificationSeconds
        self.modificationNanoseconds = modificationNanoseconds
        self.changeSeconds = changeSeconds
        self.changeNanoseconds = changeNanoseconds
    }

    init(stat info: Darwin.stat) {
        self.device = UInt64(info.st_dev)
        self.inode = UInt64(info.st_ino)
        self.size = Int64(info.st_size)
        self.modificationSeconds = Int64(info.st_mtimespec.tv_sec)
        self.modificationNanoseconds = Int64(info.st_mtimespec.tv_nsec)
        self.changeSeconds = Int64(info.st_ctimespec.tv_sec)
        self.changeNanoseconds = Int64(info.st_ctimespec.tv_nsec)
    }
}

enum WorkspaceFiles {
    static func fileStamp(_ url: URL) -> WorkspaceFileStamp? {
        var info = Darwin.stat()
        guard url.path.withCString({ Darwin.lstat($0, &info) }) == 0 else { return nil }
        return WorkspaceFileStamp(stat: info)
    }

    /// Validate containment and capture the final POSIX stamp in one path walk.
    /// Search uses this to avoid repeating lstat on each candidate's leaf.
    static func fileStampIfContained(
        _ candidate: URL,
        inRootPath rootPath: String,
        canonicalRootPath: String
    ) -> WorkspaceFileStamp? {
        let path = candidate.standardizedFileURL.path
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        guard path.hasPrefix(prefix) else { return nil }
        let components = Array(path.dropFirst(prefix.count).split(separator: "/"))
        guard !components.isEmpty else { return nil }

        var cursor = URL(fileURLWithPath: canonicalRootPath, isDirectory: true)
        var finalStamp: WorkspaceFileStamp?
        for (index, component) in components.enumerated() {
            cursor.appendPathComponent(String(component))
            var info = Darwin.stat()
            guard cursor.path.withCString({ Darwin.lstat($0, &info) }) == 0,
                  (info.st_mode & mode_t(S_IFMT)) != mode_t(S_IFLNK) else {
                return nil
            }
            guard index == components.count - 1 else { continue }
            finalStamp = WorkspaceFileStamp(
                device: UInt64(info.st_dev),
                inode: UInt64(info.st_ino),
                size: Int64(info.st_size),
                modificationSeconds: Int64(info.st_mtimespec.tv_sec),
                modificationNanoseconds: Int64(info.st_mtimespec.tv_nsec),
                changeSeconds: Int64(info.st_ctimespec.tv_sec),
                changeNanoseconds: Int64(info.st_ctimespec.tv_nsec)
            )
        }
        return finalStamp
    }

    /// NSTextView canonicalizes CRLF/CR into LF. Normalize once at the file/editor
    /// boundary so merely mounting the native editor never creates a false dirty draft.
    static func editorText(_ content: String) -> String {
        guard content.utf8.contains(13) else { return content }
        return content
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }

    static func defaultVault() -> URL {
        let root = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/学习笔记管理", isDirectory: true)
        return root
    }

    /// Only dataless placeholders require a File Provider download. Asking for a
    /// download of an already-materialized file can report a transient status and
    /// turn a perfectly readable first click into a false file-open failure.
    static func hydrateUbiquitousItemIfNeeded(
        _ url: URL,
        timeout: Duration = .seconds(10)
    ) async throws {
        let fm = FileManager.default
        let hasHiddenPlaceholder = !fm.fileExists(atPath: url.path)
            && LeafspanCloudFileInspector.hasEvictedPlaceholder(at: url, fileManager: fm)
        guard hasHiddenPlaceholder || (fm.isUbiquitousItem(at: url) && isDataless(url)) else { return }

        let downloadTarget = hasHiddenPlaceholder
            ? LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: url)
            : url
        try fm.startDownloadingUbiquitousItem(at: downloadTarget)
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while clock.now < deadline {
            try Task.checkCancellation()
            // On modern File Provider, the POSIX dataless flag is the actual
            // read-readiness authority; resourceValues can remain "NotDownloaded"
            // until the transfer has completely materialized.
            if fm.fileExists(atPath: url.path), !isDataless(url) { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        if fm.fileExists(atPath: url.path), !isDataless(url) { return }
        throw CocoaError(.fileReadUnknown)
    }

    /// The file itself remains canonical. Read locally available Markdown on
    /// the first click without an unnecessary iCloud handshake. After hydration,
    /// allow a few short metadata-settling attempts instead of failing instantly
    /// when File Provider updates ctime during the read.
    static func readUTF8ForOpening(_ url: URL) async throws -> (content: String, stamp: WorkspaceFileStamp) {
        let (data, stamp) = try await readStableDataForOpening(url)
        guard let content = String(data: data, encoding: .utf8) else {
            throw CocoaError(.fileReadInapplicableStringEncoding)
        }
        return (content, stamp)
    }

    /// Synchronously reads and decodes a regular Markdown file (UTF-8, UTF-8 BOM,
    /// UTF-16LE, or UTF-16BE) into LF-normalized text, rejecting non-regular files,
    /// dataless placeholders, and binary/unsupported encodings.
    static func readDecodedMarkdownSync(at url: URL) -> LeafspanDecodedText? {
        var info = Darwin.stat()
        guard url.path.withCString({ Darwin.lstat($0, &info) }) == 0,
              (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
              (info.st_flags & UInt32(SF_DATALESS)) == 0,
              !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: url),
              let data = try? LeafspanCoordinatedFileIO.coordinatedRead(from: url),
              case .success(let decoded) = LeafspanTextEncodingPolicy.decode(data) else {
            return nil
        }
        return decoded
    }

    /// Reads and decodes UTF-8, UTF-8 BOM, UTF-16LE, or UTF-16BE Markdown
    /// while preserving encoding and line-ending metadata for lossless round-trips.
    static func readDecodedForOpening(
        _ url: URL,
        knownStamp: WorkspaceFileStamp? = nil
    ) async throws -> (decoded: LeafspanDecodedText, stamp: WorkspaceFileStamp) {
        let (data, stamp) = try await readStableDataForOpening(url, knownStamp: knownStamp)
        let decoded = try LeafspanTextEncodingPolicy.decode(data).get()
        return (decoded, stamp)
    }

    private static func readStableDataForOpening(
        _ url: URL,
        knownStamp: WorkspaceFileStamp? = nil
    ) async throws -> (data: Data, stamp: WorkspaceFileStamp) {
        if knownStamp == nil,
           isDataless(url) || LeafspanCloudFileInspector.hasEvictedPlaceholder(at: url) {
            try await hydrateUbiquitousItemIfNeeded(url)
        }

        for attempt in 0..<4 {
            try Task.checkCancellation()
            let before: WorkspaceFileStamp
            if attempt == 0, let knownStamp {
                before = knownStamp
            } else {
                guard isRegularFile(url) else { throw CocoaError(.fileReadNoPermission) }
                guard let stamp = fileStamp(url) else { throw CocoaError(.fileReadNoSuchFile) }
                before = stamp
            }
            // Local/materialized files read directly with a before/after POSIX
            // stamp check so switching notes inside iCloud Drive never blocks on
            // an NSFileCoordinator IPC round-trip. Fall back to coordinated read
            // only if the direct read fails or the stamp changes concurrently.
            let data: Data
            if attempt == 0, let directData = try? Data(contentsOf: url, options: [.mappedIfSafe]) {
                data = directData
            } else {
                data = try LeafspanCoordinatedFileIO.coordinatedRead(from: url)
            }
            guard let after = fileStamp(url) else { throw CocoaError(.fileReadNoSuchFile) }
            if before == after { return (data, after) }
            if attempt < 3 {
                try await Task.sleep(for: .milliseconds(40))
            }
        }
        // Do not accept an unstable document or disguise concurrent writes.
        throw CocoaError(.fileReadUnknown)
    }

    /// Returns the real, existing directory URL used as the identity of an open space.
    static func canonicalDirectoryURL(_ url: URL) -> URL? {
        guard url.isFileURL else { return nil }
        let canonical = url.standardizedFileURL.resolvingSymlinksInPath()
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: canonical.path, isDirectory: &isDirectory),
              isDirectory.boolValue else { return nil }
        return canonical
    }

    static func contains(_ candidate: URL, in root: URL) -> Bool {
        contains(
            candidate,
            inCanonicalRootPath: root.standardizedFileURL.resolvingSymlinksInPath().path
        )
    }

    /// Resolve FSEvents paths through the Vault's directory identity rather than
    /// lexical prefixes. macOS can report a deleted leaf through /private/var
    /// while the selected Vault URL uses /var; the missing leaf cannot resolve
    /// that alias itself. Match the nearest existing ancestor to the Vault by
    /// device/inode, then preserve the remaining components and reject symlinks.
    static func observedPath(_ path: String, in root: URL) -> String? {
        let candidate = URL(fileURLWithPath: path).standardizedFileURL
        let canonicalRoot = root.standardizedFileURL.resolvingSymlinksInPath().standardizedFileURL

        var rootInfo = Darwin.stat()
        guard canonicalRoot.path.withCString({ Darwin.lstat($0, &rootInfo) }) == 0,
              (rootInfo.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR) else { return nil }

        var ancestor = candidate
        var relativeComponents: [String] = []
        while true {
            var ancestorInfo = Darwin.stat()
            if ancestor.path.withCString({ Darwin.lstat($0, &ancestorInfo) }) == 0,
               ancestorInfo.st_dev == rootInfo.st_dev,
               ancestorInfo.st_ino == rootInfo.st_ino {
                break
            }

            let parent = ancestor.deletingLastPathComponent()
            guard parent != ancestor else { return nil }
            relativeComponents.insert(ancestor.lastPathComponent, at: 0)
            ancestor = parent
        }

        // Reject symlinks at the matched Vault root and in every relative component.
        var ancestorInfo = Darwin.stat()
        if ancestor.path.withCString({ Darwin.lstat($0, &ancestorInfo) }) == 0,
           (ancestorInfo.st_mode & mode_t(S_IFMT)) == mode_t(S_IFLNK) {
            return nil
        }

        var cursor = ancestor
        for component in relativeComponents {
            cursor.appendPathComponent(component)
            var info = Darwin.stat()
            let status = cursor.path.withCString { Darwin.lstat($0, &info) }
            if status == 0 {
                guard (info.st_mode & mode_t(S_IFMT)) != mode_t(S_IFLNK) else { return nil }
            } else if errno != ENOENT && errno != ENOTDIR {
                return nil
            }
        }

        return relativeComponents.reduce(canonicalRoot) {
            $0.appendingPathComponent($1)
        }.standardizedFileURL.path
    }

    /// Search walks one already-selected workspace snapshot. Resolve its root
    /// once per query, while still checking every candidate path component for
    /// symlinks so the optimization does not weaken workspace containment.
    static func contains(_ candidate: URL, inCanonicalRootPath canonicalRoot: String) -> Bool {
        let path = candidate.standardizedFileURL.path
        let prefix = canonicalRoot.hasSuffix("/") ? canonicalRoot : canonicalRoot + "/"
        guard path != canonicalRoot, path.hasPrefix(prefix) else { return false }
        let relativePath = path.dropFirst(prefix.count)
        guard !relativePath.isEmpty else { return false }

        // Check each path component with lstat: resolvingSymlinksInPath does not
        // reliably resolve a symlinked parent when the final file is missing.
        var cursor = URL(fileURLWithPath: canonicalRoot, isDirectory: true)
        for part in relativePath.split(separator: "/") {
            cursor.appendPathComponent(String(part))
            var info = stat()
            if lstat(cursor.path, &info) == 0,
               (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFLNK) {
                return false
            }
        }
        return true
    }

    private static var scanCancelled: Bool {
        withUnsafeCurrentTask { $0?.isCancelled ?? false }
    }

    private enum DirectoryEntryKind {
        case directory
        case regular
    }

    private struct DirectoryEntry {
        let url: URL
        let kind: DirectoryEntryKind
    }

    /// POSIX directory enumeration avoids one lstat syscall per normal APFS/
    /// File Provider entry. d_type is authoritative when available; unusual
    /// filesystems fall back to lstat only for DT_UNKNOWN.
    private static func directoryEntries(in folder: URL) -> [DirectoryEntry] {
        guard !scanCancelled, let directory = Darwin.opendir(folder.path) else { return [] }
        defer { Darwin.closedir(directory) }

        var result: [DirectoryEntry] = []
        while !scanCancelled, let entry = Darwin.readdir(directory) {
            let length = Int(entry.pointee.d_namlen)
            guard length > 0 else { continue }
            let name = withUnsafePointer(to: &entry.pointee.d_name) { pointer in
                pointer.withMemoryRebound(to: CChar.self, capacity: length + 1) {
                    String(cString: $0)
                }
            }
            guard name != ".", name != "..", !name.hasPrefix(".") else { continue }

            let url = folder.appendingPathComponent(name)
            switch Int32(entry.pointee.d_type) {
            case DT_DIR:
                result.append(.init(url: url, kind: .directory))
            case DT_REG:
                result.append(.init(url: url, kind: .regular))
            case DT_LNK:
                continue
            case DT_UNKNOWN:
                var info = Darwin.stat()
                guard url.path.withCString({ Darwin.lstat($0, &info) }) == 0 else { continue }
                switch info.st_mode & mode_t(S_IFMT) {
                case mode_t(S_IFDIR):
                    result.append(.init(url: url, kind: .directory))
                case mode_t(S_IFREG):
                    result.append(.init(url: url, kind: .regular))
                default:
                    continue
                }
            default:
                continue
            }
        }
        return result
    }

    /// Cheap POSIX check that stops at the first visible entry without
    /// allocating an entry array or descending into subdirectories.
    static func hasVisibleEntries(in folder: URL) -> Bool {
        guard !scanCancelled, let directory = Darwin.opendir(folder.path) else { return false }
        defer { Darwin.closedir(directory) }
        while !scanCancelled, let entry = Darwin.readdir(directory) {
            let length = Int(entry.pointee.d_namlen)
            guard length > 0 else { continue }
            let name = withUnsafePointer(to: &entry.pointee.d_name) { pointer in
                pointer.withMemoryRebound(to: CChar.self, capacity: length + 1) {
                    String(cString: $0)
                }
            }
            guard name != ".", name != "..", !name.hasPrefix(".") else { continue }
            switch Int32(entry.pointee.d_type) {
            case DT_DIR, DT_REG:
                return true
            case DT_LNK:
                continue
            case DT_UNKNOWN:
                let url = folder.appendingPathComponent(name)
                var info = Darwin.stat()
                guard url.path.withCString({ Darwin.lstat($0, &info) }) == 0 else { continue }
                let fileType = info.st_mode & mode_t(S_IFMT)
                if fileType == mode_t(S_IFDIR) || fileType == mode_t(S_IFREG) {
                    return true
                }
            default:
                continue
            }
        }
        return false
    }

    static func isOpaqueDocumentPackage(_ url: URL) -> Bool {
        ["mindnode", "leafnote"].contains(url.pathExtension.lowercased())
    }

    static func isSupportedImage(_ url: URL) -> Bool {
        guard LeafspanDocumentKind(url: url) == .image else { return false }
        let ext = url.pathExtension.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ext.isEmpty,
              let type = UTType(filenameExtension: ext),
              type.conforms(to: .image) else { return false }
        return NSImage.imageTypes.contains(type.identifier)
    }

    static func opensInsideLeafspan(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return ["md", "markdown", "pdf", "leafnote"].contains(ext) || isSupportedImage(url)
    }

    static func tree(in root: URL, recursive: Bool = true) -> [NoteItem] {
        directoryEntries(in: root).compactMap { entry -> NoteItem? in
            guard !scanCancelled else { return nil }
            switch entry.kind {
            case .directory:
                if isOpaqueDocumentPackage(entry.url) {
                    return NoteItem(url: entry.url, children: nil, isCloudOnly: isDataless(entry.url))
                }
                let children = recursive ? tree(in: entry.url, recursive: true) : []
                let hasChildren = recursive ? !children.isEmpty : hasVisibleEntries(in: entry.url)
                return NoteItem(url: entry.url, children: children, hasChildren: hasChildren)
            case .regular:
                return NoteItem(url: entry.url, children: nil, isCloudOnly: isDataless(entry.url))
            }
        }.sorted { a, b in
            if a.isFolder != b.isFolder { return a.isFolder }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    /// One filesystem-authoritative flat traversal shared by all complete-vault
    /// transient projections. Callers decide which lightweight derived buffers to keep.
    static func visitFlatFiles(in root: URL, _ visit: (URL) -> Void) {
        var pending = [root]
        while let folder = pending.popLast() {
            guard !scanCancelled else { break }
            for entry in directoryEntries(in: folder) {
                guard !scanCancelled else { return }
                switch entry.kind {
                case .directory:
                    if isOpaqueDocumentPackage(entry.url) {
                        visit(entry.url)
                    } else {
                        pending.append(entry.url)
                    }
                case .regular:
                    visit(entry.url)
                }
            }
        }
    }

    /// Flat, transient full-vault files for compatibility/fallback callers.
    static func flatFiles(in root: URL) -> [NoteItem] {
        var result: [NoteItem] = []
        visitFlatFiles(in: root) { url in
            result.append(NoteItem(url: url, children: nil, isCloudOnly: isDataless(url)))
        }
        return result
    }

    /// Reconcile one filesystem-authoritative shallow listing with already
    /// loaded descendants. Only a directory that still exists at the exact same
    /// path may retain its in-memory children.
    static func preservingLoadedChildren(
        _ fresh: [NoteItem],
        from previous: [NoteItem]
    ) -> [NoteItem] {
        let previousByPath = Dictionary(
            previous.map { ($0.url.standardizedFileURL.path, $0) },
            uniquingKeysWith: { existing, _ in existing }
        )
        return fresh.map { item in
            guard item.isFolder,
                  let old = previousByPath[item.url.standardizedFileURL.path],
                  let loaded = old.children else { return item }
            return NoteItem(
                url: item.url,
                children: loaded,
                hasChildren: loaded.isEmpty ? item.knownHasChildren : true
            )
        }
    }

    /// Clear the cloud-only flag on one document after it has been downloaded locally,
    /// without triggering a recursive directory rescan.
    static func clearingCloudOnly(in items: [NoteItem], for url: URL) -> [NoteItem] {
        let target = url.standardizedFileURL.path
        return items.map { item in
            let itemPath = item.url.standardizedFileURL.path
            if itemPath == target {
                guard item.isCloudOnly else { return item }
                return NoteItem(
                    url: item.url,
                    children: item.children,
                    hasChildren: item.knownHasChildren,
                    isCloudOnly: false
                )
            }
            guard target.hasPrefix(itemPath + "/"), let current = item.children else {
                return item
            }
            let updated = clearingCloudOnly(in: current, for: url)
            return NoteItem(
                url: item.url,
                children: updated,
                hasChildren: item.knownHasChildren,
                isCloudOnly: item.isCloudOnly
            )
        }
    }

    /// Check the cached sidebar tree for a known cloud-only flag without doing filesystem I/O.
    static func isKnownCloudOnly(_ url: URL, in items: [NoteItem]) -> Bool {
        let target = url.standardizedFileURL.path
        for item in items {
            let itemPath = item.url.standardizedFileURL.path
            if itemPath == target { return item.isCloudOnly }
            if target.hasPrefix(itemPath + "/"), let current = item.children {
                return isKnownCloudOnly(url, in: current)
            }
        }
        return false
    }

    /// Replace one loaded folder while preserving every other loaded subtree and
    /// any already-loaded descendants whose direct directory path still exists.
    static func replacingChildren(
        in items: [NoteItem],
        folder: URL,
        with children: [NoteItem]
    ) -> [NoteItem] {
        let target = folder.standardizedFileURL.path
        return items.map { item in
            let itemPath = item.url.standardizedFileURL.path
            if itemPath == target, item.isFolder {
                let merged = preservingLoadedChildren(children, from: item.children ?? [])
                return NoteItem(
                    url: item.url,
                    children: merged,
                    hasChildren: !merged.isEmpty
                )
            }
            guard target.hasPrefix(itemPath + "/"), let current = item.children else {
                return item
            }
            return NoteItem(
                url: item.url,
                children: replacingChildren(in: current, folder: folder, with: children),
                hasChildren: item.knownHasChildren
            )
        }
    }

    /// Resolves local links and attachment paths from the source note or the selected workspace.
    static func resolve(_ value: URL, from note: URL, in root: URL) -> URL? {
        if let scheme = value.scheme, scheme != "file" { return nil }
        if value.isFileURL {
            let normalized = value.standardizedFileURL.resolvingSymlinksInPath()
            return contains(normalized, in: root) ? normalized : nil
        }
        guard value.host == nil,
              let path = localLinkPath(value.relativeString),
              let candidate = localPathCandidates(path, from: note, in: root).first
        else { return nil }
        return candidate
    }

    /// Build one deterministic root-relative WikiLink target for a Markdown file.
    /// The existing resolver treats a leading slash as workspace-root relative.
    static func canonicalWikiTarget(for target: URL, in root: URL) -> String? {
        let canonicalRoot = root.standardizedFileURL
        let canonicalTarget = target.standardizedFileURL
        guard contains(canonicalTarget, in: canonicalRoot),
              ["md", "markdown"].contains(canonicalTarget.pathExtension.lowercased())
        else { return nil }

        let prefix = canonicalRoot.path + "/"
        guard canonicalTarget.path.hasPrefix(prefix) else { return nil }
        var relative = String(canonicalTarget.path.dropFirst(prefix.count))
        let ext = canonicalTarget.pathExtension
        if !ext.isEmpty {
            relative.removeLast(ext.count + 1)
        }
        guard !relative.isEmpty else { return nil }

        var allowed = CharacterSet.urlPathAllowed
        // This canonical target is also reused when repairing ordinary
        // Markdown destinations, where raw parentheses terminate the URL.
        allowed.remove(charactersIn: "#?[]|%()")
        guard let encoded = relative.addingPercentEncoding(withAllowedCharacters: allowed),
              !encoded.isEmpty else { return nil }
        return "/" + encoded
    }

    /// Canonical workspace-local target for a linkable file. Markdown keeps
    /// the existing extensionless Wiki target; PDFs and other regular files
    /// retain their extension. This is path canonicalization only—the caller
    /// decides whether the destination must already exist.
    static func canonicalLinkTarget(for target: URL, in root: URL) -> String? {
        let canonicalRoot = root.standardizedFileURL
        let canonicalTarget = target.standardizedFileURL
        guard contains(canonicalTarget, in: canonicalRoot) else { return nil }
        if ["md", "markdown"].contains(canonicalTarget.pathExtension.lowercased()) {
            return canonicalWikiTarget(for: canonicalTarget, in: canonicalRoot)
        }

        let prefix = canonicalRoot.path + "/"
        guard canonicalTarget.path.hasPrefix(prefix) else { return nil }
        let relative = String(canonicalTarget.path.dropFirst(prefix.count))
        guard !relative.isEmpty else { return nil }
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "#?[]|%()")
        guard let encoded = relative.addingPercentEncoding(withAllowedCharacters: allowed),
              !encoded.isEmpty else { return nil }
        return "/" + encoded
    }

    /// File-tree drops use the same canonical workspace paths as existing links.
    static func markdownLinkForDrop(for file: URL, in root: URL) -> String? {
        guard file.isFileURL else { return nil }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: file.path, isDirectory: &isDirectory),
              !isDirectory.boolValue,
              let destination = canonicalLinkTarget(for: file, in: root) else { return nil }
        let markdownNote = ["md", "markdown"].contains(file.pathExtension.lowercased())
        let title = markdownNote ? file.deletingPathExtension().lastPathComponent : file.lastPathComponent
        return "[\(MindMapOutline.escapeMarkdownLinkLabel(title))](\(destination))"
    }

    static func canonicalWikiTarget(
        for target: URL,
        in root: URL,
        heading: String
    ) -> String? {
        guard let base = canonicalWikiTarget(for: target, in: root) else { return nil }
        let clean = heading.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }

        var allowed = CharacterSet.urlFragmentAllowed
        allowed.remove(charactersIn: "#%[]|")
        guard let encoded = clean.addingPercentEncoding(withAllowedCharacters: allowed),
              !encoded.isEmpty else { return nil }
        return "\(base)#\(encoded)"
    }

    static func linkableMarkdownHeadings(at target: URL, in root: URL) -> [MarkdownOutlineHeading]? {
        let file = target.standardizedFileURL
        guard contains(file, in: root),
              ["md", "markdown"].contains(file.pathExtension.lowercased())
        else { return nil }

        guard let source = readDecodedMarkdownSync(at: file)?.textNormalizedLF else {
            return nil
        }
        return MarkdownOutline.linkableHeadings(in: source)
    }

    static func knowledgeFragment(in rawTarget: String) -> String? {
        guard let marker = rawTarget.firstIndex(of: "#") else { return nil }
        let raw = String(rawTarget[rawTarget.index(after: marker)...])
        let decoded = (raw.removingPercentEncoding ?? raw)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return decoded.isEmpty ? nil : decoded
    }

    /// Extracts a local path while preserving encoded path separators and removing navigation hints.
    private static func localLinkPath(_ rawTarget: String) -> String? {
        var trimmed = rawTarget.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("<"), trimmed.hasSuffix(">"), trimmed.count >= 2 {
            trimmed = String(trimmed.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !trimmed.isEmpty else { return nil }

        let withoutFragment = String(trimmed.split(
            separator: "#",
            maxSplits: 1,
            omittingEmptySubsequences: false
        ).first ?? "")
        let pathPart = String(withoutFragment.split(
            separator: "?",
            maxSplits: 1,
            omittingEmptySubsequences: false
        ).first ?? "")
        guard !pathPart.isEmpty, URL(string: pathPart)?.scheme == nil else { return nil }
        let decoded = pathPart.removingPercentEncoding ?? pathPart
        return decoded.isEmpty ? nil : decoded
    }

    /// Absolute-looking Markdown paths are workspace-root relative; ordinary paths are
    /// source-note relative first, with a directory-root fallback for existing conventions.
    private static func localPathCandidates(_ path: String, from note: URL, in root: URL) -> [URL] {
        let canonicalRoot = root.standardizedFileURL.resolvingSymlinksInPath()
        let isRootRelative = path.hasPrefix("/")
        let relativePath = isRootRelative ? String(path.dropFirst()) : path
        guard !relativePath.isEmpty else { return [] }

        let bases = isRootRelative
            ? [canonicalRoot]
            : [note.deletingLastPathComponent().standardizedFileURL, canonicalRoot]
        var seen: Set<String> = []
        return bases.compactMap { base in
            let rawCandidate = URL(fileURLWithPath: relativePath, relativeTo: base)
                .standardizedFileURL
            var info = Darwin.stat()
            if rawCandidate.path.withCString({ Darwin.lstat($0, &info) }) == 0,
               (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFLNK) {
                return nil
            }
            let candidate = rawCandidate.resolvingSymlinksInPath()
            guard contains(candidate, in: canonicalRoot),
                  seen.insert(candidate.path).inserted else { return nil }
            return candidate
        }
    }

    private static func markdownCandidates(for base: URL) -> [URL] {
        if !base.pathExtension.isEmpty { return [base] }
        return [base.appendingPathExtension("md"), base.appendingPathExtension("markdown")]
    }

    static func resolveKnowledgeTarget(
        _ rawTarget: String,
        from note: URL,
        in root: URL,
        candidates suppliedCandidates: [URL]? = nil,
        candidateBasenames suppliedCandidateBasenames: [String: [URL]]? = nil
    ) -> URL? {
        guard let decoded = localLinkPath(rawTarget) else { return nil }

        var seen: Set<String> = []
        for base in localPathCandidates(decoded, from: note, in: root) {
            for candidate in markdownCandidates(for: base) {
                let normalized = candidate.standardizedFileURL.resolvingSymlinksInPath()
                guard seen.insert(normalized.path).inserted,
                      contains(normalized, in: root),
                      FileManager.default.fileExists(atPath: normalized.path),
                      ["md", "markdown"].contains(normalized.pathExtension.lowercased())
                else { continue }
                return normalized
            }
        }

        guard !decoded.contains("/") else { return nil }
        let wanted = URL(fileURLWithPath: decoded).deletingPathExtension().lastPathComponent
        let candidates = suppliedCandidates ?? flatFiles(in: root)
            .filter(\.isMarkdown)
            .map { $0.url.standardizedFileURL }
        let matches = suppliedCandidateBasenames?[wanted] ?? candidates.filter {
            $0.deletingPathExtension().lastPathComponent == wanted
        }
        return matches.count == 1 ? matches[0].standardizedFileURL : nil
    }

    /// One local-link resolver for Markdown notes and other files such as PDFs.
    /// Fragments are navigation hints and never become part of the filesystem path.
    static func resolveLinkedTarget(
        _ rawTarget: String,
        from note: URL,
        in root: URL,
        candidates: [URL]? = nil,
        candidateBasenames: [String: [URL]]? = nil
    ) -> URL? {
        let value = rawTarget.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }

        if let markdown = resolveKnowledgeTarget(
            value,
            from: note,
            in: root,
            candidates: candidates,
            candidateBasenames: candidateBasenames
        ) {
            return markdown
        }

        if let link = URL(string: value), link.isFileURL,
           let resolved = resolve(link, from: note, in: root),
           FileManager.default.fileExists(atPath: resolved.path) {
            return resolved
        }

        guard let path = localLinkPath(value) else { return nil }
        return localPathCandidates(path, from: note, in: root).first {
            FileManager.default.fileExists(atPath: $0.path)
        }
    }

    /// Backlink matching shares the same source-relative/root-relative precedence as navigation.
    static func linkedTargetMatches(
        _ rawTarget: String,
        from note: URL,
        target: URL,
        in root: URL,
        candidateBasenames: [String: [URL]]
    ) -> Bool {
        let target = target.standardizedFileURL.resolvingSymlinksInPath()
        guard let path = localLinkPath(rawTarget) else { return false }

        if let exactMarkdown = localPathCandidates(path, from: note, in: root)
            .flatMap({ markdownCandidates(for: $0) })
            .first(where: { candidate in
                var info = Darwin.stat()
                if candidate.path.withCString({ Darwin.lstat($0, &info) }) == 0,
                   (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFLNK) {
                    return false
                }
                let normalized = candidate.standardizedFileURL.resolvingSymlinksInPath()
                return ["md", "markdown"].contains(normalized.pathExtension.lowercased())
                    && contains(normalized, in: root)
                    && candidateBasenames[normalized.deletingPathExtension().lastPathComponent]?
                        .contains(where: { $0.standardizedFileURL.resolvingSymlinksInPath() == normalized }) == true
            }) {
            return exactMarkdown.standardizedFileURL.resolvingSymlinksInPath() == target
        }

        if !path.contains("/") {
            let wanted = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
            if let matches = candidateBasenames[wanted], matches.count == 1 {
                return matches[0].standardizedFileURL.resolvingSymlinksInPath() == target
            }
        }

        if let link = URL(string: rawTarget), link.isFileURL {
            return resolve(link, from: note, in: root) == target
        }
        guard let localPath = localLinkPath(rawTarget) else { return false }
        if localPathCandidates(localPath, from: note, in: root).contains(where: { $0 == target }) {
            return true
        }
        let targetExt = target.pathExtension.lowercased()
        if (targetExt == "leafnote" || targetExt == "pdf"), !localPath.contains("/") {
            return localPath.caseInsensitiveCompare(target.lastPathComponent) == .orderedSame
        }
        return false
    }

    /// Deterministic collision-safe suggestion; O_EXCL remains the final writer guard.
    static func nextAvailableNoteName(basedOn name: String, in folder: URL) -> String? {
        guard let normalized = safeNewNoteName(name) else { return nil }
        let stem = String(normalized.dropLast(3))
        for index in 0..<10_000 {
            let base = index == 0 ? stem : "\(stem) \(index + 1)"
            let filename = base + ".md"
            if !LeafspanCoordinatedFileIO.hasExistingItemOrPlaceholder(at: folder.appendingPathComponent(filename)) {
                return filename
            }
        }
        return nil
    }

    static func nextUntitledName(in folder: URL) -> String? {
        nextAvailableNoteName(basedOn: "Untitled", in: folder)
    }

    static func storePNGImageAttachment(
        _ sourceData: Data,
        for note: URL,
        in root: URL,
        stem: String
    ) -> StoredWorkspaceImageAttachment? {
        guard !sourceData.isEmpty,
              let image = NSImage(data: sourceData),
              let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:]),
              let relative = storeAttachment(
                png,
                for: note,
                in: root,
                stem: stem,
                fileExtension: "png"
              ) else {
            return nil
        }
        return StoredWorkspaceImageAttachment(
            relativePath: relative,
            fileURL: note.deletingLastPathComponent()
                .appendingPathComponent(relative)
                .standardizedFileURL
        )
    }

    static func storeAttachment(
        _ data: Data,
        for note: URL,
        in root: URL,
        stem: String,
        fileExtension: String,
        deduplicateSameScopeContent: Bool = false
    ) -> String? {
        LeafspanAttachmentImporter.storeAttachment(
            data,
            for: note,
            in: root,
            stem: stem,
            fileExtension: fileExtension,
            allowedExtensions: ["png", "pdf"],
            deduplicateSameScopeContent: deduplicateSameScopeContent
        )?.relativePath
    }

    static func isRegularFile(_ url: URL) -> Bool {
        var info = Darwin.stat()
        guard url.path.withCString({ Darwin.lstat($0, &info) }) == 0 else { return false }
        return (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG)
    }

    static func isDataless(_ url: URL) -> Bool {
        var info = Darwin.stat()
        guard url.path.withCString({ Darwin.lstat($0, &info) }) == 0 else { return false }
        return (info.st_flags & UInt32(SF_DATALESS)) != 0
    }

    static func safeNewNoteName(_ name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != ".", trimmed != "..",
              !trimmed.contains("/"), !trimmed.contains("\\"), !trimmed.hasPrefix("."),
              !trimmed.contains("\0") else { return nil }
        let base = trimmed.hasSuffix(".md") ? String(trimmed.dropLast(3)) : trimmed
        return base.isEmpty ? nil : base + ".md"
    }
}

