import Foundation
import LeafspanShared
import XCTest
@testable import PKSNotes

final class WorkspaceCloudDriveDiscoveryTests: XCTestCase {
    func testDetectsICloudAndCloudStorageProviders() throws {
        let fm = FileManager.default
        let tempHome = fm.temporaryDirectory.appendingPathComponent("leafspan-cloud-home-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempHome) }

        let iCloud = tempHome.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        let googleDrive = tempHome.appendingPathComponent("Library/CloudStorage/GoogleDrive-user@example.com", isDirectory: true)
        let oneDrive = tempHome.appendingPathComponent("Library/CloudStorage/OneDrive-Personal", isDirectory: true)
        let dropbox = tempHome.appendingPathComponent("Library/CloudStorage/Dropbox", isDirectory: true)

        for dir in [iCloud, googleDrive, oneDrive, dropbox] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        let drives = WorkspaceCloudDriveDiscovery.detectedDrives(fileManager: fm, homeDirectory: tempHome)
        XCTAssertEqual(drives.map(\.providerName), ["iCloud Drive", "Dropbox", "Google Drive", "OneDrive"])
        XCTAssertEqual(drives.first(where: { $0.providerName == "Google Drive" })?.displayName, "Google Drive (user@example.com)")
        XCTAssertEqual(drives.first(where: { $0.providerName == "OneDrive" })?.displayName, "OneDrive")

        XCTAssertEqual(WorkspaceCloudDriveDiscovery.providerName(for: iCloud.appendingPathComponent("Notes").path), "iCloud Drive")
        XCTAssertEqual(WorkspaceCloudDriveDiscovery.providerName(for: googleDrive.appendingPathComponent("My Drive/Notes").path), "Google Drive")
        XCTAssertEqual(WorkspaceCloudDriveDiscovery.providerName(for: oneDrive.appendingPathComponent("Docs").path), "OneDrive")
        XCTAssertEqual(WorkspaceCloudDriveDiscovery.providerName(for: dropbox.appendingPathComponent("Vault").path), "Dropbox")
        XCTAssertNil(WorkspaceCloudDriveDiscovery.providerName(for: "/Users/example/Documents/LocalNotes"))
    }

    func testFolderCloudDownloadPlanHandlesUnexpandedCloudFoldersAndNestedSubfolders() {
        let root = URL(fileURLWithPath: "/Users/example/Library/Mobile Documents/com~apple~CloudDocs/Vault", isDirectory: true)
        let collapsedCloudFolder = root.appendingPathComponent("CollapsedCloud", isDirectory: true)
        let emptyFolder = root.appendingPathComponent("EmptyFolder", isDirectory: true)
        let fullyLoadedCloudFolder = root.appendingPathComponent("LoadedCloud", isDirectory: true)
        let fullyLoadedLocalFolder = root.appendingPathComponent("LoadedLocal", isDirectory: true)
        let partialFolder = root.appendingPathComponent("PartialFolder", isDirectory: true)
        let partialNestedCollapsed = partialFolder.appendingPathComponent("NestedCollapsed", isDirectory: true)

        let items: [NoteItem] = [
            NoteItem(url: collapsedCloudFolder, children: [], hasChildren: true),
            NoteItem(url: emptyFolder, children: [], hasChildren: false),
            NoteItem(
                url: fullyLoadedCloudFolder,
                children: [
                    NoteItem(url: fullyLoadedCloudFolder.appendingPathComponent("CloudA.md"), children: nil, isCloudOnly: true),
                    NoteItem(url: fullyLoadedCloudFolder.appendingPathComponent("LocalB.md"), children: nil, isCloudOnly: false),
                    NoteItem(url: fullyLoadedCloudFolder.appendingPathComponent("CloudC.pdf"), children: nil, isCloudOnly: true),
                ],
                hasChildren: true
            ),
            NoteItem(
                url: fullyLoadedLocalFolder,
                children: [
                    NoteItem(url: fullyLoadedLocalFolder.appendingPathComponent("LocalOnly.md"), children: nil, isCloudOnly: false),
                ],
                hasChildren: true
            ),
            NoteItem(
                url: partialFolder,
                children: [
                    NoteItem(url: partialFolder.appendingPathComponent("KnownCloud.md"), children: nil, isCloudOnly: true),
                    NoteItem(url: partialNestedCollapsed, children: [], hasChildren: true),
                ],
                hasChildren: true
            ),
        ]

        // Unexpanded cloud-backed folder with knownHasChildren must offer unscanned download rather than hiding.
        XCTAssertEqual(
            WorkspaceCloudDownloadActions.folderCloudDownloadPlan(of: collapsedCloudFolder, in: items, isCloudBacked: { true }),
            .unscanned
        )
        XCTAssertEqual(
            WorkspaceCloudDownloadActions.folderMenuTitle(for: .unscanned, language: .english),
            "Download Folder Locally"
        )
        XCTAssertEqual(
            WorkspaceCloudDownloadActions.folderMenuTitle(for: .unscanned, language: .simplifiedChinese),
            "下载此文件夹到本地"
        )

        // Unexpanded local APFS folder (not cloud-backed) stays hidden.
        XCTAssertEqual(
            WorkspaceCloudDownloadActions.folderCloudDownloadPlan(of: collapsedCloudFolder, in: items, isCloudBacked: { false }),
            .hidden
        )

        // Empty folder and fully-loaded local folder stay hidden even on cloud-backed drives.
        XCTAssertEqual(
            WorkspaceCloudDownloadActions.folderCloudDownloadPlan(of: emptyFolder, in: items, isCloudBacked: { true }),
            .hidden
        )
        XCTAssertEqual(
            WorkspaceCloudDownloadActions.folderCloudDownloadPlan(of: fullyLoadedLocalFolder, in: items, isCloudBacked: { true }),
            .hidden
        )

        // Fully-loaded folder shows exact cloud-only descendant count.
        XCTAssertEqual(
            WorkspaceCloudDownloadActions.folderCloudDownloadPlan(of: fullyLoadedCloudFolder, in: items, isCloudBacked: { true }),
            .knownCount(2)
        )
        XCTAssertEqual(
            WorkspaceCloudDownloadActions.folderMenuTitle(for: .knownCount(2), language: .english),
            "Download Folder Locally (2)"
        )
        XCTAssertEqual(
            WorkspaceCloudDownloadActions.folderMenuTitle(for: .knownCount(2), language: .simplifiedChinese),
            "下载此文件夹到本地 (2)"
        )

        // Partially loaded folder with collapsed subfolder shows count+ and preserves count in compatibility helper.
        XCTAssertEqual(
            WorkspaceCloudDownloadActions.folderCloudDownloadPlan(of: partialFolder, in: items, isCloudBacked: { true }),
            .atLeastCount(1)
        )
        XCTAssertEqual(
            WorkspaceCloudDownloadActions.folderMenuTitle(for: .atLeastCount(1), language: .english),
            "Download Folder Locally (1+)"
        )
        XCTAssertEqual(
            WorkspaceCloudDownloadActions.folderMenuTitle(for: .atLeastCount(1), language: .simplifiedChinese),
            "下载此文件夹到本地 (1+)"
        )
        XCTAssertEqual(WorkspaceCloudDownloadActions.countCloudOnlyDescendants(of: partialFolder, in: items), 1)
    }

    func testClearingCloudOnlyUpdatesTargetAndPreservesSiblingState() {
        let root = URL(fileURLWithPath: "/tmp/vault", isDirectory: true)
        let folder = root.appendingPathComponent("Notes", isDirectory: true)
        let noteA = folder.appendingPathComponent("A.md")
        let noteB = folder.appendingPathComponent("B.md")
        let items = [
            NoteItem(
                url: folder,
                children: [
                    NoteItem(url: noteA, children: nil, isCloudOnly: true),
                    NoteItem(url: noteB, children: nil, isCloudOnly: true),
                ],
                hasChildren: true
            )
        ]

        let updated = WorkspaceFiles.clearingCloudOnly(in: items, for: noteA)
        let children = updated.first?.children ?? []
        XCTAssertEqual(children.first(where: { $0.url == noteA })?.isCloudOnly, false)
        XCTAssertEqual(children.first(where: { $0.url == noteB })?.isCloudOnly, true)
    }

    @MainActor
    func testResolveStatusPreservesDownloadErrorOnlyForMetadataOnly() {
        XCTAssertEqual(
            WorkspaceCloudStatusObserver.resolveStatus(
                detected: .metadataOnly,
                lastDownloadError: "Network unavailable"
            ),
            .downloadFailed(message: "Network unavailable")
        )
        XCTAssertEqual(
            WorkspaceCloudStatusObserver.resolveStatus(
                detected: .metadataOnly,
                lastDownloadError: nil
            ),
            .metadataOnly
        )
        XCTAssertEqual(
            WorkspaceCloudStatusObserver.resolveStatus(
                detected: .metadataOnly,
                lastDownloadError: ""
            ),
            .metadataOnly
        )
        XCTAssertEqual(
            WorkspaceCloudStatusObserver.resolveStatus(
                detected: .downloaded,
                lastDownloadError: "Network unavailable"
            ),
            .downloaded
        )
        XCTAssertEqual(
            WorkspaceCloudStatusObserver.resolveStatus(
                detected: .downloading,
                lastDownloadError: "Network unavailable"
            ),
            .downloading
        )
    }
}
