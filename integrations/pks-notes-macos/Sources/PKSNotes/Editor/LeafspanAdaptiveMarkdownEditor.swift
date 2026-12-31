import AppKit
import LeafspanShared
import SwiftUI

struct LiveMarkdownTagCapsuleBar: View {
    let frontmatter: LeafspanLiveFrontmatterSummary
    let accentColor: Color
    let inkColor: Color
    let surfaceColor: Color
    let onTap: (() -> Void)?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Button {
                    onTap?()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "tag")
                            .font(.system(size: 10.5, weight: .semibold))
                        if frontmatter.tags.isEmpty {
                            Text("\(AppLanguage.current.text("Properties")) (\(frontmatter.propertyCount))")
                                .font(.system(size: 11, weight: .medium))
                        }
                    }
                    .foregroundStyle(accentColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(accentColor.opacity(0.12)))
                }
                .buttonStyle(.plain)
                .disabled(onTap == nil)
                .accessibilityLabel(AppLanguage.current.text("Properties"))

                ForEach(frontmatter.tags, id: \.self) { tag in
                    Button {
                        onTap?()
                    } label: {
                        Text("#\(tag)")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(inkColor.opacity(0.82))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(Capsule().fill(surfaceColor))
                    }
                    .buttonStyle(.plain)
                    .disabled(onTap == nil)
                }
            }
            .padding(.bottom, 8)
        }
    }
}

@MainActor
final class ClassicSourceFocusController {
    weak var textView: NSTextView?
    private(set) var lastHandledJumpSequence: UInt64 = 0
    private(set) var lastHandledFindSequence: UInt64 = 0
    private(set) var focusGeneration: UInt64 = 0
    private(set) var activeDocumentIdentity: String = ""
    private var selectionObserver: NSObjectProtocol?
    private var textObserver: NSObjectProtocol?
    private var lastHasMarkedText = false
    var onMarkedTextChanged: ((Bool) -> Void)?

    deinit {
        if let selectionObserver {
            NotificationCenter.default.removeObserver(selectionObserver)
        }
        if let textObserver {
            NotificationCenter.default.removeObserver(textObserver)
        }
    }

    private func removeObservers() {
        if let selectionObserver {
            NotificationCenter.default.removeObserver(selectionObserver)
            self.selectionObserver = nil
        }
        if let textObserver {
            NotificationCenter.default.removeObserver(textObserver)
            self.textObserver = nil
        }
    }

    func syncMarkedTextState(forceNotify: Bool = false) {
        let marked = textView?.hasMarkedText() ?? false
        if forceNotify || marked != lastHasMarkedText {
            lastHasMarkedText = marked
            onMarkedTextChanged?(marked)
        }
    }

    func attach(_ textView: NSTextView) {
        guard self.textView !== textView else {
            syncMarkedTextState()
            return
        }
        removeObservers()
        self.textView = textView
        syncMarkedTextState(forceNotify: true)
        selectionObserver = NotificationCenter.default.addObserver(
            forName: NSTextView.didChangeSelectionNotification,
            object: textView,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.syncMarkedTextState()
            }
        }
        textObserver = NotificationCenter.default.addObserver(
            forName: NSText.didChangeNotification,
            object: textView,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.syncMarkedTextState()
            }
        }
    }

    func updateDocumentIdentity(_ identity: String) {
        guard activeDocumentIdentity != identity else { return }
        activeDocumentIdentity = identity
        focusGeneration &+= 1
    }

    func invalidate() {
        focusGeneration &+= 1
        removeObservers()
        if lastHasMarkedText {
            lastHasMarkedText = false
            onMarkedTextChanged?(false)
        }
        textView = nil
    }

    nonisolated static func shouldApplyDeferredReclaim(
        scheduledGeneration: UInt64,
        currentGeneration: UInt64,
        scheduledSequence: UInt64,
        currentSequence: UInt64,
        scheduledDocumentIdentity: String,
        currentDocumentIdentity: String,
        isAttachedToWindow: Bool
    ) -> Bool {
        guard isAttachedToWindow else { return false }
        guard scheduledGeneration == currentGeneration else { return false }
        guard scheduledSequence == currentSequence else { return false }
        return scheduledDocumentIdentity == currentDocumentIdentity
    }

    nonisolated static func shouldApplyDeferredFind(
        scheduledGeneration: UInt64,
        currentGeneration: UInt64,
        scheduledDocumentIdentity: String,
        currentDocumentIdentity: String,
        isAttachedToWindow: Bool
    ) -> Bool {
        guard isAttachedToWindow else { return false }
        guard scheduledGeneration == currentGeneration else { return false }
        return scheduledDocumentIdentity == currentDocumentIdentity
    }

    func acknowledgeFindSequence(_ sequence: UInt64) {
        if sequence > lastHandledFindSequence {
            lastHandledFindSequence = sequence
        }
    }

    @discardableResult
    func applyFindRequestIfNeeded(
        sequence: UInt64,
        currentDocumentIdentity: String,
        fallbackTextView: NSTextView? = nil
    ) -> Bool {
        guard sequence != 0, sequence != lastHandledFindSequence else { return false }
        updateDocumentIdentity(currentDocumentIdentity)
        let target = textView ?? fallbackTextView
        guard let target, target.window != nil else { return false }
        lastHandledFindSequence = sequence
        focusGeneration &+= 1
        let scheduledGeneration = focusGeneration
        let scheduledIdentity = activeDocumentIdentity
        Task { @MainActor [weak self, weak target] in
            await Task.yield()
            guard let self, let target,
                  Self.shouldApplyDeferredFind(
                      scheduledGeneration: scheduledGeneration,
                      currentGeneration: self.focusGeneration,
                      scheduledDocumentIdentity: scheduledIdentity,
                      currentDocumentIdentity: self.activeDocumentIdentity,
                      isAttachedToWindow: target.window != nil
                  ) else { return }
            target.usesFindBar = true
            target.window?.makeFirstResponder(target)
            let action = NSMenuItem()
            action.tag = Int(NSTextFinder.Action.showFindInterface.rawValue)
            target.performFindPanelAction(action)
        }
        return true
    }

    @discardableResult
    func applyJumpRequestIfNeeded(
        _ req: LiveMarkdownJumpRequest?,
        currentNoteURL: URL?,
        currentDocumentIdentity: String
    ) -> Bool {
        updateDocumentIdentity(currentDocumentIdentity)
        guard let textView,
              textView.window != nil,
              let req,
              LiveMarkdownTextEditor.shouldApplyPlainTextJump(
                  req,
                  isPlainTextMode: true,
                  lastHandledSequence: lastHandledJumpSequence,
                  currentNoteURL: currentNoteURL,
                  currentDocumentIdentity: currentDocumentIdentity
              ) else {
            return false
        }
        lastHandledJumpSequence = req.sequence
        focusGeneration &+= 1
        let scheduledGeneration = focusGeneration
        let scheduledSequence = req.sequence
        let maxLen = (textView.string as NSString).length
        let safeLoc = min(max(0, req.utf16Offset), maxLen)
        let safeLen = min(max(0, req.length), maxLen - safeLoc)
        let clamped = NSRange(location: safeLoc, length: safeLen)
        if req.claimFocus {
            textView.window?.makeFirstResponder(textView)
        }
        textView.setSelectedRange(clamped)
        textView.scrollRangeToVisible(clamped)
        if clamped.length > 0 { textView.showFindIndicator(for: clamped) }
        if req.claimFocus {
            DispatchQueue.main.async { [weak self, weak textView] in
                guard let self, let textView,
                      Self.shouldApplyDeferredReclaim(
                          scheduledGeneration: scheduledGeneration,
                          currentGeneration: self.focusGeneration,
                          scheduledSequence: scheduledSequence,
                          currentSequence: self.lastHandledJumpSequence,
                          scheduledDocumentIdentity: currentDocumentIdentity,
                          currentDocumentIdentity: self.activeDocumentIdentity,
                          isAttachedToWindow: textView.window != nil
                      ),
                      textView.window?.firstResponder !== textView else { return }
                textView.window?.makeFirstResponder(textView)
                let currentLen = (textView.string as NSString).length
                let loc = min(clamped.location, currentLen)
                let len = min(clamped.length, currentLen - loc)
                let updatedRange = NSRange(location: loc, length: len)
                textView.setSelectedRange(updatedRange)
                textView.scrollRangeToVisible(updatedRange)
            }
        }
        return true
    }
}

struct ClassicSourceEmptyPlaceholderOverlay: View {
    let text: String
    let hasMarkedText: Bool
    let language: AppLanguage
    let bodySize: CGFloat
    let design: Font.Design
    var bodyFont: Font? = nil
    let ink: Color
    var leadingPadding: CGFloat = NotesGeometry.markdownLineFragmentPadding
    var topPadding: CGFloat = NotesGeometry.markdownSectionVerticalInset

    var body: some View {
        if let placeholder = LiveMarkdownNSTextView.emptyDocumentPlaceholder(
            for: text,
            hasMarkedText: hasMarkedText,
            showsPlaceholder: true,
            language: language
        ) {
            HStack(spacing: 0) {
                if placeholder.isHeadingStub {
                    Text("# ").hidden()
                }
                Text(placeholder.text)
            }
            .font(bodyFont ?? .system(size: bodySize, design: design))
            .foregroundColor(ink.opacity(0.36))
            .padding(.leading, leadingPadding)
            .padding(.top, topPadding)
            .allowsHitTesting(false)
        }
    }
}

struct LeafspanAdaptiveMarkdownEditor: View {
    @AppStorage(LeafspanMarkdownEditorEngineMode.userDefaultsKey)
    private var editorEngineModeRaw = LeafspanMarkdownEditorEngineMode.livePreview.rawValue
    @AppStorage(AppLanguage.defaultsKey)
    private var languageRaw = AppLanguage.system.rawValue

    @Binding var text: String
    @FocusState.Binding var editorFocused: Bool
    let theme: NotesTheme
    let fontAdjustment: CGFloat
    let lineAdjustment: CGFloat
    let onOpenTags: () -> Void
    let onOpenLink: (URL) -> Bool
    let onConfigureTextView: (NSTextView, NSScrollView) -> Void
    var workspaceRoot: URL? = nil
    var currentNoteURL: URL? = nil
    var documentIdentity: String = ""
    var layoutInsets: LiveMarkdownEditorLayoutInsets? = nil
    var jumpRequest: LiveMarkdownJumpRequest? = nil
    var findRequestSequence: UInt64 = 0
    var onFocusDidBegin: (() -> Void)? = nil

    @State private var classicFocusController = ClassicSourceFocusController()
    @State private var classicHasMarkedText = false

    private var bodySize: CGFloat { theme.typography.bodySize + fontAdjustment }
    private var lineSpacingValue: CGFloat { CGFloat(max(0.08, theme.typography.lineSpacing + lineAdjustment) * 9) }
    private var appLanguage: AppLanguage { AppLanguage.restored(languageRaw) }
    private var effectiveDocumentIdentity: String {
        documentIdentity.isEmpty ? (currentNoteURL?.standardizedFileURL.path ?? "") : documentIdentity
    }

    var body: some View {
        if LeafspanMarkdownEditorEngineMode.restored(from: editorEngineModeRaw) == .livePreview {
            LiveMarkdownTextEditor(
                text: $text,
                theme: theme,
                fontSize: bodySize,
                lineSpacing: lineSpacingValue,
                onOpenTags: onOpenTags,
                onOpenLink: onOpenLink,
                onConfigureTextView: onConfigureTextView,
                onResolveDroppedFileURLs: { LeafspanDropLinkFormatter.formatDroppedFileLinks($0, relativeTo: currentNoteURL, workspaceRoot: workspaceRoot) },
                workspaceRoot: workspaceRoot,
                currentNoteURL: currentNoteURL,
                documentIdentity: documentIdentity,
                layoutInsets: layoutInsets,
                jumpRequest: jumpRequest,
                findRequestSequence: findRequestSequence,
                onFocusDidBegin: onFocusDidBegin
            )
            .onAppear {
                classicFocusController.acknowledgeFindSequence(findRequestSequence)
            }
            .onChange(of: findRequestSequence) { _, seq in
                classicFocusController.acknowledgeFindSequence(seq)
            }
        } else {
            TextEditor(text: $text)
                .focused($editorFocused)
                .onChange(of: editorFocused) { _, focused in
                    if focused { onFocusDidBegin?() }
                }
                .font(theme.resolvedBodyFont(size: bodySize))
                .lineSpacing(lineSpacingValue)
                .foregroundColor(theme.ink)
                .tint(theme.linkColor)
                .scrollContentBackground(.hidden)
                .overlay(alignment: .topLeading) {
                    ClassicSourceEmptyPlaceholderOverlay(
                        text: text,
                        hasMarkedText: classicHasMarkedText,
                        language: appLanguage,
                        bodySize: bodySize,
                        design: theme.typography.design,
                        bodyFont: theme.resolvedBodyFont(size: bodySize),
                        ink: theme.ink
                    )
                    .padding(.leading, layoutInsets?.horizontalInset ?? 0)
                    .padding(.top, layoutInsets?.topInset ?? 0)
                }
                .background {
                    EditorTextViewProbe { textView, scrollView in
                        classicFocusController.onMarkedTextChanged = { hasMarked in
                            if classicHasMarkedText != hasMarked {
                                classicHasMarkedText = hasMarked
                            }
                        }
                        classicFocusController.attach(textView)
                        classicFocusController.updateDocumentIdentity(effectiveDocumentIdentity)
                        onConfigureTextView(textView, scrollView)
                        scrollView.hasHorizontalScroller = false
                        LeafspanScrollChrome.apply(to: scrollView)
                        if let insets = layoutInsets {
                            let sideInset = LiveMarkdownEditorLayoutInsets.horizontalContainerInset(
                                viewportWidth: scrollView.contentSize.width,
                                contentWidth: insets.contentWidth,
                                horizontalInset: insets.horizontalInset,
                                trailingMinimumInset: insets.trailingMinimumInset
                            )
                            textView.textContainerInset = NSSize(
                                width: sideInset,
                                height: max(NotesGeometry.markdownSectionVerticalInset, insets.topInset)
                            )
                        }
                        _ = classicFocusController.applyJumpRequestIfNeeded(
                            jumpRequest,
                            currentNoteURL: currentNoteURL,
                            currentDocumentIdentity: effectiveDocumentIdentity
                        )
                        _ = classicFocusController.applyFindRequestIfNeeded(
                            sequence: findRequestSequence,
                            currentDocumentIdentity: effectiveDocumentIdentity
                        )
                    }
                    .frame(width: 0, height: 0)
                }
                .onChange(of: jumpRequest) { _, req in
                    _ = classicFocusController.applyJumpRequestIfNeeded(
                        req,
                        currentNoteURL: currentNoteURL,
                        currentDocumentIdentity: effectiveDocumentIdentity
                    )
                }
                .onChange(of: findRequestSequence) { _, seq in
                    _ = classicFocusController.applyFindRequestIfNeeded(
                        sequence: seq,
                        currentDocumentIdentity: effectiveDocumentIdentity
                    )
                }
                .onChange(of: effectiveDocumentIdentity) { _, identity in
                    classicFocusController.updateDocumentIdentity(identity)
                    _ = classicFocusController.applyJumpRequestIfNeeded(
                        jumpRequest,
                        currentNoteURL: currentNoteURL,
                        currentDocumentIdentity: identity
                    )
                }
                .onDisappear {
                    classicFocusController.invalidate()
                }
        }
    }
}

struct WorkspaceSearchDebounceModifier: ViewModifier {
    let query: String
    @Binding var sidebarTab: SidebarTab
    let model: NotesModel

    func body(content: Content) -> some View {
        content.task(id: query) {
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                if !model.hits.isEmpty || model.searching || model.searchFailed { model.search() }
                return
            }
            if sidebarTab != .search { sidebarTab = .search }
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }
            model.search()
        }
    }
}
