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
        let breadcrumb = ([workspaceName] + folders).joined(separator: " › ")

        return WorkspacePathPresentation(
            breadcrumb: breadcrumb,
            fullPath: directory.path
        )
    }
}
