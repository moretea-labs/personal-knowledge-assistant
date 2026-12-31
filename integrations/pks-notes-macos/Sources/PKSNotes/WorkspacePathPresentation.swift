import Foundation

enum WorkspaceDisplayTitle {
    static func formatted(for url: URL) -> String {
        let ext = url.pathExtension.lowercased()
        if ext == "md" || ext == "markdown" {
            let stem = url.deletingPathExtension().lastPathComponent
            if !stem.isEmpty { return stem }
        }
        return url.lastPathComponent
    }
}

struct WorkspacePathPresentation: Equatable {
    let breadcrumb: String
    let fullPath: String
    let segments: [String]

    init(breadcrumb: String, fullPath: String, segments: [String]? = nil) {
        self.breadcrumb = breadcrumb
        self.fullPath = fullPath
        self.segments = segments ?? breadcrumb.components(separatedBy: " › ")
    }

    func compactBreadcrumb(maxDisplayUnits: Int = 30) -> String {
        Self.compactBreadcrumb(segments: segments, maxDisplayUnits: maxDisplayUnits)
    }

    static func compactBreadcrumb(from breadcrumb: String, maxDisplayUnits: Int = 30) -> String {
        compactBreadcrumb(segments: breadcrumb.components(separatedBy: " › "), maxDisplayUnits: maxDisplayUnits)
    }

    private static func compactBreadcrumb(segments: [String], maxDisplayUnits: Int) -> String {
        let joined = segments.joined(separator: " › ")
        guard segments.count > 1, displayUnits(joined) > maxDisplayUnits else {
            return joined
        }

        let first = segments[0]
        if segments.count >= 3 {
            for keepTail in stride(from: segments.count - 1, through: 1, by: -1) {
                let candidate = ([first, "…"] + segments.suffix(keepTail)).joined(separator: " › ")
                if displayUnits(candidate) <= maxDisplayUnits {
                    return candidate
                }
            }
        }

        if let last = segments.last {
            let tailOnly = "… › \(last)"
            if displayUnits(tailOnly) <= maxDisplayUnits {
                return tailOnly
            }
            if segments.count >= 3 {
                return ([first, "…", last]).joined(separator: " › ")
            }
        }

        return joined
    }

    private static func displayUnits(_ text: String) -> Int {
        text.unicodeScalars.reduce(0) { total, scalar in
            let isWide = scalar.value >= 0x2E80
            return total + (isWide ? 2 : 1)
        }
    }

    static func canonicalAbsolutePath(for file: URL) -> String {
        file.standardizedFileURL.resolvingSymlinksInPath().path
    }

    static func make(
        file: URL,
        in root: URL,
        workspaceName: String
    ) -> WorkspacePathPresentation? {
        let rootURL = root.standardizedFileURL
        let canonicalRoot = rootURL.resolvingSymlinksInPath()
        let fileURL = file.standardizedFileURL
        guard let relativeFilePath = NoteNavigationStore.relativePath(fileURL, in: rootURL)
                ?? NoteNavigationStore.relativePath(fileURL, in: canonicalRoot) else {
            return nil
        }

        // Resolve only the workspace root. Keep the file's relative path intact
        // so WorkspaceFiles can still reject symlinked components inside it.
        let canonicalFile = canonicalRoot
            .appendingPathComponent(relativeFilePath)
            .standardizedFileURL
        guard WorkspaceFiles.contains(canonicalFile, in: canonicalRoot) else { return nil }

        let directory = canonicalFile.deletingLastPathComponent()
        let nestedPath = NoteNavigationStore.relativePath(directory, in: canonicalRoot)
        let folders = nestedPath?.split(separator: "/").map(String.init) ?? []
        let segments = [workspaceName] + folders
        let breadcrumb = segments.joined(separator: " › ")

        return WorkspacePathPresentation(
            breadcrumb: breadcrumb,
            fullPath: directory.path,
            segments: segments
        )
    }
}
