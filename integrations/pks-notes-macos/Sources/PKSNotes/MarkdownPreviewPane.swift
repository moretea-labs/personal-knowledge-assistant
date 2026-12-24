import AppKit
import Foundation
import SwiftUI
import MarkdownUI
import LeafspanShared

/// A leading H1 is the document title. Its source remains an ordinary Markdown line.
enum MarkdownDocumentTitle {
    struct Split {
        let markdown: String
        let title: String
    }

    static func split(_ source: String) -> Split? {
        let firstLine = firstLine(of: source)
        let indentation = firstLine.prefix { $0 == " " }.count
        guard indentation <= 3,
              let heading = MarkdownHeadingScanner.heading(in: String(firstLine.dropFirst(indentation))),
              heading.level == 1 else { return nil }
        return Split(markdown: firstLine, title: heading.title)
    }

    static func body(afterFirstLineOf markdown: String) -> String {
        let scalars = markdown.unicodeScalars
        var index = scalars.startIndex
        while index < scalars.endIndex {
            let scalar = scalars[index]
            if isLineBreak(scalar) {
                var after = scalars.index(after: index)
                if scalar == "\r", after < scalars.endIndex, scalars[after] == "\n" {
                    after = scalars.index(after: after)
                }
                return String(scalars[after...])
            }
            index = scalars.index(after: index)
        }
        return ""
    }

    private static func firstLine(of source: String) -> String {
        let scalars = source.unicodeScalars
        var index = scalars.startIndex
        while index < scalars.endIndex {
            if isLineBreak(scalars[index]) {
                return String(scalars[..<index])
            }
            index = scalars.index(after: index)
        }
        return source
    }

    private static func isLineBreak(_ scalar: Unicode.Scalar) -> Bool {
        scalar == "\n" || scalar == "\r"
            || scalar == "\u{0085}" || scalar == "\u{2028}" || scalar == "\u{2029}"
    }
}

/// Parsed once per committed preview revision, never once per SwiftUI body evaluation.
struct ParsedMarkdownSection: Identifiable {
    let source: MarkdownSection
    let content: MarkdownContent
    let isDocumentTitle: Bool

    init(source: MarkdownSection, content: MarkdownContent, isDocumentTitle: Bool = false) {
        self.source = source
        self.content = content
        self.isDocumentTitle = isDocumentTitle
    }

    var id: Int { source.id }
}

struct MarkdownPreviewPreparation {
    let sections: [ParsedMarkdownSection]
    let sectionedForNavigation: Bool
}

enum MarkdownPreviewParsing {
    private static func splitLF(_ text: String) -> [Substring] {
        text.utf8.split(separator: 0x0A, omittingEmptySubsequences: false)
            .map { Substring($0) }
    }

    private static func strippingTrailingCR(_ line: Substring) -> Substring {
        line.utf8.last == 0x0D ? Substring(line.utf8.dropLast()) : line
    }

    static func hasSharedDefinitions(
        _ text: String,
        codeLines suppliedCodeLines: [Bool]? = nil
    ) -> Bool {
        let lines = splitLF(text)
        let codeLines = suppliedCodeLines?.count == lines.count
            ? suppliedCodeLines!
            : MindMapOutline.blockCodeLineFlags(in: text)

        for (index, rawLine) in lines.enumerated() {
            if index.isMultiple(of: 128), Task.isCancelled { return false }
            guard !codeLines[index] else { continue }
            let indentation = rawLine.prefix { $0 == " " }.count
            guard indentation <= 3 else { continue }
            let line = rawLine.dropFirst(indentation)
            guard line.first == "[", let closing = line.firstIndex(of: "]") else { continue }
            let label = line[line.index(after: line.startIndex)..<closing]
            guard !label.isEmpty else { continue }
            let afterClosing = line.index(after: closing)
            guard afterClosing < line.endIndex, line[afterClosing] == ":" else { continue }
            return true
        }
        return false
    }

    /// Use the same section projection for preview rendering and editor-to-reader
    /// position restoration. Large prose-only documents can be split at paragraph
    /// boundaries even when they contain no ATX headings.
    static func previewSections(
        in text: String,
        codeLines suppliedCodeLines: [Bool],
        allowParagraphChunking: Bool,
        isCancelled: () -> Bool = { Task.isCancelled }
    ) -> [MarkdownSection] {
        let parts = MarkdownSection.sections(
            in: text,
            codeLines: suppliedCodeLines,
            isCancelled: isCancelled
        )
        guard !isCancelled() else { return [] }
        guard allowParagraphChunking,
              parts.count == 1,
              parts[0].heading == nil || MarkdownDocumentTitle.split(text) != nil,
              isSafeForParagraphChunking(text, codeLines: suppliedCodeLines, isCancelled: isCancelled) else {
            return parts
        }
        return paragraphSections(in: text, heading: parts.first?.heading, isCancelled: isCancelled)
    }

    private static let paragraphChunkByteLimit = 12_000

    private static func isSafeForParagraphChunking(
        _ text: String,
        codeLines: [Bool],
        isCancelled: () -> Bool
    ) -> Bool {
        let lines = splitLF(text)
        guard lines.count == codeLines.count, !codeLines.contains(true) else { return false }
        let hasLeadingDocumentTitle = MarkdownDocumentTitle.split(text) != nil

        for (index, rawLine) in lines.enumerated() {
            if index.isMultiple(of: 128), isCancelled() { return false }
            let cleanLine = strippingTrailingCR(rawLine)
            let indentation = cleanLine.prefix { $0 == " " }.count
            guard indentation <= 3 else { return false }
            let line = cleanLine.dropFirst(indentation)
            guard !line.isEmpty else { continue }

            if index == 0, hasLeadingDocumentTitle {
                continue
            }
            if MarkdownHeadingScanner.heading(in: line) != nil { return false }

            // These constructs can span blank lines or carry list/table state.
            // Keep them in one MarkdownContent parse rather than risking a visual
            // or semantic change at a lazy-render boundary.
            if line.hasPrefix(">") || line.hasPrefix("|") || line.hasPrefix("<")
                || line.hasPrefix(":::") || line.hasPrefix("!!!")
                || line.hasPrefix("$$") || line.hasPrefix("\\[")
                || line.hasPrefix("\\begin{") || line.hasPrefix("---")
                || line.hasPrefix("***") || line.hasPrefix("___")
                || line.hasPrefix(String(repeating: Character(UnicodeScalar(96)!), count: 3))
                || line.hasPrefix("~~~") {
                return false
            }

            if let marker = line.first,
               (marker == "-" || marker == "+" || marker == "*"),
               line.dropFirst().first?.isWhitespace == true {
                return false
            }

            let digits = line.prefix { $0.isNumber }
            if !digits.isEmpty {
                let suffix = line.dropFirst(digits.count)
                if let marker = suffix.first,
                   (marker == "." || marker == ")"),
                   suffix.dropFirst().first?.isWhitespace == true {
                    return false
                }
            }

            if line.allSatisfy({ $0 == "=" || $0 == "-" }) { return false }
        }
        return true
    }

    private static func paragraphSections(
        in text: String,
        heading: String?,
        isCancelled: () -> Bool
    ) -> [MarkdownSection] {
        let lines = splitLF(text)
        var result: [MarkdownSection] = []
        var currentLines: [Substring] = []
        var currentBytes = 0

        func flush() {
            guard !currentLines.isEmpty else { return }
            let markdown = currentLines.joined(separator: "\n")
            guard !markdown.isEmpty else {
                currentLines = []
                currentBytes = 0
                return
            }
            result.append(MarkdownSection(
                id: result.count,
                heading: result.isEmpty ? heading : nil,
                markdown: markdown,
                isContinuation: !result.isEmpty
            ))
            currentLines = []
            currentBytes = 0
        }

        for (index, line) in lines.enumerated() {
            if index.isMultiple(of: 128), isCancelled() { return [] }
            if strippingTrailingCR(line).isEmpty, currentBytes >= paragraphChunkByteLimit {
                // Keep the separator line at the start of the next chunk so line
                // counts still map to the source editor's canonical lines.
                flush()
                currentLines = [line]
                currentBytes = 1
                continue
            }
            currentLines.append(line)
            currentBytes += line.utf8.count + 1
        }

        if !currentLines.isEmpty {
            if currentLines.allSatisfy({ strippingTrailingCR($0).isEmpty }), let lastIndex = result.indices.last {
                let suffix = currentLines.joined(separator: "\n")
                let last = result[lastIndex]
                result[lastIndex] = MarkdownSection(
                    id: last.id,
                    heading: last.heading,
                    markdown: last.markdown + "\n" + suffix,
                    isContinuation: last.isContinuation
                )
            } else {
                flush()
            }
        }

        return result.isEmpty
            ? [MarkdownSection(id: 0, heading: heading, markdown: text)]
            : result
    }

    static func prepare(
        _ text: String,
        match: SearchHit?,
        anchorFragment: String? = nil,
        codeLines suppliedCodeLines: [Bool]? = nil
    ) -> [ParsedMarkdownSection] {
        preparation(
            text,
            match: match,
            anchorFragment: anchorFragment,
            codeLines: suppliedCodeLines
        ).sections
    }

    private struct SectionReuseKey: Hashable {
        let isDocumentTitle: Bool
        let markdown: String
    }

    static func preparation(
        _ text: String,
        match: SearchHit?,
        anchorFragment: String? = nil,
        codeLines suppliedCodeLines: [Bool]? = nil,
        previousSections: [ParsedMarkdownSection] = [],
        isCancelled: () -> Bool = { Task.isCancelled }
    ) -> MarkdownPreviewPreparation {
        let cancelled = MarkdownPreviewPreparation(sections: [], sectionedForNavigation: false)
        guard !isCancelled() else { return cancelled }

        // A single giant Markdown view lays out the entire document on the main thread.
        // Large notes without shared reference/footnote definitions can be split at headings:
        // LazyVStack then constructs only the nearby section views. Keep whole-document
        // parsing when definitions are genuinely shared across sections.
        let codeLines = suppliedCodeLines ?? MindMapOutline.blockCodeLineFlags(in: text)
        guard !isCancelled() else { return cancelled }
        let hasSharedDefinitions = hasSharedDefinitions(text, codeLines: codeLines)
        guard !isCancelled() else { return cancelled }
        let lazySections = text.utf8.count >= 8_000 && !hasSharedDefinitions
        let shouldSplit = match != nil || anchorFragment != nil || lazySections
        let parts: [MarkdownSection]
        if shouldSplit {
            parts = lazySections
                ? previewSections(
                    in: text,
                    codeLines: codeLines,
                    allowParagraphChunking: true,
                    isCancelled: isCancelled
                )
                : MarkdownSection.sections(in: text, codeLines: codeLines, isCancelled: isCancelled)
        } else {
            parts = [MarkdownSection(id: 0, heading: nil, markdown: text)]
        }
        guard !isCancelled() else { return cancelled }

        var reuseByKey: [SectionReuseKey: MarkdownContent] = [:]
        if !previousSections.isEmpty {
            reuseByKey.reserveCapacity(previousSections.count)
            for section in previousSections {
                let key = SectionReuseKey(
                    isDocumentTitle: section.isDocumentTitle,
                    markdown: section.source.markdown
                )
                if reuseByKey[key] == nil {
                    reuseByKey[key] = section.content
                }
            }
        }

        func parsedContent(for markdown: String, isDocumentTitle: Bool) -> MarkdownContent {
            let key = SectionReuseKey(isDocumentTitle: isDocumentTitle, markdown: markdown)
            if let cached = reuseByKey[key] {
                return cached
            }
            if isDocumentTitle {
                return MarkdownContent(markdown)
            }
            let prepared = LeafspanMarkdownLeafnoteEmbeds.rewriteEmbeds(
                in: MindMapOutline.previewMarkdown(in: markdown)
            )
            return MarkdownContent(prepared)
        }

        guard let title = MarkdownDocumentTitle.split(text), let first = parts.first,
              !(hasSharedDefinitions && !shouldSplit) else {
            var parsedSections: [ParsedMarkdownSection] = []
            parsedSections.reserveCapacity(parts.count)
            for (index, part) in parts.enumerated() {
                if index.isMultiple(of: 8), isCancelled() { return cancelled }
                parsedSections.append(ParsedMarkdownSection(
                    source: part,
                    content: parsedContent(for: part.markdown, isDocumentTitle: false)
                ))
            }
            guard !isCancelled() else { return cancelled }
            return MarkdownPreviewPreparation(
                sections: parsedSections,
                sectionedForNavigation: shouldSplit
            )
        }

        var result = [
            ParsedMarkdownSection(
                source: MarkdownSection(id: Int.min, heading: title.title, markdown: title.markdown),
                content: parsedContent(for: title.markdown, isDocumentTitle: true),
                isDocumentTitle: true
            )
        ]
        let firstBody = MarkdownDocumentTitle.body(afterFirstLineOf: first.markdown)
        if !firstBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard !isCancelled() else { return cancelled }
            let bodySection = MarkdownSection(id: first.id, heading: nil, markdown: firstBody)
            result.append(ParsedMarkdownSection(
                source: bodySection,
                content: parsedContent(for: bodySection.markdown, isDocumentTitle: false)
            ))
        }
        for (index, part) in parts.dropFirst().enumerated() {
            if index.isMultiple(of: 8), isCancelled() { return cancelled }
            result.append(ParsedMarkdownSection(
                source: part,
                content: parsedContent(for: part.markdown, isDocumentTitle: false)
            ))
        }
        guard !isCancelled() else { return cancelled }
        return MarkdownPreviewPreparation(
            sections: result,
            sectionedForNavigation: shouldSplit
        )
    }
}

/// One transient, parsed snapshot belongs to the window, surviving Edit / Split / Read
/// transitions. Neither parsed blocks nor theme preferences are Markdown content authorities.
struct MarkdownPreviewSnapshot {
    let identity: String
    let revision: UInt64
    let matchID: String?
    let sections: [ParsedMarkdownSection]
    var sectionedForNavigation = false
    var scrollHeadings: [MarkdownOutlineHeading] = []
    var headingTitles: [Int: String] = [:]

    func canDisplay(identity: String, matchID: String?) -> Bool {
        self.identity == identity && self.matchID == matchID
    }

    func matches(identity: String, revision: UInt64, matchID: String?) -> Bool {
        canDisplay(identity: identity, matchID: matchID) && self.revision == revision
    }
}

/// The one Markdown preview renderer owns the visual soft-break policy shared by Read and Split.
struct MarkdownPreviewContentView: View, Equatable {
    let content: MarkdownContent

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.content == rhs.content
    }

    var body: some View {
        Markdown(content)
            .markdownSoftBreakMode(.lineBreak)
    }
}

/// Bounded main-actor cache for Theme.pksReading so Split-mode keystrokes and
/// ScrollView updates reuse pre-built MarkdownUI Theme values in O(1) instead of
/// reconstructing ~15 view-builder closures per section on every body evaluation.
@MainActor
enum MarkdownReadingThemeCache {
    struct Key: Hashable {
        let themeID: String
        let fontAdjustmentBits: UInt64
        let lineAdjustmentBits: UInt64
        let centerDocumentTitle: Bool
        let headingSectionID: Int?
        let trackedHeadingLevelsMask: UInt8

        init(
            theme: NotesTheme,
            fontAdjustment: Double,
            lineAdjustment: Double,
            centerDocumentTitle: Bool,
            headingSectionID: Int?,
            trackedHeadingLevels: Set<Int>
        ) {
            self.themeID = theme.rawValue
            self.fontAdjustmentBits = fontAdjustment.bitPattern
            self.lineAdjustmentBits = lineAdjustment.bitPattern
            self.centerDocumentTitle = centerDocumentTitle
            self.headingSectionID = headingSectionID
            var mask: UInt8 = 0
            for level in trackedHeadingLevels where level >= 1 && level <= 6 {
                mask |= (1 << UInt8(level - 1))
            }
            self.trackedHeadingLevelsMask = mask
        }
    }

    private static var entries: [Key: Theme] = [:]
    private static let maxEntries = 96

    static func theme(
        for notesTheme: NotesTheme,
        fontAdjustment: Double,
        lineAdjustment: Double,
        centerDocumentTitle: Bool,
        headingSectionID: Int?,
        trackedHeadingLevels: Set<Int>
    ) -> Theme {
        let key = Key(
            theme: notesTheme,
            fontAdjustment: fontAdjustment,
            lineAdjustment: lineAdjustment,
            centerDocumentTitle: centerDocumentTitle,
            headingSectionID: headingSectionID,
            trackedHeadingLevels: trackedHeadingLevels
        )
        if let cached = entries[key] {
            return cached
        }
        if entries.count >= maxEntries {
            entries.removeAll(keepingCapacity: true)
        }
        let built = Theme.pksReading(
            notesTheme,
            fontAdjustment: fontAdjustment,
            lineAdjustment: lineAdjustment,
            centerDocumentTitle: centerDocumentTitle,
            headingSectionID: headingSectionID,
            trackedHeadingLevels: trackedHeadingLevels
        )
        entries[key] = built
        return built
    }
}

/// Equatable wrapper for an entire Markdown preview section row so unchanged
/// sections skip Theme lookup, modifier diffing, and MarkdownUI body evaluation
/// during Split-mode typing or unrelated NotesModel updates.
private struct MarkdownPreviewSectionRow: View, Equatable {
    let part: ParsedMarkdownSection
    let theme: NotesTheme
    let fontAdjustment: Double
    let lineAdjustment: Double
    let trackedHeadingLevels: Set<Int>
    let bodyFont: Font
    let notePath: String?
    let rootPath: String?
    let imageProvider: LocalMarkdownImageProvider
    let openURLAction: OpenURLAction

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.part.id == rhs.part.id
            && lhs.part.isDocumentTitle == rhs.part.isDocumentTitle
            && lhs.part.source.heading == rhs.part.source.heading
            && lhs.part.source.isContinuation == rhs.part.source.isContinuation
            && lhs.part.content == rhs.part.content
            && lhs.theme == rhs.theme
            && lhs.fontAdjustment == rhs.fontAdjustment
            && lhs.lineAdjustment == rhs.lineAdjustment
            && lhs.trackedHeadingLevels == rhs.trackedHeadingLevels
            && lhs.notePath == rhs.notePath
            && lhs.rootPath == rhs.rootPath
    }

    var body: some View {
        let partTheme = MarkdownReadingThemeCache.theme(
            for: theme,
            fontAdjustment: fontAdjustment,
            lineAdjustment: lineAdjustment,
            centerDocumentTitle: part.isDocumentTitle,
            headingSectionID: part.source.heading == nil ? nil : part.id,
            trackedHeadingLevels: trackedHeadingLevels
        )
        MarkdownPreviewContentView(content: part.content)
            .equatable()
            .markdownTheme(partTheme)
            .markdownCodeSyntaxHighlighter(LeafspanCodeSyntaxHighlighter(palette: theme.syntaxPalette))
            .font(bodyFont)
            .markdownImageProvider(imageProvider)
            .environment(\.openURL, openURLAction)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, part.source.isContinuation ? 0 : NotesGeometry.markdownSectionVerticalInset)
    }
}

private enum MarkdownHoverLinkPresentation {
    case currentDocument
    case leafspanDocument
    case web

    var systemImage: String {
        switch self {
        case .currentDocument: "number"
        case .leafspanDocument: "doc.text"
        case .web: "arrow.up.right"
        }
    }

    func title(language: AppLanguage) -> String {
        switch self {
        case .currentDocument:
            language.text("Jump within this document")
        case .leafspanDocument:
            language.text("Open in Leafspan")
        case .web:
            language.text("Open in browser")
        }
    }
}

private struct MarkdownHoveredLink: Equatable {
    let url: URL
    let location: CGPoint
}

/// MarkdownUI renders inline links as attributed SwiftUI Text. This non-intercepting
/// AppKit tracker asks the rendered accessibility tree which inline span is below the
/// pointer, so hover affordances stay aligned with the exact link glyphs without
/// replacing MarkdownUI or changing the document layout.
private struct MarkdownLinkHoverTrackingView: NSViewRepresentable {
    let acceptsURL: (URL) -> Bool
    let onHover: (URL?, CGPoint) -> Void

    func makeNSView(context: Context) -> MarkdownLinkHoverTrackingNSView {
        let view = MarkdownLinkHoverTrackingNSView()
        view.acceptsURL = acceptsURL
        view.onHover = onHover
        return view
    }

    func updateNSView(_ nsView: MarkdownLinkHoverTrackingNSView, context: Context) {
        nsView.acceptsURL = acceptsURL
        nsView.onHover = onHover
    }

    static func dismantleNSView(_ nsView: MarkdownLinkHoverTrackingNSView, coordinator: ()) {
        nsView.clearHover()
    }
}

private final class MarkdownLinkHoverTrackingNSView: NSView {
    var acceptsURL: (URL) -> Bool = { _ in false }
    var onHover: (URL?, CGPoint) -> Void = { _, _ in }

    private var hoverTrackingArea: NSTrackingArea?
    private var hoveredURL: URL?
    private var lastHoverCheckTime: TimeInterval = 0
    private var lastHoverCheckPoint: NSPoint = .zero
    private var scrollObservers: [NSObjectProtocol] = []
    private var isLiveScrolling = false
    private var lastLiveScrollEndTime: TimeInterval = 0

    deinit {
        let center = NotificationCenter.default
        scrollObservers.forEach(center.removeObserver)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let center = NotificationCenter.default
        scrollObservers.forEach(center.removeObserver)
        scrollObservers.removeAll()
        isLiveScrolling = false
        guard window != nil else { return }
        scrollObservers.append(
            center.addObserver(
                forName: NSScrollView.willStartLiveScrollNotification,
                object: nil,
                queue: .main
            ) { [weak self] note in
                MainActor.assumeIsolated {
                    guard let self,
                          let scrollView = note.object as? NSScrollView,
                          scrollView.window === self.window else { return }
                    self.isLiveScrolling = true
                    self.clearHover()
                }
            }
        )
        scrollObservers.append(
            center.addObserver(
                forName: NSScrollView.didEndLiveScrollNotification,
                object: nil,
                queue: .main
            ) { [weak self] note in
                MainActor.assumeIsolated {
                    guard let self,
                          let scrollView = note.object as? NSScrollView,
                          scrollView.window === self.window else { return }
                    self.isLiveScrolling = false
                    self.lastLiveScrollEndTime = ProcessInfo.processInfo.systemUptime
                }
            }
        )
    }

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setAccessibilityElement(false)
    }

    /// The tracker observes pointer movement but never owns clicks or text selection.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea {
            removeTrackingArea(hoverTrackingArea)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.activeInKeyWindow, .inVisibleRect, .mouseEnteredAndExited, .mouseMoved],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        updateHover(with: event)
    }

    override func mouseMoved(with event: NSEvent) {
        updateHover(with: event)
    }

    override func mouseExited(with event: NSEvent) {
        clearHover()
    }

    func clearHover() {
        guard hoveredURL != nil else { return }
        hoveredURL = nil
        NSCursor.arrow.set()
        onHover(nil, .zero)
    }

    private func updateHover(with event: NSEvent) {
        guard let window else {
            clearHover()
            return
        }
        // Skip expensive Accessibility tree hit-testing while scrolling, dragging, or at high cursor cadence.
        if isLiveScrolling || NSEvent.pressedMouseButtons != 0 {
            return
        }
        let uptime = ProcessInfo.processInfo.systemUptime
        if (uptime - lastLiveScrollEndTime) < 0.18 {
            return
        }
        let now = event.timestamp
        let loc = event.locationInWindow
        let dx = abs(loc.x - lastHoverCheckPoint.x)
        let dy = abs(loc.y - lastHoverCheckPoint.y)
        if hoveredURL == nil && (now - lastHoverCheckTime) < 0.08 && dx < 4 && dy < 4 {
            return
        }
        if (now - lastHoverCheckTime) < 0.06 && dx < 2.5 && dy < 2.5 {
            return
        }
        lastHoverCheckTime = now
        lastHoverCheckPoint = loc

        let screenPoint = window.convertPoint(toScreen: loc)
        let candidate = Self.linkURL(at: screenPoint, in: window).flatMap { url in
            acceptsURL(url) ? url : nil
        }

        if candidate != nil {
            NSCursor.pointingHand.set()
        } else if hoveredURL != nil {
            NSCursor.arrow.set()
        }

        guard candidate != hoveredURL else { return }
        hoveredURL = candidate
        let localPoint = convert(event.locationInWindow, from: nil)
        onHover(candidate, CGPoint(x: localPoint.x, y: localPoint.y))
    }

    private static func linkURL(at screenPoint: NSPoint, in window: NSWindow) -> URL? {
        var element = window.contentView?.accessibilityHitTest(screenPoint) as? NSObject
        // SwiftUI may return either the link accessibility element itself or one of
        // its inline text descendants, so walk a short parent chain.
        for _ in 0..<6 {
            guard let object = element else { return nil }
            let urlSelector = NSSelectorFromString("accessibilityURL")
            if object.responds(to: urlSelector),
               let url = object.value(forKey: "accessibilityURL") as? URL {
                return url
            }

            let parentSelector = NSSelectorFromString("accessibilityParent")
            guard object.responds(to: parentSelector) else { return nil }
            element = object.value(forKey: "accessibilityParent") as? NSObject
        }
        return nil
    }
}

private struct MarkdownLinkHoverTip: View {
    let presentation: MarkdownHoverLinkPresentation
    let language: AppLanguage

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: presentation.systemImage)
                .font(.system(size: 10.5, weight: .medium))
            Text(presentation.title(language: language))
                .font(.system(size: 11.5, weight: .medium))
        }
        .foregroundStyle(.primary.opacity(0.82))
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .shadow(color: .black.opacity(0.08), radius: 5, y: 2)
        .fixedSize()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Owns hover tooltip @State in an isolated overlay so hovering links never
/// invalidates MarkdownPreviewPane.body or its ScrollView/ForEach hierarchy.
private struct MarkdownLinkHoverOverlay: View {
    let containerSize: CGSize
    let language: AppLanguage
    let linkPresentation: (URL) -> MarkdownHoverLinkPresentation?
    @State private var hoveredMarkdownLink: MarkdownHoveredLink?

    var body: some View {
        ZStack(alignment: .topLeading) {
            MarkdownLinkHoverTrackingView(
                acceptsURL: { linkPresentation($0) != nil },
                onHover: { url, location in
                    if let url, linkPresentation(url) != nil {
                        hoveredMarkdownLink = MarkdownHoveredLink(url: url, location: location)
                    } else {
                        hoveredMarkdownLink = nil
                    }
                }
            )
            if let hoveredMarkdownLink,
               let presentation = linkPresentation(hoveredMarkdownLink.url) {
                MarkdownLinkHoverTip(presentation: presentation, language: language)
                    .offset(
                        x: min(max(8, hoveredMarkdownLink.location.x + 14), max(8, containerSize.width - 190)),
                        y: min(max(8, hoveredMarkdownLink.location.y + 18), max(8, containerSize.height - 38))
                    )
            }
        }
    }
}

/// Native preview uses a window-owned parsed snapshot, independent of view lifetime.
struct MarkdownPreviewPane: View {
    @EnvironmentObject private var model: NotesModel
    @Environment(\.notesLanguage) private var language
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let source: String
    let revision: UInt64
    let live: Bool
    /// Keep the preview view identity alive while Edit is visible without
    /// reparsing every draft revision behind the editor.
    let renderEnabled: Bool
    let identity: String
    let theme: NotesTheme
    let fontAdjustment: Double
    let lineAdjustment: Double
    let widthAdjustment: Double
    let onRepairLink: (String) -> Void
    var onDoubleClick: () -> Void = {}
    var onAttachScrollView: ((NSScrollView) -> Void)? = nil
    var showsScrollOutlineRail: Bool = true
    @Binding var cache: MarkdownPreviewSnapshot?

    private struct RenderKey: Hashable {
        let identity: String
        let revision: UInt64
        let matchID: String?
        let anchorSequence: UInt64?
        let live: Bool
        let renderEnabled: Bool
    }

    @State private var renderedRevision = 0
    @State private var preparedAnchorSequence: UInt64?
    @State private var lastAnchorJumpSequence: UInt64?
    @State private var headingLocationStore = MarkdownHeadingLocationStore()

    private var scrollHeadings: [MarkdownOutlineHeading] { cache?.scrollHeadings ?? [] }
    private var headingTitles: [Int: String] { cache?.headingTitles ?? [:] }

    private var anchorRequest: MarkdownAnchorRequest? {
        guard let request = model.markdownAnchorRequest,
              request.note.standardizedFileURL.path == identity
        else { return nil }
        return request
    }

    private var rendered: [ParsedMarkdownSection] {
        guard let cache,
              cache.canDisplay(identity: identity, matchID: model.activeMatch?.id)
        else { return [] }
        return cache.sections
    }

    private var isPreparingReplacement: Bool {
        guard let cache,
              cache.canDisplay(identity: identity, matchID: model.activeMatch?.id)
        else { return false }
        return cache.revision != revision
    }

    private func linkPresentation(for url: URL) -> MarkdownHoverLinkPresentation? {
        let raw = url.relativeString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }

        if let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) {
            return .web
        }
        guard url.scheme == nil || url.isFileURL else { return nil }

        if raw.hasPrefix("#") {
            return .currentDocument
        }

        if let selected = model.selected,
           let root = model.root,
           let resolved = WorkspaceFiles.resolveLinkedTarget(raw, from: selected, in: root),
           resolved.standardizedFileURL.resolvingSymlinksInPath()
            == selected.standardizedFileURL.resolvingSymlinksInPath() {
            return .currentDocument
        }
        return .leafspanDocument
    }

    private func isInteractiveMarkdownURL(_ url: URL) -> Bool {
        linkPresentation(for: url) != nil
    }

    var body: some View {
        GeometryReader { geometry in
        let horizontalInset: CGFloat = geometry.size.width < 560 ? 20 : NotesGeometry.documentInset
        let contentWidth = NotesGeometry.adaptiveDocumentWidth(
            viewportWidth: geometry.size.width,
            preferredWidth: theme.typography.pageWidth + widthAdjustment,
            horizontalInset: horizontalInset
        )
        let trackedHeadingLevels = Set(scrollHeadings.map(\.level))
        let bodyFont = Font.system(
            size: theme.typography.bodySize + fontAdjustment,
            design: theme.typography.design
        )
        let notePath = model.selected?.path
        let rootPath = model.root?.path
        let imageProvider = LocalMarkdownImageProvider(note: model.selected, root: model.root)
        let markdownOpenURL = OpenURLAction { url in
            if url.scheme == nil || url.isFileURL {
                _ = model.openInternalLink(
                    url,
                    onUnresolved: { onRepairLink(url.relativeString) }
                )
                return .handled
            }
            return ["http", "https"].contains(url.scheme?.lowercased() ?? "")
                ? .systemAction : .discarded
        }
        ScrollViewReader { scroll in
            ScrollView {
                if rendered.isEmpty {
                    ProgressView(language.text("Preparing Markdown preview…"))
                        .frame(maxWidth: .infinity, minHeight: 180)
                } else {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        if isPreparingReplacement {
                            ProgressView()
                                .controlSize(.small)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                                .accessibilityIdentifier("pks-markdown-preview-updating")
                        }
                        ForEach(rendered) { part in
                            MarkdownPreviewSectionRow(
                                part: part,
                                theme: theme,
                                fontAdjustment: fontAdjustment,
                                lineAdjustment: lineAdjustment,
                                trackedHeadingLevels: trackedHeadingLevels,
                                bodyFont: bodyFont,
                                notePath: notePath,
                                rootPath: rootPath,
                                imageProvider: imageProvider,
                                openURLAction: markdownOpenURL
                            )
                            .equatable()
                            .id(part.id)
                        }
                    }
                    .scrollTargetLayout()
                    .coordinateSpace(.named("markdown-reading-content"))
                    .background {
                        if !scrollHeadings.isEmpty {
                            GeometryReader { contentGeometry in
                                let rawMinY = contentGeometry.frame(
                                    in: .named("markdown-reading-viewport")
                                ).minY
                                // Quantize to 24pt buckets to avoid high-frequency preference churn during smooth scrolling.
                                let quantizedMinY = (rawMinY / 24).rounded() * 24
                                Color.clear.preference(
                                    key: MarkdownContentOriginKey.self,
                                    value: quantizedMinY
                                )
                            }
                        }
                    }
                    .background {
                        EnclosingScrollViewProbe { scrollView in
                            LeafspanScrollChrome.apply(to: scrollView)
                            onAttachScrollView?(scrollView)
                        }
                        .frame(width: 0, height: 0)
                    }
                    .frame(maxWidth: contentWidth, alignment: .topLeading)
                    .frame(maxWidth: .infinity, alignment: .top)
                    .padding(.leading, horizontalInset)
                    .padding(.trailing, max(horizontalInset, scrollHeadings.isEmpty ? 24 : 38))
                    .padding(.vertical, NotesGeometry.documentInset)
                    .simultaneousGesture(TapGesture(count: 2).onEnded { onDoubleClick() })
                }
            }
            .modifier(ReadingPositionRestoration(
                identity: identity, history: model.navigationHistory,
                ready: !rendered.isEmpty,
                hasExplicitTarget: model.activeMatch != nil
                    || model.markdownAnchorRequest?.note.standardizedFileURL.path == identity,
                enabled: !live
            ))
            .coordinateSpace(.named("markdown-reading-viewport"))
            .onPreferenceChange(MarkdownHeadingLocationsKey.self) { newLocations in
                headingLocationStore.replace(with: newLocations)
            }
            .onPreferenceChange(MarkdownContentOriginKey.self) { contentOriginY in
                headingLocationStore.updateContentOrigin(
                    contentOriginY ?? 0,
                    viewportHeight: geometry.size.height
                )
            }
            .overlay {
                if showsScrollOutlineRail, !rendered.isEmpty, !scrollHeadings.isEmpty {
                    MarkdownPreviewScrollOutline(headings: scrollHeadings, titles: headingTitles,
                                                  headingLocationStore: headingLocationStore,
                                                  ink: theme.ink,
                                                  viewportHeight: geometry.size.height) { heading, targetID in
                        if let targetID {
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                                scroll.scrollTo(targetID, anchor: .top)
                            }
                        } else {
                            model.requestMarkdownHeadingNavigation(heading)
                        }
                    }
                    .disabled(isPreparingReplacement)
                }
            }
            .onAppear { jumpToNavigation(scroll) }
            .onChange(of: identity) { _, _ in
                headingLocationStore.reset()
            }
            .onChange(of: renderedRevision) { _, _ in
                if !live {
                    headingLocationStore.reset()
                }
                jumpToNavigation(scroll)
            }
            .onChange(of: model.matchJumpSequence) { _, _ in
                jumpToNavigation(scroll)
            }
            .onChange(of: model.markdownAnchorRequest?.sequence) { _, _ in
                jumpToNavigation(scroll)
            }
        }
        .overlay {
            MarkdownLinkHoverOverlay(
                containerSize: geometry.size,
                language: language,
                linkPresentation: linkPresentation
            )
        }
        }
        .background(theme.canvas)
        .accessibilityIdentifier("pks-markdown-preview")
        .task(id: RenderKey(
            identity: identity,
            revision: revision,
            matchID: model.activeMatch?.id,
            anchorSequence: anchorRequest?.sequence,
            live: live,
            renderEnabled: renderEnabled
        )) {
            guard renderEnabled else { return }
            let match = model.activeMatch
            let matchID = match?.id
            let anchor = anchorRequest
            let cacheIsCurrent = cache?.matches(
                identity: identity,
                revision: revision,
                matchID: matchID
            ) == true
            let needsAnchorSections = anchor != nil && cache?.sectionedForNavigation != true
            guard !cacheIsCurrent || needsAnchorSections else { return }

            // Only debounce edits to the *same* open document. First preview has no artificial delay.
            if live, let old = cache, old.identity == identity, old.revision != revision {
                let bytes = source.utf8.count
                let delayMs = bytes < 16_384 ? 140 : (bytes < 65_536 ? 220 : 300)
                do { try await Task.sleep(for: .milliseconds(delayMs)) }
                catch { return }
            }
            guard !Task.isCancelled else { return }
            let input = MarkdownMathPreprocessor.transformForPreview(PDFCitationReferenceComposer.compactPDFLinksForPreview(in: source))
            let documentID = identity
            let documentRevision = revision
            let reusableSections: [ParsedMarkdownSection] = (cache?.identity == documentID)
                ? (cache?.sections ?? [])
                : []
            let parser = Task.detached(priority: .userInitiated) { () -> (MarkdownPreviewPreparation, [MarkdownOutlineHeading], [Int: String])? in
                guard !Task.isCancelled else { return nil }
                // Fenced/indented code recognition is the expensive structural scan used by
                // preview splitting and outline extraction. Compute it once per revision.
                let codeLines = MindMapOutline.blockCodeLineFlags(in: input)
                guard !Task.isCancelled else { return nil }
                let preparation = MarkdownPreviewParsing.preparation(input, match: match, anchorFragment: anchor?.fragment, codeLines: codeLines, previousSections: reusableSections)
                guard !Task.isCancelled else { return nil }
                let headings = MarkdownOutline.scrollHeadings(in: input, codeLines: codeLines)
                guard !Task.isCancelled else { return nil }
                let titles = Dictionary(
                    headings.map { ($0.id, MarkdownScrollOutlineTracking.title(for: $0)) },
                    uniquingKeysWith: { existing, _ in existing }
                )
                return Task.isCancelled ? nil : (preparation, headings, titles)
            }
            defer { parser.cancel() }
            let parsed = await withTaskCancellationHandler {
                await parser.value
            } onCancel: {
                parser.cancel()
            }
            guard !Task.isCancelled,
                  let (preparation, headings, titles) = parsed else { return }
            preparedAnchorSequence = anchor?.sequence
            cache = MarkdownPreviewSnapshot(
                identity: documentID,
                revision: documentRevision,
                matchID: matchID,
                sections: preparation.sections,
                sectionedForNavigation: preparation.sectionedForNavigation,
                scrollHeadings: headings,
                headingTitles: titles
            )
            renderedRevision &+= 1
        }
    }

    private func jumpToNavigation(_ scroll: ScrollViewProxy) {
        if jumpToAnchor(scroll) { return }
        jumpToMatch(scroll)
    }

    @discardableResult
    private func jumpToAnchor(_ scroll: ScrollViewProxy) -> Bool {
        guard let request = anchorRequest else { return false }
        if lastAnchorJumpSequence == request.sequence { return true }
        let currentCacheSupportsAnchor = cache?.matches(
            identity: identity,
            revision: revision,
            matchID: model.activeMatch?.id
        ) == true && cache?.sectionedForNavigation == true
        guard currentCacheSupportsAnchor || preparedAnchorSequence == request.sequence else {
            return true
        }

        let matchedHeading = MarkdownOutline.heading(matchingFragment: request.fragment, in: source)
        let documentTitle = rendered.first(where: { $0.isDocumentTitle })
        let sectionID: Int?
        if let documentTitle,
           matchedHeading?.title.localizedCaseInsensitiveCompare(documentTitle.source.heading ?? "") == .orderedSame {
            sectionID = documentTitle.id
        } else if let requestedSectionID = request.sectionID {
            sectionID = rendered.contains(where: { $0.id == requestedSectionID })
                ? requestedSectionID
                : nil
        } else {
            sectionID = matchedHeading?.sectionID
        }

        guard let sectionID else {
            lastAnchorJumpSequence = request.sequence
            model.message = language.text("Heading not found in linked note.")
            return true
        }

        lastAnchorJumpSequence = request.sequence
        model.message = nil
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
            scroll.scrollTo(sectionID, anchor: .top)
        }
        return true
    }

    private func jumpToMatch(_ scroll: ScrollViewProxy) {
        guard let hit = model.activeMatch,
              let target = MarkdownSection.targetIndex(
                  in: rendered.map(\.source), headingPath: hit.headingPath,
                  snippet: hit.snippet, query: model.matchedQuery
              ) else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
            scroll.scrollTo(target, anchor: .top)
        }
    }
}

extension Theme {
    /// A theme controls typography and block layout, not merely background color.
    /// Parsed MarkdownContent is unchanged when any appearance setting changes.
    static func pksReading(
        _ theme: NotesTheme,
        fontAdjustment: Double,
        lineAdjustment: Double,
        centerDocumentTitle: Bool = false,
        headingSectionID: Int? = nil,
        trackedHeadingLevels: Set<Int> = []
    ) -> Theme {
        let type = theme.typography
        let bodySize = type.bodySize + fontAdjustment
        let lineHeight = max(0.08, type.lineSpacing + lineAdjustment)
        return Theme.basic
            .text {
                ForegroundColor(theme.ink)
                FontSize(bodySize)
            }
            .strong {
                FontWeight(.semibold)
            }
            .link {
                ForegroundColor(theme.linkColor)
            }
            .heading1 { configuration in
                let label = configuration.label
                    .markdownHeadingLocator(configuration.content, level: 1, sectionID: headingSectionID,
                                            enabled: trackedHeadingLevels.contains(1))
                    .fontDesign(theme.headingDesign)
                    .markdownTextStyle {
                        FontWeight(type.headingWeight)
                        FontSize(.em(type.heading1))
                    }
                if centerDocumentTitle {
                    label
                        .frame(maxWidth: .infinity, alignment: .center)
                        .multilineTextAlignment(.center)
                        .markdownMargin(top: .rem(type.headingSpacing * 1.05),
                                        bottom: .rem(type.paragraphSpacing * 0.9))
                } else {
                    label
                        .markdownMargin(top: .rem(type.headingSpacing * 1.05),
                                        bottom: .rem(type.paragraphSpacing * 0.9))
                }
            }
            .heading2 { configuration in
                configuration.label
                    .markdownHeadingLocator(configuration.content, level: 2, sectionID: headingSectionID,
                                            enabled: trackedHeadingLevels.contains(2))
                    .fontDesign(theme.headingDesign)
                    .markdownTextStyle {
                        FontWeight(type.headingWeight)
                        FontSize(.em(type.heading2))
                    }
                    .markdownMargin(top: .rem(type.headingSpacing),
                                    bottom: .rem(type.paragraphSpacing * 0.6))
            }
            .heading3 { configuration in
                configuration.label
                    .markdownHeadingLocator(configuration.content, level: 3, sectionID: headingSectionID,
                                            enabled: trackedHeadingLevels.contains(3))
                    .markdownTextStyle {
                        FontWeight(.semibold)
                        FontSize(.em(type.heading3))
                    }
                    .markdownMargin(top: .rem(type.headingSpacing * 0.78),
                                    bottom: .rem(type.paragraphSpacing * 0.52))
            }
            .heading4 { configuration in
                configuration.label
                    .markdownHeadingLocator(configuration.content, level: 4, sectionID: headingSectionID,
                                            enabled: trackedHeadingLevels.contains(4))
                    .markdownMargin(top: .rem(1.5), bottom: .rem(1))
                    .markdownTextStyle { FontWeight(.semibold); FontSize(.em(1)) }
            }
            .heading5 { configuration in
                configuration.label
                    .markdownHeadingLocator(configuration.content, level: 5, sectionID: headingSectionID,
                                            enabled: trackedHeadingLevels.contains(5))
                    .markdownMargin(top: .rem(1.5), bottom: .rem(1))
                    .markdownTextStyle { FontWeight(.semibold); FontSize(.em(0.83)) }
            }
            .heading6 { configuration in
                configuration.label
                    .markdownHeadingLocator(configuration.content, level: 6, sectionID: headingSectionID,
                                            enabled: trackedHeadingLevels.contains(6))
                    .markdownMargin(top: .rem(1.5), bottom: .rem(1))
                    .markdownTextStyle { FontWeight(.semibold); FontSize(.em(0.67)) }
            }
            .paragraph { configuration in
                configuration.label
                    .fixedSize(horizontal: false, vertical: true)
                    .relativeLineSpacing(.em(lineHeight))
                    .markdownMargin(top: .zero, bottom: .em(type.paragraphSpacing))
            }
            .blockquote { configuration in
                HStack(alignment: .top, spacing: max(10, type.quoteInset)) {
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(theme.chromeAccent.opacity(0.55))
                        .frame(width: max(2.5, theme.quoteRuleWidth))
                    if theme.quoteItalic {
                        configuration.label
                            .italic()
                            .foregroundStyle(theme.ink.opacity(theme.quoteTextOpacity))
                    } else {
                        configuration.label
                            .foregroundStyle(theme.ink.opacity(theme.quoteTextOpacity))
                    }
                }
                .padding(.vertical, 8)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(theme.ink.opacity(0.032))
                )
                .markdownMargin(top: .rem(0.5), bottom: .rem(type.paragraphSpacing))
            }
            .code {
                FontFamilyVariant(.monospaced)
                FontSize(.em(theme.inlineCodeScale))
                BackgroundColor(theme.codeBackground)
            }
            .codeBlock { configuration in
                LeafspanCodeBlockView(
                    configuration: configuration,
                    theme: theme,
                    codePadding: type.codePadding,
                    codeCorner: type.codeCorner
                )
                .markdownMargin(top: .rem(0.5), bottom: .rem(type.paragraphSpacing))
            }
            .listItem { configuration in
                configuration.label
                    .markdownMargin(top: .em(type.listSpacing))
            }
            .table { configuration in
                ScrollView(.horizontal) {
                    configuration.label
                        .fixedSize(horizontal: false, vertical: true)
                        .markdownTableBorderStyle(.init(color: theme.ink.opacity(0.14)))
                        .markdownTableBackgroundStyle(.alternatingRows(theme.canvas, theme.codeBackground))
                }
                .scrollIndicators(.automatic)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .markdownMargin(top: .rem(0.4), bottom: .rem(type.paragraphSpacing))
            }
            .tableCell { configuration in
                configuration.label
                    .markdownTextStyle {
                        if configuration.row == 0 {
                            FontWeight(.semibold)
                        }
                    }
                    .relativePadding(.horizontal, length: .em(0.68))
                    .relativePadding(.vertical, length: .em(0.4))
            }
    }
}


private struct LeafspanCodeBlockView: View {
    let configuration: CodeBlockConfiguration
    let theme: NotesTheme
    let codePadding: CGFloat
    let codeCorner: CGFloat

    @Environment(\.notesLanguage) private var language
    @State private var copied = false
    @State private var showingSource = false

    private var richKind: LeafspanRichBlockKind? {
        LeafspanRichBlockKind.detect(language: configuration.language)
    }

    private var languageLabel: String {
        if let richKind {
            return richKind == .mermaid ? "MERMAID" : "LATEX"
        }
        let raw = (configuration.language ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.isEmpty ? "CODE" : raw.uppercased()
    }

    var body: some View {
        let isChinese = language.resolved == .simplifiedChinese

        Group {
            if richKind == .mermaid, LeafspanRichRenderAssets.directoryURL != nil {
                LeafspanDiagramSurface(
                    source: configuration.content,
                    theme: theme,
                    isChinese: isChinese
                )
            } else {
                standardCodeBlock(isChinese: isChinese)
            }
        }
    }

    private func standardCodeBlock(isChinese: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(languageLabel)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(theme.ink.opacity(0.52))
                Spacer(minLength: 8)

                if richKind == .math, LeafspanRichRenderAssets.directoryURL != nil {
                    Button {
                        withAnimation(.easeOut(duration: 0.14)) {
                            showingSource.toggle()
                        }
                    } label: {
                        Text(showingSource
                             ? (isChinese ? "公式" : "Math")
                             : (isChinese ? "源码" : "Source"))
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(theme.ink.opacity(0.65))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(theme.ink.opacity(0.05), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(configuration.content, forType: .string)
                    copied = true
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        copied = false
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .symbolRenderingMode(.monochrome)
                            .font(.system(size: 10.5, weight: .regular))
                        Text(copied
                             ? (isChinese ? "已复制" : "Copied")
                             : (isChinese ? "复制" : "Copy"))
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundStyle(copied ? theme.chromeAccent : theme.ink.opacity(0.62))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(theme.ink.opacity(0.05), in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(theme.ink.opacity(0.032))

            Rectangle()
                .fill(theme.ink.opacity(0.07))
                .frame(height: 0.5)

            if richKind == .math,
               !showingSource,
               LeafspanRichRenderAssets.directoryURL != nil {
                LeafspanRichWebBlockView(
                    kind: .math,
                    source: configuration.content,
                    theme: theme
                )
            } else {
                ScrollView(.horizontal) {
                    configuration.label
                        .fixedSize(horizontal: false, vertical: true)
                        .relativeLineSpacing(.em(0.24))
                        .markdownTextStyle {
                            FontFamilyVariant(.monospaced)
                            FontSize(.em(theme.codeBlockScale))
                        }
                        .padding(codePadding)
                }
            }
        }
        .background(theme.codeBackground)
        .clipShape(RoundedRectangle(cornerRadius: max(8, codeCorner), style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: max(8, codeCorner), style: .continuous)
                .strokeBorder(theme.ink.opacity(0.09), lineWidth: 0.5)
                .allowsHitTesting(false)
        }
    }
}
