import AppKit
import LeafspanShared
import SwiftUI

struct LiveMarkdownJumpRequest: Equatable {
    let utf16Offset: Int
    var length: Int = 0
    var claimFocus: Bool = true
    var noteURL: URL? = nil
    var documentIdentity: String? = nil
    let sequence: UInt64

    func matchesTarget(noteURL currentNoteURL: URL?, documentIdentity currentDocumentIdentity: String) -> Bool {
        if let targetIdentity = documentIdentity, !targetIdentity.isEmpty {
            return targetIdentity == currentDocumentIdentity
        }
        if let targetURL = noteURL {
            return targetURL.standardizedFileURL == currentNoteURL?.standardizedFileURL
        }
        return true
    }

    func shouldPreserveAcrossIdentityChange(noteURL currentNoteURL: URL?, documentIdentity currentDocumentIdentity: String) -> Bool {
        if let targetIdentity = documentIdentity, !targetIdentity.isEmpty {
            return targetIdentity == currentDocumentIdentity
        }
        if let targetURL = noteURL {
            return targetURL.standardizedFileURL == currentNoteURL?.standardizedFileURL
        }
        return false
    }
}

struct SearchMatchJumpModifier: ViewModifier {
    @ObservedObject var model: NotesModel
    let isLivePreviewEngine: Bool
    let showingMindMap: Bool
    @FocusState.Binding var editorFocused: Bool
    @Binding var liveEditorJumpRequest: LiveMarkdownJumpRequest?
    @Binding var pendingMarkdownReveal: MarkdownEditorRevealRequest?
    let applyPendingReveal: () -> Void

    func body(content: Content) -> some View {
        content.onChange(of: model.matchJumpSequence) { _, _ in
            guard let hit = model.activeMatch,
                  let selected = model.selected,
                  model.externalBody == nil,
                  !model.loadingNote,
                  !showingMindMap else { return }
            let stdSelected = selected.standardizedFileURL
            guard hit.localFileURL?.standardizedFileURL == stdSelected else { return }
            let effectiveMode = isLivePreviewEngine ? .edit : DocumentReadingModeStore.effectiveMode(for: stdSelected.path)
            guard effectiveMode == .edit || effectiveMode == .split else { return }
            guard let matchRange = MarkdownSearchMatchLocator.matchRange(
                in: model.draft,
                headingPath: hit.headingPath,
                snippet: hit.snippet,
                query: model.matchedQuery
            ) else { return }
            editorFocused = true
            liveEditorJumpRequest = LiveMarkdownJumpRequest(
                utf16Offset: matchRange.location,
                length: matchRange.length,
                claimFocus: true,
                noteURL: stdSelected,
                documentIdentity: model.documentIdentity,
                sequence: (liveEditorJumpRequest?.sequence ?? 0) &+ 1
            )
        }
    }
}

struct LiveMarkdownSegmentFocus: Equatable {
    let stableID: String
    let localOffset: Int
    var length: Int = 0
    var claimFocus: Bool = true
    let sequence: UInt64
}

@MainActor
final class LiveMarkdownScrollJumpGuard {
    private(set) var generation: UInt64 = 0
    private(set) var activeDocumentIdentity: String = ""

    func updateDocumentIdentity(_ identity: String) {
        if activeDocumentIdentity != identity {
            activeDocumentIdentity = identity
            generation &+= 1
        }
    }

    func issueToken(for identity: String) -> UInt64 {
        updateDocumentIdentity(identity)
        generation &+= 1
        return generation
    }

    func invalidate() {
        generation &+= 1
    }

    func isValid(token: UInt64, documentIdentity: String) -> Bool {
        token == generation && activeDocumentIdentity == documentIdentity
    }
}

enum LiveMarkdownCoordinatorSupport {
    static func makeLiveTheme(_ theme: NotesTheme, fontSize: CGFloat, lineSpacing: CGFloat) -> LeafspanLiveMarkdownTheme {
        let ink = NSColor(theme.ink)
        let link = NSColor(theme.linkColor)
        return LeafspanLiveMarkdownTheme(
            bodyFontSize: fontSize,
            lineSpacing: lineSpacing,
            useSerifFont: theme.typography.design == .serif,
            inkColor: ink,
            mutedInkColor: ink.withAlphaComponent(0.58),
            syntaxRevealColor: ink.withAlphaComponent(0.38),
            accentColor: link,
            linkColor: link,
            codeBackgroundColor: NSColor(theme.codeBackground),
            codeTextColor: ink,
            highlightBackgroundColor: NSColor.systemYellow.withAlphaComponent(0.28)
        )
    }

    static func applyTypingAttributes(
        to textView: LiveMarkdownNSTextView,
        storage: NSTextStorage,
        savedSelection: NSRange,
        theme: NotesTheme,
        fontSize: CGFloat,
        lineSpacing: CGFloat
    ) {
        let fallbackFont: NSFont
        if theme.typography.design == .serif,
           let descriptor = NSFont.systemFont(ofSize: fontSize).fontDescriptor.withDesign(.serif),
           let serifFont = NSFont(descriptor: descriptor, size: fontSize) {
            fallbackFont = serifFont
        } else {
            fallbackFont = NSFont.systemFont(ofSize: fontSize)
        }
        let baseParagraph = NSMutableParagraphStyle()
        baseParagraph.lineSpacing = lineSpacing
        baseParagraph.paragraphSpacing = max(4, lineSpacing * 0.65)
        var resolvedTyping: [NSAttributedString.Key: Any] = [
            .font: fallbackFont,
            .foregroundColor: NSColor(theme.ink),
            .paragraphStyle: baseParagraph
        ]
        if storage.length > 0 {
            let sampleIndex = savedSelection.location > 0 ? min(savedSelection.location - 1, storage.length - 1) : 0
            let attrs = storage.attributes(at: sampleIndex, effectiveRange: nil)
            if let sampledFont = attrs[.font] as? NSFont, sampledFont.pointSize >= 1.0 { resolvedTyping[.font] = sampledFont }
            if let sampledColor = attrs[.foregroundColor] as? NSColor, sampledColor != .clear { resolvedTyping[.foregroundColor] = sampledColor }
            if let sampledParagraph = attrs[.paragraphStyle] as? NSParagraphStyle,
               sampledParagraph.maximumLineHeight == 0 || sampledParagraph.maximumLineHeight >= 1.0 {
                resolvedTyping[.paragraphStyle] = sampledParagraph
            }
        }
        textView.typingAttributes = resolvedTyping
    }
}
