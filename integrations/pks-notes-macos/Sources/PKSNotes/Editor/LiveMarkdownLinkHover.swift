import AppKit
import LeafspanShared
import SwiftUI

enum LiveMarkdownLinkStyleHelper {
    static func attributes(
        forURLString urlString: String,
        theme: LeafspanLiveMarkdownTheme
    ) -> [NSAttributedString.Key: Any] {
        let kind = LeafspanLinkKind.classify(urlString: urlString)
        var attrs: [NSAttributedString.Key: Any]
        switch kind {
        case .externalWeb:
            attrs = [.foregroundColor: theme.linkColor]
            switch theme.linkUnderlinePolicy {
            case .none, .hoverOnly:
                break
            case .subtle:
                attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
                attrs[.underlineColor] = theme.linkColor.withAlphaComponent(0.32)
            case .always:
                attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
                attrs[.underlineColor] = theme.linkColor.withAlphaComponent(0.72)
            }
        case .sameDocumentAnchor:
            attrs = [.foregroundColor: theme.accentColor.withAlphaComponent(0.88)]
            if theme.linkUnderlinePolicy.showsInternalUnderline {
                attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
                attrs[.underlineColor] = theme.accentColor.withAlphaComponent(0.24)
            }
        case .internalWorkspace:
            attrs = [.foregroundColor: theme.accentColor]
            if theme.linkUnderlinePolicy.showsInternalUnderline {
                attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
                attrs[.underlineColor] = theme.accentColor.withAlphaComponent(0.26)
            }
        }
        if let url = LeafspanWikiLinkCodec.linkURL(for: urlString) {
            attrs[.link] = url
        }
        return attrs
    }

    static func wikiLinkAttributes(
        forTarget target: String,
        theme: LeafspanLiveMarkdownTheme
    ) -> [NSAttributedString.Key: Any] {
        var attrs: [NSAttributedString.Key: Any] = [
            .foregroundColor: theme.accentColor
        ]
        if theme.linkUnderlinePolicy.showsInternalUnderline {
            attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
            attrs[.underlineColor] = theme.accentColor.withAlphaComponent(0.26)
        }
        if let url = LeafspanWikiLinkCodec.wikiLinkURL(for: target) {
            attrs[.link] = url
        }
        return attrs
    }
}

/// Shared click resolution authority for both `LiveMarkdownNSTextViewRepresentable`
/// and `LiveMarkdownInlineNSTextViewRepresentable` so wiki-links, same-document anchors,
/// and external URLs cannot drift across editor surfaces.
enum LiveMarkdownLinkClickHandler {
    static func resolvedURL(for link: Any) -> URL? {
        let rawURL: URL?
        if let url = link as? URL {
            rawURL = url
        } else if let rawString = link as? String {
            let trimmed = rawString.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            rawURL = LeafspanWikiLinkCodec.linkURL(for: trimmed) ?? URL(string: trimmed)
        } else {
            rawURL = nil
        }

        guard let url = rawURL else { return nil }
        if url.scheme == LeafspanWikiLinkCodec.scheme,
           let relativeURL = LeafspanWikiLinkCodec.relativeURL(fromWikiLink: url) {
            return relativeURL
        }
        return url
    }

    @discardableResult
    static func handle(link: Any, onOpenLink: ((URL) -> Bool)?) -> Bool {
        guard let handler = onOpenLink, let url = resolvedURL(for: link) else {
            return false
        }
        return handler(url)
    }
}

/// Manages hover cursor feedback and floating link classification tooltip for `LiveMarkdownNSTextView`.
final class LiveMarkdownLinkHoverController {
    private weak var pillView: NSVisualEffectView?
    private weak var trackingArea: NSTrackingArea?
    private var hoveredRange: NSRange?

    func installTrackingArea(on textView: NSTextView) {
        if let existing = trackingArea, textView.trackingAreas.contains(existing) {
            return
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.activeInKeyWindow, .inVisibleRect, .mouseEnteredAndExited, .mouseMoved],
            owner: textView,
            userInfo: nil
        )
        textView.addTrackingArea(area)
        trackingArea = area
    }

    func update(in textView: NSTextView, event: NSEvent, language: AppLanguage) {
        guard !textView.hasMarkedText(),
              let textStorage = textView.textStorage,
              let layoutManager = textView.layoutManager,
              let textContainer = textView.textContainer,
              textStorage.length > 0 else {
            hide()
            return
        }
        let viewPoint = textView.convert(event.locationInWindow, from: nil)
        let origin = textView.textContainerOrigin
        let containerPoint = NSPoint(x: viewPoint.x - origin.x, y: viewPoint.y - origin.y)
        let glyphIndex = layoutManager.glyphIndex(for: containerPoint, in: textContainer)
        guard glyphIndex < layoutManager.numberOfGlyphs else {
            hide()
            return
        }
        let charIndex = layoutManager.characterIndexForGlyph(at: glyphIndex)
        guard charIndex < textStorage.length else {
            hide()
            return
        }
        var effectiveRange = NSRange(location: 0, length: 0)
        guard let rawValue = textStorage.attribute(.link, at: charIndex, effectiveRange: &effectiveRange) else {
            hide()
            return
        }
        let glyphRange = layoutManager.glyphRange(forCharacterRange: effectiveRange, actualCharacterRange: nil)
        let bounding = layoutManager.boundingRect(forGlyphRange: glyphRange, in: textContainer)
        let linkRect = NSRect(
            x: origin.x + bounding.minX,
            y: origin.y + bounding.minY,
            width: bounding.width,
            height: bounding.height
        )
        guard linkRect.insetBy(dx: -2, dy: -1).contains(viewPoint) else {
            hide()
            return
        }

        let urlString: String
        let parsedURL: URL?
        if let url = rawValue as? URL {
            parsedURL = url
            urlString = url.absoluteString
        } else if let str = rawValue as? String {
            parsedURL = URL(string: str)
            urlString = str
        } else {
            hide()
            return
        }

        NSCursor.pointingHand.set()
        if hoveredRange == effectiveRange, pillView != nil {
            return
        }
        hoveredRange = effectiveRange
        showPill(
            in: textView,
            url: parsedURL,
            rawString: urlString,
            anchorRect: linkRect,
            language: language
        )
    }

    func hide(restoreCursor: Bool = true) {
        let hadHover = hoveredRange != nil || pillView != nil
        pillView?.removeFromSuperview()
        pillView = nil
        hoveredRange = nil
        if restoreCursor && hadHover {
            NSCursor.iBeam.set()
        }
    }

    static func presentation(
        url: URL?,
        rawString: String,
        language: AppLanguage
    ) -> (symbol: String, title: String, subtitle: String, tint: NSColor) {
        let kind = LeafspanLinkKind.classify(url: url, rawString: rawString)
        let lowerScheme = url?.scheme?.lowercased() ?? ""
        if lowerScheme == "mailto" || rawString.lowercased().hasPrefix("mailto:") {
            let label = language.localized(en: "Open in Mail", zh: "在邮件中打开", ja: "メールで開く")
            let rawAddress = rawString.replacingOccurrences(
                of: "(?i)^mailto:",
                with: "",
                options: .regularExpression
            )
            let stripped = rawAddress.components(separatedBy: "?").first ?? rawAddress
            let decoded = stripped.removingPercentEncoding ?? stripped
            let detail = decoded.count > 42 ? String(decoded.prefix(39)) + "…" : decoded
            return ("envelope", label, detail, .linkColor)
        }
        if kind == .externalWeb {
            let label = language.text("Open in browser")
            let host = url?.host.flatMap { $0.isEmpty ? nil : $0 } ?? rawString
            let detail = host.count > 42 ? String(host.prefix(39)) + "…" : host
            return ("arrow.up.right", label, detail, .linkColor)
        }
        if kind == .sameDocumentAnchor {
            let label = language.text("Jump within this document")
            let rawFragment = url?.fragment.map { "#\($0)" } ?? rawString
            let decodedFragment = rawFragment.removingPercentEncoding ?? rawFragment
            let detail = decodedFragment.count > 42 ? String(decodedFragment.prefix(39)) + "…" : decodedFragment
            return ("number", label, detail, .controlAccentColor)
        }
        let label = language.localized(en: "Open in Leafspan", zh: "在 Leafspan 中打开", ja: "Leafspan で開く")
        let decodedTarget: String = {
            if lowerScheme == LeafspanWikiLinkCodec.scheme,
               let url,
               let decoded = LeafspanWikiLinkCodec.decodeTarget(from: url) {
                if let fragment = decoded.fragment, !fragment.isEmpty {
                    let cleanFragment = fragment.removingPercentEncoding ?? fragment
                    return "\(decoded.target)#\(cleanFragment)"
                }
                return decoded.target
            }
            let baseName = url?.lastPathComponent.removingPercentEncoding
                ?? rawString.removingPercentEncoding
                ?? rawString
            if let fragment = url?.fragment, !fragment.isEmpty {
                let cleanFragment = fragment.removingPercentEncoding ?? fragment
                return "\(baseName)#\(cleanFragment)"
            }
            return baseName
        }()
        let detail = decodedTarget.count > 42 ? String(decodedTarget.prefix(39)) + "…" : decodedTarget
        return ("doc.text", label, detail, .controlAccentColor)
    }

    private func showPill(
        in textView: NSTextView,
        url: URL?,
        rawString: String,
        anchorRect: NSRect,
        language: AppLanguage
    ) {
        hide(restoreCursor: false)
        let info = Self.presentation(url: url, rawString: rawString, language: language)

        let pill = NSVisualEffectView()
        pill.material = .popover
        pill.blendingMode = .withinWindow
        pill.state = .active
        pill.wantsLayer = true
        pill.layer?.cornerRadius = 6
        pill.layer?.borderWidth = 0.5
        pill.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.55).cgColor

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 5
        stack.edgeInsets = NSEdgeInsets(top: 4, left: 7, bottom: 4, right: 8)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let icon = NSImageView()
        let symConfig = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
        icon.image = NSImage(systemSymbolName: info.symbol, accessibilityDescription: info.title)?
            .withSymbolConfiguration(symConfig)
        icon.contentTintColor = info.tint

        let titleLabel = NSTextField(labelWithString: info.title)
        titleLabel.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        titleLabel.textColor = .labelColor

        stack.addArrangedSubview(icon)
        stack.addArrangedSubview(titleLabel)

        if !info.subtitle.isEmpty {
            let dot = NSTextField(labelWithString: "·")
            dot.font = NSFont.systemFont(ofSize: 11, weight: .regular)
            dot.textColor = .tertiaryLabelColor
            let subLabel = NSTextField(labelWithString: info.subtitle)
            subLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .regular)
            subLabel.textColor = .secondaryLabelColor
            stack.addArrangedSubview(dot)
            stack.addArrangedSubview(subLabel)
        }

        pill.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: pill.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: pill.trailingAnchor),
            stack.topAnchor.constraint(equalTo: pill.topAnchor),
            stack.bottomAnchor.constraint(equalTo: pill.bottomAnchor)
        ])
        pill.layoutSubtreeIfNeeded()
        let pillSize = pill.fittingSize

        let visible = textView.enclosingScrollView?.documentVisibleRect ?? textView.bounds
        var x = anchorRect.minX
        if x + pillSize.width > visible.maxX - 8 {
            x = max(visible.minX + 8, visible.maxX - pillSize.width - 8)
        }
        var y = anchorRect.maxY + 4
        if y + pillSize.height > visible.maxY - 6 {
            y = max(visible.minY + 6, anchorRect.minY - pillSize.height - 4)
        }
        pill.frame = NSRect(origin: NSPoint(x: x, y: y), size: pillSize)
        textView.addSubview(pill)
        pillView = pill
    }
}

enum LiveMarkdownAnchorJumpDecision: Equatable {
    case deferUntilReady
    case consumeWithoutJump(sequence: UInt64)
    case jump(LiveMarkdownJumpRequest, sequence: UInt64)
    case missingHeading(sequence: UInt64)
}

/// Resolves `model.markdownAnchorRequest` for the primary Markdown editor (Live Preview & Classic Source)
/// so same-document `#anchor` clicks and cross-document `[[Note#Heading]]` jumps scroll the editor
/// even when Read Preview is not mounted.
enum LiveMarkdownAnchorJumpPolicy {
    static func evaluate(
        request: LeafspanMarkdownAnchorRequest?,
        lastHandledSequence: UInt64,
        selectedNote: URL?,
        documentIdentity: String,
        draft: String,
        isLoadingNote: Bool,
        hasExternalBody: Bool,
        showingMindMap: Bool,
        isLivePreviewEngine: Bool,
        readingMode: ReadingMode,
        nextJumpSequence: UInt64
    ) -> LiveMarkdownAnchorJumpDecision {
        guard let request, request.sequence != lastHandledSequence else {
            return .deferUntilReady
        }
        guard !isLoadingNote, let selectedNote else {
            return .deferUntilReady
        }
        let stdSelected = selectedNote.standardizedFileURL
        guard request.note.standardizedFileURL == stdSelected else {
            return .deferUntilReady
        }
        let effectiveMode: ReadingMode = isLivePreviewEngine ? .edit : readingMode
        guard !hasExternalBody,
              !showingMindMap,
              request.sectionID == nil,
              effectiveMode == .edit || effectiveMode == .split else {
            return .consumeWithoutJump(sequence: request.sequence)
        }
        guard let matched = MarkdownOutline.heading(matchingFragment: request.fragment, in: draft) else {
            return .missingHeading(sequence: request.sequence)
        }
        return .jump(
            LiveMarkdownJumpRequest(
                utf16Offset: matched.utf16Offset,
                length: 0,
                claimFocus: false,
                noteURL: stdSelected,
                documentIdentity: documentIdentity,
                sequence: nextJumpSequence
            ),
            sequence: request.sequence
        )
    }
}

struct MarkdownAnchorEditorJumpModifier: ViewModifier {
    @ObservedObject var model: NotesModel
    let isLivePreviewEngine: Bool
    let readingMode: ReadingMode
    let showingMindMap: Bool
    let language: AppLanguage
    @Binding var liveEditorJumpRequest: LiveMarkdownJumpRequest?

    @State private var lastHandledAnchorSequence: UInt64 = 0

    func body(content: Content) -> some View {
        content
            .onAppear { applyIfNeeded() }
            .onChange(of: model.markdownAnchorRequest?.sequence) { _, _ in applyIfNeeded() }
            .onChange(of: model.loadingNote) { _, isLoading in
                if !isLoading { applyIfNeeded() }
            }
    }

    private func applyIfNeeded() {
        let decision = LiveMarkdownAnchorJumpPolicy.evaluate(
            request: model.markdownAnchorRequest,
            lastHandledSequence: lastHandledAnchorSequence,
            selectedNote: model.selected,
            documentIdentity: model.documentIdentity,
            draft: model.draft,
            isLoadingNote: model.loadingNote,
            hasExternalBody: model.externalBody != nil,
            showingMindMap: showingMindMap,
            isLivePreviewEngine: isLivePreviewEngine,
            readingMode: readingMode,
            nextJumpSequence: (liveEditorJumpRequest?.sequence ?? 0) &+ 1
        )
        switch decision {
        case .deferUntilReady:
            break
        case .consumeWithoutJump(let sequence):
            lastHandledAnchorSequence = sequence
        case .jump(let jump, let sequence):
            lastHandledAnchorSequence = sequence
            model.message = nil
            liveEditorJumpRequest = jump
        case .missingHeading(let sequence):
            lastHandledAnchorSequence = sequence
            model.message = language.text("Heading not found in linked note.")
        }
    }
}
