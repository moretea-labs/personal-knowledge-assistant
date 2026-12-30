import Darwin
import Foundation

struct LeafspanSearchFileStamp: Equatable, Sendable {
    let device: UInt64
    let inode: UInt64
    let size: Int64
    let modificationSeconds: Int64
    let modificationNanoseconds: Int64
    let changeSeconds: Int64
    let changeNanoseconds: Int64
    let isDataless: Bool
}

enum LeafspanSearchFileAccess {
    private static func normalizedFolderPrefix(_ path: String) -> String {
        if path == "/" { return "/" }
        return path.hasSuffix("/") ? path : path + "/"
    }

    static func fileStampIfContained(
        _ candidate: URL,
        inRootPath rootPath: String,
        canonicalRootPath: String
    ) -> LeafspanSearchFileStamp? {
        let path = candidate.standardizedFileURL.path
        let rootPrefix = normalizedFolderPrefix(rootPath)
        let relativeSubstring: Substring
        if path.hasPrefix(rootPrefix) {
            relativeSubstring = path.dropFirst(rootPrefix.count)
        } else {
            let canonicalPrefix = normalizedFolderPrefix(canonicalRootPath)
            guard canonicalPrefix != rootPrefix, path.hasPrefix(canonicalPrefix) else {
                return nil
            }
            relativeSubstring = path.dropFirst(canonicalPrefix.count)
        }
        let components = Array(relativeSubstring.split(separator: "/"))
        guard !components.isEmpty else { return nil }

        var cursorPath = canonicalRootPath
        if cursorPath != "/" && cursorPath.hasSuffix("/") {
            cursorPath.removeLast()
        }
        cursorPath.reserveCapacity(canonicalRootPath.count + relativeSubstring.count + 1)
        var finalStamp: LeafspanSearchFileStamp?
        for (index, component) in components.enumerated() {
            if cursorPath == "/" {
                cursorPath.append(contentsOf: component)
            } else {
                cursorPath.append("/")
                cursorPath.append(contentsOf: component)
            }
            var info = Darwin.stat()
            guard cursorPath.withCString({ Darwin.lstat($0, &info) }) == 0,
                  (info.st_mode & mode_t(S_IFMT)) != mode_t(S_IFLNK) else {
                return nil
            }
            guard index == components.count - 1 else { continue }
            finalStamp = LeafspanSearchFileStamp(
                device: UInt64(info.st_dev),
                inode: UInt64(info.st_ino),
                size: Int64(info.st_size),
                modificationSeconds: Int64(info.st_mtimespec.tv_sec),
                modificationNanoseconds: Int64(info.st_mtimespec.tv_nsec),
                changeSeconds: Int64(info.st_ctimespec.tv_sec),
                changeNanoseconds: Int64(info.st_ctimespec.tv_nsec),
                isDataless: (info.st_flags & UInt32(SF_DATALESS)) != 0
            )
        }
        return finalStamp
    }

    static func isDataless(_ url: URL) -> Bool {
        var info = Darwin.stat()
        guard url.path.withCString({ Darwin.lstat($0, &info) }) == 0 else {
            return false
        }
        return (info.st_flags & UInt32(SF_DATALESS)) != 0
    }

    static func readLocalData(_ url: URL, maxBytes: Int) -> Data? {
        guard maxBytes > 0 else { return nil }
        let descriptor = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { return nil }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(descriptor, &info) == 0,
              info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              info.st_flags & UInt32(SF_DATALESS) == 0,
              info.st_size <= maxBytes,
              let data = try? file.read(upToCount: maxBytes + 1),
              data.count <= maxBytes else {
            return nil
        }
        return data
    }

    static func resolveLeafnoteDescriptorURL(
        for packageURL: URL,
        fileManager: FileManager = .default
    ) -> URL? {
        let manifestURL = packageURL.appendingPathComponent("manifest.json", isDirectory: false)
        var info = Darwin.stat()
        if manifestURL.path.withCString({ Darwin.lstat($0, &info) }) == 0 {
            return manifestURL
        }
        // Evicted canonical manifest.json must not fall back to a stale legacy document.json.
        if LeafspanCloudFileInspector.hasEvictedPlaceholder(at: manifestURL, fileManager: fileManager) {
            return nil
        }
        return packageURL.appendingPathComponent("document.json", isDirectory: false)
    }

    static func readLeafnoteDescriptor(
        _ descriptorURL: URL,
        maxBytes: Int
    ) -> (descriptor: LeafspanInkDocumentDescriptor, bytes: Int)? {
        guard let raw = readLocalData(descriptorURL, maxBytes: maxBytes) else {
            return nil
        }
        let payload = raw.starts(with: [0xEF, 0xBB, 0xBF]) ? Data(raw.dropFirst(3)) : raw
        guard let decoded = try? JSONDecoder().decode(LeafspanInkDocumentDescriptor.self, from: payload) else {
            return nil
        }
        return (decoded, raw.count)
    }

    static func readLocalMarkdown(_ url: URL, maxBytes: Int) -> (text: String, bytes: Int)? {
        guard let data = readLocalData(url, maxBytes: maxBytes),
              case .success(let decoded) = LeafspanTextEncodingPolicy.decode(data) else {
            return nil
        }
        return (decoded.textNormalizedLF, data.count)
    }

    static func readWorkspaceMarkdown(
        at url: URL,
        workspaceRoot: URL?,
        maxFileBytes: Int,
        customReader: (@Sendable (URL) -> String?)?
    ) -> String? {
        guard maxFileBytes > 0 else { return nil }
        let targetURL = url.standardizedFileURL
        if let workspaceRoot {
            guard case .success = LeafspanPathSecurity.validateContainedURL(
                targetURL,
                in: workspaceRoot,
                allowSymlinks: false
            ) else {
                return nil
            }
        }

        var info = Darwin.stat()
        guard targetURL.path.withCString({ Darwin.lstat($0, &info) }) == 0,
              (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
              (info.st_flags & UInt32(SF_DATALESS)) == 0,
              info.st_size <= Int64(maxFileBytes),
              !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: targetURL) else {
            return nil
        }

        if let customReader {
            return customReader(url)
        }
        return readLocalMarkdown(targetURL, maxBytes: maxFileBytes)?.text
    }
}

/// Safe, non-hydrating reader extracting OCR & diagram searchable text from local `.leafnote` bundles.
public enum LeafspanHandwrittenSearchReader {
    /// Returns sanitized plain searchable text from a local `.leafnote` package descriptor,
    /// skipping symbolic links, evicted iCloud placeholders, dataless files, and oversized manifests.
    public static func searchableText(
        atPackageURL packageURL: URL,
        maxBytes: Int = 512 * 1024
    ) -> String? {
        guard maxBytes > 0,
              !LeafspanPathSecurity.isSymbolicLink(at: packageURL),
              !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: packageURL),
              !LeafspanCloudFileInspector.isDataless(packageURL) else {
            return nil
        }
        var packageInfo = Darwin.stat()
        guard packageURL.path.withCString({ Darwin.lstat($0, &packageInfo) }) == 0,
              (packageInfo.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR),
              let descriptorURL = LeafspanSearchFileAccess.resolveLeafnoteDescriptorURL(for: packageURL),
              let loaded = LeafspanSearchFileAccess.readLeafnoteDescriptor(descriptorURL, maxBytes: maxBytes) else {
            return nil
        }
        let text = loaded.descriptor.searchableText
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        return text.isEmpty ? nil : text
    }
}
