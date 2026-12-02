import AppKit
import Foundation
import SwiftUI
import MarkdownUI

/// A leading H1 is the document title. Its source remains an ordinary Markdown line.
enum MarkdownDocumentTitle {
    struct Split {
        let markdown: String
        let title: String
    }

    static func split(_ source: String) -> Split? {
        let firstLine = source.components(separatedBy: "\n").first ?? ""
        let indentation = firstLine.prefix { $0 == " " }.count
        guard indentation <= 3,
              let heading = MarkdownHeadingScanner.heading(in: String(firstLine.dropFirst(indentation))),
              heading.level == 1 else { return nil }
        return Split(markdown: firstLine, title: heading.title)
    }

    static func body(afterFirstLineOf markdown: String) -> String {
        guard let newline = markdown.firstIndex(of: "\n") else { return "" }
        return String(markdown[markdown.index(after: newline)...])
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
    static func hasSharedDefinitions(
        _ text: String,
        codeLines suppliedCodeLines: [Bool]? = nil
    ) -> Bool {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        let codeLines = suppliedCodeLines?.count == lines.count
            ? suppliedCodeLines!
            : MindMapOutline.blockCodeLineFlags(in: text)

        for (index, rawLine) in lines.enumerated() where !codeLines[index] {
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

    static func preparation(
        _ text: String,
        match: SearchHit?,
        anchorFragment: String? = nil,
        codeLines suppliedCodeLines: [Bool]? = nil
    ) -> MarkdownPreviewPreparation {
        // A single giant Markdown view lays out the entire document on the main thread.
        // Large notes without shared reference/footnote definitions can be split at headings:
        // LazyVStack then constructs only the nearby section views. Keep whole-document
        // parsing when definitions are genuinely shared across sections.
        let codeLines = suppliedCodeLines ?? MindMapOutline.blockCodeLineFlags(in: text)
        let hasSharedDefinitions = hasSharedDefinitions(text, codeLines: codeLines)
        let lazySections = text.utf8.count >= 8_000 && !hasSharedDefinitions
        let shouldSplit = match != nil || anchorFragment != nil || lazySections
        let parts = shouldSplit
            ? MarkdownSection.sections(in: text, codeLines: codeLines)
            : [MarkdownSection(id: 0, heading: nil, markdown: text)]

        guard let title = MarkdownDocumentTitle.split(text), let first = parts.first,
              !(hasSharedDefinitions && !shouldSplit) else {
            return MarkdownPreviewPreparation(
                sections: parts.map {
                    ParsedMarkdownSection(
                        source: $0,
                        content: MarkdownContent(MindMapOutline.previewMarkdown(in: $0.markdown))
                    )
                },
                sectionedForNavigation: shouldSplit
            )
        }

        var result = [
            ParsedMarkdownSection(
                source: MarkdownSection(id: Int.min, heading: title.title, markdown: title.markdown),
                content: MarkdownContent(title.markdown),
                isDocumentTitle: true
            )
        ]
        let firstBody = MarkdownDocumentTitle.body(afterFirstLineOf: first.markdown)
        if !firstBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let bodySection = MarkdownSection(id: first.id, heading: nil, markdown: firstBody)
            result.append(ParsedMarkdownSection(
                source: bodySection,
                content: MarkdownContent(MindMapOutline.previewMarkdown(in: bodySection.markdown))
            ))
        }
        result.append(contentsOf: parts.dropFirst().map {
            ParsedMarkdownSection(
                source: $0,
                content: MarkdownContent(MindMapOutline.previewMarkdown(in: $0.markdown))
            )
        })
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
struct MarkdownPreviewContentView: View {
    let content: MarkdownContent

    var body: some View {
        Markdown(content)
            .markdownSoftBreakMode(.lineBreak)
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
    let identity: String
    let theme: NotesTheme
    let fontAdjustment: Double
    let lineAdjustment: Double
    let widthAdjustment: Double
    let onRepairLink: (String) -> Void
    var onDoubleClick: () -> Void = {}
    @Binding var cache: MarkdownPreviewSnapshot?

    private struct RenderKey: Hashable {
        let identity: String
        let revision: UInt64
        let matchID: String?
        let anchorSequence: UInt64?
        let live: Bool
    }

    @State private var renderedRevision = 0
    @State private var preparedAnchorSequence: UInt64?
    @State private var lastAnchorJumpSequence: UInt64?
    @State private var hoveringDocumentPath = false
    @State private var hoveringCopyPathButton = false
    @State private var copiedAbsolutePath = false

    private var scrollHeadings: [MarkdownOutlineHeading] { cache?.scrollHeadings ?? [] }
    private var headingTitles: [Int: String] { cache?.headingTitles ?? [:] }

    private func copyAbsolutePath(_ url: URL) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(
            url.standardizedFileURL.resolvingSymlinksInPath().path,
            forType: .string
        )
    }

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

    var body: some View {
        GeometryReader { geometry in
        let horizontalInset: CGFloat = geometry.size.width < 560 ? 20 : NotesGeometry.documentInset
        let trackedHeadingLevels = Set(scrollHeadings.map(\.level))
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
                        if !live, let selected = model.selected, model.root != nil {
                            HStack(spacing: 6) {
                                Text(NoteTreePresentation.quickOpenFolder(for: selected, in: model.root))
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(hoveringDocumentPath ? .secondary : .tertiary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .help(selected.standardizedFileURL.resolvingSymlinksInPath().path)
                                Button {
                                    copyAbsolutePath(selected)
                                    copiedAbsolutePath = true
                                    Task { @MainActor in
                                        try? await Task.sleep(for: .milliseconds(1200))
                                        copiedAbsolutePath = false
                                    }
                                } label: {
                                    Image(systemName: copiedAbsolutePath ? "checkmark" : "doc.on.doc")
                                        .font(.system(size: 10.5, weight: .medium))
                                        .frame(width: 20, height: 20)
                                        .background(
                                            hoveringCopyPathButton
                                                ? Color.primary.opacity(0.06)
                                                : .clear,
                                            in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        )
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .onHover { hoveringCopyPathButton = $0 }
                                .foregroundStyle(copiedAbsolutePath || hoveringCopyPathButton ? .primary : .secondary)
                                .opacity(hoveringDocumentPath || copiedAbsolutePath ? 1 : 0)
                                .allowsHitTesting(hoveringDocumentPath || copiedAbsolutePath)
                                .help(language.text("Copy Absolute Path"))
                                .accessibilityLabel(language.text("Copy Absolute Path"))
                                .accessibilityIdentifier("pks-copy-absolute-path")
                            }
                            .onHover { hoveringDocumentPath = $0 }
                            .accessibilityElement(children: .contain)
                            .accessibilityIdentifier("pks-document-path-row")
                            .padding(.bottom, 12)
                        }
                        ForEach(rendered) { part in
                            MarkdownPreviewContentView(content: part.content)
                                .markdownTheme(.pksReading(
                                theme,
                                fontAdjustment: fontAdjustment,
                                lineAdjustment: lineAdjustment,
                                centerDocumentTitle: part.isDocumentTitle,
                                headingSectionID: part.source.heading == nil ? nil : part.id,
                                trackedHeadingLevels: trackedHeadingLevels
                            ))
                                .font(.system(size: theme.typography.bodySize + fontAdjustment,
                                              design: theme.typography.design))
                                .markdownImageProvider(LocalMarkdownImageProvider(note: model.selected, root: model.root))
                                .environment(\.openURL, OpenURLAction { url in
                                    if url.scheme == nil || url.isFileURL {
                                        _ = model.openInternalLink(
                                            url,
                                            onUnresolved: { onRepairLink(url.relativeString) }
                                        )
                                        return .handled
                                    }
                                    return ["http", "https"].contains(url.scheme?.lowercased() ?? "")
                                        ? .systemAction : .discarded
                                })
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, NotesGeometry.markdownSectionVerticalInset)
                                .id(part.id)
                        }
                    }
                    .scrollTargetLayout()
                    .coordinateSpace(.named("markdown-reading-content"))
                    .background {
                        GeometryReader { contentGeometry in
                            Color.clear.preference(
                                key: MarkdownScrollMetricsKey.self,
                                value: MarkdownScrollMetrics(
                                    contentOriginY: contentGeometry.frame(
                                        in: .named("markdown-reading-viewport")
                                    ).minY
                                )
                            )
                        }
                    }
                    .frame(maxWidth: theme.typography.pageWidth + widthAdjustment, alignment: .topLeading)
                    .frame(maxWidth: .infinity, alignment: .top)
                    .padding(.horizontal, horizontalInset)
                    .padding(.vertical, NotesGeometry.documentInset)
                    .simultaneousGesture(TapGesture(count: 2).onEnded { onDoubleClick() })
                }
            }
            .modifier(ReadingPositionRestoration(
                identity: identity, history: model.navigationHistory,
                ready: !rendered.isEmpty,
                hasExplicitTarget: model.activeMatch != nil
                    || model.markdownAnchorRequest?.note.standardizedFileURL.path == identity
            ))
            .coordinateSpace(.named("markdown-reading-viewport"))
            .overlayPreferenceValue(MarkdownScrollMetricsKey.self) { metrics in
                if !rendered.isEmpty, !scrollHeadings.isEmpty {
                    MarkdownPreviewScrollOutline(headings: scrollHeadings, titles: headingTitles,
                                                 locations: metrics.locations,
                                                 contentOriginY: metrics.contentOriginY ?? 0,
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
            .onChange(of: renderedRevision) { _, _ in
                jumpToNavigation(scroll)
            }
            .onChange(of: model.matchJumpSequence) { _, _ in
                jumpToNavigation(scroll)
            }
            .onChange(of: model.markdownAnchorRequest?.sequence) { _, _ in
                jumpToNavigation(scroll)
            }
        }
        }
        .background(theme.canvas)
        .accessibilityIdentifier("pks-markdown-preview")
        .task(id: RenderKey(
            identity: identity,
            revision: revision,
            matchID: model.activeMatch?.id,
            anchorSequence: anchorRequest?.sequence,
            live: live
        )) {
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
                do { try await Task.sleep(for: .milliseconds(260)) }
                catch { return }
            }
            guard !Task.isCancelled else { return }
            let input = source
            let documentID = identity
            let documentRevision = revision
            let parser = Task.detached(priority: .userInitiated) {
                // Fenced/indented code recognition is the expensive structural scan used by
                // preview splitting and outline extraction. Compute it once per revision.
                let codeLines = MindMapOutline.blockCodeLineFlags(in: input)
                let preparation = MarkdownPreviewParsing.preparation(
                    input,
                    match: match,
                    anchorFragment: anchor?.fragment,
                    codeLines: codeLines
                )
                let headings = MarkdownOutline.scrollHeadings(in: input, codeLines: codeLines)
                let titles = Dictionary(uniqueKeysWithValues: headings.map {
                    ($0.id, MarkdownScrollOutlineTracking.title(for: $0))
                })
                return (preparation, headings, titles)
            }
            defer { parser.cancel() }
            let (preparation, headings, titles) = await parser.value
            guard !Task.isCancelled else { return }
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
                HStack(alignment: .top, spacing: type.quoteInset) {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(theme.ink.opacity(theme.quoteRuleOpacity))
                        .frame(width: theme.quoteRuleWidth)
                    if theme.quoteItalic {
                        configuration.label
                            .italic()
                            .foregroundStyle(theme.ink.opacity(theme.quoteTextOpacity))
                    } else {
                        configuration.label
                            .foregroundStyle(theme.ink.opacity(theme.quoteTextOpacity))
                    }
                }
                .markdownMargin(top: .rem(0.5), bottom: .rem(type.paragraphSpacing))
            }
            .code {
                FontFamilyVariant(.monospaced)
                FontSize(.em(theme.inlineCodeScale))
                BackgroundColor(theme.codeBackground)
            }
            .codeBlock { configuration in
                ScrollView(.horizontal) {
                    configuration.label
                        .fixedSize(horizontal: false, vertical: true)
                        .relativeLineSpacing(.em(0.24))
                        .markdownTextStyle {
                            FontFamilyVariant(.monospaced)
                            FontSize(.em(theme.codeBlockScale))
                        }
                        .padding(type.codePadding)
                }
                .background(theme.codeBackground)
                .clipShape(RoundedRectangle(cornerRadius: type.codeCorner))
                .overlay {
                    RoundedRectangle(cornerRadius: type.codeCorner)
                        .strokeBorder(theme.ink.opacity(0.08), lineWidth: 0.5)
                }
                .markdownMargin(top: .rem(0.5), bottom: .rem(type.paragraphSpacing))
            }
            .listItem { configuration in
                configuration.label
                    .markdownMargin(top: .em(type.listSpacing))
            }
            .table { configuration in
                configuration.label
                    .fixedSize(horizontal: false, vertical: true)
                    .markdownTableBorderStyle(.init(color: theme.ink.opacity(0.14)))
                    .markdownTableBackgroundStyle(.alternatingRows(theme.canvas, theme.codeBackground))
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
