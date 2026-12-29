import Foundation
import LeafspanShared

/// Read-only XMind import from a bounded single ZIP entry. The original .xmind
/// archive is never extracted to disk or modified. Content remains a Markdown
/// outline once the user chooses to import it into Leafspan.
///
/// Parsing, Markdown outline emission, and bounded `ImageIO` PNG normalization
/// are delegated to `LeafspanXMindImport` in `LeafspanShared`.
enum XMindPackage {
    enum Failure: LocalizedError {
        case unsupported, malformed, missingEntry, tooLarge, tooDeep, failedToRead, unsupportedAttachment

        var errorDescription: String? {
            localizedDescription(for: AppLanguage.current)
        }

        func localizedDescription(for language: AppLanguage) -> String {
            switch self {
            case .unsupported:
                return language.localized(
                    en: "This is not an XMind archive with a supported content.json or content.xml.",
                    zh: "这不是包含受支持 content.json 或 content.xml 的 XMind 压缩包。",
                    ja: "対応する content.json または content.xml を含む XMind アーカイブではありません。"
                )
            case .malformed:
                return language.localized(
                    en: "This XMind document has no readable topic hierarchy.",
                    zh: "此 XMind 文档没有可读的主题层级。",
                    ja: "この XMind ドキュメントには読み取り可能なトピック階層がありません。"
                )
            case .missingEntry:
                return language.localized(
                    en: "The requested entry is missing from this XMind archive.",
                    zh: "此 XMind 压缩包缺少所需条目。",
                    ja: "この XMind アーカイブに必要なエントリがありません。"
                )
            case .tooLarge:
                return language.localized(
                    en: "The XMind archive or its topic data exceeds the safe import limit.",
                    zh: "XMind 压缩包或其主题数据超出安全导入上限。",
                    ja: "XMind アーカイブまたはトピックデータが安全な読み込み上限を超えています。"
                )
            case .tooDeep:
                return language.localized(
                    en: "This XMind map is nested too deeply (maximum 64 levels).",
                    zh: "此 XMind 导图层级过深（最多 64 层）。",
                    ja: "この XMind マップは階層が深すぎます（最大 64 階層）。"
                )
            case .failedToRead:
                return language.localized(
                    en: "The XMind archive could not be read. Try exporting it as OPML from XMind.",
                    zh: "无法读取 XMind 压缩包，请尝试在 XMind 中导出为 OPML。",
                    ja: "XMind アーカイブを読み取れませんでした。XMind から OPML として書き出してお試しください。"
                )
            case .unsupportedAttachment:
                return language.localized(
                    en: "An embedded XMind image is missing, unsafe, or not a supported PNG, JPEG, or TIFF. The import was not written.",
                    zh: "内嵌的 XMind 图片缺失、不安全，或不是受支持的 PNG、JPEG 或 TIFF 格式，导入未写入。",
                    ja: "埋め込みの XMind 画像が見つからない、安全ではない、または非対応の形式（PNG/JPEG/TIFF 以外）です。読み込みは書き込まれませんでした。"
                )
            }
        }
    }

    struct ImportedDocument {
        let markdown: String
        let images: [MindNodePackage.ImportedImage]
    }

    static func importOutline(from url: URL) throws -> String {
        try readDocument(from: url, includeImages: false).markdown
    }

    static func importDocument(from url: URL) throws -> ImportedDocument {
        try readDocument(from: url, includeImages: true)
    }

    private static func readDocument(from url: URL, includeImages: Bool) throws -> ImportedDocument {
        do {
            if includeImages {
                let imported = try LeafspanXMindImport.importDocument(
                    from: url,
                    allowEmptyTopicTitle: true
                )
                return ImportedDocument(
                    markdown: imported.markdown,
                    images: imported.images.map {
                        MindNodePackage.ImportedImage(
                            marker: $0.marker,
                            stem: $0.stem,
                            png: $0.pngData
                        )
                    }
                )
            } else {
                let markdown = try LeafspanXMindImport.markdown(
                    from: url,
                    allowEmptyTopicTitle: true,
                    resolveEmbeddedImage: nil
                )
                return ImportedDocument(markdown: markdown, images: [])
            }
        } catch let failure as Failure {
            throw failure
        } catch LeafspanXMindAttachmentFailure.unsupportedAttachment {
            throw Failure.unsupportedAttachment
        } catch let shared as LeafspanXMindImport.Failure {
            throw mapSharedFailure(shared)
        }
    }

    private static func mapSharedFailure(_ failure: LeafspanXMindImport.Failure) -> Failure {
        switch failure {
        case .unsupported: .unsupported
        case .malformed: .malformed
        case .missingEntry: .missingEntry
        case .tooLarge: .tooLarge
        case .tooDeep: .tooDeep
        case .failedToRead: .failedToRead
        }
    }
}
