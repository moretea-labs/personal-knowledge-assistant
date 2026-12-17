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

    private static let swatches: [(idx: Int, preview: Color)] = [
        (0, Color(red: 0.12, green: 0.15, blue: 0.20)),
        (1, .blue),
        (2, .red),
        (3, .orange),
    ]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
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
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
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
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier("leafspan.pdf.ink.tool.\(String(describing: target))")
    }

    private var colorSwatchGroup: some View {
        HStack(spacing: 7) {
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
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var widthTierGroup: some View {
        HStack(spacing: 4) {
            ForEach(0..<2, id: \.self) { tier in
                Button {
                    widthTier = tier
                } label: {
                    Circle()
                        .fill(widthTier == tier ? theme.accent : theme.secondaryInk)
                        .frame(width: tier == 0 ? 6 : 10, height: tier == 0 ? 6 : 10)
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tier == 0 ? String(localized: "Fine Stroke") : String(localized: "Medium Stroke"))
                .accessibilityAddTraits(widthTier == tier ? .isSelected : [])
                .accessibilityIdentifier("leafspan.pdf.ink.width.\(tier)")
            }
        }
    }

    private var actionButtonsGroup: some View {
        HStack(spacing: 8) {
            if UIDevice.current.userInterfaceIdiom != .phone {
                Button(action: onTogglePencilOnly) {
                    Image(systemName: pencilOnly ? "applepencil" : "hand.draw")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(pencilOnly ? theme.accent : theme.secondaryInk)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(pencilOnly ? theme.selectionFill : Color.clear))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Draw with Finger"))
                .accessibilityIdentifier("leafspan.pdf.ink.pencilOnly")
            }

            Button(action: onUndo) {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(canUndo ? theme.ink : theme.mutedInk)
                    .frame(width: 28, height: 28)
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
                    .frame(width: 28, height: 28)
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
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Clear Page Ink"))
            .accessibilityIdentifier("leafspan.pdf.ink.clear")

            Button(action: onDone) {
                Text(String(localized: "Done"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule(style: .continuous).fill(theme.selectionFill))
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .accessibilityIdentifier("leafspan.pdf.ink.done")
        }
    }
}

struct IPadPDFSelectedAnnotationBar: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    let active: IPadSelectedPDFAnnotation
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

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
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
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .scrollDisabled(horizontalSizeClass != .compact)
        .fixedSize(horizontal: horizontalSizeClass != .compact, vertical: true)
        .background(Capsule(style: .continuous).fill(theme.surface.opacity(0.96)))
        .overlay(Capsule(style: .continuous).strokeBorder(theme.hairline, lineWidth: 0.8))
        .shadow(color: Color.black.opacity(0.10), radius: 10, y: 4)
        .padding(.horizontal, horizontalSizeClass == .compact ? 12 : 0)
    }

    private var colorSwatchesRow: some View {
        HStack(spacing: 7) {
            ForEach(activeSwatches, id: \.id) { swatch in
                Button {
                    onChangeColor(swatch.uiColor)
                } label: {
                    Circle()
                        .fill(swatch.preview.opacity(isInk ? 0.95 : 0.75))
                        .frame(width: 22, height: 22)
                        .overlay(Circle().strokeBorder(theme.ink.opacity(0.25), lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var inkWidthsRow: some View {
        HStack(spacing: 4) {
            Rectangle().fill(theme.hairline).frame(width: 1, height: 18)
            ForEach([2.0, 4.5, 9.0], id: \.self) { width in
                Button {
                    onChangeWidth(width)
                } label: {
                    Circle()
                        .fill(abs((active.annotation.border?.lineWidth ?? 2.5) - width) < 0.8 ? theme.accent : theme.secondaryInk)
                        .frame(width: width < 3 ? 6 : (width < 6 ? 9 : 12), height: width < 3 ? 6 : (width < 6 ? 9 : 12))
                        .frame(width: 24, height: 26)
                }
                .buttonStyle(.plain)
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
            }
            .buttonStyle(.plain)
            .draggable(citationText)
            .accessibilityLabel(String(localized: "Quote to Note"))
            .accessibilityIdentifier("leafspan.pdf.selection.quote")

            Button(action: onCopyExcerpt) {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(theme.ink)
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Copy"))
            .accessibilityIdentifier("leafspan.pdf.selection.copy")
        }
    }

    private var trailingButtons: some View {
        HStack(spacing: 8) {
            Button(role: .destructive, action: onRemove) {
                Label(String(localized: "Remove"), systemImage: "trash")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.red)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Capsule(style: .continuous).fill(Color.red.opacity(0.11)))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("leafspan.pdf.selection.remove")

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(theme.mutedInk)
                    .frame(width: 26, height: 26)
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
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("leafspan.pdf.toast.undo")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Capsule(style: .continuous).fill(theme.surface.opacity(0.96)))
        .overlay(Capsule(style: .continuous).strokeBorder(theme.hairline, lineWidth: 0.75))
        .shadow(color: Color.black.opacity(0.08), radius: 8, y: 3)
    }
}
