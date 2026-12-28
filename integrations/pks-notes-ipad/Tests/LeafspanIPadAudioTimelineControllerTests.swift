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

    private func makeSilentWAVFile(named name: String) throws -> URL {
        let url = tempDirectory.appendingPathComponent(name)
        let sampleRate: UInt32 = 8000
        let numSamples: UInt32 = 800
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
}
