import LeafspanShared
import SwiftUI

enum SidebarShortNotesFeedback {
    static func promoteMessage(
        didTrashOriginal: Bool,
        trashErrorMessage: String?,
        language: AppLanguage
    ) -> String {
        if didTrashOriginal {
            return language.localized(
                en: "Promoted to Long Note",
                zh: "已转为长笔记",
                ja: "長いノートに変換しました"
            )
        }
        let detail = trashErrorMessage?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let suffix = detail.isEmpty ? "" : " (\(detail))"
        return language.localized(
            en: "Promoted to Long Note, but the original short note could not be moved to Trash\(suffix).",
            zh: "已转为长笔记，但原短笔记未能移至废纸篓\(suffix)。",
            ja: "長いノートに変換しましたが、元のショートノートをゴミ箱に移動できませんでした\(suffix)。"
        )
    }

    static func cloudDownloadMessage(
        for result: LeafspanCloudDownloadResult,
        language: AppLanguage
    ) -> String {
        if let firstError = result.failedItems.first?.message {
            return firstError
        }
        if result.requestedCount > 0 {
            switch language.resolved {
            case .simplifiedChinese:
                return "已请求从 iCloud 下载 \(result.requestedCount) 条短笔记。"
            case .japanese:
                return "\(result.requestedCount) 件のショートノートの iCloud ダウンロードをリクエストしました。"
            case .english, .system:
                return "Requested iCloud download for \(result.requestedCount) short notes."
            }
        }
        return language.text("No downloadable iCloud placeholders found.")
    }
}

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
        failedTrashCount: Int = 0,
        firstTrashError: String? = nil,
        language: AppLanguage
    ) -> String {
        if removedOriginals {
            if failedTrashCount > 0 {
                let detail = firstTrashError?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let suffix = detail.isEmpty ? "" : " (\(detail))"
                return language.localized(
                    en: "Merged \(count) short notes into a long note, but \(failedTrashCount) original(s) could not be moved to Trash\(suffix).",
                    zh: "已将 \(count) 条短笔记合并为长笔记，但有 \(failedTrashCount) 条原短笔记未能移至废纸篓\(suffix)。",
                    ja: "\(count) 件のショートノートを長いノートに統合しましたが、\(failedTrashCount) 件の元ノートをゴミ箱に移動できませんでした\(suffix)。"
                )
            }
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
