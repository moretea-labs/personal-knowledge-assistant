import XCTest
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
}
