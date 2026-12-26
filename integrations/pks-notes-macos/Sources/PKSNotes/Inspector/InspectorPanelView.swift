import LeafspanShared
import SwiftUI

/// Unified persistent right Inspector for Leafspan:
/// - Markdown: Outline | Links
/// - PDF: PDF Outline | Links
/// - MindMap: Node Details | Links
struct InspectorPanelView: View {
    @Environment(\.notesLanguage) private var language
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var model: NotesModel
    @EnvironmentObject private var purchases: ProPurchases
    @ObservedObject var relationshipState: WorkspaceRelationshipPresentationState

    let theme: NotesTheme
    @ObservedObject var pdfReaderController: PDFReaderController
    @ObservedObject var pdfAnnotationStore: PDFAnnotationStore
    let outlineHeadings: [MarkdownOutlineHeading]
    let outgoingLinkPresentations: [RelationshipLinkPresentation]
    let showingMindMap: Bool
    let mindMapSelectionLine: Int?
    let hasPrimaryInspectorContent: Bool
    let auxiliaryListPresentation: String

    @Binding var showingOutline: Bool
    @Binding var showingBacklinks: Bool
    @Binding var showingPDFAnnotations: Bool
    @Binding var showingProUpsell: Bool
    var onRequestPro: ((LeafspanProFeature) -> Void)? = nil

    let onJumpToOutlineHeading: (MarkdownOutlineHeading) -> Void
    let onBeginLinkRepair: (String) -> Void
    let onOpenBacklinkLocation: (NoteBacklink, NoteBacklinkLocation) -> Void
    let onBeginMindMapLink: (Int, Bool) -> Void
    let onRevealMarkdownLine: (Int) -> Void
    let onJumpToPDFAnnotation: (PDFStudyAnnotation) -> Void
    var onJumpToCitedRegion: (PDFCitedRegion) -> Void = { _ in }
    var onOpenCitedRegionSource: (PDFCitedRegion) -> Void = { _ in }
    let onExportPDFAnnotations: () -> Void
    let onProjectPDFToMindMap: () -> Void

    var inspectedDocumentTitle: String? = nil
    var inspectedDocumentIcon: String = "doc.text"
    var inspectedDocumentURL: URL? = nil
    var inspectedPDFURL: URL? = nil
    var inspectedIsMarkdown: Bool = true
    var inspectedIsEmptyPicker: Bool = false
    var isDualPane: Bool = false
    var inspectedPane: WorkbenchSlot = .primary
    var isInspectorLocked: Bool = false
    var primaryPaneTitle: String = ""
    var secondaryPaneTitle: String = ""
    var onSelectInspectedPane: (WorkbenchSlot) -> Void = { _ in }
    var onToggleInspectorLock: () -> Void = {}
    var onOpenOutgoingLink: ((RelationshipLinkPresentation, Bool) -> Void)? = nil
    var onOpenBacklinkLocationInPane: ((NoteBacklink, NoteBacklinkLocation, Bool) -> Void)? = nil
    var onOpenRelatedHit: ((SearchHit, Bool) -> Void)? = nil
    var onRefreshRelationships: (() -> Void)? = nil
    var onLoadMoreCloudBacklinks: (() -> Void)? = nil

    @State private var selectedAnnotationColorFilter: PDFHighlightColor?

    var body: some View {
        auxiliaryListPanel
    }

    private func relationshipSectionTitle(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 5)
    }

    @ViewBuilder
    private func relationshipEmpty(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
    }

    private var otherPaneSymbol: String {
        if isDualPane {
            return inspectedPane == .primary
                ? "rectangle.righthalf.inset.filled"
                : "rectangle.lefthalf.inset.filled"
        }
        return "rectangle.split.2x1"
    }

    private var otherPaneHelp: String {
        language.text(isDualPane ? "Open in other pane" : "Open in split pane")
    }

    @ViewBuilder
    private var dualPaneSourceBar: some View {
        if isDualPane {
            VStack(spacing: 0) {
                HStack(spacing: 4) {
                    dualPaneSourcePill(
                        slot: .primary,
                        badge: language.text("Left"),
                        title: primaryPaneTitle
                    )
                    dualPaneSourcePill(
                        slot: .secondary,
                        badge: language.text("Right"),
                        title: secondaryPaneTitle
                    )
                    Button(action: onToggleInspectorLock) {
                        Image(systemName: isInspectorLocked ? "lock.fill" : "lock.open")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(isInspectorLocked ? theme.brandAccent : .secondary)
                            .frame(width: 22, height: 22)
                            .background(
                                isInspectorLocked
                                    ? theme.brandAccent.opacity(colorScheme == .dark ? 0.18 : 0.12)
                                    : Color.clear,
                                in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(language.text(isInspectorLocked
                        ? "Unlock inspector to follow active pane"
                        : "Lock inspector to current pane"))
                    .accessibilityLabel(language.text(isInspectorLocked
                        ? "Unlock inspector to follow active pane"
                        : "Lock inspector to current pane"))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(theme.chromeToolbarSurface(for: colorScheme).opacity(0.65))

                Rectangle()
                    .fill(NotesGeometry.chromeHairline(for: colorScheme))
                    .frame(height: 0.5)
            }
            .accessibilityIdentifier("pks-inspector-dual-pane-source-bar")
        }
    }

    private func dualPaneSourcePill(slot: WorkbenchSlot, badge: String, title: String) -> some View {
        let selected = inspectedPane == slot
        return Button {
            onSelectInspectedPane(slot)
        } label: {
            HStack(spacing: 4) {
                Text(badge)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(selected ? theme.brandAccent : .secondary)
                Text(title.isEmpty ? badge : title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(selected ? .primary : .secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(
                selected
                    ? Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.07)
                    : Color.clear,
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(title.isEmpty ? badge : "\(badge): \(title)")
    }

    @ViewBuilder
    private func relationshipButton(
        title: String,
        detail: String,
        symbol: String,
        hoverActionTitle: String? = nil,
        interactionHint: String? = nil,
        secondaryActionSymbol: String? = nil,
        secondaryActionHelp: String? = nil,
        onSecondaryAction: (() -> Void)? = nil,
        action: @escaping () -> Void
    ) -> some View {
        RelationshipRowButton(
            title: title,
            detail: detail,
            symbol: symbol,
            hoverActionTitle: hoverActionTitle,
            interactionHint: interactionHint,
            secondaryActionSymbol: secondaryActionSymbol,
            secondaryActionHelp: secondaryActionHelp,
            onSecondaryAction: onSecondaryAction,
            action: action
        )
    }


    private var relationshipsPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            if inspectedIsEmptyPicker {
                Text(language.text("Choose a file in this pane to view its outline and links."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    Color.clear.frame(height: 4)
                    HStack(spacing: 7) {
                        LeafspanIcon(systemName: inspectedDocumentIcon, size: 15)
                            .foregroundStyle(Color.primary.opacity(0.72))
                        Text(inspectedDocumentTitle ?? model.title)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 10)

                    LocalRelationshipGraphView(
                        centerURL: LocalRelationshipGraphView.resolvedCenterURL(inspectedDocumentURL: inspectedDocumentURL, inspectedPDFURL: inspectedPDFURL, selectedURL: model.selected),
                        centerTitle: inspectedDocumentTitle ?? model.title,
                        root: model.root,
                        outgoingLinks: inspectedIsMarkdown ? outgoingLinkPresentations : [],
                        backlinks: relationshipState.backlinks,
                        theme: theme,
                        onOpenPath: { model.openFile(URL(fileURLWithPath: $0)) },
                        onOpenLinkTarget: { target in _ = model.openKnowledgeLink(target, onUnresolved: { onBeginLinkRepair(target) }) }
                    )

                if inspectedIsMarkdown {
                    relationshipSectionTitle(language.text("Links from this note"))
                    if outgoingLinkPresentations.isEmpty {
                        relationshipEmpty(language.text("No links from this note."))
                    } else {
                        ForEach(Array(outgoingLinkPresentations.enumerated()), id: \.offset) { _, presentation in
                            let link = presentation.link
                            let canOpenInOtherPane: Bool = switch presentation.kind {
                            case .currentDocument, .leafspanNote, .leafspanPDF, .workspaceFile:
                                true
                            case .web, .unavailable:
                                false
                            }
                            relationshipButton(
                                title: MindMapOutline.displayMarkdownLinkLabel(link.label),
                                detail: presentation.detail(language: language),
                                symbol: presentation.kind.symbol,
                                hoverActionTitle: presentation.kind.hoverActionTitle(language: language),
                                interactionHint: presentation.kind.interactionHint(language: language),
                                secondaryActionSymbol: canOpenInOtherPane ? otherPaneSymbol : nil,
                                secondaryActionHelp: canOpenInOtherPane ? otherPaneHelp : nil,
                                onSecondaryAction: canOpenInOtherPane ? {
                                    if let onOpenOutgoingLink {
                                        onOpenOutgoingLink(presentation, true)
                                    }
                                } : nil
                            ) {
                                if let onOpenOutgoingLink {
                                    onOpenOutgoingLink(presentation, false)
                                } else if presentation.kind == .unavailable {
                                    onBeginLinkRepair(link.target)
                                } else {
                                    showingBacklinks = false
                                    _ = model.openKnowledgeLink(
                                        link.target,
                                        onUnresolved: { onBeginLinkRepair(link.target) }
                                    )
                                }
                            }
                            .contextMenu {
                                if canOpenInOtherPane, let onOpenOutgoingLink {
                                    Button(otherPaneHelp) {
                                        onOpenOutgoingLink(presentation, true)
                                    }
                                }
                                Button(language.text("Change link target…")) {
                                    onBeginLinkRepair(link.target)
                                }
                            }
                        }
                    }
                    Color.clear.frame(height: 10)
                }

                relationshipSectionTitle(language.text(inspectedPDFURL == nil
                                                      ? "Notes linking here"
                                                      : "Linked Notes"))
                if relationshipState.loadingBacklinks {
                    relationshipEmpty(language.text(inspectedPDFURL == nil
                                                    ? "Finding notes that link here…"
                                                    : "Finding notes linked to this PDF…"))
                } else if relationshipState.backlinks.isEmpty {
                    relationshipEmpty(language.text(relationshipState.backlinkSkippedCloudFiles > 0
                                                    ? "No local backlinks found yet."
                                                    : (inspectedPDFURL == nil
                                                        ? "No backlinks in this workspace."
                                                        : "No notes link to this PDF yet.")))
                } else {
                    ForEach(relationshipState.backlinks) { backlink in
                        ForEach(backlink.locations) { location in
                            let lineLabel = location.count > 1
                                ? "L\(location.lineIndex + 1) · \(location.count) \(language.text("references"))"
                                : "L\(location.lineIndex + 1)"
                            let detail = location.context.isEmpty
                                ? lineLabel
                                : "\(lineLabel) · \(location.context)"
                            relationshipButton(
                                title: backlink.title,
                                detail: detail,
                                symbol: "arrow.turn.up.left",
                                interactionHint: language.text("Open in Leafspan"),
                                secondaryActionSymbol: otherPaneSymbol,
                                secondaryActionHelp: otherPaneHelp,
                                onSecondaryAction: {
                                    if let onOpenBacklinkLocationInPane {
                                        onOpenBacklinkLocationInPane(backlink, location, true)
                                    } else {
                                        onOpenBacklinkLocation(backlink, location)
                                    }
                                }
                            ) {
                                if let onOpenBacklinkLocationInPane {
                                    onOpenBacklinkLocationInPane(backlink, location, false)
                                } else {
                                    onOpenBacklinkLocation(backlink, location)
                                }
                            }
                            .contextMenu {
                                Button(otherPaneHelp) {
                                    if let onOpenBacklinkLocationInPane {
                                        onOpenBacklinkLocationInPane(backlink, location, true)
                                    } else {
                                        onOpenBacklinkLocation(backlink, location)
                                    }
                                }
                            }
                        }
                    }
                }
                if relationshipState.backlinkSkippedCloudFiles > 0 {
                    relationshipEmpty(String(
                        format: language.text("Cloud-only notes skipped: %d"),
                        relationshipState.backlinkSkippedCloudFiles
                    ))
                    Button(language.text("Check up to 6 more cloud notes")) {
                        if let onLoadMoreCloudBacklinks {
                            onLoadMoreCloudBacklinks()
                        } else {
                            model.loadMoreCloudBacklinks()
                        }
                    }
                    .buttonStyle(.borderless)
                    .disabled(relationshipState.loadingBacklinks)
                    .help(language.text("Download a small batch only when requested."))
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)
                }

                if inspectedIsMarkdown {
                    Divider()
                        .opacity(0.42)
                        .padding(.horizontal, 14)
                        .padding(.top, 10)
                    relationshipSectionTitle(language.text("Suggested by content"))
                    Text(language.text("Suggestions based on content; not direct links."))
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 4)
                    if relationshipState.loadingRelated {
                        relationshipEmpty(language.text("Finding related knowledge…"))
                    } else if let error = relationshipState.relatedError {
                        relationshipEmpty(language.text(error))
                    } else if relationshipState.relatedHits.isEmpty {
                        relationshipEmpty(language.text("No related results."))
                    } else {
                        ForEach(relationshipState.relatedHits) { hit in
                            let source = language.text(hit.sourceLabel)
                            let snippet = hit.snippet?.trimmingCharacters(in: .whitespacesAndNewlines)
                            let isLocalHit = hit.webURL == nil && hit.localFileURL != nil
                            relationshipButton(
                                title: hit.title,
                                detail: snippet.flatMap { $0.isEmpty ? nil : "\(source) · \($0)" }
                                    ?? source,
                                symbol: hit.webURL == nil ? "doc.text.magnifyingglass" : "globe",
                                interactionHint: language.text(
                                    hit.webURL == nil ? "Open in Leafspan" : "Open in browser"
                                ),
                                secondaryActionSymbol: isLocalHit ? otherPaneSymbol : nil,
                                secondaryActionHelp: isLocalHit ? otherPaneHelp : nil,
                                onSecondaryAction: isLocalHit ? {
                                    if let onOpenRelatedHit {
                                        onOpenRelatedHit(hit, true)
                                    } else {
                                        model.openResult(hit)
                                    }
                                } : nil
                            ) {
                                if let onOpenRelatedHit {
                                    onOpenRelatedHit(hit, false)
                                } else {
                                    showingBacklinks = false
                                    model.openResult(hit)
                                }
                            }
                        }
                    }
                }
            }
            .padding(.trailing, 10)
            .padding(.bottom, 16)
            .accessibilityIdentifier("pks-relationships-scroll")
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func inspectorTabPill(selected: Bool) -> some View {
        Capsule()
            .fill(
                colorScheme == .dark
                    ? Color.white.opacity(0.15)
                    : Color.white.opacity(0.92)
            )
            .shadow(
                color: Color.black.opacity(colorScheme == .dark ? 0.22 : 0.06),
                radius: 3,
                x: 0,
                y: 1
            )
            .opacity(selected ? 1 : 0)
            .allowsHitTesting(false)
    }

    private var auxiliaryInspectorSwitcher: some View {
        HStack(spacing: 2) {
            Button {
                showingOutline = true
                showingBacklinks = false
                showingPDFAnnotations = false
            } label: {
                Text(language.text(showingMindMap ? "Node Details" : "Outline"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(showingOutline ? .primary : .secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background {
                        inspectorTabPill(selected: showingOutline)
                    }
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(!hasPrimaryInspectorContent && inspectedPDFURL == nil)

            if let pdf = inspectedPDFURL {
                let count = pdfAnnotationStore.annotations(for: pdf, in: model.root).count + pdfReaderController.citedRegionCount
                let isChinese = language.resolved == .simplifiedChinese
                Button {
                    showingPDFAnnotations = true
                    showingOutline = false
                    showingBacklinks = false
                } label: {
                    Text(count > 0
                         ? "\(isChinese ? "批注" : "Notes") (\(count))"
                         : (isChinese ? "批注" : "Notes"))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(showingPDFAnnotations ? .primary : .secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background {
                            inspectorTabPill(selected: showingPDFAnnotations)
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("pks-inspector-tab-annotations")
            }

            Button {
                if ProAccess.allows(.relationships, unlocked: purchases.unlocked) {
                    let wasShowingBacklinks = showingBacklinks
                    showingOutline = false
                    showingPDFAnnotations = false
                    showingBacklinks = true
                    if !wasShowingBacklinks, onRefreshRelationships == nil {
                        model.loadRelationships()
                    }
                } else if let onRequestPro { onRequestPro(.relationships) } else { showingProUpsell = true }
            } label: {
                HStack(spacing: 4) {
                    Text(language.text("Links")).font(.system(size: 11.5, weight: .medium)).foregroundStyle(showingBacklinks ? .primary : .secondary)
                    if purchases.shouldShowBadge(for: .relationships) { LeafspanProBadge(compact: true) }
                }
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background { inspectorTabPill(selected: showingBacklinks) }
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(2.5)
        .background(
            Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.045),
            in: Capsule()
        )
        .overlay {
            Capsule()
                .strokeBorder(
                    Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.05),
                    lineWidth: 0.5
                )
                .allowsHitTesting(false)
        }
        .transaction { $0.animation = nil }
    }

    private var primaryInspectorPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            if inspectedIsEmptyPicker {
                Text(language.text("Choose a file in this pane to view its outline and links."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else if showingMindMap && inspectedPane == .primary {
                mindMapInspectorDetailsContent
            } else if inspectedPDFURL != nil {
                pdfInspectorOutlineContent
            } else if !inspectedIsMarkdown {
                Text(language.text("No outline for this file type."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else if outlineHeadings.isEmpty {
                Text(language.text("No document outline"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                        ForEach(outlineHeadings) { heading in
                            let indent = CGFloat(max(0, min(heading.level - 1, 4))) * 12
                            LeafspanHoverContainer { isHovered in
                                Button {
                                    onJumpToOutlineHeading(heading)
                                    if auxiliaryListPresentation == "sheet" { showingOutline = false }
                                } label: {
                                    Text(heading.title)
                                        .font(.system(
                                            size: heading.level == 1 ? 13 : 12.5,
                                            weight: heading.level == 1 ? .semibold : (heading.level == 2 ? .medium : .regular)
                                        ))
                                        .foregroundStyle(heading.level <= 2 ? .primary : .secondary)
                                        .lineLimit(2)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.leading, 12 + indent)
                                        .padding(.trailing, 12)
                                        .padding(.vertical, heading.level == 1 ? 8 : 6)
                                        .background(
                                            isHovered
                                                ? Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.04)
                                                : .clear,
                                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        )
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("pks-outline-heading-\(heading.id)")
                            }
                        }
                    }
                .padding(.leading, 10)
                .padding(.trailing, 18)
                .padding(.top, 6)
                .padding(.bottom, 18)
                .accessibilityIdentifier("pks-outline-list")
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private var auxiliaryListPanel: some View {
        let isRefreshingLinks = showingBacklinks
            && (relationshipState.loadingBacklinks || relationshipState.loadingRelated)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                if showingBacklinks && !hasPrimaryInspectorContent && inspectedPDFURL == nil {
                    Text(language.text("Relationships"))
                        .font(.system(size: 12.5, weight: .semibold))
                } else {
                    auxiliaryInspectorSwitcher
                }
                Spacer()
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 16, height: 16)
                    .opacity(isRefreshingLinks ? 1 : 0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(!isRefreshingLinks)
                LeafspanHoverIconButton(
                    symbol: "xmark",
                    size: 24,
                    cornerRadius: 6,
                    symbolSize: 13
                ) {
                    showingOutline = false
                    showingBacklinks = false
                    showingPDFAnnotations = false
                }
                .accessibilityLabel(language.text("Close"))
            }
            .padding(.horizontal, 12)
            .frame(height: NotesGeometry.auxiliaryPanelHeaderHeight)

            dualPaneSourceBar

            if showingPDFAnnotations, let pdf = inspectedPDFURL {
                pdfAnnotationsFilterBar(pdf: pdf)
            }

            // Single persistent ScrollView: avoids both destroying/recreating NSScrollView
            // and stacking overlapping NSScrollViews in a ZStack (which causes layer flush flicker).
            ScrollView(.vertical) {
                Group {
                    if showingOutline {
                        primaryInspectorPane
                    } else if showingPDFAnnotations, let pdf = inspectedPDFURL {
                        pdfAnnotationsListContent(pdf: pdf)
                    } else {
                        relationshipsPanel
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .scrollIndicators(.hidden)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .transaction { $0.animation = nil }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.canvas)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pks-auxiliary-list-panel")
    }

    private func pdfAnnotationsFilterBar(pdf: URL) -> some View {
        let isChinese = language.resolved == .simplifiedChinese
        let allItems = pdfAnnotationStore.annotations(for: pdf, in: model.root)

        return HStack(spacing: 6) {
                Button {
                    selectedAnnotationColorFilter = nil
                } label: {
                    Text(isChinese ? "全部" : "All")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(selectedAnnotationColorFilter == nil ? .primary : .secondary)
                        .padding(.horizontal, 8)
                        .frame(height: 22)
                        .background(
                            selectedAnnotationColorFilter == nil
                                ? Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.08)
                                : .clear,
                            in: Capsule()
                        )
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selectedAnnotationColorFilter == nil ? .isSelected : [])
                .accessibilityRemoveTraits(selectedAnnotationColorFilter == nil ? [] : .isSelected)
                .accessibilityIdentifier("pks-pdf-color-filter-all")

                ForEach(PDFHighlightColor.allCases) { color in
                    Button {
                        selectedAnnotationColorFilter = (selectedAnnotationColorFilter == color) ? nil : color
                    } label: {
                        Circle()
                            .fill(color.swiftUIColor)
                            .frame(width: 12, height: 12)
                            .overlay {
                                if selectedAnnotationColorFilter == color {
                                    Circle()
                                        .strokeBorder(Color.primary, lineWidth: 1.5)
                                        .padding(-2)
                                }
                            }
                            .frame(width: 20, height: 22)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(color.label(chinese: isChinese))
                    .accessibilityLabel(isChinese ? "按\(color.label(chinese: true))批注筛选" : "Filter by \(color.label(chinese: false)) highlights")
                    .accessibilityAddTraits(selectedAnnotationColorFilter == color ? .isSelected : [])
                    .accessibilityRemoveTraits(selectedAnnotationColorFilter == color ? [] : .isSelected)
                    .accessibilityIdentifier("pks-pdf-color-filter-\(color.rawValue)")
                }

                Spacer()

                if !allItems.isEmpty && model.root != nil {
                    Button {
                        onExportPDFAnnotations()
                    } label: {
                        HStack(spacing: 4) {
                            LeafspanIcon(systemName: "doc.badge.plus", size: 12)
                            Text(isChinese ? "汇总为笔记" : "Export Note")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .padding(.horizontal, 9)
                        .frame(height: 22)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay {
                            Capsule()
                                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5)
                                .allowsHitTesting(false)
                        }
                    }
                    .buttonStyle(.plain)
                    .help(isChinese ? "将全部高亮与批注导出为一篇结构化 Markdown 笔记" : "Export all highlights and notes to a Markdown note")
                    .accessibilityIdentifier("pks-pdf-export-annotations")
                }

                if model.root != nil {
                    Button {
                        onProjectPDFToMindMap()
                    } label: {
                        HStack(spacing: 4) {
                            LeafspanIcon(systemName: "point.3.connected.trianglepath.dotted", size: 12)
                            Text(isChinese ? "思维导图" : "Mind Map")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .padding(.horizontal, 9)
                        .frame(height: 22)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay {
                            Capsule()
                                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5)
                                .allowsHitTesting(false)
                        }
                    }
                    .buttonStyle(.plain)
                    .help(isChinese ? "将 PDF 目录与高亮批注投影为可编辑思维导图并保留页码回链" : "Project PDF outline and highlights into an editable Mind Map with page backlinks")
                    .accessibilityIdentifier("pks-pdf-project-mindmap")
                }
            }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private func pdfAnnotationsListContent(pdf: URL) -> some View {
        let isChinese = language.resolved == .simplifiedChinese
        let allItems = pdfAnnotationStore.annotations(for: pdf, in: model.root)
        let filtered = selectedAnnotationColorFilter == nil ? allItems : allItems.filter { $0.color == selectedAnnotationColorFilter }
        let visibleCitedRegions = selectedAnnotationColorFilter == nil ? pdfReaderController.citedRegions : []

        if filtered.isEmpty && visibleCitedRegions.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(selectedAnnotationColorFilter == nil
                     ? (isChinese ? "暂无 PDF 批注" : "No PDF highlights yet")
                     : (isChinese ? "该颜色下暂无批注" : "No highlights in this color"))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                if allItems.isEmpty {
                    Text(isChinese
                         ? "选中 PDF 文字后，在底部悬浮栏点颜色圆点即可原位高亮或添加批注。"
                         : "Select text in the PDF and pick a highlight color in the floating bar.")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                        ForEach(filtered) { item in
                            LeafspanHoverContainer { isHovered in
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(alignment: .top, spacing: 8) {
                                        RoundedRectangle(cornerRadius: 1.5)
                                            .fill(item.color.swiftUIColor)
                                            .frame(width: 3)
                                        VStack(alignment: .leading, spacing: 4) {
                                            if !item.quote.isEmpty {
                                                Text(item.quote)
                                                    .font(.system(size: 12))
                                                    .foregroundStyle(.primary)
                                                    .lineLimit(4)
                                                    .frame(maxWidth: .infinity, alignment: .leading)
                                            }
                                            if !item.note.isEmpty {
                                                Text(item.note)
                                                    .font(.system(size: 12))
                                                    .foregroundStyle(.secondary)
                                                    .frame(maxWidth: .infinity, alignment: .leading)
                                            }
                                            HStack(spacing: 6) {
                                                Text("p.\(item.page)")
                                                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                                                    .foregroundStyle(.tertiary)
                                                Spacer()
                                                if isHovered {
                                                    Button {
                                                        pdfAnnotationStore.delete(id: item.id, for: pdf, in: model.root)
                                                    } label: {
                                                        LeafspanIcon(systemName: "trash", size: 12)
                                                            .foregroundStyle(.secondary)
                                                    }
                                                    .buttonStyle(.plain)
                                                    .help(isChinese ? "删除批注" : "Delete highlight")
                                                }
                                            }
                                        }
                                    }
                                }
                                .padding(10)
                                .background(Color.primary.opacity(isHovered ? (colorScheme == .dark ? 0.08 : 0.05) : (colorScheme == .dark ? 0.04 : 0.025)), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                                .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                                .onTapGesture { onJumpToPDFAnnotation(item) }
                                .accessibilityAddTraits(.isButton)
                            }
                        }

                        MacPDFCitedRegionsListView(
                            citedRegions: visibleCitedRegions, hasHighlightsAbove: !filtered.isEmpty,
                            isChinese: isChinese, colorScheme: colorScheme,
                            onJumpToCitedRegion: onJumpToCitedRegion, onOpenCitedRegionSource: onOpenCitedRegionSource
                        )
                    }
            .padding(.leading, 10).padding(.trailing, 18).padding(.top, 4).padding(.bottom, 18)
            .accessibilityIdentifier("pks-pdf-annotations-list")
        }
    }

    @ViewBuilder
    private var pdfInspectorOutlineContent: some View {
        if pdfReaderController.outline.isEmpty {
            Text(language.text("No document outline"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                    ForEach(pdfReaderController.outline) { entry in
                        let indent = CGFloat(max(0, min(entry.depth, 4))) * 12
                        LeafspanHoverContainer { isHovered in
                            Button {
                                pdfReaderController.goToOutline(entry)
                                if auxiliaryListPresentation == "sheet" { showingOutline = false }
                            } label: {
                                HStack(alignment: .firstTextBaseline, spacing: 6) {
                                    Text(entry.title)
                                        .font(.system(
                                            size: entry.depth == 0 ? 13 : 12.5,
                                            weight: entry.depth == 0 ? .semibold : (entry.depth == 1 ? .medium : .regular)
                                        ))
                                        .foregroundStyle(entry.depth <= 1 ? .primary : .secondary)
                                        .lineLimit(2)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    Text("\(entry.pageIndex + 1)")
                                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(.leading, 12 + indent)
                                .padding(.trailing, 12)
                                .padding(.vertical, entry.depth == 0 ? 8 : 6)
                                .background(
                                    isHovered
                                        ? Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.04)
                                        : .clear,
                                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(PDFOutlineAccessibility.label(for: entry, language: language))
                            .accessibilityIdentifier("pks-pdf-inspector-outline-\(entry.id)")
                        }
                    }
                }
            .padding(.leading, 10)
            .padding(.trailing, 18)
            .padding(.top, 6)
            .padding(.bottom, 18)
            .accessibilityIdentifier("pks-pdf-inspector-outline-list")
        }
    }

    @ViewBuilder
    private func mindMapActionRow(
        title: String,
        symbol: String,
        action: @escaping () -> Void
    ) -> some View {
        LeafspanHoverContainer { isHovered in
            Button(action: action) {
                HStack(spacing: 8) {
                    LeafspanIcon(systemName: symbol, size: 15)
                        .foregroundStyle(isHovered ? Color.primary : Color.secondary)
                        .frame(width: 16, height: 16)
                    Text(title)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(isHovered ? Color.primary : Color.primary.opacity(0.84))
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    isHovered
                        ? Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.045)
                        : Color.clear,
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private var mindMapInspectorDetailsContent: some View {
        let nodes = MindMapOutline.nodes(in: model.draft)
        let activeNode = mindMapSelectionLine.flatMap { id in nodes.first(where: { $0.id == id }) } ?? nodes.first
        if let node = activeNode {
            let presentation = MindMapOutline.presentation(for: node.title)
            let notes = presentation.body
            VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(MindMapTitleEmphasis.display(presentation.title))
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                        Text("\(language.text("Level")) \(node.depth + 1)")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 4)

                    if !notes.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(language.text("Notes").uppercased())
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.tertiary)
                            Text(notes)
                                .font(.system(size: 12.5))
                                .foregroundStyle(.primary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, 4)
                    }

                    if !presentation.links.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(language.text("Linked Sources").uppercased())
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 4)
                                .padding(.bottom, 2)
                            ForEach(Array(presentation.links.enumerated()), id: \.offset) { _, link in
                                LeafspanHoverContainer { isHovered in
                                    Button {
                                        _ = model.openKnowledgeLink(
                                            link.target,
                                            onUnresolved: { onBeginLinkRepair(link.target) }
                                        )
                                    } label: {
                                        HStack(spacing: 7) {
                                            LeafspanIcon(systemName: "link", size: 14)
                                                .foregroundStyle(isHovered ? theme.brandAccent : .secondary)
                                                .frame(width: 16, height: 16)
                                            Text(link.label)
                                                .font(.system(size: 12.5))
                                                .foregroundStyle(isHovered ? theme.brandAccent : .primary)
                                                .lineLimit(2)
                                            Spacer(minLength: 0)
                                        }
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 6)
                                        .background(
                                            isHovered
                                                ? Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.045)
                                                : Color.clear,
                                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        )
                                        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                    .help(link.target)
                                }
                            }
                        }
                    }

                    if notes.isEmpty && presentation.links.isEmpty {
                        Text(language.text("No attached notes or links"))
                            .font(.system(size: 12.5))
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 4)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        mindMapActionRow(
                            title: language.text("Link Note"),
                            symbol: "doc.text"
                        ) {
                            onBeginMindMapLink(node.id, false)
                        }

                        mindMapActionRow(
                            title: language.text("Link Section"),
                            symbol: "list.bullet.indent"
                        ) {
                            onBeginMindMapLink(node.id, true)
                        }

                        mindMapActionRow(
                            title: language.text("Show in Markdown"),
                            symbol: "square.and.pencil"
                        ) {
                            if model.isAnonymousDraft {
                                model.message = language.text("Save the mind map before using note links or source navigation.")
                            } else {
                                onRevealMarkdownLine(node.id)
                            }
                        }
                    }
                    .padding(.top, 2)
                }
            .padding(.horizontal, 10)
            .padding(.top, 10)
            .padding(.bottom, 16)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .accessibilityIdentifier("pks-mind-map-inspector-details")
        } else {
            Text(language.text("Select a node to inspect its details."))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

}
