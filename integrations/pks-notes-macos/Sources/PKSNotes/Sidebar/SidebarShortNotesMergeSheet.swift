import LeafspanShared
import SwiftUI

/// Lightweight confirmation sheet for merging selected macOS short notes into a long note.
/// Defaults `removeOriginals` to `false` so zero source notes are deleted implicitly.
struct SidebarShortNotesMergeSheet: View {
    @Environment(\.notesLanguage) private var language

    let selectedCount: Int
    let isMerging: Bool
    @Binding var titleInput: String
    @Binding var removeOriginals: Bool
    let onCancel: () -> Void
    let onConfirm: (_ title: String, _ removeOriginals: Bool) -> Void

    static func defaultTitle(language: AppLanguage) -> String {
        language.localized(en: "Short Notes Synthesis", zh: "短笔记汇编", ja: "ショートノートまとめ")
    }

    static func completionMessage(
        count: Int,
        removedOriginals: Bool,
        language: AppLanguage
    ) -> String {
        if removedOriginals {
            return language.localized(
                en: "Merged \(count) short notes into a long note (originals moved to Trash).",
                zh: "已将 \(count) 条短笔记合并为长笔记（原短笔记已移至废纸篓）。",
                ja: "\(count) 件のショートノートを長いノートに統合しました（元のノートはゴミ箱に移動しました）。"
            )
        }
        return language.localized(
            en: "Merged \(count) short notes into a long note (originals kept).",
            zh: "已将 \(count) 条短笔记合并为长笔记（已保留原短笔记）。",
            ja: "\(count) 件のショートノートを長いノートに統合しました（元のノートは保持しました）。"
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(
                language.localized(
                    en: "Merge \(selectedCount) Short Notes",
                    zh: "合并 \(selectedCount) 条短笔记",
                    ja: "\(selectedCount) 件のショートノートを統合"
                )
            )
            .font(.headline)

            VStack(alignment: .leading, spacing: 6) {
                Text(language.localized(en: "Title", zh: "标题", ja: "タイトル"))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                TextField(
                    Self.defaultTitle(language: language),
                    text: $titleInput
                )
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("leafspan.shortNotes.mergeTitleField")
            }

            Toggle(isOn: $removeOriginals) {
                Text(
                    language.localized(
                        en: "Move original short notes to Trash after merging",
                        zh: "合并后将原短笔记移至废纸篓",
                        ja: "統合後に元のショートノートをゴミ箱へ移動"
                    )
                )
                .font(.callout)
            }
            .accessibilityIdentifier("leafspan.shortNotes.mergeRemoveOriginals")

            HStack {
                Spacer()
                Button(language.localized(en: "Cancel", zh: "取消", ja: "キャンセル")) {
                    onCancel()
                }
                .keyboardShortcut(.cancelAction)

                Button(language.localized(en: "Merge", zh: "合并", ja: "統合")) {
                    let chosenTitle = titleInput.trimmingCharacters(in: .whitespacesAndNewlines)
                    onConfirm(
                        chosenTitle.isEmpty ? Self.defaultTitle(language: language) : chosenTitle,
                        removeOriginals
                    )
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(selectedCount < 2 || isMerging)
                .accessibilityIdentifier("leafspan.shortNotes.mergeSheetConfirm")
            }
        }
        .padding(18)
        .frame(width: 360)
    }
}
