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

    static func cellAccessibilityLabel(rowIndex: Int, columnIndex: Int) -> String {
        String(format: String(localized: "Row %d, Column %d"), rowIndex + 1, columnIndex + 1)
    }
}

struct IPadTableEditorSheet: View {
    @State private var table: LeafspanLiveMarkdownTable
    let theme: IPadActiveTheme
    let onSave: (LeafspanLiveMarkdownTable) -> Void
    let onCancel: () -> Void

    init(
        initialTable: LeafspanLiveMarkdownTable,
        theme: IPadActiveTheme,
        onSave: @escaping (LeafspanLiveMarkdownTable) -> Void,
        onCancel: @escaping () -> Void
    ) {
        _table = State(initialValue: initialTable)
        self.theme = theme
        self.onSave = onSave
        self.onCancel = onCancel
    }

    var body: some View {
        NavigationStack {
            ScrollView([.horizontal, .vertical]) {
                VStack(alignment: .leading, spacing: 10) {
                    // Headers
                    HStack(spacing: 8) {
                        ForEach(Array(table.headers.enumerated()), id: \.offset) { col, _ in
                            let currentAlignment = table.alignments.indices.contains(col) ? table.alignments[col] : .none
                            HStack(spacing: 2) {
                                TextField(
                                    IPadTableEditorLayout.headerAccessibilityLabel(columnIndex: col),
                                    text: Binding(
                                        get: { table.headers.indices.contains(col) ? table.headers[col] : "" },
                                        set: { table = table.updatingHeader(at: col, to: $0) }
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
                                .accessibilityLabel(IPadTableEditorLayout.headerAccessibilityLabel(columnIndex: col))
                                .accessibilityIdentifier("leafspan.tableEditor.header.\(col)")

                                Button {
                                    table = table.cyclingAlignment(at: col)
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
                                        table = table.removingColumn(at: col)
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
                            .frame(width: IPadTableEditorLayout.columnWidth)
                        }
                    }

                    Rectangle()
                        .fill(theme.hairline)
                        .frame(height: 0.75)

                    // Body rows
                    ForEach(Array(table.rows.enumerated()), id: \.offset) { rowIdx, row in
                        HStack(spacing: 8) {
                            ForEach(Array(table.headers.enumerated()), id: \.offset) { colIdx, _ in
                                TextField(
                                    "",
                                    text: Binding(
                                        get: { row.indices.contains(colIdx) ? row[colIdx] : "" },
                                        set: { table = table.updatingCell(row: rowIdx, column: colIdx, to: $0) }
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
                                table = table.removingRow(at: rowIdx)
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
                            table = table.addingRow()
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
                            table = table.addingColumn(title: String(localized: "Column"))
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
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Cancel"), action: onCancel)
                        .accessibilityIdentifier("leafspan.tableEditor.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Apply")) {
                        onSave(table)
                    }
                    .accessibilityIdentifier("leafspan.tableEditor.apply")
                }
            }
        }
        .tint(theme.accent)
    }
}
