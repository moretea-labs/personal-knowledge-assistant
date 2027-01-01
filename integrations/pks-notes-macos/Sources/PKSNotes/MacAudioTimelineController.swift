import AppKit
import AVFoundation
import Foundation
import LeafspanShared
import SwiftUI

enum MacAudioTimelineManifestState: Equatable {
    case idle
    case loading
    case missing
    case loaded
    case evictedPlaceholder
    case corrupt
    case unreadable(String)
}

enum MacAudioTimelineFileState: Equatable {
    case unknown
    case available(URL)
    case evictedPlaceholder(downloadTarget: URL)
    case missing
    case error(String)
}

private final class UncheckedSendableBox<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) {
        self.value = value
    }
}

/// Manages read-only discovery, iCloud placeholder hydration, speed-adjusted playback,
/// and marker page-jump for `.leafnote` package audio timelines (`audio/timeline.json` + `.m4a`).
@MainActor
final class MacAudioTimelineController: NSObject, ObservableObject {
    static let availableRates: [Double] = [0.75, 1.0, 1.25, 1.5, 2.0]

    @Published private(set) var manifest = LeafspanAudioTimelineManifest()
    @Published private(set) var manifestState: MacAudioTimelineManifestState = .idle
    @Published private(set) var selectedRecordingID: String?
    @Published private(set) var selectedFileState: MacAudioTimelineFileState = .unknown
    @Published private(set) var isPlaying = false
    @Published private(set) var currentTimeSeconds: Double = 0
    @Published private(set) var durationSeconds: Double = 0
    @Published var playbackRate: Double = 1.0 {
        didSet {
            let clamped = Self.clampedRate(playbackRate)
            if clamped != playbackRate {
                playbackRate = clamped
                return
            }
            if let player {
                player.enableRate = true
                player.rate = Float(clamped)
            }
        }
    }
    @Published private(set) var statusMessage: String?
    @Published private(set) var errorMessage: String?
    @Published private(set) var isDownloadingUbiquitousItem = false

    private var packageURL: URL?
    private var store: LeafspanAudioTimelineStore?
    private var loadGeneration: UInt64 = 0
    private var selectionGeneration: UInt64 = 0
    private var loadTask: Task<Void, Never>?
    private var availabilityTask: Task<Void, Never>?
    private var preparePlaybackTask: Task<Void, Never>?
    private var downloadMonitorTask: Task<Void, Never>?
    private var player: AVAudioPlayer?
    private var loadedPlayerURL: URL?
    private var progressTimer: Timer?

    // Testability hooks for deterministic iCloud download polling & error coverage.
    var downloadPollIntervalNanoseconds: UInt64 = 500_000_000
    var downloadMaxPollAttempts: Int = 90
    var startUbiquitousDownloadHandler: @Sendable (URL) throws -> Void = { url in
        try FileManager.default.startDownloadingUbiquitousItem(at: url)
    }

    deinit {
        loadTask?.cancel()
        availabilityTask?.cancel()
        preparePlaybackTask?.cancel()
        downloadMonitorTask?.cancel()
        progressTimer?.invalidate()
        player?.delegate = nil
        player?.stop()
    }

    var shouldShowBar: Bool {
        switch manifestState {
        case .loaded:
            return !manifest.recordings.isEmpty
        case .evictedPlaceholder, .corrupt, .unreadable:
            return true
        case .idle, .loading, .missing:
            return false
        }
    }

    var selectedRecording: LeafspanAudioRecordingEntry? {
        guard let selectedRecordingID else { return manifest.recordings.first }
        return manifest.recordings.first { $0.id == selectedRecordingID } ?? manifest.recordings.first
    }

    var selectedMarkers: [LeafspanAudioTimelineMarker] {
        guard let recording = selectedRecording else { return [] }
        return manifest.markers(forRecording: recording.id)
    }

    var effectiveDurationSeconds: Double {
        if durationSeconds > 0 { return durationSeconds }
        return selectedRecording?.durationSeconds ?? 0
    }

    func markers(forPage pageIndex: Int, pageID: String? = nil, pageIDs: [String] = []) -> [LeafspanAudioTimelineMarker] {
        manifest.markers(forPageIndex: pageIndex, pageID: pageID, pageIDs: pageIDs)
    }

    static func clampedRate(_ rate: Double) -> Double {
        guard rate.isFinite else { return 1.0 }
        return min(max(rate, 0.5), 2.5)
    }

    static func nextPlaybackRate(after current: Double) -> Double {
        if let idx = availableRates.firstIndex(where: { abs($0 - current) < 0.01 }) {
            return availableRates[(idx + 1) % availableRates.count]
        }
        return 1.0
    }

    static func resolvedPageIndex(
        for marker: LeafspanAudioTimelineMarker,
        pageIDs: [String] = [],
        pageCount: Int
    ) -> Int {
        marker.resolvedPageIndex(in: pageIDs, pageCount: pageCount)
    }

    static func formattedRate(_ rate: Double) -> String {
        if abs(rate - rate.rounded()) < 0.001 {
            return "\(Int(rate.rounded()))×"
        }
        return String(format: "%g×", rate)
    }

    func configure(packageURL newURL: URL?) {
        let standardized = newURL?.standardizedFileURL
        if packageURL == standardized, manifestState != .idle {
            return
        }
        stop()
        loadGeneration &+= 1
        selectionGeneration &+= 1
        let generation = loadGeneration

        packageURL = standardized
        manifest = LeafspanAudioTimelineManifest()
        selectedRecordingID = nil
        selectedFileState = .unknown
        statusMessage = nil
        errorMessage = nil
        isDownloadingUbiquitousItem = false

        guard let standardized else {
            store = nil
            manifestState = .idle
            return
        }

        let nextStore = LeafspanAudioTimelineStore(packageRootURL: standardized)
        store = nextStore
        manifestState = .loading

        loadTask = Task { @MainActor [weak self] in
            let status = await Task.detached(priority: .userInitiated) {
                nextStore.loadManifestStatus()
            }.value
            guard let self, !Task.isCancelled, self.loadGeneration == generation else { return }
            self.applyManifestStatus(status, using: nextStore, generation: generation)
        }
    }

    func reload() {
        guard let currentURL = packageURL else { return }
        manifestState = .idle
        configure(packageURL: currentURL)
    }

    func applyManifestStatusForTesting(
        _ status: LeafspanAudioManifestLoadStatus,
        packageURL testURL: URL
    ) {
        let nextStore = LeafspanAudioTimelineStore(packageRootURL: testURL.standardizedFileURL)
        packageURL = testURL.standardizedFileURL
        store = nextStore
        loadGeneration &+= 1
        applyManifestStatus(status, using: nextStore, generation: loadGeneration)
    }

    private func applyManifestStatus(
        _ status: LeafspanAudioManifestLoadStatus,
        using activeStore: LeafspanAudioTimelineStore,
        generation: UInt64
    ) {
        switch status {
        case .missing:
            manifest = LeafspanAudioTimelineManifest()
            selectedRecordingID = nil
            selectedFileState = .unknown
            manifestState = .missing
            errorMessage = nil

        case .loaded(let decoded):
            manifest = decoded
            manifestState = .loaded
            errorMessage = nil
            if let existing = selectedRecordingID, decoded.recordings.contains(where: { $0.id == existing }) {
                selectedRecordingID = existing
            } else {
                selectedRecordingID = decoded.recordings.first?.id
            }
            refreshSelectedFileAvailability(using: activeStore, generation: generation)

        case .evictedPlaceholder:
            manifest = LeafspanAudioTimelineManifest()
            selectedRecordingID = nil
            selectedFileState = .unknown
            manifestState = .evictedPlaceholder
            errorMessage = nil

        case .corrupt:
            manifest = LeafspanAudioTimelineManifest()
            selectedRecordingID = nil
            selectedFileState = .unknown
            manifestState = .corrupt
            errorMessage = nil

        case .unreadable(let reason):
            manifest = LeafspanAudioTimelineManifest()
            selectedRecordingID = nil
            selectedFileState = .unknown
            manifestState = .unreadable(reason)
            errorMessage = reason
        }
    }

    func selectRecording(id: String) {
        guard selectedRecordingID != id else { return }
        stopPlaybackOnly()
        availabilityTask?.cancel()
        availabilityTask = nil
        downloadMonitorTask?.cancel()
        downloadMonitorTask = nil
        selectionGeneration &+= 1

        selectedRecordingID = id
        selectedFileState = .unknown
        currentTimeSeconds = 0
        durationSeconds = selectedRecording?.durationSeconds ?? 0
        errorMessage = nil
        statusMessage = nil
        isDownloadingUbiquitousItem = false
        if let store {
            refreshSelectedFileAvailability(
                using: store,
                generation: loadGeneration,
                selectionGeneration: selectionGeneration
            )
        }
    }

    private func refreshSelectedFileAvailability(
        using activeStore: LeafspanAudioTimelineStore,
        generation: UInt64,
        selectionGeneration: UInt64? = nil
    ) {
        availabilityTask?.cancel()
        availabilityTask = nil

        guard let recording = selectedRecording else {
            selectedFileState = .unknown
            durationSeconds = 0
            return
        }
        let targetSelectionGeneration = selectionGeneration ?? self.selectionGeneration
        durationSeconds = recording.durationSeconds
        availabilityTask = Task { @MainActor [weak self] in
            let fileState: MacAudioTimelineFileState = await Task.detached(priority: .userInitiated) {
                do {
                    switch try activeStore.audioFileAvailability(for: recording) {
                    case .available(let url):
                        return .available(url)
                    case .evictedPlaceholder(let downloadTarget):
                        return .evictedPlaceholder(downloadTarget: downloadTarget)
                    case .missing:
                        return .missing
                    }
                } catch {
                    return .error(error.localizedDescription)
                }
            }.value
            guard let self,
                  !Task.isCancelled,
                  self.loadGeneration == generation,
                  self.selectionGeneration == targetSelectionGeneration,
                  self.selectedRecording?.id == recording.id else { return }
            self.selectedFileState = fileState
        }
    }

    func togglePlayback(language: AppLanguage = .current) {
        if isPlaying {
            pause()
        } else {
            play(language: language)
        }
    }

    func play(language: AppLanguage = .current) {
        errorMessage = nil
        statusMessage = nil

        guard let recording = selectedRecording, let activeStore = store else { return }

        if resumeExistingPlayerIfReady(language: language) {
            return
        }
        if handleNonPlayableFileState(selectedFileState, language: language) {
            return
        }

        preparePlaybackTask?.cancel()
        let generation = loadGeneration
        let targetSelectionGeneration = selectionGeneration
        let initialState = selectedFileState

        preparePlaybackTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.prepareAndStartPlayback(
                recording: recording,
                store: activeStore,
                initialState: initialState,
                generation: generation,
                selectionGeneration: targetSelectionGeneration,
                language: language
            )
        }
    }

    private func resumeExistingPlayerIfReady(language: AppLanguage) -> Bool {
        guard case .available(let fileURL) = selectedFileState,
              loadedPlayerURL == fileURL,
              let existingPlayer = player else {
            return false
        }
        existingPlayer.enableRate = true
        existingPlayer.rate = Float(playbackRate)
        if currentTimeSeconds > 0, existingPlayer.duration.isFinite, currentTimeSeconds < existingPlayer.duration {
            existingPlayer.currentTime = currentTimeSeconds
        }
        startPreparedPlayer(existingPlayer, language: language)
        return true
    }

    private func handleNonPlayableFileState(_ state: MacAudioTimelineFileState, language: AppLanguage) -> Bool {
        switch state {
        case .evictedPlaceholder(let target):
            requestDownload(for: target, language: language, autoPlayWhenReady: true)
            return true
        case .missing:
            errorMessage = missingAudioMessage(language: language)
            return true
        case .error(let reason):
            errorMessage = reason
            return true
        case .available, .unknown:
            return false
        }
    }

    private func prepareAndStartPlayback(
        recording: LeafspanAudioRecordingEntry,
        store activeStore: LeafspanAudioTimelineStore,
        initialState: MacAudioTimelineFileState,
        generation: UInt64,
        selectionGeneration targetSelectionGeneration: UInt64,
        language: AppLanguage
    ) async {
        let resolvedState: MacAudioTimelineFileState
        if case .available = initialState {
            resolvedState = initialState
        } else {
            resolvedState = await Self.resolveFileAvailabilityOffMain(store: activeStore, recording: recording)
        }

        guard isCurrentSelection(generation: generation, selectionGeneration: targetSelectionGeneration, recordingID: recording.id) else {
            return
        }
        selectedFileState = resolvedState
        if handleNonPlayableFileState(resolvedState, language: language) { return }
        guard case .available(let fileURL) = resolvedState else { return }

        let prepared = await Self.preparePlayerOffMain(fileURL: fileURL)
        guard isCurrentSelection(generation: generation, selectionGeneration: targetSelectionGeneration, recordingID: recording.id) else {
            return
        }

        switch prepared {
        case .failure(let error):
            isPlaying = false
            errorMessage = error.localizedDescription
        case .success(let boxedPlayer):
            activateAndPlay(boxedPlayer.value, fileURL: fileURL, language: language)
        }
    }

    private func activateAndPlay(_ nextPlayer: AVAudioPlayer, fileURL: URL, language: AppLanguage) {
        player?.delegate = nil
        player?.stop()
        nextPlayer.delegate = self
        nextPlayer.enableRate = true
        nextPlayer.rate = Float(playbackRate)
        player = nextPlayer
        loadedPlayerURL = fileURL
        if nextPlayer.duration.isFinite, nextPlayer.duration > 0 {
            durationSeconds = nextPlayer.duration
        }
        if currentTimeSeconds > 0, nextPlayer.duration.isFinite, currentTimeSeconds < nextPlayer.duration {
            nextPlayer.currentTime = currentTimeSeconds
        }
        startPreparedPlayer(nextPlayer, language: language)
    }

    private func startPreparedPlayer(_ activePlayer: AVAudioPlayer, language: AppLanguage) {
        if activePlayer.play() {
            isPlaying = true
            startProgressTimer()
        } else {
            isPlaying = false
            errorMessage = language.localized(
                en: "Unable to start audio playback.",
                zh: "无法开始播放音频。",
                ja: "音声の再生を開始できませんでした。"
            )
        }
    }

    private func isCurrentSelection(generation: UInt64, selectionGeneration targetSelectionGeneration: UInt64, recordingID: String) -> Bool {
        !Task.isCancelled
            && loadGeneration == generation
            && selectionGeneration == targetSelectionGeneration
            && selectedRecording?.id == recordingID
    }

    private func missingAudioMessage(language: AppLanguage) -> String {
        language.localized(
            en: "Audio file is missing from the note package.",
            zh: "笔记包中缺少对应的音频文件。",
            ja: "ノートパッケージ内に対応する音声ファイルが見つかりません。"
        )
    }

    private nonisolated static func resolveFileAvailabilityOffMain(
        store activeStore: LeafspanAudioTimelineStore,
        recording: LeafspanAudioRecordingEntry
    ) async -> MacAudioTimelineFileState {
        await Task.detached(priority: .userInitiated) {
            do {
                switch try activeStore.audioFileAvailability(for: recording) {
                case .available(let url):
                    return .available(url)
                case .evictedPlaceholder(let downloadTarget):
                    return .evictedPlaceholder(downloadTarget: downloadTarget)
                case .missing:
                    return .missing
                }
            } catch {
                return .error(error.localizedDescription)
            }
        }.value
    }

    private nonisolated static func preparePlayerOffMain(
        fileURL: URL
    ) async -> Result<UncheckedSendableBox<AVAudioPlayer>, Error> {
        await Task.detached(priority: .userInitiated) {
            do {
                let nextPlayer = try AVAudioPlayer(contentsOf: fileURL)
                nextPlayer.enableRate = true
                nextPlayer.prepareToPlay()
                return .success(UncheckedSendableBox(nextPlayer))
            } catch {
                return .failure(error)
            }
        }.value
    }

    func pause() {
        player?.pause()
        isPlaying = false
        stopProgressTimer()
        if let player {
            currentTimeSeconds = player.currentTime
        }
    }

    func seek(to seconds: Double) {
        let clampedMax = max(0, effectiveDurationSeconds)
        let target = clampedMax > 0 ? min(max(0, seconds), clampedMax) : max(0, seconds)
        currentTimeSeconds = target
        player?.currentTime = target
    }

    func jumpToMarker(
        _ marker: LeafspanAudioTimelineMarker,
        pageIDs: [String] = [],
        pageCount: Int,
        language: AppLanguage = .current,
        onNavigatePage: (Int) -> Void
    ) {
        if selectedRecordingID != marker.recordingID {
            selectRecording(id: marker.recordingID)
        }
        let targetPage = Self.resolvedPageIndex(for: marker, pageIDs: pageIDs, pageCount: pageCount)
        onNavigatePage(targetPage)
        seek(to: marker.timestampSeconds)
        if !isPlaying {
            play(language: language)
        }
    }

    func cyclePlaybackRate() {
        playbackRate = Self.nextPlaybackRate(after: playbackRate)
    }

    func requestDownload(
        for targetURL: URL? = nil,
        language: AppLanguage = .current,
        autoPlayWhenReady: Bool = false
    ) {
        guard let target = resolveDownloadTarget(explicitURL: targetURL), let activeStore = store else {
            return
        }
        let generation = loadGeneration
        let targetSelectionGeneration = selectionGeneration
        let pollInterval = downloadPollIntervalNanoseconds
        let maxAttempts = max(1, downloadMaxPollAttempts)
        let downloadStarter = startUbiquitousDownloadHandler

        downloadMonitorTask?.cancel()
        isDownloadingUbiquitousItem = true
        errorMessage = nil
        statusMessage = language.localized(
            en: "Downloading from iCloud…",
            zh: "正在从 iCloud 下载…",
            ja: "iCloud からダウンロード中…"
        )

        downloadMonitorTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.runDownloadAndMonitor(
                url: target.url,
                isManifestDownload: target.isManifest,
                targetRecording: target.recording,
                store: activeStore,
                generation: generation,
                selectionGeneration: targetSelectionGeneration,
                pollInterval: pollInterval,
                maxAttempts: maxAttempts,
                downloadStarter: downloadStarter,
                language: language,
                autoPlayWhenReady: autoPlayWhenReady
            )
        }
    }

    private func resolveDownloadTarget(explicitURL: URL?) -> (url: URL, isManifest: Bool, recording: LeafspanAudioRecordingEntry?)? {
        if let explicitURL {
            let isManifest = (manifestState == .evictedPlaceholder && explicitURL == store?.manifestURL)
            return (explicitURL, isManifest, isManifest ? nil : selectedRecording)
        }
        if case .evictedPlaceholder(let target) = selectedFileState {
            return (target, false, selectedRecording)
        }
        if manifestState == .evictedPlaceholder, let manifestURL = store?.manifestURL {
            return (manifestURL, true, nil)
        }
        return nil
    }

    private func runDownloadAndMonitor(
        url: URL,
        isManifestDownload: Bool,
        targetRecording: LeafspanAudioRecordingEntry?,
        store activeStore: LeafspanAudioTimelineStore,
        generation: UInt64,
        selectionGeneration targetSelectionGeneration: UInt64,
        pollInterval: UInt64,
        maxAttempts: Int,
        downloadStarter: @escaping @Sendable (URL) throws -> Void,
        language: AppLanguage,
        autoPlayWhenReady: Bool
    ) async {
        let startError: Error? = await Task.detached(priority: .userInitiated) {
            do {
                try downloadStarter(url)
                return nil
            } catch {
                return error
            }
        }.value

        guard isDownloadStillRelevant(isManifest: isManifestDownload, generation: generation, selectionGeneration: targetSelectionGeneration) else {
            return
        }
        if let startError {
            finishDownloadWithError(startError.localizedDescription)
            return
        }

        for _ in 0..<maxAttempts {
            if pollInterval > 0 { try? await Task.sleep(nanoseconds: pollInterval) }
            guard isDownloadStillRelevant(isManifest: isManifestDownload, generation: generation, selectionGeneration: targetSelectionGeneration) else {
                return
            }
            if isManifestDownload {
                if await pollManifestDownloadOnce(store: activeStore, generation: generation) { return }
            } else if let targetRecording {
                if await pollRecordingDownloadOnce(
                    recording: targetRecording,
                    store: activeStore,
                    generation: generation,
                    selectionGeneration: targetSelectionGeneration,
                    language: language,
                    autoPlayWhenReady: autoPlayWhenReady
                ) { return }
            } else {
                break
            }
        }

        guard isDownloadStillRelevant(isManifest: isManifestDownload, generation: generation, selectionGeneration: targetSelectionGeneration) else {
            return
        }
        finishDownloadWithError(language.localized(
            en: "iCloud download timed out. Please try again.",
            zh: "iCloud 下载超时，请重试。",
            ja: "iCloud からのダウンロードがタイムアウトしました。再試行してください。"
        ))
    }

    private func pollManifestDownloadOnce(store activeStore: LeafspanAudioTimelineStore, generation: UInt64) async -> Bool {
        let status = await Task.detached(priority: .userInitiated) { activeStore.loadManifestStatus() }.value
        guard !Task.isCancelled, loadGeneration == generation else { return true }
        if case .evictedPlaceholder = status { return false }
        isDownloadingUbiquitousItem = false
        statusMessage = nil
        applyManifestStatus(status, using: activeStore, generation: generation)
        return true
    }

    private func pollRecordingDownloadOnce(
        recording: LeafspanAudioRecordingEntry,
        store activeStore: LeafspanAudioTimelineStore,
        generation: UInt64,
        selectionGeneration targetSelectionGeneration: UInt64,
        language: AppLanguage,
        autoPlayWhenReady: Bool
    ) async -> Bool {
        let fileState = await Self.resolveFileAvailabilityOffMain(store: activeStore, recording: recording)
        guard isCurrentSelection(generation: generation, selectionGeneration: targetSelectionGeneration, recordingID: recording.id) else {
            return true
        }
        switch fileState {
        case .evictedPlaceholder, .unknown:
            return false
        case .available:
            selectedFileState = fileState
            isDownloadingUbiquitousItem = false
            statusMessage = nil
            if autoPlayWhenReady { play(language: language) }
            return true
        case .missing:
            selectedFileState = .missing
            finishDownloadWithError(missingAudioMessage(language: language))
            return true
        case .error(let reason):
            selectedFileState = .error(reason)
            finishDownloadWithError(reason)
            return true
        }
    }

    private func isDownloadStillRelevant(isManifest: Bool, generation: UInt64, selectionGeneration targetSelectionGeneration: UInt64) -> Bool {
        !Task.isCancelled && loadGeneration == generation && (isManifest || selectionGeneration == targetSelectionGeneration)
    }

    private func finishDownloadWithError(_ message: String) {
        isDownloadingUbiquitousItem = false
        statusMessage = nil
        errorMessage = message
    }

    func revealSelectedAudioInFinder() {
        if case .available(let url) = selectedFileState {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else if let store, FileManager.default.fileExists(atPath: store.audioDirectoryURL.path) {
            NSWorkspace.shared.activateFileViewerSelecting([store.audioDirectoryURL])
        } else if let packageURL {
            NSWorkspace.shared.activateFileViewerSelecting([packageURL])
        }
    }

    func stop() {
        stopPlaybackOnly()
        loadTask?.cancel()
        loadTask = nil
        availabilityTask?.cancel()
        availabilityTask = nil
        downloadMonitorTask?.cancel()
        downloadMonitorTask = nil
        isDownloadingUbiquitousItem = false
    }

    private func stopPlaybackOnly() {
        preparePlaybackTask?.cancel()
        preparePlaybackTask = nil
        stopProgressTimer()
        player?.delegate = nil
        player?.stop()
        player = nil
        loadedPlayerURL = nil
        isPlaying = false
    }

    private func startProgressTimer() {
        stopProgressTimer()
        progressTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let player = self.player else { return }
                self.currentTimeSeconds = player.currentTime
                if player.duration.isFinite, player.duration > 0 {
                    self.durationSeconds = player.duration
                }
                if !player.isPlaying {
                    self.isPlaying = false
                    self.stopProgressTimer()
                }
            }
        }
    }

    private func stopProgressTimer() {
        progressTimer?.invalidate()
        progressTimer = nil
    }
}

extension MacAudioTimelineController: AVAudioPlayerDelegate {
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let finishedPlayer = UncheckedSendableBox(player)
        Task { @MainActor [weak self] in
            guard let self, self.player === finishedPlayer.value else { return }
            self.isPlaying = false
            self.stopProgressTimer()
            if flag {
                self.currentTimeSeconds = self.effectiveDurationSeconds
            }
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        let failedPlayer = UncheckedSendableBox(player)
        let message = error?.localizedDescription
        Task { @MainActor [weak self] in
            guard let self, self.player === failedPlayer.value else { return }
            self.isPlaying = false
            self.stopProgressTimer()
            self.errorMessage = message
        }
    }
}
