import LeafspanShared
import SwiftUI

enum IPadTableEditorLayout {
    static var minimumInteractiveTarget: CGFloat {
        LeafspanDesignMetrics.minimumInteractiveTarget
    }

    static let columnWidth: CGFloat = 210

    static func alignmentSymbolName(for alignment: LeafspanTableAlignment) -> String {
        switch alignment {
        case .none: "text.justify"
        case .left: "text.alignleft"
        case .center: "text.aligncenter"
        case .right: "text.alignright"
        }
    }

    static func alignmentAccessibilityValue(for alignment: LeafspanTableAlignment) -> String {
        switch alignment {
        case .none: String(localized: "Default")
        case .left: String(localized: "Left")
        case .center: String(localized: "Center")
        case .right: String(localized: "Right")
        }
    }

    static func headerAccessibilityLabel(columnIndex: Int) -> String {
        String(format: String(localized: "Column %d Header"), columnIndex + 1)
    }

    static func columnLabel(columnIndex: Int) -> String {
        String(format: String(localized: "Column %d"), columnIndex + 1)
    }

    static func cellAccessibilityLabel(rowIndex: Int, columnIndex: Int) -> String {
        String(format: String(localized: "Row %d, Column %d"), rowIndex + 1, columnIndex + 1)
    }
}

struct IPadTableEditorSheet: View {
    @State private var editorState: LeafspanTableEditorState
    @State private var isShowingDiscardAlert = false
    let theme: IPadActiveTheme
    let onSave: (LeafspanLiveMarkdownTable) -> Void
    let onCancel: () -> Void

    init(
        initialTable: LeafspanLiveMarkdownTable,
        theme: IPadActiveTheme,
        onSave: @escaping (LeafspanLiveMarkdownTable) -> Void,
        onCancel: @escaping () -> Void
    ) {
        _editorState = State(initialValue: LeafspanTableEditorState(initialTable: initialTable))
        self.theme = theme
        self.onSave = onSave
        self.onCancel = onCancel
    }

    private var table: LeafspanLiveMarkdownTable { editorState.table }

    var body: some View {
        NavigationStack {
            ScrollView([.horizontal, .vertical]) {
                VStack(alignment: .leading, spacing: 10) {
                    // Headers: utility bar stacked above full-width TextField so headers align
                    // strictly with body cells below while keeping >=44pt touch targets.
                    HStack(alignment: .bottom, spacing: 8) {
                        ForEach(Array(editorState.columnIDs.enumerated()), id: \.element) { col, colID in
                            let currentAlignment = table.alignments.indices.contains(col) ? table.alignments[col] : .none
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 0) {
                                    Text(IPadTableEditorLayout.columnLabel(columnIndex: col))
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(theme.secondaryInk)
                                        .lineLimit(1)
                                    Spacer(minLength: 4)
                                    Button {
                                        if let idx = editorState.columnIndex(for: colID) {
                                            editorState.cycleAlignment(at: idx)
                                        }
                                    } label: {
                                        Image(systemName: IPadTableEditorLayout.alignmentSymbolName(for: currentAlignment))
                                            .font(.system(size: 14, weight: .medium))
                                            .foregroundStyle(currentAlignment == .none ? theme.secondaryInk : theme.accent)
                                            .frame(
                                                minWidth: IPadTableEditorLayout.minimumInteractiveTarget,
                                                minHeight: IPadTableEditorLayout.minimumInteractiveTarget
                                            )
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(String(localized: "Cycle Alignment"))
                                    .accessibilityValue(IPadTableEditorLayout.alignmentAccessibilityValue(for: currentAlignment))
                                    .accessibilityIdentifier("leafspan.tableEditor.col.align.\(col)")

                                    if table.headers.count > 1 {
                                        Button {
                                            if let idx = editorState.columnIndex(for: colID) {
                                                editorState.removeColumn(at: idx)
                                            }
                                        } label: {
                                            Image(systemName: "minus.circle")
                                                .font(.system(size: 14, weight: .medium))
                                                .foregroundStyle(theme.secondaryInk)
                                                .frame(
                                                    minWidth: IPadTableEditorLayout.minimumInteractiveTarget,
                                                    minHeight: IPadTableEditorLayout.minimumInteractiveTarget
                                                )
                                                .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel(String(localized: "Remove Column"))
                                        .accessibilityIdentifier("leafspan.tableEditor.col.remove.\(col)")
                                    }
                                }
                                .padding(.leading, 4)

                                TextField(
                                    IPadTableEditorLayout.headerAccessibilityLabel(columnIndex: col),
                                    text: Binding(
                                        get: {
                                            guard let idx = editorState.columnIndex(for: colID),
                                                  editorState.table.headers.indices.contains(idx) else { return "" }
                                            return editorState.table.headers[idx]
                                        },
                                        set: { newValue in
                                            guard let idx = editorState.columnIndex(for: colID) else { return }
                                            editorState.updateHeader(at: idx, to: newValue)
                                        }
                                    )
                                )
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(theme.ink)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 9)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(theme.surface)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(theme.hairline, lineWidth: 0.75)
                                )
                                .frame(width: IPadTableEditorLayout.columnWidth)
                                .accessibilityLabel(IPadTableEditorLayout.headerAccessibilityLabel(columnIndex: col))
                                .accessibilityIdentifier("leafspan.tableEditor.header.\(col)")
                            }
                            .frame(width: IPadTableEditorLayout.columnWidth)
                        }
                    }

                    Rectangle()
                        .fill(theme.hairline)
                        .frame(height: 0.75)

                    // Body rows keyed by stable UUIDs so deleting a middle row preserves focus.
                    ForEach(Array(editorState.rowIDs.enumerated()), id: \.element) { rowIdx, rowID in
                        HStack(spacing: 8) {
                            ForEach(Array(editorState.columnIDs.enumerated()), id: \.element) { colIdx, colID in
                                TextField(
                                    "",
                                    text: Binding(
                                        get: {
                                            guard let r = editorState.rowIndex(for: rowID),
                                                  let c = editorState.columnIndex(for: colID),
                                                  editorState.table.rows.indices.contains(r),
                                                  editorState.table.rows[r].indices.contains(c) else { return "" }
                                            return editorState.table.rows[r][c]
                                        },
                                        set: { newValue in
                                            guard let r = editorState.rowIndex(for: rowID),
                                                  let c = editorState.columnIndex(for: colID) else { return }
                                            editorState.updateCell(row: r, column: c, to: newValue)
                                        }
                                    )
                                )
                                .font(.system(size: 14))
                                .foregroundStyle(theme.ink)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 9)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(theme.surface)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(theme.hairline, lineWidth: 0.75)
                                )
                                .frame(width: IPadTableEditorLayout.columnWidth)
                                .accessibilityLabel(IPadTableEditorLayout.cellAccessibilityLabel(rowIndex: rowIdx, columnIndex: colIdx))
                                .accessibilityIdentifier("leafspan.tableEditor.cell.\(rowIdx).\(colIdx)")
                            }
                            Button {
                                if let idx = editorState.rowIndex(for: rowID) {
                                    editorState.removeRow(at: idx)
                                }
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(theme.secondaryInk)
                                    .frame(
                                        minWidth: IPadTableEditorLayout.minimumInteractiveTarget,
                                        minHeight: IPadTableEditorLayout.minimumInteractiveTarget
                                    )
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(String(localized: "Delete Row"))
                            .accessibilityIdentifier("leafspan.tableEditor.removeRow.\(rowIdx)")
                        }
                    }

                    HStack(spacing: 12) {
                        Button {
                            editorState.addRow()
                        } label: {
                            Label(String(localized: "Add Row"), systemImage: "plus")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(theme.accent)
                                .padding(.horizontal, 14)
                                .frame(minHeight: IPadTableEditorLayout.minimumInteractiveTarget)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(theme.surface)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(theme.hairline, lineWidth: 0.75)
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("leafspan.tableEditor.addRow")

                        Button {
                            editorState.addColumn(title: String(localized: "Column"))
                        } label: {
                            Label(String(localized: "Add Column"), systemImage: "plus.rectangle.on.rectangle")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(theme.accent)
                                .padding(.horizontal, 14)
                                .frame(minHeight: IPadTableEditorLayout.minimumInteractiveTarget)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(theme.surface)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(theme.hairline, lineWidth: 0.75)
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("leafspan.tableEditor.addColumn")
                    }
                    .padding(.top, 6)
                }
                .padding(16)
            }
            .background(theme.canvas.ignoresSafeArea())
            .navigationTitle(String(localized: "Visual Table Editor"))
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(editorState.hasUnsavedChanges)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Cancel")) {
                        if editorState.hasUnsavedChanges {
                            isShowingDiscardAlert = true
                        } else {
                            onCancel()
                        }
                    }
                    .accessibilityIdentifier("leafspan.tableEditor.cancel")
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        _ = editorState.undo()
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                            .frame(minWidth: 32, minHeight: 32)
                    }
                    .disabled(!editorState.canUndo)
                    .accessibilityLabel(String(localized: "Undo"))
                    .accessibilityIdentifier("leafspan.tableEditor.undo")

                    Button {
                        _ = editorState.redo()
                    } label: {
                        Image(systemName: "arrow.uturn.forward")
                            .frame(minWidth: 32, minHeight: 32)
                    }
                    .disabled(!editorState.canRedo)
                    .accessibilityLabel(String(localized: "Redo"))
                    .accessibilityIdentifier("leafspan.tableEditor.redo")

                    Button(String(localized: "Apply")) {
                        onSave(editorState.table)
                    }
                    .fontWeight(.semibold)
                    .accessibilityIdentifier("leafspan.tableEditor.apply")
                }
            }
            .alert(String(localized: "Discard Edits?"), isPresented: $isShowingDiscardAlert) {
                Button(String(localized: "Discard Edits"), role: .destructive, action: onCancel)
                Button(String(localized: "Keep Editing"), role: .cancel) {}
            } message: {
                Text(String(localized: "You have unsaved table edits."))
            }
        }
        .tint(theme.accent)
    }
}
