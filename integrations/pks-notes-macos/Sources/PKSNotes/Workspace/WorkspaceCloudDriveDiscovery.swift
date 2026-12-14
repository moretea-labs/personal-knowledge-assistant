import Foundation

/// Represents a mounted macOS Cloud Drive / File Provider directory that can be
/// opened as a standard folder-backed Leafspan workspace via NSOpenPanel.
struct DetectedCloudDrive: Identifiable, Hashable, Sendable {
    let id: String
    let providerName: String
    let displayName: String
    let url: URL
    let symbolName: String
}

/// Discovers locally mounted cloud drives on macOS (iCloud Drive, Google Drive,
/// OneDrive, Dropbox, Box, pCloud, etc.) without any custom OAuth or sync engine.
enum WorkspaceCloudDriveDiscovery {
    static func detectedDrives(
        fileManager: FileManager = .default,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [DetectedCloudDrive] {
        var results: [DetectedCloudDrive] = []
        var seenPaths = Set<String>()

        func appendIfDirectory(_ url: URL, providerName: String, displayName: String, symbolName: String) {
            let standardized = url.standardizedFileURL
            var isDir: ObjCBool = false
            guard fileManager.fileExists(atPath: standardized.path, isDirectory: &isDir), isDir.boolValue else {
                return
            }
            let key = standardized.path.lowercased()
            guard seenPaths.insert(key).inserted else { return }
            results.append(
                DetectedCloudDrive(
                    id: standardized.path,
                    providerName: providerName,
                    displayName: displayName,
                    url: standardized,
                    symbolName: symbolName
                )
            )
        }

        // 1. iCloud Drive
        let iCloudURL = homeDirectory
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        appendIfDirectory(iCloudURL, providerName: "iCloud Drive", displayName: "iCloud Drive", symbolName: "icloud")

        // 2. macOS File Provider mounts in ~/Library/CloudStorage
        let cloudStorageURL = homeDirectory.appendingPathComponent("Library/CloudStorage", isDirectory: true)
        if let children = try? fileManager.contentsOfDirectory(
            at: cloudStorageURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            for child in children.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) {
                let info = classifyCloudStorageFolder(named: child.lastPathComponent)
                appendIfDirectory(
                    child,
                    providerName: info.providerName,
                    displayName: info.displayName,
                    symbolName: info.symbolName
                )
            }
        }

        // 3. Legacy home-directory cloud folders if not already discovered in CloudStorage
        let legacyCandidates: [(folder: String, provider: String, symbol: String)] = [
            ("Dropbox", "Dropbox", "shippingbox"),
            ("OneDrive", "OneDrive", "cloud"),
            ("Google Drive", "Google Drive", "externaldrive.badge.icloud"),
        ]
        for candidate in legacyCandidates {
            let url = homeDirectory.appendingPathComponent(candidate.folder, isDirectory: true)
            let alreadyHasProvider = results.contains { $0.providerName == candidate.provider }
            if !alreadyHasProvider {
                appendIfDirectory(
                    url,
                    providerName: candidate.provider,
                    displayName: candidate.provider,
                    symbolName: candidate.symbol
                )
            }
        }

        return results
    }

    static func providerName(for path: String) -> String? {
        let normalized = (path as NSString).standardizingPath
        if normalized.contains("/Library/Mobile Documents/com~apple~CloudDocs")
            || normalized.contains("/Library/Mobile Documents/") {
            return "iCloud Drive"
        }
        if let range = normalized.range(of: "/Library/CloudStorage/") {
            let remainder = normalized[range.upperBound...]
            let folderName = remainder.split(separator: "/").first.map(String.init) ?? ""
            if !folderName.isEmpty {
                return classifyCloudStorageFolder(named: folderName).providerName
            }
        }
        let lowered = normalized.lowercased()
        if lowered.contains("/dropbox/") || lowered.hasSuffix("/dropbox") {
            return "Dropbox"
        }
        if lowered.contains("/onedrive") {
            return "OneDrive"
        }
        if lowered.contains("/google drive") {
            return "Google Drive"
        }
        return nil
    }

    static func classifyCloudStorageFolder(named folderName: String) -> (providerName: String, displayName: String, symbolName: String) {
        let lowered = folderName.lowercased()
        if lowered.hasPrefix("googledrive") || lowered.contains("google drive") {
            let suffix = accountSuffix(from: folderName, prefix: "GoogleDrive-")
            let display = suffix.map { "Google Drive (\($0))" } ?? "Google Drive"
            return ("Google Drive", display, "externaldrive.badge.icloud")
        }
        if lowered.hasPrefix("onedrive") {
            let suffix = accountSuffix(from: folderName, prefix: "OneDrive-")
            let display = suffix.map { "OneDrive (\($0))" } ?? "OneDrive"
            return ("OneDrive", display, "cloud")
        }
        if lowered.hasPrefix("dropbox") {
            return ("Dropbox", "Dropbox", "shippingbox")
        }
        if lowered.hasPrefix("box") {
            return ("Box", "Box", "archivebox")
        }
        if lowered.hasPrefix("pcloud") {
            return ("pCloud", "pCloud", "cloud")
        }
        return (folderName, folderName, "icloud")
    }

    private static func accountSuffix(from folderName: String, prefix: String) -> String? {
        guard folderName.lowercased().hasPrefix(prefix.lowercased()) else { return nil }
        let suffix = String(folderName.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !suffix.isEmpty, suffix.lowercased() != "personal" else { return nil }
        return suffix
    }
}
