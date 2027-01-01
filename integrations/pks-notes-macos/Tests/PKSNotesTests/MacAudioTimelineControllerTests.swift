import AVFoundation
import Foundation
import LeafspanShared
@testable import PKSNotes
import XCTest

@MainActor
final class MacAudioTimelineControllerTests: XCTestCase {
    func testMissingManifestHidesBar() {
        let controller = MacAudioTimelineController()
        let url = URL(fileURLWithPath: "/tmp/nonexistent-leafnote-\(UUID().uuidString).leafnote")
        controller.applyManifestStatusForTesting(.missing, packageURL: url)
        XCTAssertEqual(controller.manifestState, .missing)
        XCTAssertFalse(controller.shouldShowBar)
        XCTAssertNil(controller.selectedRecording)
        XCTAssertTrue(controller.selectedMarkers.isEmpty)
    }

    func testLoadedManifestSelectsFirstRecordingAndSortsMarkers() {
        let controller = MacAudioTimelineController()
        let rec1 = LeafspanAudioRecordingEntry(id: "r1", fileName: "r1.m4a", title: "Lecture 1", durationSeconds: 180)
        let rec2 = LeafspanAudioRecordingEntry(id: "r2", fileName: "r2.m4a", title: "Lecture 2", durationSeconds: 90)
        let mLate = LeafspanAudioTimelineMarker(id: "m1", recordingID: "r1", pageIndex: 2, timestampSeconds: 75, label: "Summary")
        let mEarly = LeafspanAudioTimelineMarker(id: "m2", recordingID: "r1", pageIndex: 0, timestampSeconds: 12, label: "Intro")
        let mOther = LeafspanAudioTimelineMarker(id: "m3", recordingID: "r2", pageIndex: 1, timestampSeconds: 5, label: "Part 2")

        let manifest = LeafspanAudioTimelineManifest(recordings: [rec1, rec2], markers: [mLate, mEarly, mOther])
        let url = URL(fileURLWithPath: "/tmp/test-\(UUID().uuidString).leafnote")
        controller.applyManifestStatusForTesting(.loaded(manifest), packageURL: url)

        XCTAssertEqual(controller.manifestState, .loaded)
        XCTAssertTrue(controller.shouldShowBar)
        XCTAssertEqual(controller.selectedRecording?.id, "r1")
        XCTAssertEqual(controller.selectedMarkers.map(\.id), ["m2", "m1"])

        controller.selectRecording(id: "r2")
        XCTAssertEqual(controller.selectedRecording?.id, "r2")
        XCTAssertEqual(controller.selectedMarkers.map(\.id), ["m3"])
        XCTAssertEqual(controller.currentTimeSeconds, 0)
    }

    func testEvictedAndCorruptManifestsSurfaceBar() {
        let controller = MacAudioTimelineController()
        let url = URL(fileURLWithPath: "/tmp/test-\(UUID().uuidString).leafnote")

        controller.applyManifestStatusForTesting(.evictedPlaceholder, packageURL: url)
        XCTAssertEqual(controller.manifestState, .evictedPlaceholder)
        XCTAssertTrue(controller.shouldShowBar)

        controller.applyManifestStatusForTesting(.corrupt(Data("bad".utf8)), packageURL: url)
        XCTAssertEqual(controller.manifestState, .corrupt)
        XCTAssertTrue(controller.shouldShowBar)
    }

    func testPlaybackRateCyclingAndClamping() {
        let controller = MacAudioTimelineController()
        XCTAssertEqual(MacAudioTimelineController.nextPlaybackRate(after: 1.0), 1.25)
        XCTAssertEqual(MacAudioTimelineController.nextPlaybackRate(after: 2.0), 0.75)

        controller.playbackRate = 10.0
        XCTAssertEqual(controller.playbackRate, 2.5)
        controller.playbackRate = 0.1
        XCTAssertEqual(controller.playbackRate, 0.5)
        XCTAssertEqual(MacAudioTimelineController.formattedRate(1.0), "1×")
        XCTAssertEqual(MacAudioTimelineController.formattedRate(1.25), "1.25×")
    }

    func testResolvedPageIndexClampsToPageCount() {
        let marker = LeafspanAudioTimelineMarker(recordingID: "r1", pageIndex: 9, timestampSeconds: 30)
        XCTAssertEqual(MacAudioTimelineController.resolvedPageIndex(for: marker, pageCount: 5), 4)
        XCTAssertEqual(MacAudioTimelineController.resolvedPageIndex(for: marker, pageCount: 0), 0)
    }

    func testSelectRecordingResetsSelectedFileStateBeforeAsyncAvailabilityCompletes() async throws {
        let tempPackage = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-audio-test-\(UUID().uuidString).leafnote", isDirectory: true)
        let audioDir = tempPackage.appendingPathComponent("audio", isDirectory: true)
        try FileManager.default.createDirectory(at: audioDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempPackage) }

        let rec1URL = audioDir.appendingPathComponent("r1.m4a")
        try Data("stub-audio-1".utf8).write(to: rec1URL)
        // Intentionally do NOT create r2.m4a so r2 resolves to .missing.

        let rec1 = LeafspanAudioRecordingEntry(id: "r1", fileName: "r1.m4a", title: "Part 1", durationSeconds: 60)
        let rec2 = LeafspanAudioRecordingEntry(id: "r2", fileName: "r2.m4a", title: "Part 2", durationSeconds: 45)
        let markerOnRec2 = LeafspanAudioTimelineMarker(id: "m2", recordingID: "r2", pageIndex: 1, timestampSeconds: 12, label: "Jump")
        let manifest = LeafspanAudioTimelineManifest(recordings: [rec1, rec2], markers: [markerOnRec2])

        let controller = MacAudioTimelineController()
        controller.applyManifestStatusForTesting(.loaded(manifest), packageURL: tempPackage)

        // Wait briefly for r1 availability to settle to .available(rec1URL).
        for _ in 0..<20 {
            if case .available = controller.selectedFileState { break }
            try? await Task.sleep(nanoseconds: 25_000_000)
        }
        if case .available(let url) = controller.selectedFileState {
            XCTAssertEqual(url.lastPathComponent, "r1.m4a")
        } else {
            XCTFail("Expected r1.m4a to resolve as available, got \(controller.selectedFileState)")
        }

        // Switching to r2 must immediately invalidate selectedFileState instead of keeping r1's URL.
        controller.selectRecording(id: "r2")
        XCTAssertEqual(controller.selectedRecordingID, "r2")
        XCTAssertEqual(controller.selectedFileState, .unknown)

        // Jumping to a marker on r2 when r2.m4a is missing must surface missing error, never play r1.
        var navigatedPage: Int?
        controller.jumpToMarker(markerOnRec2, pageCount: 3) { navigatedPage = $0 }
        XCTAssertEqual(navigatedPage, 1)

        for _ in 0..<20 {
            if controller.selectedFileState == .missing { break }
            try? await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTAssertEqual(controller.selectedFileState, .missing)
        XCTAssertFalse(controller.isPlaying)
        XCTAssertNotNil(controller.errorMessage)
    }

    func testRequestDownloadRecoversWhenEvictedManifestArrives() async throws {
        let tempPackage = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-icloud-test-\(UUID().uuidString).leafnote", isDirectory: true)
        let audioDir = tempPackage.appendingPathComponent("audio", isDirectory: true)
        try FileManager.default.createDirectory(at: audioDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempPackage) }

        let controller = MacAudioTimelineController()
        controller.downloadPollIntervalNanoseconds = 20_000_000
        controller.downloadMaxPollAttempts = 20
        controller.startUbiquitousDownloadHandler = { _ in
            // Simulate iCloud materializing timeline.json shortly after download starts.
            let store = LeafspanAudioTimelineStore(packageRootURL: tempPackage)
            let rec = LeafspanAudioRecordingEntry(id: "r1", fileName: "r1.m4a", title: "Cloud Recording", durationSeconds: 30)
            let manifest = LeafspanAudioTimelineManifest(recordings: [rec], markers: [])
            try store.saveManifest(manifest)
        }

        controller.applyManifestStatusForTesting(.evictedPlaceholder, packageURL: tempPackage)
        XCTAssertEqual(controller.manifestState, .evictedPlaceholder)

        controller.requestDownload()
        XCTAssertTrue(controller.isDownloadingUbiquitousItem)

        for _ in 0..<30 {
            if !controller.isDownloadingUbiquitousItem && controller.manifestState == .loaded { break }
            try? await Task.sleep(nanoseconds: 25_000_000)
        }

        XCTAssertFalse(controller.isDownloadingUbiquitousItem)
        XCTAssertNil(controller.statusMessage)
        XCTAssertEqual(controller.manifestState, .loaded)
        XCTAssertEqual(controller.manifest.recordings.first?.id, "r1")
    }

    func testRequestDownloadTimesOutCleanlyWithoutPermanentStuckState() async throws {
        let tempPackage = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-icloud-timeout-\(UUID().uuidString).leafnote", isDirectory: true)
        let audioDir = tempPackage.appendingPathComponent("audio", isDirectory: true)
        try FileManager.default.createDirectory(at: audioDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempPackage) }

        // Place an evicted iCloud placeholder so loadManifestStatus() keeps returning .evictedPlaceholder.
        let placeholderURL = audioDir.appendingPathComponent(".timeline.json.icloud")
        try Data("placeholder".utf8).write(to: placeholderURL)

        let controller = MacAudioTimelineController()
        controller.downloadPollIntervalNanoseconds = 10_000_000
        controller.downloadMaxPollAttempts = 2
        controller.startUbiquitousDownloadHandler = { _ in }

        controller.applyManifestStatusForTesting(.evictedPlaceholder, packageURL: tempPackage)
        controller.requestDownload()
        XCTAssertTrue(controller.isDownloadingUbiquitousItem)

        for _ in 0..<30 {
            if !controller.isDownloadingUbiquitousItem { break }
            try? await Task.sleep(nanoseconds: 25_000_000)
        }

        XCTAssertFalse(controller.isDownloadingUbiquitousItem)
        XCTAssertNil(controller.statusMessage)
        XCTAssertNotNil(controller.errorMessage)
    }

    func testStaleAudioPlayerDelegateCallbackIsIgnored() async throws {
        let controller = MacAudioTimelineController()
        // Create an unrelated AVAudioPlayer backed by a tiny valid WAV buffer.
        let wavData = Self.makeSilentWAVData()
        let unrelatedPlayer = try AVAudioPlayer(data: wavData)

        controller.audioPlayerDecodeErrorDidOccur(
            unrelatedPlayer,
            error: NSError(domain: "TestAudio", code: 42, userInfo: [NSLocalizedDescriptionKey: "Stale decode error"])
        )
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertNil(controller.errorMessage, "Stale delegate callbacks from non-active players must be ignored.")
    }

    private static func makeSilentWAVData() -> Data {
        var data = Data()
        let sampleRate: UInt32 = 8000
        let numSamples: UInt32 = 800
        let dataSize = numSamples * 2
        let chunkSize = 36 + dataSize
        data.append(contentsOf: "RIFF".utf8)
        withUnsafeBytes(of: chunkSize.littleEndian) { data.append(contentsOf: $0) }
        data.append(contentsOf: "WAVEfmt ".utf8)
        withUnsafeBytes(of: UInt32(16).littleEndian) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt16(1).littleEndian) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt16(1).littleEndian) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: sampleRate.littleEndian) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: (sampleRate * 2).littleEndian) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt16(2).littleEndian) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt16(16).littleEndian) { data.append(contentsOf: $0) }
        data.append(contentsOf: "data".utf8)
        withUnsafeBytes(of: dataSize.littleEndian) { data.append(contentsOf: $0) }
        data.append(Data(count: Int(dataSize)))
        return data
    }

    func testResolvedPageIndexPrefersStablePageIDOverStalePageIndex() {
        let marker = LeafspanAudioTimelineMarker(
            id: "m-anchored",
            recordingID: "r1",
            pageIndex: 1,
            pageID: "page-beta",
            timestampSeconds: 22,
            label: "Anchor"
        )
        let reorderedIDs = ["page-gamma", "page-alpha", "page-beta"]
        XCTAssertEqual(
            MacAudioTimelineController.resolvedPageIndex(for: marker, pageIDs: reorderedIDs, pageCount: 3),
            2
        )
        // Falls back to clamped pageIndex if pageID is no longer present.
        XCTAssertEqual(
            MacAudioTimelineController.resolvedPageIndex(for: marker, pageIDs: ["page-only"], pageCount: 1),
            0
        )
    }

    func testJumpToMarkerUsesStablePageIDWhenPagesWereReordered() {
        let rec = LeafspanAudioRecordingEntry(id: "r1", fileName: "r1.m4a", title: "Lecture", durationSeconds: 60)
        let marker = LeafspanAudioTimelineMarker(
            id: "m-reorder",
            recordingID: "r1",
            pageIndex: 0,
            pageID: "pg-target",
            timestampSeconds: 18,
            label: "Moved section"
        )
        let controller = MacAudioTimelineController()
        let url = URL(fileURLWithPath: "/tmp/test-reorder-\(UUID().uuidString).leafnote")
        controller.applyManifestStatusForTesting(
            .loaded(LeafspanAudioTimelineManifest(recordings: [rec], markers: [marker])),
            packageURL: url
        )

        var navigatedPage: Int?
        controller.jumpToMarker(
            marker,
            pageIDs: ["pg-1", "pg-2", "pg-target"],
            pageCount: 3
        ) { navigatedPage = $0 }
        XCTAssertEqual(navigatedPage, 2)
        XCTAssertEqual(
            controller.markers(forPage: 2, pageID: "pg-target", pageIDs: ["pg-1", "pg-2", "pg-target"]).map(\.id),
            ["m-reorder"]
        )
    }
}
