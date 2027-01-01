import LeafspanShared
import SwiftUI

typealias IPadVoiceCaptureEngine = LeafspanVoiceCaptureEngine

enum IPadVoiceCaptureSubmissionGate {
    static func beginSubmission(
        isSubmitting: inout Bool,
        text: String
    ) -> Bool {
        guard !isSubmitting else { return false }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }
        isSubmitting = true
        return true
    }
}

struct IPadHoldVoiceCaptureGate: Equatable {
    private(set) var isRecording = false
    private(set) var isCancelling = false
    private(set) var isFinalizing = false
    private(set) var suppressTapOnRelease = false
    var transcript = ""

    var canArmPress: Bool {
        !isRecording && !isFinalizing
    }

    enum ReleaseAction: Equatable {
        case none
        case openVoiceNote
        case finish(cancelled: Bool)
    }

    mutating func beginHold() -> Bool {
        guard !isRecording, !isFinalizing else { return false }
        isRecording = true
        isCancelling = false
        suppressTapOnRelease = false
        transcript = ""
        return true
    }

    mutating func updateCancelling(_ cancelling: Bool) -> Bool {
        guard isRecording, isCancelling != cancelling else { return false }
        isCancelling = cancelling
        return true
    }

    enum FinishAction: Equatable {
        case none
        case cancelled
        case finalize
    }

    mutating func beginFinish(cancelled: Bool) -> FinishAction {
        guard isRecording else { return .none }
        isRecording = false
        isCancelling = false
        suppressTapOnRelease = false
        if cancelled {
            transcript = ""
            isFinalizing = false
            return .cancelled
        }
        isFinalizing = true
        return .finalize
    }

    mutating func completeFinish() -> String {
        let captured = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        transcript = ""
        isFinalizing = false
        suppressTapOnRelease = false
        return captured
    }

    /// Aborts an active hold or grace-period finalization when the speech/audio engine errors,
    /// suppressing the quick-tap fallback if the user is still pressing the button.
    mutating func handleEngineError() -> Bool {
        guard isRecording || isFinalizing else { return false }
        suppressTapOnRelease = isRecording
        isRecording = false
        isCancelling = false
        isFinalizing = false
        transcript = ""
        return true
    }

    mutating func handlePressRelease() -> ReleaseAction {
        if isRecording {
            let cancelled = isCancelling
            suppressTapOnRelease = false
            return .finish(cancelled: cancelled)
        }
        if suppressTapOnRelease {
            suppressTapOnRelease = false
            return .none
        }
        return canArmPress ? .openVoiceNote : .none
    }

    mutating func reset() {
        isRecording = false
        isCancelling = false
        isFinalizing = false
        suppressTapOnRelease = false
        transcript = ""
    }
}

enum IPadPDFDictationPresentationKind: Equatable {
    case sheet
    case popover
}

enum IPadPDFDictationPresentationPolicy {
    static func presentationKind(isCompact: Bool) -> IPadPDFDictationPresentationKind {
        isCompact ? .sheet : .popover
    }
}

/// Reusable toolbar dictation summary button & adaptive sheet/popover for PDFs on iPad/iPhone.
struct IPadDictationSummaryButton: View {
    let theme: IPadActiveTheme
    var compact: Bool = true
    var isCompactLayout: Bool = false
    var sourceTitle: String? = nil
    var pageNumber: Int? = nil
    @Binding var isPresented: Bool
    var onPrimaryInteraction: (() -> Void)? = nil
    var onDismiss: (() -> Void)? = nil
    let onInsertSummary: (String) -> Void

    var body: some View {
        Button {
            onPrimaryInteraction?()
            isPresented.toggle()
        } label: {
            Image(systemName: "mic.badge.plus")
                .font(.system(size: compact ? 14 : 15, weight: .medium))
                .foregroundStyle(isPresented ? theme.accent : theme.ink)
                .frame(width: compact ? 38 : 34, height: compact ? 38 : 34)
                .frame(
                    minWidth: LeafspanDesignMetrics.minimumInteractiveTarget,
                    minHeight: LeafspanDesignMetrics.minimumInteractiveTarget
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "Dictate Summary"))
        .accessibilityIdentifier("leafspan.pdf.dictate")
        .popover(
            isPresented: Binding(
                get: {
                    IPadPDFDictationPresentationPolicy.presentationKind(isCompact: isCompactLayout) == .popover
                        && isPresented
                },
                set: { isPresented = $0 }
            )
        ) {
            IPadPDFDictationSheet(
                theme: theme,
                sourceTitle: sourceTitle,
                pageNumber: pageNumber,
                onInsertSummary: onInsertSummary
            )
        }
        .onChange(of: isPresented) { oldValue, newValue in
            if oldValue, !newValue,
               IPadPDFDictationPresentationPolicy.presentationKind(isCompact: isCompactLayout) == .popover {
                onDismiss?()
            }
        }
    }
}

struct IPadPDFDictationSheet: View {
    let theme: IPadActiveTheme
    var sourceTitle: String? = nil
    var pageNumber: Int? = nil
    let onInsertSummary: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var transcript = ""
    @State private var isSubmitting = false
    @StateObject private var engine = LeafspanVoiceCaptureEngine()

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(engine.isRecording ? Color.red : (engine.isPaused ? Color.orange : theme.accent))
                        .frame(width: 8, height: 8)
                    Text(
                        pageNumber.map { String(format: String(localized: "Dictate Summary (p.%d)"), $0) }
                            ?? String(localized: "Dictate Summary")
                    )
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.ink)
                    Spacer()
                    Button {
                        engine.togglePause(currentText: transcript) { updated in
                            transcript = updated
                        }
                    } label: {
                        Label(
                            engine.isRecording
                                ? String(localized: "Pause")
                                : (engine.isPaused ? String(localized: "Resume") : String(localized: "Record")),
                            systemImage: engine.isRecording
                                ? "pause.circle.fill"
                                : (engine.isPaused ? "play.circle.fill" : "mic.circle.fill")
                        )
                        .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(engine.isRecording ? .red : (engine.isPaused ? .orange : theme.accent))
                    .disabled(isSubmitting)
                    .accessibilityIdentifier("leafspan.pdf.dictate.record")
                }

                if case .error(let message) = engine.state, !message.isEmpty {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                TextEditor(text: $transcript)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .frame(minHeight: 110, maxHeight: 190)
                    .background(theme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(alignment: .topLeading) {
                        if transcript.isEmpty {
                            Text(String(localized: "Speak your summary or study takeaway…"))
                                .font(.subheadline)
                                .foregroundStyle(theme.mutedInk)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 14)
                                .allowsHitTesting(false)
                        }
                    }
                    .accessibilityIdentifier("leafspan.pdf.dictate.transcript")

                HStack {
                    Button(String(localized: "Clear")) {
                        engine.stopRecording()
                        transcript = ""
                    }
                    .frame(
                        minWidth: LeafspanDesignMetrics.minimumInteractiveTarget,
                        minHeight: LeafspanDesignMetrics.minimumInteractiveTarget
                    )
                    .contentShape(Rectangle())
                    .disabled(isSubmitting || (transcript.isEmpty && !engine.isRecording))
                    .accessibilityIdentifier("leafspan.pdf.dictate.clear")

                    Spacer()

                    Button(String(localized: "Insert Summary")) {
                        guard IPadVoiceCaptureSubmissionGate.beginSubmission(
                            isSubmitting: &isSubmitting,
                            text: transcript
                        ) else { return }
                        engine.stopRecording()
                        let formatted = LeafspanVoiceCaptureFormatting.formatDictationSummary(
                            transcript,
                            sourceTitle: sourceTitle,
                            pageNumber: pageNumber,
                            language: LeafspanStudyLanguage.resolve()
                        )
                        if !formatted.isEmpty {
                            onInsertSummary(formatted)
                        }
                        transcript = ""
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(theme.accent)
                    .disabled(isSubmitting || transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("leafspan.pdf.dictate.insert")
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(theme.canvas)
            .navigationTitle(String(localized: "Dictate Summary"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Cancel")) {
                        engine.stopRecording()
                        transcript = ""
                        dismiss()
                    }
                    .accessibilityIdentifier("leafspan.pdf.dictate.cancel")
                }
            }
        }
        .adaptivePopoverFrame(width: 340, height: 320)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .task {
            if !engine.isRecording && transcript.isEmpty {
                await engine.startRecording(existingText: transcript) { updated in
                    transcript = updated
                }
            }
        }
        .onDisappear {
            if engine.isListeningOrPaused || engine.state == .requestingPermission {
                engine.stopRecording()
            }
        }
    }
}


struct IPadLiveVoiceToolbarButton: View {
    @ObservedObject var engine: LeafspanVoiceCaptureEngine
    let theme: IPadActiveTheme
    let compact: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            Image(systemName: engine.isRecording ? "waveform.circle.fill" : (engine.isPaused ? "pause.circle.fill" : "mic.fill"))
                .font(.system(size: compact ? 14 : 15, weight: .medium))
                .foregroundStyle(engine.isRecording ? Color.red : (engine.isPaused ? Color.orange : theme.ink))
                .frame(width: compact ? 32 : 34, height: compact ? 32 : 34)
                .background {
                    if compact { Circle().fill(theme.surface) }
                }
                .frame(
                    minWidth: LeafspanDesignMetrics.minimumInteractiveTarget,
                    minHeight: LeafspanDesignMetrics.minimumInteractiveTarget
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "Voice Capture"))
        .accessibilityIdentifier("leafspan.markdown.voiceDictate")
    }
}

struct IPadLiveVoiceStreamingBar: View {
    @ObservedObject var engine: LeafspanVoiceCaptureEngine
    let theme: IPadActiveTheme
    let onTogglePause: () -> Void
    let onDone: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(engine.isRecording ? Color.red : Color.orange)
                .frame(width: 8, height: 8)
            Text(engine.isRecording ? String(localized: "Recording") : String(localized: "Paused"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(theme.ink)
            if engine.isRecording {
                HStack(spacing: 2.5) {
                    ForEach(0..<8, id: \.self) { idx in
                        let scale = max(0.25, min(1.0, engine.audioLevel * CGFloat(1.1 - Double(idx % 3) * 0.2)))
                        Capsule()
                            .fill(theme.accent)
                            .frame(width: 2.5, height: 12 * scale)
                    }
                }
            }
            Spacer(minLength: 4)
            Button(engine.isRecording ? String(localized: "Pause") : String(localized: "Resume"), action: onTogglePause)
                .font(.caption.weight(.semibold))
                .foregroundStyle(theme.accent)
                .frame(
                    minWidth: LeafspanDesignMetrics.minimumInteractiveTarget,
                    minHeight: LeafspanDesignMetrics.minimumInteractiveTarget
                )
                .contentShape(Rectangle())
                .accessibilityIdentifier("leafspan.markdown.voicePause")
            Button(String(localized: "Done"), action: onDone)
                .font(.caption.weight(.semibold))
                .foregroundStyle(theme.secondaryInk)
                .frame(
                    minWidth: LeafspanDesignMetrics.minimumInteractiveTarget,
                    minHeight: LeafspanDesignMetrics.minimumInteractiveTarget
                )
                .contentShape(Rectangle())
                .accessibilityIdentifier("leafspan.markdown.voiceDone")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 2)
        .background(
            Capsule(style: .continuous)
                .fill(theme.surface)
                .shadow(color: Color.black.opacity(0.08), radius: 6, y: 2)
        )
        .overlay(Capsule(style: .continuous).strokeBorder(theme.hairline, lineWidth: 0.75))
    }
}
