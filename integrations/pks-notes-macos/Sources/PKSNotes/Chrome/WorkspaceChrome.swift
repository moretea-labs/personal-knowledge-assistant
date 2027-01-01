import SwiftUI
import AppKit

struct LiveMarkdownEditorLayoutInsets: Equatable {
    var contentWidth: CGFloat
    var horizontalInset: CGFloat
    var trailingMinimumInset: CGFloat
    var topInset: CGFloat
    var bottomInset: CGFloat

    static func horizontalContainerInset(
        viewportWidth: CGFloat,
        contentWidth: CGFloat,
        horizontalInset: CGFloat,
        trailingMinimumInset: CGFloat = 28
    ) -> CGFloat {
        guard viewportWidth > 0 else { return horizontalInset }
        let centeredSide = floor((viewportWidth - contentWidth) / 2)
        let preferredSide = max(horizontalInset, centeredSide)
        let maxSafeSide = max(0, floor((viewportWidth - 160) / 2))
        let _ = trailingMinimumInset
        return min(preferredSide, maxSafeSide)
    }
}

/// Local geometry authority for the native toolbar and folder/file tree.
enum NotesGeometry {
    static let disclosureWidth: CGFloat = 16
    static let treeIconWidth: CGFloat = 20
    static let treeTextGap: CGFloat = 8
    static let treeIndent: CGFloat = 12
    static let treeRowHeight: CGFloat = 32
    static let sidebarInset: CGFloat = 14
    static let symbolSize: CGFloat = 15
    static let treeSymbolSize: CGFloat = 15
    static let toolbarTarget: CGFloat = 28
    static let railSymbolSize: CGFloat = 15
    static let railSymbolIdleOpacity: Double = 0.72
    static let railSymbolHoverOpacity: Double = 0.92

    /// SF Symbols have different visual mass at the same point size. Apply
    /// small optical corrections without enclosing every glyph in a badge.
    static func railSymbolOpticalSize(_ symbol: String) -> CGFloat {
        switch symbol {
        case "doc.text": railSymbolSize - 1.0
        case "star": railSymbolSize - 1.5
        case "clock", "folder", "folder.badge.plus": railSymbolSize - 0.5
        default: railSymbolSize
        }
    }

    static func treeSymbolOpticalSize(_ symbol: String) -> CGFloat {
        switch symbol {
        case "folder", "doc.richtext": treeSymbolSize - 0.5
        case "point.3.connected.trianglepath.dotted": treeSymbolSize - 1.0
        default: treeSymbolSize
        }
    }

    static func railSymbolTint(selected: Bool, hovered: Bool) -> Color {
        Color.primary.opacity(
            selected ? 1.0 : hovered ? railSymbolHoverOpacity : railSymbolIdleOpacity
        )
    }

    static let documentInset: CGFloat = 24

    /// Keep the configured reading width as the comfort baseline, but let the
    /// document canvas grow with larger windows instead of leaving most of a
    /// full-screen workspace unused. Narrow panes still consume all available
    /// width; wide panes use roughly 90% of their usable document area.
    static func adaptiveDocumentWidth(
        viewportWidth: CGFloat,
        preferredWidth: CGFloat,
        horizontalInset: CGFloat
    ) -> CGFloat {
        let trailingInset = max(horizontalInset, 28)
        let usableWidth = max(0, viewportWidth - horizontalInset - trailingInset)
        guard usableWidth > 0 else { return preferredWidth }
        guard usableWidth > preferredWidth else { return usableWidth }

        let responsiveWidth = usableWidth * 0.90
        return min(usableWidth, max(preferredWidth, responsiveWidth))
    }

    static let secondaryToolbarHeight: CGFloat = 38
    static let markdownFormattingToolbarHeight: CGFloat = 38
    static let markdownFormattingToolbarTarget: CGFloat = 30
    static let markdownFormattingSymbolSize: CGFloat = 16
    static let markdownSectionVerticalInset: CGFloat = 4
    static let markdownLineFragmentPadding: CGFloat = 0
    static let selectionCorner: CGFloat = 9

    /// Contiguous layout eliminates per-scroll layout holes and height re-estimation
    /// jumps on everyday notes (especially notes containing hidden 0.01pt wikilink
    /// syntax); reserve non-contiguous layout for genuinely large documents.
    static let nonContiguousLayoutUTF16Threshold = 24_000

    static func syncNonContiguousLayout(for textView: NSTextView, utf16Length: Int? = nil) {
        guard let layoutManager = textView.layoutManager else { return }
        let length = utf16Length ?? textView.textStorage?.length ?? (textView.string as NSString).length
        let shouldUseNonContiguous = length >= nonContiguousLayoutUTF16Threshold
        if layoutManager.allowsNonContiguousLayout != shouldUseNonContiguous {
            layoutManager.allowsNonContiguousLayout = shouldUseNonContiguous
        }
    }

    /// Computes the UTF-16 character offset near the top of `textView.visibleRect` directly
    /// via `NSLayoutManager` without invoking `characterIndexForInsertion(at:)` (which runs
    /// a full window/SwiftUI hit-test and expects window coordinates).
    static func visibleUTF16Offset(in textView: NSTextView) -> Int? {
        guard let layoutManager = textView.layoutManager,
              let textContainer = textView.textContainer else {
            return nil
        }
        let textLength = textView.textStorage?.length ?? (textView.string as NSString).length
        guard textLength > 0 else { return 0 }
        let visible = textView.visibleRect
        guard !visible.isEmpty else { return nil }
        let origin = textView.textContainerOrigin
        let containerPoint = NSPoint(
            x: max(0, textContainer.lineFragmentPadding + 1),
            y: max(0, visible.minY - origin.y + 24)
        )
        let glyphCount = layoutManager.numberOfGlyphs
        guard glyphCount > 0 else { return 0 }
        let glyphIndex = layoutManager.glyphIndex(
            for: containerPoint,
            in: textContainer,
            fractionOfDistanceThroughGlyph: nil
        )
        let safeGlyph = min(max(0, glyphIndex), glyphCount - 1)
        return min(max(0, layoutManager.characterIndexForGlyph(at: safeGlyph)), textLength)
    }

    static func configureMarkdownEditorTextView(_ textView: NSTextView) {
        // Both primary and secondary TextEditor hosts must record native edits.
        textView.allowsUndo = true
        if !(textView is LiveMarkdownNSTextView) && textView.textContainerInset == .zero {
            textView.textContainerInset = NSSize(width: 0, height: markdownSectionVerticalInset)
        }
        textView.textContainer?.lineFragmentPadding = markdownLineFragmentPadding
        syncNonContiguousLayout(for: textView)
        // Prevent macOS smart punctuation from corrupting Markdown fences, dashes, and quotes.
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
    }

    static func editorContentTopInset(showingFormattingToolbar: Bool) -> CGFloat {
        showingFormattingToolbar ? 18 : documentInset
    }
    static let workspacePanelRadius: CGFloat = 12
    static let workspacePanelInset: CGFloat = 8
    static let workspacePanelGap: CGFloat = 8
    // Keep the Outline/Backlinks side pane usable at the default 1220pt
    // window width; study/PDF layouts retain their larger dedicated thresholds.
    static let auxiliaryPanelWidth: CGFloat = 280
    static let auxiliaryPanelHeaderHeight: CGFloat = 38
    static let standardMainMinimumWidth: CGFloat = 520
    // Warm alabaster-ivory workbench surface in Light mode and deep graphite in Dark mode,
    // shared across the window frame, PDF toolbar, and auxiliary chrome.
    static let toolbarSurfaceColor = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 0.114, green: 0.118, blue: 0.125, alpha: 1)
            : NSColor(red: 0.961, green: 0.953, blue: 0.937, alpha: 1)
    }
    static let workbenchColor = Color(nsColor: toolbarSurfaceColor)

    /// Single canonical surface color for all secondary toolbars (PDF, Study Note,
    /// Dual Note, Mind Map, Inspector headers) so adjacent split panes never shift
    /// tint due to translucent material sampling different backing canvases.
    static func secondaryToolbarSurface(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color(red: 0.145, green: 0.148, blue: 0.155)
            : Color(red: 0.969, green: 0.970, blue: 0.974)
    }

    /// Single canonical 0.5pt hairline color for all split seams and toolbar borders.
    static func chromeHairline(for colorScheme: ColorScheme) -> Color {
        Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.025)
    }

    static func studySplitThreshold(showingMindMap: Bool) -> CGFloat {
        showingMindMap ? 940 : 820
    }

    static func fitsInlineAuxiliary(availableWidth: CGFloat, minimumMainWidth: CGFloat) -> Bool {
        availableWidth >= minimumMainWidth + auxiliaryPanelWidth
            + workspacePanelInset * 2 + workspacePanelGap
    }

    static func effectiveAuxiliaryPresentation(
        preference: String,
        availableWidth: CGFloat,
        minimumMainWidth: CGFloat
    ) -> String {
        if preference == "sheet" || !fitsInlineAuxiliary(
            availableWidth: availableWidth,
            minimumMainWidth: minimumMainWidth
        ) {
            return "sheet"
        }
        return "pane"
    }

    static func workspaceTitle(_ root: URL?, language: AppLanguage) -> String {
        guard let root else { return language.text("Choose Workspace…") }
        let name = root.lastPathComponent
        return name == "com~apple~CloudDocs" ? language.text("iCloud Drive") : name
    }
}


enum NotesMenuEvent {
    static let commandPalette = Notification.Name("PKSNotesMenuCommandPalette")
    static let quickOpen = Notification.Name("PKSNotesMenuQuickOpen")
    static let newNote = Notification.Name("PKSNotesMenuNewNote")
    static let newFolder = Notification.Name("PKSNotesMenuNewFolder")
    static let newMindMap = Notification.Name("PKSNotesMenuNewMindMap")
    static let newWhiteboard = Notification.Name("PKSNotesMenuNewWhiteboard")
    static let importXMind = Notification.Name("PKSNotesMenuImportXMind")
    static let importMindNode = Notification.Name("PKSNotesMenuImportMindNode")
    static let importOPML = Notification.Name("PKSNotesMenuImportOPML")
    static let openWorkspace = Notification.Name("PKSNotesMenuOpenWorkspace")
    static let showRecentlyDeleted = Notification.Name("PKSNotesMenuShowRecentlyDeleted")
    static let renameNote = Notification.Name("PKSNotesMenuRenameNote")
    static let copyFileName = Notification.Name("PKSNotesMenuCopyFileName")
    static let copyAbsolutePath = Notification.Name("PKSNotesMenuCopyAbsolutePath")
    static let findCurrentFile = Notification.Name("PKSNotesFindCurrentFile")
    static let search = Notification.Name("PKSNotesMenuSearch")
    static let toggleEdit = Notification.Name("PKSNotesToggleEditPreview")
    static let toggleMindMap = Notification.Name("PKSNotesToggleMindMap")
    static let paste = Notification.Name("PKSNotesPaste")
    static let revealCurrentFile = Notification.Name("PKSNotesRevealCurrentFile")
    static let insertPDFCitationAtCursor = Notification.Name("PKSNotesInsertPDFCitationAtCursor")
    static let showHelpCenter = Notification.Name("PKSNotesMenuShowHelpCenter")
    static let createStarterGuide = Notification.Name("PKSNotesMenuCreateStarterGuide")
    static let saveDocument = Notification.Name("PKSNotesMenuSaveDocument")
    static let switchActivePane = Notification.Name("PKSNotesMenuSwitchActivePane")
    static let showMarkdownExportCenter = Notification.Name("PKSNotesMenuShowMarkdownExportCenter")
    static let exportMarkdownHTML = Notification.Name("PKSNotesMenuExportMarkdownHTML")
    static let exportMarkdownPDF = Notification.Name("PKSNotesMenuExportMarkdownPDF")
    static let exportMarkdownPNG = Notification.Name("PKSNotesMenuExportMarkdownPNG")
    static let printMarkdown = Notification.Name("PKSNotesMenuPrintMarkdown")
    static let showPDFExportCenter = Notification.Name("PKSNotesMenuShowPDFExportCenter")
    static let printPDF = Notification.Name("PKSNotesMenuPrintPDF")
    static let voiceQuickCapture = Notification.Name("PKSNotesMenuVoiceQuickCapture")
    static let textQuickCapture = Notification.Name("PKSNotesMenuTextQuickCapture")
    static let clipboardQuickCapture = Notification.Name("PKSNotesMenuClipboardQuickCapture")
}

enum SidebarTab: String, CaseIterable {
    case notes = "Notes"
    case shortNotes = "Short Notes"
    case recent = "Recent"
    case favorites = "Favorites"
    case tags = "Tags"
    case search = "Search"

    func localizedTitle(language: AppLanguage) -> String {
        switch self {
        case .shortNotes: language.localized(en: "Short Notes", zh: "短笔记", ja: "ショートノート")
        case .tags: language.localized(en: "Tags", zh: "标签", ja: "タグ")
        case .recent: language.text("Recent")
        case .favorites: language.text("Favorites")
        case .search: language.text("Search")
        case .notes: language.text("Notes")
        }
    }

    var accessibilityIdentifier: String {
        switch self {
        case .notes: "pks-sidebar-notes"
        case .shortNotes: "pks-sidebar-short-notes"
        case .recent: "pks-sidebar-recent"
        case .favorites: "pks-sidebar-favorites"
        case .tags: "pks-sidebar-tags"
        case .search: "pks-sidebar-search"
        }
    }
}

enum ReadingMode: String, CaseIterable {
    case edit = "Edit"
    case split = "Split"
    case read = "Read"

    var symbol: String {
        switch self {
        case .edit: "square.and.pencil"
        case .split: "rectangle.lefthalf.inset.filled"
        case .read: "book"
        }
    }

    var shortcut: KeyEquivalent {
        switch self {
        case .edit: "1"
        case .split: "2"
        case .read: "3"
        }
    }
}


struct MarkdownToolbarCommandButton: View {
    @State private var isHovered = false
    let title: String
    let symbol: String
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            LeafspanIcon(systemName: symbol, size: NotesGeometry.markdownFormattingSymbolSize - 1, strokeWidth: 1.5)
                .modifier(LeafspanChromeIconLabel(
                    hovered: isHovered,
                    target: NotesGeometry.markdownFormattingToolbarTarget,
                    cornerRadius: LeafspanRawTokens.Radius.smallControl
                ))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(title)
        .accessibilityLabel(title)
        .accessibilityIdentifier(identifier)
    }
}



/// Self-contained hoverable toolbar/chrome icon button.
/// Isolates hover state locally so pointer movement never re-evaluates NotesWindow.body.
struct LeafspanHoverIconButton: View {
    let symbol: String
    let isActive: Bool
    let size: CGFloat
    let cornerRadius: CGFloat
    let symbolSize: CGFloat
    let action: () -> Void

    @State private var isHovered = false

    init(
        symbol: String,
        isActive: Bool = false,
        size: CGFloat = NotesGeometry.toolbarTarget,
        cornerRadius: CGFloat = 7,
        symbolSize: CGFloat = NotesGeometry.symbolSize,
        action: @escaping () -> Void
    ) {
        self.symbol = symbol
        self.isActive = isActive
        self.size = size
        self.cornerRadius = cornerRadius
        self.symbolSize = symbolSize
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            LeafspanIcon(systemName: symbol, size: symbolSize, strokeWidth: 1.5)
                .modifier(LeafspanChromeIconLabel(
                    hovered: isHovered,
                    active: isActive,
                    target: size,
                    cornerRadius: max(cornerRadius, LeafspanRawTokens.Radius.control)
                ))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}


/// Isolates hover @State inside a leaf view so moving the pointer across lists,
/// toolbars, or breadcrumbs never invalidates parent window or canvas bodies.
struct LeafspanHoverContainer<Content: View>: View {
    @State private var isHovered = false
    let onHoverChanged: ((Bool) -> Void)?
    @ViewBuilder let content: (Bool) -> Content

    init(
        onHoverChanged: ((Bool) -> Void)? = nil,
        @ViewBuilder content: @escaping (Bool) -> Content
    ) {
        self.onHoverChanged = onHoverChanged
        self.content = content
    }

    var body: some View {
        content(isHovered)
            .onHover { hovering in
                if isHovered != hovering {
                    isHovered = hovering
                }
                onHoverChanged?(hovering)
            }
    }
}

/// A single resolved theme surface for the titlebar, sidebar and outer frame.
/// Full-screen toolbars live in a separate AppKit window, so independent blur
/// sampling cannot produce a continuous surface across that boundary.
struct WorkspaceChromeBackground: View {
    @Environment(\.colorScheme) private var colorScheme
    let theme: NotesTheme

    var body: some View {
        theme.chromeToolbarSurface(for: colorScheme)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

struct StudyNoteHeaderActionsView: View {
    let language: AppLanguage
    let mode: ReadingMode
    let showModeToggle: Bool
    let onToggleMode: () -> Void
    let onOpenNoteOnly: () -> Void
    let onCloseStudyPane: () -> Void

    var body: some View {
        if showModeToggle {
            LeafspanHoverIconButton(
                symbol: mode == .read ? "square.and.pencil" : "book",
                cornerRadius: 6,
                action: onToggleMode
            )
            .help(language.text(mode == .read ? "Edit" : "Read"))
            .accessibilityLabel(language.text(mode == .read ? "Edit" : "Read"))
            .accessibilityIdentifier("pks-study-note-mode-toggle")
        }

        LeafspanHoverIconButton(
            symbol: "arrow.up.right.square",
            cornerRadius: 6,
            action: onOpenNoteOnly
        )
        .help(language.text("Open note only"))
        .accessibilityLabel(language.text("Open note only"))
        .accessibilityIdentifier("pks-study-note-only")

        LeafspanHoverIconButton(
            symbol: "xmark",
            size: 24,
            cornerRadius: 6,
            symbolSize: 11,
            action: onCloseStudyPane
        )
        .help(language.text("Close study pane"))
        .accessibilityLabel(language.text("Close study pane"))
        .accessibilityIdentifier("pks-study-close-note")
    }
}

struct DualPrimaryHeaderActionsView: View {
    let language: AppLanguage
    let mode: ReadingMode
    let showModeToggle: Bool
    let showCloseLeftPane: Bool
    let onToggleMode: () -> Void
    let onCloseLeftPane: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 2) {
            if showModeToggle {
                LeafspanHoverIconButton(
                    symbol: mode == .read ? "square.and.pencil" : "book",
                    size: LeafspanRawTokens.HorizontalRhythm.controlHeight,
                    cornerRadius: LeafspanRawTokens.Radius.smallControl,
                    symbolSize: LeafspanRawTokens.HorizontalRhythm.iconSize,
                    action: onToggleMode
                )
                .help(language.text(mode == .read ? "Edit" : "Read"))
            }

            if showCloseLeftPane {
                LeafspanHoverIconButton(
                    symbol: "xmark",
                    size: LeafspanRawTokens.HorizontalRhythm.controlHeight,
                    cornerRadius: LeafspanRawTokens.Radius.smallControl,
                    symbolSize: LeafspanRawTokens.HorizontalRhythm.iconSize,
                    action: onCloseLeftPane
                )
                .help(language.text("Close left pane"))
            }
        }
    }
}

struct CompactToolbarWidthModifier: ViewModifier {
    let width: CGFloat
    let threshold: CGFloat
    let showsModePicker: Bool
    @Binding var isCompact: Bool
    @Binding var toolbarTitleMaxWidth: CGFloat

    func body(content: Content) -> some View {
        let compact = width < threshold
        let nextTitleMax = WorkspaceTitlebarHelper.toolbarTitleMaxWidth(
            detailWidth: width,
            showsModePicker: showsModePicker
        )
        content
            .onAppear {
                if isCompact != compact { isCompact = compact }
                if toolbarTitleMaxWidth != nextTitleMax { toolbarTitleMaxWidth = nextTitleMax }
            }
            .onChange(of: compact) { _, next in
                if isCompact != next { isCompact = next }
            }
            .onChange(of: nextTitleMax) { _, next in
                if toolbarTitleMaxWidth != next { toolbarTitleMaxWidth = next }
            }
    }
}

enum WorkspaceTitlebarHelper {
    /// Computes a responsive maximum width for the macOS `.navigation` document title
    /// toolbar slot so wide windows display both the parent folder breadcrumb and the
    /// document filename without crushing the breadcrumb to a 1-2pt sliver, while narrow
    /// windows keep `.primaryAction` controls safely inside bounds.
    static func toolbarTitleMaxWidth(detailWidth: CGFloat, showsModePicker: Bool) -> CGFloat {
        guard detailWidth.isFinite, detailWidth > 0 else { return 220 }
        let reservedForActions: CGFloat = showsModePicker ? 540 : 400
        let raw = max(220, min(460, detailWidth - reservedForActions))
        // Quantize to 20pt buckets to avoid toolbar layout churn during live window resize.
        return (raw / 20).rounded(.down) * 20
    }

    /// Returns a readable cap for the inline parent-folder breadcrumb, or `nil` when the
    /// available title slot is too narrow to show a breadcrumb without collapsing it.
    static func breadcrumbMaxWidth(availableSlotWidth: CGFloat) -> CGFloat? {
        guard availableSlotWidth.isFinite, availableSlotWidth >= 250 else { return nil }
        return min(160, (availableSlotWidth * 0.34).rounded(.down))
    }

    static func ancestorFolders(for fileURL: URL, root: URL?) -> [URL] {
        var folders: [URL] = []
        var cursor = fileURL.standardizedFileURL.deletingLastPathComponent()
        let rootPath = root?.standardizedFileURL.path
        for _ in 0..<6 {
            guard cursor.path != "/" && !cursor.path.isEmpty else { break }
            folders.append(cursor)
            if let rootPath, cursor.path == rootPath { break }
            let parent = cursor.deletingLastPathComponent()
            if parent.path == cursor.path { break }
            cursor = parent
        }
        return folders
    }
}

struct ToolbarFolderBreadcrumbMenu: View {
    let folderName: String
    let fileURL: URL
    let ancestors: [URL]
    let fullPath: String
    let breadcrumbAccessibilityLabel: String
    let maxWidth: CGFloat
    let language: AppLanguage
    let onRevealInFinder: (URL) -> Void
    let onCopyAbsolutePath: () -> Void

    var body: some View {
        Menu {
            if !ancestors.isEmpty {
                Section {
                    ForEach(ancestors, id: \.path) { folder in
                        Button(folder.lastPathComponent, systemImage: "folder") {
                            onRevealInFinder(folder)
                        }
                    }
                }
                Divider()
            }
            Button(language.text("Show in Finder"), systemImage: "folder") {
                onRevealInFinder(fileURL)
            }
            Button(language.text("Copy Absolute Path"), systemImage: "doc.on.doc") {
                onCopyAbsolutePath()
            }
        } label: {
            HStack(spacing: 3) {
                Text(folderName)
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("/")
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundStyle(.tertiary)
                    .fixedSize()
            }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .pointingHandCursor()
        .frame(minWidth: 0, maxWidth: maxWidth, alignment: .leading)
        .layoutPriority(-1)
        .help(fullPath)
        .accessibilityLabel(breadcrumbAccessibilityLabel)
        .accessibilityIdentifier("pks-document-path-toolbar")
    }
}

struct SidebarCategoryFilterStripView<Category: Hashable & Identifiable & RawRepresentable>: View where Category.RawValue == String {
    let categories: [Category]
    let selected: Category
    let colorScheme: ColorScheme
    let label: (Category) -> String
    let onSelect: (Category) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(categories) { category in
                        let active = selected == category
                        Button {
                            onSelect(category)
                        } label: {
                            Text(label(category))
                                .font(.system(size: 11, weight: active ? .semibold : .medium))
                                .foregroundStyle(active ? Color.accentColor : Color.secondary)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(active ? Color.accentColor.opacity(colorScheme == .dark ? 0.18 : 0.13) : Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.045))
                                )
                                .overlay(
                                    Capsule(style: .continuous)
                                        .strokeBorder(
                                            active ? Color.accentColor.opacity(colorScheme == .dark ? 0.35 : 0.24) : Color.clear,
                                            lineWidth: 0.5
                                        )
                                )
                        }
                        .id(category)
                        .buttonStyle(.plain)
                        .pointingHandCursor()
                        .accessibilityIdentifier("pks-sidebar-category-\(category.rawValue)")
                        .accessibilityAddTraits(active ? .isSelected : [])
                    }
                }
                .padding(.horizontal, LeafspanRawTokens.HorizontalRhythm.horizontalInset)
            }
            .onChange(of: selected) { _, next in
                withAnimation(.easeOut(duration: 0.18)) {
                    proxy.scrollTo(next, anchor: .center)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
