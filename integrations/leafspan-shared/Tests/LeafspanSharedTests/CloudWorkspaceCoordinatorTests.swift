import Foundation
import XCTest
@testable import LeafspanShared

private final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var triggered = false

    func claim() -> Bool {
        lock.withLock {
            guard !triggered else { return false }
            triggered = true
            return true
        }
    }
}

private final class StubDownloadFileManager: FileManager, @unchecked Sendable {
    var requestedURLs: [URL] = []

    override func startDownloadingUbiquitousItem(at url: URL) throws {
        requestedURLs.append(url.standardizedFileURL)
    }
}

final class CloudWorkspaceCoordinatorTests: XCTestCase {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-cloud-coord-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: dir)
        }
        return dir
    }

    func testCoordinatedWriteAndReadRoundTrip() throws {
        let dir = try makeTempDir()
        let file = dir.appendingPathComponent("note.md")
        let payload = Data("# Cloud Coordinated\nHello Leafspan\n".utf8)

        try LeafspanCoordinatedFileIO.coordinatedWrite(
            payload,
            to: file,
            forceCoordination: true
        )
        let readBack = try LeafspanCoordinatedFileIO.coordinatedRead(
            from: file,
            forceCoordination: true
        )

        XCTAssertEqual(readBack, payload)
        XCTAssertEqual(LeafspanCloudFileInspector.status(for: file), .local)
    }

    func testFilePresenterReceivesExternalCoordinatedChange() throws {
        let dir = try makeTempDir()
        let file = dir.appendingPathComponent("live.md")
        try Data("initial".utf8).write(to: file)

        let expectation = expectation(description: "NSFilePresenter receives external change")
        let once = OnceFlag()

        let presenter = LeafspanDocumentFilePresenter(url: file) { event in
            if case .didChange(let changedURL) = event,
               changedURL.standardizedFileURL == file.standardizedFileURL,
               once.claim() {
                expectation.fulfill()
            }
        }
        presenter.start()
        defer { presenter.stop() }

        try LeafspanCoordinatedFileIO.coordinatedWrite(
            Data("updated remotely".utf8),
            to: file,
            forceCoordination: true
        )

        wait(for: [expectation], timeout: 3.0)
    }

    func testCloudInspectorClassifiesPlaceholdersConflictsAndThirdPartyPaths() throws {
        let dir = try makeTempDir()

        let placeholder = dir.appendingPathComponent(".notes.md.icloud")
        try Data().write(to: placeholder)
        XCTAssertEqual(LeafspanCloudFileInspector.status(for: placeholder), .metadataOnly)

        let conflictCopy = dir.appendingPathComponent("notes (Conflict 2026-12-14 12-00-00).md")
        try Data("conflict".utf8).write(to: conflictCopy)
        XCTAssertEqual(LeafspanCloudFileInspector.status(for: conflictCopy), .conflict(unresolvedVersions: 1))

        let gdriveURL = URL(fileURLWithPath: "/Users/example/Library/CloudStorage/GoogleDrive-user/My Drive/Leafspan/note.md")
        XCTAssertTrue(LeafspanCloudFileInspector.isThirdPartyFileProviderURL(gdriveURL))
        XCTAssertTrue(LeafspanCloudFileInspector.isCloudBackedURL(gdriveURL))
    }

    func testInkPackageIntegrityDetectsCompleteMissingAndEvictedLayers() async throws {
        let dir = try makeTempDir()
        let packageURL = dir.appendingPathComponent("Study.leafnote", isDirectory: true)
        let store = LeafspanInkPackageStore(rootURL: packageURL)

        let emptyReport = try await store.verifyPackageIntegrity()
        XCTAssertFalse(emptyReport.manifestPresent)
        XCTAssertFalse(emptyReport.isComplete)

        let pageID = LeafspanInkPageID(rawValue: "page-1")
        let layer1 = LeafspanInkLayerDescriptor(
            id: LeafspanInkLayerID(rawValue: "layer-1"),
            pageID: pageID
        )
        let layer2 = LeafspanInkLayerDescriptor(
            id: LeafspanInkLayerID(rawValue: "layer-2"),
            pageID: pageID
        )
        let doc = LeafspanInkDocumentDescriptor(
            pages: [
                LeafspanInkPageDescriptor(
                    id: pageID,
                    coordinateSpace: LeafspanInkCoordinateSpace(
                        canvasSize: LeafspanInkCanvasSize(width: 612, height: 792)
                    )
                )
            ],
            layers: [layer1, layer2]
        )

        try await store.saveDocument(doc)
        try await store.savePayload(Data([1, 2, 3]), for: layer1)

        // layer-2 missing -> torn sync detected
        let tornReport = try await store.verifyPackageIntegrity()
        XCTAssertTrue(tornReport.manifestPresent)
        XCTAssertFalse(tornReport.isComplete)
        XCTAssertEqual(tornReport.missingLayerIDs, [layer2.id])
        XCTAssertTrue(tornReport.evictedLayerIDs.isEmpty)

        // Complete layer-2 -> integrity passes
        try await store.savePayload(Data([4, 5, 6]), for: layer2)
        let completeReport = try await store.verifyPackageIntegrity()
        XCTAssertTrue(completeReport.isComplete)
        XCTAssertTrue(completeReport.missingLayerIDs.isEmpty)
        XCTAssertTrue(completeReport.evictedLayerIDs.isEmpty)
    }

    func testPackageAwareEvictedDetectionAndDownloadTarget() throws {
        let dir = try makeTempDir()
        let packageURL = dir.appendingPathComponent("Lecture.leafnote", isDirectory: true)
        let layersDir = packageURL.appendingPathComponent("layers", isDirectory: true)
        try FileManager.default.createDirectory(at: layersDir, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: packageURL.appendingPathComponent("manifest.json"))

        // Clean local package
        XCTAssertEqual(LeafspanCloudFileInspector.status(for: packageURL), .local)
        XCTAssertTrue(LeafspanCloudFileInspector.evictedItemURLs(under: packageURL).isEmpty)

        // Add hidden .icloud stub inside the .leafnote package
        let evictedLayerStub = layersDir.appendingPathComponent(".layer-1.bin.icloud")
        try Data().write(to: evictedLayerStub)

        XCTAssertEqual(LeafspanCloudFileInspector.status(for: packageURL), .metadataOnly)
        let found = LeafspanCloudFileInspector.evictedItemURLs(under: packageURL)
        XCTAssertEqual(found.map(\.lastPathComponent), [".layer-1.bin.icloud"])

        let logicalURL = layersDir.appendingPathComponent("layer-1.bin")
        XCTAssertEqual(
            LeafspanCloudFileInspector.downloadTargetURL(for: logicalURL).standardizedFileURL,
            evictedLayerStub.standardizedFileURL
        )

        // Folder-level scan skips symlinks and reports nested stubs
        let symlink = dir.appendingPathComponent("link-to-package")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: packageURL)
        let folderEvicted = LeafspanCloudFileInspector.evictedItemURLs(under: dir)
        XCTAssertEqual(folderEvicted.map(\.lastPathComponent), [".layer-1.bin.icloud"])

        // Request download on local non-ubiquitous test stub does not throw and accounts for the stub
        let localDetailed = LeafspanCloudFileInspector.startDownloadingEvictedItemsDetailed(under: packageURL)
        XCTAssertEqual(localDetailed.requestedCount + localDetailed.failedItems.count, 1)
        XCTAssertEqual(
            LeafspanCloudFileInspector.startDownloadingEvictedItems(under: packageURL),
            localDetailed.requestedCount
        )

        // When ubiquitous download succeeds, both detailed and count APIs report 1 requested item
        let stubFM = StubDownloadFileManager()
        let stubDetailed = LeafspanCloudFileInspector.startDownloadingEvictedItemsDetailed(
            under: packageURL,
            fileManager: stubFM
        )
        XCTAssertEqual(stubDetailed.requestedCount, 1)
        XCTAssertTrue(stubDetailed.isSuccess)
        XCTAssertEqual(stubFM.requestedURLs, [evictedLayerStub.standardizedFileURL])
        XCTAssertEqual(
            LeafspanCloudFileInspector.startDownloadingEvictedItems(under: packageURL, fileManager: stubFM),
            1
        )
    }

    func testCoordinatedMoveAndRemoveRoundTrip() throws {
        let dir = try makeTempDir()
        let source = dir.appendingPathComponent("origin.md")
        let dest = dir.appendingPathComponent("moved.md")
        let payload = Data("# Move Test\nCoordinated\n".utf8)

        try LeafspanCoordinatedFileIO.coordinatedWrite(payload, to: source, forceCoordination: true)
        try LeafspanCoordinatedFileIO.coordinatedMove(from: source, to: dest, forceCoordination: true)

        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
        XCTAssertEqual(
            try LeafspanCoordinatedFileIO.coordinatedRead(from: dest, forceCoordination: true),
            payload
        )

        try LeafspanCoordinatedFileIO.coordinatedRemove(at: dest, forceCoordination: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dest.path))
        // Removing an already-absent file under coordination is a safe no-op.
        XCTAssertNoThrow(
            try LeafspanCoordinatedFileIO.coordinatedRemove(at: dest, forceCoordination: true)
        )
    }

    func testCoordinatedCreateExclusiveHandlesCreateCollisionEvictedPlaceholderAndRollback() throws {
        let dir = try makeTempDir()
        let noteURL = dir.appendingPathComponent("exclusive.md")
        let payload = Data("# First\n".utf8)

        let created = try LeafspanCoordinatedFileIO.coordinatedCreateExclusive(
            at: noteURL,
            forceCoordination: true
        ) { handle, _ in
            try handle.write(contentsOf: payload)
        }
        XCTAssertEqual(created, .created)
        XCTAssertEqual(try Data(contentsOf: noteURL), payload)

        // Existing file returns .collision without overwriting.
        let existingCollision = try LeafspanCoordinatedFileIO.coordinatedCreateExclusive(
            at: noteURL,
            forceCoordination: true
        ) { handle, _ in
            try handle.write(contentsOf: Data("overwrite".utf8))
        }
        XCTAssertEqual(existingCollision, .collision)
        XCTAssertEqual(try Data(contentsOf: noteURL), payload)

        // Evicted iCloud placeholder returns .collision without creating a conflict copy.
        let evictedTarget = dir.appendingPathComponent("evicted.md")
        let evictedStub = dir.appendingPathComponent(".evicted.md.icloud")
        try Data().write(to: evictedStub)
        let evictedCollision = try LeafspanCoordinatedFileIO.coordinatedCreateExclusive(
            at: evictedTarget,
            forceCoordination: true
        ) { handle, _ in
            try handle.write(contentsOf: Data("duplicate".utf8))
        }
        XCTAssertEqual(evictedCollision, .collision)
        XCTAssertFalse(FileManager.default.fileExists(atPath: evictedTarget.path))

        // Throwing body rolls back the newly created file and rethrows.
        struct RollbackError: Error {}
        let rollbackTarget = dir.appendingPathComponent("rollback.md")
        XCTAssertThrowsError(
            try LeafspanCoordinatedFileIO.coordinatedCreateExclusive(
                at: rollbackTarget,
                forceCoordination: true
            ) { handle, _ in
                try handle.write(contentsOf: Data("partial".utf8))
                throw RollbackError()
            }
        ) { error in
            XCTAssertTrue(error is RollbackError)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: rollbackTarget.path))
    }

    func testWriteUniqueExclusiveSkipsExistingFilesEvictedPlaceholdersAndSymlinks() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafspanUniqueExclusive-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let primary = dir.appendingPathComponent("Study Digest.md")
        let evictedSecondStub = dir.appendingPathComponent(".Study Digest 2.md.icloud")
        let symlinkThird = dir.appendingPathComponent("Study Digest 3.md")
        let danglingTarget = dir.appendingPathComponent("missing-target.md")
        let symlinkFourth = dir.appendingPathComponent("Study Digest 4.md")
        let realTarget = dir.appendingPathComponent("outside-target.md")

        try Data("existing".utf8).write(to: primary)
        try Data("evicted".utf8).write(to: evictedSecondStub)
        try Data("outside".utf8).write(to: realTarget)
        try FileManager.default.createSymbolicLink(at: symlinkThird, withDestinationURL: danglingTarget)
        try FileManager.default.createSymbolicLink(at: symlinkFourth, withDestinationURL: realTarget)

        XCTAssertTrue(LeafspanCoordinatedFileIO.hasExistingItemOrPlaceholder(at: primary))
        XCTAssertTrue(LeafspanCoordinatedFileIO.hasExistingItemOrPlaceholder(at: dir.appendingPathComponent("Study Digest 2.md")))
        XCTAssertTrue(LeafspanCoordinatedFileIO.hasExistingItemOrPlaceholder(at: symlinkThird))
        XCTAssertTrue(LeafspanCoordinatedFileIO.hasExistingItemOrPlaceholder(at: symlinkFourth))
        XCTAssertFalse(LeafspanCoordinatedFileIO.hasExistingItemOrPlaceholder(at: dir.appendingPathComponent("Study Digest 5.md")))

        let written = try LeafspanCoordinatedFileIO.writeUniqueExclusive(
            Data("# New Digest\n".utf8),
            directory: dir,
            baseName: "Study Digest",
            forceCoordination: true
        )
        XCTAssertEqual(written.lastPathComponent, "Study Digest 5.md")
        XCTAssertEqual(try String(contentsOf: written, encoding: .utf8), "# New Digest\n")
        XCTAssertEqual(try String(contentsOf: primary, encoding: .utf8), "existing")
        XCTAssertEqual(try String(contentsOf: evictedSecondStub, encoding: .utf8), "evicted")
        XCTAssertEqual(try String(contentsOf: realTarget, encoding: .utf8), "outside")
    }

    func testCoordinatedUpdateAppendsAtomicallyRejectsSymlinksAndPreservesOnFailure() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafspanCoordinatedUpdate-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let noteURL = dir.appendingPathComponent("Note.md")
        try Data("# Title\r\nLine 1".utf8).write(to: noteURL)

        try LeafspanCoordinatedFileIO.coordinatedUpdate(
            at: noteURL,
            forceCoordination: true
        ) { existing in
            var next = existing
            next.append(Data("\r\nLine 2\r\n".utf8))
            return next
        }
        XCTAssertEqual(
            try String(contentsOf: noteURL, encoding: .utf8),
            "# Title\r\nLine 1\r\nLine 2\r\n"
        )

        // Transform failure leaves the original file untouched.
        struct UpdateFailure: Error {}
        XCTAssertThrowsError(
            try LeafspanCoordinatedFileIO.coordinatedUpdate(
                at: noteURL,
                forceCoordination: true
            ) { _ in
                throw UpdateFailure()
            }
        ) { error in
            XCTAssertTrue(error is UpdateFailure)
        }
        XCTAssertEqual(
            try String(contentsOf: noteURL, encoding: .utf8),
            "# Title\r\nLine 1\r\nLine 2\r\n"
        )

        // Symlinks are rejected without mutating the target.
        let outsideTarget = dir.appendingPathComponent("outside.md")
        let linkURL = dir.appendingPathComponent("link.md")
        try Data("original".utf8).write(to: outsideTarget)
        try FileManager.default.createSymbolicLink(at: linkURL, withDestinationURL: outsideTarget)
        XCTAssertThrowsError(
            try LeafspanCoordinatedFileIO.coordinatedUpdate(
                at: linkURL,
                forceCoordination: true
            ) { existing in
                var next = existing
                next.append(Data(" mutated".utf8))
                return next
            }
        )
        XCTAssertEqual(try String(contentsOf: outsideTarget, encoding: .utf8), "original")
    }
}
