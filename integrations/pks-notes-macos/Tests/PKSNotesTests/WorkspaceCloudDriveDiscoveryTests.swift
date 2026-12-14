import Foundation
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
}
