import LeafspanShared
import SwiftUI
import UIKit

enum IPadQuickCaptureTagDraftHelper {
    /// Splits a raw tag draft supporting `#tag`, commas (English/Chinese), semicolons, and whitespace,
    /// returning trimmed non-empty tags deduplicated case-insensitively while preserving order.
    static func parseDraft(_ raw: String) -> [String] {
        let separators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",，;；"))
        var seenLower: Set<String> = []
        var result: [String] = []
        for token in raw.components(separatedBy: separators) {
            let cleaned = token
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { continue }
            let lower = cleaned.lowercased()
            if seenLower.insert(lower).inserted {
                result.append(cleaned)
            }
        }
        return result
    }

    static func canonicalTag(_ tag: String, suggestedTags: [String]) -> String {
        if let match = suggestedTags.first(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) {
            return match
        }
        return tag
    }

    static func contains(_ tag: String, in selected: Set<String>) -> Bool {
        selected.contains { $0.caseInsensitiveCompare(tag) == .orderedSame }
    }

    static func toggle(_ tag: String, in selected: inout Set<String>, suggestedTags: [String]) {
        if let existing = selected.first(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) {
            selected.remove(existing)
        } else {
            selected.insert(canonicalTag(tag, suggestedTags: suggestedTags))
        }
    }

    static func insertDraft(_ raw: String, into selected: inout Set<String>, suggestedTags: [String]) {
        for parsed in parseDraft(raw) {
            let canonical = canonicalTag(parsed, suggestedTags: suggestedTags)
            if let existing = selected.first(where: { $0.caseInsensitiveCompare(canonical) == .orderedSame }) {
                selected.remove(existing)
            }
            selected.insert(canonical)
        }
    }

    private static let fencedCodeRegex = try? NSRegularExpression(
        pattern: #"(?s)(```[^\n]*\n.*?```|~~~[^\n]*\n.*?~~~)"#,
        options: []
    )
    private static let inlineCodeRegex = try? NSRegularExpression(
        pattern: #"`[^`\n]+`"#,
        options: []
    )
    private static let urlRegex = try? NSRegularExpression(
        pattern: #"\b(?:https?|file|mailto):[^\s)\]）>]+"#,
        options: [.caseInsensitive]
    )
    private static let inlineTagRegex = try? NSRegularExpression(
        pattern: #"(?:^|[\s,，;；。.!！?？(（\[【])#([\p{L}][\p{L}\p{N}_/-]{0,39})"#,
        options: [.anchorsMatchLines]
    )

    /// Extracts inline `#tag` tokens from Quick Capture body text while ignoring
    /// fenced/inline code, URL fragments, Markdown headings, and pure numeric tokens.
    static func extractInlineTags(from body: String) -> [String] {
        guard !body.isEmpty, body.contains("#") else { return [] }
        var scrubbed = body
        for regex in [fencedCodeRegex, inlineCodeRegex, urlRegex] {
            guard let regex else { continue }
            let range = NSRange(scrubbed.startIndex..., in: scrubbed)
            scrubbed = regex.stringByReplacingMatches(in: scrubbed, options: [], range: range, withTemplate: " ")
        }
        guard let regex = inlineTagRegex else { return [] }
        let nsRange = NSRange(scrubbed.startIndex..., in: scrubbed)
        var seenLower: Set<String> = []
        var result: [String] = []
        regex.enumerateMatches(in: scrubbed, options: [], range: nsRange) { match, _, _ in
            guard let match, match.numberOfRanges > 1,
                  let tagRange = Range(match.range(at: 1), in: scrubbed) else { return }
            let cleaned = String(scrubbed[tagRange]).trimmingCharacters(in: CharacterSet(charactersIn: "-_/"))
            guard !cleaned.isEmpty else { return }
            let lower = cleaned.lowercased()
            if seenLower.insert(lower).inserted {
                result.append(cleaned)
            }
        }
        return result
    }

    static func mergedTags(
        selected: Set<String>,
        pendingDraft: String,
        bodyText: String = "",
        suggestedTags: [String]
    ) -> [String] {
        var combined = selected
        insertDraft(pendingDraft, into: &combined, suggestedTags: suggestedTags)
        for inlineTag in extractInlineTags(from: bodyText) {
            let canonical = canonicalTag(inlineTag, suggestedTags: suggestedTags)
            if let existing = combined.first(where: { $0.caseInsensitiveCompare(canonical) == .orderedSame }) {
                combined.remove(existing)
            }
            combined.insert(canonical)
        }
        var seenLower: Set<String> = []
        var result: [String] = []
        for tag in combined.sorted(by: { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }) {
            let canonical = canonicalTag(tag, suggestedTags: suggestedTags)
            if seenLower.insert(canonical.lowercased()).inserted {
                result.append(canonical)
            }
        }
        return result
    }

    static func displayTags(selected: Set<String>, suggestedTags: [String]) -> [String] {
        var seenLower: Set<String> = []
        var ordered: [String] = []
        for tag in selected.sorted(by: { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }) {
            let canonical = canonicalTag(tag, suggestedTags: suggestedTags)
            if seenLower.insert(canonical.lowercased()).inserted {
                ordered.append(canonical)
            }
        }
        for tag in suggestedTags {
            if seenLower.insert(tag.lowercased()).inserted {
                ordered.append(tag)
            }
        }
        return ordered
    }
}

struct IPadQuickCaptureSheet: View {
    let suggestedTags: [String]
    var initialVoiceMode: Bool = false
    let onCapture: (_ text: String, _ title: String, _ tags: [String], _ openAfterSave: Bool, _ source: String?) -> Void

    @EnvironmentObject private var appearance: IPadAppearanceStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var voiceEngine = IPadVoiceCaptureEngine()

    @State private var titleText = ""
    @State private var bodyText = ""
    @State private var selectedTags: Set<String> = []
    @State private var customTagDraft = ""
    @State private var showsTagPicker = false
    @State private var usedVoice = false
    @State private var isSaving = false
    @State private var voiceStartTask: Task<Void, Never>?
    @FocusState private var bodyFocused: Bool

    private var allDisplayTags: [String] {
        IPadQuickCaptureTagDraftHelper.displayTags(
            selected: selectedTags,
            suggestedTags: suggestedTags
        )
    }

    private var canSave: Bool {
        !isSaving && !bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                TextField(String(localized: "Title (optional)"), text: $titleText)
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(appearance.theme.surface))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(appearance.theme.hairline, lineWidth: 0.75))

                if showsTagPicker {
                    tagStrip
                }

                editorArea

                if case .error(let msg) = voiceEngine.state {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                if voiceEngine.isListeningOrPaused {
                    voiceRecordingBanner
                }

                thumbActionBar
            }
            .padding(16)
            .background(appearance.theme.canvas)
            .navigationTitle(String(localized: "Quick Note"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Cancel")) {
                        voiceStartTask?.cancel()
                        voiceStartTask = nil
                        voiceEngine.stopRecording()
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onAppear {
            if initialVoiceMode {
                bodyFocused = false
                usedVoice = true
                voiceStartTask?.cancel()
                voiceStartTask = Task {
                    await voiceEngine.startRecording(existingText: bodyText) { updated in
                        bodyText = updated
                    }
                }
            } else {
                bodyFocused = true
            }
        }
        .onDisappear {
            voiceStartTask?.cancel()
            voiceStartTask = nil
            voiceEngine.stopRecording()
        }
    }

    private func addCustomTag() {
        let parsed = IPadQuickCaptureTagDraftHelper.parseDraft(customTagDraft)
        guard !parsed.isEmpty else { return }
        IPadQuickCaptureTagDraftHelper.insertDraft(
            customTagDraft,
            into: &selectedTags,
            suggestedTags: suggestedTags
        )
        customTagDraft = ""
    }

    private var tagStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField(String(localized: "New tag…"), text: $customTagDraft)
                    .font(.caption)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit(addCustomTag)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(appearance.theme.surface))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(appearance.theme.hairline, lineWidth: 0.75))
                    .accessibilityIdentifier("leafspan.quickCapture.newTagInput")

                Button(String(localized: "Add"), action: addCustomTag)
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(IPadQuickCaptureTagDraftHelper.parseDraft(customTagDraft).isEmpty)
                    .accessibilityIdentifier("leafspan.quickCapture.addTagButton")
            }

            if !allDisplayTags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(allDisplayTags, id: \.self) { tag in
                            let active = IPadQuickCaptureTagDraftHelper.contains(tag, in: selectedTags)
                            Button {
                                IPadQuickCaptureTagDraftHelper.toggle(
                                    tag,
                                    in: &selectedTags,
                                    suggestedTags: suggestedTags
                                )
                            } label: {
                                Text("#\(tag)")
                                    .font(.caption.weight(active ? .semibold : .medium))
                                    .foregroundStyle(active ? Color.white : appearance.theme.secondaryInk)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Capsule(style: .continuous).fill(active ? appearance.theme.accent : appearance.theme.surface))
                                    .overlay(Capsule(style: .continuous).strokeBorder(active ? Color.clear : appearance.theme.hairline, lineWidth: 0.75))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private var editorArea: some View {
        ZStack(alignment: .topLeading) {
            TextEditor(text: $bodyText)
                .font(.body)
                .focused($bodyFocused)
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(appearance.theme.surface))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(appearance.theme.hairline, lineWidth: 0.75))

            if bodyText.isEmpty {
                Text(voiceEngine.isRecording ? String(localized: "Listening… speak naturally") : String(localized: "Capture a quick thought, quote, or link…"))
                    .font(.body)
                    .foregroundStyle(appearance.theme.mutedInk)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 16)
                    .allowsHitTesting(false)
            }
        }
        .frame(minHeight: 140)
    }

    private var voiceRecordingBanner: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(voiceEngine.isRecording ? Color.red : Color.orange)
                .frame(width: 8, height: 8)
            Text(voiceEngine.isRecording ? String(localized: "Recording") : String(localized: "Paused"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(appearance.theme.ink)
            if voiceEngine.isRecording {
                HStack(spacing: 3) {
                    ForEach(0..<10, id: \.self) { idx in
                        let scale = max(0.25, min(1.0, voiceEngine.audioLevel * CGFloat(1.1 - Double(idx % 3) * 0.2)))
                        Capsule()
                            .fill(appearance.theme.accent)
                            .frame(width: 3, height: 14 * scale)
                    }
                }
            }
            Spacer()
            Button(voiceEngine.isRecording ? String(localized: "Pause") : String(localized: "Resume")) {
                usedVoice = true
                voiceEngine.togglePause(currentText: bodyText) { updated in
                    bodyText = updated
                }
            }
            .font(.caption.weight(.semibold))

            Button(String(localized: "Stop")) {
                voiceEngine.stopRecording()
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(appearance.theme.secondaryInk)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(appearance.theme.selectionFill))
    }

    private var thumbActionBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
            Button {
                usedVoice = true
                if voiceEngine.isPaused {
                    voiceEngine.togglePause(currentText: bodyText) { updated in
                        bodyText = updated
                    }
                } else {
                    voiceEngine.toggleRecording(existingText: bodyText) { updated in
                        bodyText = updated
                    }
                }
            } label: {
                Image(systemName: voiceEngine.isRecording ? "stop.circle.fill" : (voiceEngine.isPaused ? "play.circle.fill" : "mic.fill"))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(voiceEngine.isRecording ? Color.red : (voiceEngine.isPaused ? Color.orange : appearance.theme.ink))
                    .frame(width: 44, height: 42)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(appearance.theme.surface))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(appearance.theme.hairline, lineWidth: 0.75))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Voice Capture"))

            Button {
                showsTagPicker.toggle()
            } label: {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: (selectedTags.isEmpty && !showsTagPicker) ? "number" : "number.circle.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle((selectedTags.isEmpty && !showsTagPicker) ? appearance.theme.ink : appearance.theme.accent)
                        .frame(width: 44, height: 42)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(appearance.theme.surface))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder((selectedTags.isEmpty && !showsTagPicker) ? appearance.theme.hairline : appearance.theme.accent.opacity(0.45), lineWidth: 0.75))

                    if !selectedTags.isEmpty {
                        Text("\(selectedTags.count)")
                            .font(.system(size: 9, weight: .bold).monospacedDigit())
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(appearance.theme.accent))
                            .offset(x: 4, y: -4)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Tags"))
            .accessibilityIdentifier("leafspan.quickCapture.tagsToggle")

            Button {
                saveAndDismiss(openAfterSave: false)
            } label: {
                Text(String(localized: "Save"))
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 42)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(canSave ? appearance.theme.accent : appearance.theme.mutedInk.opacity(0.3)))
                    .foregroundStyle(Color.white)
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(!canSave)

            Button {
                saveAndDismiss(openAfterSave: true)
            } label: {
                Text(String(localized: "Open"))
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 14)
                    .frame(height: 42)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(appearance.theme.surface))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(appearance.theme.hairline, lineWidth: 0.75))
                    .foregroundStyle(canSave ? appearance.theme.ink : appearance.theme.mutedInk)
            }
            .buttonStyle(.plain)
            .disabled(!canSave)
            }
        }
    }

    private func saveAndDismiss(openAfterSave: Bool) {
        guard IPadVoiceCaptureSubmissionGate.beginSubmission(
            isSubmitting: &isSaving,
            text: bodyText
        ) else { return }
        voiceStartTask?.cancel()
        voiceStartTask = nil
        voiceEngine.stopRecording()
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let finalTags = IPadQuickCaptureTagDraftHelper.mergedTags(
            selected: selectedTags,
            pendingDraft: customTagDraft,
            bodyText: bodyText,
            suggestedTags: suggestedTags
        )
        onCapture(
            bodyText,
            titleText,
            finalTags,
            openAfterSave,
            usedVoice ? "voice" : "quick-capture"
        )
        dismiss()
    }
}


struct IPadLibraryQuickCaptureFAB: View {
    @EnvironmentObject private var appearance: IPadAppearanceStore

    let onQuickNote: () -> Void
    let onVoiceNote: () -> Void
    var onHoldVoiceCaptured: ((String) -> Void)? = nil
    let onNewLongNote: () -> Void
    let onNewHandwritten: () -> Void

    @StateObject private var holdVoiceEngine = IPadVoiceCaptureEngine()
    @State private var isPressingMic = false
    @State private var holdGate = IPadHoldVoiceCaptureGate()
    @State private var holdArmTask: Task<Void, Never>?
    @State private var holdStartTask: Task<Void, Never>?
    @State private var holdFinishTask: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .trailing, spacing: 10) {
            if holdGate.isRecording {
                holdRecordingHUD
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            HStack(spacing: 10) {
                voiceMicButton
                    .accessibilityLabel(String(localized: "Voice Note"))
                    .accessibilityIdentifier("leafspan.library.voiceCaptureFAB")

            Button(action: onQuickNote) {
                HStack(spacing: 6) {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 14, weight: .semibold))
                    Text(String(localized: "Quick Note"))
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(Color.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(
                    Capsule(style: .continuous)
                        .fill(appearance.theme.accent)
                        .shadow(color: appearance.theme.accent.opacity(0.32), radius: 10, y: 4)
                )
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button(action: onVoiceNote) {
                    Label(String(localized: "Voice Note"), systemImage: "mic.fill")
                }
                Button(action: onQuickNote) {
                    Label(String(localized: "Quick Note"), systemImage: "bolt.fill")
                }
                Divider()
                Button(action: onNewLongNote) {
                    Label(String(localized: "New Long Note"), systemImage: "doc.badge.plus")
                }
                Button(action: onNewHandwritten) {
                    Label(String(localized: "New Handwritten Note"), systemImage: "pencil.and.scribble")
                }
            }
            .accessibilityIdentifier("leafspan.library.quickCaptureFAB")
            }
        }
        .padding(.trailing, 16)
        .padding(.bottom, 16)
        .animation(.easeOut(duration: 0.16), value: holdGate.isRecording)
        .onDisappear {
            isPressingMic = false
            holdArmTask?.cancel()
            holdArmTask = nil
            holdStartTask?.cancel()
            holdStartTask = nil
            holdFinishTask?.cancel()
            holdFinishTask = nil
            holdGate.reset()
            holdVoiceEngine.stopRecording()
        }
    }

    private var voiceMicButton: some View {
        Image(systemName: holdGate.isRecording ? (holdGate.isCancelling ? "xmark" : "waveform") : "mic.fill")
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(holdGate.isRecording ? Color.white : appearance.theme.accent)
            .frame(width: holdGate.isRecording ? 52 : 44, height: holdGate.isRecording ? 52 : 44)
            .background(
                Circle()
                    .fill(holdGate.isRecording ? (holdGate.isCancelling ? Color.red : appearance.theme.accent) : appearance.theme.surface)
                    .shadow(color: Color.black.opacity(holdGate.isRecording ? 0.22 : 0.12), radius: holdGate.isRecording ? 12 : 8, y: 3)
            )
            .overlay(
                Circle()
                    .strokeBorder(holdGate.isRecording ? Color.white.opacity(0.35) : appearance.theme.hairline, lineWidth: 0.75)
            )
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if !isPressingMic {
                            guard holdGate.canArmPress else { return }
                            isPressingMic = true
                            holdArmTask?.cancel()
                            holdArmTask = Task { @MainActor in
                                try? await Task.sleep(for: .milliseconds(220))
                                guard !Task.isCancelled, isPressingMic else { return }
                                startHoldVoiceCapture()
                            }
                        }
                        if holdGate.isRecording {
                            let shouldCancel = value.translation.height < -60
                            if holdGate.updateCancelling(shouldCancel) {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            }
                        }
                    }
                    .onEnded { _ in
                        guard isPressingMic else { return }
                        let wasHold = holdGate.isRecording
                        let cancelled = holdGate.isCancelling
                        isPressingMic = false
                        holdArmTask?.cancel()
                        holdArmTask = nil
                        if wasHold {
                            finishHoldVoiceCapture(cancelled: cancelled)
                        } else if holdGate.canArmPress {
                            onVoiceNote()
                        }
                    }
            )
    }

    private var holdRecordingHUD: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle()
                    .fill(holdGate.isCancelling ? Color.orange : Color.red)
                    .frame(width: 8, height: 8)
                Text(
                    holdGate.isCancelling
                        ? String(localized: "Release to cancel")
                        : String(localized: "Release to save · Slide up to cancel")
                )
                .font(.caption.weight(.semibold))
                .foregroundStyle(holdGate.isCancelling ? Color.red : appearance.theme.ink)
                Spacer(minLength: 8)
                if holdVoiceEngine.isRecording && !holdGate.isCancelling {
                    HStack(spacing: 2.5) {
                        ForEach(0..<8, id: \.self) { idx in
                            let scale = max(0.25, min(1.0, holdVoiceEngine.audioLevel * CGFloat(1.1 - Double(idx % 3) * 0.2)))
                            Capsule()
                                .fill(appearance.theme.accent)
                                .frame(width: 3, height: 12 * scale)
                        }
                    }
                }
            }
            Text(
                holdGate.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? String(localized: "Listening… speak now")
                    : holdGate.transcript
            )
            .font(.subheadline)
            .foregroundStyle(holdGate.transcript.isEmpty ? appearance.theme.mutedInk : appearance.theme.ink)
            .lineLimit(3)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: 290, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(appearance.theme.surface)
                .shadow(color: Color.black.opacity(0.16), radius: 14, y: 4)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(holdGate.isCancelling ? Color.red.opacity(0.45) : appearance.theme.hairline, lineWidth: 0.75)
        )
    }

    @MainActor
    private func startHoldVoiceCapture() {
        guard holdGate.beginHold() else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        holdStartTask?.cancel()
        holdStartTask = Task { @MainActor in
            await holdVoiceEngine.startRecording(existingText: "") { updated in
                holdGate.transcript = updated
            }
        }
    }

    @MainActor
    private func finishHoldVoiceCapture(cancelled: Bool) {
        switch holdGate.beginFinish(cancelled: cancelled) {
        case .none:
            return
        case .cancelled:
            holdStartTask?.cancel()
            holdStartTask = nil
            holdVoiceEngine.stopRecording()
            return
        case .finalize:
            holdStartTask?.cancel()
            holdStartTask = nil
            holdFinishTask?.cancel()
            holdFinishTask = Task { @MainActor in
                await holdVoiceEngine.finishRecording(gracePeriodMs: 320)
                guard !Task.isCancelled else { return }
                let captured = holdGate.completeFinish()
                holdFinishTask = nil
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                if let onHoldVoiceCaptured {
                    onHoldVoiceCaptured(captured)
                } else if !captured.isEmpty {
                    onVoiceNote()
                }
            }
        }
    }
}
