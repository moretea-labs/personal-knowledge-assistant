import Foundation
import XCTest
@testable import LeafspanShared

final class CloudWorkspaceCoordinatorBoundaryTests: XCTestCase {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-cloud-boundary-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: dir)
        }
        return dir
    }

    private func encodedFilename(for identifier: String) -> String {
        Data(identifier.utf8)
            .base64EncodedString()
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "=", with: "")
    }

    private func makePage(_ rawID: String) -> LeafspanInkPageDescriptor {
        LeafspanInkPageDescriptor(
            id: LeafspanInkPageID(rawValue: rawID),
            coordinateSpace: LeafspanInkCoordinateSpace(
                canvasSize: LeafspanInkCanvasSize(width: 612, height: 792)
            )
        )
    }

    private func makeLayer(_ rawID: String, pageID: String) -> LeafspanInkLayerDescriptor {
        LeafspanInkLayerDescriptor(
            id: LeafspanInkLayerID(rawValue: rawID),
            pageID: LeafspanInkPageID(rawValue: pageID)
        )
    }

    // MARK: - LeafspanCloudFileInspector

    func testCloudPathClassificationBoundaries() {
        let cloudStorage = URL(fileURLWithPath: "/Users/example/Library/CloudStorage/OneDrive-Personal/sub/../note.md")
        let fileProviderStorage = URL(fileURLWithPath: "/Users/example/FileProviderStorage/Dropbox/note.md")
        let iCloudDrive = URL(fileURLWithPath: "/Users/example/Library/Mobile Documents/com~apple~CloudDocs/note.md")
        let localURL = URL(fileURLWithPath: "/tmp/local-workspace/note.md")

        XCTAssertTrue(LeafspanCloudFileInspector.isThirdPartyFileProviderURL(cloudStorage))
        XCTAssertTrue(LeafspanCloudFileInspector.isCloudBackedURL(cloudStorage))
        XCTAssertEqual(LeafspanCloudFileInspector.status(for: cloudStorage), .providerSyncUnknown)

        XCTAssertTrue(LeafspanCloudFileInspector.isThirdPartyFileProviderURL(fileProviderStorage))
        XCTAssertTrue(LeafspanCloudFileInspector.isCloudBackedURL(fileProviderStorage))
        XCTAssertEqual(LeafspanCloudFileInspector.status(for: fileProviderStorage), .providerSyncUnknown)

        XCTAssertFalse(LeafspanCloudFileInspector.isThirdPartyFileProviderURL(iCloudDrive))
        XCTAssertTrue(LeafspanCloudFileInspector.isCloudBackedURL(iCloudDrive))
        XCTAssertEqual(LeafspanCloudFileInspector.status(for: iCloudDrive), .downloaded)

        XCTAssertFalse(LeafspanCloudFileInspector.isThirdPartyFileProviderURL(localURL))
        XCTAssertFalse(LeafspanCloudFileInspector.isCloudBackedURL(localURL))
        XCTAssertEqual(LeafspanCloudFileInspector.status(for: localURL), .local)
    }

    func testHiddenICloudPlaceholderURLAndDatalessNameBoundaries() {
        let nonStandard = URL(fileURLWithPath: "/tmp/vault/sub/../doc.md")
        XCTAssertEqual(
            LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: nonStandard).path,
            "/tmp/vault/.doc.md.icloud"
        )

        // Exact ".icloud" and "..icloud" are not valid hidden evicted placeholders.
        XCTAssertFalse(LeafspanCloudFileInspector.isDataless(URL(fileURLWithPath: "/tmp/.icloud")))
        XCTAssertFalse(LeafspanCloudFileInspector.isDataless(URL(fileURLWithPath: "/tmp/..icloud")))
        XCTAssertFalse(LeafspanCloudFileInspector.isDataless(URL(fileURLWithPath: "/tmp/plain.icloud")))
        XCTAssertTrue(LeafspanCloudFileInspector.isDataless(URL(fileURLWithPath: "/tmp/.a.icloud")))
    }

    func testHasEvictedPlaceholderDistinguishesMissingVsMaterializedFile() throws {
        let dir = try makeTempDir()
        let target = dir.appendingPathComponent("note.md")
        let placeholder = LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: target)

        XCTAssertFalse(LeafspanCloudFileInspector.hasEvictedPlaceholder(at: target))

        try Data().write(to: placeholder)
        XCTAssertTrue(LeafspanCloudFileInspector.hasEvictedPlaceholder(at: target))
        XCTAssertEqual(LeafspanCloudFileInspector.status(for: target), .metadataOnly)

        // Once the real file exists, a stale sibling .icloud file does not mark it evicted.
        try Data("materialized".utf8).write(to: target)
        XCTAssertFalse(LeafspanCloudFileInspector.hasEvictedPlaceholder(at: target))

        // A placeholder URL itself is always treated as evicted/dataless.
        XCTAssertTrue(LeafspanCloudFileInspector.hasEvictedPlaceholder(at: placeholder))
    }

    func testStatusReportsPermissionRevokedForUnreadableFile() throws {
        let dir = try makeTempDir()
        let locked = dir.appendingPathComponent("secret.md")
        try Data("locked".utf8).write(to: locked)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: locked.path)
        }

        // Skip only if running as privileged user that can still read 000 files.
        if !FileManager.default.isReadableFile(atPath: locked.path) {
            XCTAssertEqual(LeafspanCloudFileInspector.status(for: locked), .permissionRevoked)
        }
    }

    func testStartDownloadingEvictedItemsDetailedReportsOutcomeCleanly() throws {
        let dir = try makeTempDir()
        let localFile = dir.appendingPathComponent("local.md")
        try Data("hello".utf8).write(to: localFile)

        let localResult = LeafspanCloudFileInspector.startDownloadingEvictedItemsDetailed(under: localFile)
        XCTAssertEqual(localResult.requestedCount, 0)
        XCTAssertTrue(localResult.isSuccess)
        XCTAssertNil(localResult.firstErrorMessage)

        let missingFile = dir.appendingPathComponent("missing.md")
        let missingResult = LeafspanCloudFileInspector.startDownloadingEvictedItemsDetailed(under: missingFile)
        XCTAssertEqual(missingResult.requestedCount, 0)
        XCTAssertTrue(missingResult.isSuccess)

        let placeholder = LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: missingFile)
        try Data().write(to: placeholder)
        XCTAssertEqual(LeafspanCloudFileInspector.downloadTargetURL(for: missingFile), placeholder.standardizedFileURL)
        let placeholderResult = LeafspanCloudFileInspector.startDownloadingEvictedItemsDetailed(under: missingFile)
        XCTAssertEqual(placeholderResult.requestedCount + placeholderResult.failedItems.count, 1)

        XCTAssertEqual(
            LeafspanCloudFileStatus.downloadFailed(message: "Offline"),
            LeafspanCloudFileStatus.downloadFailed(message: "Offline")
        )
        XCTAssertNotEqual(
            LeafspanCloudFileStatus.downloadFailed(message: "Offline"),
            LeafspanCloudFileStatus.downloading
        )
    }

    // MARK: - LeafspanCoordinatedFileIO

    func testCoordinatedWriteCreatesNestedDirectoriesAndOverwritesAtomically() throws {
        let dir = try makeTempDir()
        let nested = dir.appendingPathComponent("a/b/c/data.bin", isDirectory: false)

        try LeafspanCoordinatedFileIO.coordinatedWrite(Data(), to: nested, forceCoordination: false)
        XCTAssertEqual(try LeafspanCoordinatedFileIO.coordinatedRead(from: nested, forceCoordination: false), Data())

        let updated = Data("updated-payload".utf8)
        try LeafspanCoordinatedFileIO.coordinatedWrite(updated, to: nested, forceCoordination: true)
        XCTAssertEqual(try LeafspanCoordinatedFileIO.coordinatedRead(from: nested, forceCoordination: true), updated)
    }

    func testCoordinatedReadMissingFileThrows() throws {
        let dir = try makeTempDir()
        let missing = dir.appendingPathComponent("does-not-exist.md")

        XCTAssertThrowsError(try LeafspanCoordinatedFileIO.coordinatedRead(from: missing, forceCoordination: false))
        XCTAssertThrowsError(try LeafspanCoordinatedFileIO.coordinatedRead(from: missing, forceCoordination: true))
    }

    func testCoordinatedCreateDirectoryRejectsSymlinksAndEvictedPlaceholders() throws {
        let dir = try makeTempDir()
        let external = try makeTempDir()

        let liveLink = dir.appendingPathComponent("live-link", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: liveLink, withDestinationURL: external)
        XCTAssertThrowsError(try LeafspanCoordinatedFileIO.coordinatedCreateDirectory(at: liveLink, forceCoordination: false))
        XCTAssertThrowsError(try LeafspanCoordinatedFileIO.coordinatedCreateDirectory(at: liveLink, forceCoordination: true))

        let danglingLink = dir.appendingPathComponent("dangling-link", isDirectory: true)
        try FileManager.default.createSymbolicLink(
            at: danglingLink,
            withDestinationURL: external.appendingPathComponent("nonexistent", isDirectory: true)
        )
        XCTAssertThrowsError(try LeafspanCoordinatedFileIO.coordinatedCreateDirectory(at: danglingLink, forceCoordination: false))
        XCTAssertThrowsError(try LeafspanCoordinatedFileIO.coordinatedCreateDirectory(at: danglingLink, forceCoordination: true))

        let evictedDir = dir.appendingPathComponent("EvictedFolder", isDirectory: true)
        let placeholder = LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: evictedDir)
        try Data().write(to: placeholder)
        XCTAssertThrowsError(try LeafspanCoordinatedFileIO.coordinatedCreateDirectory(at: evictedDir, forceCoordination: false))
        XCTAssertThrowsError(try LeafspanCoordinatedFileIO.coordinatedCreateDirectory(at: evictedDir, forceCoordination: true))
        XCTAssertFalse(FileManager.default.fileExists(atPath: evictedDir.path))
    }

    func testCoordinatedMoveRejectsSymlinkAndEvictedPlaceholderDestinations() throws {
        let dir = try makeTempDir()
        let external = try makeTempDir()
        let source = dir.appendingPathComponent("source.md")
        try Data("hello".utf8).write(to: source)

        let symlinkDest = dir.appendingPathComponent("link-dest.md")
        let externalTarget = external.appendingPathComponent("target.md")
        try Data("external".utf8).write(to: externalTarget)
        try FileManager.default.createSymbolicLink(at: symlinkDest, withDestinationURL: externalTarget)

        XCTAssertThrowsError(try LeafspanCoordinatedFileIO.coordinatedMove(from: source, to: symlinkDest, forceCoordination: false))
        XCTAssertThrowsError(try LeafspanCoordinatedFileIO.coordinatedMove(from: source, to: symlinkDest, forceCoordination: true))
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        XCTAssertEqual(try Data(contentsOf: externalTarget), Data("external".utf8))

        let evictedDest = dir.appendingPathComponent("evicted.md")
        try Data().write(to: LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: evictedDest))
        XCTAssertThrowsError(try LeafspanCoordinatedFileIO.coordinatedMove(from: source, to: evictedDest, forceCoordination: false))
        XCTAssertThrowsError(try LeafspanCoordinatedFileIO.coordinatedMove(from: source, to: evictedDest, forceCoordination: true))
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: evictedDest.path))
    }

    // MARK: - LeafspanDocumentFilePresenter

    func testFilePresenterStartStopIdempotentMoveAndDeleteCallbacks() {
        let startURL = URL(fileURLWithPath: "/tmp/leafspan-presenter-\(UUID().uuidString).md")
        let movedURL = URL(fileURLWithPath: "/tmp/sub/../leafspan-moved-\(UUID().uuidString).md")

        final class EventBox: @unchecked Sendable {
            private let lock = NSLock()
            private(set) var events: [LeafspanPresentedFileEvent] = []
            func append(_ event: LeafspanPresentedFileEvent) {
                lock.withLock { events.append(event) }
            }
            func snapshot() -> [LeafspanPresentedFileEvent] {
                lock.withLock { events }
            }
        }

        let box = EventBox()
        let presenter = LeafspanDocumentFilePresenter(url: startURL) { box.append($0) }

        presenter.start()
        presenter.start()
        presenter.presentedItemDidMove(to: movedURL)
        XCTAssertEqual(presenter.presentedItemURL, movedURL.standardizedFileURL)

        presenter.presentedItemDidChange()

        let deleteExpectation = expectation(description: "accommodatePresentedItemDeletion completes with nil")
        presenter.accommodatePresentedItemDeletion { error in
            XCTAssertNil(error)
            deleteExpectation.fulfill()
        }
        wait(for: [deleteExpectation], timeout: 2.0)

        presenter.stop()
        presenter.stop()

        let events = box.snapshot()
        XCTAssertEqual(
            events,
            [
                .didMove(from: startURL.standardizedFileURL, to: movedURL.standardizedFileURL),
                .didChange(movedURL.standardizedFileURL),
                .willDelete(movedURL.standardizedFileURL)
            ]
        )
    }

    // MARK: - LeafspanInkPackageStore Evicted Placeholder Integration

    func testInkPackageStoreEvictedManifestBlocksLoadAndSave() async throws {
        let dir = try makeTempDir()
        let packageURL = dir.appendingPathComponent("EvictedManifest.leafnote", isDirectory: true)
        try FileManager.default.createDirectory(at: packageURL, withIntermediateDirectories: true)
        try Data().write(to: packageURL.appendingPathComponent(".manifest.json.icloud"))

        let store = LeafspanInkPackageStore(rootURL: packageURL)
        let doc = LeafspanInkDocumentDescriptor(pages: [makePage("page-1")], layers: [])

        do {
            _ = try await store.loadDocument()
            XCTFail("Expected cloudPlaceholderEvicted on loadDocument")
        } catch let error as LeafspanInkPackageStore.Failure {
            XCTAssertEqual(error, .cloudPlaceholderEvicted)
        }

        do {
            try await store.saveDocument(doc)
            XCTFail("Expected cloudPlaceholderEvicted on saveDocument")
        } catch let error as LeafspanInkPackageStore.Failure {
            XCTAssertEqual(error, .cloudPlaceholderEvicted)
        }

        let report = try await store.verifyPackageIntegrity()
        XCTAssertFalse(report.manifestPresent)
        XCTAssertFalse(report.isComplete)
    }

    func testInkPackageStoreEvictedLayerAndPreviewPlaceholders() async throws {
        let dir = try makeTempDir()
        let packageURL = dir.appendingPathComponent("EvictedAssets.leafnote", isDirectory: true)
        let store = LeafspanInkPackageStore(rootURL: packageURL)
        let page = makePage("page-1")
        let layer = makeLayer("layer-1", pageID: "page-1")
        let doc = LeafspanInkDocumentDescriptor(pages: [page], layers: [layer])

        try await store.saveDocument(doc)

        let layerFilename = encodedFilename(for: layer.id.rawValue) + ".ink"
        let layerPlaceholder = packageURL
            .appendingPathComponent("layers", isDirectory: true)
            .appendingPathComponent(".\(layerFilename).icloud")
        try Data().write(to: layerPlaceholder)

        let previewFilename = encodedFilename(for: page.id.rawValue) + ".png"
        let previewPlaceholder = packageURL
            .appendingPathComponent("previews", isDirectory: true)
            .appendingPathComponent(".\(previewFilename).icloud")
        try Data().write(to: previewPlaceholder)

        do {
            _ = try await store.loadPayload(for: layer)
            XCTFail("Expected cloudPlaceholderEvicted on loadPayload")
        } catch let error as LeafspanInkPackageStore.Failure {
            XCTAssertEqual(error, .cloudPlaceholderEvicted)
        }

        do {
            _ = try await store.loadPreview(pageID: page.id, format: .png)
            XCTFail("Expected cloudPlaceholderEvicted on loadPreview")
        } catch let error as LeafspanInkPackageStore.Failure {
            XCTAssertEqual(error, .cloudPlaceholderEvicted)
        }

        let report = try await store.verifyPackageIntegrity()
        XCTAssertTrue(report.manifestPresent)
        XCTAssertTrue(report.missingLayerIDs.isEmpty)
        XCTAssertEqual(report.evictedLayerIDs, [layer.id])
        XCTAssertFalse(report.isComplete)
    }

    func testCaseOnlyRenameAndConflictGuardsDistinguishSameEntryFromCollisionsAndSymlinks() throws {
        let dir = try makeTempDir()
        let readme = dir.appendingPathComponent("readme.md")
        let readmeUpper = dir.appendingPathComponent("README.md")
        try Data("# Hello\n".utf8).write(to: readme)

        // Hard link shares the same inode under a different filename and must still count as a conflict.
        let hardLink = dir.appendingPathComponent("alias.md")
        try FileManager.default.linkItem(at: readme, to: hardLink)
        XCTAssertTrue(LeafspanCoordinatedFileIO.isSameFilesystemEntry(readme, hardLink))
        XCTAssertFalse(LeafspanCoordinatedFileIO.isCaseOnlyRename(from: readme, to: hardLink))
        XCTAssertTrue(LeafspanCoordinatedFileIO.hasConflictingItemOrPlaceholder(at: hardLink, replacing: readme))

        // Symlinks must always be rejected, even when case-differing.
        let symlink = dir.appendingPathComponent("symlink.md")
        let symlinkUpper = dir.appendingPathComponent("Symlink.md")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: readme)
        XCTAssertFalse(LeafspanCoordinatedFileIO.isSameFilesystemEntry(readme, symlink))
        XCTAssertTrue(LeafspanCoordinatedFileIO.hasConflictingItemOrPlaceholder(at: symlink, replacing: readme))
        XCTAssertTrue(LeafspanCoordinatedFileIO.hasConflictingItemOrPlaceholder(at: symlinkUpper, replacing: symlink))

        // Evicted placeholder at destination must still block.
        let evicted = dir.appendingPathComponent("Ghost.md")
        try Data().write(to: LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: evicted))
        XCTAssertTrue(LeafspanCoordinatedFileIO.hasConflictingItemOrPlaceholder(at: evicted, replacing: readme))

        // Case-only rename target is never reported as a conflict when it either aliases source or does not exist.
        XCTAssertFalse(LeafspanCoordinatedFileIO.hasConflictingItemOrPlaceholder(at: readmeUpper, replacing: readme))
        try LeafspanCoordinatedFileIO.coordinatedMove(from: readme, to: readmeUpper, forceCoordination: true)
        XCTAssertEqual(try Data(contentsOf: readmeUpper), Data("# Hello\n".utf8))
        let entries = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertTrue(entries.contains("README.md"))
    }
}
