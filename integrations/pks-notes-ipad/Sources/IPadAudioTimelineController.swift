import AVFoundation
import Foundation
import LeafspanShared
import os
import SwiftUI

@MainActor
final class IPadAudioTimelineController: NSObject, ObservableObject, AVAudioRecorderDelegate, AVAudioPlayerDelegate {
    typealias RecordPermissionRequester = @Sendable () async -> Bool
    typealias RecordingStarter = @MainActor (_ url: URL, _ settings: [String: Any], _ delegate: AVAudioRecorderDelegate) throws -> AVAudioRecorder?

    @Published private(set) var manifest = LeafspanAudioTimelineManifest()
    @Published var selectedRecordingID: String?
    @Published private(set) var isRecording = false
    @Published private(set) var isPlaying = false
    @Published private(set) var currentTimeSeconds: Double = 0
    @Published private(set) var durationSeconds: Double = 0
    @Published var playbackRate: Float = 1.0
    @Published var errorMessage: String?
    @Published private(set) var manifestBlockedByCloudPlaceholder = false

    private let requestRecordPermission: RecordPermissionRequester
    private let startRecorderAtURL: RecordingStarter
    private var store: LeafspanAudioTimelineStore?
    private var recorder: AVAudioRecorder?
    private var activeRecordingEntry: LeafspanAudioRecordingEntry?
    private var player: AVAudioPlayer?
    private var meterTimer: Timer?
    private var isStartingRecording = false
    private var recordingGeneration: UInt64 = 0
    private var startRecordingTask: Task<Void, Never>?
    private let audioSessionQueue = DispatchQueue(label: "com.leafspan.ipad.audio-session", qos: .utility)
    private let audioSessionGeneration = OSAllocatedUnfairLock<UInt64>(initialState: 0)
    private nonisolated(unsafe) var interruptionObserver: NSObjectProtocol?
    private nonisolated(unsafe) var routeChangeObserver: NSObjectProtocol?

    init(
        requestRecordPermission: @escaping RecordPermissionRequester = IPadAudioTimelineController.defaultRequestRecordPermission,
        startRecorderAtURL: @escaping RecordingStarter = IPadAudioTimelineController.defaultStartRecorder
    ) {
        self.requestRecordPermission = requestRecordPermission
        self.startRecorderAtURL = startRecorderAtURL
        super.init()
        registerAudioSessionObservers()
    }

    deinit {
        if let interruptionObserver {
            NotificationCenter.default.removeObserver(interruptionObserver)
        }
        if let routeChangeObserver {
            NotificationCenter.default.removeObserver(routeChangeObserver)
        }
    }

    var selectedRecording: LeafspanAudioRecordingEntry? {
        if let selectedRecordingID,
           let match = manifest.recordings.first(where: { $0.id == selectedRecordingID }) {
            return match
        }
        return manifest.recordings.last
    }

    var selectedMarkers: [LeafspanAudioTimelineMarker] {
        guard let id = selectedRecording?.id else { return [] }
        return manifest.markers(forRecording: id)
    }

    func configure(packageURL: URL) {
        let isSamePackage = LeafspanWorkspacePathUtilities.isSamePath(store?.packageRootURL, packageURL)
        if !isSamePackage || isRecording || isStartingRecording || isPlaying || player != nil || recorder != nil {
            stopAll()
        }
        if !isSamePackage {
            selectedRecordingID = nil
            currentTimeSeconds = 0
        }
        let nextStore = LeafspanAudioTimelineStore(packageRootURL: packageURL)
        self.store = nextStore
        reloadManifestFromStore(nextStore)
    }

    func refreshIfNeeded() {
        guard !isRecording, !isStartingRecording, !isPlaying, let store else { return }
        reloadManifestFromStore(store)
    }

    func retrySyncAndLoad() {
        guard !isRecording, !isStartingRecording, !isPlaying, let store else { return }
        reloadManifestFromStore(store)
        if !manifestBlockedByCloudPlaceholder, let entry = selectedRecording {
            do {
                switch try store.audioFileAvailability(for: entry) {
                case .available:
                    break
                case .evictedPlaceholder(let downloadTarget):
                    try? FileManager.default.startDownloadingUbiquitousItem(at: downloadTarget)
                    errorMessage = String(localized: "Audio recording is in iCloud and downloading. Tap Retry shortly.")
                case .missing:
                    errorMessage = String(localized: "Audio file is missing from this note package.")
                }
            } catch {
                errorMessage = localizedErrorMessage(for: error)
            }
        }
    }

    private func reloadManifestFromStore(_ store: LeafspanAudioTimelineStore) {
        let previousSelectedID = selectedRecordingID
        switch store.loadManifestStatus() {
        case .missing:
            manifest = LeafspanAudioTimelineManifest()
            manifestBlockedByCloudPlaceholder = false
            errorMessage = nil
            selectedRecordingID = nil
            durationSeconds = 0
            currentTimeSeconds = 0
        case .loaded(let loaded):
            manifest = loaded
            manifestBlockedByCloudPlaceholder = false
            errorMessage = nil
            if selectedRecordingID == nil || !loaded.recordings.contains(where: { $0.id == selectedRecordingID }) {
                selectedRecordingID = loaded.recordings.last?.id
            }
            durationSeconds = selectedRecording?.durationSeconds ?? 0
            if selectedRecordingID != previousSelectedID {
                currentTimeSeconds = 0
            }
        case .evictedPlaceholder:
            manifest = LeafspanAudioTimelineManifest()
            manifestBlockedByCloudPlaceholder = true
            let target = LeafspanCloudFileInspector.downloadTargetURL(for: store.manifestURL)
            try? FileManager.default.startDownloadingUbiquitousItem(at: target)
            errorMessage = String(localized: "Audio timeline index is in iCloud and downloading. Retry shortly.")
            currentTimeSeconds = 0
        case .corrupt:
            manifest = LeafspanAudioTimelineManifest()
            manifestBlockedByCloudPlaceholder = false
            errorMessage = String(localized: "Audio timeline metadata could not be read. A backup will be preserved before new changes.")
            currentTimeSeconds = 0
        case .unreadable(let reason):
            manifest = LeafspanAudioTimelineManifest()
            manifestBlockedByCloudPlaceholder = true
            errorMessage = Self.localizedUnreadableReason(reason)
            currentTimeSeconds = 0
        }
    }

    func toggleRecording(currentPageIndex: Int, currentPageID: String? = nil) {
        if isRecording {
            stopRecording()
        } else if !isStartingRecording {
            startRecordingTask?.cancel()
            startRecordingTask = Task { [weak self] in
                await self?.startRecording(currentPageIndex: currentPageIndex, currentPageID: currentPageID)
            }
        }
    }

    func startRecording(currentPageIndex: Int, currentPageID: String? = nil) async {
        guard !isRecording, !isStartingRecording, let initialStore = store else { return }
        let expectedPackageURL = initialStore.packageRootURL.standardizedFileURL
        let expectedGeneration = recordingGeneration
        isStartingRecording = true
        defer {
            if recordingGeneration == expectedGeneration {
                isStartingRecording = false
                startRecordingTask = nil
            }
        }
        stopPlayback()
        errorMessage = nil

        let granted = await requestRecordPermission()
        guard !Task.isCancelled,
              recordingGeneration == expectedGeneration,
              !isRecording,
              let store = self.store,
              LeafspanWorkspacePathUtilities.isSamePath(store.packageRootURL, expectedPackageURL) else {
            return
        }
        guard granted else {
            errorMessage = String(localized: "Microphone permission is required to record audio notes.")
            return
        }
        guard prepareManifestForRecording(using: store) else { return }
        beginRecordingSession(using: store, currentPageIndex: currentPageIndex, currentPageID: currentPageID)
    }

    private static let recordingSettings: [String: Any] = [
        AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
        AVSampleRateKey: 44100.0,
        AVNumberOfChannelsKey: 1,
        AVEncoderBitRateKey: 64000,
        AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
    ]

    private func prepareManifestForRecording(using store: LeafspanAudioTimelineStore) -> Bool {
        switch store.loadManifestStatus() {
        case .evictedPlaceholder:
            manifestBlockedByCloudPlaceholder = true
            let target = LeafspanCloudFileInspector.downloadTargetURL(for: store.manifestURL)
            try? FileManager.default.startDownloadingUbiquitousItem(at: target)
            errorMessage = String(localized: "Audio timeline index is still downloading from iCloud.")
            return false
        case .unreadable(let reason):
            manifestBlockedByCloudPlaceholder = true
            errorMessage = Self.localizedUnreadableReason(reason)
            return false
        case .loaded(let latest):
            manifest = latest
            manifestBlockedByCloudPlaceholder = false
            return true
        case .corrupt, .missing:
            manifest = LeafspanAudioTimelineManifest()
            manifestBlockedByCloudPlaceholder = false
            return true
        }
    }

    private func beginRecordingSession(using store: LeafspanAudioTimelineStore, currentPageIndex: Int, currentPageID: String?) {
        var createdTargetURL: URL?
        var didStartRecorder = false
        var didAttemptAudioActivation = false
        do {
            try store.ensureAudioDirectory()
            let entry = store.makeNewRecordingEntry(title: nextUniqueRecordingTitle())
            let targetURL = try store.audioFileURL(for: entry)
            createdTargetURL = targetURL

            _ = bumpAudioSessionGeneration()
            didAttemptAudioActivation = true
            guard let newRecorder = try startRecorderAtURL(targetURL, Self.recordingSettings, self) else {
                try? FileManager.default.removeItem(at: targetURL)
                errorMessage = String(localized: "Could not start audio recording.")
                deactivateAudioSession()
                return
            }
            didStartRecorder = true

            var updatedManifest = manifest
            updatedManifest.recordings.append(entry)
            updatedManifest.markers.append(
                makePageMarker(
                    recordingID: entry.id,
                    pageIndex: currentPageIndex,
                    pageID: currentPageID,
                    timestampSeconds: 0
                )
            )
            guard persistManifest(updatedManifest, using: store) else {
                newRecorder.delegate = nil
                newRecorder.stop()
                didStartRecorder = false
                try? FileManager.default.removeItem(at: targetURL)
                deactivateAudioSession()
                return
            }

            activateRecordingState(recorder: newRecorder, entry: entry, updatedManifest: updatedManifest)
        } catch {
            if !didStartRecorder, let createdTargetURL {
                try? FileManager.default.removeItem(at: createdTargetURL)
            }
            if didAttemptAudioActivation && !isRecording {
                deactivateAudioSession()
            }
            errorMessage = localizedErrorMessage(for: error)
        }
    }

    private func activateRecordingState(
        recorder newRecorder: AVAudioRecorder,
        entry: LeafspanAudioRecordingEntry,
        updatedManifest: LeafspanAudioTimelineManifest
    ) {
        recorder = newRecorder
        activeRecordingEntry = entry
        selectedRecordingID = entry.id
        manifest = updatedManifest
        isRecording = true
        currentTimeSeconds = 0
        durationSeconds = 0
        startTimer()
    }

    private func makePageMarker(
        recordingID: String,
        pageIndex: Int,
        pageID: String? = nil,
        timestampSeconds: Double,
        customLabel: String? = nil
    ) -> LeafspanAudioTimelineMarker {
        let trimmedLabel = customLabel?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedLabel = (trimmedLabel?.isEmpty == false)
            ? trimmedLabel!
            : String.localizedStringWithFormat(String(localized: "Page %d"), pageIndex + 1)
        return LeafspanAudioTimelineMarker(
            recordingID: recordingID,
            pageIndex: pageIndex,
            pageID: pageID,
            timestampSeconds: max(0, timestampSeconds),
            label: resolvedLabel
        )
    }

    func stopRecording() {
        recordingGeneration &+= 1
        startRecordingTask?.cancel()
        startRecordingTask = nil
        isStartingRecording = false
        guard isRecording else { return }
        let recordedDuration = recorder?.currentTime ?? currentTimeSeconds
        let activeRecorder = recorder
        activeRecorder?.delegate = nil
        activeRecorder?.stop()
        recorder = nil
        isRecording = false
        stopTimer()

        if let active = activeRecordingEntry,
           let idx = manifest.recordings.firstIndex(where: { $0.id == active.id }) {
            manifest.recordings[idx].durationSeconds = max(0, recordedDuration)
            durationSeconds = manifest.recordings[idx].durationSeconds
            if let store {
                _ = persistManifest(manifest, using: store)
            }
        }
        activeRecordingEntry = nil
        currentTimeSeconds = 0
        deactivateAudioSession()
    }

    func togglePlayback() {
        if isPlaying {
            pausePlayback()
        } else {
            startOrResumePlayback()
        }
    }

    func startOrResumePlayback(at timeSeconds: Double? = nil) {
        guard !isRecording, let store, let entry = selectedRecording else { return }
        errorMessage = nil

        var didActivateSession = false
        do {
            let fileURL: URL
            switch try store.audioFileAvailability(for: entry) {
            case .available(let resolvedURL):
                fileURL = resolvedURL
            case .evictedPlaceholder(let downloadTarget):
                try? FileManager.default.startDownloadingUbiquitousItem(at: downloadTarget)
                errorMessage = String(localized: "Audio recording is in iCloud and downloading. Tap Retry shortly.")
                return
            case .missing:
                errorMessage = String(localized: "Audio file is missing from this note package.")
                return
            }

            let didCreatePlayer = player?.url?.standardizedFileURL != fileURL.standardizedFileURL
            if didCreatePlayer {
                let previousPlayer = player
                previousPlayer?.delegate = nil
                previousPlayer?.stop()
                player = nil

                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playback, mode: .default)
                _ = bumpAudioSessionGeneration()
                try session.setActive(true)
                didActivateSession = true
                let newPlayer = try AVAudioPlayer(contentsOf: fileURL)
                newPlayer.delegate = self
                newPlayer.enableRate = true
                newPlayer.rate = playbackRate
                newPlayer.prepareToPlay()
                player = newPlayer
                durationSeconds = newPlayer.duration
            }

            guard let player else { return }
            let endEpsilon = min(0.05, player.duration * 0.05)
            let endThreshold = player.duration > 0.02 ? max(0, player.duration - endEpsilon) : 0
            if let timeSeconds {
                let clamped = max(0, min(player.duration, timeSeconds))
                player.currentTime = clamped
                currentTimeSeconds = clamped
            } else if didCreatePlayer {
                if currentTimeSeconds > 0, currentTimeSeconds < endThreshold {
                    let clamped = max(0, min(player.duration, currentTimeSeconds))
                    player.currentTime = clamped
                    currentTimeSeconds = clamped
                } else {
                    player.currentTime = 0
                    currentTimeSeconds = 0
                }
            } else if !player.isPlaying, currentTimeSeconds >= endThreshold {
                player.currentTime = 0
                currentTimeSeconds = 0
            }
            player.rate = playbackRate
            player.play()
            isPlaying = true
            startTimer()
        } catch {
            if didActivateSession && !isRecording {
                deactivateAudioSession()
            }
            errorMessage = localizedErrorMessage(for: error)
        }
    }

    func pausePlayback() {
        player?.pause()
        isPlaying = false
        stopTimer()
    }

    func stopPlayback() {
        let activePlayer = player
        activePlayer?.delegate = nil
        activePlayer?.stop()
        player = nil
        isPlaying = false
        stopTimer()
        currentTimeSeconds = 0
        if !isRecording {
            deactivateAudioSession()
        }
    }

    func seek(to seconds: Double) {
        let clamped = max(0, min(durationSeconds, seconds))
        currentTimeSeconds = clamped
        if let player {
            player.currentTime = clamped
        }
    }

    func cyclePlaybackRate() {
        let rates: [Float] = [1.0, 1.25, 1.5, 2.0]
        if let idx = rates.firstIndex(of: playbackRate) {
            playbackRate = rates[(idx + 1) % rates.count]
        } else {
            playbackRate = 1.0
        }
        player?.rate = playbackRate
    }

    func addMarker(pageIndex: Int, pageID: String? = nil, customLabel: String? = nil) {
        guard let store, let entry = selectedRecording else { return }
        if manifestBlockedByCloudPlaceholder {
            errorMessage = String(localized: "Audio timeline index is still downloading from iCloud.")
            return
        }
        let stamp = isRecording ? (recorder?.currentTime ?? currentTimeSeconds) : currentTimeSeconds
        let marker = makePageMarker(
            recordingID: entry.id,
            pageIndex: pageIndex,
            pageID: pageID,
            timestampSeconds: stamp,
            customLabel: customLabel
        )
        var updated = manifest
        updated.markers.append(marker)
        guard persistManifest(updated, using: store) else { return }
        manifest = updated
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    @discardableResult
    func renameRecording(id recordingID: String, to newTitle: String) -> Bool {
        guard let store else { return false }
        if manifestBlockedByCloudPlaceholder {
            errorMessage = String(localized: "Audio timeline index is still downloading from iCloud.")
            return false
        }
        var updated = manifest
        guard updated.renameRecording(id: recordingID, title: newTitle) else { return false }
        guard persistManifest(updated, using: store) else { return false }
        manifest = updated
        errorMessage = nil
        return true
    }

    @discardableResult
    func updateMarkerLabel(id markerID: String, to newLabel: String) -> Bool {
        guard let store else { return false }
        if manifestBlockedByCloudPlaceholder {
            errorMessage = String(localized: "Audio timeline index is still downloading from iCloud.")
            return false
        }
        var updated = manifest
        guard updated.updateMarkerLabel(id: markerID, label: newLabel) else { return false }
        guard persistManifest(updated, using: store) else { return false }
        manifest = updated
        errorMessage = nil
        return true
    }

    @discardableResult
    func deleteMarker(id markerID: String) -> Bool {
        guard let store else { return false }
        if manifestBlockedByCloudPlaceholder {
            errorMessage = String(localized: "Audio timeline index is still downloading from iCloud.")
            return false
        }
        var updated = manifest
        guard updated.deleteMarker(id: markerID) else { return false }
        guard persistManifest(updated, using: store) else { return false }
        manifest = updated
        errorMessage = nil
        return true
    }

    func markers(forPageIndex pageIndex: Int, pageID: String?, pageIDs: [String]) -> [LeafspanAudioTimelineMarker] {
        manifest.markers(forPageIndex: pageIndex, pageID: pageID, pageIDs: pageIDs)
    }

    func currentPageMarkerCount(pageIndex: Int, pageID: String?, pageIDs: [String]) -> Int {
        markers(forPageIndex: pageIndex, pageID: pageID, pageIDs: pageIDs).count
    }

    func selectRecording(_ entry: LeafspanAudioRecordingEntry) {
        guard !isRecording else { return }
        if selectedRecordingID != entry.id {
            stopPlayback()
            selectedRecordingID = entry.id
            durationSeconds = entry.durationSeconds
            currentTimeSeconds = 0
            if !manifestBlockedByCloudPlaceholder {
                errorMessage = nil
            }
        }
    }

    func deleteRecording(_ entry: LeafspanAudioRecordingEntry) {
        guard let store else { return }
        if manifestBlockedByCloudPlaceholder {
            errorMessage = String(localized: "Audio timeline index is still downloading from iCloud.")
            return
        }
        if selectedRecordingID == entry.id {
            if isRecording { stopRecording() }
            stopPlayback()
        }
        var updated = manifest
        do {
            try store.deleteRecording(id: entry.id, from: &updated)
            manifest = updated
            if !manifestBlockedByCloudPlaceholder {
                errorMessage = nil
            }
            if selectedRecordingID == entry.id {
                selectedRecordingID = updated.recordings.last?.id
                durationSeconds = selectedRecording?.durationSeconds ?? 0
                currentTimeSeconds = 0
            }
        } catch {
            if let storeError = error as? LeafspanAudioTimelineStore.Failure,
               storeError == .manifestInCloud || storeError == .manifestUnreadable {
                manifestBlockedByCloudPlaceholder = true
            }
            errorMessage = localizedErrorMessage(for: error)
        }
    }

    func nextUniqueRecordingTitle() -> String {
        let existingTitles = Set(manifest.recordings.map(\.title))
        var index = max(1, manifest.recordings.count + 1)
        while true {
            let candidate = String.localizedStringWithFormat(String(localized: "Recording %d"), index)
            if !existingTitles.contains(candidate) {
                return candidate
            }
            index += 1
        }
    }

    func adjustMarkersForDeletedPage(at deletedIndex: Int, remainingPageCount: Int) {
        guard let store, !manifestBlockedByCloudPlaceholder else { return }
        var updated = manifest
        if updated.adjustingForDeletedPage(at: deletedIndex, remainingPageCount: remainingPageCount),
           persistManifest(updated, using: store) {
            manifest = updated
        }
    }

    func adjustMarkersForMovedPage(from sourceIndex: Int, to destinationIndex: Int) {
        guard let store, !manifestBlockedByCloudPlaceholder else { return }
        var updated = manifest
        if updated.adjustingForMovedPage(from: sourceIndex, to: destinationIndex),
           persistManifest(updated, using: store) {
            manifest = updated
        }
    }

    func adjustMarkersForInsertedPage(at insertIndex: Int) {
        guard let store, !manifestBlockedByCloudPlaceholder else { return }
        var updated = manifest
        if updated.adjustingForInsertedPage(at: insertIndex),
           persistManifest(updated, using: store) {
            manifest = updated
        }
    }

    func handleDidEnterBackground() {
        if isRecording {
            stopRecording()
        } else if isPlaying {
            pausePlayback()
        }
    }

    func stopAll() {
        recordingGeneration &+= 1
        startRecordingTask?.cancel()
        startRecordingTask = nil
        isStartingRecording = false
        if isRecording {
            stopRecording()
        }
        stopPlayback()
    }

    private func startTimer() {
        stopTimer()
        meterTimer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.isRecording, let recorder = self.recorder {
                    self.currentTimeSeconds = recorder.currentTime
                    self.durationSeconds = recorder.currentTime
                } else if self.isPlaying, let player = self.player {
                    self.currentTimeSeconds = player.currentTime
                    self.durationSeconds = player.duration
                }
            }
        }
    }

    private func stopTimer() {
        meterTimer?.invalidate()
        meterTimer = nil
    }

    @discardableResult
    private func persistManifest(_ value: LeafspanAudioTimelineManifest, using store: LeafspanAudioTimelineStore) -> Bool {
        do {
            try store.saveManifest(value)
            return true
        } catch {
            if let storeError = error as? LeafspanAudioTimelineStore.Failure,
               storeError == .manifestInCloud || storeError == .manifestUnreadable {
                manifestBlockedByCloudPlaceholder = true
            }
            errorMessage = localizedErrorMessage(for: error)
            return false
        }
    }

    private func localizedErrorMessage(for error: Error) -> String {
        if let storeError = error as? LeafspanAudioTimelineStore.Failure {
            return Self.localizedMessage(for: storeError)
        }
        return error.localizedDescription
    }

    static func localizedMessage(for failure: LeafspanAudioTimelineStore.Failure) -> String {
        switch failure {
        case .invalidFileName:
            return String(localized: "Invalid audio recording filename.")
        case .pathEscapesPackage:
            return String(localized: "Audio path escapes the note package folder.")
        case .manifestInCloud:
            return String(localized: "Audio timeline metadata is still in iCloud and must finish downloading before saving.")
        case .manifestUnreadable:
            return String(localized: "Audio timeline metadata could not be read safely.")
        }
    }

    private static func localizedUnreadableReason(_ reason: String) -> String {
        if reason == LeafspanAudioTimelineStore.Failure.invalidFileName.errorDescription {
            return localizedMessage(for: .invalidFileName)
        }
        if reason == LeafspanAudioTimelineStore.Failure.pathEscapesPackage.errorDescription {
            return localizedMessage(for: .pathEscapesPackage)
        }
        if reason == LeafspanAudioTimelineStore.Failure.manifestInCloud.errorDescription {
            return localizedMessage(for: .manifestInCloud)
        }
        if reason == LeafspanAudioTimelineStore.Failure.manifestUnreadable.errorDescription {
            return localizedMessage(for: .manifestUnreadable)
        }
        return reason
    }

    private nonisolated static func defaultRequestRecordPermission() async -> Bool {
        if #available(iOS 17.0, *) {
            return await AVAudioApplication.requestRecordPermission()
        } else {
            return await withCheckedContinuation { continuation in
                AVAudioSession.sharedInstance().requestRecordPermission { allowed in
                    continuation.resume(returning: allowed)
                }
            }
        }
    }

    private static func defaultStartRecorder(
        url: URL,
        settings: [String: Any],
        delegate: AVAudioRecorderDelegate
    ) throws -> AVAudioRecorder? {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
        try session.setActive(true)
        let newRecorder = try AVAudioRecorder(url: url, settings: settings)
        newRecorder.delegate = delegate
        newRecorder.prepareToRecord()
        guard newRecorder.record() else {
            newRecorder.delegate = nil
            return nil
        }
        return newRecorder
    }

    private func registerAudioSessionObservers() {
        let center = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()
        interruptionObserver = center.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: session,
            queue: nil
        ) { [weak self] notification in
            let typeRawValue = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            guard let typeRawValue else { return }
            Task { @MainActor [weak self] in
                self?.handleAudioSessionInterruption(typeRawValue: typeRawValue)
            }
        }
        routeChangeObserver = center.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: session,
            queue: nil
        ) { [weak self] notification in
            let reasonRawValue = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            guard let reasonRawValue else { return }
            Task { @MainActor [weak self] in
                self?.handleAudioRouteChange(reasonRawValue: reasonRawValue)
            }
        }
    }

    func handleAudioSessionInterruption(typeRawValue: UInt) {
        guard let type = AVAudioSession.InterruptionType(rawValue: typeRawValue), type == .began else { return }
        if isRecording {
            stopRecording()
        } else if isPlaying {
            pausePlayback()
        }
    }

    func handleAudioRouteChange(reasonRawValue: UInt) {
        guard let reason = AVAudioSession.RouteChangeReason(rawValue: reasonRawValue),
              reason == .oldDeviceUnavailable else { return }
        if isPlaying {
            pausePlayback()
        }
    }

    private func bumpAudioSessionGeneration() -> UInt64 {
        audioSessionGeneration.withLock { state in
            state &+= 1
            return state
        }
    }

    private func deactivateAudioSession() {
        let expectedGeneration = bumpAudioSessionGeneration()
        let generationLock = audioSessionGeneration
        audioSessionQueue.async {
            guard generationLock.withLock({ $0 == expectedGeneration }) else { return }
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            guard let self, self.player === player else { return }
            self.isPlaying = false
            self.stopTimer()
            if flag {
                self.currentTimeSeconds = self.durationSeconds
            } else {
                self.errorMessage = String(localized: "Audio playback failed.")
            }
            if !self.isRecording {
                self.deactivateAudioSession()
            }
        }
    }

    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            guard let self, self.recorder === recorder, self.isRecording else { return }
            if !flag {
                self.errorMessage = String(localized: "Audio recording failed.")
            }
            self.stopRecording()
        }
    }

    nonisolated func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: Error?) {
        Task { @MainActor [weak self] in
            guard let self, self.recorder === recorder, self.isRecording else { return }
            self.errorMessage = error?.localizedDescription ?? String(localized: "Audio recording failed.")
            self.stopRecording()
        }
    }
}
