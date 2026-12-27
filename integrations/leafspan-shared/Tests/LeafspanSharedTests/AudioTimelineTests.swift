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
}
