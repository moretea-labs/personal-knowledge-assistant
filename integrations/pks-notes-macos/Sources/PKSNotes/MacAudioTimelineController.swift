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
    private var loadTask: Task<Void, Never>?
    private var player: AVAudioPlayer?
    private var loadedPlayerURL: URL?
    private var progressTimer: Timer?

    deinit {
        loadTask?.cancel()
        progressTimer?.invalidate()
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

    func markers(forPage pageIndex: Int) -> [LeafspanAudioTimelineMarker] {
        manifest.markers(forPage: pageIndex)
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

    static func resolvedPageIndex(for marker: LeafspanAudioTimelineMarker, pageCount: Int) -> Int {
        guard pageCount > 0 else { return 0 }
        return min(max(0, marker.pageIndex), pageCount - 1)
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
        loadTask?.cancel()
        loadGeneration &+= 1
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
        selectedRecordingID = id
        currentTimeSeconds = 0
        durationSeconds = selectedRecording?.durationSeconds ?? 0
        errorMessage = nil
        statusMessage = nil
        if let store {
            refreshSelectedFileAvailability(using: store, generation: loadGeneration)
        }
    }

    private func refreshSelectedFileAvailability(
        using activeStore: LeafspanAudioTimelineStore,
        generation: UInt64
    ) {
        guard let recording = selectedRecording else {
            selectedFileState = .unknown
            durationSeconds = 0
            return
        }
        durationSeconds = recording.durationSeconds
        Task { @MainActor [weak self] in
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
            guard let self, !Task.isCancelled, self.loadGeneration == generation,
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

        guard let recording = selectedRecording, let store else { return }
        let fileURL: URL
        switch selectedFileState {
        case .available(let url):
            fileURL = url
        case .evictedPlaceholder(let target):
            requestDownload(for: target, language: language)
            return
        case .missing:
            errorMessage = language.localized(
                en: "Audio file is missing from the note package.",
                zh: "笔记包中缺少对应的音频文件。",
                ja: "ノートパッケージ内に対応する音声ファイルが見つかりません。"
            )
            return
        case .error(let reason):
            errorMessage = reason
            return
        case .unknown:
            do {
                switch try store.audioFileAvailability(for: recording) {
                case .available(let url):
                    selectedFileState = .available(url)
                    fileURL = url
                case .evictedPlaceholder(let target):
                    selectedFileState = .evictedPlaceholder(downloadTarget: target)
                    requestDownload(for: target, language: language)
                    return
                case .missing:
                    selectedFileState = .missing
                    errorMessage = language.localized(
                        en: "Audio file is missing from the note package.",
                        zh: "笔记包中缺少对应的音频文件。",
                        ja: "ノートパッケージ内に対応する音声ファイルが見つかりません。"
                    )
                    return
                }
            } catch {
                selectedFileState = .error(error.localizedDescription)
                errorMessage = error.localizedDescription
                return
            }
        }

        do {
            if loadedPlayerURL != fileURL || player == nil {
                let nextPlayer = try AVAudioPlayer(contentsOf: fileURL)
                nextPlayer.delegate = self
                nextPlayer.enableRate = true
                nextPlayer.rate = Float(playbackRate)
                nextPlayer.prepareToPlay()
                player = nextPlayer
                loadedPlayerURL = fileURL
                if nextPlayer.duration.isFinite, nextPlayer.duration > 0 {
                    durationSeconds = nextPlayer.duration
                }
                if currentTimeSeconds > 0, currentTimeSeconds < nextPlayer.duration {
                    nextPlayer.currentTime = currentTimeSeconds
                }
            } else if let player {
                player.enableRate = true
                player.rate = Float(playbackRate)
            }

            if player?.play() == true {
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
        } catch {
            isPlaying = false
            errorMessage = error.localizedDescription
        }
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
        pageCount: Int,
        language: AppLanguage = .current,
        onNavigatePage: (Int) -> Void
    ) {
        if selectedRecordingID != marker.recordingID {
            selectRecording(id: marker.recordingID)
        }
        let targetPage = Self.resolvedPageIndex(for: marker, pageCount: pageCount)
        onNavigatePage(targetPage)
        seek(to: marker.timestampSeconds)
        if !isPlaying {
            play(language: language)
        }
    }

    func cyclePlaybackRate() {
        playbackRate = Self.nextPlaybackRate(after: playbackRate)
    }

    func requestDownload(for targetURL: URL? = nil, language: AppLanguage = .current) {
        let urlToDownload: URL?
        if let targetURL {
            urlToDownload = targetURL
        } else if case .evictedPlaceholder(let target) = selectedFileState {
            urlToDownload = target
        } else if manifestState == .evictedPlaceholder {
            urlToDownload = store?.manifestURL
        } else {
            urlToDownload = nil
        }

        guard let urlToDownload else { return }
        isDownloadingUbiquitousItem = true
        errorMessage = nil
        statusMessage = language.localized(
            en: "Downloading from iCloud…",
            zh: "正在从 iCloud 下载…",
            ja: "iCloud からダウンロード中…"
        )
        do {
            try FileManager.default.startDownloadingUbiquitousItem(at: urlToDownload)
        } catch {
            isDownloadingUbiquitousItem = false
            statusMessage = nil
            errorMessage = error.localizedDescription
        }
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
    }

    private func stopPlaybackOnly() {
        stopProgressTimer()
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
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.isPlaying = false
            self.stopProgressTimer()
            if flag {
                self.currentTimeSeconds = self.effectiveDurationSeconds
            }
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.isPlaying = false
            self.stopProgressTimer()
            self.errorMessage = error?.localizedDescription
        }
    }
}
