import LeafspanShared
import SwiftUI

extension LeafspanNotebookCoverStyle {
    var localizedTitle: String {
        switch self {
        case .none: String(localized: "Page Preview")
        case .linenForest: String(localized: "Forest Linen")
        case .linenNavy: String(localized: "Navy Linen")
        case .linenBurgundy: String(localized: "Burgundy Linen")
        case .minimalSlate: String(localized: "Minimal Slate")
        case .minimalCream: String(localized: "Minimal Cream")
        case .colorblockTerracotta: String(localized: "Terracotta Block")
        case .colorblockSage: String(localized: "Sage Block")
        case .kraft: String(localized: "Kraft Paper")
        }
    }

    var spineColor: Color {
        switch self {
        case .none: Color(red: 0.78, green: 0.78, blue: 0.76)
        case .linenForest: Color(red: 0.11, green: 0.23, blue: 0.18)
        case .linenNavy: Color(red: 0.09, green: 0.15, blue: 0.28)
        case .linenBurgundy: Color(red: 0.30, green: 0.10, blue: 0.14)
        case .minimalSlate: Color(red: 0.22, green: 0.25, blue: 0.29)
        case .minimalCream: Color(red: 0.80, green: 0.76, blue: 0.69)
        case .colorblockTerracotta: Color(red: 0.56, green: 0.26, blue: 0.18)
        case .colorblockSage: Color(red: 0.29, green: 0.40, blue: 0.33)
        case .kraft: Color(red: 0.56, green: 0.43, blue: 0.29)
        }
    }

    var primaryGradient: [Color] {
        switch self {
        case .none:
            return [Color.white, Color(white: 0.96)]
        case .linenForest:
            return [Color(red: 0.17, green: 0.33, blue: 0.25), Color(red: 0.13, green: 0.26, blue: 0.20)]
        case .linenNavy:
            return [Color(red: 0.14, green: 0.22, blue: 0.38), Color(red: 0.10, green: 0.16, blue: 0.30)]
        case .linenBurgundy:
            return [Color(red: 0.44, green: 0.15, blue: 0.20), Color(red: 0.34, green: 0.11, blue: 0.16)]
        case .minimalSlate:
            return [Color(red: 0.29, green: 0.33, blue: 0.38), Color(red: 0.23, green: 0.26, blue: 0.31)]
        case .minimalCream:
            return [Color(red: 0.95, green: 0.93, blue: 0.88), Color(red: 0.90, green: 0.87, blue: 0.81)]
        case .colorblockTerracotta:
            return [Color(red: 0.80, green: 0.44, blue: 0.32), Color(red: 0.72, green: 0.36, blue: 0.25)]
        case .colorblockSage:
            return [Color(red: 0.49, green: 0.62, blue: 0.52), Color(red: 0.41, green: 0.54, blue: 0.44)]
        case .kraft:
            return [Color(red: 0.76, green: 0.63, blue: 0.46), Color(red: 0.68, green: 0.54, blue: 0.38)]
        }
    }

    var accentBandColor: Color? {
        switch self {
        case .colorblockTerracotta: Color(red: 0.95, green: 0.89, blue: 0.81)
        case .colorblockSage: Color(red: 0.93, green: 0.94, blue: 0.90)
        case .kraft: Color(red: 0.24, green: 0.19, blue: 0.14).opacity(0.16)
        default: nil
        }
    }

    var isLightSurface: Bool {
        self == .minimalCream || self == .none
    }

    var titlePlaqueBackground: Color {
        switch self {
        case .minimalCream: Color.white.opacity(0.82)
        case .kraft: Color(red: 0.97, green: 0.94, blue: 0.88).opacity(0.92)
        case .colorblockTerracotta, .colorblockSage: Color.white.opacity(0.92)
        default: Color(red: 0.97, green: 0.95, blue: 0.90).opacity(0.92)
        }
    }

    var titlePlaqueForeground: Color {
        switch self {
        case .linenForest: Color(red: 0.13, green: 0.22, blue: 0.17)
        case .linenNavy: Color(red: 0.10, green: 0.16, blue: 0.28)
        case .linenBurgundy: Color(red: 0.30, green: 0.10, blue: 0.14)
        case .minimalSlate: Color(red: 0.18, green: 0.21, blue: 0.26)
        case .kraft: Color(red: 0.28, green: 0.21, blue: 0.14)
        default: Color(red: 0.16, green: 0.16, blue: 0.18)
        }
    }

    var hasLinenTexture: Bool {
        switch self {
        case .linenForest, .linenNavy, .linenBurgundy: true
        default: false
        }
    }
}

/// Lightweight cache that reads only `coverStyle` from `.leafnote/manifest.json`
/// so Library Hub scrolling never decodes ink payloads just to render book covers.
final class IPadNotebookCoverCache: @unchecked Sendable {
    static let shared = IPadNotebookCoverCache()

    private struct ManifestCoverOnly: Decodable {
        let coverStyle: LeafspanNotebookCoverStyle?
    }

    private let lock = NSLock()
    private var cache: [String: LeafspanNotebookCoverStyle] = [:]

    private init() {}

    func cachedCoverStyle(forPath path: String) -> LeafspanNotebookCoverStyle? {
        lock.lock()
        defer { lock.unlock() }
        return cache[path]
    }

    func setCoverStyle(_ style: LeafspanNotebookCoverStyle, forPath path: String) {
        lock.lock()
        cache[path] = style
        lock.unlock()
    }

    func invalidate(forPath path: String) {
        lock.lock()
        cache.removeValue(forKey: path)
        lock.unlock()
    }

    func loadCoverStyle(for url: URL) async -> LeafspanNotebookCoverStyle {
        let key = url.standardizedFileURL.path
        if let existing = cachedCoverStyle(forPath: key) {
            return existing
        }
        return await Task.detached(priority: .utility) {
            let manifestURL = url.appendingPathComponent("manifest.json", isDirectory: false)
            guard let data = try? LeafspanCoordinatedFileIO.coordinatedRead(from: manifestURL),
                  let decoded = try? JSONDecoder().decode(ManifestCoverOnly.self, from: data),
                  let style = decoded.coverStyle else {
                self.setCoverStyle(.none, forPath: key)
                return .none
            }
            self.setCoverStyle(style, forPath: key)
            return style
        }.value
    }
}

struct IPadNotebookCoverView: View {
    let title: String
    let style: LeafspanNotebookCoverStyle
    var badgeLabel: String? = "NOTE"
    var showsCompactTitle: Bool = true

    var body: some View {
        GeometryReader { proxy in
            let w = max(1, proxy.size.width)
            let h = max(1, proxy.size.height)
            let spineWidth = max(10, min(20, w * 0.115))
            let cornerRadius = max(8, min(16, w * 0.085))

            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: style.primaryGradient,
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )

                if let accentBand = style.accentBandColor {
                    VStack(spacing: 0) {
                        Spacer(minLength: h * 0.56)
                        Rectangle()
                            .fill(accentBand)
                            .frame(height: h * 0.44)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                }

                if style.hasLinenTexture {
                    Canvas { context, size in
                        let step: CGFloat = 5
                        var y: CGFloat = 0
                        while y < size.height {
                            var path = Path()
                            path.move(to: CGPoint(x: 0, y: y))
                            path.addLine(to: CGPoint(x: size.width, y: y))
                            context.stroke(path, with: .color(Color.white.opacity(0.035)), lineWidth: 0.7)
                            y += step
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                    .allowsHitTesting(false)
                }

                // Book spine & bound crease
                HStack(spacing: 0) {
                    Rectangle()
                        .fill(style.spineColor)
                        .frame(width: spineWidth)
                    LinearGradient(
                        colors: [
                            Color.black.opacity(style.isLightSurface ? 0.10 : 0.28),
                            Color.white.opacity(style.isLightSurface ? 0.25 : 0.08),
                            Color.clear
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: max(4, spineWidth * 0.45))
                    Spacer()
                }
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))

                // Title plaque on cover
                if showsCompactTitle {
                    VStack(alignment: .leading, spacing: 0) {
                        Spacer(minLength: h * 0.18)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(title.isEmpty ? String(localized: "Untitled Notebook") : title)
                                .font(.system(size: max(10, min(14, w * 0.082)), weight: .semibold, design: style.hasLinenTexture ? .serif : .default))
                                .foregroundStyle(style.titlePlaqueForeground)
                                .lineLimit(3)
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)

                            Rectangle()
                                .fill(style.spineColor.opacity(0.45))
                                .frame(width: min(28, w * 0.18), height: 1.5)
                        }
                        .padding(.horizontal, max(8, w * 0.065))
                        .padding(.vertical, max(7, h * 0.045))
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(style.titlePlaqueBackground)
                                .shadow(color: Color.black.opacity(0.08), radius: 2, y: 1)
                        )
                        .padding(.leading, spineWidth + max(8, w * 0.06))
                        .padding(.trailing, max(10, w * 0.07))

                        Spacer()
                    }
                }

                // Subtle bottom-left badge
                if let badgeLabel {
                    VStack {
                        Spacer()
                        HStack {
                            Text(badgeLabel)
                                .font(.system(size: max(8, min(10, w * 0.056)), weight: .bold, design: .rounded))
                                .tracking(0.5)
                                .foregroundStyle(style.isLightSurface ? Color.black.opacity(0.58) : Color.white.opacity(0.88))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2.5)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(style.isLightSurface ? Color.black.opacity(0.07) : Color.black.opacity(0.24))
                                )
                                .padding(.leading, spineWidth + 8)
                                .padding(.bottom, 9)
                            Spacer()
                        }
                    }
                }

                // Subtle outer edge highlight & border
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        style.isLightSurface ? Color.black.opacity(0.10) : Color.white.opacity(0.12),
                        lineWidth: 0.75
                    )
            }
            .shadow(color: Color.black.opacity(0.09), radius: 8, y: 3)
        }
        .aspectRatio(0.84, contentMode: .fit)
    }
}

struct IPadInsertPageSheet: View {
    let currentPageNumber: Int
    let totalPages: Int
    let defaultTemplate: LeafspanInkPaperTemplate
    let onInsert: (LeafspanDiagramMutator.PageInsertionPosition, LeafspanInkPaperTemplate) -> Void
    let onDuplicateCurrent: () -> Void
    let onCancel: () -> Void

    @EnvironmentObject private var appearance: IPadAppearanceStore
    @State private var position: LeafspanDiagramMutator.PageInsertionPosition = .afterCurrent
    @State private var selectedTemplate: LeafspanInkPaperTemplate

    init(
        currentPageNumber: Int,
        totalPages: Int,
        defaultTemplate: LeafspanInkPaperTemplate,
        onInsert: @escaping (LeafspanDiagramMutator.PageInsertionPosition, LeafspanInkPaperTemplate) -> Void,
        onDuplicateCurrent: @escaping () -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.currentPageNumber = currentPageNumber
        self.totalPages = totalPages
        self.defaultTemplate = defaultTemplate
        self.onInsert = onInsert
        self.onDuplicateCurrent = onDuplicateCurrent
        self.onCancel = onCancel
        _selectedTemplate = State(initialValue: defaultTemplate)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(String(localized: "Insert Position"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(appearance.theme.secondaryInk)

                        Picker(String(localized: "Insert Position"), selection: $position) {
                            Text(String(localized: "Before Current")).tag(LeafspanDiagramMutator.PageInsertionPosition.beforeCurrent)
                            Text(String(localized: "After Current")).tag(LeafspanDiagramMutator.PageInsertionPosition.afterCurrent)
                            Text(String(localized: "At End")).tag(LeafspanDiagramMutator.PageInsertionPosition.end)
                        }
                        .pickerStyle(.segmented)
                        .accessibilityIdentifier("leafspan.handwritten.insertPage.position")

                        Text(positionSummary)
                            .font(.caption)
                            .foregroundStyle(appearance.theme.mutedInk)
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text(String(localized: "Paper Template"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(appearance.theme.secondaryInk)

                        LazyVGrid(
                            columns: [
                                GridItem(.flexible(), spacing: 10),
                                GridItem(.flexible(), spacing: 10),
                                GridItem(.flexible(), spacing: 10),
                            ],
                            spacing: 12
                        ) {
                            ForEach(LeafspanInkPaperTemplate.allCases) { template in
                                let isSelected = selectedTemplate == template
                                Button {
                                    selectedTemplate = template
                                } label: {
                                    VStack(spacing: 6) {
                                        templateMiniPreview(template: template, selected: isSelected)
                                        Text(templateLocalizedName(template))
                                            .font(.caption.weight(isSelected ? .semibold : .medium))
                                            .foregroundStyle(isSelected ? appearance.theme.accent : appearance.theme.ink)
                                            .lineLimit(1)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("leafspan.handwritten.insertPage.template.\(template.rawValue)")
                            }
                        }
                    }

                    Divider()

                    VStack(alignment: .leading, spacing: 10) {
                        Button {
                            onDuplicateCurrent()
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "doc.on.doc")
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(appearance.theme.accent)
                                    .frame(width: 28, height: 28)
                                    .background(appearance.theme.selectionFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(String(localized: "Duplicate Current Page"))
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(appearance.theme.ink)
                                    Text(String(localized: "Copies ink, diagrams, and template after this page."))
                                        .font(.caption)
                                        .foregroundStyle(appearance.theme.mutedInk)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(appearance.theme.mutedInk)
                            }
                            .padding(12)
                            .background(appearance.theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("leafspan.handwritten.insertPage.duplicate")
                    }
                }
                .padding(20)
            }
            .background(appearance.theme.canvas)
            .navigationTitle(String(localized: "Add Page"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Cancel"), action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Insert")) {
                        onInsert(position, selectedTemplate)
                    }
                    .fontWeight(.semibold)
                    .accessibilityIdentifier("leafspan.handwritten.insertPage.confirm")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var positionSummary: String {
        switch position {
        case .beforeCurrent:
            return String(format: String(localized: "New page will be inserted at page %lld."), Int64(currentPageNumber))
        case .afterCurrent:
            return String(format: String(localized: "New page will be inserted at page %lld."), Int64(currentPageNumber + 1))
        case .end:
            return String(format: String(localized: "New page will be appended at page %lld."), Int64(totalPages + 1))
        }
    }

    private func templateLocalizedName(_ template: LeafspanInkPaperTemplate) -> String {
        switch template {
        case .dotGrid: String(localized: "Dot Grid")
        case .lined: String(localized: "Lined")
        case .grid: String(localized: "Grid")
        case .cornell: String(localized: "Cornell")
        case .blank: String(localized: "Blank")
        }
    }

    private func templateMiniPreview(template: LeafspanInkPaperTemplate, selected: Bool) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(appearance.theme.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(selected ? appearance.theme.accent : appearance.theme.hairline, lineWidth: selected ? 2 : 0.8)
                )

            Canvas { context, size in
                let strokeColor = selected ? appearance.theme.accent.opacity(0.45) : appearance.theme.secondaryInk.opacity(0.28)
                switch template {
                case .dotGrid:
                    let step: CGFloat = 12
                    var y: CGFloat = 10
                    while y < size.height - 6 {
                        var x: CGFloat = 10
                        while x < size.width - 6 {
                            let rect = CGRect(x: x - 1, y: y - 1, width: 2, height: 2)
                            context.fill(Path(ellipseIn: rect), with: .color(strokeColor))
                            x += step
                        }
                        y += step
                    }
                case .lined:
                    var y: CGFloat = 14
                    while y < size.height - 6 {
                        var path = Path()
                        path.move(to: CGPoint(x: 8, y: y))
                        path.addLine(to: CGPoint(x: size.width - 8, y: y))
                        context.stroke(path, with: .color(strokeColor), lineWidth: 0.9)
                        y += 11
                    }
                case .grid:
                    let step: CGFloat = 12
                    var x: CGFloat = 10
                    while x < size.width - 6 {
                        var path = Path()
                        path.move(to: CGPoint(x: x, y: 6))
                        path.addLine(to: CGPoint(x: x, y: size.height - 6))
                        context.stroke(path, with: .color(strokeColor), lineWidth: 0.7)
                        x += step
                    }
                    var y: CGFloat = 10
                    while y < size.height - 6 {
                        var path = Path()
                        path.move(to: CGPoint(x: 6, y: y))
                        path.addLine(to: CGPoint(x: size.width - 6, y: y))
                        context.stroke(path, with: .color(strokeColor), lineWidth: 0.7)
                        y += step
                    }
                case .cornell:
                    var cue = Path()
                    cue.move(to: CGPoint(x: size.width * 0.30, y: 6))
                    cue.addLine(to: CGPoint(x: size.width * 0.30, y: size.height * 0.74))
                    context.stroke(cue, with: .color(strokeColor.opacity(1.2)), lineWidth: 1)

                    var sum = Path()
                    sum.move(to: CGPoint(x: 6, y: size.height * 0.74))
                    sum.addLine(to: CGPoint(x: size.width - 6, y: size.height * 0.74))
                    context.stroke(sum, with: .color(strokeColor.opacity(1.2)), lineWidth: 1)

                    var y: CGFloat = 16
                    while y < size.height * 0.72 {
                        var line = Path()
                        line.move(to: CGPoint(x: size.width * 0.35, y: y))
                        line.addLine(to: CGPoint(x: size.width - 8, y: y))
                        context.stroke(line, with: .color(strokeColor.opacity(0.65)), lineWidth: 0.7)
                        y += 10
                    }
                case .blank:
                    break
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .frame(height: 78)
    }
}

struct IPadNotebookCoverPickerSheet: View {
    let notebookTitle: String
    let currentStyle: LeafspanNotebookCoverStyle
    let onSelect: (LeafspanNotebookCoverStyle) -> Void
    let onCancel: () -> Void

    @EnvironmentObject private var appearance: IPadAppearanceStore

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(
                    columns: [
                        GridItem(.adaptive(minimum: 112, maximum: 150), spacing: 16),
                    ],
                    spacing: 18
                ) {
                    ForEach(LeafspanNotebookCoverStyle.allCases) { style in
                        let isSelected = style == currentStyle
                        Button {
                            onSelect(style)
                        } label: {
                            VStack(spacing: 8) {
                                ZStack(alignment: .topTrailing) {
                                    if style == .none {
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .fill(appearance.theme.surface)
                                            .aspectRatio(0.84, contentMode: .fit)
                                            .overlay {
                                                VStack(spacing: 6) {
                                                    Image(systemName: "doc.richtext")
                                                        .font(.system(size: 24, weight: .light))
                                                        .foregroundStyle(appearance.theme.mutedInk)
                                                    Text(String(localized: "Live Page"))
                                                        .font(.caption2.weight(.medium))
                                                        .foregroundStyle(appearance.theme.secondaryInk)
                                                }
                                            }
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                    .strokeBorder(appearance.theme.hairline, lineWidth: 1)
                                            )
                                    } else {
                                        IPadNotebookCoverView(
                                            title: notebookTitle,
                                            style: style,
                                            badgeLabel: nil
                                        )
                                    }

                                    if isSelected {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.system(size: 18, weight: .semibold))
                                            .foregroundStyle(appearance.theme.accent)
                                            .background(Circle().fill(appearance.theme.canvas).padding(2))
                                            .padding(7)
                                    }
                                }
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(isSelected ? appearance.theme.accent : Color.clear, lineWidth: 2.2)
                                )

                                Text(style.localizedTitle)
                                    .font(.caption.weight(isSelected ? .semibold : .medium))
                                    .foregroundStyle(isSelected ? appearance.theme.accent : appearance.theme.ink)
                                    .lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("leafspan.handwritten.cover.\(style.rawValue)")
                    }
                }
                .padding(20)
            }
            .background(appearance.theme.canvas)
            .navigationTitle(String(localized: "Notebook Cover"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Done"), action: onCancel)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
