import LeafspanShared
import SwiftUI

/// Compact playback strip displayed inside `LeafnoteCanvasView` when a `.leafnote`
/// package contains portable audio timeline recordings (`audio/timeline.json` + `.m4a`).
struct MacAudioTimelineBarView: View {
    @ObservedObject var controller: MacAudioTimelineController
    let pageIDs: [String]
    let pageCount: Int
    let currentPageIndex: Int
    let onJumpToPage: (Int) -> Void

    private var currentPageID: String? {
        pageIDs.indices.contains(currentPageIndex) ? pageIDs[currentPageIndex] : nil
    }

    @Environment(\.notesLanguage) private var language
    @State private var showingMarkersPopover = false
    @State private var isScrubbing = false
    @State private var scrubValue: Double = 0

    var body: some View {
        if controller.shouldShowBar {
            VStack(spacing: 0) {
                contentRow
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(.bar)
                Divider()
            }
        }
    }

    @ViewBuilder
    private var contentRow: some View {
        switch controller.manifestState {
        case .loaded:
            loadedPlaybackRow
        case .evictedPlaceholder:
            statusRow(
                icon: "icloud.and.arrow.down",
                tint: .accentColor,
                text: language.localized(
                    en: "Audio timeline metadata is in iCloud.",
                    zh: "音频时间轴元数据位于 iCloud 中。",
                    ja: "音声タイムラインのメタデータは iCloud にあります。"
                ),
                actionTitle: language.localized(en: "Download", zh: "下载", ja: "ダウンロード"),
                action: { controller.requestDownload(language: language) }
            )
        case .corrupt:
            statusRow(
                icon: "exclamationmark.triangle.fill",
                tint: .orange,
                text: language.localized(
                    en: "Audio timeline metadata (timeline.json) could not be decoded.",
                    zh: "无法解析音频时间轴元数据（timeline.json）。",
                    ja: "音声タイムラインのメタデータ（timeline.json）を解析できませんでした。"
                ),
                actionTitle: language.localized(en: "Reveal", zh: "在访达中显示", ja: "Finderで表示"),
                action: { controller.revealSelectedAudioInFinder() }
            )
        case .unreadable(let reason):
            statusRow(
                icon: "exclamationmark.triangle.fill",
                tint: .orange,
                text: reason,
                actionTitle: language.localized(en: "Retry", zh: "重试", ja: "再試行"),
                action: { controller.reload() }
            )
        case .idle, .loading, .missing:
            EmptyView()
        }
    }

    private var loadedPlaybackRow: some View {
        ViewThatFits(in: .horizontal) {
            widePlaybackRow
            compactPlaybackRows
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("leafspan.mac.audioTimeline.bar")
    }

    private var widePlaybackRow: some View {
        HStack(spacing: 10) {
            playPauseButton
            recordingSelector(maxTitleWidth: 150)
            timelineSlider(minWidth: 96, maxWidth: 260)
                .layoutPriority(1)
            timestampLabel
            rateMenu
            markersButton
            downloadOrProgressControl
            statusOrErrorIndicator(compact: false)
            Spacer(minLength: 4)
            revealButton
        }
    }

    private var compactPlaybackRows: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                playPauseButton
                recordingSelector(maxTitleWidth: .infinity)
                    .layoutPriority(1)
                Spacer(minLength: 4)
                rateMenu
                markersButton
                downloadOrProgressControl
                revealButton
            }
            HStack(spacing: 8) {
                timelineSlider(minWidth: 60, maxWidth: .infinity)
                    .layoutPriority(1)
                timestampLabel
                statusOrErrorIndicator(compact: true)
            }
        }
    }

    private var playPauseButton: some View {
        Button {
            controller.togglePlayback(language: language)
        } label: {
            Image(systemName: controller.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                .font(.system(size: 19))
                .foregroundStyle(Color.accentColor)
        }
        .buttonStyle(.plain)
        .help(
            controller.isPlaying
                ? language.localized(en: "Pause audio", zh: "暂停音频", ja: "音声を一時停止")
                : language.localized(en: "Play audio", zh: "播放音频", ja: "音声を再生")
        )
        .accessibilityIdentifier("leafspan.mac.audioTimeline.playPause")
    }

    private func timelineSlider(minWidth: CGFloat, maxWidth: CGFloat) -> some View {
        Slider(
            value: Binding(
                get: { isScrubbing ? scrubValue : controller.currentTimeSeconds },
                set: { next in
                    scrubValue = next
                    if !isScrubbing {
                        controller.seek(to: next)
                    }
                }
            ),
            in: 0...max(0.1, controller.effectiveDurationSeconds),
            onEditingChanged: { editing in
                isScrubbing = editing
                if editing {
                    scrubValue = controller.currentTimeSeconds
                } else {
                    controller.seek(to: scrubValue)
                }
            }
        )
        .controlSize(.small)
        .frame(minWidth: minWidth, maxWidth: maxWidth)
        .disabled(controller.effectiveDurationSeconds <= 0)
    }

    private var timestampLabel: some View {
        Text("\(LeafspanAudioTimelineFormatting.formatTimestamp(isScrubbing ? scrubValue : controller.currentTimeSeconds)) / \(LeafspanAudioTimelineFormatting.formatTimestamp(controller.effectiveDurationSeconds))")
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .fixedSize()
    }

    @ViewBuilder
    private var downloadOrProgressControl: some View {
        if controller.isDownloadingUbiquitousItem {
            ProgressView()
                .controlSize(.mini)
                .help(
                    controller.statusMessage
                        ?? language.localized(en: "Downloading from iCloud…", zh: "正在从 iCloud 下载…", ja: "iCloud からダウンロード中…")
                )
        } else if case .evictedPlaceholder = controller.selectedFileState {
            Button {
                controller.requestDownload(language: language)
            } label: {
                Label(
                    language.localized(en: "Download", zh: "下载", ja: "ダウンロード"),
                    systemImage: "icloud.and.arrow.down"
                )
                .font(.caption.weight(.medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .fixedSize()
        }
    }

    @ViewBuilder
    private func statusOrErrorIndicator(compact: Bool) -> some View {
        if let errorMessage = controller.errorMessage {
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundStyle(.orange)
                .help(errorMessage)
        } else if let statusMessage = controller.statusMessage, !compact {
            Text(statusMessage)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: 140, alignment: .leading)
        }
    }

    private var revealButton: some View {
        Button {
            controller.revealSelectedAudioInFinder()
        } label: {
            Image(systemName: "folder")
                .font(.caption)
        }
        .buttonStyle(.borderless)
        .help(language.localized(en: "Reveal audio in Finder", zh: "在访达中显示音频", ja: "Finderで音声を表示"))
        .accessibilityIdentifier("leafspan.mac.audioTimeline.reveal")
    }

    @ViewBuilder
    private func recordingSelector(maxTitleWidth: CGFloat) -> some View {
        let recordings = controller.manifest.recordings
        let activeTitle = controller.selectedRecording?.title ?? language.localized(en: "Recording", zh: "录音", ja: "録音")
        if recordings.count > 1 {
            Menu {
                ForEach(recordings) { entry in
                    Button {
                        controller.selectRecording(id: entry.id)
                    } label: {
                        HStack {
                            Text(entry.title)
                            Spacer()
                            Text(LeafspanAudioTimelineFormatting.formatTimestamp(entry.durationSeconds))
                            if entry.id == controller.selectedRecording?.id {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "waveform")
                        .font(.caption)
                    Text(activeTitle)
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .semibold))
                }
                .foregroundStyle(.primary)
            }
            .menuStyle(.borderlessButton)
            .frame(maxWidth: maxTitleWidth, alignment: .leading)
        } else {
            HStack(spacing: 4) {
                Image(systemName: "waveform")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(activeTitle)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: maxTitleWidth, alignment: .leading)
        }
    }

    private var rateMenu: some View {
        Menu {
            ForEach(MacAudioTimelineController.availableRates, id: \.self) { rate in
                Button {
                    controller.playbackRate = rate
                } label: {
                    HStack {
                        Text(MacAudioTimelineController.formattedRate(rate))
                        if abs(controller.playbackRate - rate) < 0.01 {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            Text(MacAudioTimelineController.formattedRate(controller.playbackRate))
                .font(.caption.monospacedDigit().weight(.medium))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.secondary.opacity(0.14), in: Capsule())
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(language.localized(en: "Playback speed", zh: "播放倍速", ja: "再生速度"))
        .accessibilityIdentifier("leafspan.mac.audioTimeline.rate")
    }

    private var markersButton: some View {
        let markers = controller.selectedMarkers
        let currentPageCount = controller.markers(
            forPage: currentPageIndex,
            pageID: currentPageID,
            pageIDs: pageIDs
        ).filter { $0.recordingID == controller.selectedRecording?.id }.count
        return Button {
            showingMarkersPopover.toggle()
        } label: {
            HStack(spacing: 3) {
                Image(systemName: currentPageCount > 0 ? "bookmark.fill" : "bookmark")
                    .font(.caption)
                    .foregroundStyle(currentPageCount > 0 ? Color.accentColor : Color.primary)
                Text("\(markers.count)")
                    .font(.caption.monospacedDigit())
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                (currentPageCount > 0 ? Color.accentColor : Color.secondary)
                    .opacity(markers.isEmpty ? 0.08 : 0.15),
                in: Capsule()
            )
        }
        .buttonStyle(.plain)
        .disabled(markers.isEmpty)
        .help(language.localized(en: "Timeline markers", zh: "时间轴书签", ja: "タイムラインマーカー"))
        .accessibilityIdentifier("leafspan.mac.audioTimeline.markers")
        .popover(isPresented: $showingMarkersPopover, arrowEdge: .bottom) {
            markersPopoverContent(markers)
        }
    }

    private func markersPopoverContent(_ markers: [LeafspanAudioTimelineMarker]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(language.localized(en: "Timeline Markers", zh: "时间轴书签", ja: "タイムラインマーカー"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(markers) { marker in
                        let resolvedPage = MacAudioTimelineController.resolvedPageIndex(
                            for: marker,
                            pageIDs: pageIDs,
                            pageCount: pageCount
                        )
                        let isCurrentPage = resolvedPage == currentPageIndex
                        Button {
                            controller.jumpToMarker(
                                marker,
                                pageIDs: pageIDs,
                                pageCount: pageCount,
                                language: language,
                                onNavigatePage: onJumpToPage
                            )
                            showingMarkersPopover = false
                        } label: {
                            HStack(spacing: 8) {
                                Text(LeafspanAudioTimelineFormatting.formatTimestamp(marker.timestampSeconds))
                                    .font(.caption.monospacedDigit().weight(.medium))
                                    .foregroundStyle(Color.accentColor)
                                Text(
                                    marker.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                        ? language.localized(
                                            en: "Page \(resolvedPage + 1)",
                                            zh: "第 \(resolvedPage + 1) 页",
                                            ja: "\(resolvedPage + 1) ページ"
                                        )
                                        : marker.label
                                )
                                .font(.caption)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                Spacer(minLength: 6)
                                Text("p.\(resolvedPage + 1)")
                                    .font(.caption2.monospacedDigit())
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(
                                        (isCurrentPage ? Color.accentColor : Color.secondary).opacity(0.15),
                                        in: Capsule()
                                    )
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxHeight: 220)
        }
        .padding(10)
        .frame(width: 280)
    }

    private func statusRow(
        icon: String,
        tint: Color,
        text: String,
        actionTitle: String,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .foregroundStyle(tint)
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer()
            if controller.isDownloadingUbiquitousItem {
                ProgressView()
                    .controlSize(.mini)
            }
            Button(actionTitle, action: action)
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(controller.isDownloadingUbiquitousItem)
        }
    }
}

struct LeafnoteCanvasStatusBanners: View {
    @ObservedObject var audioTimeline: MacAudioTimelineController
    var pageIDs: [String] = []
    let pageCount: Int
    let currentPageIndex: Int
    let saveError: String?
    let onJumpToPage: (Int) -> Void
    let onDismissSaveError: () -> Void
    @Environment(\.notesLanguage) private var language

    var body: some View {
        VStack(spacing: 0) {
            MacAudioTimelineBarView(
                controller: audioTimeline,
                pageIDs: pageIDs,
                pageCount: pageCount,
                currentPageIndex: currentPageIndex,
                onJumpToPage: onJumpToPage
            )
            if let saveError {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text("\(language.text("Failed to save whiteboard")): \(saveError)")
                        .font(.caption)
                        .lineLimit(2)
                    Spacer()
                    Button(language.text("Dismiss"), action: onDismissSaveError)
                        .buttonStyle(.borderless)
                        .font(.caption.weight(.medium))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(Color.orange.opacity(0.12))
                Divider()
            }
        }
    }
}
