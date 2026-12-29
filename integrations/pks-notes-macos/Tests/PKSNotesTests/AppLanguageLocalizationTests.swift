import XCTest
@testable import LeafspanShared
@testable import PKSNotes

final class AppLanguageLocalizationTests: XCTestCase {
    func testJapaneseCaseAndLocaleResolution() {
        XCTAssertTrue(AppLanguage.allCases.contains(.japanese))
        XCTAssertEqual(AppLanguage.japanese.rawValue, "ja")
        XCTAssertEqual(AppLanguage.restored("ja"), .japanese)
        XCTAssertEqual(AppLanguage.japanese.locale.identifier, "ja")
    }

    func testResolveSystemLanguagePrioritizesJapaneseAndChinese() {
        XCTAssertEqual(AppLanguage.resolveSystemLanguage(preferredLanguages: ["ja-JP", "en-US"]), .japanese)
        XCTAssertEqual(AppLanguage.resolveSystemLanguage(preferredLanguages: ["zh-Hans-CN", "en-US"]), .simplifiedChinese)
        XCTAssertEqual(AppLanguage.resolveSystemLanguage(preferredLanguages: ["en-US"]), .english)
        XCTAssertEqual(AppLanguage.resolveSystemLanguage(preferredLanguages: ["fr-FR"]), .english)
        XCTAssertEqual(AppLanguage.resolveSystemLanguage(preferredLanguages: []), .english)
    }

    func testJapaneseTranslationsAndFallback() {
        XCTAssertEqual(AppLanguage.japanese.text("Language"), "言語")
        XCTAssertEqual(AppLanguage.japanese.text("Japanese"), "日本語")
        XCTAssertEqual(AppLanguage.japanese.text("Simplified Chinese"), "簡体字中国語")
        XCTAssertEqual(AppLanguage.japanese.text("Command Palette"), "コマンドパレット")
        XCTAssertEqual(AppLanguage.japanese.text("Unknown Key Sentinel"), "Unknown Key Sentinel")
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("Japanese"), "日本語")
    }

    func testSplitCatalogsPreserveParityAndConstantKeys() {
        let zhKeys = Set(AppLanguage.zhHans.keys)
        let jaKeys = Set(AppLanguage.ja.keys)
        XCTAssertEqual(zhKeys, jaKeys)
        XCTAssertGreaterThan(zhKeys.count, 800)

        // Constant key outside literal verify-localization.py regex must exist in both tables.
        let warningKey = AppLanguage.pdfPageOnlySelectionWarningKey
        XCTAssertNotEqual(AppLanguage.simplifiedChinese.text(warningKey), warningKey)
        XCTAssertNotEqual(AppLanguage.japanese.text(warningKey), warningKey)

        // Core + Feature partition spot checks across both locales.
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("Appearance"), "外观")
        XCTAssertEqual(AppLanguage.japanese.text("Appearance"), "外観")
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("Version History"), "版本历史")
        XCTAssertEqual(AppLanguage.japanese.text("Version History"), "バージョン履歴")
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("Manual Snapshot"), "手动快照")
        XCTAssertEqual(AppLanguage.japanese.text("Manual Snapshot"), "手動スナップショット")
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("Before Restore"), "恢复前备份")
        XCTAssertEqual(AppLanguage.japanese.text("Before Restore"), "復元前")
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("Refresh"), "刷新")
        XCTAssertEqual(AppLanguage.japanese.text("Refresh"), "更新")
    }

    func testLocalizedInlineHelperAndCloudDownloadMenuTitle() {
        XCTAssertEqual(AppLanguage.english.localized(en: "Download", zh: "下载", ja: "ダウンロード"), "Download")
        XCTAssertEqual(AppLanguage.simplifiedChinese.localized(en: "Download", zh: "下载", ja: "ダウンロード"), "下载")
        XCTAssertEqual(AppLanguage.japanese.localized(en: "Download", zh: "下载", ja: "ダウンロード"), "ダウンロード")

        XCTAssertEqual(
            WorkspaceCloudDownloadActions.folderMenuTitle(for: .knownCount(3), language: .english),
            "Download Folder Locally (3)"
        )
        XCTAssertEqual(
            WorkspaceCloudDownloadActions.folderMenuTitle(for: .knownCount(3), language: .simplifiedChinese),
            "下载此文件夹到本地 (3)"
        )
        XCTAssertEqual(
            WorkspaceCloudDownloadActions.folderMenuTitle(for: .knownCount(3), language: .japanese),
            "このフォルダをローカルにダウンロード (3)"
        )
        XCTAssertNil(WorkspaceCloudDownloadActions.folderMenuTitle(for: .hidden, language: .japanese))
    }

    func testMacOSLanguageMapsToProPaywallAndStatusTranslations() {
        XCTAssertEqual(
            LeafspanProAccess.heroHeadline(language: .japanese),
            "買い切り1回で、Mac・iPad・iPhone の全 Pro 機能を開放。"
        )
        XCTAssertEqual(
            LeafspanProPurchaseStatusMessage.noPurchaseFound.localized(language: .japanese),
            AppLanguage.japanese.text(LeafspanProPurchaseStatusMessage.noPurchaseFound.rawValue)
        )
        XCTAssertEqual(
            LeafspanProPurchaseStatusMessage.purchaseFailed.localized(language: .japanese),
            AppLanguage.japanese.text(LeafspanProPurchaseStatusMessage.purchaseFailed.rawValue)
        )

        XCTAssertEqual(AppLanguage.english.studyLanguage, .english)
        XCTAssertEqual(AppLanguage.simplifiedChinese.studyLanguage, .simplifiedChinese)
        XCTAssertEqual(AppLanguage.japanese.studyLanguage, .japanese)
        XCTAssertEqual(LeafspanSlashCommand.heading1.localizedTitle(language: .japanese), "見出し 1")
        XCTAssertEqual(LeafspanMermaidTemplate.flowchart.localizedTitle(language: .japanese), "フローチャート (Flowchart)")
    }
}
