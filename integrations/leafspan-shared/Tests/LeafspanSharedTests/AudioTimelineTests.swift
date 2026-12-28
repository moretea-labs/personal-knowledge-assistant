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
}
