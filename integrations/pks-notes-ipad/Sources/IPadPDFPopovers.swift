import LeafspanShared
import PDFKit
import SwiftUI

struct IPadPDFOutlineSheet: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dismiss) private var dismiss

    let items: [IPadPDFOutlineItem]
    let theme: IPadActiveTheme
    let onSelectPage: (Int) -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(items) { item in
                        Button {
                            onSelectPage(item.pageNumber)
                        } label: {
                            HStack(spacing: 8) {
                                Text(item.title)
                                    .font(item.level == 0 ? .subheadline.weight(.semibold) : .subheadline)
                                    .foregroundStyle(theme.ink)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                Spacer(minLength: 8)
                                Text("\(item.pageNumber)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(theme.mutedInk)
                            }
                            .padding(.leading, CGFloat(min(item.level, 3)) * 14)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .frame(minHeight: LeafspanDesignMetrics.minimumInteractiveTarget, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("leafspan.pdf.outline.item.\(item.id)")
                    }
                }
                .padding(12)
            }
            .background(theme.canvas)
            .navigationTitle(String(localized: "Outline"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if horizontalSizeClass == .compact {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(String(localized: "Done")) { dismiss() }
                            .accessibilityIdentifier("leafspan.pdf.outline.done")
                    }
                }
            }
        }
        .adaptivePopoverFrame(width: 320, height: 420)
        .presentationDetents([.medium, .large])
    }
}

struct IPadPDFSearchSheet: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dismiss) private var dismiss

    @Binding var query: String
    let hits: [IPadPDFSearchHit]
    let theme: IPadActiveTheme
    let onSearch: (String) -> Void
    let onClear: () -> Void
    let onSelectHit: (IPadPDFSearchHit) -> Void

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(theme.mutedInk)
                    TextField(String(localized: "Search in PDF…"), text: $query)
                        .textFieldStyle(.plain)
                        .submitLabel(.search)
                        .onSubmit {
                            onSearch(query)
                        }
                        .accessibilityIdentifier("leafspan.pdf.search.field")
                    if !query.isEmpty {
                        Button(action: onClear) {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(theme.mutedInk)
                                .frame(
                                    minWidth: LeafspanDesignMetrics.minimumInteractiveTarget,
                                    minHeight: LeafspanDesignMetrics.minimumInteractiveTarget
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(String(localized: "Clear Search"))
                        .accessibilityIdentifier("leafspan.pdf.search.clear")
                    }
                }
                .padding(.leading, 12)
                .padding(.trailing, 4)
                .frame(minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                .background(theme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(12)

                Divider()

                resultsContent
            }
            .background(theme.canvas)
            .navigationTitle(String(localized: "Search PDF"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if horizontalSizeClass == .compact {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(String(localized: "Done")) { dismiss() }
                            .accessibilityIdentifier("leafspan.pdf.search.done")
                    }
                }
            }
            .onChange(of: query) { _, newValue in
                onSearch(newValue)
            }
        }
        .adaptivePopoverFrame(width: 340, height: 420)
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder
    private var resultsContent: some View {
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Spacer()
            Text(String(localized: "Type keywords to search this PDF"))
                .font(.subheadline)
                .foregroundStyle(theme.mutedInk)
            Spacer()
        } else if hits.isEmpty {
            Spacer()
            Text(String(localized: "No matches found"))
                .font(.subheadline)
                .foregroundStyle(theme.mutedInk)
            Spacer()
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(hits) { hit in
                        Button {
                            onSelectHit(hit)
                        } label: {
                            HStack(alignment: .top, spacing: 10) {
                                Text(hit.excerpt)
                                    .font(.subheadline)
                                    .foregroundStyle(theme.ink)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                Spacer(minLength: 8)
                                Text("p.\(hit.pageNumber)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(theme.accent)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .frame(
                                maxWidth: .infinity,
                                minHeight: LeafspanDesignMetrics.minimumInteractiveTarget,
                                alignment: .leading
                            )
                            .contentShape(Rectangle())
                            .background(theme.surface.opacity(0.6), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("leafspan.pdf.search.hit.\(hit.id)")
                    }
                }
                .padding(12)
            }
        }
    }
}

enum IPadPDFStudyProAction: Equatable {
    case toggleRegionExcerpt(currentlyActive: Bool)
    case exportHighlightsDigest
    case projectToMindMap
    case startHighlightReview
}

enum IPadPDFStudyProGatePolicy {
    static func allows(_ action: IPadPDFStudyProAction, unlocked: Bool) -> Bool {
        if case .toggleRegionExcerpt(let currentlyActive) = action, currentlyActive {
            return true
        }
        return LeafspanProAccess.allows(.pdfStudyExport, unlocked: unlocked)
    }
}

struct IPadPDFHighlightsSheet: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var purchases: LeafspanProPurchases

    let highlights: [IPadPDFHighlightItem]
    var citedRegions: [LeafspanPDFCitedRegion] = []
    var isInPopover: Bool = false
    let theme: IPadActiveTheme
    let formatCitation: (IPadPDFHighlightItem) -> String
    let onSelectHighlight: (IPadPDFHighlightItem) -> Void
    let onEditNote: (IPadPDFHighlightItem) -> Void
    let onQuoteToNote: (IPadPDFHighlightItem) -> Void
    let onDeleteHighlight: (IPadPDFHighlightItem) -> Void
    let onCopyAll: () -> Void
    var onExportDigest: (() -> Void)? = nil
    var onStartReview: (() -> Void)? = nil
    var onSelectCitedRegion: (LeafspanPDFCitedRegion) -> Void = { _ in }
    var onOpenCitingNote: (LeafspanPDFCitedRegion) -> Void = { _ in }

    var body: some View {
        NavigationStack {
            Group {
                if highlights.isEmpty && citedRegions.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "highlighter")
                            .font(.system(size: 28, weight: .light))
                            .foregroundStyle(theme.mutedInk)
                        Text(String(localized: "No highlights yet"))
                            .font(.subheadline)
                            .foregroundStyle(theme.secondaryInk)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            if !citedRegions.isEmpty {
                                Text(String(localized: "Cited in Notes"))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(theme.secondaryInk)
                                    .padding(.horizontal, 4)
                                ForEach(citedRegions) { region in
                                    citedRegionRow(region)
                                }
                            }
                            if !highlights.isEmpty {
                                if !citedRegions.isEmpty {
                                    Text(String(localized: "Highlights"))
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(theme.secondaryInk)
                                        .padding(.top, 6)
                                        .padding(.horizontal, 4)
                                }
                                ForEach(highlights) { item in
                                    highlightRow(item)
                                }
                            }
                        }
                        .padding(12)
                    }
                }
            }
            .background(theme.canvas)
            .navigationTitle(String(localized: "Highlights"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if horizontalSizeClass == .compact && !isInPopover {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(String(localized: "Done")) { dismiss() }
                            .accessibilityIdentifier("leafspan.pdf.highlights.done")
                    }
                }
                if !highlights.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            if let onStartReview {
                                Button(action: onStartReview) {
                                    Label(LeafspanProAccess.menuTitle(String(localized: "Study Review"), for: .pdfStudyExport, unlocked: purchases.allows(.pdfStudyExport)), systemImage: "rectangle.stack")
                                }
                                .accessibilityIdentifier("leafspan.pdf.highlights.review")
                            }
                            if let onExportDigest {
                                Button(action: onExportDigest) {
                                    Label(LeafspanProAccess.menuTitle(String(localized: "Export Study Digest"), for: .pdfStudyExport, unlocked: purchases.allows(.pdfStudyExport)), systemImage: "doc.badge.plus")
                                }
                                .accessibilityIdentifier("leafspan.pdf.highlights.exportDigest")
                            }
                            Button(action: onCopyAll) {
                                Label(String(localized: "Copy All"), systemImage: "doc.on.doc")
                            }
                            .accessibilityIdentifier("leafspan.pdf.highlights.copyAll")
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .font(.body)
                        }
                        .accessibilityIdentifier("leafspan.pdf.highlights.actionsMenu")
                    }
                }
            }
        }
        .modifier(IPadHighlightsAdaptiveFrameModifier(isInPopover: isInPopover))
    }

    private func citedRegionRow(_ region: LeafspanPDFCitedRegion) -> some View {
        HStack(alignment: .top, spacing: 4) {
            Button {
                onSelectCitedRegion(region)
            } label: {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "text.quote")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(theme.accent)
                        .frame(width: 18, height: 18)
                        .padding(.top, 2)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(
                            region.excerpt.isEmpty
                                ? String(format: String(localized: "Page %d citation"), region.anchor.page)
                                : region.excerpt
                        )
                            .font(.subheadline)
                            .foregroundStyle(theme.ink)
                            .lineLimit(3)
                            .multilineTextAlignment(.leading)
                        Text("\(region.sourceTitle) · p.\(region.anchor.page)")
                            .font(.caption2)
                            .foregroundStyle(theme.mutedInk)
                    }
                    Spacer(minLength: 4)
                }
                .frame(
                    maxWidth: .infinity,
                    minHeight: LeafspanDesignMetrics.minimumInteractiveTarget,
                    alignment: .topLeading
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("leafspan.pdf.cited.item")

            highlightIconButton(
                systemName: "doc.text",
                font: .caption.weight(.medium),
                foregroundStyle: theme.accent,
                accessibilityLabel: String(localized: "Open Citing Note"),
                identifier: "leafspan.pdf.cited.openNote"
            ) {
                onOpenCitingNote(region)
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .padding(.vertical, 8)
        .background(theme.selectionFill.opacity(0.45), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func highlightRow(_ item: IPadPDFHighlightItem) -> some View {
        HStack(alignment: .top, spacing: 4) {
            Button {
                onSelectHighlight(item)
            } label: {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: item.typeSymbolName)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color(uiColor: item.color).opacity(0.95))
                        .frame(width: 18, height: 18)
                        .padding(.top, 2)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.excerpt)
                            .font(.subheadline)
                            .foregroundStyle(theme.ink)
                            .lineLimit(3)
                            .multilineTextAlignment(.leading)
                        if let note = item.noteContents, !note.isEmpty {
                            Text(note)
                                .font(.caption)
                                .foregroundStyle(theme.accent)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                        Text("p.\(item.pageNumber)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(theme.mutedInk)
                    }
                    Spacer(minLength: 4)
                }
                .frame(
                    maxWidth: .infinity,
                    minHeight: LeafspanDesignMetrics.minimumInteractiveTarget,
                    alignment: .topLeading
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("leafspan.pdf.highlights.item")

            HStack(spacing: 0) {
                highlightIconButton(
                    systemName: "note.text",
                    font: .caption.weight(.medium),
                    foregroundStyle: theme.secondaryInk,
                    accessibilityLabel: String(localized: "Edit Note"),
                    identifier: "leafspan.pdf.highlights.editNote"
                ) {
                    onEditNote(item)
                }

                highlightIconButton(
                    systemName: "quote.bubble",
                    font: .caption.weight(.medium),
                    foregroundStyle: theme.accent,
                    accessibilityLabel: String(localized: "Quote to Note"),
                    identifier: "leafspan.pdf.highlights.quoteToNote"
                ) {
                    onQuoteToNote(item)
                }
                .draggable(formatCitation(item))

                highlightIconButton(
                    systemName: "trash",
                    font: .caption,
                    foregroundStyle: .red.opacity(0.8),
                    role: .destructive,
                    accessibilityLabel: String(localized: "Delete"),
                    identifier: "leafspan.pdf.highlights.delete"
                ) {
                    onDeleteHighlight(item)
                }
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .padding(.vertical, 8)
        .background(theme.surface.opacity(0.7), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    /// Standard 44x44pt icon action button for PDF cited-region and highlight rows.
    private func highlightIconButton(
        systemName: String,
        font: Font,
        foregroundStyle: Color,
        role: ButtonRole? = nil,
        accessibilityLabel: String,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(role: role, action: action) {
            Image(systemName: systemName)
                .font(font)
                .foregroundStyle(foregroundStyle)
                .frame(
                    minWidth: LeafspanDesignMetrics.minimumInteractiveTarget,
                    minHeight: LeafspanDesignMetrics.minimumInteractiveTarget
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityIdentifier(identifier)
    }
}

private struct IPadHighlightsAdaptiveFrameModifier: ViewModifier {
    let isInPopover: Bool

    func body(content: Content) -> some View {
        content.adaptivePopoverFrame(width: 340, height: 420)
    }
}

struct IPadPDFNoteEditorSheet: View {
    let draft: IPadPDFNoteDraft
    @Binding var text: String
    let theme: IPadActiveTheme
    let onCancel: () -> Void
    let onSave: () -> Void

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                if let quote = draft.excerpt, !quote.isEmpty {
                    Text(quote)
                        .font(.caption)
                        .foregroundStyle(theme.secondaryInk)
                        .lineLimit(3)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(theme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                TextEditor(text: $text)
                    .accessibilityIdentifier("leafspan.pdf.noteEditor.text")
                    .font(.body)
                    .foregroundStyle(theme.ink)
                    .scrollContentBackground(.hidden)
                    .padding(12)
                    .background(theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .padding(16)
            .background(theme.canvas)
            .navigationTitle(draft.existingAnnotation == nil ? String(localized: "Add Note") : String(localized: "Edit Note"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Cancel"), action: onCancel)
                        .accessibilityIdentifier("leafspan.pdf.noteEditor.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Save"), action: onSave)
                        .fontWeight(.semibold)
                        .accessibilityIdentifier("leafspan.pdf.noteEditor.save")
                }
            }
        }
        .presentationDetents([.medium])
    }
}

@MainActor
final class IPadPDFDeferredSheetActionController: ObservableObject {
    private var pendingAction: (() -> Void)?

    var hasPendingAction: Bool {
        pendingAction != nil
    }

    func request(
        deferUntilDismiss: Bool,
        dismiss: () -> Void,
        perform: @escaping () -> Void
    ) {
        cancelPending()
        guard deferUntilDismiss else {
            dismiss()
            perform()
            return
        }
        pendingAction = perform
        dismiss()
    }

    func handleDismissed() {
        guard let action = pendingAction else { return }
        pendingAction = nil
        action()
    }

    func cancelPending() {
        pendingAction = nil
    }
}

struct IPadPendingDigestConflict: Equatable {
    let existingURL: URL
    let newCopyURL: URL
    let isCloudPlaceholder: Bool
    let markdown: String
}

struct IPadPDFModalsModifier: ViewModifier {
    @EnvironmentObject private var purchases: LeafspanProPurchases
    @Binding var isChoosingStudyNote: Bool
    @Binding var showingProPaywall: Bool
    let availableNotes: [LeafspanDocument]
    let onChooseStudyNote: (URL) -> Void
    @Binding var editingPDFNoteTarget: IPadPDFNoteDraft?
    @Binding var editingPDFNoteText: String
    let theme: IPadActiveTheme
    let onSaveNoteDraft: (IPadPDFNoteDraft) -> Void
    @Binding var pdfSaveErrorMessage: String?
    var onRetryPDFSave: () -> Void
    var onSavePDFCopy: (() -> Void)? = nil
    @Binding var studyNoteError: String?
    @Binding var pendingDigestConflict: IPadPendingDigestConflict?
    let onWriteDigestToURL: (URL, String) -> Void

    @StateObject private var studyNotePickerFollowUp = IPadPDFDeferredSheetActionController()

    func body(content: Content) -> some View {
        content
            .onChange(of: isChoosingStudyNote) { _, isPresented in
                if isPresented {
                    studyNotePickerFollowUp.cancelPending()
                }
            }
            .onDisappear {
                studyNotePickerFollowUp.cancelPending()
            }
            .sheet(
                isPresented: $isChoosingStudyNote,
                onDismiss: { studyNotePickerFollowUp.handleDismissed() }
            ) {
                IPadStudyNotePicker(
                    notes: availableNotes,
                    onSelect: { selected in
                        studyNotePickerFollowUp.request(
                            deferUntilDismiss: true,
                            dismiss: { isChoosingStudyNote = false },
                            perform: { onChooseStudyNote(selected) }
                        )
                    }
                )
            }
            .sheet(item: $editingPDFNoteTarget) { draft in
                IPadPDFNoteEditorSheet(
                    draft: draft,
                    text: $editingPDFNoteText,
                    theme: theme,
                    onCancel: { editingPDFNoteTarget = nil },
                    onSave: {
                        onSaveNoteDraft(draft)
                        editingPDFNoteTarget = nil
                    }
                )
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if let errorMessage = pdfSaveErrorMessage {
                    IPadSaveErrorBanner(
                        message: errorMessage,
                        theme: theme,
                        onRetry: onRetryPDFSave,
                        onSaveCopy: onSavePDFCopy,
                        onDismiss: { pdfSaveErrorMessage = nil }
                    )
                    .padding(.top, 6)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .alert(
                String(localized: "Unable to Create Study Note"),
                isPresented: Binding(
                    get: { studyNoteError != nil },
                    set: { if !$0 { studyNoteError = nil } }
                )
            ) {
                Button(String(localized: "OK"), role: .cancel) { studyNoteError = nil }
            } message: {
                Text(studyNoteError ?? "")
            }
            .confirmationDialog(
                String(localized: "Study Digest Already Exists"),
                isPresented: Binding(
                    get: { pendingDigestConflict != nil },
                    set: { if !$0 { pendingDigestConflict = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let conflict = pendingDigestConflict { digestConflictButtons(conflict) }
            } message: {
                if let conflict = pendingDigestConflict {
                    Text(String(format: String(localized: "%@ already exists. Replace it with the latest highlights or save a new copy?"), conflict.existingURL.lastPathComponent))
                }
            }
            .sheet(isPresented: $showingProPaywall) {
                IPadProPaywallView(highlightedFeature: .pdfStudyExport).environmentObject(purchases)
            }
    }

    @ViewBuilder
    private func digestConflictButtons(_ conflict: IPadPendingDigestConflict) -> some View {
        if !conflict.isCloudPlaceholder {
            Button(String(localized: "Replace Existing")) {
                let target = conflict.existingURL, content = conflict.markdown
                pendingDigestConflict = nil; onWriteDigestToURL(target, content)
            }
        }
        Button(String(localized: "Save as New Copy")) {
            let target = conflict.newCopyURL, content = conflict.markdown
            pendingDigestConflict = nil; onWriteDigestToURL(target, content)
        }
        Button(String(localized: "Cancel"), role: .cancel) { pendingDigestConflict = nil }
    }
}

struct IPadPDFModalCoordinationModifier: ViewModifier {
    let url: URL
    @ObservedObject var foundation: IPadWorkspaceFoundationState
    @Binding var showsPDFSearch: Bool
    @Binding var showsPDFHighlights: Bool
    @Binding var showsPDFDictation: Bool
    let onActivatePDFPane: () -> Void
    let onCancelHighlightsFollowUp: () -> Void
    var onCancelDictationFollowUp: (() -> Void)? = nil

    func body(content: Content) -> some View {
        content
            .onChange(of: showsPDFSearch) { _, isPresented in
                if isPresented {
                    onActivatePDFPane()
                    clearCompetingModals(for: .search)
                }
            }
            .onChange(of: showsPDFDictation) { _, isPresented in
                if isPresented {
                    onActivatePDFPane()
                    onCancelDictationFollowUp?()
                    clearCompetingModals(for: .dictation)
                }
            }
            .onChange(of: showsPDFHighlights) { _, isPresented in
                if isPresented {
                    onActivatePDFPane()
                    onCancelHighlightsFollowUp()
                    clearCompetingModals(for: .highlights)
                }
            }
            .onChange(of: foundation.interaction.inspector) { _, _ in
                if foundation.isInspectorPresented(.outline, forDocumentURL: url) {
                    clearCompetingModals(for: .outline)
                }
            }
    }

    private func clearCompetingModals(for active: IPadPDFModalKind) {
        var outline = foundation.isInspectorPresented(.outline, forDocumentURL: url)
        IPadPDFModalCoordinationPolicy.clearCompetingModals(
            for: active,
            isOutlinePresented: &outline,
            showsHighlights: &showsPDFHighlights,
            showsSearch: &showsPDFSearch,
            showsDictation: &showsPDFDictation
        )
        if !outline && foundation.isInspectorPresented(.outline, forDocumentURL: url) {
            foundation.closeInspector()
        }
    }
}

struct IPadPDFProtectionAndAppearanceSyncModifier: ViewModifier {
    @ObservedObject var appLock: IPadAppLockController
    @ObservedObject var workspace: IPadWorkspaceCoordinator
    let isStudyNoteProtected: Bool
    let isPDFProtectionActive: Bool
    let colorScheme: ColorScheme
    let pdfDarkComfort: Bool
    let pdfDarkFollowsAppearance: Bool
    let onClearPendingPageReference: () -> Void
    let onDismissProtectedTransientState: () -> Void
    let onResetDarkComfortOverride: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: appLock.contentProtectedNotePaths) { _, _ in
                if isStudyNoteProtected {
                    onClearPendingPageReference()
                }
                if isPDFProtectionActive {
                    onClearPendingPageReference()
                    onDismissProtectedTransientState()
                }
            }
            .onChange(of: appLock.isLocked) { _, isLocked in
                if isLocked {
                    onClearPendingPageReference()
                    onDismissProtectedTransientState()
                }
            }
            .onChange(of: workspace.root?.standardizedFileURL) { _, _ in
                onClearPendingPageReference()
                onDismissProtectedTransientState()
            }
            .onChange(of: colorScheme) { _, _ in
                onResetDarkComfortOverride()
            }
            .onChange(of: pdfDarkComfort) { _, _ in
                onResetDarkComfortOverride()
            }
            .onChange(of: pdfDarkFollowsAppearance) { _, _ in
                onResetDarkComfortOverride()
            }
    }
}

