import LeafspanShared
import SwiftUI

enum IPadMarkdownFocusModePolicy {
    static func hidesNavigationBar(
        isFocusMode: Bool,
        presentation: IPadMarkdownPresentation,
        mode: IPadMarkdownMode,
        loadFailed: Bool
    ) -> Bool {
        isFocusMode && presentation == .document && mode != .mindMap && !loadFailed
    }

    static func showsExitOverlay(
        isFocusMode: Bool,
        presentation: IPadMarkdownPresentation,
        mode: IPadMarkdownMode,
        loadFailed: Bool
    ) -> Bool {
        hidesNavigationBar(
            isFocusMode: isFocusMode,
            presentation: presentation,
            mode: mode,
            loadFailed: loadFailed
        )
    }

    static func resolvedFocusMode(
        current: Bool,
        nextMode: IPadMarkdownMode
    ) -> Bool {
        nextMode == .mindMap ? false : current
    }

    static func resolvedFocusModeOnLoadFailure(
        current: Bool,
        loadFailed: Bool
    ) -> Bool {
        loadFailed ? false : current
    }
}

struct IPadMarkdownFocusModeExitOverlay: View {
    let theme: IPadActiveTheme
    let onExit: () -> Void

    var body: some View {
        Button(action: onExit) {
            HStack(spacing: 5) {
                Image(systemName: "arrow.down.right.and.arrow.up.left")
                    .font(.system(size: 11, weight: .semibold))
                Text(String(localized: "Exit Focus Mode"))
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(theme.ink.opacity(0.85))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Capsule().fill(theme.surface.opacity(0.92)))
            .overlay(Capsule().strokeBorder(theme.hairline, lineWidth: 0.75))
            .frame(minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "Exit Focus Mode"))
        .accessibilityIdentifier("leafspan.markdown.focus.exit")
        .padding(.top, 4)
        .padding(.trailing, 16)
        .transition(.opacity)
    }
}

struct IPadMarkdownFocusModeOverlayModifier: ViewModifier {
    @Binding var isFocusMode: Bool
    let presentation: IPadMarkdownPresentation
    let mode: IPadMarkdownMode
    let loadFailed: Bool
    let theme: IPadActiveTheme

    func body(content: Content) -> some View {
        content.overlay(alignment: .topTrailing) {
            if IPadMarkdownFocusModePolicy.showsExitOverlay(
                isFocusMode: isFocusMode,
                presentation: presentation,
                mode: mode,
                loadFailed: loadFailed
            ) {
                IPadMarkdownFocusModeExitOverlay(theme: theme) {
                    withAnimation(.easeInOut(duration: 0.2)) { isFocusMode = false }
                }
            }
        }
    }
}

struct IPadMarkdownCompactHeaderBar<OutlinePopover: View, LocalGraphPopover: View>: View {
    let url: URL
    let mode: IPadMarkdownMode
    let loadFailed: Bool
    let isLivePreview: Bool
    let canShowOutline: Bool
    let isFocusMode: Bool
    let theme: IPadActiveTheme
    @ObservedObject var voiceEngine: LeafspanVoiceCaptureEngine
    @ObservedObject var foundation: IPadWorkspaceFoundationState
    @Binding var showsLocalGraph: Bool
    let onSelectMode: (IPadMarkdownMode) -> Void
    let onToggleVoice: () -> Void
    let onManageTags: () -> Void
    let onFind: () -> Void
    let onToggleFocusMode: () -> Void
    let onOutlineDismiss: () -> Void
    let onLocalGraphDismiss: () -> Void
    @ViewBuilder let outlinePopover: () -> OutlinePopover
    @ViewBuilder let localGraphPopover: () -> LocalGraphPopover

    var body: some View {
        HStack(spacing: 8) {
            IPadMarkdownModePill(
                mode: mode,
                compact: true,
                disabled: loadFailed,
                isLivePreview: isLivePreview,
                theme: theme,
                onSelectMode: onSelectMode
            )
            Spacer(minLength: 4)
            IPadLiveVoiceToolbarButton(
                engine: voiceEngine,
                theme: theme,
                compact: true,
                onTap: onToggleVoice
            )
            IPadMarkdownCompactMoreMenu(
                theme: theme,
                loadFailed: loadFailed,
                canShowOutline: canShowOutline,
                isOutlinePresented: Binding(
                    get: { foundation.isInspectorPresented(.outline, forDocumentURL: url) },
                    set: { isPresented in
                        if isPresented {
                            foundation.setInspector(.outline, forDocumentURL: url)
                        } else if foundation.isInspectorPresented(.outline, forDocumentURL: url) {
                            foundation.closeInspector()
                        }
                    }
                ),
                showsLocalGraph: $showsLocalGraph,
                onToggleOutline: { foundation.toggleInspector(.outline, forDocumentURL: url) },
                onManageTags: onManageTags,
                onFind: mode != .mindMap ? onFind : nil,
                isFocusMode: isFocusMode,
                onToggleFocusMode: mode != .mindMap ? onToggleFocusMode : nil,
                onOutlineDismiss: onOutlineDismiss,
                onLocalGraphDismiss: onLocalGraphDismiss,
                outlinePopover: outlinePopover,
                localGraphPopover: localGraphPopover
            )
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(theme.sidebarCanvas)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(theme.hairline)
                .frame(height: 0.5)
        }
    }
}

struct IPadMarkdownToolbarContent<OutlinePopover: View, LocalGraphPopover: View>: ToolbarContent {
    let url: URL
    let isVisible: Bool
    let mode: IPadMarkdownMode
    let loadFailed: Bool
    let isLivePreview: Bool
    let hasHeadings: Bool
    @Binding var isFocusMode: Bool
    @Binding var showsLocalGraph: Bool
    let theme: IPadActiveTheme
    @ObservedObject var voiceEngine: LeafspanVoiceCaptureEngine
    @ObservedObject var foundation: IPadWorkspaceFoundationState
    let onSelectMode: (IPadMarkdownMode) -> Void
    let onToggleVoice: () -> Void
    let onOpenFindBar: () -> Void
    let onManageTags: () -> Void
    @ViewBuilder let outlinePopover: () -> OutlinePopover
    @ViewBuilder let localGraphPopover: () -> LocalGraphPopover

    var body: some ToolbarContent {
        if isVisible {
            ToolbarItem(placement: .principal) {
                IPadMarkdownModePill(
                    mode: mode,
                    compact: false,
                    disabled: loadFailed,
                    isLivePreview: isLivePreview,
                    theme: theme,
                    onSelectMode: onSelectMode
                )
            }

            ToolbarItem(placement: .topBarTrailing) {
                IPadLiveVoiceToolbarButton(
                    engine: voiceEngine,
                    theme: theme,
                    compact: false,
                    onTap: onToggleVoice
                )
            }

            if mode != .mindMap {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: onOpenFindBar) {
                        Image(systemName: "magnifyingglass")
                    }
                    .accessibilityLabel(String(localized: "Find in Document"))
                    .accessibilityIdentifier("leafspan.markdown.find")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            isFocusMode.toggle()
                        }
                    } label: {
                        Image(systemName: isFocusMode ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                    }
                    .accessibilityLabel(String(localized: "Focus Mode"))
                    .accessibilityIdentifier("leafspan.markdown.focus")
                }
            }

            if mode != .mindMap, hasHeadings {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        foundation.toggleInspector(.outline, forDocumentURL: url)
                    } label: {
                        Image(systemName: "list.bullet.indent")
                    }
                    .accessibilityLabel(String(localized: "Outline"))
                    .popover(
                        isPresented: Binding(
                            get: { foundation.isInspectorPresented(.outline, forDocumentURL: url) },
                            set: { isPresented in
                                if isPresented {
                                    foundation.setInspector(.outline, forDocumentURL: url)
                                } else if foundation.isInspectorPresented(.outline, forDocumentURL: url) {
                                    foundation.closeInspector()
                                }
                            }
                        )
                    ) {
                        outlinePopover()
                    }
                }
            }

            ToolbarItem(placement: .topBarTrailing) {
                Button(action: onManageTags) {
                    Image(systemName: "tag")
                }
                .disabled(loadFailed)
                .accessibilityLabel(String(localized: "Manage Tags"))
            }

            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showsLocalGraph.toggle()
                } label: {
                    Image(systemName: "circle.hexagongrid")
                }
                .accessibilityLabel(String(localized: "Local Graph"))
                .accessibilityIdentifier("leafspan.markdown.localGraph")
                .popover(isPresented: $showsLocalGraph) {
                    localGraphPopover()
                }
            }
        }
    }
}

struct IPadMarkdownReaderSurface: View {
    let markdown: String
    let sourceURL: URL
    @Binding var scrollToHeadingID: Int?
    let theme: IPadActiveTheme
    let onToggleTaskOccurrence: (Int) -> Void
    let onOpenLeafnote: (LeafspanDocument, Int?) -> Void
    let onSplitLeafnote: (LeafspanDocument, Int?) -> Void
    let onConvertMermaidToCanvas: (String) -> Void
    let onExpand: (IPadExpandedRichBlock) -> Void
    let onOpenLink: ((URL) -> Bool)?
    let openInternal: (URL) -> Bool
    let onDropCitation: ([String]) -> Bool

    @State private var isCitationDropTargeted = false

    var body: some View {
        IPadEditorialMarkdownReader(
            markdown: markdown,
            sourceURL: sourceURL,
            scrollToHeadingID: $scrollToHeadingID,
            onToggleTaskOccurrence: onToggleTaskOccurrence,
            onOpenLeafnote: onOpenLeafnote,
            onSplitLeafnote: onSplitLeafnote,
            onConvertMermaidToCanvas: onConvertMermaidToCanvas,
            onExpand: onExpand
        )
        .environment(
            \.openURL,
            OpenURLAction { link in
                IPadMarkdownLinkResolver.openURLActionResult(
                    for: link,
                    onOpenLink: onOpenLink,
                    openInternal: openInternal
                )
            }
        )
        .overlay {
            if isCitationDropTargeted {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(theme.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: String.self) { items, _ in
            onDropCitation(items)
        } isTargeted: { targeted in
            isCitationDropTargeted = targeted
        }
    }
}
