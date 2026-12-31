import SwiftUI

/// Raw visual values shared by Leafspan controls.
///
/// Keep these values intentionally small in number. Feature views should consume
/// semantic tokens or shared components instead of introducing local variants.
enum LeafspanRawTokens {
    enum Spacing {
        static let compact: CGFloat = 4
        static let standard: CGFloat = 8
        static let comfortable: CGFloat = 12
        static let section: CGFloat = 16
    }

    enum Radius {
        static let smallControl: CGFloat = 6
        static let compactControl: CGFloat = 7
        static let control: CGFloat = 8
        static let panel: CGFloat = 12
    }

    enum Control {
        static let smallTarget: CGFloat = 24
        static let compactTarget: CGFloat = 28
        static let railUtilityTarget: CGFloat = 30
        static let railNavigationTarget: CGFloat = 34
        static let standardSymbol: CGFloat = 14
        static let compactSymbol: CGFloat = 11.5
    }

    enum ModePicker {
        static let spacing: CGFloat = 2
        static let containerPadding: CGFloat = 2.5
        static let symbolSize: CGFloat = 12.5
        static let segmentHorizontalPadding: CGFloat = 7
        static let segmentHeight: CGFloat = 28
        static let toolbarWidth: CGFloat = 112
        static let toolbarHeight: CGFloat = 35
    }

    enum Opacity {
        static let disabled: Double = 0.36
        static let secondarySymbol: Double = 0.72
    }

    /// System-wide horizontal visual alignment contract shared across the sidebar
    /// header, secondary document/whiteboard/PDF toolbars, and inspector headers.
    enum HorizontalRhythm {
        static let headerBandHeight: CGFloat = 38
        static let controlHeight: CGFloat = 26
        static let iconSize: CGFloat = 12.5
        static let iconBoxSize: CGFloat = 14
        static let labelSize: CGFloat = 12
        static let chevronSize: CGFloat = 8.5
        static let itemSpacing: CGFloat = 4
        static let groupSpacing: CGFloat = 8
        static let horizontalInset: CGFloat = 12
        static let dividerHeight: CGFloat = 14

        /// Optical size correction for SF Symbols so denser or taller glyphs match
        /// the perceived visual mass of standard icons at `.regular` stroke weight.
        static func opticalSymbolSize(for symbol: String, base: CGFloat = iconSize) -> CGFloat {
            switch symbol {
            case "paintpalette", "square.and.arrow.up", "doc.badge.plus", "arrow.up.right.square":
                return base - 0.5
            case "point.3.connected.trianglepath.dotted", "rectangle.split.2x1":
                return base - 0.5
            case "xmark", "arrow.uturn.backward", "arrow.uturn.forward", "arrow.up.left.and.arrow.down.right":
                return base - 1.0
            case "minus.magnifyingglass", "plus.magnifyingglass":
                return base - 0.5
            case "chevron.left.forwardslash.chevron.right", "infinity":
                return base + 0.5
            case "chevron.left", "chevron.right":
                return base - 1.5
            default:
                return base
            }
        }
    }
}

/// Semantic interaction values.
///
/// These encode meaning rather than a feature-specific appearance. The feature
/// layer should ask for "hover fill" or "disabled opacity", not choose another
/// arbitrary primary-color opacity.
enum LeafspanSemanticTokens {
    static func controlHoverFill(for colorScheme: ColorScheme) -> Color {
        Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.045)
    }

    static func controlActiveFill(for colorScheme: ColorScheme) -> Color {
        Color.accentColor.opacity(colorScheme == .dark ? 0.24 : 0.14)
    }

    static func controlActiveBorder(for colorScheme: ColorScheme) -> Color {
        Color.accentColor.opacity(colorScheme == .dark ? 0.40 : 0.26)
    }

    static func modeSelectionFill(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? Color.white.opacity(0.15) : Color.white.opacity(0.92)
    }

    static func modeHoverFill(for colorScheme: ColorScheme) -> Color {
        Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.04)
    }

    static func modeBorder(for colorScheme: ColorScheme) -> Color {
        Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08)
    }

    static func modeSelectionShadow(for colorScheme: ColorScheme) -> Color {
        Color.black.opacity(colorScheme == .dark ? 0.22 : 0.06)
    }

    static func controlFill(active: Bool, hovered: Bool, for colorScheme: ColorScheme) -> Color {
        if active { return controlActiveFill(for: colorScheme) }
        if hovered { return controlHoverFill(for: colorScheme) }
        return .clear
    }

    static func controlBorder(active: Bool, for colorScheme: ColorScheme) -> Color {
        active ? controlActiveBorder(for: colorScheme) : .clear
    }

    static func controlForeground(active: Bool, hovered: Bool) -> Color {
        if active { return .accentColor }
        return hovered ? .primary : .secondary
    }

    static func enabledOpacity(_ enabled: Bool) -> Double {
        enabled ? 1 : LeafspanRawTokens.Opacity.disabled
    }
}

/// Shared presentation for compact toolbar glyphs. The caller owns the actual
/// Button/SettingsLink and accessibility/keyboard behavior; the label owns
/// only its stable target, tint and interaction background.
struct LeafspanChromeIconLabel: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    let hovered: Bool
    var active: Bool = false
    var target: CGFloat = LeafspanRawTokens.Control.compactTarget
    var cornerRadius: CGFloat = LeafspanRawTokens.Radius.compactControl

    func body(content: Content) -> some View {
        content
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(LeafspanSemanticTokens.controlForeground(active: active, hovered: hovered))
            .frame(width: target, height: target)
            .background(
                LeafspanSemanticTokens.controlFill(active: active, hovered: hovered, for: colorScheme),
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(LeafspanSemanticTokens.controlBorder(active: active, for: colorScheme), lineWidth: 0.5)
                    .allowsHitTesting(false)
            )
            .contentShape(Rectangle())
    }
}

/// Canonical 38pt secondary toolbar bar with unified surface and 0.5pt bottom hairline.
/// Ensures horizontal optical alignment across sidebar header, document/whiteboard/PDF
/// toolbars, and right-hand inspector headers.
struct LeafspanSecondaryToolbarBar<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: LeafspanRawTokens.HorizontalRhythm.groupSpacing) {
                content()
            }
            .padding(.horizontal, LeafspanRawTokens.HorizontalRhythm.horizontalInset)
            .frame(height: LeafspanRawTokens.HorizontalRhythm.headerBandHeight)
            .frame(maxWidth: .infinity)
            .background(NotesGeometry.secondaryToolbarSurface(for: colorScheme))

            Rectangle()
                .fill(NotesGeometry.chromeHairline(for: colorScheme))
                .frame(height: 0.5)
        }
    }
}

/// Canonical 0.5pt × 14pt vertical separator between semantic toolbar groups.
struct LeafspanToolbarGroupDivider: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Rectangle()
            .fill(NotesGeometry.chromeHairline(for: colorScheme))
            .frame(width: 0.5, height: LeafspanRawTokens.HorizontalRhythm.dividerHeight)
    }
}

/// Canonical 26pt-tall optical pill for secondary toolbar buttons and menus.
struct LeafspanToolbarPillLabel: View {
    @Environment(\.colorScheme) private var colorScheme
    let title: String?
    let systemImage: String?
    var showsChevron: Bool = false
    var active: Bool = false
    var hovered: Bool = false

    var body: some View {
        HStack(alignment: .center, spacing: 5) {
            if let systemImage {
                LeafspanIcon(
                    systemName: systemImage,
                    size: LeafspanRawTokens.HorizontalRhythm.iconBoxSize,
                    strokeWidth: 1.45
                )
                .frame(
                    width: LeafspanRawTokens.HorizontalRhythm.iconBoxSize,
                    height: LeafspanRawTokens.HorizontalRhythm.iconBoxSize,
                    alignment: .center
                )
            }
            if let title {
                Text(title)
                    .font(.system(size: LeafspanRawTokens.HorizontalRhythm.labelSize, weight: .medium))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            if showsChevron {
                LeafspanIcon(.chevronDown, size: 11, strokeWidth: 1.5)
                    .opacity(0.6)
                    .padding(.leading, -1)
            }
        }
        .foregroundStyle(LeafspanSemanticTokens.controlForeground(active: active, hovered: hovered))
        .padding(.horizontal, title == nil ? 6 : 8)
        .frame(height: LeafspanRawTokens.HorizontalRhythm.controlHeight)
        .background(
            LeafspanSemanticTokens.controlFill(active: active, hovered: hovered, for: colorScheme),
            in: RoundedRectangle(cornerRadius: LeafspanRawTokens.Radius.smallControl, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: LeafspanRawTokens.Radius.smallControl, style: .continuous)
                .strokeBorder(LeafspanSemanticTokens.controlBorder(active: active, for: colorScheme), lineWidth: 0.5)
                .allowsHitTesting(false)
        )
        .contentShape(Rectangle())
    }
}
