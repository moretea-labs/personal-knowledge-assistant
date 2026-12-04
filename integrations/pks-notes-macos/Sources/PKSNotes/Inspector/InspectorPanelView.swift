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

    let theme: NotesTheme
    @ObservedObject var pdfReaderController: PDFReaderController
    let outlineHeadings: [MarkdownOutlineHeading]
    let outgoingLinkPresentations: [RelationshipLinkPresentation]
    let showingMindMap: Bool
    let mindMapSelectionLine: Int?
    let hasPrimaryInspectorContent: Bool
    let auxiliaryListPresentation: String

    @Binding var showingOutline: Bool
    @Binding var showingBacklinks: Bool
    @Binding var showingProUpsell: Bool

    let onJumpToOutlineHeading: (MarkdownOutlineHeading) -> Void
    let onBeginLinkRepair: (String) -> Void
    let onOpenBacklinkLocation: (NoteBacklink, NoteBacklinkLocation) -> Void
    let onBeginMindMapLink: (Int, Bool) -> Void
    let onRevealMarkdownLine: (Int) -> Void

    @Namespace private var inspectorTabNamespace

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

    @ViewBuilder
    private func relationshipButton(
        title: String,
        detail: String,
        symbol: String,
        hoverActionTitle: String? = nil,
        interactionHint: String? = nil,
        action: @escaping () -> Void
    ) -> some View {
        RelationshipRowButton(
            title: title,
            detail: detail,
            symbol: symbol,
            hoverActionTitle: hoverActionTitle,
            interactionHint: interactionHint,
            action: action
        )
    }


    private var relationshipsPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                if hasPrimaryInspectorContent {
                    auxiliaryInspectorSwitcher
                } else {
                    Text(language.text("Relationships"))
                        .font(.system(size: 12.5, weight: .semibold))
                }
                Spacer()
                if model.loadingBacklinks || model.loadingRelated {
                    ProgressView().controlSize(.small)
                }
                LeafspanHoverIconButton(
                    symbol: "xmark",
                    size: 24,
                    cornerRadius: 6,
                    symbolSize: 11
                ) {
                    showingBacklinks = false
                }
                .accessibilityLabel(language.text("Close"))
            }
            .padding(.horizontal, 12)
            .frame(height: NotesGeometry.auxiliaryPanelHeaderHeight)

            Rectangle()
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06))
                .frame(height: 0.5)

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    Color.clear.frame(height: 4)
                    Label(model.title, systemImage: "doc.text")
                    .font(.subheadline.weight(.medium)).lineLimit(1)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                if model.previewPDF == nil {
                    relationshipSectionTitle(language.text("Links from this note"))
                    if outgoingLinkPresentations.isEmpty {
                        relationshipEmpty(language.text("No links from this note."))
                    } else {
                        ForEach(Array(outgoingLinkPresentations.enumerated()), id: \.offset) { _, presentation in
                            let link = presentation.link
                            relationshipButton(
                                title: MindMapOutline.displayMarkdownLinkLabel(link.label),
                                detail: presentation.detail(language: language),
                                symbol: presentation.kind.symbol,
                                hoverActionTitle: presentation.kind.hoverActionTitle(language: language),
                                interactionHint: presentation.kind.interactionHint(language: language)
                            ) {
                                if presentation.kind == .unavailable {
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
                                Button(language.text("Change link target…")) {
                                    onBeginLinkRepair(link.target)
                                }
                            }
                        }
                    }
                    Color.clear.frame(height: 10)
                }

                relationshipSectionTitle(language.text(model.previewPDF == nil
                                                      ? "Notes linking here"
                                                      : "Linked Notes"))
                if model.loadingBacklinks {
                    relationshipEmpty(language.text(model.previewPDF == nil
                                                    ? "Finding notes that link here…"
                                                    : "Finding notes linked to this PDF…"))
                } else if model.backlinks.isEmpty {
                    relationshipEmpty(language.text(model.backlinkSkippedCloudFiles > 0
                                                    ? "No local backlinks found yet."
                                                    : (model.previewPDF == nil
                                                        ? "No backlinks in this workspace."
                                                        : "No notes link to this PDF yet.")))
                } else {
                    ForEach(model.backlinks) { backlink in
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
                                interactionHint: language.text("Open in Leafspan")
                            ) {
                                onOpenBacklinkLocation(backlink, location)
                            }
                        }
                    }
                }
                if model.backlinkSkippedCloudFiles > 0 {
                    relationshipEmpty(String(
                        format: language.text("Cloud-only notes skipped: %d"),
                        model.backlinkSkippedCloudFiles
                    ))
                    Button(language.text("Check up to 6 more cloud notes")) {
                        model.loadMoreCloudBacklinks()
                    }
                    .buttonStyle(.borderless)
                    .disabled(model.loadingBacklinks)
                    .help(language.text("Download a small batch only when requested."))
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)
                }

                if model.previewPDF == nil {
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
                    if model.loadingRelated {
                        relationshipEmpty(language.text("Finding related knowledge…"))
                    } else if let error = model.relatedError {
                        relationshipEmpty(language.text(error))
                    } else if model.relatedHits.isEmpty {
                        relationshipEmpty(language.text("No related results."))
                    } else {
                        ForEach(model.relatedHits) { hit in
                            let source = language.text(hit.sourceLabel)
                            let snippet = hit.snippet?.trimmingCharacters(in: .whitespacesAndNewlines)
                            relationshipButton(
                                title: hit.title,
                                detail: snippet.flatMap { $0.isEmpty ? nil : "\(source) · \($0)" }
                                    ?? source,
                                symbol: hit.webURL == nil ? "doc.text.magnifyingglass" : "globe",
                                interactionHint: language.text(
                                    hit.webURL == nil ? "Open in Leafspan" : "Open in browser"
                                )
                            ) {
                                showingBacklinks = false
                                model.openResult(hit)
                        }
                    }
                }
                }
            }
            .padding(.trailing, 10)
            }
            .scrollIndicators(.automatic)
            .accessibilityIdentifier("pks-relationships-scroll")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var auxiliaryInspectorSwitcher: some View {
        HStack(spacing: 2) {
            Button {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                    showingOutline = true
                    showingBacklinks = false
                }
            } label: {
                Text(language.text(showingMindMap ? "Node Details" : "Outline"))
                    .font(.system(size: 11.5, weight: showingOutline ? .semibold : .medium))
                    .foregroundStyle(showingOutline ? .primary : .secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background {
                        if showingOutline {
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
                                .matchedGeometryEffect(id: "inspector-tab", in: inspectorTabNamespace)
                        }
                    }
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(!hasPrimaryInspectorContent)

            Button {
                if ProAccess.allows(.relationships, unlocked: purchases.unlocked) {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                        showingOutline = false
                        showingBacklinks = true
                    }
                    model.loadRelationships()
                } else {
                    showingProUpsell = true
                }
            } label: {
                Text(language.text("Links"))
                    .font(.system(size: 11.5, weight: showingBacklinks ? .semibold : .medium))
                    .foregroundStyle(showingBacklinks ? .primary : .secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background {
                        if showingBacklinks {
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
                                .matchedGeometryEffect(id: "inspector-tab", in: inspectorTabNamespace)
                        }
                    }
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(2.5)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(
                    Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08),
                    lineWidth: 0.5
                )
                .allowsHitTesting(false)
        }
    }

    private var auxiliaryListPanel: some View {
        Group {
            if showingOutline {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        auxiliaryInspectorSwitcher
                        Spacer()
                        LeafspanHoverIconButton(
                            symbol: "xmark",
                            size: 24,
                            cornerRadius: 6,
                            symbolSize: 11
                        ) {
                            showingOutline = false
                        }
                        .accessibilityLabel(language.text("Close"))
                    }
                    .padding(.horizontal, 12)
                    .frame(height: NotesGeometry.auxiliaryPanelHeaderHeight)

                    Rectangle()
                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06))
                        .frame(height: 0.5)

                    if showingMindMap {
                        mindMapInspectorDetailsContent
                    } else if model.previewPDF != nil {
                        pdfInspectorOutlineContent
                    } else {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 2) {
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
                        }
                        .scrollIndicators(.automatic)
                        .accessibilityIdentifier("pks-outline-list")
                    }
                }
            } else if showingBacklinks {
                relationshipsPanel
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.ultraThinMaterial)
        .background(theme.canvas.opacity(colorScheme == .dark ? 0.48 : 0.58))
        .accessibilityIdentifier("pks-auxiliary-list-panel")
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
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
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
            }
            .scrollIndicators(.automatic)
            .accessibilityIdentifier("pks-pdf-inspector-outline-list")
        }
    }

    @ViewBuilder
    private var mindMapInspectorDetailsContent: some View {
        let nodes = MindMapOutline.nodes(in: model.draft)
        let activeNode = mindMapSelectionLine.flatMap { id in nodes.first(where: { $0.id == id }) } ?? nodes.first
        if let node = activeNode {
            let presentation = MindMapOutline.presentation(for: node.title)
            let notes = presentation.body
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(MindMapTitleEmphasis.display(presentation.title))
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                        Text("\(language.text("Level")) \(node.depth + 1)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Rectangle()
                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06))
                        .frame(height: 0.5)

                    if !notes.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(language.text("Notes"))
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Text(notes)
                                .font(.system(size: 13))
                                .foregroundStyle(.primary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }

                    if !presentation.links.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(language.text("Linked Sources"))
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                            ForEach(Array(presentation.links.enumerated()), id: \.offset) { _, link in
                                Button {
                                    _ = model.openKnowledgeLink(
                                        link.target,
                                        onUnresolved: { onBeginLinkRepair(link.target) }
                                    )
                                } label: {
                                    Label(link.label, systemImage: "link")
                                        .font(.system(size: 12.5))
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .lineLimit(2)
                                }
                                .buttonStyle(.link)
                                .help(link.target)
                            }
                        }
                    }

                    if notes.isEmpty && presentation.links.isEmpty {
                        Text(language.text("No attached notes or links"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Rectangle()
                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06))
                        .frame(height: 0.5)

                    VStack(alignment: .leading, spacing: 6) {
                        Button {
                            onBeginMindMapLink(node.id, false)
                        } label: {
                            Label(language.text("Link Note"), systemImage: "doc.text")
                                .font(.system(size: 12.5, weight: .medium))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.035),
                                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                                )
                        }
                        .buttonStyle(.plain)

                        Button {
                            onBeginMindMapLink(node.id, true)
                        } label: {
                            Label(language.text("Link Section"), systemImage: "text.badge.plus")
                                .font(.system(size: 12.5, weight: .medium))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.035),
                                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                                )
                        }
                        .buttonStyle(.plain)

                        Button {
                            if model.isAnonymousDraft {
                                model.message = language.text("Save the mind map before using note links or source navigation.")
                            } else {
                                onRevealMarkdownLine(node.id)
                            }
                        } label: {
                            Label(language.text("Show in Markdown"), systemImage: "text.cursor")
                                .font(.system(size: 12.5, weight: .medium))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.035),
                                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(14)
            }
            .accessibilityIdentifier("pks-mind-map-inspector-details")
        } else {
            Text(language.text("Select a node to inspect its details."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

}
