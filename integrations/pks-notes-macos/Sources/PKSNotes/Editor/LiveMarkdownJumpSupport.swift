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
    static func nsDesign(_ design: Font.Design) -> NSFontDescriptor.SystemDesign {
        switch design {
        case .serif: .serif
        case .rounded: .rounded
        case .monospaced: .monospaced
        default: .default
        }
    }

    static func nsWeight(_ weight: Font.Weight) -> NSFont.Weight {
        switch weight {
        case .regular: .regular
        case .medium: .medium
        case .semibold: .semibold
        case .bold: .bold
        default: .semibold
        }
    }

    static func makeLiveTheme(_ theme: NotesTheme, fontSize: CGFloat, lineSpacing: CGFloat) -> LeafspanLiveMarkdownTheme {
        let ink = NSColor(theme.ink)
        let link = NSColor(theme.linkColor)
        let markerColor = NSColor(theme.listMarkerColor)
        let typo = theme.typography
        let headingNSWeight: NSFont.Weight = nsWeight(typo.headingWeight)
        return LeafspanLiveMarkdownTheme(
            bodyFontSize: fontSize,
            lineSpacing: lineSpacing,
            paragraphSpacing: max(4, max(lineSpacing * 0.65, (fontSize * CGFloat(typo.paragraphSpacing) * 0.35).rounded())),
            useSerifFont: typo.design == .serif,
            inkColor: ink,
            mutedInkColor: ink.withAlphaComponent(0.60),
            syntaxRevealColor: ink.withAlphaComponent(0.38),
            accentColor: link,
            linkColor: link,
            codeBackgroundColor: NSColor(theme.codeBackground),
            codeTextColor: ink,
            highlightBackgroundColor: NSColor.systemYellow.withAlphaComponent(0.28),
            bodyDesign: nsDesign(typo.design),
            headingDesign: nsDesign(theme.headingDesign),
            bodyFontName: theme.bodyFontName,
            headingFontName: theme.headingFontName,
            codeFontName: theme.codeFontName,
            headingLetterSpacing: CGFloat(theme.headingLetterSpacing),
            bodyLetterSpacing: CGFloat(theme.bodyLetterSpacing),
            inlineCodeColor: NSColor(theme.inlineCodeColor),
            inlineCodeBorderColor: theme.inlineCodeBorder.map(NSColor.init),
            horizontalRuleColor: NSColor(theme.horizontalRuleColor),
            inlineCodeScale: CGFloat(theme.inlineCodeScale),
            codeBlockScale: CGFloat(theme.codeBlockScale),
            codePadding: theme.typography.codePadding,
            codeCorner: theme.typography.codeCorner,
            headingUseSerifFont: theme.headingDesign == .serif,
            heading1Scale: min(1.94, max(1.45, CGFloat(typo.heading1) * 0.86)),
            heading2Scale: min(1.58, max(1.24, CGFloat(typo.heading2) * 0.96)),
            heading3Scale: min(1.32, max(1.10, CGFloat(typo.heading3))),
            heading4Scale: CGFloat(theme.heading4Scale),
            heading5Scale: CGFloat(theme.heading5Scale),
            heading6Scale: CGFloat(theme.heading6Scale),
            headingWeight: headingNSWeight,
            heading1Weight: nsWeight(theme.heading1Weight),
            heading2Weight: nsWeight(theme.heading2Weight),
            heading3Weight: nsWeight(theme.heading3Weight),
            headingColor: NSColor(theme.headingColor),
            headingRuleColor: NSColor(theme.headingRuleColor),
            headingSpacingBeforeH1: max(12, fontSize * CGFloat(typo.headingSpacing) * 0.62),
            headingSpacingBeforeH2: max(10, fontSize * CGFloat(typo.headingSpacing) * 0.50),
            headingSpacingAfter: max(5, fontSize * CGFloat(typo.paragraphSpacing) * 0.28),
            heading1Alignment: theme.heading1Alignment,
            heading1RuleStyle: theme.heading1RuleStyle,
            heading2RuleStyle: theme.heading2RuleStyle,
            blockquoteBackgroundColor: NSColor(theme.blockquoteBackground),
            blockquoteBorderColor: NSColor(theme.blockquoteBorderColor),
            blockquoteTextColor: ink.withAlphaComponent(theme.quoteTextOpacity),
            blockquoteRuleWidth: max(1.5, theme.quoteRuleWidth),
            blockquoteCornerRadius: theme.quoteCornerRadius,
            blockquoteItalic: theme.quoteItalic,
            blockquoteInset: theme.typography.quoteInset,
            listSpacing: CGFloat(theme.typography.listSpacing),
            listMarkerColor: markerColor,
            linkUnderlinePolicy: theme.linkUnderlinePolicy,
            calmInternalLinks: !theme.linkUnderlinePolicy.showsInternalUnderline
        )
    }

    static func baseTypingAttributes(
        theme: NotesTheme,
        fontSize: CGFloat,
        lineSpacing: CGFloat
    ) -> [NSAttributedString.Key: Any] {
        let fallbackFont = LiveMarkdownFontCache.font(
            size: fontSize,
            design: nsDesign(theme.typography.design),
            weight: .regular,
            italic: false,
            fontName: theme.bodyFontName
        )
        let baseParagraph = NSMutableParagraphStyle()
        baseParagraph.lineSpacing = lineSpacing
        baseParagraph.paragraphSpacing = max(4, max(lineSpacing * 0.65, (fontSize * CGFloat(theme.typography.paragraphSpacing) * 0.35).rounded()))
        var attributes: [NSAttributedString.Key: Any] = [
            .font: fallbackFont,
            .foregroundColor: NSColor(theme.ink),
            .paragraphStyle: baseParagraph,
            .strikethroughStyle: 0,
            .underlineStyle: 0
        ]
        if theme.bodyLetterSpacing != 0 {
            attributes[.kern] = CGFloat(theme.bodyLetterSpacing) * fontSize
        }
        return attributes
    }

    static func applyTypingAttributes(
        to textView: LiveMarkdownNSTextView,
        storage: NSTextStorage,
        savedSelection: NSRange,
        theme: NotesTheme,
        fontSize: CGFloat,
        lineSpacing: CGFloat
    ) {
        var resolvedTyping = baseTypingAttributes(theme: theme, fontSize: fontSize, lineSpacing: lineSpacing)
        if storage.length > 0 {
            let ns = storage.string as NSString
            let clampedLoc = min(max(0, savedSelection.location), ns.length)
            let prevChar = clampedLoc > 0 ? ns.character(at: clampedLoc - 1) : 0
            let isAtLineStart = clampedLoc == 0 || prevChar == 10 || prevChar == 13
            if !isAtLineStart {
                let sampleIndex = clampedLoc - 1
                let attrs = storage.attributes(at: sampleIndex, effectiveRange: nil)
                if let sampledFont = attrs[.font] as? NSFont, sampledFont.pointSize >= 1.0 { resolvedTyping[.font] = sampledFont }
                if let sampledColor = attrs[.foregroundColor] as? NSColor, sampledColor != .clear { resolvedTyping[.foregroundColor] = sampledColor }
                if let sampledParagraph = attrs[.paragraphStyle] as? NSParagraphStyle,
                   sampledParagraph.maximumLineHeight == 0 || sampledParagraph.maximumLineHeight >= 1.0 {
                    resolvedTyping[.paragraphStyle] = sampledParagraph
                }
                if let sampledKern = attrs[.kern] {
                    resolvedTyping[.kern] = sampledKern
                }
            }
        }
        textView.typingAttributes = resolvedTyping
    }
}
