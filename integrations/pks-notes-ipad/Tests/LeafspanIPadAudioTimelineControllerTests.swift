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

    func testPermissionPromptResolvingAfterPackageSwitchDoesNotStartRecordingInNewPackage() async throws {
        let pkgA = tempDirectory.appendingPathComponent("NoteA.leafnote", isDirectory: true)
        let pkgB = tempDirectory.appendingPathComponent("NoteB.leafnote", isDirectory: true)
        try FileManager.default.createDirectory(at: pkgA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: pkgB, withIntermediateDirectories: true)

        let permissionEntered = expectation(description: "permission prompt entered")
        var permissionContinuation: CheckedContinuation<Bool, Never>?
        var recorderStartCount = 0
        let controller = IPadAudioTimelineController(
            requestRecordPermission: { @MainActor in
                await withCheckedContinuation { continuation in
                    permissionContinuation = continuation
                    permissionEntered.fulfill()
                }
            },
            startRecorderAtURL: { _, _, _ in
                recorderStartCount += 1
                return nil
            }
        )
        controller.configure(packageURL: pkgA)

        let recordTask = Task { @MainActor in
            await controller.startRecording(currentPageIndex: 2)
        }
        await fulfillment(of: [permissionEntered], timeout: 2.0)

        // Switch to another handwritten note while microphone permission prompt is still open.
        controller.configure(packageURL: pkgB)
        permissionContinuation?.resume(returning: true)
        permissionContinuation = nil
        await recordTask.value

        XCTAssertEqual(recorderStartCount, 0)
        XCTAssertFalse(controller.isRecording)
        XCTAssertTrue(controller.manifest.recordings.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: pkgB.appendingPathComponent("audio").path))
    }

    func testPermissionPromptResolvingAfterStopAllDoesNotStartRecordingInBackground() async throws {
        let pkg = tempDirectory.appendingPathComponent("LockedNote.leafnote", isDirectory: true)
        try FileManager.default.createDirectory(at: pkg, withIntermediateDirectories: true)

        let permissionEntered = expectation(description: "permission prompt entered")
        var permissionContinuation: CheckedContinuation<Bool, Never>?
        var recorderStartCount = 0
        let controller = IPadAudioTimelineController(
            requestRecordPermission: { @MainActor in
                await withCheckedContinuation { continuation in
                    permissionContinuation = continuation
                    permissionEntered.fulfill()
                }
            },
            startRecorderAtURL: { _, _, _ in
                recorderStartCount += 1
                return nil
            }
        )
        controller.configure(packageURL: pkg)

        let recordTask = Task { @MainActor in
            await controller.startRecording(currentPageIndex: 0)
        }
        await fulfillment(of: [permissionEntered], timeout: 2.0)

        // Simulate App Lock or view disappearance before user responds to permission prompt.
        controller.stopAll()
        permissionContinuation?.resume(returning: true)
        permissionContinuation = nil
        await recordTask.value

        XCTAssertEqual(recorderStartCount, 0)
        XCTAssertFalse(controller.isRecording)
        XCTAssertTrue(controller.manifest.recordings.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: pkg.appendingPathComponent("audio").path))
    }

    func testFailedRecorderStartRemovesOrphanAudioFileWithoutMutatingManifest() async throws {
        let pkg = tempDirectory.appendingPathComponent("RecorderFailure.leafnote", isDirectory: true)
        try FileManager.default.createDirectory(at: pkg, withIntermediateDirectories: true)

        var createdURL: URL?
        let controller = IPadAudioTimelineController(
            requestRecordPermission: { true },
            startRecorderAtURL: { url, _, _ in
                createdURL = url
                try Data().write(to: url)
                return nil
            }
        )
        controller.configure(packageURL: pkg)
        await controller.startRecording(currentPageIndex: 0)

        let targetURL = try XCTUnwrap(createdURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: targetURL.path))
        XCTAssertFalse(controller.isRecording)
        XCTAssertTrue(controller.manifest.recordings.isEmpty)
        XCTAssertEqual(controller.errorMessage, String(localized: "Could not start audio recording."))
    }

    func testSelectAndDeleteRecordingClearsStaleErrorAndMapsStoreFailures() throws {
        let store = LeafspanAudioTimelineStore(packageRootURL: tempDirectory)
        let missingEntry = LeafspanAudioRecordingEntry(
            id: "missing-rec",
            fileName: "missing-rec.wav",
            title: "Missing",
            durationSeconds: 1.0
        )
        let validEntry = LeafspanAudioRecordingEntry(
            id: "valid-rec",
            fileName: "valid-rec.wav",
            title: "Valid",
            durationSeconds: 1.0
        )
        try store.saveManifest(LeafspanAudioTimelineManifest(recordings: [validEntry, missingEntry]))
        let wavData = try Data(contentsOf: try makeSilentWAVFile(named: "valid-src.wav", durationSeconds: 1.0))
        try wavData.write(to: try store.audioFileURL(for: validEntry))

        let controller = IPadAudioTimelineController()
        controller.configure(packageURL: tempDirectory)

        // Selected recording defaults to last (missingEntry); playback sets missing-file error.
        controller.startOrResumePlayback()
        XCTAssertEqual(controller.errorMessage, String(localized: "Audio file is missing from this note package."))

        // Switching to validEntry clears stale error from missingEntry.
        controller.selectRecording(validEntry)
        XCTAssertNil(controller.errorMessage)

        // Switching back and reproducing error, then deleting missingEntry, also clears error.
        controller.selectRecording(missingEntry)
        controller.startOrResumePlayback()
        XCTAssertNotNil(controller.errorMessage)
        controller.deleteRecording(missingEntry)
        XCTAssertNil(controller.errorMessage)

        XCTAssertEqual(
            IPadAudioTimelineController.localizedMessage(for: .invalidFileName),
            String(localized: "Invalid audio recording filename.")
        )
        XCTAssertEqual(
            IPadAudioTimelineController.localizedMessage(for: .pathEscapesPackage),
            String(localized: "Audio path escapes the note package folder.")
        )
        XCTAssertEqual(
            IPadAudioTimelineController.localizedMessage(for: .manifestInCloud),
            String(localized: "Audio timeline metadata is still in iCloud and must finish downloading before saving.")
        )
        XCTAssertEqual(
            IPadAudioTimelineController.localizedMessage(for: .manifestUnreadable),
            String(localized: "Audio timeline metadata could not be read safely.")
        )
    }

    func testStartRecordingRollsBackWhenManifestBecomesEvictedDuringStart() async throws {
        let pkg = tempDirectory.appendingPathComponent("EvictedDuringStart.leafnote", isDirectory: true)
        try FileManager.default.createDirectory(at: pkg, withIntermediateDirectories: true)
        let store = LeafspanAudioTimelineStore(packageRootURL: pkg)
        let placeholder = store.audioDirectoryURL.appendingPathComponent(".timeline.json.icloud")

        var createdURL: URL?
        var createdRecorder: AVAudioRecorder?
        let controller = IPadAudioTimelineController(
            requestRecordPermission: { true },
            startRecorderAtURL: { url, settings, delegate in
                createdURL = url
                let recorder = try AVAudioRecorder(url: url, settings: settings)
                recorder.delegate = delegate
                try Data("partial-audio".utf8).write(to: url)
                try Data("icloud-stub".utf8).write(to: placeholder)
                createdRecorder = recorder
                return recorder
            }
        )
        controller.configure(packageURL: pkg)
        await controller.startRecording(currentPageIndex: 0)

        let targetURL = try XCTUnwrap(createdURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: targetURL.path))
        XCTAssertNil(createdRecorder?.delegate)
        XCTAssertFalse(controller.isRecording)
        XCTAssertTrue(controller.manifest.recordings.isEmpty)
        XCTAssertTrue(controller.manifest.markers.isEmpty)
        XCTAssertTrue(controller.manifestBlockedByCloudPlaceholder)
        XCTAssertEqual(
            controller.errorMessage,
            IPadAudioTimelineController.localizedMessage(for: .manifestInCloud)
        )
    }

    func testMarkerAndPageAdjustmentsDoNotMutateMemoryWhenManifestBecomesEvicted() throws {
        let pkg = tempDirectory.appendingPathComponent("EvictedDuringMarker.leafnote", isDirectory: true)
        let store = LeafspanAudioTimelineStore(packageRootURL: pkg)
        let entry = store.makeNewRecordingEntry(title: "Lecture", id: "rec-1")
        let initialMarker = LeafspanAudioTimelineMarker(
            recordingID: entry.id,
            pageIndex: 1,
            timestampSeconds: 12.0,
            label: "Page 2"
        )
        try store.saveManifest(LeafspanAudioTimelineManifest(recordings: [entry], markers: [initialMarker]))

        let controller = IPadAudioTimelineController()
        controller.configure(packageURL: pkg)
        XCTAssertFalse(controller.manifestBlockedByCloudPlaceholder)
        XCTAssertEqual(controller.manifest.markers.count, 1)
        let loadedMarkers = controller.manifest.markers

        // Evict timeline.json mid-session.
        try FileManager.default.removeItem(at: store.manifestURL)
        let placeholder = store.audioDirectoryURL.appendingPathComponent(".timeline.json.icloud")
        try Data("icloud-stub".utf8).write(to: placeholder)

        controller.addMarker(pageIndex: 2)
        XCTAssertTrue(controller.manifestBlockedByCloudPlaceholder)
        XCTAssertEqual(controller.manifest.markers, loadedMarkers)
        XCTAssertEqual(
            controller.errorMessage,
            IPadAudioTimelineController.localizedMessage(for: .manifestInCloud)
        )

        // Subsequent page adjustments must remain blocked and leave memory intact.
        controller.adjustMarkersForInsertedPage(at: 0)
        controller.adjustMarkersForMovedPage(from: 1, to: 0)
        controller.adjustMarkersForDeletedPage(at: 1, remainingPageCount: 2)
        XCTAssertEqual(controller.manifest.markers, loadedMarkers)
    }

    func testDeleteRecordingFlagsCloudBlockedWhenManifestBecomesEvicted() throws {
        let pkg = tempDirectory.appendingPathComponent("EvictedDuringDelete.leafnote", isDirectory: true)
        let store = LeafspanAudioTimelineStore(packageRootURL: pkg)
        let entry = store.makeNewRecordingEntry(title: "Lecture", id: "rec-1")
        try store.saveManifest(LeafspanAudioTimelineManifest(recordings: [entry]))

        let controller = IPadAudioTimelineController()
        controller.configure(packageURL: pkg)
        XCTAssertFalse(controller.manifestBlockedByCloudPlaceholder)
        let loadedRecordings = controller.manifest.recordings

        try FileManager.default.removeItem(at: store.manifestURL)
        let placeholder = store.audioDirectoryURL.appendingPathComponent(".timeline.json.icloud")
        try Data("icloud-stub".utf8).write(to: placeholder)

        controller.deleteRecording(entry)
        XCTAssertTrue(controller.manifestBlockedByCloudPlaceholder)
        XCTAssertEqual(controller.manifest.recordings, loadedRecordings)
        XCTAssertEqual(
            controller.errorMessage,
            IPadAudioTimelineController.localizedMessage(for: .manifestInCloud)
        )
    }

    func testStartRecordingResetsStaleMemoryWhenManifestMissingAndPersistsInitialMarker() async throws {
        let pkg = tempDirectory.appendingPathComponent("MissingManifestBeforeStart.leafnote", isDirectory: true)
        let store = LeafspanAudioTimelineStore(packageRootURL: pkg)
        let staleEntry = store.makeNewRecordingEntry(title: "Stale", id: "stale-rec")
        try store.saveManifest(LeafspanAudioTimelineManifest(recordings: [staleEntry]))

        let controller = IPadAudioTimelineController(
            requestRecordPermission: { true },
            startRecorderAtURL: { url, settings, delegate in
                let recorder = try AVAudioRecorder(url: url, settings: settings)
                recorder.delegate = delegate
                try Data("audio".utf8).write(to: url)
                return recorder
            }
        )
        controller.configure(packageURL: pkg)
        XCTAssertEqual(controller.manifest.recordings.count, 1)

        // Remove timeline.json externally before recording starts.
        try FileManager.default.removeItem(at: store.manifestURL)
        await controller.startRecording(currentPageIndex: 3)

        XCTAssertTrue(controller.isRecording)
        XCTAssertNil(controller.errorMessage)
        XCTAssertEqual(controller.manifest.recordings.count, 1)
        XCTAssertNotEqual(controller.manifest.recordings.first?.id, staleEntry.id)
        XCTAssertEqual(controller.selectedMarkers.map(\.pageIndex), [3])

        controller.stopRecording()
        XCTAssertFalse(controller.isRecording)
        XCTAssertEqual(store.loadManifest().recordings.count, 1)
        XCTAssertEqual(store.loadManifest().markers.map(\.pageIndex), [3])
    }
}
