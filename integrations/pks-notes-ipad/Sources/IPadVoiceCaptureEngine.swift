import LeafspanShared
import SwiftUI

typealias IPadVoiceCaptureEngine = LeafspanVoiceCaptureEngine

/// Reusable toolbar dictation summary button & popover for Markdown documents and PDFs on iPad/iPhone.
struct IPadDictationSummaryButton: View {
    let theme: IPadActiveTheme
    var compact: Bool = true
    var sourceTitle: String? = nil
    var pageNumber: Int? = nil
    let onInsertSummary: (String) -> Void

    @State private var isPresented = false
    @State private var transcript = ""
    @StateObject private var engine = LeafspanVoiceCaptureEngine()

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            Image(systemName: engine.isRecording ? "mic.fill" : "mic.badge.plus")
                .font(.system(size: compact ? 14 : 15, weight: .medium))
                .foregroundStyle(engine.isRecording ? Color.red : theme.ink)
                .frame(width: compact ? 32 : 34, height: compact ? 32 : 34)
                .background {
                    if compact {
                        Circle().fill(theme.surface)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "Dictate Summary"))
        .popover(isPresented: $isPresented) {
            dictationPopover
        }
    }

    private var dictationPopover: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Circle()
                    .fill(engine.isRecording ? Color.red : theme.accent)
                    .frame(width: 8, height: 8)
                Text(pageNumber.map { String(format: String(localized: "Dictate Summary (p.%d)"), $0) } ?? String(localized: "Dictate Summary"))
                    .font(.headline)
                    .foregroundStyle(theme.ink)
                Spacer()
                Button {
                    engine.toggleRecording(existingText: transcript) { updated in
                        transcript = updated
                    }
                } label: {
                    Label(
                        engine.isRecording ? String(localized: "Stop") : String(localized: "Record"),
                        systemImage: engine.isRecording ? "stop.circle.fill" : "mic.circle.fill"
                    )
                    .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(engine.isRecording ? .red : theme.accent)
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
                .frame(minWidth: 280, minHeight: 110, maxHeight: 170)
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

            HStack {
                Button(String(localized: "Clear")) {
                    engine.stopRecording()
                    transcript = ""
                }
                .disabled(transcript.isEmpty && !engine.isRecording)

                Spacer()

                Button(String(localized: "Insert Summary")) {
                    engine.stopRecording()
                    let formatted = LeafspanVoiceCaptureFormatting.formatDictationSummary(
                        transcript,
                        sourceTitle: sourceTitle,
                        pageNumber: pageNumber
                    )
                    if !formatted.isEmpty {
                        onInsertSummary(formatted)
                    }
                    transcript = ""
                    isPresented = false
                }
                .buttonStyle(.borderedProminent)
                .tint(theme.accent)
                .disabled(transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(16)
        .frame(minWidth: 320)
        .background(theme.canvas)
        .task {
            if !engine.isRecording && transcript.isEmpty {
                await engine.startRecording(existingText: transcript) { updated in
                    transcript = updated
                }
            }
        }
        .onDisappear {
            if engine.isRecording {
                engine.stopRecording()
            }
        }
    }
}

