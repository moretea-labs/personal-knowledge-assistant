import LeafspanShared
import SwiftUI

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
                            HStack(spacing: 4) {
                                TextField(
                                    "",
                                    text: Binding(
                                        get: { table.headers.indices.contains(col) ? table.headers[col] : "" },
                                        set: { table = table.updatingHeader(at: col, to: $0) }
                                    )
                                )
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 14, weight: .semibold))

                                Button {
                                    table = table.cyclingAlignment(at: col)
                                } label: {
                                    Image(systemName: alignmentIcon(table.alignments.indices.contains(col) ? table.alignments[col] : .none))
                                        .font(.system(size: 13))
                                }
                                .accessibilityLabel(String(localized: "Cycle Alignment"))
                                .accessibilityIdentifier("leafspan.tableEditor.col.align.\(col)")

                                if table.headers.count > 1 {
                                    Button {
                                        table = table.removingColumn(at: col)
                                    } label: {
                                        Image(systemName: "minus.circle")
                                            .font(.system(size: 13))
                                            .foregroundStyle(.secondary)
                                    }
                                    .accessibilityLabel(String(localized: "Remove Column"))
                                    .accessibilityIdentifier("leafspan.tableEditor.col.remove.\(col)")
                                }
                            }
                            .frame(width: 150)
                        }
                    }

                    Divider()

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
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 14))
                                .frame(width: 150)
                            }
                            Button {
                                table = table.removingRow(at: rowIdx)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 13))
                                    .foregroundStyle(.secondary)
                            }
                            .accessibilityLabel(String(localized: "Delete Row"))
                            .accessibilityIdentifier("leafspan.tableEditor.removeRow.\(rowIdx)")
                        }
                    }

                    HStack(spacing: 12) {
                        Button {
                            table = table.addingRow()
                        } label: {
                            Label(String(localized: "Add Row"), systemImage: "plus")
                        }
                        .accessibilityIdentifier("leafspan.tableEditor.addRow")
                        Button {
                            table = table.addingColumn(title: String(localized: "Column"))
                        } label: {
                            Label(String(localized: "Add Column"), systemImage: "plus.rectangle.on.rectangle")
                        }
                        .accessibilityIdentifier("leafspan.tableEditor.addColumn")
                    }
                    .padding(.top, 6)
                }
                .padding(16)
            }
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
    }

    private func alignmentIcon(_ alignment: LeafspanTableAlignment) -> String {
        switch alignment {
        case .none: "text.justify"
        case .left: "text.alignleft"
        case .center: "text.aligncenter"
        case .right: "text.alignright"
        }
    }
}
