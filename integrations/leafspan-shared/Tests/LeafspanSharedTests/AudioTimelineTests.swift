import Foundation
import XCTest
@testable import LeafspanShared

final class AudioTimelineTests: XCTestCase {
    func testFormatTimestamp() {
        XCTAssertEqual(LeafspanAudioTimelineFormatting.formatTimestamp(-5), "00:00")
        XCTAssertEqual(LeafspanAudioTimelineFormatting.formatTimestamp(0), "00:00")
        XCTAssertEqual(LeafspanAudioTimelineFormatting.formatTimestamp(65.8), "01:05")
        XCTAssertEqual(LeafspanAudioTimelineFormatting.formatTimestamp(3661), "1:01:01")
    }

    func testSanitizedFileName() {
        XCTAssertEqual(
            LeafspanAudioTimelineFormatting.sanitizedAudioFileName(id: "../abc_123-xyz"),
            "abc_123-xyz.m4a"
        )
    }

    func testSaveLoadAndDeleteRecordingWithMarkers() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-audio-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)

        let store = LeafspanAudioTimelineStore(packageRootURL: tempRoot)
        var manifest = store.loadManifest()
        XCTAssertTrue(manifest.recordings.isEmpty)

        var entry = store.makeNewRecordingEntry(title: "Lecture 1", id: "rec-1")
        entry.durationSeconds = 128.4
        let audioURL = try store.audioFileURL(for: entry)
        try store.ensureAudioDirectory()
        try Data("fake-m4a".utf8).write(to: audioURL)

        let m1 = LeafspanAudioTimelineMarker(recordingID: "rec-1", pageIndex: 2, timestampSeconds: 45, label: "Key formula")
        let m2 = LeafspanAudioTimelineMarker(recordingID: "rec-1", pageIndex: 0, timestampSeconds: 10, label: "Intro")
        manifest.recordings = [entry]
        manifest.markers = [m1, m2]
        try store.saveManifest(manifest)

        let reloaded = store.loadManifest()
        XCTAssertEqual(reloaded.recordings.count, 1)
        XCTAssertEqual(reloaded.recordings.first?.title, "Lecture 1")
        XCTAssertEqual(reloaded.markers(forRecording: "rec-1").map(\.timestampSeconds), [10, 45])
        XCTAssertEqual(reloaded.markers(forPage: 2).map(\.label), ["Key formula"])

        var mutable = reloaded
        try store.deleteRecording(id: "rec-1", from: &mutable)
        XCTAssertFalse(FileManager.default.fileExists(atPath: audioURL.path))
        XCTAssertTrue(store.loadManifest().recordings.isEmpty)
        XCTAssertTrue(store.loadManifest().markers.isEmpty)
    }

    func testRejectsPathTraversalFileName() {
        let store = LeafspanAudioTimelineStore(packageRootURL: URL(fileURLWithPath: "/tmp/example.leafnote"))
        XCTAssertThrowsError(try store.containedAudioURL(fileName: "../evil.m4a"))
        XCTAssertThrowsError(try store.containedAudioURL(fileName: "sub/evil.m4a"))
        XCTAssertThrowsError(try store.containedAudioURL(fileName: ""))
    }

    func testLoadManifestStatusDetectsCorruptAndEvictedAndSavePreservesCorruptBackup() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-audio-corrupt-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)

        let store = LeafspanAudioTimelineStore(packageRootURL: tempRoot)
        XCTAssertEqual(store.loadManifestStatus(), .missing)

        try store.ensureAudioDirectory()
        let corruptPayload = Data("{not valid json".utf8)
        try corruptPayload.write(to: store.manifestURL)
        XCTAssertEqual(store.loadManifestStatus(), .corrupt(corruptPayload))
        XCTAssertTrue(store.loadManifest().recordings.isEmpty)

        var fresh = LeafspanAudioTimelineManifest()
        fresh.recordings.append(store.makeNewRecordingEntry(title: "New", id: "rec-new"))
        try store.saveManifest(fresh)

        let items = try FileManager.default.contentsOfDirectory(at: store.audioDirectoryURL, includingPropertiesForKeys: nil)
        let backups = items.filter { $0.lastPathComponent.hasPrefix("timeline.corrupt-") }
        XCTAssertEqual(backups.count, 1)
        XCTAssertEqual(try Data(contentsOf: backups[0]), corruptPayload)
        XCTAssertEqual(store.loadManifest().recordings.map(\.id), ["rec-new"])
    }

    func testEvictedPlaceholderDetectionForManifestAndAudioAndDeleteRemovesPlaceholder() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-audio-cloud-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)

        let store = LeafspanAudioTimelineStore(packageRootURL: tempRoot)
        try store.ensureAudioDirectory()

        let manifestPlaceholder = store.audioDirectoryURL.appendingPathComponent(".timeline.json.icloud")
        try Data("stub".utf8).write(to: manifestPlaceholder)
        XCTAssertEqual(store.loadManifestStatus(), .evictedPlaceholder)
        XCTAssertThrowsError(try store.saveManifest(LeafspanAudioTimelineManifest()))
        try FileManager.default.removeItem(at: manifestPlaceholder)

        let entry = store.makeNewRecordingEntry(title: "Cloud Lecture", id: "rec-cloud")
        var manifest = LeafspanAudioTimelineManifest(recordings: [entry])
        try store.saveManifest(manifest)

        let expectedAudioURL = try store.audioFileURL(for: entry)
        XCTAssertEqual(try store.audioFileAvailability(for: entry), .missing(expectedAudioURL))

        let audioPlaceholder = store.audioDirectoryURL.appendingPathComponent(".\(entry.fileName).icloud")
        try Data("stub".utf8).write(to: audioPlaceholder)
        XCTAssertEqual(
            try store.audioFileAvailability(for: entry),
            .evictedPlaceholder(downloadTarget: audioPlaceholder)
        )

        try store.deleteRecording(id: entry.id, from: &manifest)
        XCTAssertFalse(FileManager.default.fileExists(atPath: audioPlaceholder.path))
        XCTAssertTrue(store.loadManifest().recordings.isEmpty)
    }

    func testAdjustingForDeletedPageReindexesSubsequentMarkersAndClampsDeletedPage() {
        var manifest = LeafspanAudioTimelineManifest(
            recordings: [],
            markers: [
                LeafspanAudioTimelineMarker(id: "m0", recordingID: "r1", pageIndex: 0, timestampSeconds: 5),
                LeafspanAudioTimelineMarker(id: "m1", recordingID: "r1", pageIndex: 1, timestampSeconds: 15),
                LeafspanAudioTimelineMarker(id: "m2", recordingID: "r1", pageIndex: 2, timestampSeconds: 25),
                LeafspanAudioTimelineMarker(id: "m3", recordingID: "r1", pageIndex: 4, timestampSeconds: 35),
            ]
        )

        // Delete page 1 out of 5 pages -> 4 pages remain (0..3).
        let changed = manifest.adjustingForDeletedPage(at: 1, remainingPageCount: 4)
        XCTAssertTrue(changed)
        XCTAssertEqual(manifest.markers.map(\.pageIndex), [0, 1, 1, 3])

        // Delete the last page (page 3 out of 4) -> 3 pages remain (0..2).
        XCTAssertTrue(manifest.adjustingForDeletedPage(at: 3, remainingPageCount: 3))
        XCTAssertEqual(manifest.markers.map(\.pageIndex), [0, 1, 1, 2])
    }

    func testAdjustingForMovedAndInsertedPagesReindexesMarkersAccurately() {
        var manifest = LeafspanAudioTimelineManifest(
            recordings: [],
            markers: [
                LeafspanAudioTimelineMarker(id: "m0", recordingID: "r1", pageIndex: 0, timestampSeconds: 5),
                LeafspanAudioTimelineMarker(id: "m1", recordingID: "r1", pageIndex: 1, timestampSeconds: 15),
                LeafspanAudioTimelineMarker(id: "m2", recordingID: "r1", pageIndex: 2, timestampSeconds: 25),
                LeafspanAudioTimelineMarker(id: "m3", recordingID: "r1", pageIndex: 3, timestampSeconds: 35),
            ]
        )

        // Move page 0 -> page 2: [P0, P1, P2, P3] -> [P1, P2, P0, P3]
        XCTAssertTrue(manifest.adjustingForMovedPage(from: 0, to: 2))
        XCTAssertEqual(manifest.markers.map(\.pageIndex), [2, 0, 1, 3])

        // Move page 3 -> page 1: [P1, P2, P0, P3] -> [P1, P3, P2, P0]
        XCTAssertTrue(manifest.adjustingForMovedPage(from: 3, to: 1))
        XCTAssertEqual(manifest.markers.map(\.pageIndex), [3, 0, 2, 1])

        // No-op move returns false.
        XCTAssertFalse(manifest.adjustingForMovedPage(from: 1, to: 1))

        // Insert page at index 2: pages >= 2 shift by +1.
        XCTAssertTrue(manifest.adjustingForInsertedPage(at: 2))
        XCTAssertEqual(manifest.markers.map(\.pageIndex), [4, 0, 3, 1])
    }

    func testRejectsSymlinkedAudioDirectoryAndPreservesExternalFiles() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory
            .appendingPathComponent("leafspan-audio-symdir-\(UUID().uuidString)", isDirectory: true)
        let pkg = base.appendingPathComponent("Note.leafnote", isDirectory: true)
        let outside = base.appendingPathComponent("Outside", isDirectory: true)
        try fm.createDirectory(at: pkg, withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }

        let outsideManifest = outside.appendingPathComponent("timeline.json")
        let outsideAudio = outside.appendingPathComponent("rec-ext.m4a")
        let sentinelJSON = Data("{\"schemaVersion\":1,\"recordings\":[],\"markers\":[]}".utf8)
        let sentinelAudio = Data("external-audio".utf8)
        try sentinelJSON.write(to: outsideManifest)
        try sentinelAudio.write(to: outsideAudio)

        try fm.createSymbolicLink(at: pkg.appendingPathComponent("audio"), withDestinationURL: outside)

        let store = LeafspanAudioTimelineStore(packageRootURL: pkg)
        if case .unreadable = store.loadManifestStatus() {
            // expected
        } else {
            XCTFail("Expected .unreadable for symlinked audio directory")
        }
        XCTAssertThrowsError(try store.ensureAudioDirectory())
        XCTAssertThrowsError(try store.saveManifest(LeafspanAudioTimelineManifest()))

        let entry = store.makeNewRecordingEntry(title: "Ext", id: "rec-ext")
        XCTAssertThrowsError(try store.audioFileURL(for: entry))
        XCTAssertThrowsError(try store.audioFileAvailability(for: entry))
        var manifest = LeafspanAudioTimelineManifest(recordings: [entry])
        XCTAssertThrowsError(try store.deleteRecording(id: entry.id, from: &manifest))

        XCTAssertEqual(try Data(contentsOf: outsideManifest), sentinelJSON)
        XCTAssertEqual(try Data(contentsOf: outsideAudio), sentinelAudio)
    }

    func testRejectsSymlinkedManifestAudioFileAndPlaceholder() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory
            .appendingPathComponent("leafspan-audio-symfile-\(UUID().uuidString)", isDirectory: true)
        let pkg = base.appendingPathComponent("Note.leafnote", isDirectory: true)
        let outside = base.appendingPathComponent("Outside", isDirectory: true)
        try fm.createDirectory(at: pkg, withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }

        let outsideSecret = outside.appendingPathComponent("secret.json")
        let outsideSecretData = Data("{\"schemaVersion\":1,\"recordings\":[],\"markers\":[]}".utf8)
        try outsideSecretData.write(to: outsideSecret)

        let store = LeafspanAudioTimelineStore(packageRootURL: pkg)
        try store.ensureAudioDirectory()
        try fm.createSymbolicLink(at: store.manifestURL, withDestinationURL: outsideSecret)

        if case .unreadable = store.loadManifestStatus() {
            // expected
        } else {
            XCTFail("Expected .unreadable for symlinked manifest")
        }
        XCTAssertThrowsError(try store.saveManifest(LeafspanAudioTimelineManifest()))
        XCTAssertEqual(try Data(contentsOf: outsideSecret), outsideSecretData)

        // Replace symlinked manifest with real manifest, then test symlinked audio & placeholder files.
        try fm.removeItem(at: store.manifestURL)
        let entry = store.makeNewRecordingEntry(title: "Secret", id: "rec-sym")
        var manifest = LeafspanAudioTimelineManifest(recordings: [entry])
        try store.saveManifest(manifest)

        let outsideAudio = outside.appendingPathComponent("secret.m4a")
        try Data("secret-audio".utf8).write(to: outsideAudio)
        let audioLink = store.audioDirectoryURL.appendingPathComponent(entry.fileName)
        try fm.createSymbolicLink(at: audioLink, withDestinationURL: outsideAudio)

        XCTAssertThrowsError(try store.audioFileURL(for: entry))
        XCTAssertThrowsError(try store.audioFileAvailability(for: entry))
        XCTAssertThrowsError(try store.deleteRecording(id: entry.id, from: &manifest))
        XCTAssertEqual(manifest.recordings.count, 1)
        XCTAssertTrue(fm.fileExists(atPath: outsideAudio.path))

        try fm.removeItem(at: audioLink)
        let placeholderLink = store.audioDirectoryURL.appendingPathComponent(".\(entry.fileName).icloud")
        try fm.createSymbolicLink(at: placeholderLink, withDestinationURL: outsideAudio)
        XCTAssertThrowsError(try store.audioFileAvailability(for: entry))
        XCTAssertThrowsError(try store.deleteRecording(id: entry.id, from: &manifest))
        XCTAssertEqual(manifest.recordings.count, 1)
        XCTAssertTrue(fm.fileExists(atPath: outsideAudio.path))
    }

    func testDetectsEvictedAudioDirectoryPlaceholderAndNonDirectoryCollision() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory
            .appendingPathComponent("leafspan-audio-dircloud-\(UUID().uuidString)", isDirectory: true)
        let pkg = base.appendingPathComponent("Note.leafnote", isDirectory: true)
        try fm.createDirectory(at: pkg, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }

        let store = LeafspanAudioTimelineStore(packageRootURL: pkg)
        let audioDirPlaceholder = pkg.appendingPathComponent(".audio.icloud")
        try Data("stub".utf8).write(to: audioDirPlaceholder)
        XCTAssertEqual(store.loadManifestStatus(), .evictedPlaceholder)
        XCTAssertThrowsError(try store.ensureAudioDirectory())
        XCTAssertThrowsError(try store.saveManifest(LeafspanAudioTimelineManifest()))
        try fm.removeItem(at: audioDirPlaceholder)

        // Regular file at audio/ path must fail safely without clobbering.
        try Data("not-a-dir".utf8).write(to: store.audioDirectoryURL)
        if case .unreadable = store.loadManifestStatus() {
            // expected
        } else {
            XCTFail("Expected .unreadable when audio path is a regular file")
        }
        XCTAssertThrowsError(try store.ensureAudioDirectory())
        XCTAssertEqual(try Data(contentsOf: store.audioDirectoryURL), Data("not-a-dir".utf8))

        // Symlinked package root itself must be rejected.
        let symlinkPkg = base.appendingPathComponent("Symlink.leafnote")
        try fm.createSymbolicLink(at: symlinkPkg, withDestinationURL: pkg)
        let symlinkStore = LeafspanAudioTimelineStore(packageRootURL: symlinkPkg)
        if case .unreadable = symlinkStore.loadManifestStatus() {
            // expected
        } else {
            XCTFail("Expected .unreadable when packageRootURL is a symlink")
        }
        XCTAssertThrowsError(try symlinkStore.ensureAudioDirectory())
    }

    func testV1ManifestLoadsBackwardCompatiblyAndUpgradesToV2OnSave() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-audio-v1-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)

        let store = LeafspanAudioTimelineStore(packageRootURL: tempRoot)
        try store.ensureAudioDirectory()
        let v1JSON = """
        {
          "schemaVersion": 1,
          "recordings": [
            {
              "id": "rec-v1",
              "fileName": "rec-v1.m4a",
              "title": "Legacy Lecture",
              "createdAt": "2026-12-01T00:00:00Z",
              "durationSeconds": 42.5
            }
          ],
          "markers": [
            {
              "id": "m-v1",
              "recordingID": "rec-v1",
              "pageIndex": 1,
              "timestampSeconds": 12.0,
              "label": "Intro",
              "createdAt": "2026-12-01T00:00:12Z"
            }
          ]
        }
        """
        try Data(v1JSON.utf8).write(to: store.manifestURL)

        guard case .loaded(var manifest) = store.loadManifestStatus() else {
            return XCTFail("Expected v1 manifest to load cleanly without reporting corrupt")
        }
        XCTAssertEqual(manifest.schemaVersion, 1)
        XCTAssertEqual(manifest.markers.first?.pageID, nil)
        XCTAssertEqual(manifest.markers.first?.pageIndex, 1)

        XCTAssertTrue(manifest.reconcilingPageIDs(["pg-a", "pg-b", "pg-c"]))
        XCTAssertEqual(manifest.markers.first?.pageID, "pg-b")

        try store.saveManifest(manifest)
        let upgraded = store.loadManifest()
        XCTAssertEqual(upgraded.schemaVersion, LeafspanAudioTimelineManifest.currentSchemaVersion)
        XCTAssertEqual(upgraded.markers.first?.pageID, "pg-b")
    }

    func testStablePageIDAnchoringAndRecordingMarkerMutations() {
        let rec = LeafspanAudioRecordingEntry(id: "r1", fileName: "r1.m4a", title: "Recording 1", durationSeconds: 120)
        let m1 = LeafspanAudioTimelineMarker(id: "m1", recordingID: "r1", pageIndex: 1, pageID: "pg-2", timestampSeconds: 15, label: "Theorem")
        let m2 = LeafspanAudioTimelineMarker(id: "m2", recordingID: "r1", pageIndex: 2, pageID: "pg-3", timestampSeconds: 40, label: "Proof")
        var manifest = LeafspanAudioTimelineManifest(recordings: [rec], markers: [m1, m2])

        // Reordered pages: pg-2 moved from index 1 to index 0, pg-new inserted at 1, pg-3 moved to 3.
        let reorderedIDs = ["pg-2", "pg-new", "pg-1", "pg-3"]
        XCTAssertEqual(m1.resolvedPageIndex(in: reorderedIDs), 0)
        XCTAssertEqual(m2.resolvedPageIndex(in: reorderedIDs), 3)
        XCTAssertEqual(manifest.markers(forPageIndex: 0, pageID: "pg-2", pageIDs: reorderedIDs).map(\.id), ["m1"])

        XCTAssertTrue(manifest.reconcilingPageIDs(reorderedIDs))
        XCTAssertEqual(manifest.markers.first(where: { $0.id == "m1" })?.pageIndex, 0)
        XCTAssertEqual(manifest.markers.first(where: { $0.id == "m2" })?.pageIndex, 3)

        // Rename recording, edit marker label, delete marker
        XCTAssertFalse(manifest.renameRecording(id: "r1", title: "   "))
        XCTAssertTrue(manifest.renameRecording(id: "r1", title: "  Calculus Week 3  "))
        XCTAssertEqual(manifest.recordings.first?.title, "Calculus Week 3")

        XCTAssertTrue(manifest.updateMarkerLabel(id: "m1", label: "Key Theorem"))
        XCTAssertEqual(manifest.markers.first(where: { $0.id == "m1" })?.label, "Key Theorem")

        XCTAssertTrue(manifest.deleteMarker(id: "m2"))
        XCTAssertEqual(manifest.markers.map(\.id), ["m1"])
        XCTAssertFalse(manifest.deleteMarker(id: "m2"))
    }
}
