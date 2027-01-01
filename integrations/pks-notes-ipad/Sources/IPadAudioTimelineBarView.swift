import LeafspanShared
import SwiftUI

struct IPadAudioTimelineBar: View {
    @ObservedObject var controller: IPadAudioTimelineController
    var pageIDs: [String] = []
    let currentPageIndex: Int
    let theme: IPadActiveTheme
    let onJumpToPage: (Int) -> Void
    let onDismiss: () -> Void

    @State private var isExpanded = false
    @State private var pendingDeleteRecording: LeafspanAudioRecordingEntry?
    @State private var renamingRecording: LeafspanAudioRecordingEntry?
    @State private var renameRecordingDraft = ""
    @State private var editingMarker: LeafspanAudioTimelineMarker?
    @State private var editMarkerLabelDraft = ""

    private var currentPageID: String? {
        pageIDs.indices.contains(currentPageIndex) ? pageIDs[currentPageIndex] : nil
    }

    var body: some View {
        IPadFloatingGlassPill(cornerRadius: 18) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Button {
                        controller.toggleRecording(currentPageIndex: currentPageIndex, currentPageID: currentPageID)
                    } label: {
                        Image(systemName: controller.isRecording ? "stop.circle.fill" : "record.circle")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(controller.isRecording ? Color.red : theme.ink)
                            .frame(width: 34, height: 34)
                    }
                    .buttonStyle(.plain)
                    .disabled(controller.manifestBlockedByCloudPlaceholder && !controller.isRecording)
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
                            controller.addMarker(pageIndex: currentPageIndex, pageID: currentPageID)
                        } label: {
                            Label(String(localized: "Mark"), systemImage: "bookmark.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(theme.accent)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(theme.selectionFill))
                        }
                        .buttonStyle(.plain)
                        .disabled(controller.manifestBlockedByCloudPlaceholder)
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
                                    Button {
                                        renameRecordingDraft = rec.title
                                        renamingRecording = rec
                                    } label: {
                                        Image(systemName: "pencil")
                                            .font(.caption)
                                            .foregroundStyle(theme.secondaryInk)
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(controller.manifestBlockedByCloudPlaceholder)
                                    .accessibilityLabel(String(localized: "Rename Recording"))
                                    .accessibilityIdentifier("leafspan.handwritten.audio.rename.\(rec.id)")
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
                                    let resolvedPage = marker.resolvedPageIndex(
                                        in: pageIDs,
                                        pageCount: pageIDs.isEmpty ? nil : pageIDs.count
                                    )
                                    let isCurrentPage = resolvedPage == currentPageIndex
                                    HStack(spacing: 6) {
                                        Button {
                                            onJumpToPage(resolvedPage)
                                            controller.startOrResumePlayback(at: marker.timestampSeconds)
                                        } label: {
                                            HStack(spacing: 8) {
                                                Text(LeafspanAudioTimelineFormatting.formatTimestamp(marker.timestampSeconds))
                                                    .font(.caption2.monospacedDigit().weight(.semibold))
                                                    .foregroundStyle(theme.accent)
                                                Text(marker.label.isEmpty ? String.localizedStringWithFormat(String(localized: "Page %d"), resolvedPage + 1) : marker.label)
                                                    .font(.caption)
                                                    .foregroundStyle(theme.ink)
                                                    .lineLimit(1)
                                                Spacer(minLength: 4)
                                                Text(String.localizedStringWithFormat(String(localized: "p.%d"), resolvedPage + 1))
                                                    .font(.caption2.monospacedDigit())
                                                    .foregroundStyle(isCurrentPage ? theme.accent : theme.secondaryInk)
                                            }
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)

                                        Button {
                                            editMarkerLabelDraft = marker.label
                                            editingMarker = marker
                                        } label: {
                                            Image(systemName: "pencil")
                                                .font(.caption2)
                                                .foregroundStyle(theme.secondaryInk)
                                        }
                                        .buttonStyle(.plain)
                                        .disabled(controller.manifestBlockedByCloudPlaceholder)
                                        .accessibilityLabel(String(localized: "Edit Marker"))
                                        .accessibilityIdentifier("leafspan.handwritten.audio.marker.edit.\(marker.id)")

                                        Button(role: .destructive) {
                                            controller.deleteMarker(id: marker.id)
                                        } label: {
                                            Image(systemName: "xmark.circle")
                                                .font(.caption2)
                                                .foregroundStyle(theme.secondaryInk)
                                        }
                                        .buttonStyle(.plain)
                                        .disabled(controller.manifestBlockedByCloudPlaceholder)
                                        .accessibilityLabel(String(localized: "Delete Marker"))
                                        .accessibilityIdentifier("leafspan.handwritten.audio.marker.delete.\(marker.id)")
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .background(
                                        RoundedRectangle(cornerRadius: 8)
                                            .fill(isCurrentPage ? theme.selectionFill : theme.surface)
                                    )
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
        .alert(
            String(localized: "Rename Recording"),
            isPresented: Binding(
                get: { renamingRecording != nil },
                set: { if !$0 { renamingRecording = nil } }
            )
        ) {
            TextField(String(localized: "Recording Name"), text: $renameRecordingDraft)
            Button(String(localized: "Save")) {
                if let rec = renamingRecording {
                    controller.renameRecording(id: rec.id, to: renameRecordingDraft)
                }
                renamingRecording = nil
            }
            Button(String(localized: "Cancel"), role: .cancel) {
                renamingRecording = nil
            }
        }
        .alert(
            String(localized: "Edit Marker"),
            isPresented: Binding(
                get: { editingMarker != nil },
                set: { if !$0 { editingMarker = nil } }
            )
        ) {
            TextField(String(localized: "Marker Label"), text: $editMarkerLabelDraft)
            Button(String(localized: "Save")) {
                if let marker = editingMarker {
                    controller.updateMarkerLabel(id: marker.id, to: editMarkerLabelDraft)
                }
                editingMarker = nil
            }
            Button(String(localized: "Cancel"), role: .cancel) {
                editingMarker = nil
            }
        }
    }
}
