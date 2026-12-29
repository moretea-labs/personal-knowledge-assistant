import AVFoundation
import LeafspanShared
import XCTest
@testable import Leafspan

@MainActor
final class LeafspanIPadAudioTimelineControllerTests: XCTestCase {
    private var tempDirectory: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-audio-timeline-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDirectory {
            try? FileManager.default.removeItem(at: tempDirectory)
        }
        try super.tearDownWithError()
    }

    private func makeSilentWAVFile(named name: String, durationSeconds: Double = 0.1) throws -> URL {
        let url = tempDirectory.appendingPathComponent(name)
        let sampleRate: UInt32 = 8000
        let numSamples = UInt32(max(800, Int((Double(sampleRate) * durationSeconds).rounded())))
        let dataSize: UInt32 = numSamples * 2
        let fileSize: UInt32 = 36 + dataSize

        var data = Data()
        data.append(contentsOf: "RIFF".utf8)
        data.append(withUnsafeBytes(of: fileSize.littleEndian) { Data($0) })
        data.append(contentsOf: "WAVE".utf8)
        data.append(contentsOf: "fmt ".utf8)
        data.append(withUnsafeBytes(of: UInt32(16).littleEndian) { Data($0) })
        data.append(withUnsafeBytes(of: UInt16(1).littleEndian) { Data($0) }) // PCM
        data.append(withUnsafeBytes(of: UInt16(1).littleEndian) { Data($0) }) // mono
        data.append(withUnsafeBytes(of: sampleRate.littleEndian) { Data($0) })
        data.append(withUnsafeBytes(of: (sampleRate * 2).littleEndian) { Data($0) })
        data.append(withUnsafeBytes(of: UInt16(2).littleEndian) { Data($0) })
        data.append(withUnsafeBytes(of: UInt16(16).littleEndian) { Data($0) })
        data.append(contentsOf: "data".utf8)
        data.append(withUnsafeBytes(of: dataSize.littleEndian) { Data($0) })
        data.append(Data(count: Int(dataSize)))
        try data.write(to: url)
        return url
    }

    func testStalePlayerDidFinishPlayingIsIgnored() async throws {
        let controller = IPadAudioTimelineController()
        let staleURL = try makeSilentWAVFile(named: "stale.wav")
        let stalePlayer = try AVAudioPlayer(contentsOf: staleURL)

        controller.audioPlayerDidFinishPlaying(stalePlayer, successfully: false)
        await Task.yield()
        try await Task.sleep(nanoseconds: 50_000_000)

        XCTAssertNil(controller.errorMessage)
        XCTAssertFalse(controller.isPlaying)
        XCTAssertEqual(controller.currentTimeSeconds, 0)
    }

    func testStaleRecorderCallbacksAreIgnored() async throws {
        let controller = IPadAudioTimelineController()
        let staleURL = tempDirectory.appendingPathComponent("stale-rec.m4a")
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 44100.0,
            AVNumberOfChannelsKey: 1
        ]
        let staleRecorder = try AVAudioRecorder(url: staleURL, settings: settings)
        let sampleError = NSError(domain: "LeafspanAudioTest", code: 42, userInfo: [NSLocalizedDescriptionKey: "stale encode error"])

        controller.audioRecorderDidFinishRecording(staleRecorder, successfully: false)
        controller.audioRecorderEncodeErrorDidOccur(staleRecorder, error: sampleError)
        await Task.yield()
        try await Task.sleep(nanoseconds: 50_000_000)

        XCTAssertNil(controller.errorMessage)
        XCTAssertFalse(controller.isRecording)
    }

    func testInterruptionAndRouteChangeHandlersAreSafeWhenIdle() {
        let controller = IPadAudioTimelineController()

        controller.handleAudioSessionInterruption(typeRawValue: AVAudioSession.InterruptionType.began.rawValue)
        controller.handleAudioSessionInterruption(typeRawValue: AVAudioSession.InterruptionType.ended.rawValue)
        controller.handleAudioRouteChange(reasonRawValue: AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue)
        controller.handleAudioRouteChange(reasonRawValue: AVAudioSession.RouteChangeReason.newDeviceAvailable.rawValue)

        XCTAssertFalse(controller.isRecording)
        XCTAssertFalse(controller.isPlaying)
        XCTAssertNil(controller.errorMessage)
    }

    func testConfigureFlagsEvictedManifestAndBlocksOverwrite() throws {
        let store = LeafspanAudioTimelineStore(packageRootURL: tempDirectory)
        try store.ensureAudioDirectory()
        let placeholder = store.audioDirectoryURL.appendingPathComponent(".timeline.json.icloud")
        try Data("stub".utf8).write(to: placeholder)

        let controller = IPadAudioTimelineController()
        controller.configure(packageURL: tempDirectory)

        XCTAssertTrue(controller.manifestBlockedByCloudPlaceholder)
        XCTAssertNotNil(controller.errorMessage)

        let entry = store.makeNewRecordingEntry(title: "Cloud Note", id: "rec-1")
        controller.deleteRecording(entry)
        XCTAssertTrue(FileManager.default.fileExists(atPath: placeholder.path))
    }

    func testPlaybackDetectsEvictedAudioPlaceholderAndRetryRecovers() throws {
        let store = LeafspanAudioTimelineStore(packageRootURL: tempDirectory)
        let entry = store.makeNewRecordingEntry(title: "Lecture", id: "rec-1")
        try store.saveManifest(LeafspanAudioTimelineManifest(recordings: [entry]))

        let placeholder = store.audioDirectoryURL.appendingPathComponent(".\(entry.fileName).icloud")
        try Data("stub".utf8).write(to: placeholder)

        let controller = IPadAudioTimelineController()
        controller.configure(packageURL: tempDirectory)
        XCTAssertNil(controller.errorMessage)

        controller.startOrResumePlayback()
        XCTAssertFalse(controller.isPlaying)
        XCTAssertNotNil(controller.errorMessage)
        XCTAssertNotEqual(controller.errorMessage, String(localized: "Audio file is missing from this note package."))

        // Simulate iCloud download completing: remove placeholder and put real audio file.
        try FileManager.default.removeItem(at: placeholder)
        let wavData = try Data(contentsOf: try makeSilentWAVFile(named: "downloaded.wav"))
        try wavData.write(to: try store.audioFileURL(for: entry))

        controller.retrySyncAndLoad()
        XCTAssertNil(controller.errorMessage)
    }

    func testConfigurePreservesWarningForCorruptManifestAndPageDeletionAdjustsMarkers() throws {
        let store = LeafspanAudioTimelineStore(packageRootURL: tempDirectory)
        try store.ensureAudioDirectory()
        try Data("corrupt-json".utf8).write(to: store.manifestURL)

        let controller = IPadAudioTimelineController()
        controller.configure(packageURL: tempDirectory)
        XCTAssertFalse(controller.manifestBlockedByCloudPlaceholder)
        XCTAssertNotNil(controller.errorMessage)

        // Replace with valid manifest containing markers on pages 0, 1, 2
        let entry = store.makeNewRecordingEntry(title: "Lecture 2", id: "rec-2")
        let manifest = LeafspanAudioTimelineManifest(
            recordings: [entry],
            markers: [
                LeafspanAudioTimelineMarker(id: "m1", recordingID: entry.id, pageIndex: 0, timestampSeconds: 1),
                LeafspanAudioTimelineMarker(id: "m2", recordingID: entry.id, pageIndex: 2, timestampSeconds: 12),
            ]
        )
        try store.saveManifest(manifest)
        controller.configure(packageURL: tempDirectory)
        XCTAssertNil(controller.errorMessage)

        controller.adjustMarkersForDeletedPage(at: 1, remainingPageCount: 2)
        XCTAssertEqual(controller.selectedMarkers.map(\.pageIndex), [0, 1])
        XCTAssertEqual(store.loadManifest().markers.map(\.pageIndex), [0, 1])
    }

    func testPrePlaySeekIsPreservedWhenStartingPlaybackAndReplayResetsAtEnd() throws {
        let store = LeafspanAudioTimelineStore(packageRootURL: tempDirectory)
        let entry = LeafspanAudioRecordingEntry(
            id: "rec-seek",
            fileName: "rec-seek.wav",
            title: "Seekable",
            durationSeconds: 1.0
        )
        try store.saveManifest(LeafspanAudioTimelineManifest(recordings: [entry]))
        let wavData = try Data(contentsOf: try makeSilentWAVFile(named: "seek-src.wav", durationSeconds: 1.0))
        try wavData.write(to: try store.audioFileURL(for: entry))

        let controller = IPadAudioTimelineController()
        controller.configure(packageURL: tempDirectory)
        XCTAssertEqual(controller.currentTimeSeconds, 0, accuracy: 0.001)

        // Seek before player is instantiated.
        controller.seek(to: 0.45)
        XCTAssertEqual(controller.currentTimeSeconds, 0.45, accuracy: 0.001)

        controller.startOrResumePlayback()
        XCTAssertTrue(controller.isPlaying)
        XCTAssertEqual(controller.currentTimeSeconds, 0.45, accuracy: 0.05)

        controller.pausePlayback()
        // Simulate playback finished at end, then pressing Play again starts from 0.
        controller.seek(to: controller.durationSeconds)
        controller.startOrResumePlayback()
        XCTAssertTrue(controller.isPlaying)
        XCTAssertEqual(controller.currentTimeSeconds, 0.0, accuracy: 0.05)
        controller.stopAll()
    }

    func testConfigureStopsPlaybackAndResetsCursorWhenSwitchingNotes() throws {
        let pkgA = tempDirectory.appendingPathComponent("NoteA.leafnote", isDirectory: true)
        let pkgB = tempDirectory.appendingPathComponent("NoteB.leafnote", isDirectory: true)
        let storeA = LeafspanAudioTimelineStore(packageRootURL: pkgA)
        let entryA = LeafspanAudioRecordingEntry(
            id: "rec-a",
            fileName: "rec-a.wav",
            title: "Note A",
            durationSeconds: 1.0
        )
        try storeA.saveManifest(LeafspanAudioTimelineManifest(recordings: [entryA]))
        let wavData = try Data(contentsOf: try makeSilentWAVFile(named: "a-src.wav", durationSeconds: 1.0))
        try wavData.write(to: try storeA.audioFileURL(for: entryA))

        let controller = IPadAudioTimelineController()
        controller.configure(packageURL: pkgA)
        controller.startOrResumePlayback(at: 0.4)
        XCTAssertTrue(controller.isPlaying)

        controller.configure(packageURL: pkgB)
        XCTAssertFalse(controller.isPlaying)
        XCTAssertEqual(controller.currentTimeSeconds, 0, accuracy: 0.001)
        XCTAssertTrue(controller.manifest.recordings.isEmpty)
        XCTAssertNil(controller.selectedRecordingID)
    }

    func testPageMoveInsertAndTitleUniquenessAndMissingRetry() throws {
        let store = LeafspanAudioTimelineStore(packageRootURL: tempDirectory)
        let rec1Title = String.localizedStringWithFormat(String(localized: "Recording %d"), 1)
        let rec2Title = String.localizedStringWithFormat(String(localized: "Recording %d"), 2)
        let rec3Title = String.localizedStringWithFormat(String(localized: "Recording %d"), 3)
        let e1 = store.makeNewRecordingEntry(title: rec1Title, id: "r1")
        let e2 = store.makeNewRecordingEntry(title: rec2Title, id: "r2")
        let manifest = LeafspanAudioTimelineManifest(
            recordings: [e1, e2],
            markers: [
                LeafspanAudioTimelineMarker(id: "m0", recordingID: e2.id, pageIndex: 0, timestampSeconds: 1),
                LeafspanAudioTimelineMarker(id: "m1", recordingID: e2.id, pageIndex: 1, timestampSeconds: 2),
                LeafspanAudioTimelineMarker(id: "m2", recordingID: e2.id, pageIndex: 2, timestampSeconds: 3),
            ]
        )
        try store.saveManifest(manifest)

        let controller = IPadAudioTimelineController()
        controller.configure(packageURL: tempDirectory)

        // Delete Recording 1; next generated title must not collide with Recording 2.
        controller.deleteRecording(e1)
        XCTAssertEqual(controller.nextUniqueRecordingTitle(), rec3Title)

        // Move page 0 -> 2, then insert a page at index 1.
        controller.adjustMarkersForMovedPage(from: 0, to: 2)
        XCTAssertEqual(controller.selectedMarkers.map(\.pageIndex), [2, 0, 1])

        controller.adjustMarkersForInsertedPage(at: 1)
        XCTAssertEqual(controller.selectedMarkers.map(\.pageIndex), [3, 0, 2])
        XCTAssertEqual(store.loadManifest().markers.map(\.pageIndex), [3, 0, 2])

        // Retry with missing audio file keeps reporting missing-file error instead of clearing silently.
        controller.retrySyncAndLoad()
        XCTAssertEqual(controller.errorMessage, String(localized: "Audio file is missing from this note package."))
    }
}
