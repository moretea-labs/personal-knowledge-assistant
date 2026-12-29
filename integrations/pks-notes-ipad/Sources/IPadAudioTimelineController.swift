import AVFoundation
import Foundation
import LeafspanShared
import os
import SwiftUI

@MainActor
final class IPadAudioTimelineController: NSObject, ObservableObject, AVAudioRecorderDelegate, AVAudioPlayerDelegate {
    @Published private(set) var manifest = LeafspanAudioTimelineManifest()
    @Published var selectedRecordingID: String?
    @Published private(set) var isRecording = false
    @Published private(set) var isPlaying = false
    @Published private(set) var currentTimeSeconds: Double = 0
    @Published private(set) var durationSeconds: Double = 0
    @Published var playbackRate: Float = 1.0
    @Published var errorMessage: String?
    @Published private(set) var manifestBlockedByCloudPlaceholder = false

    private var store: LeafspanAudioTimelineStore?
    private var recorder: AVAudioRecorder?
    private var activeRecordingEntry: LeafspanAudioRecordingEntry?
    private var player: AVAudioPlayer?
    private var meterTimer: Timer?
    private var isStartingRecording = false
    private let audioSessionQueue = DispatchQueue(label: "com.leafspan.ipad.audio-session", qos: .utility)
    private let audioSessionGeneration = OSAllocatedUnfairLock<UInt64>(initialState: 0)
    private nonisolated(unsafe) var interruptionObserver: NSObjectProtocol?
    private nonisolated(unsafe) var routeChangeObserver: NSObjectProtocol?

    override init() {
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
        let isSamePackage = store?.packageRootURL.standardizedFileURL == packageURL.standardizedFileURL
        if !isSamePackage || isRecording || isPlaying || player != nil || recorder != nil {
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
        guard !isRecording, !isPlaying, let store else { return }
        reloadManifestFromStore(store)
    }

    func retrySyncAndLoad() {
        guard !isRecording, !isPlaying, let store else { return }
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
                errorMessage = error.localizedDescription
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
            errorMessage = reason
            currentTimeSeconds = 0
        }
    }

    func toggleRecording(currentPageIndex: Int) {
        if isRecording {
            stopRecording()
        } else {
            Task { [weak self] in
                await self?.startRecording(currentPageIndex: currentPageIndex)
            }
        }
    }

    func startRecording(currentPageIndex: Int) async {
        guard !isRecording, !isStartingRecording, store != nil else { return }
        isStartingRecording = true
        defer { isStartingRecording = false }
        stopPlayback()
        errorMessage = nil

        let granted: Bool
        if #available(iOS 17.0, *) {
            granted = await AVAudioApplication.requestRecordPermission()
        } else {
            granted = await withCheckedContinuation { continuation in
                AVAudioSession.sharedInstance().requestRecordPermission { allowed in
                    continuation.resume(returning: allowed)
                }
            }
        }
        guard granted else {
            errorMessage = String(localized: "Microphone permission is required to record audio notes.")
            return
        }
        guard !isRecording, let store = self.store else { return }
        switch store.loadManifestStatus() {
        case .evictedPlaceholder:
            manifestBlockedByCloudPlaceholder = true
            let target = LeafspanCloudFileInspector.downloadTargetURL(for: store.manifestURL)
            try? FileManager.default.startDownloadingUbiquitousItem(at: target)
            errorMessage = String(localized: "Audio timeline index is still downloading from iCloud.")
            return
        case .unreadable(let reason):
            manifestBlockedByCloudPlaceholder = true
            errorMessage = reason
            return
        case .loaded(let latest):
            manifest = latest
            manifestBlockedByCloudPlaceholder = false
        case .missing, .corrupt:
            manifestBlockedByCloudPlaceholder = false
        }

        var didActivateSession = false
        do {
            try store.ensureAudioDirectory()
            let title = nextUniqueRecordingTitle()
            let entry = store.makeNewRecordingEntry(title: title)
            let targetURL = try store.audioFileURL(for: entry)

            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
            _ = bumpAudioSessionGeneration()
            try session.setActive(true)
            didActivateSession = true

            let settings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey: 44100.0,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 64000,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
            ]
            let newRecorder = try AVAudioRecorder(url: targetURL, settings: settings)
            newRecorder.delegate = self
            newRecorder.prepareToRecord()
            guard newRecorder.record() else {
                errorMessage = String(localized: "Could not start audio recording.")
                deactivateAudioSession()
                return
            }

            recorder = newRecorder
            activeRecordingEntry = entry
            selectedRecordingID = entry.id
            manifest.recordings.append(entry)
            let startMarker = LeafspanAudioTimelineMarker(
                recordingID: entry.id,
                pageIndex: currentPageIndex,
                timestampSeconds: 0,
                label: String.localizedStringWithFormat(String(localized: "Page %d"), currentPageIndex + 1)
            )
            manifest.markers.append(startMarker)
            persistManifest(manifest, using: store)

            isRecording = true
            currentTimeSeconds = 0
            durationSeconds = 0
            startTimer()
        } catch {
            if didActivateSession {
                deactivateAudioSession()
            }
            errorMessage = error.localizedDescription
        }
    }

    func stopRecording() {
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
                persistManifest(manifest, using: store)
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
            errorMessage = error.localizedDescription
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

    func addMarker(pageIndex: Int) {
        guard let store, let entry = selectedRecording else { return }
        let stamp = isRecording ? (recorder?.currentTime ?? currentTimeSeconds) : currentTimeSeconds
        let marker = LeafspanAudioTimelineMarker(
            recordingID: entry.id,
            pageIndex: pageIndex,
            timestampSeconds: max(0, stamp),
            label: String.localizedStringWithFormat(String(localized: "Page %d"), pageIndex + 1)
        )
        manifest.markers.append(marker)
        persistManifest(manifest, using: store)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    func selectRecording(_ entry: LeafspanAudioRecordingEntry) {
        guard !isRecording else { return }
        if selectedRecordingID != entry.id {
            stopPlayback()
            selectedRecordingID = entry.id
            durationSeconds = entry.durationSeconds
            currentTimeSeconds = 0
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
            if selectedRecordingID == entry.id {
                selectedRecordingID = updated.recordings.last?.id
                durationSeconds = selectedRecording?.durationSeconds ?? 0
                currentTimeSeconds = 0
            }
        } catch {
            errorMessage = error.localizedDescription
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
        if updated.adjustingForDeletedPage(at: deletedIndex, remainingPageCount: remainingPageCount) {
            manifest = updated
            persistManifest(updated, using: store)
        }
    }

    func adjustMarkersForMovedPage(from sourceIndex: Int, to destinationIndex: Int) {
        guard let store, !manifestBlockedByCloudPlaceholder else { return }
        var updated = manifest
        if updated.adjustingForMovedPage(from: sourceIndex, to: destinationIndex) {
            manifest = updated
            persistManifest(updated, using: store)
        }
    }

    func adjustMarkersForInsertedPage(at insertIndex: Int) {
        guard let store, !manifestBlockedByCloudPlaceholder else { return }
        var updated = manifest
        if updated.adjustingForInsertedPage(at: insertIndex) {
            manifest = updated
            persistManifest(updated, using: store)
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

    private func persistManifest(_ value: LeafspanAudioTimelineManifest, using store: LeafspanAudioTimelineStore) {
        do {
            try store.saveManifest(value)
        } catch {
            errorMessage = error.localizedDescription
        }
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

struct IPadAudioTimelineBar: View {
    @ObservedObject var controller: IPadAudioTimelineController
    let currentPageIndex: Int
    let theme: IPadActiveTheme
    let onJumpToPage: (Int) -> Void
    let onDismiss: () -> Void

    @State private var isExpanded = false
    @State private var pendingDeleteRecording: LeafspanAudioRecordingEntry?

    var body: some View {
        IPadFloatingGlassPill(cornerRadius: 18) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Button {
                        controller.toggleRecording(currentPageIndex: currentPageIndex)
                    } label: {
                        Image(systemName: controller.isRecording ? "stop.circle.fill" : "record.circle")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(controller.isRecording ? Color.red : theme.ink)
                            .frame(width: 34, height: 34)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(controller.isRecording ? String(localized: "Stop Recording") : String(localized: "Start Recording"))
                    .accessibilityIdentifier("leafspan.handwritten.audio.record")

                    if !controller.isRecording, controller.selectedRecording != nil {
                        Button {
                            controller.togglePlayback()
                        } label: {
                            Image(systemName: controller.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(theme.accent)
                                .frame(width: 30, height: 30)
                                .background(Circle().fill(theme.selectionFill))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(controller.isPlaying ? String(localized: "Pause") : String(localized: "Play"))
                        .accessibilityIdentifier("leafspan.handwritten.audio.play")
                    }

                    Text(LeafspanAudioTimelineFormatting.formatTimestamp(controller.currentTimeSeconds))
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(controller.isRecording ? Color.red : theme.ink)

                    if !controller.isRecording, controller.durationSeconds > 0.2 {
                        Slider(
                            value: Binding(
                                get: { controller.currentTimeSeconds },
                                set: { controller.seek(to: $0) }
                            ),
                            in: 0...max(0.2, controller.durationSeconds)
                        )
                        .tint(theme.accent)
                        .frame(minWidth: 80, maxWidth: 180)
                    } else if controller.isRecording {
                        Text(String(localized: "Recording..."))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Color.red)
                            .lineLimit(1)
                    } else {
                        Text(String(localized: "No recordings yet"))
                            .font(.caption)
                            .foregroundStyle(theme.secondaryInk)
                            .lineLimit(1)
                    }

                    if controller.selectedRecording != nil {
                        Button {
                            controller.addMarker(pageIndex: currentPageIndex)
                        } label: {
                            Label(String(localized: "Mark"), systemImage: "bookmark.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(theme.accent)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(theme.selectionFill))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("leafspan.handwritten.audio.mark")

                        if !controller.isRecording {
                            Button {
                                controller.cyclePlaybackRate()
                            } label: {
                                Text(String(format: "%.2gx", controller.playbackRate))
                                    .font(.caption2.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(theme.secondaryInk)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 4)
                                    .background(Capsule().fill(theme.surface))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(String(localized: "Playback Speed"))
                        }

                        Button {
                            withAnimation(.spring(response: 0.22, dampingFraction: 0.85)) {
                                isExpanded.toggle()
                            }
                        } label: {
                            Image(systemName: isExpanded ? "chevron.down" : "list.bullet")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(theme.secondaryInk)
                                .frame(width: 28, height: 28)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(String(localized: "Timeline Markers"))
                        .accessibilityIdentifier("leafspan.handwritten.audio.list")
                    }

                    Button {
                        onDismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(theme.secondaryInk)
                            .frame(width: 26, height: 26)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "Close"))
                }

                if let errorMessage = controller.errorMessage, !errorMessage.isEmpty {
                    HStack(spacing: 8) {
                        Text(errorMessage)
                            .font(.caption2)
                            .foregroundStyle(Color.red)
                            .lineLimit(2)
                        Spacer(minLength: 0)
                        if !controller.isRecording {
                            Button(String(localized: "Retry")) {
                                controller.retrySyncAndLoad()
                            }
                            .font(.caption2.weight(.semibold))
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .accessibilityIdentifier("leafspan.handwritten.audio.retry")
                        }
                    }
                }

                if isExpanded && !controller.manifest.recordings.isEmpty {
                    Divider()
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(controller.manifest.recordings.reversed()) { rec in
                                HStack(spacing: 8) {
                                    Button {
                                        controller.selectRecording(rec)
                                    } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: rec.id == controller.selectedRecording?.id ? "waveform.circle.fill" : "waveform")
                                                .foregroundStyle(rec.id == controller.selectedRecording?.id ? theme.accent : theme.secondaryInk)
                                            Text(rec.title)
                                                .font(.caption.weight(.medium))
                                                .foregroundStyle(theme.ink)
                                            Text(LeafspanAudioTimelineFormatting.formatTimestamp(rec.durationSeconds))
                                                .font(.caption2.monospacedDigit())
                                                .foregroundStyle(theme.secondaryInk)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                    Spacer()
                                    Button(role: .destructive) {
                                        pendingDeleteRecording = rec
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.caption)
                                            .foregroundStyle(Color.red.opacity(0.85))
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(String(localized: "Delete"))
                                    .accessibilityIdentifier("leafspan.handwritten.audio.delete.\(rec.id)")
                                }
                            }

                            if !controller.selectedMarkers.isEmpty {
                                Text(String(localized: "Timeline Markers"))
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(theme.secondaryInk)
                                    .padding(.top, 4)

                                ForEach(controller.selectedMarkers) { marker in
                                    Button {
                                        onJumpToPage(marker.pageIndex)
                                        controller.startOrResumePlayback(at: marker.timestampSeconds)
                                    } label: {
                                        HStack(spacing: 8) {
                                            Text(LeafspanAudioTimelineFormatting.formatTimestamp(marker.timestampSeconds))
                                                .font(.caption2.monospacedDigit().weight(.semibold))
                                                .foregroundStyle(theme.accent)
                                            Text(marker.label.isEmpty ? String.localizedStringWithFormat(String(localized: "Page %d"), marker.pageIndex + 1) : marker.label)
                                                .font(.caption)
                                                .foregroundStyle(theme.ink)
                                            Spacer()
                                            Text(String.localizedStringWithFormat(String(localized: "p.%d"), marker.pageIndex + 1))
                                                .font(.caption2)
                                                .foregroundStyle(theme.secondaryInk)
                                        }
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 5)
                                        .background(RoundedRectangle(cornerRadius: 8).fill(theme.surface))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .frame(maxHeight: 160)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .alert(
            String(localized: "Delete Recording?"),
            isPresented: Binding(
                get: { pendingDeleteRecording != nil },
                set: { if !$0 { pendingDeleteRecording = nil } }
            )
        ) {
            Button(String(localized: "Delete"), role: .destructive) {
                if let entry = pendingDeleteRecording {
                    controller.deleteRecording(entry)
                }
                pendingDeleteRecording = nil
            }
            Button(String(localized: "Cancel"), role: .cancel) {
                pendingDeleteRecording = nil
            }
        } message: {
            Text(pendingDeleteRecording?.title ?? "")
        }
    }
}
