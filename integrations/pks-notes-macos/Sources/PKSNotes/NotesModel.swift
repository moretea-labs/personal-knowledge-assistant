import Foundation
import Darwin
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import OSLog

struct SearchHit: Decodable, Identifiable, Sendable {
    let documentId: String
    let chunkId: String?
    let title: String
    let uri: String
    let sourceType: String?
    let snippet: String?
    let score: Double?
    let headingPath: String?

    var id: String { chunkId ?? documentId }

    // The related-knowledge index may contain workspace files and other user-owned files.
    // Never interpret network/opaque source URIs as local filesystem paths.
    var localFileURL: URL? {
        guard ["local", "managed"].contains(sourceType?.lowercased() ?? ""),
              uri.hasPrefix("/"), !uri.hasPrefix("//"), !uri.contains("\0") else { return nil }
        return URL(fileURLWithPath: uri).standardizedFileURL
    }

    var webURL: URL? {
        guard let url = URL(string: uri),
              ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
              url.host != nil else { return nil }
        return url
    }

    var sourceLabel: String {
        if let file = localFileURL {
            return file.path.contains("/Mobile Documents/") ? "iCloud Drive" : "Local file"
        }
        if webURL != nil { return "Web page" }
        return sourceType?.capitalized ?? "Source"
    }

    var sourceLocation: String {
        if let file = localFileURL { return file.deletingLastPathComponent().lastPathComponent }
        if let url = webURL { return url.host ?? uri }
        return uri
    }
}

struct ReadResponse: Decodable {
    let content: String
    let truncated: Bool?
}

struct NoteItem: Identifiable, Hashable, Sendable {
    let url: URL
    let children: [NoteItem]?

    var id: String { url.path }
    var isFolder: Bool { children != nil }
    var isMindMapPackage: Bool { !isFolder && ["mindnode", "xmind"].contains(url.pathExtension.lowercased()) }
    var isMarkdown: Bool { !isFolder && ["md", "markdown"].contains(url.pathExtension.lowercased()) }
    var isPDF: Bool { !isFolder && url.pathExtension.lowercased() == "pdf" }
    var isImage: Bool { !isFolder && WorkspaceFiles.isSupportedImage(url) }
    var name: String { isFolder ? url.lastPathComponent : isMarkdown ? url.deletingPathExtension().lastPathComponent : url.lastPathComponent }
    var iconName: String {
        isFolder ? "folder" : isPDF ? "doc.richtext" : isMarkdown ? "doc.text"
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
}

enum WorkspaceFiles {
    static func fileStamp(_ url: URL) -> WorkspaceFileStamp? {
        var info = Darwin.stat()
        guard url.path.withCString({ Darwin.lstat($0, &info) }) == 0 else { return nil }
        return WorkspaceFileStamp(
            device: UInt64(info.st_dev),
            inode: UInt64(info.st_ino),
            size: Int64(info.st_size),
            modificationSeconds: Int64(info.st_mtimespec.tv_sec),
            modificationNanoseconds: Int64(info.st_mtimespec.tv_nsec),
            changeSeconds: Int64(info.st_ctimespec.tv_sec),
            changeNanoseconds: Int64(info.st_ctimespec.tv_nsec)
        )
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
        guard FileManager.default.isUbiquitousItem(at: url),
              isDataless(url) else { return }

        try FileManager.default.startDownloadingUbiquitousItem(at: url)
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while clock.now < deadline {
            try Task.checkCancellation()
            // On modern File Provider, the POSIX dataless flag is the actual
            // read-readiness authority; resourceValues can remain "NotDownloaded"
            // until the transfer has completely materialized.
            if !isDataless(url) { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        if !isDataless(url) { return }
        throw CocoaError(.fileReadUnknown)
    }

    /// The file itself remains canonical. Read locally available Markdown on
    /// the first click without an unnecessary iCloud handshake. After hydration,
    /// allow a few short metadata-settling attempts instead of failing instantly
    /// when File Provider updates ctime during the read.
    static func readUTF8ForOpening(_ url: URL) async throws -> (content: String, stamp: WorkspaceFileStamp) {
        if isDataless(url) {
            try await hydrateUbiquitousItemIfNeeded(url)
        }

        for attempt in 0..<4 {
            try Task.checkCancellation()
            guard let before = fileStamp(url) else { throw CocoaError(.fileReadNoSuchFile) }
            let content = try String(contentsOf: url, encoding: .utf8)
            guard let after = fileStamp(url) else { throw CocoaError(.fileReadNoSuchFile) }
            if before == after { return (content, after) }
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

    static func isOpaqueDocumentPackage(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "mindnode"
    }

    static func isSupportedImage(_ url: URL) -> Bool {
        let ext = url.pathExtension.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ext.isEmpty,
              let type = UTType(filenameExtension: ext),
              type.conforms(to: .image) else { return false }
        return NSImage.imageTypes.contains(type.identifier)
    }

    static func opensInsideLeafspan(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return ["md", "markdown", "pdf"].contains(ext) || isSupportedImage(url)
    }

    static func tree(in root: URL, recursive: Bool = true) -> [NoteItem] {
        directoryEntries(in: root).compactMap { entry -> NoteItem? in
            guard !scanCancelled else { return nil }
            switch entry.kind {
            case .directory:
                if isOpaqueDocumentPackage(entry.url) {
                    return NoteItem(url: entry.url, children: nil)
                }
                let children = recursive ? tree(in: entry.url, recursive: true) : []
                return NoteItem(url: entry.url, children: children)
            case .regular:
                return NoteItem(url: entry.url, children: nil)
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
            result.append(NoteItem(url: url, children: nil))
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
        let previousByPath = Dictionary(uniqueKeysWithValues: previous.map {
            ($0.url.standardizedFileURL.path, $0)
        })
        return fresh.map { item in
            guard item.isFolder,
                  let old = previousByPath[item.url.standardizedFileURL.path],
                  let loaded = old.children else { return item }
            return NoteItem(url: item.url, children: loaded)
        }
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
                return NoteItem(
                    url: item.url,
                    children: preservingLoadedChildren(children, from: item.children ?? [])
                )
            }
            guard target.hasPrefix(itemPath + "/"), let current = item.children else {
                return item
            }
            return NoteItem(
                url: item.url,
                children: replacingChildren(in: current, folder: folder, with: children)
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

        var info = Darwin.stat()
        guard file.path.withCString({ Darwin.lstat($0, &info) }) == 0,
              (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
              let source = try? String(contentsOf: file, encoding: .utf8)
        else { return nil }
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
        let trimmed = rawTarget.trimmingCharacters(in: .whitespacesAndNewlines)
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
            let candidate = URL(fileURLWithPath: relativePath, relativeTo: base)
                .standardizedFileURL
                .resolvingSymlinksInPath()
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
        return localPathCandidates(localPath, from: note, in: root).contains { $0 == target }
    }

    /// Deterministic collision-safe suggestion; O_EXCL remains the final writer guard.
    static func nextAvailableNoteName(basedOn name: String, in folder: URL) -> String? {
        guard let normalized = safeNewNoteName(name) else { return nil }
        let stem = String(normalized.dropLast(3))
        for index in 0..<10_000 {
            let base = index == 0 ? stem : "\(stem) \(index + 1)"
            let filename = base + ".md"
            if !FileManager.default.fileExists(atPath: folder.appendingPathComponent(filename).path) {
                return filename
            }
        }
        return nil
    }

    static func nextUntitledName(in folder: URL) -> String? {
        nextAvailableNoteName(basedOn: "Untitled", in: folder)
    }

    static func storeAttachment(
        _ data: Data, for note: URL, in root: URL, stem: String, fileExtension: String
    ) -> String? {
        let ext = fileExtension.lowercased()
        guard contains(note, in: root),
              ["md", "markdown"].contains(note.pathExtension.lowercased()),
              ["png", "pdf"].contains(ext), !data.isEmpty,
              stem.range(of: #"^[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil else {
            return nil
        }
        let folder = note.deletingLastPathComponent()
            .appendingPathComponent("attachments", isDirectory: true)

        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            guard contains(folder, in: root) else { return nil }
            for index in 1...10_000 {
                let suffix = index == 1 ? "" : "-\(index)"
                let filename = stem + suffix + "." + ext
                let destination = folder.appendingPathComponent(filename)
                let descriptor = destination.path.withCString {
                    Darwin.open($0, O_WRONLY | O_CREAT | O_EXCL, mode_t(0o644))
                }
                if descriptor < 0 {
                    if errno == EEXIST { continue }
                    return nil
                }
                let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
                do {
                    try handle.write(contentsOf: data)
                    try handle.close()
                    return "attachments/" + filename
                } catch {
                    try? handle.close()
                    if (try? Data(contentsOf: destination)) == data {
                        try? FileManager.default.removeItem(at: destination)
                    }
                    return nil
                }
            }
        } catch {
            return nil
        }
        return nil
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

struct NoteBacklinkLocation: Identifiable, Equatable {
    let lineIndex: Int
    let count: Int
    let context: String

    init(lineIndex: Int, count: Int, context: String = "") {
        self.lineIndex = lineIndex
        self.count = count
        self.context = context
    }

    var id: Int { lineIndex }
}

struct NoteBacklink: Identifiable, Equatable {
    let source: URL
    let sourceStamp: WorkspaceFileStamp
    let locations: [NoteBacklinkLocation]

    var id: String { source.path }
    var title: String { source.deletingPathExtension().lastPathComponent }
    var count: Int { locations.reduce(0) { $0 + $1.count } }
}

struct BacklinkScanResult: Equatable {
    let backlinks: [NoteBacklink]
    let skippedDatalessFiles: Int
    let skippedUnavailableFiles: Int
}

/// Transient projection of the complete vault file index for link resolution.
/// Markdown/filesystem data remains authoritative; this only removes repeated
/// O(N) filter/map/grouping work from every backlink scan and link activation.
struct WorkspaceLinkCandidateIndex: Sendable {
    let markdownFiles: [URL]
    let byBasename: [String: [URL]]

    init(markdownFiles: [URL]) {
        var standardized: [URL] = []
        standardized.reserveCapacity(markdownFiles.count)
        var grouped: [String: [URL]] = [:]
        grouped.reserveCapacity(markdownFiles.count)

        for url in markdownFiles {
            let normalized = url.standardizedFileURL
            standardized.append(normalized)
            grouped[normalized.deletingPathExtension().lastPathComponent, default: []].append(normalized)
        }

        self.markdownFiles = standardized
        self.byBasename = grouped
    }

    static let empty = WorkspaceLinkCandidateIndex(markdownFiles: [])
}

private struct GlobalFileIndexSnapshot {
    let quickOpenEntries: [NoteTreePresentation.QuickOpenEntry]
    let linkCandidates: WorkspaceLinkCandidateIndex
}

/// Session-only memoization of raw outgoing Markdown links. The file itself
/// remains authoritative: every lookup validates the existing POSIX stamp and
/// target-specific backlink resolution is still recomputed by WorkspaceBacklinks.
final class WorkspaceBacklinkParseCache: @unchecked Sendable {
    struct Lookup {
        let stamp: WorkspaceFileStamp
        let occurrences: [MarkdownLinkOccurrence]
        let hit: Bool

        var links: [MindMapLink] { occurrences.map(\.link) }
    }

    private final class Node {
        let key: String
        weak var previous: Node?
        var next: Node?

        init(key: String) {
            self.key = key
        }
    }

    private struct Entry {
        let stamp: WorkspaceFileStamp
        let occurrences: [MarkdownLinkOccurrence]
        let node: Node
    }

    private let lock = NSLock()
    private let capacity: Int
    private var entries: [String: Entry] = [:]
    private var leastRecent: Node?
    private var mostRecent: Node?

    init(capacity: Int = 1_024) {
        self.capacity = max(1, capacity)
    }

    private func unlink(_ node: Node) {
        let previous = node.previous
        let next = node.next
        previous?.next = next
        next?.previous = previous
        if leastRecent === node { leastRecent = next }
        if mostRecent === node { mostRecent = previous }
        node.previous = nil
        node.next = nil
    }

    private func markMostRecent(_ node: Node) {
        guard mostRecent !== node else { return }
        unlink(node)
        node.previous = mostRecent
        mostRecent?.next = node
        mostRecent = node
        if leastRecent == nil { leastRecent = node }
    }

    private func removeEntry(forKey key: String) {
        guard let removed = entries.removeValue(forKey: key) else { return }
        unlink(removed.node)
    }

    private func insertEntry(
        key: String,
        stamp: WorkspaceFileStamp,
        occurrences: [MarkdownLinkOccurrence]
    ) {
        if entries[key] == nil, entries.count >= capacity, let victim = leastRecent {
            removeEntry(forKey: victim.key)
        }
        if let existing = entries[key] {
            unlink(existing.node)
        }
        let node = Node(key: key)
        entries[key] = Entry(stamp: stamp, occurrences: occurrences, node: node)
        markMostRecent(node)
    }

    func lookup(_ source: URL) -> Lookup? {
        let url = source.standardizedFileURL
        let key = url.path
        guard let stamp = WorkspaceFiles.fileStamp(url) else { return nil }

        lock.lock()
        if let cached = entries[key] {
            if cached.stamp == stamp {
                markMostRecent(cached.node)
                let occurrences = cached.occurrences
                lock.unlock()
                return Lookup(stamp: stamp, occurrences: occurrences, hit: true)
            }
            removeEntry(forKey: key)
        }
        lock.unlock()

        guard let content = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let occurrences = MindMapOutline.linkOccurrences(in: content, includeContext: true)

        // If another editor changed the file while it was being read, use this
        // parse for the current scan but do not memoize it under a stale stamp.
        guard WorkspaceFiles.fileStamp(url) == stamp else {
            return Lookup(stamp: stamp, occurrences: occurrences, hit: false)
        }

        lock.lock()
        insertEntry(key: key, stamp: stamp, occurrences: occurrences)
        lock.unlock()
        return Lookup(stamp: stamp, occurrences: occurrences, hit: false)
    }

    func removeAll() {
        lock.lock()
        entries.removeAll(keepingCapacity: true)
        leastRecent = nil
        mostRecent = nil
        lock.unlock()
    }

    var entryCount: Int {
        lock.lock()
        let count = entries.count
        lock.unlock()
        return count
    }
}

enum WorkspaceBacklinks {
    static func markdownFiles(_ items: [NoteItem]) -> [URL] {
        var result: [URL] = []
        func collect(_ nodes: [NoteItem]) {
            for item in nodes {
                if let children = item.children {
                    collect(children)
                } else if item.isMarkdown {
                    result.append(item.url.standardizedFileURL)
                }
            }
        }
        collect(items)
        return result
    }

    static func scan(
        target: URL,
        root: URL,
        files: [NoteItem],
        candidateIndex suppliedCandidateIndex: WorkspaceLinkCandidateIndex? = nil,
        parseCache: WorkspaceBacklinkParseCache? = nil
    ) -> BacklinkScanResult {
        let target = target.standardizedFileURL
        guard WorkspaceFiles.contains(target, in: root),
              FileManager.default.fileExists(atPath: target.path) else {
            return .init(
                backlinks: [],
                skippedDatalessFiles: 0,
                skippedUnavailableFiles: 0
            )
        }

        let candidateIndex = suppliedCandidateIndex
            ?? WorkspaceLinkCandidateIndex(markdownFiles: markdownFiles(files))
        let candidates = candidateIndex.markdownFiles
        let candidateBasenames = candidateIndex.byBasename
        var result: [NoteBacklink] = []
        var skippedDatalessFiles = 0
        var skippedUnavailableFiles = 0

        for source in candidates where source != target {
            if WorkspaceFiles.isDataless(source) {
                skippedDatalessFiles += 1
                continue
            }
            let sourceStamp: WorkspaceFileStamp
            let occurrences: [MarkdownLinkOccurrence]
            if let parseCache {
                guard let cached = parseCache.lookup(source) else {
                    skippedUnavailableFiles += 1
                    continue
                }
                sourceStamp = cached.stamp
                occurrences = cached.occurrences
            } else {
                guard let stamp = WorkspaceFiles.fileStamp(source),
                      let content = try? String(contentsOf: source, encoding: .utf8)
                else {
                    skippedUnavailableFiles += 1
                    continue
                }
                let parsed = MindMapOutline.linkOccurrences(in: content, includeContext: true)
                guard WorkspaceFiles.fileStamp(source) == stamp else {
                    skippedUnavailableFiles += 1
                    continue
                }
                sourceStamp = stamp
                occurrences = parsed
            }

            var lineCounts: [Int: Int] = [:]
            var lineContexts: [Int: String] = [:]
            for occurrence in occurrences where WorkspaceFiles.linkedTargetMatches(
                occurrence.link.target,
                from: source,
                target: target,
                in: root,
                candidateBasenames: candidateBasenames
            ) {
                lineCounts[occurrence.lineIndex, default: 0] += 1
                if lineContexts[occurrence.lineIndex] == nil {
                    lineContexts[occurrence.lineIndex] = occurrence.context
                }
            }
            guard !lineCounts.isEmpty else { continue }
            let locations = lineCounts.keys.sorted().map {
                NoteBacklinkLocation(
                    lineIndex: $0,
                    count: lineCounts[$0] ?? 0,
                    context: lineContexts[$0] ?? ""
                )
            }
            result.append(.init(source: source, sourceStamp: sourceStamp, locations: locations))
        }

        let backlinks = result.sorted {
            if $0.count != $1.count { return $0.count > $1.count }
            return $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
        return .init(
            backlinks: backlinks,
            skippedDatalessFiles: skippedDatalessFiles,
            skippedUnavailableFiles: skippedUnavailableFiles
        )
    }

    static func find(target: URL, root: URL, files: [NoteItem]) -> [NoteBacklink] {
        scan(target: target, root: root, files: files).backlinks
    }
}

struct MarkdownAnchorRequest: Equatable {
    let note: URL
    let fragment: String
    let sectionID: Int?
    let sequence: UInt64
}

@MainActor
final class NotesModel: ObservableObject {
    private static let workspaceLogger = Logger(
        subsystem: "com.moretea.pks.notes",
        category: "NotesModel"
    )
    @Published private(set) var root: URL?
    @Published private(set) var registeredVaults: [RegisteredVault] = []
    @Published private(set) var files: [NoteItem] = []
    @Published private(set) var loadingFiles = false
    @Published private(set) var globalQuickOpenEntries: [NoteTreePresentation.QuickOpenEntry] = []
    /// Compatibility/debug view only. The complete vault no longer retains a
    /// second NoteItem array beside globalQuickOpenEntries.
    var globalFiles: [NoteItem] { globalQuickOpenEntries.map(\.item) }
    @Published private(set) var indexingFiles = false
    @Published private(set) var globalFileIndexReady = false
    @Published private(set) var loadingNote = false
    @Published private(set) var selected: URL?
    @Published private(set) var anonymousDraftID: UUID?
    @Published private(set) var anonymousDraftTitleOverride: String?
    @Published private(set) var lastPromotedAnonymousDraftID: UUID?
    @Published private(set) var savedDrafts: [AnonymousDraftSummary] = []
    @Published private(set) var previewPDF: URL?
    @Published private(set) var previewImage: URL?
    @Published private(set) var previewPDFPage: Int?
    @Published private(set) var previewPDFAnchor: PDFSourceAnchor?
    @Published private(set) var previewPDFNavigationSequence: UInt64 = 0
    @Published private(set) var previewPDFReloadSequence: UInt64 = 0
    @Published var draft: String = "" {
        didSet {
            draftRevision &+= 1
            bodyRevision &+= 1
            scheduleAutoSave()
        }
    }
    @Published private(set) var autoSavePending = false
    /// UI-only ownership marker for the one async file-operation path.
    /// Filesystem state remains authoritative; this prevents overlapping
    /// rename/move/copy mutations while hydration/link preparation is awaiting.
    @Published private(set) var fileOperationInProgress: URL?
    @Published private(set) var baseline: String = ""
    @Published private(set) var externalTitle: String?
    @Published private(set) var externalBody: String? {
        didSet { bodyRevision &+= 1 }
    }
    @Published private(set) var previewSource: SearchHit?
    @Published private(set) var transientExternalURL: URL?
    @Published private(set) var activeMatch: SearchHit?
    @Published private(set) var matchJumpSequence = 0
    @Published private(set) var matchedQuery = ""
    @Published private(set) var markdownAnchorRequest: MarkdownAnchorRequest?
    @Published var query = "" {
        didSet {
            guard query != oldValue else { return }
            searchTask?.cancel()
            searchTask = nil
            hits = []
            searching = false
            searchFailed = false
            searchStatus = ""
        }
    }
    @Published private(set) var hits: [SearchHit] = []
    @Published private(set) var searching = false
    @Published var message: String?
    @Published private(set) var searchStatus = ""
    @Published private(set) var searchFailed = false
    @Published private(set) var backlinks: [NoteBacklink] = []
    @Published private(set) var loadingBacklinks = false
    @Published private(set) var backlinkSkippedCloudFiles = 0
    @Published private(set) var relatedHits: [SearchHit] = []
    @Published private(set) var loadingRelated = false
    @Published private(set) var recentNotes: [URL] = []
    @Published private(set) var favoriteNotes: [URL] = []
    @Published private(set) var relatedError: String?

    let navigationHistory = DocumentNavigationHistory()
    var navigationVisits: [DocumentNavigationHistory.Visit] { navigationHistory.visits }
    var navigationIndex: Int { navigationHistory.index }
    var canNavigateBack: Bool { navigationHistory.canGoBack }
    var canNavigateForward: Bool { navigationHistory.canGoForward }
    var backDestinationName: String? { navigationHistory.backName }
    var forwardDestinationName: String? { navigationHistory.forwardName }

    func navigateBack(navigationDecision: UnsavedNoteDecision? = nil) {
        guard canNavigateBack else { return }
        navigateHistory(to: navigationIndex - 1, decision: navigationDecision)
    }

    func navigateForward(navigationDecision: UnsavedNoteDecision? = nil) {
        guard canNavigateForward else { return }
        navigateHistory(to: navigationIndex + 1, decision: navigationDecision)
    }

    private func navigateHistory(to index: Int, decision: UnsavedNoteDecision?) {
        guard !loadingNote, navigationVisits.indices.contains(index) else { return }
        let visit = navigationVisits[index]
        openFile(visit.url, navigationDecision: decision, pdfPage: visit.page,
                 pdfAnchor: visit.anchor, historyIndex: index)
    }

    /// Called only after the canonical document load has succeeded. Failed or
    /// cancelled navigation leaves both the cursor and forward branch intact.
    private func recordNavigation(_ url: URL, page: Int? = nil,
                                  anchor: PDFSourceAnchor? = nil, historyIndex: Int? = nil) {
        navigationHistory.record(.init(url: url, page: page, anchor: anchor), restoring: historyIndex)
    }

    // Lightweight render identities. They change with content mutations but never
    // become content authorities; views can invalidate derived work in O(1).
    private(set) var draftRevision: UInt64 = 0
    private(set) var bodyRevision: UInt64 = 0

    private struct CachedNote: Sendable {
        let content: String
        let stamp: WorkspaceFileStamp
    }

    private var savedFileStamp: WorkspaceFileStamp?
    private let anonymousDraftStore: AnonymousDraftStore
    private let vaultRegistry: VaultRegistry
    private static let activeAnonymousDraftDefaultsKey = "LeafspanActiveAnonymousDraftID"
    private static let anonymousDraftFoldersDefaultsKey = "LeafspanAnonymousDraftFolders"
    private static let anonymousDraftWorkspacesDefaultsKey = "LeafspanAnonymousDraftWorkspaces"
    private var anonymousDraftFolder: URL?
    private var autoSaveTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private var previewTask: Task<Void, Never>?
    private var noteLoadTask: Task<Void, Never>?
    @Published private(set) var requestedNote: URL?
    private var loadIdentity: UUID?
    private var pendingMatch: SearchHit?
    private var noteCache: [String: CachedNote] = [:]
    private var noteCacheOrder: [String] = []
    private var filePrefetchTask: Task<Void, Never>?
    private var filePrefetchPath: String?
    private var securityScopedFolder: URL?
    private var backlinkTask: Task<Void, Never>?
    private var backlinkParseCache = WorkspaceBacklinkParseCache()
    private var cloudBacklinkCursor = 0
    private var relatedTask: Task<Void, Never>?
    private let libraryProvider: any LibrarySearchProviding
    private let librarySourceRegistry: EmbeddedPKSLibrarySourceRegistry
    private let workspaceTreeLoader: @Sendable (URL, Bool) -> [NoteItem]
    private var transientExternalOpenTask: Task<Void, Never>?
    private var libraryWorkspaceOpenTask: Task<Void, Never>?
    private var libraryWorkspaceOpenToken: UUID?
    private var securityScopedExternalResource: URL?
    private var fileRefreshTask: Task<Void, Never>?
    private var folderLoadTask: Task<Void, Never>?
    private var pendingFolderPaths: Set<String> = []
    private var pendingFolderQueue: [String] = []
    private var preferredFolderPath: String?
    private var loadedFolderPaths: Set<String> = []
    private var mutationRefreshTask: Task<Void, Never>?
    private var pendingMutationParentPaths: Set<String> = []
    private var mutationRefreshGeneration: UInt64 = 0
    private var globalFileScanTask: Task<GlobalFileIndexSnapshot, Never>?
    private var globalFileScanGeneration: UInt64 = 0
    private var globalFileIndexGeneration: UInt64 = 0
    private var globalLinkCandidates = WorkspaceLinkCandidateIndex.empty
    private var knowledgeLinkTask: Task<Void, Never>?
    private var markdownAnchorSequence: UInt64 = 0
    private var fileRefreshGeneration: UInt64 = 0
    private var workspaceMonitor: WorkspaceChangeMonitor?
    var isWorkspaceMonitoringActive: Bool { workspaceMonitor != nil }
    private var externalRefreshTask: Task<Void, Never>?
    private var externalNoteTask: Task<Void, Never>?
    private var pendingExternalPaths: Set<String> = []

    var isAnonymousDraft: Bool { anonymousDraftID != nil }
    var anonymousDraftSuggestedFolder: URL? { anonymousDraftFolder }
    var hasAnonymousDraftContent: Bool { isAnonymousDraft && AnonymousDraftStore.hasContent(draft) }
    var hasActiveMarkdownDocument: Bool { selected != nil || isAnonymousDraft }
    var isTransientExternalDocument: Bool { transientExternalURL != nil }

    var documentIdentity: String {
        transientExternalURL?.path
            ?? selected?.path
            ?? previewImage?.standardizedFileURL.path
            ?? anonymousDraftID.map { "draft:" + $0.uuidString }
            ?? previewSource?.documentId
            ?? ""
    }
    var displayTitle: String {
        if isAnonymousDraft {
            return anonymousDraftTitleOverride ?? "Untitled"
        }
        return externalTitle ?? previewImage?.lastPathComponent ?? previewPDF?.lastPathComponent
            ?? selected?.deletingPathExtension().lastPathComponent ?? previewSource?.title ?? "Leafspan"
    }
    var isDirty: Bool { (selected != nil || isAnonymousDraft) && draft != baseline }
    var title: String {
        externalTitle ?? previewImage?.lastPathComponent ?? previewPDF?.lastPathComponent
            ?? selected?.lastPathComponent
            ?? (isAnonymousDraft
                ? (anonymousDraftTitleOverride ?? "Untitled")
                : "Select a note")
    }
    var body: String { externalBody ?? draft }
    var openingNoteName: String? {
        guard loadingNote, let requestedNote else { return nil }
        return requestedNote.deletingPathExtension().lastPathComponent
    }
    var groupedHits: [SearchResultGroup] { SearchResultGroup.group(hits) }
    var selectedIsFavorite: Bool {
        guard let selected else { return false }
        return favoriteNotes.contains(selected.standardizedFileURL)
    }

    func toggleFavorite(_ note: URL? = nil) {
        guard let root, let target = (note ?? selected)?.standardizedFileURL,
              WorkspaceFiles.contains(target, in: root) else { return }
        favoriteNotes = NoteNavigationStore.toggleFavorite(target, in: root)
    }

    private func reloadNavigationPreferences() {
        guard let root else {
            recentNotes = []
            favoriteNotes = []
            return
        }
        recentNotes = NoteNavigationStore.recent(in: root)
        favoriteNotes = NoteNavigationStore.favorites(in: root)
    }

    /// Named notes retain the single-file writer. Anonymous drafts use a plain
    /// Markdown scratch file outside the workspace until the first explicit Save.
    private func scheduleAutoSave() {
        autoSaveTask?.cancel()
        guard !loadingNote, selected != nil || isAnonymousDraft, draft != baseline else {
            autoSavePending = false
            return
        }
        autoSavePending = true
        let revision = draftRevision
        let note = selected
        let draftID = anonymousDraftID
        autoSaveTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(450)) }
            catch { return }
            guard !Task.isCancelled, let self,
                  self.selected == note, self.anonymousDraftID == draftID,
                  self.draftRevision == revision, self.draft != self.baseline else { return }
            if draftID != nil {
                _ = self.persistAnonymousDraft()
            } else {
                self.save()
            }
        }
    }

    init(
        libraryProvider: any LibrarySearchProviding = EmbeddedPKSSearchProvider(),
        librarySourceRegistry: EmbeddedPKSLibrarySourceRegistry = EmbeddedPKSLibrarySourceRegistry(),
        anonymousDraftStore: AnonymousDraftStore = AnonymousDraftStore(),
        vaultRegistry: VaultRegistry = VaultRegistry(),
        workspaceTreeLoader: @escaping @Sendable (URL, Bool) -> [NoteItem] = {
            WorkspaceFiles.tree(in: $0, recursive: $1)
        }
    ) {
        self.libraryProvider = libraryProvider
        self.librarySourceRegistry = librarySourceRegistry
        self.anonymousDraftStore = anonymousDraftStore
        self.workspaceTreeLoader = workspaceTreeLoader
        self.vaultRegistry = vaultRegistry
        self.registeredVaults = vaultRegistry.all()
        self.savedDrafts = anonymousDraftStore.summaries()
        let preferences = UserDefaults.standard
        if let bookmark = preferences.data(forKey: "PKSNotesWorkspaceBookmark") {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: bookmark,
                                  options: [.withSecurityScope],
                                  relativeTo: nil,
                                  bookmarkDataIsStale: &stale), !stale {
                if url.startAccessingSecurityScopedResource() { securityScopedFolder = url }
                openWorkspace(url)
                return
            }
        }
        if let configured = preferences.string(forKey: "PKSNotesWorkspace") {
            if configured.contains("/Mobile Documents/") {
                message = AppLanguage.current.text("Select the existing iCloud folder once to grant macOS access.")
            } else {
                let url = URL(fileURLWithPath: configured, isDirectory: true)
                if FileManager.default.fileExists(atPath: url.path) { openWorkspace(url) }
            }
        } else {
            message = AppLanguage.current.text("Choose your existing Markdown folder once. No account is required.")
        }
    }

    func chooseWorkspace() {
        cancelPendingLibraryWorkspaceOpen()
        let panel = NSOpenPanel()
        panel.message = AppLanguage.current.text("Choose the existing Markdown directory (no import or duplication)")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = (root ?? WorkspaceFiles.defaultVault()).deletingLastPathComponent()
        guard panel.runModal() == .OK, let url = panel.url else { return }

        // Keep the old scope and bookmark until the user accepts the navigation.
        let acquiredScope = url.startAccessingSecurityScopedResource()
        guard openWorkspace(url) else {
            if acquiredScope { url.stopAccessingSecurityScopedResource() }
            return
        }
        if let previous = securityScopedFolder { previous.stopAccessingSecurityScopedResource() }
        securityScopedFolder = acquiredScope ? url : nil
        let activeRoot = root ?? url
        if let bookmark = securityScopedBookmark(for: url) {
            UserDefaults.standard.set(bookmark, forKey: "PKSNotesWorkspaceBookmark")
            registerVault(activeRoot, bookmarkData: bookmark)
        } else {
            // An old bookmark must never silently reopen a different workspace.
            UserDefaults.standard.removeObject(forKey: "PKSNotesWorkspaceBookmark")
            message = AppLanguage.current.text("Folder opened, but macOS could not save permanent access. Choose it again next launch.")
        }
    }

    /// Register the already-open workspace on first app appearance after an upgrade.
    /// No test-only model construction or direct path assignment grants a new bookmark.
    func registerActiveWorkspaceIfNeeded() {
        guard let root else { return }
        let grantURL = securityScopedFolder ?? root
        guard let bookmark = securityScopedBookmark(for: grantURL) else { return }
        UserDefaults.standard.set(bookmark, forKey: "PKSNotesWorkspaceBookmark")
        registerVault(root, bookmarkData: bookmark)
    }

    @discardableResult
    func openRegisteredVault(_ vault: RegisteredVault) -> Bool {
        cancelPendingLibraryWorkspaceOpen()
        var stale = false
        guard let url = try? URL(
            resolvingBookmarkData: vault.bookmarkData,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        ) else {
            message = AppLanguage.current.text("This Workspace is no longer available. Choose it again.")
            return false
        }
        let resolved = url.standardizedFileURL.resolvingSymlinksInPath()
        let acquiredScope = url.startAccessingSecurityScopedResource()
        let refreshedBookmark = securityScopedBookmark(for: url)
        guard !stale || refreshedBookmark != nil else {
            if acquiredScope { url.stopAccessingSecurityScopedResource() }
            message = AppLanguage.current.text("Folder opened, but macOS could not save permanent access. Choose it again next launch.")
            return false
        }
        let bookmark = refreshedBookmark ?? vault.bookmarkData
        if root == resolved {
            if acquiredScope {
                if let previous = securityScopedFolder { previous.stopAccessingSecurityScopedResource() }
                securityScopedFolder = url
            }
            UserDefaults.standard.set(bookmark, forKey: "PKSNotesWorkspaceBookmark")
            if vault.path != resolved.path { vaultRegistry.remove(path: vault.path) }
            registerVault(resolved, bookmarkData: bookmark)
            return true
        }

        guard openWorkspace(url) else {
            if acquiredScope { url.stopAccessingSecurityScopedResource() }
            return false
        }
        if let previous = securityScopedFolder { previous.stopAccessingSecurityScopedResource() }
        securityScopedFolder = acquiredScope ? url : nil
        UserDefaults.standard.set(bookmark, forKey: "PKSNotesWorkspaceBookmark")
        if vault.path != resolved.path { vaultRegistry.remove(path: vault.path) }
        registerVault(resolved, bookmarkData: bookmark)
        return true
    }

    func forgetRegisteredVault(_ vault: RegisteredVault) {
        guard root?.standardizedFileURL.resolvingSymlinksInPath().path != vault.path else {
            message = AppLanguage.current.text("Switch to another directory before removing the current one.")
            return
        }
        vaultRegistry.remove(path: vault.path)
        registeredVaults = vaultRegistry.all()
    }

    private func registerVault(_ url: URL, bookmarkData: Data) {
        vaultRegistry.register(url: url, bookmarkData: bookmarkData)
        registeredVaults = vaultRegistry.all()
    }

    private func securityScopedBookmark(for url: URL) -> Data? {
        try? url.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
    }

    private func replaceTransientExternalAccess(with resource: URL?) {
        // Every successful startAccessing call owns one matching stop. Even when
        // two files share the same granted folder, replace the old access count
        // with the newly acquired one instead of leaking a nested scope.
        securityScopedExternalResource?.stopAccessingSecurityScopedResource()
        securityScopedExternalResource = resource
    }

    private func clearTransientExternalPresentation() {
        transientExternalOpenTask?.cancel()
        transientExternalOpenTask = nil
        replaceTransientExternalAccess(with: nil)
        transientExternalURL = nil
        externalTitle = nil
        externalBody = nil
        previewSource = nil
        activeMatch = nil
        matchedQuery = ""
    }

    private func cancelPendingLibraryWorkspaceOpen() {
        libraryWorkspaceOpenToken = nil
        libraryWorkspaceOpenTask?.cancel()
        libraryWorkspaceOpenTask = nil
    }

    private func finishLibraryWorkspaceOpen(_ token: UUID) {
        guard libraryWorkspaceOpenToken == token else { return }
        libraryWorkspaceOpenToken = nil
        libraryWorkspaceOpenTask = nil
    }

    /// Search results from an explicitly granted library source join the normal
    /// Workspace/document route. Files outside every granted source retain the
    /// existing session-only preview behavior.
    private func openLibrarySearchResult(_ file: URL, source hit: SearchHit) {
        cancelPendingLibraryWorkspaceOpen()
        let token = UUID()
        libraryWorkspaceOpenToken = token
        libraryWorkspaceOpenTask = Task { [weak self] in
            guard let self else { return }
            let match = await self.librarySourceRegistry.source(containing: file)
            guard !Task.isCancelled, self.libraryWorkspaceOpenToken == token else { return }

            guard let match else {
                self.finishLibraryWorkspaceOpen(token)
                self.openTransientFile(file, source: hit)
                return
            }

            var info = Darwin.stat()
            guard file.path.withCString({ Darwin.lstat($0, &info) }) == 0,
                  (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG) else {
                self.finishLibraryWorkspaceOpen(token)
                self.message = AppLanguage.current.text("The original file is no longer available.")
                return
            }

            guard WorkspaceFiles.opensInsideLeafspan(file) else {
                self.finishLibraryWorkspaceOpen(token)
                self.openTransientFile(file, source: hit)
                return
            }

            let vault = RegisteredVault(
                path: match.root.path,
                name: match.source.name,
                bookmarkData: match.source.bookmark,
                lastOpenedAt: Date()
            )
            self.finishLibraryWorkspaceOpen(token)
            guard self.openRegisteredVault(vault) else { return }

            self.openFile(file)
            if ["md", "markdown"].contains(file.pathExtension.lowercased()),
               self.requestedNote == file {
                self.pendingMatch = hit
            }
        }
    }

    private func acquireTransientExternalAccess(for file: URL) async -> URL? {
        if file.startAccessingSecurityScopedResource() {
            return file
        }
        guard let match = await librarySourceRegistry.source(containing: file) else {
            return nil
        }
        return match.root.startAccessingSecurityScopedResource() ? match.root : nil
    }

    @discardableResult
    func openWorkspace(_ url: URL, navigationDecision: UnsavedNoteDecision? = nil) -> Bool {
        cancelPendingLibraryWorkspaceOpen()
        guard let resolved = WorkspaceFiles.canonicalDirectoryURL(url) else {
            message = AppLanguage.current.text("Choose an existing Markdown folder."); return false
        }
        if root == resolved { return true }
        guard confirmLeavingNote(decision: navigationDecision) else { return false }

        clearTransientExternalPresentation()
        previewTask?.cancel()
        cancelNoteLoad()
        cancelFilePrefetch()
        backlinkTask?.cancel()
        // A detached scan may still finish after cancellation. Swapping the
        // cache object isolates any late writes to the old workspace instance.
        backlinkParseCache = WorkspaceBacklinkParseCache()
        // Stop observing the old workspace before publishing the new one.
        workspaceMonitor = nil
        externalRefreshTask?.cancel()
        externalNoteTask?.cancel()
        pendingExternalPaths.removeAll()
        navigationHistory.reset()
        root = resolved
        workspaceMonitor = WorkspaceChangeMonitor(root: resolved) { [weak self] paths, requiresFullRescan in
            Task { @MainActor [weak self] in
                self?.noteExternalPaths(paths, in: resolved, requiresFullRescan: requiresFullRescan)
            }
        }
        if workspaceMonitor == nil {
            Self.workspaceLogger.error("Workspace file monitoring is unavailable.")
        } else {
            Self.workspaceLogger.info("Workspace file monitoring is active.")
        }
        query = ""
        message = nil
        UserDefaults.standard.set(resolved.path, forKey: "PKSNotesWorkspace")
        reloadNavigationPreferences()
        files = []
        backlinks = []
        loadingBacklinks = false
        relatedHits = []
        relatedTask?.cancel()
        loadingRelated = false
        relatedError = nil
        refresh()
        selected = nil
        previewPDF = nil
        previewImage = nil
        previewPDFPage = nil
        previewPDFAnchor = nil
        markdownAnchorRequest = nil
        externalTitle = nil
        externalBody = nil
        previewSource = nil
        activeMatch = nil
        draft = ""
        baseline = ""
        if !restoreActiveAnonymousDraftIfPresent() {
            restoreLastOpenedNote(in: resolved)
        }
        return true
    }

    /// Reopen only a previously selected Markdown file inside this exact workspace.
    /// The original file remains authoritative and reading still happens off-main.
    private func restoreLastOpenedNote(in root: URL) {
        let defaults = UserDefaults.standard
        let legacyKey = "PKSNotesLastOpenedMarkdown"
        let url: URL
        if let saved = NoteNavigationStore.lastOpened(in: root, defaults: defaults) {
            url = saved
        } else if let legacyPath = defaults.string(forKey: legacyKey) {
            let legacyURL = URL(fileURLWithPath: legacyPath).standardizedFileURL
            guard WorkspaceFiles.contains(legacyURL, in: root),
                  NoteNavigationStore.relativePath(legacyURL, in: root) != nil else { return }
            url = legacyURL
            NoteNavigationStore.recordLastOpened(url, in: root, defaults: defaults)
        } else {
            return
        }

        guard ["md", "markdown"].contains(url.pathExtension.lowercased()) else {
            NoteNavigationStore.clearLastOpened(in: root, defaults: defaults)
            if defaults.string(forKey: legacyKey) == url.path {
                defaults.removeObject(forKey: legacyKey)
            }
            return
        }

        var info = Darwin.stat()
        let status = url.path.withCString { Darwin.lstat($0, &info) }
        guard status == 0 else {
            if errno == ENOENT || errno == ENOTDIR {
                NoteNavigationStore.clearLastOpened(in: root, defaults: defaults)
                if defaults.string(forKey: legacyKey) == url.path {
                    defaults.removeObject(forKey: legacyKey)
                }
                message = AppLanguage.current.text("Last opened note is no longer available. Choose another note.")
            } else {
                // Preserve the per-Vault path for retry when metadata access failed.
                openNote(url, reportFailure: true)
            }
            return
        }
        guard (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG) else {
            NoteNavigationStore.clearLastOpened(in: root, defaults: defaults)
            if defaults.string(forKey: legacyKey) == url.path {
                defaults.removeObject(forKey: legacyKey)
            }
            message = AppLanguage.current.text("Last opened note is no longer available. Choose another note.")
            return
        }
        openNote(url, reportFailure: false)
    }

    private func invalidateGlobalFileIndex() {
        searchTask?.cancel()
        searchTask = nil
        hits = []
        searching = false
        searchFailed = false
        searchStatus = ""
        globalFileScanTask?.cancel()
        globalFileScanTask = nil
        globalFileIndexGeneration &+= 1
        globalFileIndexReady = false
        globalQuickOpenEntries = []
        globalLinkCandidates = .empty
        indexingFiles = false
    }

    func refresh() {
        guard let root else { return }
        fileRefreshTask?.cancel()
        folderLoadTask?.cancel()
        mutationRefreshTask?.cancel()
        folderLoadTask = nil
        mutationRefreshTask = nil
        mutationRefreshGeneration &+= 1
        pendingFolderPaths.removeAll()
        pendingFolderQueue.removeAll(keepingCapacity: true)
        pendingMutationParentPaths.removeAll()
        preferredFolderPath = nil
        loadedFolderPaths.removeAll()
        invalidateGlobalFileIndex()

        fileRefreshGeneration &+= 1
        let generation = fileRefreshGeneration
        loadingFiles = true

        // The sidebar only needs the current directory. Descendants are loaded
        // after disclosure, so a collapsed vault never pays recursive I/O.
        let treeLoader = workspaceTreeLoader
        fileRefreshTask = Task.detached(priority: .userInitiated) { [weak self] in
            let shallow = treeLoader(root, false)
            guard !Task.isCancelled else { return }
            await self?.publishFiles(shallow, root: root, generation: generation)
        }
    }

    private func publishFiles(_ scanned: [NoteItem], root: URL, generation: UInt64) {
        guard self.root == root, fileRefreshGeneration == generation else { return }
        files = scanned
        loadingFiles = false
        fileRefreshTask = nil
        reloadNavigationPreferences()
        startPendingFolderLoad()
    }

    /// FSEvents is an invalidation hint, never an alternate file inventory.
    /// Coalesce bursts and refresh only materialized directories. A changed open
    /// note is reloaded only if the user has no unsaved edits.
    func noteExternalPaths(
        _ paths: [String], in observedRoot: URL, requiresFullRescan: Bool = false
    ) {
        guard let root, root == observedRoot else { return }
        Self.workspaceLogger.info(
            "Received external workspace batch: paths=\(paths.count, privacy: .public), fullRescan=\(requiresFullRescan, privacy: .public)"
        )
        let base = root.standardizedFileURL.resolvingSymlinksInPath().path
        var pathsToRefresh = paths
        if requiresFullRescan {
            // FSEvents explicitly reports when its event history is incomplete.
            // Re-read the root and every directory already materialized in the UI;
            // collapsed descendants remain lazy and will be scanned when expanded.
            pathsToRefresh.append(base)
            pathsToRefresh.append(contentsOf: loadedFolderPaths)
            if let previewPDF {
                pathsToRefresh.append(previewPDF.path)
            }
        }
        let normalizedPaths = pathsToRefresh.compactMap {
            WorkspaceFiles.observedPath($0, in: root)
        }
        pendingExternalPaths.formUnion(normalizedPaths)
        guard !pendingExternalPaths.isEmpty else { return }
        externalRefreshTask?.cancel()
        externalRefreshTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(280))
            guard !Task.isCancelled, let self, self.root == observedRoot else { return }
            let changed = self.pendingExternalPaths
            self.pendingExternalPaths.removeAll()
            self.externalRefreshTask = nil
            self.followExternallyRenamedCleanNote()
            self.discardMissingLoadedSubtrees()
            self.reloadNavigationPreferences()
            Self.workspaceLogger.info("Reconciled Recent/Favorites after external workspace batch.")
            if let previewPDF = self.previewPDF?.standardizedFileURL.resolvingSymlinksInPath(),
               changed.contains(where: {
                   URL(fileURLWithPath: $0).standardizedFileURL.resolvingSymlinksInPath() == previewPDF
               }) {
                self.reloadPreviewPDF()
            }
            var parents: Set<URL> = []
            for path in changed {
                let url = URL(fileURLWithPath: path).standardizedFileURL
                parents.insert(url.deletingLastPathComponent())
                // Directory events may include only their own path.
                parents.insert(url)
            }
            self.scheduleFilesystemMutationRefresh(parentFolders: Array(parents))
            self.refreshExternallyChangedNote()
        }
    }

    private func followExternallyRenamedCleanNote() {
        guard let root, let oldNote = selected, !loadingNote, !isDirty,
              ["md", "markdown"].contains(oldNote.pathExtension.lowercased()),
              let savedStamp = savedFileStamp, WorkspaceFiles.fileStamp(oldNote) == nil
        else { return }
        let matches = (try? FileManager.default.contentsOfDirectory(
            at: oldNote.deletingLastPathComponent(), includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ))?.filter { url in
            guard ["md", "markdown"].contains(url.pathExtension.lowercased()),
                  let stamp = WorkspaceFiles.fileStamp(url) else { return false }
            return stamp.device == savedStamp.device && stamp.inode == savedStamp.inode
        } ?? []
        guard matches.count == 1, let newNote = matches.first else { return }
        NoteNavigationStore.replacePath(oldNote, with: newNote, in: root)
        reloadNavigationPreferences()
        noteCache.removeValue(forKey: oldNote.path)
        noteCacheOrder.removeAll { $0 == oldNote.path }
        autoSaveTask?.cancel()
        autoSavePending = false
        loadNote(newNote, preservePDFPreview: true)
    }

    private func refreshExternallyChangedNote() {
        guard let root, let selected, !loadingNote else { return }
        let currentStamp = WorkspaceFiles.fileStamp(selected)
        guard currentStamp != savedFileStamp else { return }
        guard currentStamp != nil, WorkspaceFiles.contains(selected, in: root) else {
            message = AppLanguage.current.text("The file changed outside Leafspan. Reopen it before saving to avoid overwriting edits.")
            return
        }
        guard !isDirty else {
            message = AppLanguage.current.text("The file changed outside Leafspan. Reopen it before saving to avoid overwriting edits.")
            return
        }

        let expectedRevision = draftRevision
        externalNoteTask?.cancel()
        externalNoteTask = Task.detached(priority: .utility) { [weak self] in
            guard let loaded = try? await WorkspaceFiles.readUTF8ForOpening(selected),
                  !Task.isCancelled else { return }
            let editorContent = WorkspaceFiles.editorText(loaded.content)
            await self?.applyExternalNote(
                editorContent, stamp: loaded.stamp,
                note: selected, root: root, expectedRevision: expectedRevision
            )
        }
    }

    private func applyExternalNote(
        _ text: String, stamp: WorkspaceFileStamp, note: URL,
        root expectedRoot: URL, expectedRevision: UInt64
    ) {
        guard root == expectedRoot, selected == note, !loadingNote,
              !isDirty, draftRevision == expectedRevision,
              WorkspaceFiles.fileStamp(note) == stamp else { return }
        baseline = text
        draft = text
        savedFileStamp = stamp
        cacheNote(note, content: text, stamp: stamp)
        activeMatch = nil
        externalNoteTask = nil
    }

    /// A local filesystem mutation only invalidates the global derived index and
    /// re-reads parent directories that are currently materialized in the UI.
    /// Directory membership still comes exclusively from a fresh filesystem scan.
    private func scheduleFilesystemMutationRefresh(parentFolders: [URL]) {
        guard let root else { return }
        invalidateGlobalFileIndex()

        let canonicalRoot = root.standardizedFileURL
        let rootPath = canonicalRoot.path
        for parent in parentFolders {
            let normalized = parent.standardizedFileURL.path
            guard normalized == rootPath || normalized.hasPrefix(rootPath + "/") else { continue }
            if normalized == rootPath || loadedFolderPaths.contains(normalized) {
                pendingMutationParentPaths.insert(normalized)
            }
        }
        startPendingMutationRefresh()
    }

    private func discardMissingLoadedSubtrees() {
        let missing = loadedFolderPaths.filter { path in
            let url = URL(fileURLWithPath: path, isDirectory: true)
            guard !WorkspaceFiles.isOpaqueDocumentPackage(url) else { return true }
            var info = Darwin.stat()
            let status = path.withCString { Darwin.lstat($0, &info) }
            return status != 0 || (info.st_mode & mode_t(S_IFMT)) != mode_t(S_IFDIR)
        }
        for path in missing.sorted(by: { $0.count < $1.count }) {
            discardLoadedSubtree(URL(fileURLWithPath: path, isDirectory: true))
        }
    }

    private func discardLoadedSubtree(_ item: URL) {
        let target = item.standardizedFileURL.path
        func outside(_ path: String) -> Bool {
            path != target && !path.hasPrefix(target + "/")
        }
        loadedFolderPaths = Set(loadedFolderPaths.filter(outside))
        pendingFolderPaths = Set(pendingFolderPaths.filter(outside))
        pendingFolderQueue.removeAll { !outside($0) }
        pendingMutationParentPaths = Set(pendingMutationParentPaths.filter(outside))
        if let preferredFolderPath, !outside(preferredFolderPath) {
            self.preferredFolderPath = nil
        }
    }

    private func startPendingMutationRefresh() {
        guard mutationRefreshTask == nil, let root,
              !pendingMutationParentPaths.isEmpty else { return }

        let rootPath = root.standardizedFileURL.path
        let target = pendingMutationParentPaths.min {
            let lhsDepth = $0.split(separator: "/").count
            let rhsDepth = $1.split(separator: "/").count
            if lhsDepth != rhsDepth { return lhsDepth < rhsDepth }
            return $0.localizedStandardCompare($1) == .orderedAscending
        }!
        pendingMutationParentPaths.remove(target)
        let generation = mutationRefreshGeneration

        mutationRefreshTask = Task { [weak self] in
            let scanner = Task.detached(priority: .userInitiated) {
                let folder = URL(fileURLWithPath: target, isDirectory: true).standardizedFileURL
                return (folder, WorkspaceFiles.tree(in: folder, recursive: false))
            }
            let refreshed = await withTaskCancellationHandler {
                await scanner.value
            } onCancel: {
                scanner.cancel()
            }

            guard let self, self.mutationRefreshGeneration == generation else { return }
            self.mutationRefreshTask = nil
            guard !Task.isCancelled, self.root == root else { return }

            if refreshed.0.path == rootPath {
                self.files = WorkspaceFiles.preservingLoadedChildren(
                    refreshed.1,
                    from: self.files
                )
            } else if self.loadedFolderPaths.contains(refreshed.0.path) {
                self.files = WorkspaceFiles.replacingChildren(
                    in: self.files,
                    folder: refreshed.0,
                    with: refreshed.1
                )
            }
            self.startPendingMutationRefresh()
        }
    }

    private func rebuildPendingFolderQueue(rootPath: String) {
        let ranked = pendingFolderPaths.compactMap { path -> (path: String, depth: Int)? in
            guard path.hasPrefix(rootPath + "/"),
                  !loadedFolderPaths.contains(path) else { return nil }
            return (path, path.split(separator: "/").count)
        }
        pendingFolderPaths = Set(ranked.map(\.path))
        // Reverse priority order so popLast() returns shallowest, then lexical.
        // Sorting happens only when the expanded set changes, not after every load.
        pendingFolderQueue = ranked.sorted {
            if $0.depth != $1.depth { return $0.depth > $1.depth }
            return $0.path.localizedStandardCompare($1.path) == .orderedDescending
        }.map(\.path)
    }

    /// Pick the next materializable directory on one preferred deep path.
    /// The existing pending set remains the only queue authority: this is merely
    /// a priority hint that walks the path shallow-to-deep so each child can be
    /// published into an already materialized parent.
    static func preferredPendingFolder(in pending: Set<String>, toward preferredLeaf: String) -> String? {
        var selected: String?
        var selectedDepth = Int.max
        for candidate in pending
        where candidate == preferredLeaf || preferredLeaf.hasPrefix(candidate + "/") {
            let depth = candidate.split(separator: "/").count
            if depth < selectedDepth {
                selected = candidate
                selectedDepth = depth
            }
        }
        return selected
    }

    func loadExpandedFolders(_ paths: Set<String>) {
        guard let root else { return }
        let rootPath = root.standardizedFileURL.path
        let expanded = Set(paths.compactMap { path -> String? in
            let normalized = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL.path
            return normalized.hasPrefix(rootPath + "/") ? normalized : nil
        })

        // A folder collapsed before its queued read starts should consume no I/O.
        // Already-loaded children stay as a presentation cache for cheap reopen.
        pendingFolderPaths.formIntersection(expanded)
        pendingFolderPaths.formUnion(expanded.filter { !loadedFolderPaths.contains($0) })
        rebuildPendingFolderQueue(rootPath: rootPath)
        if let preferredFolderPath, !expanded.contains(preferredFolderPath) {
            self.preferredFolderPath = nil
        }
        startPendingFolderLoad()
    }

    /// Prioritize one already-expanded deep path (for example the active note)
    /// without introducing another tree/index. The scheduler derives each next
    /// ancestor from the same pending set used by normal disclosure loading.
    func prioritizeExpandedPath(_ paths: Set<String>, toward targetFolder: URL) {
        guard let root else { return }
        let rootPath = root.standardizedFileURL.path
        let target = targetFolder.standardizedFileURL.path
        guard target.hasPrefix(rootPath + "/") else { return }

        let expanded = Set(paths.compactMap { path -> String? in
            let normalized = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL.path
            return normalized.hasPrefix(rootPath + "/") ? normalized : nil
        })
        guard expanded.contains(target) else { return }

        pendingFolderPaths.formUnion(expanded.filter { !loadedFolderPaths.contains($0) })
        preferredFolderPath = target
        rebuildPendingFolderQueue(rootPath: rootPath)
        startPendingFolderLoad()
    }

    /// Direct user expansion outranks restored/background disclosure work.
    func loadExpandedFolder(_ folder: URL) {
        guard let root else { return }
        let rootPath = root.standardizedFileURL.path
        let normalized = folder.standardizedFileURL.path
        guard normalized.hasPrefix(rootPath + "/") else { return }

        // Re-expansion is also a lightweight filesystem reconciliation point.
        // FSEvents is an invalidation hint, so a missed event must not leave stale
        // directory rows in a cached, already-loaded subtree.
        if loadedFolderPaths.contains(normalized) {
            discardMissingLoadedSubtrees()
            scheduleFilesystemMutationRefresh(parentFolders: [folder, folder.deletingLastPathComponent()])
            return
        }

        preferredFolderPath = normalized
        if pendingFolderPaths.insert(normalized).inserted {
            // Direct user disclosure is immediately eligible even before the
            // SwiftUI expanded-set callback rebuilds the background queue.
            pendingFolderQueue.append(normalized)
        }
        startPendingFolderLoad()
    }

    private func startPendingFolderLoad() {
        guard folderLoadTask == nil, !loadingFiles, let root,
              !pendingFolderPaths.isEmpty else { return }

        let rootPath = root.standardizedFileURL.path
        var target: String?
        if let preferred = preferredFolderPath,
           preferred.hasPrefix(rootPath + "/"),
           let next = Self.preferredPendingFolder(in: pendingFolderPaths, toward: preferred),
           !loadedFolderPaths.contains(next) {
            pendingFolderPaths.remove(next)
            target = next
            if next == preferred {
                preferredFolderPath = nil
            }
        } else if let preferred = preferredFolderPath,
                  !preferred.hasPrefix(rootPath + "/") || loadedFolderPaths.contains(preferred) {
            preferredFolderPath = nil
        }

        while target == nil, let candidate = pendingFolderQueue.popLast() {
            guard pendingFolderPaths.remove(candidate) != nil,
                  candidate.hasPrefix(rootPath + "/"),
                  !loadedFolderPaths.contains(candidate) else { continue }
            target = candidate
        }

        guard let target else {
            pendingFolderPaths.removeAll()
            pendingFolderQueue.removeAll(keepingCapacity: true)
            preferredFolderPath = nil
            return
        }

        let generation = fileRefreshGeneration
        folderLoadTask = Task { [weak self] in
            let loader = Task.detached(priority: .userInitiated) {
                let folder = URL(fileURLWithPath: target, isDirectory: true).standardizedFileURL
                return (folder, WorkspaceFiles.tree(in: folder, recursive: false))
            }
            let loaded = await withTaskCancellationHandler {
                await loader.value
            } onCancel: {
                loader.cancel()
            }

            guard let self, self.fileRefreshGeneration == generation else { return }
            self.folderLoadTask = nil
            guard !Task.isCancelled, self.root == root else { return }

            // Mark loaded before publishing @Published files so the synchronous
            // SwiftUI receive path cannot enqueue the same folder again.
            self.loadedFolderPaths.insert(loaded.0.path)
            self.files = WorkspaceFiles.replacingChildren(
                in: self.files,
                folder: loaded.0,
                with: loaded.1
            )
            self.startPendingFolderLoad()
        }
    }

    private func ensureGlobalFileIndex() async -> Bool {
        guard let root else { return false }
        if globalFileIndexReady { return true }

        let generation = globalFileIndexGeneration
        let scan: Task<GlobalFileIndexSnapshot, Never>
        if let current = globalFileScanTask, globalFileScanGeneration == generation {
            scan = current
        } else {
            indexingFiles = true
            let task = Task.detached(priority: .utility) {
                var quickOpenEntries: [NoteTreePresentation.QuickOpenEntry] = []
                var markdownFiles: [URL] = []
                var insertionOrder = 0
                let tokenCache = NoteTreePresentation.TransliterationTokenCache(reservingCapacity: 1_024)

                WorkspaceFiles.visitFlatFiles(in: root) { url in
                    let item = NoteItem(url: url, children: nil)
                    quickOpenEntries.append(.init(
                        item: item, insertionOrder: insertionOrder, tokenCache: tokenCache
                    ))
                    insertionOrder += 1
                    if item.isMarkdown {
                        markdownFiles.append(url)
                    }
                }

                guard !Task.isCancelled else {
                    return GlobalFileIndexSnapshot(
                        quickOpenEntries: [],
                        linkCandidates: .empty
                    )
                }

                NoteTreePresentation.sortQuickOpenEntries(&quickOpenEntries)
                return GlobalFileIndexSnapshot(
                    quickOpenEntries: quickOpenEntries,
                    linkCandidates: WorkspaceLinkCandidateIndex(markdownFiles: markdownFiles)
                )
            }
            globalFileScanTask = task
            globalFileScanGeneration = generation
            scan = task
        }

        let snapshot = await scan.value
        guard self.root == root, globalFileIndexGeneration == generation else { return false }
        // Publish readiness before the derived entries so the SwiftUI receive path
        // can swap from shallow/local results to the complete index immediately.
        globalFileIndexReady = true
        globalQuickOpenEntries = snapshot.quickOpenEntries
        globalLinkCandidates = snapshot.linkCandidates
        indexingFiles = false
        if globalFileScanGeneration == generation {
            globalFileScanTask = nil
        }
        return true
    }

    func prepareGlobalFileIndex() {
        guard root != nil, !globalFileIndexReady else { return }
        Task { [weak self] in
            _ = await self?.ensureGlobalFileIndex()
        }
    }

    /// Quick Open keeps a complete-vault snapshot for performance, but iCloud or
    /// external tools can add files without going through this model's mutation path.
    /// Callers use this only as a bounded fallback after a cached query returns no hits.
    func refreshGlobalFileIndex() {
        guard root != nil else { return }
        invalidateGlobalFileIndex()
        prepareGlobalFileIndex()
    }

    enum UnsavedNoteDecision {
        case save, discard, cancel
    }

    /// Shared for quit, note switching, cross-source previews and workspace changes.
    /// Discard only authorizes the destination; the old draft is kept if opening fails.
    func confirmLeavingNote(decision: UnsavedNoteDecision? = nil) -> Bool {
        if isAnonymousDraft {
            if let decision {
                switch decision {
                case .save: return saveAs()
                case .discard:
                    discardAnonymousDraft()
                    return true
                case .cancel:
                    return false
                }
            }
            guard persistAnonymousDraft() else { return false }
            detachActiveAnonymousDraft()
            return true
        }
        guard isDirty else { return true }
        // Ordinary navigation flushes pending autosave without a modal confirmation.
        // On an external edit conflict, keep the existing Save/Discard/Cancel guard.
        if decision == nil {
            save()
            if !isDirty { return true }
        }
        let selectedDecision: UnsavedNoteDecision
        if let decision {
            selectedDecision = decision
        } else {
            let alert = NSAlert()
            let language = AppLanguage.current
            alert.messageText = language.text("Unsaved Markdown changes")
            alert.informativeText = language.resolved == .simplifiedChinese
                ? "离开此笔记前保存对「\(title)」的更改？"
                : "Save changes to \(title) before leaving this note?"
            alert.addButton(withTitle: language.text("Save"))
            alert.addButton(withTitle: language.text("Cancel"))
            alert.addButton(withTitle: language.text("Discard Changes"))
            switch alert.runModal() {
            case .alertFirstButtonReturn: selectedDecision = .save
            case .alertThirdButtonReturn: selectedDecision = .discard
            default: selectedDecision = .cancel
            }
        }
        switch selectedDecision {
        case .save:
            save()
            return !isDirty // Never navigate after a save or external-conflict failure.
        case .discard: return true
        case .cancel: return false
        }
    }

    func beginAnonymousDraft(
        in parentFolder: URL? = nil,
        initialContent: String = "# ",
        navigationDecision: UnsavedNoteDecision? = nil
    ) -> Bool {
        guard let root else {
            message = AppLanguage.current.text("Choose a notes folder before creating a note.")
            return false
        }
        let folder = (parentFolder ?? selected?.deletingLastPathComponent() ?? root).standardizedFileURL
        var isDirectory: ObjCBool = false
        guard (folder == root || WorkspaceFiles.contains(folder, in: root)),
              FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            message = AppLanguage.current.text("Choose a folder inside the selected directory.")
            return false
        }
        guard confirmLeavingNote(decision: navigationDecision) else { return false }

        clearTransientExternalPresentation()
        cancelNoteLoad()
        previewTask?.cancel()
        cancelFilePrefetch()
        backlinkTask?.cancel()
        relatedTask?.cancel()
        selected = nil
        previewPDF = nil
        previewImage = nil
        previewPDFPage = nil
        previewPDFAnchor = nil
        externalTitle = nil
        externalBody = nil
        previewSource = nil
        activeMatch = nil
        markdownAnchorRequest = nil
        backlinks = []
        relatedHits = []
        loadingBacklinks = false
        loadingRelated = false
        relatedError = nil
        savedFileStamp = nil
        lastPromotedAnonymousDraftID = nil
        anonymousDraftID = UUID()
        anonymousDraftTitleOverride = nil
        anonymousDraftFolder = folder
        if let anonymousDraftID {
            rememberAnonymousDraftFolder(folder, id: anonymousDraftID)
        }
        baseline = "# "
        autoSavePending = false
        draft = initialContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "# "
            : initialContent
        if let anonymousDraftID {
            UserDefaults.standard.set(
                anonymousDraftID.uuidString,
                forKey: Self.activeAnonymousDraftDefaultsKey
            )
        }
        refreshSavedDrafts()
        message = nil
        return true
    }

    func openAnonymousDraft(_ id: UUID) -> Bool {
        if anonymousDraftID == id { return true }
        guard let content = try? anonymousDraftStore.load(id),
              AnonymousDraftStore.hasContent(content) else {
            try? anonymousDraftStore.remove(id)
            forgetAnonymousDraftFolder(id)
            refreshSavedDrafts()
            message = AppLanguage.current.text("This draft is no longer available.")
            return false
        }
        guard confirmLeavingNote() else { return false }
        activateAnonymousDraft(id, content: content, folder: rememberedAnonymousDraftFolder(for: id))
        return true
    }

    func confirmClosingNote(decision: UnsavedNoteDecision? = nil) -> Bool {
        guard isAnonymousDraft else { return confirmLeavingNote(decision: decision) }
        autoSaveTask?.cancel()
        autoSaveTask = nil
        guard persistAnonymousDraft() else { return false }
        guard hasAnonymousDraftContent else {
            discardAnonymousDraft()
            return true
        }

        let selectedDecision: UnsavedNoteDecision
        if let decision {
            selectedDecision = decision
        } else {
            let alert = NSAlert()
            let language = AppLanguage.current
            alert.messageText = language.text("Unsaved Markdown changes")
            alert.informativeText = language.resolved == .simplifiedChinese
                ? "保存这个未命名草稿，还是丢弃它？"
                : "Save this unnamed draft to the selected directory, or discard it?"
            alert.addButton(withTitle: language.text("Save"))
            alert.addButton(withTitle: language.text("Discard Changes"))
            alert.addButton(withTitle: language.text("Cancel"))
            switch alert.runModal() {
            case .alertFirstButtonReturn: selectedDecision = .save
            case .alertSecondButtonReturn: selectedDecision = .discard
            default: selectedDecision = .cancel
            }
        }
        switch selectedDecision {
        case .save: return saveAs()
        case .discard:
            discardAnonymousDraft()
            return true
        case .cancel:
            return false
        }
    }

    func saveAs() -> Bool {
        guard let root, isAnonymousDraft, hasAnonymousDraftContent else { return false }
        autoSaveTask?.cancel()
        autoSaveTask = nil
        guard persistAnonymousDraft() else { return false }

        let folder = anonymousDraftFolder.flatMap {
            ($0 == root || WorkspaceFiles.contains($0, in: root)) ? $0 : nil
        } ?? root
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.directoryURL = folder
        panel.nameFieldStringValue = WorkspaceFiles.nextAvailableNoteName(
            basedOn: anonymousDraftTitleOverride ?? AnonymousDraftStore.title(from: draft),
            in: folder
        ) ?? "Untitled.md"
        panel.canCreateDirectories = false
        panel.isExtensionHidden = false
        panel.prompt = AppLanguage.current.text("Save")
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        return saveAnonymousDraft(to: url)
    }

    @discardableResult
    func renameAnonymousDraft(_ id: UUID, to enteredName: String) -> Bool {
        guard anonymousDraftID == id else { return false }
        guard AnonymousDraftStore.normalizedDisplayName(enteredName) != nil else {
            message = AppLanguage.current.text("Enter a filename without slashes or special path characters.")
            return false
        }
        do {
            anonymousDraftTitleOverride = try anonymousDraftStore.rename(id, to: enteredName)
            refreshSavedDrafts()
            message = nil
            return true
        } catch {
            message = "\(AppLanguage.current.text("Save failed")): \(error.localizedDescription)"
            return false
        }
    }

    @discardableResult
    func saveAnonymousDraft(to url: URL) -> Bool {
        guard let root, let id = anonymousDraftID else { return false }
        var target = url.standardizedFileURL
        if target.pathExtension.isEmpty { target.appendPathExtension("md") }
        guard ["md", "markdown"].contains(target.pathExtension.lowercased()),
              WorkspaceFiles.contains(target, in: root) else {
            message = AppLanguage.current.text("Save the note inside the selected directory.")
            return false
        }
        guard !FileManager.default.fileExists(atPath: target.path) else {
            message = AppLanguage.current.text("Cannot create note. The filename may already exist.")
            return false
        }

        let content = AnonymousDraftStore.hasContent(draft) ? draft : ""
        guard createNewMarkdownFile(at: target, initialContent: content) else { return false }
        guard let stamp = WorkspaceFiles.fileStamp(target) else {
            _ = rollbackNewNoteIfUnchanged(target, expectedContent: content)
            message = AppLanguage.current.text("Save failed")
            return false
        }
        autoSaveTask?.cancel()
        autoSaveTask = nil
        anonymousDraftID = nil
        anonymousDraftTitleOverride = nil
        anonymousDraftFolder = nil
        UserDefaults.standard.removeObject(forKey: Self.activeAnonymousDraftDefaultsKey)
        forgetAnonymousDraftFolder(id)
        try? anonymousDraftStore.remove(id)
        lastPromotedAnonymousDraftID = id
        selected = target
        previewPDF = nil
        previewImage = nil
        previewPDFPage = nil
        previewPDFAnchor = nil
        externalTitle = nil
        externalBody = nil
        previewSource = nil
        activeMatch = nil
        backlinks = []
        backlinkSkippedCloudFiles = 0
        loadingBacklinks = false
        relatedHits = []
        loadingRelated = false
        relatedError = nil
        baseline = content
        savedFileStamp = stamp
        draft = content
        cacheNote(target, content: content, stamp: stamp)
        NoteNavigationStore.recordLastOpened(target, in: root)
        UserDefaults.standard.set(target.path, forKey: "PKSNotesLastOpenedMarkdown")
        refreshSavedDrafts()
        message = nil
        return true
    }

    private func persistAnonymousDraft() -> Bool {
        guard let id = anonymousDraftID else { return true }
        do {
            if AnonymousDraftStore.hasContent(draft) {
                try anonymousDraftStore.save(draft, id: id)
            } else {
                try anonymousDraftStore.remove(id)
            }
            baseline = draft
            autoSavePending = false
            refreshSavedDrafts()
            return true
        } catch {
            autoSavePending = false
            message = AppLanguage.current.text("Save failed") + ": " + error.localizedDescription
            return false
        }
    }

    private func detachActiveAnonymousDraft() {
        guard let activeDraftID = anonymousDraftID else { return }
        if !AnonymousDraftStore.hasContent(draft) {
            forgetAnonymousDraftFolder(activeDraftID)
        }
        autoSaveTask?.cancel()
        autoSaveTask = nil
        anonymousDraftID = nil
        anonymousDraftTitleOverride = nil
        lastPromotedAnonymousDraftID = nil
        anonymousDraftFolder = nil
        UserDefaults.standard.removeObject(forKey: Self.activeAnonymousDraftDefaultsKey)
        selected = nil
        savedFileStamp = nil
        baseline = ""
        draft = ""
        autoSavePending = false
        refreshSavedDrafts()
    }

    @discardableResult
    func discardSavedDraft(_ id: UUID) -> Bool {
        let active = anonymousDraftID == id
        if active { autoSaveTask?.cancel(); autoSaveTask = nil }
        do {
            try anonymousDraftStore.remove(id)
        } catch {
            message = "\(AppLanguage.current.text("Cannot discard draft")): \(error.localizedDescription)"
            if active { scheduleAutoSave() }
            return false
        }
        forgetAnonymousDraftFolder(id)
        if active { detachActiveAnonymousDraft() }
        else { refreshSavedDrafts() }
        message = nil
        return true
    }

    private func discardAnonymousDraft() {
        if let id = anonymousDraftID {
            try? anonymousDraftStore.remove(id)
            forgetAnonymousDraftFolder(id)
        }
        detachActiveAnonymousDraft()
    }

    private func activateAnonymousDraft(_ id: UUID, content: String, folder: URL?) {
        clearTransientExternalPresentation()
        cancelNoteLoad()
        previewTask?.cancel()
        cancelFilePrefetch()
        selected = nil
        previewPDF = nil
        previewImage = nil
        previewPDFPage = nil
        previewPDFAnchor = nil
        externalTitle = nil
        externalBody = nil
        previewSource = nil
        activeMatch = nil
        markdownAnchorRequest = nil
        backlinkTask?.cancel()
        relatedTask?.cancel()
        backlinks = []
        backlinkSkippedCloudFiles = 0
        loadingBacklinks = false
        relatedHits = []
        loadingRelated = false
        relatedError = nil
        anonymousDraftID = id
        anonymousDraftTitleOverride = anonymousDraftStore.displayNameOverride(for: id)
        anonymousDraftFolder = folder
        savedFileStamp = nil
        baseline = content
        draft = content
        autoSavePending = false
        UserDefaults.standard.set(id.uuidString, forKey: Self.activeAnonymousDraftDefaultsKey)
        refreshSavedDrafts()
        message = nil
    }

    private func restoreActiveAnonymousDraftIfPresent() -> Bool {
        refreshSavedDrafts()
        let defaults = UserDefaults.standard
        guard let raw = defaults.string(forKey: Self.activeAnonymousDraftDefaultsKey),
              let id = UUID(uuidString: raw) else {
            defaults.removeObject(forKey: Self.activeAnonymousDraftDefaultsKey)
            return false
        }
        guard let content = try? anonymousDraftStore.load(id),
              AnonymousDraftStore.hasContent(content) else {
            try? anonymousDraftStore.remove(id)
            forgetAnonymousDraftFolder(id)
            defaults.removeObject(forKey: Self.activeAnonymousDraftDefaultsKey)
            refreshSavedDrafts()
            return false
        }
        activateAnonymousDraft(id, content: content, folder: rememberedAnonymousDraftFolder(for: id))
        return true
    }

    private func rememberAnonymousDraftFolder(_ folder: URL, id: UUID) {
        guard let root else { return }
        let workspace = root.standardizedFileURL
        let target = folder.standardizedFileURL
        guard target == workspace || WorkspaceFiles.contains(target, in: workspace) else { return }

        let rootPath = workspace.path
        let relativePath = target == workspace
            ? ""
            : String(target.path.dropFirst(rootPath.count + 1))
        let key = id.uuidString.lowercased()
        let defaults = UserDefaults.standard
        var folders = defaults.dictionary(forKey: Self.anonymousDraftFoldersDefaultsKey) as? [String: String] ?? [:]
        var workspaces = defaults.dictionary(forKey: Self.anonymousDraftWorkspacesDefaultsKey) as? [String: String] ?? [:]
        folders[key] = relativePath
        workspaces[key] = rootPath
        defaults.set(folders, forKey: Self.anonymousDraftFoldersDefaultsKey)
        defaults.set(workspaces, forKey: Self.anonymousDraftWorkspacesDefaultsKey)
    }

    private func rememberedAnonymousDraftFolder(for id: UUID) -> URL? {
        guard let root else { return nil }
        let workspace = root.standardizedFileURL
        let defaults = UserDefaults.standard
        let key = id.uuidString.lowercased()
        guard let folders = defaults.dictionary(forKey: Self.anonymousDraftFoldersDefaultsKey) as? [String: String],
              let workspaces = defaults.dictionary(forKey: Self.anonymousDraftWorkspacesDefaultsKey) as? [String: String],
              let relativePath = folders[key],
              let recordedWorkspace = workspaces[key] else {
            return workspace
        }
        guard recordedWorkspace == workspace.path else {
            // A saved draft may outlive a Vault switch. Never reinterpret its
            // relative folder inside a different Vault that happens to share
            // the same directory name.
            return workspace
        }

        let candidate = relativePath.isEmpty
            ? workspace
            : workspace.appendingPathComponent(relativePath, isDirectory: true).standardizedFileURL
        var isDirectory: ObjCBool = false
        guard (candidate == workspace || WorkspaceFiles.contains(candidate, in: workspace)),
              FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            forgetAnonymousDraftFolder(id)
            return workspace
        }
        return candidate
    }

    private func forgetAnonymousDraftFolder(_ id: UUID) {
        let defaults = UserDefaults.standard
        let key = id.uuidString.lowercased()

        if var folders = defaults.dictionary(forKey: Self.anonymousDraftFoldersDefaultsKey) as? [String: String] {
            folders.removeValue(forKey: key)
            if folders.isEmpty {
                defaults.removeObject(forKey: Self.anonymousDraftFoldersDefaultsKey)
            } else {
                defaults.set(folders, forKey: Self.anonymousDraftFoldersDefaultsKey)
            }
        }

        if var workspaces = defaults.dictionary(forKey: Self.anonymousDraftWorkspacesDefaultsKey) as? [String: String] {
            workspaces.removeValue(forKey: key)
            if workspaces.isEmpty {
                defaults.removeObject(forKey: Self.anonymousDraftWorkspacesDefaultsKey)
            } else {
                defaults.set(workspaces, forKey: Self.anonymousDraftWorkspacesDefaultsKey)
            }
        }
    }

    func refreshSavedDrafts() {
        savedDrafts = anonymousDraftStore.summaries()
    }

    /// Open a supported file outside the active Workspace as a session-only,
    /// read-only overlay. It never becomes a tree item, Recent entry, Quick Open
    /// result, or relaunch target; the underlying Workspace document stays intact.
    func openTransientFile(_ url: URL, source: SearchHit? = nil) {
        cancelPendingLibraryWorkspaceOpen()
        let file = url.standardizedFileURL
        if transientExternalURL?.standardizedFileURL == file { return }
        if let root, WorkspaceFiles.contains(file, in: root) {
            openFile(file)
            return
        }
        guard WorkspaceFiles.opensInsideLeafspan(file) else {
            openInDefaultApp(file)
            return
        }

        transientExternalOpenTask?.cancel()
        transientExternalOpenTask = Task { [weak self] in
            guard let self else { return }
            let scope = await self.acquireTransientExternalAccess(for: file)
            guard !Task.isCancelled else {
                scope?.stopAccessingSecurityScopedResource()
                return
            }

            var info = Darwin.stat()
            guard file.path.withCString({ Darwin.lstat($0, &info) }) == 0,
                  (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
                  scope != nil || FileManager.default.isReadableFile(atPath: file.path) else {
                scope?.stopAccessingSecurityScopedResource()
                self.message = AppLanguage.current.resolved == .simplifiedChinese
                    ? "无法读取这个临时文件。请重新选择其所在文件夹以授权访问。"
                    : "This temporary file is not readable. Choose its folder again to grant access."
                return
            }

            let ext = file.pathExtension.lowercased()
            if ["md", "markdown"].contains(ext) {
                do {
                    let loaded = try await Task.detached(priority: .userInitiated) {
                        try await WorkspaceFiles.readUTF8ForOpening(file)
                    }.value
                    guard !Task.isCancelled else {
                        scope?.stopAccessingSecurityScopedResource()
                        return
                    }
                    self.presentTransientExternalFile(
                        file,
                        body: WorkspaceFiles.editorText(loaded.content),
                        source: source,
                        securityScope: scope
                    )
                } catch {
                    scope?.stopAccessingSecurityScopedResource()
                    self.message = AppLanguage.current.resolved == .simplifiedChinese
                        ? "无法打开这个临时 Markdown 文件。"
                        : "Could not open this temporary Markdown file."
                }
            } else {
                self.presentTransientExternalFile(
                    file,
                    body: "",
                    source: source,
                    securityScope: scope
                )
            }
        }
    }

    private func presentTransientExternalFile(
        _ file: URL,
        body: String,
        source: SearchHit?,
        securityScope: URL?
    ) {
        guard !Task.isCancelled else {
            securityScope?.stopAccessingSecurityScopedResource()
            return
        }
        cancelNoteLoad()
        cancelFilePrefetch()
        transientExternalOpenTask = nil
        replaceTransientExternalAccess(with: securityScope)
        transientExternalURL = file
        externalTitle = file.lastPathComponent
        externalBody = body
        previewSource = source
        activeMatch = source
        if source != nil {
            matchedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
            matchJumpSequence &+= 1
        } else {
            matchedQuery = ""
        }
        message = nil
    }

    func closeTransientExternalDocument() {
        clearTransientExternalPresentation()
    }

    /// The one local-file dispatch path shared by the tree, Markdown links and search.
    func openFile(
        _ url: URL,
        navigationDecision: UnsavedNoteDecision? = nil,
        pdfPage: Int? = nil,
        pdfAnchor: PDFSourceAnchor? = nil,
        historyIndex: Int? = nil
    ) {
        cancelPendingLibraryWorkspaceOpen()
        if markdownAnchorRequest != nil {
            markdownAnchorRequest = nil
        }
        guard let root, WorkspaceFiles.contains(url, in: root) else {
            message = AppLanguage.current.text("File is outside the selected directory."); return
        }
        var info = Darwin.stat()
        guard url.path.withCString({ Darwin.lstat($0, &info) }) == 0,
              (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG)
              || ((info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR)
                  && WorkspaceFiles.isOpaqueDocumentPackage(url)) else {
            message = AppLanguage.current.text("The original file is no longer available."); return
        }

        if WorkspaceFiles.opensInsideLeafspan(url) {
            clearTransientExternalPresentation()
        }

        if ["md", "markdown"].contains(url.pathExtension.lowercased()) {
            // openFile already proved workspace containment and regular-file type.
            // Do not repeat the full symlink/lstat chain on the main actor.
            openValidatedNote(url, navigationDecision: navigationDecision, preservePDFPreview: false,
                              historyIndex: historyIndex)
        } else if url.pathExtension.lowercased() == "pdf" {
            // The actual reader becomes the sole waiter. Cancelling this task does not
            // cancel a File Provider download already requested during hover warmup.
            cancelFilePrefetch()
            if previewPDF == url {
                if let pdfAnchor {
                    if previewPDFAnchor != pdfAnchor {
                        previewPDFAnchor = pdfAnchor
                    }
                    if previewPDFPage != pdfAnchor.page {
                        previewPDFPage = pdfAnchor.page
                    }
                } else if let pdfPage {
                    if previewPDFAnchor != nil {
                        previewPDFAnchor = nil
                    }
                    if previewPDFPage != pdfPage {
                        previewPDFPage = pdfPage
                    }
                }
                if pdfAnchor != nil || pdfPage != nil {
                    previewPDFNavigationSequence &+= 1
                }
                recordNavigation(url, page: previewPDFPage, anchor: previewPDFAnchor, historyIndex: historyIndex)
                return
            }
            let preservesActiveNote = navigationDecision == nil && selected != nil && externalBody == nil
            if !preservesActiveNote {
                guard confirmLeavingNote(decision: navigationDecision) else { return }
            }
            cancelNoteLoad()
            previewTask?.cancel()
            if !preservesActiveNote {
                if selected != nil {
                    selected = nil
                }
                if !baseline.isEmpty {
                    baseline = ""
                }
                // Avoid re-running draft didSet/autosave scheduling for the
                // already-empty editor while opening a PDF from an idle workspace.
                if !draft.isEmpty {
                    draft = ""
                }
            }
            let requestedPDFPage = pdfAnchor?.page ?? pdfPage
            if previewPDFAnchor != pdfAnchor {
                previewPDFAnchor = pdfAnchor
            }
            if previewPDFPage != requestedPDFPage {
                previewPDFPage = requestedPDFPage
            }
            if pdfAnchor != nil || pdfPage != nil {
                previewPDFNavigationSequence &+= 1
            }
            if externalTitle != nil {
                externalTitle = nil
            }
            if externalBody != nil {
                externalBody = nil
            }
            if previewSource != nil {
                previewSource = nil
            }
            if activeMatch != nil {
                activeMatch = nil
            }
            if !backlinks.isEmpty {
                backlinks = []
            }
            backlinkTask?.cancel()
            if loadingBacklinks {
                loadingBacklinks = false
            }
            if !relatedHits.isEmpty {
                relatedHits = []
            }
            relatedTask?.cancel()
            if loadingRelated {
                loadingRelated = false
            }
            if relatedError != nil {
                relatedError = nil
            }
            if message != nil {
                message = nil
            }
            // Publish the new PDF identity last so the first SwiftUI render sees
            // the final page/anchor and already-cleared neighboring UI state.
            previewImage = nil
            previewPDF = url
            recordNavigation(url, page: previewPDFPage, anchor: previewPDFAnchor, historyIndex: historyIndex)
        } else if WorkspaceFiles.isSupportedImage(url) {
            cancelFilePrefetch()
            if previewImage == url {
                recordNavigation(url, historyIndex: historyIndex)
                return
            }
            guard confirmLeavingNote(decision: navigationDecision) else { return }

            cancelNoteLoad()
            previewTask?.cancel()
            backlinkTask?.cancel()
            relatedTask?.cancel()
            selected = nil
            previewPDF = nil
            previewPDFPage = nil
            previewPDFAnchor = nil
            previewImage = nil
            baseline = ""
            if !draft.isEmpty { draft = "" }
            savedFileStamp = nil
            externalTitle = nil
            externalBody = nil
            previewSource = nil
            activeMatch = nil
            backlinks = []
            backlinkSkippedCloudFiles = 0
            loadingBacklinks = false
            relatedHits = []
            loadingRelated = false
            relatedError = nil
            message = nil

            // Publish the image identity after every competing document surface is clear.
            previewImage = url
            recordNavigation(url, historyIndex: historyIndex)
        } else {
            // Do not replace the current note when handing a file to another app.
            openInDefaultApp(url)
        }
    }

    func openNote(_ url: URL, navigationDecision: UnsavedNoteDecision? = nil,
                  reportFailure: Bool = true) {
        guard let root, WorkspaceFiles.contains(url, in: root),
              ["md", "markdown"].contains(url.pathExtension.lowercased()) else {
            if reportFailure {
                message = AppLanguage.current.text("Only Markdown files inside the selected directory can be edited.")
            }
            return
        }
        openValidatedNote(url, navigationDecision: navigationDecision,
                          preservePDFPreview: false, reportFailure: reportFailure)
    }

    /// Loads one Markdown note beside the active PDF while keeping the canonical
    /// selected/draft/baseline/save session as the only editable document authority.
    func openStudyNote(_ url: URL, navigationDecision: UnsavedNoteDecision? = nil) {
        guard previewPDF != nil else {
            openNote(url, navigationDecision: navigationDecision)
            return
        }
        guard let root, WorkspaceFiles.contains(url, in: root),
              ["md", "markdown"].contains(url.pathExtension.lowercased()) else {
            message = AppLanguage.current.text("Only Markdown files inside the selected directory can be edited.")
            return
        }
        openValidatedNote(url, navigationDecision: navigationDecision, preservePDFPreview: true)
    }

    private func openValidatedNote(
        _ url: URL,
        navigationDecision: UnsavedNoteDecision?,
        preservePDFPreview: Bool,
        reportFailure: Bool = true,
        historyIndex: Int? = nil
    ) {
        if requestedNote == url { return }
        if selected == url {
            cancelNoteLoad() // A re-selection wins over another pending file load.
            if !preservePDFPreview, previewPDF != nil { closePDFPreview() }
            recordNavigation(url, historyIndex: historyIndex)
            return
        }
        guard confirmLeavingNote(decision: navigationDecision) else { return }
        loadNote(url, preservePDFPreview: preservePDFPreview, reportFailure: reportFailure,
                 historyIndex: historyIndex)
    }

    private func cancelNoteLoad() {
        noteLoadTask?.cancel()
        noteLoadTask = nil
        if requestedNote != nil {
            requestedNote = nil
        }
        loadIdentity = nil
        pendingMatch = nil
        if loadingNote {
            loadingNote = false
        }
    }

    /// Warm exactly one strongly signalled local target (for example a hovered row).
    /// Never hydrate a dataless cloud file from hover/keyboard transit: File Provider
    /// downloads continue after task cancellation, so sweeping across a book list could
    /// otherwise start several hundred-megabyte transfers that compete with the file
    /// the user actually chose to open.
    func prefetchFile(_ url: URL) {
        let candidate = url.standardizedFileURL
        let ext = candidate.pathExtension.lowercased()
        guard let root,
              selected?.standardizedFileURL != candidate,
              previewPDF?.standardizedFileURL != candidate,
              ["md", "markdown", "pdf"].contains(ext) else { return }

        let canonicalRoot = root.standardizedFileURL
        let key = candidate.path
        // Keep pointer/keyboard transit cheap. The dwell lets a newer target cancel
        // before containment or File Provider metadata work begins.
        guard key.hasPrefix(canonicalRoot.path + "/") else { return }
        if filePrefetchPath == key { return }

        filePrefetchTask?.cancel()
        filePrefetchPath = key
        filePrefetchTask = Task.detached(priority: .utility) {
            do { try await Task.sleep(for: .milliseconds(120)) }
            catch { return }
            guard !Task.isCancelled,
                  WorkspaceFiles.contains(candidate, in: canonicalRoot),
                  !WorkspaceFiles.isDataless(candidate) else { return }
            // Local files need no content prefetch; touching the cheap file stamp keeps
            // this intent path metadata-only and cannot start a cloud transfer.
            _ = WorkspaceFiles.fileStamp(candidate)
        }
    }

    private func cancelFilePrefetch() {
        filePrefetchTask?.cancel()
        filePrefetchTask = nil
        filePrefetchPath = nil
    }

    private func loadNote(_ url: URL, preservePDFPreview: Bool = false,
                          reportFailure: Bool = true, historyIndex: Int? = nil) {
        cancelNoteLoad()
        previewTask?.cancel()
        requestedNote = url
        let identity = UUID()
        loadIdentity = identity
        loadingNote = true
        message = nil

        // Warmup never owns content. An actual click cancels any remaining debounce
        // and immediately enters the canonical user-initiated hydration/read path.
        cancelFilePrefetch()

        // iCloud File Provider can block while hydrating files. Never read Markdown
        // on the main actor; only publish a successful, current request. A small
        // POSIX-stamp-validated cache avoids decoding unchanged contents and also
        // detects atomic replacement / same-mtime external writes.
        let cached = noteCache[url.path]
        noteLoadTask = Task.detached(priority: .userInitiated) { [weak self] in
            do {
                guard let initialStamp = WorkspaceFiles.fileStamp(url) else {
                    throw CocoaError(.fileReadNoSuchFile)
                }
                let content: String
                let resolvedStamp: WorkspaceFileStamp
                if let cached, cached.stamp == initialStamp {
                    content = cached.content
                    resolvedStamp = initialStamp
                } else {
                    let loaded = try await WorkspaceFiles.readUTF8ForOpening(url)
                    content = loaded.content
                    resolvedStamp = loaded.stamp
                }
                guard !Task.isCancelled else { return }
                // NSTextView canonicalizes line endings. Normalize on this detached
                // worker so opening a large note never scans the whole document on
                // the main actor after the file read has already completed.
                let editorContent = WorkspaceFiles.editorText(content)
                await self?.finishOpeningNote(
                    url,
                    identity: identity,
                    content: editorContent,
                    stamp: resolvedStamp,
                    preservePDFPreview: preservePDFPreview,
                    historyIndex: historyIndex
                )
            } catch {
                guard !Task.isCancelled else { return }
                await self?.failOpeningNote(url, identity: identity,
                                            reason: error.localizedDescription,
                                            reportFailure: reportFailure)
            }
        }
    }

    private func finishOpeningNote(_ url: URL, identity: UUID, content: String,
                                   stamp: WorkspaceFileStamp, preservePDFPreview: Bool = false,
                                   historyIndex: Int? = nil) {
        guard requestedNote == url, loadIdentity == identity else { return }
        recordNavigation(url, historyIndex: historyIndex)
        selected = url
        previewImage = nil
        if !preservePDFPreview {
            previewPDF = nil
            previewPDFPage = nil
        }
        baseline = content
        draft = content
        savedFileStamp = stamp
        cacheNote(url, content: content, stamp: stamp)
        externalBody = nil
        externalTitle = nil
        previewSource = nil
        activeMatch = pendingMatch
        if pendingMatch != nil {
            matchedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
            matchJumpSequence &+= 1
        }
        cancelNoteLoad()
        if let root {
            NoteNavigationStore.recordLastOpened(url, in: root)
            recentNotes = NoteNavigationStore.recordRecent(url, in: root)
            requestRecentHydration(excluding: url, in: root)
        }
        UserDefaults.standard.set(url.path, forKey: "PKSNotesLastOpenedMarkdown")
        backlinkTask?.cancel()
        backlinks = []
        backlinkSkippedCloudFiles = 0
        loadingBacklinks = false
        relatedTask?.cancel()
        relatedHits = []
        loadingRelated = false
        relatedError = nil
        message = nil
    }

    private func cacheNote(_ url: URL, content: String, stamp: WorkspaceFileStamp) {
        let key = url.path
        noteCache[key] = CachedNote(content: content, stamp: stamp)
        noteCacheOrder.removeAll { $0 == key }
        noteCacheOrder.append(key)
        while noteCacheOrder.count > 10 {
            let evicted = noteCacheOrder.removeFirst()
            noteCache.removeValue(forKey: evicted)
        }
    }

    /// Recent history is the strongest cheap signal for the next navigation target.
    /// Request hydration for only two neighbors and never read their contents here;
    /// File Provider remains the storage owner and loadNote remains the sole reader.
    private func requestRecentHydration(excluding active: URL, in root: URL) {
        let candidates = Array(recentNotes.lazy
            .filter { $0.standardizedFileURL != active.standardizedFileURL }
            .prefix(2))
        guard !candidates.isEmpty else { return }

        Task.detached(priority: .utility) {
            for candidate in candidates {
                guard !Task.isCancelled,
                      ["md", "markdown"].contains(candidate.pathExtension.lowercased()),
                      WorkspaceFiles.contains(candidate, in: root),
                      FileManager.default.isUbiquitousItem(at: candidate) else { continue }
                let status = try? candidate.resourceValues(
                    forKeys: [.ubiquitousItemDownloadingStatusKey]
                ).ubiquitousItemDownloadingStatus
                if status != .current {
                    try? FileManager.default.startDownloadingUbiquitousItem(at: candidate)
                }
            }
        }
    }

    func closePDFPreview() {
        previewPDF = nil
        previewPDFPage = nil
        previewPDFAnchor = nil
        backlinkTask?.cancel()
        backlinks = []
        loadingBacklinks = false
    }

    func reloadPreviewPDF() {
        let transientPDF = transientExternalURL?.pathExtension.lowercased() == "pdf"
        guard previewPDF != nil || transientPDF else { return }
        previewPDFReloadSequence &+= 1
    }

    func loadRelationships() {
        if let previewPDF {
            refreshBacklinks(for: previewPDF)
        } else if let selected {
            refreshBacklinks(for: selected)
            loadRelatedNotes(for: selected)
        }
    }

    func loadBacklinks() {
        guard let target = previewPDF ?? selected else { return }
        refreshBacklinks(for: target)
    }

    private func loadRelatedNotes(for note: URL) {
        relatedTask?.cancel()
        relatedHits = []
        relatedError = nil
        loadingRelated = true
        // Filename-only similarity creates noisy matches. Use the current note's
        // canonical editor text as retrieval evidence; do not create an index.
        let title = note.deletingPathExtension().lastPathComponent
        let queryText = String((title + " " + String(draft.prefix(420))).prefix(500))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !queryText.isEmpty else {
            loadingRelated = false
            return
        }

        relatedTask = Task { [weak self] in
            guard let self else { return }
            do {
                let results = try await self.libraryProvider.search(
                    queryText,
                    mode: "related",
                    limit: 8,
                    excludeURI: note.standardizedFileURL.path
                )
                guard !Task.isCancelled, self.selected == note else { return }

                var seen: Set<String> = []
                self.relatedHits = results.filter { hit in
                    if hit.localFileURL?.standardizedFileURL == note.standardizedFileURL { return false }
                    return seen.insert(hit.documentId).inserted
                }
                self.loadingRelated = false
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled, self.selected == note else { return }
                self.relatedHits = []
                self.relatedError = "Related search unavailable."
                self.loadingRelated = false
            }
        }
    }

    /// Cloud-only backlinks remain excluded by default: opt in to a bounded
    /// download batch instead of silently hydrating an entire large vault.
    func loadMoreCloudBacklinks() {
        guard !loadingBacklinks, backlinkSkippedCloudFiles > 0,
              let target = previewPDF ?? selected else { return }
        refreshBacklinks(for: target, hydrateCloudLimit: 6)
    }

    private func refreshBacklinks(
        for note: URL,
        files suppliedFiles: [NoteItem]? = nil,
        hydrateCloudLimit: Int = 0
    ) {
        guard let root else { return }
        backlinkTask?.cancel()
        if hydrateCloudLimit == 0 {
            backlinks = []
            backlinkSkippedCloudFiles = 0
            cloudBacklinkCursor = 0
        }
        let startCursor = cloudBacklinkCursor
        loadingBacklinks = true
        backlinkTask = Task { [weak self] in
            guard let self else { return }
            let snapshot: [NoteItem]
            let candidateIndex: WorkspaceLinkCandidateIndex?
            if let suppliedFiles {
                snapshot = suppliedFiles
                candidateIndex = nil
            } else {
                guard await self.ensureGlobalFileIndex() else {
                    // A workspace switch can invalidate the index while this
                    // task is awaiting it. Do not clear loading owned by a newer
                    // relationship request after this task has been cancelled.
                    guard !Task.isCancelled, self.root == root else { return }
                    self.loadingBacklinks = false
                    return
                }
                snapshot = []
                candidateIndex = self.globalLinkCandidates
            }
            guard !Task.isCancelled, self.root == root else { return }

            let parseCache = self.backlinkParseCache
            let scanTask = Task.detached(priority: .utility) {
                var nextCursor = startCursor
                if hydrateCloudLimit > 0 {
                    let sources = candidateIndex?.markdownFiles
                        ?? WorkspaceBacklinks.markdownFiles(snapshot)
                    var attempted = 0
                    while nextCursor < sources.count && attempted < hydrateCloudLimit {
                        guard !Task.isCancelled else { break }
                        let source = sources[nextCursor]
                        nextCursor += 1
                        guard source != note, WorkspaceFiles.isDataless(source) else { continue }
                        attempted += 1
                        // One click attempts at most six downloads; a failure
                        // stays visibly skipped, but the next click advances.
                        try? await WorkspaceFiles.hydrateUbiquitousItemIfNeeded(source)
                    }
                    if nextCursor == sources.count { nextCursor = 0 }
                }
                let scan = WorkspaceBacklinks.scan(
                    target: note,
                    root: root,
                    files: snapshot,
                    candidateIndex: candidateIndex,
                    parseCache: parseCache
                )
                return (scan, nextCursor)
            }
            let (scan, nextCursor) = await withTaskCancellationHandler {
                await scanTask.value
            } onCancel: {
                scanTask.cancel()
            }
            guard !Task.isCancelled,
                  (self.selected == note || self.previewPDF == note),
                  self.root == root else { return }
            self.cloudBacklinkCursor = nextCursor
            self.backlinks = scan.backlinks
            self.backlinkSkippedCloudFiles = scan.skippedDatalessFiles
            if scan.skippedUnavailableFiles > 0, self.message == nil {
                self.message = String(
                    format: AppLanguage.current.text(
                        "Some notes could not be checked for links: %d"
                    ),
                    scan.skippedUnavailableFiles
                )
            }
            self.loadingBacklinks = false
        }
    }

    private func failOpeningNote(_ url: URL, identity: UUID, reason: String,
                                 reportFailure: Bool = true) {
        guard requestedNote == url, loadIdentity == identity else { return }
        cancelNoteLoad()
        if reportFailure {
            message = "\(AppLanguage.current.text("Cannot open the note")): \(reason)"
        } else {
            // Existing restore targets can fail transiently (for example iCloud hydration).
            // Preserve the pointer and give one actionable retry hint.
            message = AppLanguage.current.text("Could not reopen the last note. Select it again to retry.")
        }
    }

    func save() {
        guard !loadingNote else { return }
        if isAnonymousDraft {
            guard hasAnonymousDraftContent else { return }
            _ = saveAs()
            return
        }
        guard isDirty, let root, let selected else { return }
        autoSaveTask?.cancel()
        autoSaveTask = nil
        defer { autoSavePending = false }
        guard WorkspaceFiles.contains(selected, in: root) else {
            message = AppLanguage.current.text("The file changed outside Leafspan. Reopen it before saving to avoid overwriting edits.")
            return
        }
        do {
            // POSIX ctime/inode/size/mtime together detect ordinary writes and atomic
            // replacement without rereading the whole Markdown file on every autosave.
            guard let actualStamp = WorkspaceFiles.fileStamp(selected) else {
                message = AppLanguage.current.text("The file changed outside Leafspan. Reopen it before saving to avoid overwriting edits.")
                return
            }
            if actualStamp != savedFileStamp {
                // File Provider hydration/metadata updates may change ctime without
                // changing Markdown. Verify the single authoritative file content
                // before classifying the stamp drift as an external edit.
                guard let diskContent = try? String(contentsOf: selected, encoding: .utf8),
                      WorkspaceFiles.editorText(diskContent) == baseline else {
                    message = AppLanguage.current.text("The file changed outside Leafspan. Reopen it before saving to avoid overwriting edits.")
                    return
                }
                savedFileStamp = actualStamp
                cacheNote(selected, content: baseline, stamp: actualStamp)
            }
            try draft.write(to: selected, atomically: true, encoding: .utf8)
            baseline = draft
            guard let updatedStamp = WorkspaceFiles.fileStamp(selected) else {
                throw CocoaError(.fileReadUnknown)
            }
            savedFileStamp = updatedStamp
            cacheNote(selected, content: draft, stamp: updatedStamp)
            // Successful saves are silent. Existing notices are user-dismissed;
            // localized presentation text is never used as save-state authority.
        } catch {
            message = "\(AppLanguage.current.text("Save failed")): \(error.localizedDescription)"
        }
    }

    /// Preserve a conflicted draft using the existing exclusive note writer.
    /// Never overwrite the external edit or discard/navigate away from the draft.
    @discardableResult
    func saveDraftCopy() -> URL? {
        guard !loadingNote, isDirty, let root, let selected else { return nil }
        let parent = selected.deletingLastPathComponent()
        let folder = parent == root || WorkspaceFiles.contains(parent, in: root) ? parent : root
        let title = selected.deletingPathExtension().lastPathComponent + " (Recovered)"
        guard let name = WorkspaceFiles.nextAvailableNoteName(basedOn: title, in: folder),
              let created = newNote(named: name, in: folder, initialContent: draft,
                                    activateAfterCreation: false) else { return nil }
        message = AppLanguage.current.text("Draft saved as a separate note") + ": " + created.lastPathComponent
        return created
    }

    /// Appends a portable PDF page reference without replacing the target note.
    /// O_APPEND keeps this capture path additive even if another process writes the file.
    @discardableResult
    func appendPDFReference(
        pdf: URL,
        page: Int,
        commentary: String? = nil,
        selectedText: String? = nil,
        anchor: PDFSourceAnchor? = nil,
        to note: URL,
        mindMapNodeID: Int? = nil
    ) async -> Bool {
        guard !Task.isCancelled else { return false }
        guard let root,
              ["md", "markdown"].contains(note.pathExtension.lowercased()),
              WorkspaceFiles.contains(note, in: root),
              WorkspaceFiles.contains(pdf, in: root),
              let snippet = PDFPageReference.noteSnippet(
                for: pdf,
                page: page,
                root: root,
                commentary: commentary,
                selectedText: selectedText,
                anchor: anchor
              )
        else {
            message = AppLanguage.current.text("Could not add PDF page to note.")
            return false
        }

        var info = Darwin.stat()
        guard note.path.withCString({ Darwin.lstat($0, &info) }) == 0,
              (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG) else {
            message = AppLanguage.current.text("The original file is no longer available.")
            return false
        }

        if selected?.standardizedFileURL == note.standardizedFileURL {
            guard !loadingNote, requestedNote == nil else {
                message = AppLanguage.current.text("Opening note…")
                return false
            }

            if let mindMapNodeID {
                guard let updated = MindMapOutline.appendBlockToNodeBody(
                    snippet, in: draft, nodeID: mindMapNodeID
                ) else {
                    message = AppLanguage.current.text("Link target not available in this directory.")
                    return false
                }
                draft = updated
            } else {
                draft += "\n\n\(snippet)\n"
            }
            save()
            guard !isDirty else { return false }
            // Content changed, but the filesystem tree did not. Avoid a full recursive
            // workspace rescan on the study-capture hot path.
            message = "\(AppLanguage.current.text("Added PDF page to note")): \(note.deletingPathExtension().lastPathComponent)"
            return true
        }

        // A structural node only belongs to the active Markdown editor.
        // Background captures into other notes remain simple additive appends.
        guard mindMapNodeID == nil else {
            message = AppLanguage.current.text("Link target not available in this directory.")
            return false
        }

        do {
            // A note selected from the library may still be a dataless File Provider
            // placeholder. Hydrate it through the same bounded path used by note opening
            // before attempting the additive write.
            try await WorkspaceFiles.hydrateUbiquitousItemIfNeeded(note)
            try Task.checkCancellation()
        } catch is CancellationError {
            return false
        } catch {
            let failure = AppLanguage.current.text("Could not add PDF page to note.")
            message = "\(failure) \(error.localizedDescription)"
            return false
        }

        guard self.root?.standardizedFileURL == root.standardizedFileURL,
              WorkspaceFiles.contains(note, in: root) else {
            message = AppLanguage.current.text("The original file is no longer available.")
            return false
        }
        // A background capture target may become the active editor while
        // File Provider hydration runs. Never bypass that editor's unsaved draft.
        guard selected?.standardizedFileURL != note.standardizedFileURL else {
            message = AppLanguage.current.text("Could not add PDF page to note.")
            return false
        }
        var hydratedInfo = Darwin.stat()
        guard note.path.withCString({ Darwin.lstat($0, &hydratedInfo) }) == 0,
              (hydratedInfo.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG) else {
            message = AppLanguage.current.text("The original file is no longer available.")
            return false
        }

        let descriptor = note.path.withCString {
            Darwin.open($0, O_RDWR | O_APPEND)
        }
        guard descriptor >= 0 else {
            message = AppLanguage.current.text("Could not add PDF page to note.")
            return false
        }

        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        do {
            // Inspect a bounded prefix of the same file descriptor before the
            // additive write; a CRLF note must not gain bare LF on PDF capture.
            var prefix = [UInt8](repeating: 0, count: 8_192)
            let count = prefix.withUnsafeMutableBytes {
                Darwin.pread(descriptor, $0.baseAddress, $0.count, 0)
            }
            guard count >= 0 else { throw CocoaError(.fileReadUnknown) }
            let lineEnding: String
            if let index = prefix[..<count].firstIndex(where: { $0 == 10 || $0 == 13 }) {
                lineEnding = prefix[index] == 13
                    ? (index + 1 < count && prefix[index + 1] == 10 ? "\r\n" : "\r")
                    : "\n"
            } else {
                lineEnding = "\n"
            }
            let adaptedSnippet = snippet.replacingOccurrences(of: "\n", with: lineEnding)
            try handle.write(contentsOf: Data("\(lineEnding)\(lineEnding)\(adaptedSnippet)\(lineEnding)".utf8))
            try handle.close()
            // Appending to an existing note does not alter file-tree shape.
            message = "\(AppLanguage.current.text("Added PDF page to note")): \(note.deletingPathExtension().lastPathComponent)"
            return true
        } catch {
            try? handle.close()
            message = "\(AppLanguage.current.text("Could not add PDF page to note.")) \(error.localizedDescription)"
            return false
        }
    }

    /// A PDF capture creates its note at the workspace root, independent of
    /// whichever nested Markdown note is currently selected. Naming and writing
    /// use the existing exclusive note writer; the PDF stays visible beside it.
    @discardableResult
    func createNoteFromPDFCapture(
        pdf: URL, page: Int, commentary: String?,
        selectedText: String?, anchor: PDFSourceAnchor?
    ) -> URL? {
        guard let root,
              WorkspaceFiles.contains(pdf, in: root),
              let snippet = PDFPageReference.noteSnippet(
                for: pdf, page: page, root: root, commentary: commentary,
                selectedText: selectedText, anchor: anchor
              ),
              let filename = WorkspaceFiles.nextAvailableNoteName(
                basedOn: "\(pdf.deletingPathExtension().lastPathComponent) · p.\(page)",
                in: root
              ) else {
            message = AppLanguage.current.text("Could not add PDF page to note.")
            return nil
        }
        return newNote(named: filename, in: root, initialContent: "\(snippet)\n",
                       preservePDFPreview: true)
    }

    /// The sole writer for newly created workspace Markdown files. O_EXCL
    /// closes the check/write race; attachment writes are rolled back on failure.
    private func createNewMarkdownFile(
        at url: URL,
        initialContent: String,
        importedImages: [MindNodePackage.ImportedImage] = [],
        importedPDFs: [MindNodePackage.ImportedPDF] = []
    ) -> Bool {
        guard let root, WorkspaceFiles.contains(url, in: root) else {
            message = AppLanguage.current.text("Invalid note path.")
            return false
        }
        let folder = url.deletingLastPathComponent()
        let descriptor = url.path.withCString {
            Darwin.open($0, O_WRONLY | O_CREAT | O_EXCL, mode_t(0o644))
        }
        guard descriptor >= 0 else {
            message = AppLanguage.current.text("Cannot create note. The filename may already exist.")
            return false
        }

        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var createdAttachments: [(url: URL, data: Data)] = []
        do {
            var content = initialContent
            for image in importedImages {
                guard content.contains(image.marker),
                      let relative = WorkspaceFiles.storeAttachment(
                          image.png, for: url, in: root, stem: image.stem, fileExtension: "png"
                      ) else { throw CocoaError(.fileWriteUnknown) }
                createdAttachments.append((
                    folder.appendingPathComponent(relative).standardizedFileURL, image.png
                ))
                content = content.replacingOccurrences(of: image.marker, with: relative)
            }
            for pdf in importedPDFs {
                guard content.contains(pdf.marker),
                      let relative = WorkspaceFiles.storeAttachment(
                          pdf.data, for: url, in: root, stem: pdf.stem, fileExtension: "pdf"
                      ) else { throw CocoaError(.fileWriteUnknown) }
                createdAttachments.append((
                    folder.appendingPathComponent(relative).standardizedFileURL, pdf.data
                ))
                content = content.replacingOccurrences(of: pdf.marker, with: relative)
            }
            try handle.write(contentsOf: Data(content.utf8))
            try handle.close()
            scheduleFilesystemMutationRefresh(parentFolders: [folder])
            return true
        } catch {
            try? handle.close()
            for attachment in createdAttachments {
                if (try? Data(contentsOf: attachment.url)) == attachment.data {
                    try? FileManager.default.removeItem(at: attachment.url)
                }
            }
            try? FileManager.default.removeItem(at: url)
            message = AppLanguage.current.text("Cannot create note") + ": " + error.localizedDescription
            return false
        }
    }

    /// Plain blank notes use beginAnonymousDraft. This path creates named,
    /// imported or structured Markdown files through the shared O_EXCL writer.
    @discardableResult
    func newNote(named name: String? = nil, in parentFolder: URL? = nil,
                 navigationDecision: UnsavedNoteDecision? = nil,
                 initialContent: String? = nil,
                 importedImages: [MindNodePackage.ImportedImage] = [],
                 importedPDFs: [MindNodePackage.ImportedPDF] = [],
                 preservePDFPreview: Bool = false,
                 activateAfterCreation: Bool = true) -> URL? {
        guard let root else {
            message = AppLanguage.current.text("Choose a notes folder before creating a note."); return nil
        }
        // An explicit folder action takes precedence over the currently open note.
        let folder = (parentFolder ?? selected?.deletingLastPathComponent() ?? root).standardizedFileURL
        var isDirectory: ObjCBool = false
        guard (folder == root || WorkspaceFiles.contains(folder, in: root)),
              FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            message = AppLanguage.current.text("Choose a folder inside the selected directory."); return nil
        }
        if name == nil, initialContent == nil, importedImages.isEmpty, importedPDFs.isEmpty,
           activateAfterCreation {
            _ = beginAnonymousDraft(in: folder, navigationDecision: navigationDecision)
            return nil
        }
        let filename: String
        if let name {
            guard let normalized = WorkspaceFiles.safeNewNoteName(name) else {
                message = AppLanguage.current.text("Enter a simple note name without slashes."); return nil
            }
            filename = normalized
        } else {
            guard let available = WorkspaceFiles.nextUntitledName(in: folder) else {
                message = AppLanguage.current.text("No available filename for a new note."); return nil
            }
            filename = available
        }
        let url = folder.appendingPathComponent(filename)
        guard WorkspaceFiles.contains(url, in: root) else {
            message = AppLanguage.current.text("Invalid note path."); return nil
        }
        if activateAfterCreation {
            guard confirmLeavingNote(decision: navigationDecision) else { return nil }
        }

        let content = initialContent
            ?? (name == nil ? "" : "# " + url.deletingPathExtension().lastPathComponent + "\n\n")
        guard createNewMarkdownFile(
            at: url,
            initialContent: content,
            importedImages: importedImages,
            importedPDFs: importedPDFs
        ) else { return nil }
        if activateAfterCreation {
            loadNote(url, preservePDFPreview: preservePDFPreview)
        }
        return url

    }

    /// Roll back a file created by this process only when it is still exactly
    /// the content we created. This is not a general delete path and never
    /// removes an existing/user-modified note.
    @discardableResult
    func rollbackNewNoteIfUnchanged(_ note: URL, expectedContent: String) -> Bool {
        guard let root,
              WorkspaceFiles.contains(note, in: root),
              ["md", "markdown"].contains(note.pathExtension.lowercased()),
              let current = try? String(contentsOf: note, encoding: .utf8),
              current == expectedContent else { return false }
        var info = Darwin.stat()
        guard note.path.withCString({ Darwin.lstat($0, &info) }) == 0,
              (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG) else { return false }
        do {
            try FileManager.default.removeItem(at: note)
            scheduleFilesystemMutationRefresh(parentFolders: [note.deletingLastPathComponent()])
            return true
        } catch {
            return false
        }
    }

    @discardableResult
    func newFolder(named enteredName: String, in parentFolder: URL? = nil) -> URL? {
        guard let root else {
            message = AppLanguage.current.text("Choose a notes folder before creating a folder.")
            return nil
        }

        let parent = (parentFolder ?? selected?.deletingLastPathComponent() ?? root).standardizedFileURL
        var parentInfo = Darwin.stat()
        guard (parent == root.standardizedFileURL || WorkspaceFiles.contains(parent, in: root)),
              parent.path.withCString({ Darwin.lstat($0, &parentInfo) }) == 0,
              (parentInfo.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR) else {
            message = AppLanguage.current.text("Choose a folder inside the selected directory.")
            return nil
        }

        let name = enteredName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != ".", name != "..", !name.hasPrefix("."),
              !name.contains("/"), !name.contains("\\"), !name.contains(":"),
              !name.contains("\0") else {
            message = AppLanguage.current.text("Enter a folder name without slashes or special path characters.")
            return nil
        }

        let destination = parent.appendingPathComponent(name, isDirectory: true).standardizedFileURL
        guard WorkspaceFiles.contains(destination, in: root) else {
            message = AppLanguage.current.text("Invalid folder path.")
            return nil
        }
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            message = AppLanguage.current.text("A file or folder with this name already exists.")
            return nil
        }

        do {
            try FileManager.default.createDirectory(
                at: destination,
                withIntermediateDirectories: false
            )
            scheduleFilesystemMutationRefresh(parentFolders: [parent])
            message = nil
            return destination
        } catch {
            message = "\(AppLanguage.current.text("Cannot create folder")): \(error.localizedDescription)"
            return nil
        }
    }

    /// A directory scope is valid only for a real, non-package directory inside
    /// the selected workspace. The workspace root itself is always a valid scope.
    func isSearchableWorkspaceDirectory(_ candidate: URL) -> Bool {
        guard let workspaceRoot = root else { return false }
        let directory = candidate.standardizedFileURL
        let rootURL = workspaceRoot.standardizedFileURL
        if directory == rootURL { return true }

        let rootPath = rootURL.path
        let canonicalRootPath = rootURL.resolvingSymlinksInPath().path
        guard WorkspaceFiles.fileStampIfContained(
            directory, inRootPath: rootPath, canonicalRootPath: canonicalRootPath
        ) != nil, !WorkspaceFiles.isOpaqueDocumentPackage(directory) else { return false }
        var info = Darwin.stat()
        return directory.path.withCString({ Darwin.lstat($0, &info) }) == 0
            && (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR)
    }

    /// Search the active workspace with the existing bounded Markdown body reader.
    /// Quick Open remains the file inventory; a folder scope filters that same
    /// projection and uses the folder as the containment root—never a second index.
    func searchWorkspace(
        _ query: String,
        within directory: URL? = nil,
        onPartial: (@MainActor (WorkspaceSearch.Result) -> Void)? = nil
    ) async -> WorkspaceSearch.Result {
        guard let workspaceRoot = root else { return WorkspaceSearch.Result() }
        let searchRoot = directory?.standardizedFileURL ?? workspaceRoot
        if let directory, !isSearchableWorkspaceDirectory(directory) {
            return WorkspaceSearch.Result()
        }
        let searchRootPath = searchRoot.standardizedFileURL.path
        let searchPrefix = searchRootPath.hasSuffix("/") ? searchRootPath : searchRootPath + "/"
        let isNestedScope = searchRoot.standardizedFileURL != workspaceRoot.standardizedFileURL

        if !globalFileIndexReady {
            let loadedFiles = files
            let currentNote = selected
            let partialEntries = await Task.detached(priority: .userInitiated) {
                let entries = NoteTreePresentation.quickOpenEntries(
                    loadedFiles,
                    prioritizedFiles: currentNote.map { [$0] } ?? []
                )
                return isNestedScope
                    ? entries.filter { $0.item.url.standardizedFileURL.path.hasPrefix(searchPrefix) }
                    : entries
            }.value
            guard !Task.isCancelled, root == workspaceRoot else {
                return WorkspaceSearch.Result()
            }

            if !partialEntries.isEmpty {
                let partialTask = Task.detached(priority: .userInitiated) {
                    WorkspaceSearch.search(
                        entries: partialEntries,
                        root: searchRoot,
                        query: query,
                        searchBodies: false,
                        limits: .init(files: 0, bytesPerFile: 0, totalBytes: 0, results: 20)
                    )
                }
                let partial = await withTaskCancellationHandler(operation: {
                    await partialTask.value
                }, onCancel: {
                    partialTask.cancel()
                })
                guard !Task.isCancelled, root == workspaceRoot else {
                    return WorkspaceSearch.Result()
                }
                if !partial.hits.isEmpty {
                    onPartial?(partial)
                }
            }
        }

        return await localWorkspaceSearch(
            query, workspaceRoot: workspaceRoot, searchRoot: searchRoot,
            searchPrefix: searchPrefix, isNestedScope: isNestedScope, searchBodies: true
        )
    }

    private func localWorkspaceSearch(
        _ query: String, workspaceRoot: URL, searchRoot: URL,
        searchPrefix: String, isNestedScope: Bool, searchBodies: Bool
    ) async -> WorkspaceSearch.Result {
        guard root == workspaceRoot,
              await ensureGlobalFileIndex(), !Task.isCancelled else {
            return WorkspaceSearch.Result()
        }
        // Reuse the complete-vault Quick Open projection; do not create another index.
        let entries = isNestedScope
            ? globalQuickOpenEntries.filter { $0.item.url.standardizedFileURL.path.hasPrefix(searchPrefix) }
            : globalQuickOpenEntries
        let currentNote = selected
        let currentDraft = draft
        let localTask = Task.detached(priority: .userInitiated) {
            WorkspaceSearch.search(
                entries: entries, root: searchRoot, query: query,
                draftURL: currentNote, draft: currentDraft,
                searchBodies: searchBodies
            )
        }
        let result = await withTaskCancellationHandler(operation: {
            await localTask.value
        }, onCancel: {
            localTask.cancel()
        })
        guard !Task.isCancelled, root == workspaceRoot else {
            return WorkspaceSearch.Result()
        }
        return result
    }

    func search() {
        // The local workspace remains searchable without the optional related-knowledge service.
        searchTask?.cancel()
        searchTask = nil
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        hits = []
        searchFailed = false
        guard !text.isEmpty else {
            searching = false
            searchStatus = ""
            return
        }

        searching = true
        searchStatus = AppLanguage.current.text("Searching…")
        searchTask = Task { [weak self] in
            guard let self else { return }
            let workspaceRoot = self.root
            let searchRoot = workspaceRoot ?? URL(fileURLWithPath: "/")
            let rootPath = searchRoot.standardizedFileURL.path
            let searchPrefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
            let local = await self.localWorkspaceSearch(
                text, workspaceRoot: searchRoot, searchRoot: searchRoot,
                searchPrefix: searchPrefix, isNestedScope: false, searchBodies: true
            )
            guard !Task.isCancelled,
                  self.query.trimmingCharacters(in: .whitespacesAndNewlines) == text,
                  self.root == workspaceRoot else { return }

            // Publish local matches immediately; the optional library request must
            // never hold workspace search behind its network timeout.
            self.hits = local.hits
            self.searchStatus = self.localSearchStatus(local, providerAvailable: nil)
            var providerAvailable = false
            do {
                let remote = try await self.libraryProvider.search(text, mode: "auto", limit: 30, excludeURI: nil)
                guard !Task.isCancelled,
                      self.query.trimmingCharacters(in: .whitespacesAndNewlines) == text,
                      self.root == workspaceRoot else { return }
                self.hits = WorkspaceSearch.merging(local: local.hits, remote: remote)
                providerAvailable = true
            } catch {
                guard !Task.isCancelled,
                      self.query.trimmingCharacters(in: .whitespacesAndNewlines) == text,
                      self.root == workspaceRoot else { return }
            }

            self.searchFailed = workspaceRoot == nil && !providerAvailable
            self.searchStatus = self.localSearchStatus(local, providerAvailable: providerAvailable)
            self.searching = false
            self.searchTask = nil
        }
    }

    private func localSearchStatus(_ local: WorkspaceSearch.Result, providerAvailable: Bool?) -> String {
        let language = AppLanguage.current
        let source = language.text(root == nil
            ? "Knowledge Library"
            : providerAvailable == true ? "Directory + Library" : "Directory")
        var status = "\(groupedHits.count) \(language.text("documents")) · \(source)"
        if providerAvailable == false { status += " · " + language.text("Library search unavailable") }
        if local.coverage.limited { status += " · " + language.text("Partial results") }
        if local.coverage.skippedFiles > 0 {
            status += " · \(local.coverage.skippedFiles) " + language.text("bodies not searched")
        }
        return status
    }

    private func requestMarkdownAnchor(
        _ fragment: String,
        note: URL,
        sectionID: Int? = nil
    ) {
        let clean = fragment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty || sectionID != nil else { return }
        markdownAnchorSequence &+= 1
        markdownAnchorRequest = MarkdownAnchorRequest(
            note: note.standardizedFileURL,
            fragment: clean,
            sectionID: sectionID,
            sequence: markdownAnchorSequence
        )
    }

    func requestMarkdownHeadingNavigation(_ heading: MarkdownOutlineHeading) {
        guard let selected else { return }
        requestMarkdownAnchor(
            heading.title,
            note: selected,
            sectionID: heading.sectionID
        )
    }

    func requestMarkdownLineNavigation(_ lineIndex: Int) {
        guard let selected,
              let sectionID = MarkdownOutline.previewSectionID(
                containingLineIndex: lineIndex, in: body
              ) else { return }
        requestMarkdownAnchor("", note: selected, sectionID: sectionID)
    }

    private func requestMarkdownAnchorIfNavigationStarted(_ fragment: String?, note: URL) {
        guard let fragment else { return }
        let target = note.standardizedFileURL
        guard selected?.standardizedFileURL == target
                || requestedNote?.standardizedFileURL == target
        else { return }
        requestMarkdownAnchor(fragment, note: target)
    }

    @discardableResult
    func openKnowledgeLink(
        _ target: String,
        onUnresolved: (() -> Void)? = nil
    ) -> Bool {
        let value = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return false }

        knowledgeLinkTask?.cancel()
        if let external = URL(string: value),
           ["http", "https"].contains(external.scheme?.lowercased() ?? "") {
            openSourceLink(external)
            return true
        }
        guard let root, let selected else {
            if let onUnresolved { onUnresolved() }
            else { message = AppLanguage.current.text("Link target not available or is ambiguous in this directory.") }
            return false
        }

        if value.hasPrefix("#"),
           ["md", "markdown"].contains(selected.pathExtension.lowercased()),
           let fragment = WorkspaceFiles.knowledgeFragment(in: value) {
            requestMarkdownAnchor(fragment, note: selected)
            message = nil
            return true
        }

        // Exact relative/root paths remain immediate. Basename fallback must only
        // use a complete vault candidate set; a partially expanded sidebar can
        // otherwise make an ambiguous basename look unique.
        let candidates = globalFileIndexReady ? globalLinkCandidates.markdownFiles : []
        let candidateBasenames = globalFileIndexReady ? globalLinkCandidates.byBasename : [:]
        if let resolved = WorkspaceFiles.resolveLinkedTarget(
            value,
            from: selected,
            in: root,
            candidates: candidates,
            candidateBasenames: candidateBasenames
        ) {
            openResolvedKnowledgeLink(value, resolved: resolved)
            return true
        }

        guard !globalFileIndexReady else {
            if let onUnresolved { onUnresolved() }
            else { message = AppLanguage.current.text("Link target not available or is ambiguous in this directory.") }
            return false
        }

        let sourceNote = selected
        message = AppLanguage.current.text("Scanning files…")
        knowledgeLinkTask = Task { [weak self] in
            guard let self else { return }
            let indexReady = await self.ensureGlobalFileIndex()
            guard !Task.isCancelled,
                  self.root == root,
                  self.selected == sourceNote else { return }
            guard indexReady else {
                if let onUnresolved { onUnresolved() }
                else { self.message = AppLanguage.current.text("Link target not available or is ambiguous in this directory.") }
                return
            }

            let candidateIndex = self.globalLinkCandidates
            guard let resolved = WorkspaceFiles.resolveLinkedTarget(
                value,
                from: sourceNote,
                in: root,
                candidates: candidateIndex.markdownFiles,
                candidateBasenames: candidateIndex.byBasename
            ) else {
                if let onUnresolved { onUnresolved() }
                else { self.message = AppLanguage.current.text("Link target not available or is ambiguous in this directory.") }
                return
            }

            self.message = nil
            self.openResolvedKnowledgeLink(value, resolved: resolved)
        }
        return true
    }

    private func openResolvedKnowledgeLink(_ value: String, resolved: URL) {
        let linkURL = URL(string: value)
        let isPDF = resolved.pathExtension.lowercased() == "pdf"
        let anchor = isPDF ? linkURL.flatMap(PDFPageReference.anchor(from:)) : nil
        let page = isPDF ? anchor?.page ?? linkURL.flatMap(PDFPageReference.page(from:)) : nil
        let fragment = isPDF ? nil : WorkspaceFiles.knowledgeFragment(in: value)
        openFile(resolved, pdfPage: page, pdfAnchor: anchor)
        requestMarkdownAnchorIfNavigationStarted(fragment, note: resolved)
    }

    /// Markdown preview and relationship panels use the same resolver, fallback
    /// index, Markdown heading navigation and PDF anchor handling.
    func openInternalLink(
        _ url: URL,
        onUnresolved: (() -> Void)? = nil
    ) -> Bool {
        guard url.scheme == nil || url.isFileURL else { return false }
        return openKnowledgeLink(url.relativeString, onUnresolved: onUnresolved)
    }

    /// Only owned regular files and real directories inside the active vault
    /// may be renamed or moved to Finder Trash.
    func canManage(_ item: URL) -> Bool {
        guard let root, WorkspaceFiles.contains(item, in: root) else { return false }
        var info = Darwin.stat()
        guard item.path.withCString({ Darwin.lstat($0, &info) }) == 0 else { return false }
        return [mode_t(S_IFREG), mode_t(S_IFDIR)].contains(info.st_mode & mode_t(S_IFMT))
    }

    private func isInside(_ url: URL?, item: URL) -> Bool {
        guard let url else { return false }
        return url == item || url.path.hasPrefix(item.path + "/")
    }

    /// Returns the actual macOS Trash destination, which can be restored by
    /// Finder. Never call removeItem for user-owned documents.
    @discardableResult
    func moveToTrash(_ item: URL, navigationDecision: UnsavedNoteDecision? = nil) -> URL? {
        guard fileOperationInProgress == nil else {
            message = AppLanguage.current.text("Another file operation is still in progress.")
            return nil
        }
        let target = item.standardizedFileURL
        guard canManage(target) else {
            message = AppLanguage.current.text("Only existing files inside the notes folder can be moved to Trash.")
            return nil
        }
        var targetInfo = Darwin.stat()
        guard target.path.withCString({ Darwin.lstat($0, &targetInfo) }) == 0 else {
            message = AppLanguage.current.text("The original file is no longer available.")
            return nil
        }
        let targetIsDirectory = (targetInfo.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR)
        let affectsCurrent = isInside(selected, item: target)
            || isInside(previewPDF, item: target)
            || isInside(previewImage, item: target)
        if affectsCurrent && !confirmLeavingNote(decision: navigationDecision) { return nil }

        do {
            var destination: NSURL?
            try FileManager.default.trashItem(at: target, resultingItemURL: &destination)
            if affectsCurrent || isInside(requestedNote, item: target) {
                cancelNoteLoad()
                previewTask?.cancel()
                autoSaveTask?.cancel()
                autoSavePending = false
                selected = nil
                previewPDF = nil
                previewImage = nil
                draft = ""
                baseline = ""
                savedFileStamp = nil
                externalTitle = nil
                externalBody = nil
                previewSource = nil
                activeMatch = nil
            }
            if let previous = UserDefaults.standard.string(forKey: "PKSNotesLastOpenedMarkdown"),
               isInside(URL(fileURLWithPath: previous), item: target) {
                UserDefaults.standard.removeObject(forKey: "PKSNotesLastOpenedMarkdown")
            }
            if let root {
                NoteNavigationStore.removePath(target, in: root)
                reloadNavigationPreferences()
            }
            if targetIsDirectory { discardLoadedSubtree(target) }
            scheduleFilesystemMutationRefresh(
                parentFolders: [target.deletingLastPathComponent()]
            )
            message = nil
            return destination as URL?
        } catch {
            message = "\(AppLanguage.current.text("Could not move to Trash")): \(error.localizedDescription)"
            return nil
        }
    }

    /// Rename in-place without changing the original file type or moving it
    /// outside the selected workspace. For folders, rebase an open descendant.
    @discardableResult
    func renameItem(_ item: URL, to enteredName: String,
                    navigationDecision: UnsavedNoteDecision? = nil) async -> URL? {
        let target = item.standardizedFileURL
        guard canManage(target) else {
            message = AppLanguage.current.text("Only existing files inside the notes folder can be renamed.")
            return nil
        }
        let stem = enteredName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !stem.isEmpty, stem != ".", stem != "..", !stem.hasPrefix("."),
              !stem.contains("/"), !stem.contains("\\"), !stem.contains(":"),
              !stem.contains("\0") else {
            message = AppLanguage.current.text("Enter a filename without slashes or special path characters.")
            return nil
        }
        let isFolder = (try? target.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
        let suffix = isFolder || target.pathExtension.isEmpty ? "" : "." + target.pathExtension
        let bareName = !suffix.isEmpty && stem.lowercased().hasSuffix(suffix.lowercased())
            ? String(stem.dropLast(suffix.count)) : stem
        guard !bareName.isEmpty else { message = AppLanguage.current.text("Enter a valid filename."); return nil }
        let destination = target.deletingLastPathComponent()
            .appendingPathComponent(bareName + suffix).standardizedFileURL
        guard let root, WorkspaceFiles.contains(destination, in: root) else {
            message = AppLanguage.current.text("The new name is outside the notes folder."); return nil
        }
        if destination == target { return target }
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            message = AppLanguage.current.text("A file or folder with this name already exists."); return nil
        }
        let oldSelected = selected
        let oldPDF = previewPDF
        let oldImage = previewImage
        let oldRequested = requestedNote
        let oldDraftRevision = draftRevision
        let affected = isInside(oldSelected, item: target)
            || isInside(oldPDF, item: target)
            || isInside(oldImage, item: target)
            || isInside(oldRequested, item: target)
        if affected && !confirmLeavingNote(decision: navigationDecision) { return nil }
        if !affected && isDirty {
            save()
            guard !isDirty else { return nil }
        }
        guard fileOperationInProgress == nil else {
            message = AppLanguage.current.text("Another file operation is still in progress.")
            return nil
        }
        fileOperationInProgress = target
        defer {
            if fileOperationInProgress?.standardizedFileURL == target {
                fileOperationInProgress = nil
            }
        }
        invalidateGlobalFileIndex()
        guard await ensureGlobalFileIndex(), self.root == root else {
            message = AppLanguage.current.text("The file changed while preparing the path change. Try again.")
            return nil
        }
        let candidateFiles = globalLinkCandidates.markdownFiles
        let candidateBasenames = globalLinkCandidates.byBasename
        let ownLinkRepair: WorkspaceLinkRelocation.Prepared?
        do {
            ownLinkRepair = isFolder ? nil
                : try await WorkspaceLinkRelocation.prepare(
                    from: target,
                    to: destination,
                    root: root,
                    markdownFiles: candidateFiles,
                    candidateBasenames: candidateBasenames
                )
        } catch {
            message = "\(AppLanguage.current.text("Could not prepare path change")): \(error.localizedDescription)"
            return nil
        }
        let relatedLinkRepair: WorkspaceLinkRelocation.RelatedPlan
        do {
            relatedLinkRepair = try await WorkspaceLinkRelocation.prepareRelatedSources(
                from: target,
                to: destination,
                movingIsDirectory: isFolder,
                root: root,
                markdownFiles: candidateFiles,
                candidateBasenames: candidateBasenames
            )
        } catch {
            message = "\(AppLanguage.current.text("Could not prepare path change")): \(error.localizedDescription)"
            return nil
        }
        let selectedRelatedEdit = oldSelected.flatMap { selected in
            relatedLinkRepair.edits.first {
                $0.source.standardizedFileURL == selected.standardizedFileURL
            }
        }
        guard selected == oldSelected, previewPDF == oldPDF, previewImage == oldImage,
              requestedNote == oldRequested,
              (!affected || draftRevision == oldDraftRevision),
              (selectedRelatedEdit == nil || (!isDirty && draftRevision == oldDraftRevision)),
              ownLinkRepair.map({ WorkspaceLinkRelocation.sourceIsCurrent($0, at: target) }) ?? true,
              WorkspaceLinkRelocation.relatedSourcesAreCurrent(relatedLinkRepair) else {
            message = selectedRelatedEdit != nil && isDirty
                ? AppLanguage.current.text("Save or resolve the current note before changing this path because one of its links must be updated.")
                : AppLanguage.current.text("The file changed while preparing the path change. Try again.")
            return nil
        }

        func rebased(_ url: URL?) -> URL? {
            guard let url, isInside(url, item: target) else { return nil }
            if url == target { return destination }
            return destination.appendingPathComponent(String(url.path.dropFirst(target.path.count + 1)))
        }

        do {
            try FileManager.default.moveItem(at: target, to: destination)
            let repaired = ownLinkRepair.map { WorkspaceLinkRelocation.apply($0, to: destination) }
            let relatedRepaired = WorkspaceLinkRelocation.apply(relatedLinkRepair)
            if relatedRepaired, !affected, let edit = selectedRelatedEdit,
               selected?.standardizedFileURL == edit.source.standardizedFileURL,
               draft == edit.original, baseline == edit.original {
                autoSaveTask?.cancel()
                baseline = edit.updated
                draft = edit.updated
                autoSaveTask?.cancel()
                autoSavePending = false
                savedFileStamp = WorkspaceFiles.fileStamp(edit.destination)
            }
            if let newSelected = rebased(oldSelected) ?? rebased(oldRequested) {
                loadNote(newSelected)
            } else if let newPDF = rebased(oldPDF) {
                previewPDF = newPDF
            } else if let newImage = rebased(oldImage) {
                previewImage = newImage
            }
            if let previous = UserDefaults.standard.string(forKey: "PKSNotesLastOpenedMarkdown"),
               let renamed = rebased(URL(fileURLWithPath: previous)) {
                UserDefaults.standard.set(renamed.path, forKey: "PKSNotesLastOpenedMarkdown")
            }
            NoteNavigationStore.replacePath(target, with: destination, in: root)
            PDFReadingPositionStore.replacePath(target, with: destination)
            reloadNavigationPreferences()
            if isFolder {
                // Directory rename rebases every descendant identity, so retain
                // the conservative full refresh for correctness.
                refresh()
            } else {
                scheduleFilesystemMutationRefresh(
                    parentFolders: [target.deletingLastPathComponent()]
                )
            }
            let skippedLinkSources = relatedLinkRepair.skippedCloudFiles
                + relatedLinkRepair.skippedUnavailableFiles
            if repaired == false || !relatedRepaired || relatedLinkRepair.skippedAmbiguousLinks > 0 {
                message = AppLanguage.current.text("Path changed, but some related links could not be preserved. Review affected notes.")
            } else if skippedLinkSources > 0 {
                message = "\(AppLanguage.current.text("Path changed. Some cloud-only or unavailable notes were not checked for links.")) (\(skippedLinkSources))"
            } else if ownLinkRepair != nil || !relatedLinkRepair.edits.isEmpty {
                message = AppLanguage.current.text("Path changed and related links were updated.")
            } else {
                message = nil
            }
            return destination
        } catch {
            message = "\(AppLanguage.current.text("Could not rename file")): \(error.localizedDescription)"
            return nil
        }
    }

    @discardableResult
    func copyItem(_ item: URL, to directory: URL) async -> URL? {
        let target = item.standardizedFileURL
        let folder = directory.standardizedFileURL
        guard canManage(target), let root,
              (folder == root.standardizedFileURL || WorkspaceFiles.contains(folder, in: root)) else {
            message = AppLanguage.current.text("Choose a destination inside the notes folder."); return nil
        }
        var info = Darwin.stat()
        guard folder.path.withCString({ Darwin.lstat($0, &info) }) == 0,
              (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR) else {
            message = AppLanguage.current.text("Choose an existing destination folder."); return nil
        }
        var targetInfo = Darwin.stat()
        guard target.path.withCString({ Darwin.lstat($0, &targetInfo) }) == 0 else {
            message = AppLanguage.current.text("The original item is no longer available."); return nil
        }
        let targetIsDirectory = (targetInfo.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR)
        if targetIsDirectory && (folder == target || folder.path.hasPrefix(target.path + "/")) {
            message = AppLanguage.current.text("A folder cannot be copied inside itself."); return nil
        }

        let destination = folder.appendingPathComponent(target.lastPathComponent).standardizedFileURL
        guard destination != target, !FileManager.default.fileExists(atPath: destination.path) else {
            message = AppLanguage.current.text("The destination already contains an item with this name."); return nil
        }

        let selectedInsideCopy = isInside(selected, item: target)
        if selectedInsideCopy && isDirty {
            save()
            guard !isDirty else { return nil }
        }
        guard fileOperationInProgress == nil else {
            message = AppLanguage.current.text("Another file operation is still in progress.")
            return nil
        }
        fileOperationInProgress = target
        defer {
            if fileOperationInProgress?.standardizedFileURL == target {
                fileOperationInProgress = nil
            }
        }

        if !targetIsDirectory {
            guard !Task.isCancelled else { return nil }
            do {
                // A single iCloud file may be a dataless placeholder. Materialize
                // the selected source before FileManager copies its contents.
                try await WorkspaceFiles.hydrateUbiquitousItemIfNeeded(target)
                try Task.checkCancellation()
            } catch is CancellationError {
                return nil
            } catch {
                let failure = AppLanguage.current.text("Could not copy item")
                message = "\(failure): \(error.localizedDescription)"
                return nil
            }

            guard self.root?.standardizedFileURL == root.standardizedFileURL,
                  WorkspaceFiles.contains(target, in: root) else {
                message = AppLanguage.current.text("The original item is no longer available.")
                return nil
            }
            var hydratedTargetInfo = Darwin.stat()
            guard target.path.withCString({ Darwin.lstat($0, &hydratedTargetInfo) }) == 0,
                  (hydratedTargetInfo.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG) else {
                message = AppLanguage.current.text("The original item is no longer available.")
                return nil
            }
        }

        let selectedBeforeCopy = selected
        let draftRevisionBeforeCopy = draftRevision
        let isMarkdown = ["md", "markdown"].contains(target.pathExtension.lowercased())
        var directRepair: WorkspaceLinkRelocation.Prepared?
        var folderRepair: WorkspaceLinkRelocation.RelatedPlan?

        if targetIsDirectory || isMarkdown {
            invalidateGlobalFileIndex()
            guard await ensureGlobalFileIndex(), self.root == root else {
                message = AppLanguage.current.text("The file changed while preparing the file operation. Try again.")
                return nil
            }
            let candidateFiles = globalLinkCandidates.markdownFiles
            let candidateBasenames = globalLinkCandidates.byBasename
            if targetIsDirectory {
                do {
                    folderRepair = try await WorkspaceLinkRelocation.prepareCopiedSources(
                        from: target,
                        to: destination,
                        root: root,
                        markdownFiles: candidateFiles,
                        candidateBasenames: candidateBasenames
                    )
                } catch {
                    message = "\(AppLanguage.current.text("Could not prepare file operation")): \(error.localizedDescription)"
                    return nil
                }
            } else {
                do {
                    directRepair = try await WorkspaceLinkRelocation.prepare(
                        from: target,
                        to: destination,
                        root: root,
                        markdownFiles: candidateFiles,
                        candidateBasenames: candidateBasenames
                    )
                } catch {
                    message = "\(AppLanguage.current.text("Could not prepare file operation")): \(error.localizedDescription)"
                    return nil
                }
            }
        }

        guard selected == selectedBeforeCopy,
              (!selectedInsideCopy || draftRevision == draftRevisionBeforeCopy),
              directRepair.map({ WorkspaceLinkRelocation.sourceIsCurrent($0, at: target) }) ?? true,
              folderRepair.map(WorkspaceLinkRelocation.relatedSourcesAreCurrent) ?? true else {
            message = AppLanguage.current.text("The file changed while preparing the file operation. Try again.")
            return nil
        }

        let copyError = await Task.detached(priority: .userInitiated) { () -> String? in
            do {
                try FileManager.default.copyItem(at: target, to: destination)
                return nil
            } catch {
                return error.localizedDescription
            }
        }.value
        if let copyError {
            message = "\(AppLanguage.current.text("Could not copy item")): \(copyError)"
            return nil
        }

        let directRepaired = directRepair.map { WorkspaceLinkRelocation.apply($0, to: destination) }
        let folderRepaired = folderRepair.map(WorkspaceLinkRelocation.apply)
        scheduleFilesystemMutationRefresh(parentFolders: [folder])

        let skippedLinkSources = (folderRepair?.skippedCloudFiles ?? 0)
            + (folderRepair?.skippedUnavailableFiles ?? 0)
        if directRepaired == false || folderRepaired == false {
            message = AppLanguage.current.text("Copied, but some links could not be preserved. Review the copy.")
        } else if skippedLinkSources > 0 {
            message = "\(AppLanguage.current.text("Copied. Some cloud-only or unavailable notes were not checked for relative links.")) (\(skippedLinkSources))"
        } else if directRepair != nil || !(folderRepair?.edits.isEmpty ?? true) {
            message = AppLanguage.current.text("Copied and related links were updated.")
        } else {
            message = nil
        }
        return destination
    }

    @discardableResult
    func moveItem(_ item: URL, to directory: URL,
                  navigationDecision: UnsavedNoteDecision? = nil) async -> URL? {
        let target = item.standardizedFileURL
        let folder = directory.standardizedFileURL
        guard canManage(target), let root,
              (folder == root.standardizedFileURL || WorkspaceFiles.contains(folder, in: root)) else {
            message = AppLanguage.current.text("Choose a destination inside the notes folder."); return nil
        }
        var info = Darwin.stat()
        guard folder.path.withCString({ Darwin.lstat($0, &info) }) == 0,
              (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR) else {
            message = AppLanguage.current.text("Choose an existing destination folder."); return nil
        }
        var targetInfo = Darwin.stat()
        guard target.path.withCString({ Darwin.lstat($0, &targetInfo) }) == 0 else {
            message = AppLanguage.current.text("The original item is no longer available."); return nil
        }
        let targetIsDirectory = (targetInfo.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR)
        if targetIsDirectory && (folder == target || folder.path.hasPrefix(target.path + "/")) {
            message = AppLanguage.current.text("A folder cannot be moved inside itself."); return nil
        }

        let destination = folder.appendingPathComponent(target.lastPathComponent).standardizedFileURL
        if destination == target { return target }
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            message = AppLanguage.current.text("The destination already contains an item with this name."); return nil
        }

        let oldSelected = selected
        let oldPDF = previewPDF
        let oldImage = previewImage
        let oldRequested = requestedNote
        let oldDraftRevision = draftRevision
        let affected = isInside(oldSelected, item: target)
            || isInside(oldPDF, item: target)
            || isInside(oldImage, item: target)
            || isInside(oldRequested, item: target)
        if affected && !confirmLeavingNote(decision: navigationDecision) { return nil }
        if !affected && isDirty {
            save()
            guard !isDirty else { return nil }
        }
        guard fileOperationInProgress == nil else {
            message = AppLanguage.current.text("Another file operation is still in progress.")
            return nil
        }
        fileOperationInProgress = target
        defer {
            if fileOperationInProgress?.standardizedFileURL == target {
                fileOperationInProgress = nil
            }
        }
        invalidateGlobalFileIndex()
        guard await ensureGlobalFileIndex(), self.root == root else {
            message = AppLanguage.current.text("The file changed while preparing the path change. Try again.")
            return nil
        }
        let candidateFiles = globalLinkCandidates.markdownFiles
        let candidateBasenames = globalLinkCandidates.byBasename
        let ownLinkRepair: WorkspaceLinkRelocation.Prepared?
        do {
            ownLinkRepair = targetIsDirectory ? nil
                : try await WorkspaceLinkRelocation.prepare(
                    from: target,
                    to: destination,
                    root: root,
                    markdownFiles: candidateFiles,
                    candidateBasenames: candidateBasenames
                )
        } catch {
            message = "\(AppLanguage.current.text("Could not prepare path change")): \(error.localizedDescription)"
            return nil
        }
        let relatedLinkRepair: WorkspaceLinkRelocation.RelatedPlan
        do {
            relatedLinkRepair = try await WorkspaceLinkRelocation.prepareRelatedSources(
                from: target,
                to: destination,
                movingIsDirectory: targetIsDirectory,
                root: root,
                markdownFiles: candidateFiles,
                candidateBasenames: candidateBasenames
            )
        } catch {
            message = "\(AppLanguage.current.text("Could not prepare path change")): \(error.localizedDescription)"
            return nil
        }
        let selectedRelatedEdit = oldSelected.flatMap { selected in
            relatedLinkRepair.edits.first {
                $0.source.standardizedFileURL == selected.standardizedFileURL
            }
        }
        guard selected == oldSelected, previewPDF == oldPDF, previewImage == oldImage,
              requestedNote == oldRequested,
              (!affected || draftRevision == oldDraftRevision),
              (selectedRelatedEdit == nil || (!isDirty && draftRevision == oldDraftRevision)),
              ownLinkRepair.map({ WorkspaceLinkRelocation.sourceIsCurrent($0, at: target) }) ?? true,
              WorkspaceLinkRelocation.relatedSourcesAreCurrent(relatedLinkRepair) else {
            message = selectedRelatedEdit != nil && isDirty
                ? AppLanguage.current.text("Save or resolve the current note before changing this path because one of its links must be updated.")
                : AppLanguage.current.text("The file changed while preparing the path change. Try again.")
            return nil
        }

        func rebased(_ url: URL?) -> URL? {
            guard let url, isInside(url, item: target) else { return nil }
            if url == target { return destination }
            return destination.appendingPathComponent(String(url.path.dropFirst(target.path.count + 1)))
        }

        do {
            try FileManager.default.moveItem(at: target, to: destination)
            let repaired = ownLinkRepair.map { WorkspaceLinkRelocation.apply($0, to: destination) }
            let relatedRepaired = WorkspaceLinkRelocation.apply(relatedLinkRepair)
            if relatedRepaired, !affected, let edit = selectedRelatedEdit,
               selected?.standardizedFileURL == edit.source.standardizedFileURL,
               draft == edit.original, baseline == edit.original {
                autoSaveTask?.cancel()
                baseline = edit.updated
                draft = edit.updated
                autoSaveTask?.cancel()
                autoSavePending = false
                savedFileStamp = WorkspaceFiles.fileStamp(edit.destination)
            }
            if let newSelected = rebased(oldSelected) ?? rebased(oldRequested) {
                loadNote(newSelected)
            } else if let newPDF = rebased(oldPDF) {
                previewPDF = newPDF
            } else if let newImage = rebased(oldImage) {
                previewImage = newImage
            }
            if let previous = UserDefaults.standard.string(forKey: "PKSNotesLastOpenedMarkdown"),
               let moved = rebased(URL(fileURLWithPath: previous)) {
                UserDefaults.standard.set(moved.path, forKey: "PKSNotesLastOpenedMarkdown")
            }
            NoteNavigationStore.replacePath(target, with: destination, in: root)
            PDFReadingPositionStore.replacePath(target, with: destination)
            reloadNavigationPreferences()
            if targetIsDirectory {
                // Directory moves recursively rebase descendant paths; do not
                // maintain a second in-memory path authority for that case.
                refresh()
            } else {
                scheduleFilesystemMutationRefresh(
                    parentFolders: [target.deletingLastPathComponent(), folder]
                )
            }
            let skippedLinkSources = relatedLinkRepair.skippedCloudFiles
                + relatedLinkRepair.skippedUnavailableFiles
            if repaired == false || !relatedRepaired || relatedLinkRepair.skippedAmbiguousLinks > 0 {
                message = AppLanguage.current.text("Path changed, but some related links could not be preserved. Review affected notes.")
            } else if skippedLinkSources > 0 {
                message = "\(AppLanguage.current.text("Path changed. Some cloud-only or unavailable notes were not checked for links.")) (\(skippedLinkSources))"
            } else if ownLinkRepair != nil || !relatedLinkRepair.edits.isEmpty {
                message = AppLanguage.current.text("Path changed and related links were updated.")
            } else {
                message = nil
            }
            return destination
        } catch {
            message = "\(AppLanguage.current.text("Could not move item")): \(error.localizedDescription)"
            return nil
        }
    }

    func revealInFinder(_ file: URL) {
        guard file.isFileURL, FileManager.default.fileExists(atPath: file.path) else {
            message = AppLanguage.current.text("The original file is not available locally.")
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([file])
    }

    func openInDefaultApp(_ file: URL) {
        guard file.isFileURL, FileManager.default.fileExists(atPath: file.path) else {
            message = AppLanguage.current.text("The original file is not available locally.")
            return
        }
        if NSWorkspace.shared.open(file) {
            message = "\(AppLanguage.current.text("Opened with default app")): \(file.lastPathComponent)"
        } else {
            message = "\(AppLanguage.current.text("No application could open")) \(file.lastPathComponent)."
        }
    }

    func openSourceLink(_ url: URL) {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return }
        NSWorkspace.shared.open(url)
    }

    func importClipboardImage() -> String? {
        guard root != nil, selected != nil else { return nil }
        let pasteboard = NSPasteboard.general
        let image: NSImage?
        if let data = pasteboard.data(forType: .png) {
            image = NSImage(data: data)
        } else {
            image = NSImage(pasteboard: pasteboard)
        }
        guard let image else { return nil }
        return importImage(image, stem: "pasted-image", altText: "Pasted image")
    }

    func importImage(from sourceURL: URL) -> String? {
        guard root != nil, selected != nil, sourceURL.isFileURL else { return nil }
        let acquiredScope = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if acquiredScope { sourceURL.stopAccessingSecurityScopedResource() }
        }
        guard let data = try? Data(contentsOf: sourceURL),
              let image = NSImage(data: data) else { return nil }
        return importImage(image, stem: "image", altText: "Image")
    }

    private func importImage(_ image: NSImage, stem: String, altText: String) -> String? {
        guard let root, let selected,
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
        scheduleFilesystemMutationRefresh(parentFolders: [parent, attachmentFolder])
        return "![\(altText)](\(relative))"
    }

    func copySource(_ value: String) {
        NSPasteboard.general.clearContents()
        if !NSPasteboard.general.setString(value, forType: .string) {
            message = AppLanguage.current.text("Unable to copy source location.")
        }
    }

    func openResult(_ hit: SearchHit) {
        cancelPendingLibraryWorkspaceOpen()
        if let file = hit.localFileURL {
            if let root, WorkspaceFiles.contains(file, in: root) {
                if ["md", "markdown"].contains(file.pathExtension.lowercased()) {
                    if selected != file || requestedNote != nil {
                        openFile(file)
                        if requestedNote == file { pendingMatch = hit }
                    } else {
                        activeMatch = hit
                        matchedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
                        matchJumpSequence &+= 1
                    }
                } else {
                    openFile(file)
                }
            } else {
                openLibrarySearchResult(file, source: hit)
            }
            return
        }
        if let webURL = hit.webURL {
            cancelPendingLibraryWorkspaceOpen()
            NSWorkspace.shared.open(webURL)
            return
        }
        cancelPendingLibraryWorkspaceOpen()
        message = AppLanguage.current.resolved == .simplifiedChinese
            ? "该搜索结果没有可离线访问的本地文件"
            : "This search result has no local file available offline."
    }
}
