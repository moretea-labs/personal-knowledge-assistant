import LeafspanShared
import PDFKit
import SwiftUI

struct IPadPDFInkToolbar: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @Binding var tool: IPadPDFInkTool
    @Binding var colorIndex: Int
    @Binding var widthTier: Int
    @Binding var pencilOnly: Bool
    let isPDFPaneActive: Bool
    let canUndo: Bool
    let canRedo: Bool
    let theme: IPadActiveTheme
    let onTogglePencilOnly: () -> Void
    let onUndo: () -> Void
    let onRedo: () -> Void
    let onClearPageInk: () -> Void
    let onDone: () -> Void

    private static let swatches: [(idx: Int, id: String, preview: Color)] = [
        (0, "ink", Color(red: 0.12, green: 0.15, blue: 0.20)),
        (1, "blue", .blue),
        (2, "red", .red),
        (3, "orange", .orange),
    ]

    private static func swatchLabel(for id: String) -> String {
        switch id {
        case "ink": return String(localized: "Ink Black")
        case "blue": return String(localized: "Blue")
        case "red": return String(localized: "Red")
        case "orange": return String(localized: "Orange")
        default: return id
        }
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                toolSelectorGroup
                if tool != .eraser {
                    Rectangle().fill(theme.hairline).frame(width: 1, height: 18)
                    colorSwatchGroup
                }
                if tool == .pen {
                    Rectangle().fill(theme.hairline).frame(width: 1, height: 18)
                    widthTierGroup
                }
                Rectangle().fill(theme.hairline).frame(width: 1, height: 18)
                actionButtonsGroup
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 2)
        }
        .scrollDisabled(horizontalSizeClass != .compact)
        .fixedSize(horizontal: horizontalSizeClass != .compact, vertical: true)
        .background(Capsule(style: .continuous).fill(theme.surface.opacity(0.96)))
        .overlay(Capsule(style: .continuous).strokeBorder(theme.hairline, lineWidth: 0.8))
        .shadow(color: Color.black.opacity(0.10), radius: 10, y: 4)
        .padding(.horizontal, horizontalSizeClass == .compact ? 12 : 0)
    }

    private var toolSelectorGroup: some View {
        HStack(spacing: 4) {
            toolButton(.pen, symbol: "pencil.tip", label: String(localized: "Pen"))
            toolButton(.marker, symbol: "highlighter", label: String(localized: "Marker"))
            toolButton(.eraser, symbol: "eraser", label: String(localized: "Eraser"))
        }
    }

    private func toolButton(_ target: IPadPDFInkTool, symbol: String, label: String) -> some View {
        Button {
            tool = target
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(tool == target ? theme.accent : theme.secondaryInk)
                .frame(width: 30, height: 30)
                .background(Circle().fill(tool == target ? theme.selectionFill : Color.clear))
                .frame(minWidth: LeafspanDesignMetrics.minimumInteractiveTarget, minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(tool == target ? .isSelected : [])
        .accessibilityRemoveTraits(tool == target ? [] : .isSelected)
        .accessibilityIdentifier("leafspan.pdf.ink.tool.\(String(describing: target))")
    }

    private var colorSwatchGroup: some View {
        HStack(spacing: 0) {
            ForEach(Self.swatches, id: \.idx) { swatch in
                Button {
                    colorIndex = swatch.idx
                } label: {
                    Circle()
                        .fill(swatch.preview)
                        .frame(width: 20, height: 20)
                        .overlay(
                            Circle()
                                .strokeBorder(theme.accent, lineWidth: colorIndex == swatch.idx ? 2.2 : 0)
                                .padding(-2.5)
                        )
                        .frame(minWidth: LeafspanDesignMetrics.minimumInteractiveTarget, minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Self.swatchLabel(for: swatch.id))
                .accessibilityAddTraits(colorIndex == swatch.idx ? .isSelected : [])
                .accessibilityRemoveTraits(colorIndex == swatch.idx ? [] : .isSelected)
                .accessibilityIdentifier("leafspan.pdf.ink.color.\(swatch.id)")
            }
        }
    }

    private var widthTierGroup: some View {
        HStack(spacing: 0) {
            ForEach(0..<2, id: \.self) { tier in
                Button {
                    widthTier = tier
                } label: {
                    Circle()
                        .fill(widthTier == tier ? theme.accent : theme.secondaryInk)
                        .frame(width: tier == 0 ? 6 : 10, height: tier == 0 ? 6 : 10)
                        .frame(minWidth: LeafspanDesignMetrics.minimumInteractiveTarget, minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tier == 0 ? String(localized: "Fine Stroke") : String(localized: "Medium Stroke"))
                .accessibilityAddTraits(widthTier == tier ? .isSelected : [])
                .accessibilityRemoveTraits(widthTier == tier ? [] : .isSelected)
                .accessibilityIdentifier("leafspan.pdf.ink.width.\(tier)")
            }
        }
    }

    private var actionButtonsGroup: some View {
        HStack(spacing: 2) {
            if UIDevice.current.userInterfaceIdiom != .phone {
                Button(action: onTogglePencilOnly) {
                    Image(systemName: pencilOnly ? "applepencil" : "hand.draw")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(pencilOnly ? theme.accent : theme.secondaryInk)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(pencilOnly ? theme.selectionFill : Color.clear))
                        .frame(minWidth: LeafspanDesignMetrics.minimumInteractiveTarget, minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Apple Pencil Only"))
                .accessibilityAddTraits(pencilOnly ? .isSelected : [])
                .accessibilityRemoveTraits(pencilOnly ? [] : .isSelected)
                .accessibilityIdentifier("leafspan.pdf.ink.pencilOnly")
            }

            Button(action: onUndo) {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(canUndo ? theme.ink : theme.mutedInk)
                    .frame(minWidth: LeafspanDesignMetrics.minimumInteractiveTarget, minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canUndo)
            .conditionalKeyboardShortcut(isPDFPaneActive, "z", modifiers: .command)
            .accessibilityLabel(String(localized: "Undo"))
            .accessibilityIdentifier("leafspan.pdf.ink.undo")

            Button(action: onRedo) {
                Image(systemName: "arrow.uturn.forward")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(canRedo ? theme.ink : theme.mutedInk)
                    .frame(minWidth: LeafspanDesignMetrics.minimumInteractiveTarget, minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canRedo)
            .conditionalKeyboardShortcut(isPDFPaneActive, "z", modifiers: [.command, .shift])
            .accessibilityLabel(String(localized: "Redo"))
            .accessibilityIdentifier("leafspan.pdf.ink.redo")

            Button(action: onClearPageInk) {
                Image(systemName: "trash")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.red.opacity(0.85))
                    .frame(minWidth: LeafspanDesignMetrics.minimumInteractiveTarget, minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Clear Page Ink"))
            .accessibilityIdentifier("leafspan.pdf.ink.clear")

            Button(action: onDone) {
                Text(String(localized: "Done"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Capsule(style: .continuous).fill(theme.selectionFill))
                    .frame(minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .accessibilityIdentifier("leafspan.pdf.ink.done")
        }
    }
}

enum IPadPDFSelectedAnnotationStylePolicy {
    static let minimumInteractiveTarget: CGFloat = LeafspanDesignMetrics.minimumInteractiveTarget

    static func matchingSwatchID(
        for color: UIColor?,
        swatches: [(id: String, uiColor: UIColor)]
    ) -> String? {
        guard let target = srgbComponents(of: color) else { return nil }
        var bestID: String?
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for swatch in swatches {
            guard let candidate = srgbComponents(of: swatch.uiColor) else { continue }
            let dr = target.r - candidate.r
            let dg = target.g - candidate.g
            let db = target.b - candidate.b
            let distance = sqrt(dr * dr + dg * dg + db * db)
            if distance < bestDistance {
                bestDistance = distance
                bestID = swatch.id
            }
        }
        return bestDistance <= 0.18 ? bestID : nil
    }

    private static func srgbComponents(of color: UIColor?) -> (r: CGFloat, g: CGFloat, b: CGFloat)? {
        guard let color else { return nil }
        if let srgbSpace = CGColorSpace(name: CGColorSpace.sRGB),
           let converted = color.cgColor.converted(to: srgbSpace, intent: .defaultIntent, options: nil),
           let components = converted.components,
           components.count >= 3 {
            return (components[0], components[1], components[2])
        }
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        guard color.getRed(&r, green: &g, blue: &b, alpha: &a) else { return nil }
        return (r, g, b)
    }
}

struct IPadPDFSelectedAnnotationBar: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    let active: IPadSelectedPDFAnnotation
    var selectionRevision: UInt64 = 0
    let pageNumber: Int
    let citationText: String
    let theme: IPadActiveTheme
    let onChangeColor: (UIColor) -> Void
    let onChangeWidth: (CGFloat) -> Void
    let onEditNote: () -> Void
    let onQuoteToNote: () -> Void
    let onCopyExcerpt: () -> Void
    let onRemove: () -> Void
    let onDismiss: () -> Void

    private var isInk: Bool { active.annotation.type == "Ink" }
    private var isNote: Bool { active.annotation.type == "Text" }

    private var activeSwatches: [(id: String, uiColor: UIColor, preview: Color)] {
        if isInk {
            return [
                ("ink", UIColor(red: 0.12, green: 0.15, blue: 0.20, alpha: 1.0), Color(red: 0.12, green: 0.15, blue: 0.20)),
                ("blue", .systemBlue, .blue),
                ("red", .systemRed, .red),
                ("orange", .systemOrange, .orange),
            ]
        }
        return [
            ("yellow", UIColor.systemYellow.withAlphaComponent(0.45), .yellow),
            ("green", UIColor.systemGreen.withAlphaComponent(0.38), .green),
            ("blue", UIColor.systemBlue.withAlphaComponent(0.32), .blue),
            ("pink", UIColor.systemPink.withAlphaComponent(0.36), .pink),
        ]
    }

    private static func swatchLabel(for id: String) -> String {
        switch id {
        case "ink": return String(localized: "Ink Black")
        case "blue": return String(localized: "Blue")
        case "red": return String(localized: "Red")
        case "orange": return String(localized: "Orange")
        case "yellow": return String(localized: "Yellow")
        case "green": return String(localized: "Green")
        case "pink": return String(localized: "Pink")
        default: return id
        }
    }

    private static func strokeLabel(for width: CGFloat) -> String {
        if width < 3 { return String(localized: "Fine Stroke") }
        if width < 6 { return String(localized: "Medium Stroke") }
        return String(localized: "Bold Stroke")
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                colorSwatchesRow
                if isInk {
                    inkWidthsRow
                } else {
                    noteButton
                }
                if !active.excerpt.isEmpty && !isNote {
                    quoteAndCopyButtons
                }
                trailingButtons
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 2)
        }
        .scrollDisabled(horizontalSizeClass != .compact)
        .fixedSize(horizontal: horizontalSizeClass != .compact, vertical: true)
        .background(Capsule(style: .continuous).fill(theme.surface.opacity(0.96)))
        .overlay(Capsule(style: .continuous).strokeBorder(theme.hairline, lineWidth: 0.8))
        .shadow(color: Color.black.opacity(0.10), radius: 10, y: 4)
        .padding(.horizontal, horizontalSizeClass == .compact ? 12 : 0)
    }

    private var colorSwatchesRow: some View {
        let _ = selectionRevision
        let selectedID = IPadPDFSelectedAnnotationStylePolicy.matchingSwatchID(
            for: active.annotation.color,
            swatches: activeSwatches.map { ($0.id, $0.uiColor) }
        )
        return HStack(spacing: 0) {
            ForEach(activeSwatches, id: \.id) { swatch in
                let isSelected = selectedID == swatch.id
                Button {
                    onChangeColor(swatch.uiColor)
                } label: {
                    Circle()
                        .fill(swatch.preview.opacity(isInk ? 0.95 : 0.75))
                        .frame(width: 22, height: 22)
                        .overlay(
                            Circle()
                                .strokeBorder(
                                    isSelected ? theme.accent : theme.ink.opacity(0.25),
                                    lineWidth: isSelected ? 2.2 : 1
                                )
                                .padding(isSelected ? -2.5 : 0)
                        )
                        .frame(
                            minWidth: IPadPDFSelectedAnnotationStylePolicy.minimumInteractiveTarget,
                            minHeight: IPadPDFSelectedAnnotationStylePolicy.minimumInteractiveTarget
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Self.swatchLabel(for: swatch.id))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityRemoveTraits(isSelected ? [] : .isSelected)
                .accessibilityIdentifier("leafspan.pdf.selection.color.\(swatch.id)")
            }
        }
    }

    private var inkWidthsRow: some View {
        HStack(spacing: 0) {
            Rectangle().fill(theme.hairline).frame(width: 1, height: 18).padding(.trailing, 2)
            ForEach([2.0, 4.5, 9.0], id: \.self) { width in
                let _ = selectionRevision
                let isSelected = abs((active.annotation.border?.lineWidth ?? 2.5) - width) < 0.8
                Button {
                    onChangeWidth(width)
                } label: {
                    Circle()
                        .fill(isSelected ? theme.accent : theme.secondaryInk)
                        .frame(width: width < 3 ? 6 : (width < 6 ? 9 : 12), height: width < 3 ? 6 : (width < 6 ? 9 : 12))
                        .frame(minWidth: LeafspanDesignMetrics.minimumInteractiveTarget, minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Self.strokeLabel(for: width))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityRemoveTraits(isSelected ? [] : .isSelected)
                .accessibilityIdentifier("leafspan.pdf.selection.width.\(Int(width.rounded()))")
            }
        }
    }

    private var noteButton: some View {
        HStack(spacing: 8) {
            Rectangle().fill(theme.hairline).frame(width: 1, height: 18)
            Button(action: onEditNote) {
                Label(String(localized: "Note"), systemImage: "note.text")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.ink)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Capsule(style: .continuous).fill(theme.canvas))
                    .frame(
                        minWidth: IPadPDFSelectedAnnotationStylePolicy.minimumInteractiveTarget,
                        minHeight: IPadPDFSelectedAnnotationStylePolicy.minimumInteractiveTarget
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Edit Note"))
            .accessibilityIdentifier("leafspan.pdf.selection.editNote")
        }
    }

    private var quoteAndCopyButtons: some View {
        HStack(spacing: 8) {
            Button(action: onQuoteToNote) {
                Label(String(localized: "Quote"), systemImage: "quote.bubble")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Capsule(style: .continuous).fill(theme.selectionFill))
                    .frame(
                        minWidth: IPadPDFSelectedAnnotationStylePolicy.minimumInteractiveTarget,
                        minHeight: IPadPDFSelectedAnnotationStylePolicy.minimumInteractiveTarget
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .draggable(citationText)
            .accessibilityLabel(String(localized: "Quote to Note"))
            .accessibilityIdentifier("leafspan.pdf.selection.quote")

            Button(action: onCopyExcerpt) {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(theme.ink)
                    .frame(minWidth: LeafspanDesignMetrics.minimumInteractiveTarget, minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Copy"))
            .accessibilityIdentifier("leafspan.pdf.selection.copy")
        }
    }

    private var trailingButtons: some View {
        HStack(spacing: 4) {
            Button(role: .destructive, action: onRemove) {
                Label(String(localized: "Remove"), systemImage: "trash")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.red)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Capsule(style: .continuous).fill(Color.red.opacity(0.11)))
                    .frame(minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("leafspan.pdf.selection.remove")

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(theme.mutedInk)
                    .frame(minWidth: LeafspanDesignMetrics.minimumInteractiveTarget, minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel(String(localized: "Dismiss"))
            .accessibilityIdentifier("leafspan.pdf.selection.dismiss")
        }
    }
}

struct IPadPDFStatusToast: View {
    let message: String
    let canUndo: Bool
    let theme: IPadActiveTheme
    let onUndo: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Text(message)
                .font(.caption.weight(.medium))
                .foregroundStyle(theme.ink)
            if canUndo {
                Button(action: onUndo) {
                    Text(String(localized: "Undo"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.accent)
                        .padding(.horizontal, 8)
                        .frame(
                            minWidth: IPadPDFSelectedAnnotationStylePolicy.minimumInteractiveTarget,
                            minHeight: IPadPDFSelectedAnnotationStylePolicy.minimumInteractiveTarget
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("leafspan.pdf.toast.undo")
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, canUndo ? 6 : 14)
        .padding(.vertical, canUndo ? 0 : 8)
        .background(Capsule(style: .continuous).fill(theme.surface.opacity(0.96)))
        .overlay(Capsule(style: .continuous).strokeBorder(theme.hairline, lineWidth: 0.75))
        .shadow(color: Color.black.opacity(0.08), radius: 8, y: 3)
    }
}

struct IPadPDFStudyNoteSplitView<PDFSurface: View>: View {
    @Binding var studyPane: IPadCompanionPane
    let studyNoteURL: URL
    @Binding var pendingPageReference: String?
    let isActive: Bool
    let onOpenStudyNoteLink: (URL) -> Bool
    var onCloseStudyNote: (() -> Void)? = nil
    @ViewBuilder let pdfSurface: () -> PDFSurface

    @EnvironmentObject private var appLock: IPadAppLockController
    @EnvironmentObject private var foundation: IPadWorkspaceFoundationState

    var body: some View {
        let isHandwrittenNote = studyNoteURL.pathExtension.lowercased() == "leafnote"
        let isProtected = appLock.isNoteContentProtected(studyNoteURL)
        let studyDoc = LeafspanDocument(
            url: studyNoteURL,
            kind: isHandwrittenNote ? .handwritten : .markdown
        )
        IPadCompanionHost(
            activePane: $studyPane,
            primaryTitle: String(localized: "PDF"),
            companionTitle: studyNoteURL.deletingPathExtension().lastPathComponent,
            showsSideBySideCompanionHeader: isHandwrittenNote && !isProtected,
            onCloseCompanion: onCloseStudyNote
        ) {
            pdfSurface()
                .contentShape(Rectangle())
                .simultaneousGesture(TapGesture().onEnded {
                    let next = IPadPDFDocumentHelpers.paneForPrimaryInteraction(
                        current: studyPane,
                        showsStudyNote: true
                    )
                    if studyPane != next {
                        studyPane = next
                    }
                })
        } companion: {
            let companionActive = IPadPDFDocumentHelpers.isCompanionPaneActive(
                hostActive: isActive,
                showsStudyNote: true,
                studyPane: studyPane
            )
            let activateCompanion = {
                let next = IPadPDFDocumentHelpers.paneForCompanionInteraction(
                    current: studyPane,
                    showsStudyNote: true
                )
                if studyPane != next {
                    studyPane = next
                }
            }
            Group {
                if isProtected {
                    IPadLockedNoteGateView(document: studyDoc)
                        .id(studyNoteURL)
                } else if isHandwrittenNote {
                    IPadHandwrittenNoteView(
                        url: studyNoteURL,
                        insertionRequest: $pendingPageReference,
                        onOpenLink: onOpenStudyNoteLink,
                        isActive: companionActive,
                        onActivate: activateCompanion
                    )
                    .id(studyNoteURL)
                } else {
                    MarkdownFilePreview(
                        url: studyNoteURL,
                        presentation: .studyNote,
                        insertionRequest: $pendingPageReference,
                        onOpenLink: onOpenStudyNoteLink,
                        initialPresentationMode: foundation.session(for: studyDoc).presentationMode,
                        onPresentationModeChange: { newMode in
                            foundation.updateSession(document: studyDoc) { $0.presentationMode = newMode }
                        },
                        isActive: companionActive,
                        onActivate: activateCompanion,
                        onCloseStudyNote: onCloseStudyNote
                    )
                    .id(studyNoteURL)
                }
            }
            .contentShape(Rectangle())
            .simultaneousGesture(TapGesture().onEnded {
                activateCompanion()
            })
        }
    }
}

enum IPadPDFLoadFailurePolicy {
    struct Presentation: Equatable {
        let title: String
        let symbolName: String
        let description: String?
        let isDownloading: Bool
        let showsDownloadButton: Bool
        let refreshButtonTitle: String
    }

    static func resolve(
        isCloudEvicted: Bool,
        trackerState: IPadCloudDownloadTracker.ItemState?
    ) -> Presentation {
        let isDownloading = trackerState == .downloading
        let isCloudUnavailable = isCloudEvicted || trackerState != nil
        let description: String?
        if isDownloading {
            description = String(localized: "Downloading from iCloud…")
        } else if case .failed(let message) = trackerState, !message.isEmpty {
            description = message
        } else if isCloudEvicted {
            description = String(localized: "This file is stored in iCloud and has not finished downloading.")
        } else {
            description = nil
        }
        return Presentation(
            title: isCloudUnavailable
                ? String(localized: "File Not Downloaded")
                : String(localized: "Unable to Open Document"),
            symbolName: isCloudUnavailable ? "icloud.and.arrow.down" : "exclamationmark.triangle",
            description: description,
            isDownloading: isDownloading,
            showsDownloadButton: isCloudUnavailable && !isDownloading,
            refreshButtonTitle: isCloudUnavailable
                ? String(localized: "Retry")
                : String(localized: "Refresh")
        )
    }
}

struct IPadPDFLoadFailureView: View {
    let url: URL
    var isCloudEvicted: Bool = false
    let onRefresh: () -> Void

    @ObservedObject private var downloadTracker = IPadCloudDownloadTracker.shared

    var body: some View {
        let presentation = IPadPDFLoadFailurePolicy.resolve(
            isCloudEvicted: isCloudEvicted,
            trackerState: downloadTracker.state(for: url)
        )
        ContentUnavailableView {
            Label(presentation.title, systemImage: presentation.symbolName)
        } description: {
            if let description = presentation.description {
                Text(description)
            }
        } actions: {
            if presentation.isDownloading {
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    Button(presentation.refreshButtonTitle, action: onRefresh)
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("leafspan.pdf.error.refresh")
                }
            } else if presentation.showsDownloadButton {
                HStack(spacing: 10) {
                    Button(String(localized: "Download")) {
                        IPadCloudDownloadActions.triggerDownload(for: url) { result in
                            if result.firstErrorMessage == nil {
                                onRefresh()
                            }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("leafspan.pdf.error.download")

                    Button(presentation.refreshButtonTitle, action: onRefresh)
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("leafspan.pdf.error.refresh")
                }
            } else {
                Button(presentation.refreshButtonTitle, action: onRefresh)
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("leafspan.pdf.error.refresh")
            }
        }
    }
}

struct IPadPDFModeOverlayBar: View {
    let document: PDFDocument
    @ObservedObject var annotations: IPadPDFAnnotationSession
    @Binding var isPDFInkMode: Bool
    @Binding var pdfInkTool: IPadPDFInkTool
    @Binding var pdfInkColorIndex: Int
    @Binding var pdfInkWidthTier: Int
    @Binding var pdfInkPencilOnly: Bool
    let effectivePDFInkPencilOnly: Bool
    let isPDFPaneActive: Bool
    let currentPage: Int
    let theme: IPadActiveTheme
    let formatCitation: (String?, Int, LeafspanPDFSourceAnchor?) -> String
    let onSave: (PDFDocument) -> Void
    let onEditNote: (IPadPDFNoteDraft, String) -> Void
    let onQuoteToNote: (String, Int, LeafspanPDFSourceAnchor?) -> Void
    let onCopyExcerpt: (String) -> Void

    var body: some View {
        VStack(spacing: 10) {
            if let status = annotations.statusMessage {
                IPadPDFStatusToast(
                    message: status,
                    canUndo: annotations.canUndo,
                    theme: theme,
                    onUndo: { annotations.undo(in: document, onSave: onSave) }
                )
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if isPDFInkMode {
                IPadPDFInkToolbar(
                    tool: $pdfInkTool,
                    colorIndex: $pdfInkColorIndex,
                    widthTier: $pdfInkWidthTier,
                    pencilOnly: Binding(
                        get: { effectivePDFInkPencilOnly },
                        set: { pdfInkPencilOnly = (UIDevice.current.userInterfaceIdiom == .phone) ? false : $0 }
                    ),
                    isPDFPaneActive: isPDFPaneActive,
                    canUndo: annotations.canUndo,
                    canRedo: annotations.canRedo,
                    theme: theme,
                    onTogglePencilOnly: {
                        pdfInkPencilOnly.toggle()
                        annotations.showStatus(
                            pdfInkPencilOnly
                                ? String(localized: "Apple Pencil only · Finger scrolls")
                                : String(localized: "Finger drawing enabled")
                        )
                    },
                    onUndo: { annotations.undo(in: document, onSave: onSave) },
                    onRedo: { annotations.redo(in: document, onSave: onSave) },
                    onClearPageInk: { annotations.clearInk(onPage: currentPage, in: document, onSave: onSave) },
                    onDone: { withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) { isPDFInkMode = false } }
                )
                .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if let active = annotations.selectedAnnotation {
                let isNote = active.annotation.type == "Text"
                let pageNumber = max(1, document.index(for: active.page) + 1)
                let anchor = isNote
                    ? nil
                    : IPadPDFAnchorHelper.sourceAnchor(for: active.page, bounds: active.annotation.bounds, pageNumber: pageNumber)
                IPadPDFSelectedAnnotationBar(
                    active: active,
                    selectionRevision: annotations.selectionRevision,
                    pageNumber: pageNumber,
                    citationText: formatCitation(active.excerpt, pageNumber, anchor),
                    theme: theme,
                    onChangeColor: { annotations.changeColor(for: active, to: $0, in: document, onSave: onSave) },
                    onChangeWidth: { annotations.changeWidth(for: active, to: $0, in: document, onSave: onSave) },
                    onEditNote: {
                        onEditNote(
                            IPadPDFNoteDraft(
                                page: active.page,
                                existingAnnotation: active.annotation,
                                excerpt: isNote ? nil : (active.excerpt.isEmpty ? nil : active.excerpt)
                            ),
                            active.annotation.contents ?? ""
                        )
                    },
                    onQuoteToNote: { onQuoteToNote(active.excerpt, pageNumber, anchor) },
                    onCopyExcerpt: {
                        onCopyExcerpt(active.excerpt)
                        annotations.showStatus(String(localized: "Copied highlight"))
                    },
                    onRemove: { annotations.removeAnnotation(page: active.page, annotation: active.annotation, in: document, onSave: onSave) },
                    onDismiss: { withAnimation(.easeInOut(duration: 0.15)) { annotations.selectedAnnotation = nil } }
                )
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }
}
