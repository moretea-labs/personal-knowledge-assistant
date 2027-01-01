import LeafspanShared
import SwiftUI

enum LeafspanCommandPaletteID: String, Identifiable, Hashable {
    case newNote
    case newFolder
    case newMindMap
    case newWhiteboard
    case addWorkspace
    case quickOpen
    case searchWorkspace
    case findCurrentFile
    case saveMarkdown
    case readMode
    case splitMode
    case editMode
    case mindMap
    case outline
    case relationships
    case revealCurrentFile
    case back
    case forward
    case globalSearch
    case settings
    case toggleMarkdownToolbar
    case versionHistory
    case recentlyDeleted
    case exportCenter

    var id: String { rawValue }
}

struct LeafspanCommandPaletteItem: Identifiable {
    let id: LeafspanCommandPaletteID
    let title: String
    let symbol: String
    let shortcut: String?
    let keywords: [String]
    var showsProBadge: Bool = false
}

struct LeafspanCommandPalette: View {
    let items: [LeafspanCommandPaletteItem]
    let language: AppLanguage
    let onActivate: (LeafspanCommandPaletteID) -> Void
    let onDismiss: () -> Void

    @State private var query = ""
    @State private var selectedID: LeafspanCommandPaletteID?
    @FocusState private var queryFocused: Bool

    private var filteredItems: [LeafspanCommandPaletteItem] {
        let normalized = query
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: language.locale)

        guard !normalized.isEmpty else { return items }

        return items.compactMap { item -> (LeafspanCommandPaletteItem, Int)? in
            let title = item.title.folding(
                options: [.caseInsensitive, .diacriticInsensitive],
                locale: language.locale
            )
            let searchable = ([item.title] + item.keywords)
                .joined(separator: " ")
                .folding(
                    options: [.caseInsensitive, .diacriticInsensitive],
                    locale: language.locale
                )

            let score: Int
            if title == normalized {
                score = 0
            } else if title.hasPrefix(normalized) {
                score = 1
            } else if searchable.contains(normalized) {
                score = 2
            } else {
                return nil
            }
            return (item, score)
        }
        .sorted {
            if $0.1 != $1.1 { return $0.1 < $1.1 }
            return $0.0.title.localizedCaseInsensitiveCompare($1.0.title) == .orderedAscending
        }
        .map(\.0)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "command")
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(.secondary)
                TextField(language.text("Search commands…"), text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 16))
                    .focused($queryFocused)
                    .onSubmit { activateSelection() }
                    .onKeyPress(.downArrow) {
                        moveSelection(by: 1)
                        return .handled
                    }
                    .onKeyPress(.upArrow) {
                        moveSelection(by: -1)
                        return .handled
                    }
                    .onKeyPress(.escape) {
                        onDismiss()
                        return .handled
                    }
            }
            .padding(.horizontal, 16)
            .frame(height: 48)

            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(height: 0.5)

            if filteredItems.isEmpty {
                ContentUnavailableView(
                    language.text("No matching commands."),
                    systemImage: "command"
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical) {
                    LazyVStack(spacing: 2) {
                        ForEach(filteredItems) { item in
                            commandRow(item)
                        }
                    }
                    .padding(8)
                }
                .scrollIndicators(.hidden)
            }
        }
        .frame(width: 560, height: 410)
        .onAppear {
            selectedID = filteredItems.first?.id
            Task { @MainActor in
                await Task.yield()
                queryFocused = true
            }
        }
        .onChange(of: query) { _, _ in
            selectedID = filteredItems.first?.id
        }
    }

    private func commandRow(_ item: LeafspanCommandPaletteItem) -> some View {
        let selected = selectedID == item.id
        return Button {
            onActivate(item.id)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: item.symbol)
                    .symbolRenderingMode(.monochrome)
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 20)
                    .foregroundStyle(selected ? .primary : .secondary)

                Text(item.title)
                    .font(.system(size: 13))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                if item.showsProBadge {
                    LeafspanProBadge(compact: true)
                }

                Spacer(minLength: 12)

                if let shortcut = item.shortcut {
                    Text(shortcut)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(
                selected ? Color.primary.opacity(0.08) : Color.clear,
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering { selectedID = item.id }
        }
        .accessibilityIdentifier("pks-command-palette-\(item.id.rawValue)")
    }

    private func moveSelection(by delta: Int) {
        let visible = filteredItems
        guard !visible.isEmpty else {
            selectedID = nil
            return
        }
        let current = selectedID.flatMap { id in
            visible.firstIndex(where: { $0.id == id })
        } ?? (delta < 0 ? visible.count : -1)
        let next = min(max(0, current + delta), visible.count - 1)
        selectedID = visible[next].id
    }

    private func activateSelection() {
        let visible = filteredItems
        guard !visible.isEmpty else { return }
        let item = selectedID.flatMap { id in
            visible.first(where: { $0.id == id })
        } ?? visible[0]
        onActivate(item.id)
    }
}
