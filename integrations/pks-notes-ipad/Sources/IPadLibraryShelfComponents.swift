import LeafspanShared
import SwiftUI

enum IPadLibrarySection: String, CaseIterable, Identifiable {
    case all, recent, favorites, notes, handwritten, pdfs, mindMaps
    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: String(localized: "All Files")
        case .recent: String(localized: "Recent")
        case .favorites: String(localized: "Favorites")
        case .notes: String(localized: "Notes")
        case .handwritten: String(localized: "Handwritten")
        case .pdfs: String(localized: "PDFs")
        case .mindMaps: String(localized: "Mind Maps")
        }
    }

    var symbolName: String {
        switch self {
        case .all: "square.grid.2x2"
        case .recent: "clock"
        case .favorites: "star"
        case .notes: "doc.text"
        case .handwritten: "pencil.and.scribble"
        case .pdfs: "doc.richtext"
        case .mindMaps: "point.3.connected.trianglepath.dotted"
        }
    }

    static var primarySections: [IPadLibrarySection] { [.all, .recent, .favorites] }
    static var typeSections: [IPadLibrarySection] { [.notes, .handwritten, .pdfs, .mindMaps] }
}

enum IPadLibraryDisplayMode: String {
    case grid, list
}

enum IPadLibrarySortOrder: String, CaseIterable, Identifiable {
    case name, modified, type
    var id: String { rawValue }

    var title: String {
        switch self {
        case .name: String(localized: "Name")
        case .modified: String(localized: "Modified")
        case .type: String(localized: "Type")
        }
    }
}

enum IPadLibraryFormatters {
    private static let relativeDateFormatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        return f
    }()

    static func subtitle(for item: LeafspanDocument, modificationDates: [String: Date]) -> String {
        if item.kind == .folder {
            return "\(item.children.count) \(String(localized: "Items"))"
        }
        let parent = item.url.deletingLastPathComponent().lastPathComponent
        let base = parent.isEmpty ? kindBadgeLabel(for: item.kind) : parent
        if let mod = item.modifiedAt ?? modificationDates[item.id] {
            let rel = relativeDateFormatter.localizedString(for: mod, relativeTo: Date())
            return "\(base) · \(rel)"
        }
        return base
    }

    nonisolated static func kindBadgeLabel(for kind: LeafspanDocumentKind) -> String {
        switch kind {
        case .markdown: "MD"
        case .pdf: "PDF"
        case .handwritten: "NOTE"
        case .mindMap: "MAP"
        case .image: "IMG"
        case .folder: "DIR"
        case .other: "FILE"
        }
    }
}

struct IPadShelfCardCover: View {
    let item: LeafspanDocument
    let isFavorite: Bool
    let badgeLabel: String

    @EnvironmentObject private var appearance: IPadAppearanceStore
    @State private var thumbnail: UIImage?
    @State private var excerpt: String?
    @State private var refreshRevision = 0

    init(item: LeafspanDocument, isFavorite: Bool, badgeLabel: String) {
        self.item = item
        self.isFavorite = isFavorite
        self.badgeLabel = badgeLabel
        switch item.kind {
        case .pdf, .image, .handwritten:
            _thumbnail = State(initialValue: IPadShelfThumbnailCache.shared.cachedImage(forPath: item.id))
            _excerpt = State(initialValue: nil)
        case .markdown:
            _thumbnail = State(initialValue: nil)
            _excerpt = State(initialValue: IPadShelfThumbnailCache.shared.cachedExcerpt(forPath: item.id, modifiedAt: item.modifiedAt))
        case .mindMap, .folder, .other:
            _thumbnail = State(initialValue: nil)
            _excerpt = State(initialValue: nil)
        }
    }

    var body: some View {
        let tint = item.kind.iPadTint(theme: appearance.theme)
        ZStack(alignment: .topTrailing) {
            if item.kind == .folder {
                folderCover(tint: tint)
            } else {
                documentCover(tint: tint)
            }

            if isFavorite {
                Image(systemName: "star.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(appearance.theme.accent)
                    .padding(7)
                    .background(Circle().fill(appearance.theme.canvas.opacity(0.92)))
                    .padding(10)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .leafspanThumbnailDidInvalidate)) { note in
            if let path = note.object as? String,
               path == item.id {
                refreshRevision &+= 1
            }
        }
        .task(id: "\(item.id)#\(refreshRevision)") {
            switch item.kind {
            case .pdf, .image, .handwritten:
                if let cached = IPadShelfThumbnailCache.shared.cachedImage(forPath: item.id) {
                    if thumbnail !== cached { thumbnail = cached }
                } else {
                    let loaded = await IPadShelfThumbnailCache.shared.loadThumbnail(for: item)
                    if !Task.isCancelled {
                        thumbnail = loaded
                    }
                }
            case .markdown:
                if let cached = IPadShelfThumbnailCache.shared.cachedExcerpt(forPath: item.id, modifiedAt: item.modifiedAt) {
                    if excerpt != cached { excerpt = cached }
                } else {
                    let loaded = await IPadShelfThumbnailCache.shared.loadMarkdownExcerpt(for: item)
                    if !Task.isCancelled {
                        excerpt = loaded
                    }
                }
            case .mindMap, .folder, .other:
                break
            }
        }
    }

    private func folderCover(tint: Color) -> some View {
        ZStack {
            // Subtle back-sheet depth cue so folders feel tactile & dimensional
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(tint.opacity(0.08))
                .padding(.horizontal, 10)
                .offset(y: -4)

            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [appearance.theme.surface, appearance.theme.surface.opacity(0.92)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .shadow(color: Color.black.opacity(0.04), radius: 7, y: 3)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(appearance.theme.hairline, lineWidth: 0.75)
                )

            VStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(tint.opacity(0.11))
                        .frame(width: 68, height: 68)
                    Image(systemName: "folder.fill")
                        .font(.system(size: 36, weight: .regular))
                        .foregroundStyle(tint.opacity(0.88))
                }

                Text("\(item.children.count) \(String(localized: "Items"))")
                    .font(.caption2.weight(.medium).monospacedDigit())
                    .foregroundStyle(appearance.theme.secondaryInk)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(Capsule(style: .continuous).fill(appearance.theme.canvas.opacity(0.9)))
                    .overlay(Capsule(style: .continuous).strokeBorder(appearance.theme.hairline.opacity(0.6), lineWidth: 0.5))
            }
        }
        .aspectRatio(0.84, contentMode: .fit)
    }

    private func documentCover(tint: Color) -> some View {
        ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(appearance.theme.surface)
                .shadow(color: Color.black.opacity(0.05), radius: 8, y: 3)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(appearance.theme.hairline, lineWidth: 0.75)
                )

            if let thumbnail {
                Image(uiImage: thumbnail)
                    .resizable()
                    .scaledToFill()
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(alignment: .leading) {
                        LinearGradient(
                            colors: [Color.black.opacity(0.07), Color.clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: 7)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(appearance.theme.hairline, lineWidth: 0.75)
                    )
                    .overlay(alignment: .bottomLeading) {
                        Text(badgeLabel)
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .tracking(0.5)
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule(style: .continuous).fill(tint.opacity(0.92)))
                            .padding(10)
                    }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Image(systemName: item.kind.iPadSymbolName)
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(tint)
                            .frame(width: 34, height: 34)
                            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(tint.opacity(0.12)))
                        Spacer()
                    }

                    if let excerpt, !excerpt.isEmpty {
                        Text(excerpt)
                            .font(.system(size: 10.5, weight: .regular, design: appearance.fontStyle.fontDesign))
                            .foregroundStyle(appearance.theme.secondaryInk)
                            .lineSpacing(2.5)
                            .lineLimit(5)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Spacer(minLength: 4)
                        VStack(alignment: .leading, spacing: 6) {
                            RoundedRectangle(cornerRadius: 2).fill(appearance.theme.ink.opacity(0.12)).frame(height: 5)
                            RoundedRectangle(cornerRadius: 2).fill(appearance.theme.ink.opacity(0.08)).frame(width: 96, height: 5)
                            RoundedRectangle(cornerRadius: 2).fill(appearance.theme.ink.opacity(0.06)).frame(width: 68, height: 5)
                        }
                    }

                    Spacer(minLength: 4)

                    Text(badgeLabel)
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .tracking(0.5)
                        .foregroundStyle(tint)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule(style: .continuous).fill(tint.opacity(0.12)))
                }
                .padding(13)
            }
        }
        .aspectRatio(0.84, contentMode: .fit)
    }
}

struct IPadShelfCardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.972 : 1.0)
            .opacity(configuration.isPressed ? 0.94 : 1.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.78), value: configuration.isPressed)
    }
}

struct IPadQuickCaptureSheet: View {
    let suggestedTags: [String]
    let onCapture: (_ text: String, _ title: String, _ tags: [String], _ openAfterSave: Bool) -> Void

    @EnvironmentObject private var appearance: IPadAppearanceStore
    @Environment(\.dismiss) private var dismiss
    @State private var titleText = ""
    @State private var bodyText = ""
    @State private var selectedTags: Set<String> = []
    @FocusState private var bodyFocused: Bool

    private var canSave: Bool {
        !bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                TextField(String(localized: "Optional Title (blank appends to Quick Capture.md)"), text: $titleText)
                    .font(.headline)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(appearance.theme.surface)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(appearance.theme.hairline, lineWidth: 0.75)
                    )

                if !suggestedTags.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(suggestedTags, id: \.self) { tag in
                                let active = selectedTags.contains(tag)
                                Button {
                                    if active { selectedTags.remove(tag) } else { selectedTags.insert(tag) }
                                } label: {
                                    Text("#\(tag)")
                                        .font(.caption.weight(active ? .semibold : .medium))
                                        .foregroundStyle(active ? Color.white : appearance.theme.secondaryInk)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(
                                            Capsule(style: .continuous)
                                                .fill(active ? appearance.theme.accent : appearance.theme.surface)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                ZStack(alignment: .topLeading) {
                    TextEditor(text: $bodyText)
                        .font(.body)
                        .focused($bodyFocused)
                        .scrollContentBackground(.hidden)
                        .padding(8)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(appearance.theme.surface)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(appearance.theme.hairline, lineWidth: 0.75)
                        )

                    if bodyText.isEmpty {
                        Text(String(localized: "Capture a quick thought, quote, or link…"))
                            .font(.body)
                            .foregroundStyle(appearance.theme.mutedInk)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 16)
                            .allowsHitTesting(false)
                    }
                }
                .frame(minHeight: 150)

                HStack(spacing: 10) {
                    Button {
                        onCapture(bodyText, titleText, Array(selectedTags).sorted(), false)
                        dismiss()
                    } label: {
                        Text(String(localized: "Save"))
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(canSave ? appearance.theme.accent : appearance.theme.mutedInk.opacity(0.3))
                            )
                            .foregroundStyle(Color.white)
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSave)

                    Button {
                        onCapture(bodyText, titleText, Array(selectedTags).sorted(), true)
                        dismiss()
                    } label: {
                        Text(String(localized: "Save & Open"))
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(appearance.theme.surface)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(appearance.theme.hairline, lineWidth: 0.75)
                            )
                            .foregroundStyle(canSave ? appearance.theme.ink : appearance.theme.mutedInk)
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSave)
                }
            }
            .padding(16)
            .background(appearance.theme.canvas)
            .navigationTitle(String(localized: "Quick Capture"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Cancel")) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onAppear { bodyFocused = true }
    }
}
