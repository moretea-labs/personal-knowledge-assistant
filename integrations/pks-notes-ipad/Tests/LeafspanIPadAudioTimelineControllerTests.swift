import AVFoundation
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
}
