import XCTest
@testable import PKSNotes

final class LiveMarkdownLinkHoverTests: XCTestCase {
    func testSameDocumentAnchorHoverDecodesPercentEncodedCJKFragment() {
        let encoded = "#5-%E5%AF%B9%E9%BD%90%E5%AE%BD%E8%A1%A8%E6%A0%BC%E4%B8%8E%E5%B5%8C%E5%A5%97%E6%B8%85%E5%8D%95"
        let infoZH = LiveMarkdownLinkHoverController.presentation(
            url: URL(string: encoded),
            rawString: encoded,
            language: .simplifiedChinese
        )
        XCTAssertEqual(infoZH.symbol, "number")
        XCTAssertEqual(infoZH.title, "跳转到当前文档章节")
        XCTAssertEqual(infoZH.subtitle, "#5-对齐宽表格与嵌套清单")

        let infoJA = LiveMarkdownLinkHoverController.presentation(
            url: URL(string: encoded),
            rawString: encoded,
            language: .japanese
        )
        XCTAssertEqual(infoJA.symbol, "number")
        XCTAssertEqual(infoJA.title, "このドキュメント内のセクションへ移動")
        XCTAssertEqual(infoJA.subtitle, "#5-对齐宽表格与嵌套清单")

        let infoEN = LiveMarkdownLinkHoverController.presentation(
            url: URL(string: encoded),
            rawString: encoded,
            language: .english
        )
        XCTAssertEqual(infoEN.title, "Jump within this document")
        XCTAssertEqual(infoEN.subtitle, "#5-对齐宽表格与嵌套清单")
    }

    func testMailtoHoverUsesMailLabelAndDecodedRecipient() {
        let raw = "mailto:hello@moretea-lab.tech?subject=Leafspan"
        let infoZH = LiveMarkdownLinkHoverController.presentation(
            url: URL(string: raw),
            rawString: raw,
            language: .simplifiedChinese
        )
        XCTAssertEqual(infoZH.symbol, "envelope")
        XCTAssertEqual(infoZH.title, "在邮件中打开")
        XCTAssertEqual(infoZH.subtitle, "hello@moretea-lab.tech")

        let infoJA = LiveMarkdownLinkHoverController.presentation(
            url: URL(string: raw),
            rawString: raw,
            language: .japanese
        )
        XCTAssertEqual(infoJA.symbol, "envelope")
        XCTAssertEqual(infoJA.title, "メールで開く")
        XCTAssertEqual(infoJA.subtitle, "hello@moretea-lab.tech")

        let infoEN = LiveMarkdownLinkHoverController.presentation(
            url: URL(string: raw),
            rawString: raw,
            language: .english
        )
        XCTAssertEqual(infoEN.symbol, "envelope")
        XCTAssertEqual(infoEN.title, "Open in Mail")
        XCTAssertEqual(infoEN.subtitle, "hello@moretea-lab.tech")
    }

    func testInternalRelativeFileAndExternalWebHoverLocalizeAcrossAllLanguages() {
        let raw = "01-%E6%AC%A2%E8%BF%8E.md#2-%E6%A0%B8%E5%BF%83"
        let infoZH = LiveMarkdownLinkHoverController.presentation(
            url: URL(string: raw),
            rawString: raw,
            language: .simplifiedChinese
        )
        XCTAssertEqual(infoZH.symbol, "doc.text")
        XCTAssertEqual(infoZH.title, "在 Leafspan 中打开")
        XCTAssertEqual(infoZH.subtitle, "01-欢迎.md#2-核心")

        let infoJA = LiveMarkdownLinkHoverController.presentation(
            url: URL(string: raw),
            rawString: raw,
            language: .japanese
        )
        XCTAssertEqual(infoJA.symbol, "doc.text")
        XCTAssertEqual(infoJA.title, "Leafspan で開く")
        XCTAssertEqual(infoJA.subtitle, "01-欢迎.md#2-核心")

        let webRaw = "https://example.com/docs"
        let webJA = LiveMarkdownLinkHoverController.presentation(
            url: URL(string: webRaw),
            rawString: webRaw,
            language: .japanese
        )
        XCTAssertEqual(webJA.symbol, "arrow.up.right")
        XCTAssertEqual(webJA.title, "ブラウザで開く")
        XCTAssertEqual(webJA.subtitle, "example.com")
    }
}
