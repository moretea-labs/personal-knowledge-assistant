import LeafspanShared
import SwiftUI
import UIKit

struct IPadMarkdownEditorSurface: View {
    let url: URL
    @Binding var draft: String
    @Binding var selectionBox: Any?
    @Binding var scrollToHeadingID: Int?
    @Binding var scrollToRange: NSRange?
    @Binding var findSession: IPadMarkdownFindSession
    @Binding var isFocusMode: Bool
    let forceClassicSource: Bool
    let headings: [LeafspanMarkdownHeading]
    let undoBridge: IPadMarkdownEditorUndoBridge
    @ObservedObject var liveVoiceEngine: LeafspanVoiceCaptureEngine
    let canUndo: Bool
    let canRedo: Bool
    let onUndo: () -> Void
    let onRedo: () -> Void
    let onStepFindMatch: (Int) -> Void
    let onReplaceCurrentFindMatch: () -> Void
    let onReplaceAllFindMatches: () -> Void
    let onCommitProgrammaticEdit: (String, String) -> Void
    let onInsertSnippet: (String) -> Void
    let onInsertSketch: (LeafspanHandwrittenStarterTemplate) -> Void
    let onInsertExistingAsset: (LeafspanDocument, Bool) -> Void
    let onOpenTags: () -> Void
    let onOpenLink: (URL) -> Bool
    let onDropCitation: ([String]) -> Bool
    let onDisappearCleanup: () -> Void

    @EnvironmentObject private var appearance: IPadAppearanceStore
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var foundation: IPadWorkspaceFoundationState
    @EnvironmentObject private var appLock: IPadAppLockController
    @State private var isKeyboardVisible = false
    @State private var showsAssetPicker = false
    @State private var isCitationDropTargeted = false

    var body: some View {
        let findMatches = findSession.matches(in: draft)
        return VStack(spacing: 0) {
            if findSession.isPresented {
                IPadEditorFindBar(
                    query: $findSession.query,
                    replacement: $findSession.replacement,
                    caseSensitive: $findSession.caseSensitive,
                    wholeWord: $findSession.wholeWord,
                    useRegex: $findSession.useRegex,
                    showsReplace: $findSession.showsReplaceRow,
                    matchCount: findMatches.count,
                    currentIndex: findSession.matchIndex,
                    regexError: findSession.regexError,
                    theme: appearance.theme,
                    focusTrigger: findSession.focusSequence,
                    onPrevious: { onStepFindMatch(-1) },
                    onNext: { onStepFindMatch(1) },
                    onReplaceCurrent: onReplaceCurrentFindMatch,
                    onReplaceAll: onReplaceAllFindMatches,
                    onDismiss: { findSession.dismiss() }
                )
            }
            ZStack(alignment: .bottom) {
                markdownTextEditorView
                    .font(appearance.bodyFont())
                    .foregroundStyle(appearance.theme.ink)
                    .lineSpacing(appearance.readingScale.lineSpacing - 1)
                    .scrollContentBackground(.hidden)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(appearance.theme.canvas)
                    .accessibilityLabel(String(localized: "Markdown Editor"))

                VStack(spacing: 8) {
                    if case .error(let voiceError) = liveVoiceEngine.state, !voiceError.isEmpty {
                        Text(voiceError)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.red)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Capsule(style: .continuous).fill(appearance.theme.surface))
                            .overlay(Capsule(style: .continuous).strokeBorder(Color.red.opacity(0.3), lineWidth: 0.75))
                    }
                    if liveVoiceEngine.isListeningOrPaused {
                        IPadLiveVoiceStreamingBar(
                            engine: liveVoiceEngine,
                            theme: appearance.theme,
                            onTogglePause: { liveVoiceEngine.togglePause(currentText: draft) { draft = $0 } },
                            onDone: { liveVoiceEngine.stopRecording() }
                        )
                    }
                    if !isFocusMode {
                        editorQuickInsertBar
                    }
                }
                .padding(.bottom, 16)
                .padding(.horizontal, 16)

                if isFocusMode {
                    focusModeExitOverlay
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            isKeyboardVisible = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            isKeyboardVisible = false
        }
        .onDisappear {
            isKeyboardVisible = false
            onDisappearCleanup()
        }
        .overlay {
            if isCitationDropTargeted {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(appearance.theme.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: String.self) { items, _ in
            onDropCitation(items)
        } isTargeted: { targeted in
            isCitationDropTargeted = targeted
        }
        .onChange(of: appLock.isLocked) { _, isLocked in
            if isLocked {
                showsAssetPicker = false
            }
        }
        .onChange(of: appLock.contentProtectedNotePaths) { _, protectedPaths in
            if IPadLockedNotePrivacyPolicy.isProtectedURL(url, protectedPaths: protectedPaths) {
                showsAssetPicker = false
            }
        }
        .onChange(of: workspace.root?.standardizedFileURL) { _, _ in
            showsAssetPicker = false
        }
        .sheet(isPresented: $showsAssetPicker) {
            IPadMarkdownAssetPickerSheet(
                documents: IPadLockedNotePrivacyPolicy.eligibleInsertableAssets(
                    from: workspace.flattenedOpenableDocuments,
                    protectedPaths: appLock.contentProtectedNotePaths
                ),
                onSelect: { chosen, openInSplit in
                    onInsertExistingAsset(chosen, openInSplit)
                }
            )
            .presentationDetents([.medium, .large])
        }
    }

    private var markdownTextEditorView: some View {
        IPadAdaptiveMarkdownTextEditor(
            text: $draft,
            selectionBox: $selectionBox,
            appearance: appearance,
            onOpenTags: onOpenTags,
            onOpenLink: onOpenLink,
            forceClassicSource: forceClassicSource,
            workspaceRoot: workspace.root,
            currentNoteURL: url,
            wikiLinkCandidates: workspace.wikiLinkCandidates,
            headings: headings,
            scrollToHeadingID: $scrollToHeadingID,
            scrollToRange: $scrollToRange,
            undoBridge: undoBridge,
            onCommitProgrammaticEdit: onCommitProgrammaticEdit,
            isFocusMode: isFocusMode,
            onOpenLeafnote: { IPadMarkdownLinkResolver.openLeafnote($0, pageIndex: $1, workspace: workspace, foundation: foundation) },
            onSplitLeafnote: { IPadMarkdownLinkResolver.splitLeafnote($0, pageIndex: $1, foundation: foundation, appLock: appLock) },
            onCreateInteractiveCanvas: { onInsertSketch(.flowchart) }
        )
    }

    private var editorQuickInsertBar: some View {
        IPadMarkdownQuickInsertBar(
            theme: appearance.theme,
            canUndo: canUndo,
            canRedo: canRedo,
            onUndo: onUndo,
            onRedo: onRedo,
            onInsertSnippet: onInsertSnippet,
            onInsertSketch: onInsertSketch,
            onShowAssetPicker: {
                guard !appLock.isLocked, !appLock.isNoteContentProtected(url) else { return }
                showsAssetPicker = true
            },
            onDismissKeyboard: isKeyboardVisible ? {
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            } : nil
        )
    }

    private var focusModeExitOverlay: some View {
        VStack {
            HStack {
                Spacer()
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        isFocusMode = false
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.down.right.and.arrow.up.left")
                            .font(.system(size: 11, weight: .semibold))
                        Text(String(localized: "Exit Focus Mode"))
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(appearance.theme.ink.opacity(0.85))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(appearance.theme.surface.opacity(0.92)))
                    .overlay(Capsule().strokeBorder(appearance.theme.hairline, lineWidth: 0.75))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("leafspan.markdown.focus.exit")
            }
            .padding(.top, 12)
            .padding(.trailing, 16)
            Spacer()
        }
        .transition(.opacity)
    }
}
