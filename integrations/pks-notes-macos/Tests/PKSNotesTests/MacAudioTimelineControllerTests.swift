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
}
