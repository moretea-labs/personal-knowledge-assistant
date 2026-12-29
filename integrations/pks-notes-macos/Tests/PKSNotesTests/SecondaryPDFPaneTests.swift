import PDFKit
import XCTest
@testable import PKSNotes

final class SecondaryPDFPaneTests: XCTestCase {
    @MainActor
    func testRunLoadReportsCloudDownloadingStateAndRecoversAfterRetry() async {
        let pdfURL = URL(fileURLWithPath: "/tmp/vault/CloudPaper.pdf")
        let document = PDFDocument()
        document.insert(PDFPage(), at: 0)

        var firstRunPhases: [SecondaryPDFLoadPhase] = []
        await SecondaryPDFLoadPhase.runLoad(
            url: pdfURL,
            isCloudPlaceholder: { _ in true },
            load: { _ in .failure(.cloudUnavailable) },
            onPhase: { firstRunPhases.append($0) }
        )

        XCTAssertEqual(firstRunPhases.count, 2)
        guard case .loading(let isDownloadingFirst) = firstRunPhases[0] else {
            return XCTFail("Expected initial .loading phase")
        }
        XCTAssertTrue(isDownloadingFirst)
        guard case .failed(let failedURL, let failure) = firstRunPhases[1] else {
            return XCTFail("Expected .failed phase on cloudUnavailable")
        }
        XCTAssertEqual(failedURL, pdfURL.standardizedFileURL)
        XCTAssertEqual(failure, .cloudUnavailable)

        var retryPhases: [SecondaryPDFLoadPhase] = []
        await SecondaryPDFLoadPhase.runLoad(
            url: pdfURL,
            isCloudPlaceholder: { _ in false },
            load: { _ in .success(document) },
            onPhase: { retryPhases.append($0) }
        )

        XCTAssertEqual(retryPhases.count, 2)
        guard case .loading(let isDownloadingRetry) = retryPhases[0] else {
            return XCTFail("Expected .loading phase on retry")
        }
        XCTAssertFalse(isDownloadingRetry)
        guard case .loaded(let loadedURL, let loadedDoc) = retryPhases[1] else {
            return XCTFail("Expected .loaded phase after retry succeeds")
        }
        XCTAssertEqual(loadedURL, pdfURL.standardizedFileURL)
        XCTAssertTrue(loadedDoc === document)
    }

    func testCancelledResultAndURLMismatchDoNotExposeStaleFailureOrDocument() {
        let urlA = URL(fileURLWithPath: "/tmp/vault/A.pdf")
        let urlB = URL(fileURLWithPath: "/tmp/vault/B.pdf")
        let document = PDFDocument()
        document.insert(PDFPage(), at: 0)

        XCTAssertNil(SecondaryPDFLoadPhase.phase(for: .failure(.cancelled), url: urlA, isTaskCancelled: false))
        XCTAssertNil(SecondaryPDFLoadPhase.phase(for: .failure(.missing), url: urlA, isTaskCancelled: true))
        XCTAssertNil(SecondaryPDFLoadPhase.phase(for: .success(document), url: urlA, isTaskCancelled: true))

        let failedA = SecondaryPDFLoadPhase.failed(url: urlA.standardizedFileURL, failure: .missing)
        guard case .loading(let isDownloadingOnSwitch) = failedA.resolvedForDisplay(activeURL: urlB) else {
            return XCTFail("Expected stale failure for A.pdf to reset to .loading when B.pdf is active")
        }
        XCTAssertFalse(isDownloadingOnSwitch)

        let loadedA = SecondaryPDFLoadPhase.loaded(url: urlA.standardizedFileURL, document: document)
        guard case .loading = loadedA.resolvedForDisplay(activeURL: urlB) else {
            return XCTFail("Expected stale loaded document for A.pdf to reset to .loading when B.pdf is active")
        }
        guard case .loaded(let activeURL, let activeDoc) = loadedA.resolvedForDisplay(activeURL: urlA) else {
            return XCTFail("Expected matching loaded phase when URL matches")
        }
        XCTAssertEqual(activeURL, urlA.standardizedFileURL)
        XCTAssertTrue(activeDoc === document)
    }

    func testSecondaryPaneClearSearchAndPDFStatesSupportENZHAndJA() {
        XCTAssertEqual(AppLanguage.english.text("Clear search"), "Clear search")
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("Clear search"), "清除搜索")
        XCTAssertEqual(AppLanguage.japanese.text("Clear search"), "検索をクリア")

        XCTAssertEqual(AppLanguage.english.text("Opening PDF…"), "Opening PDF…")
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("Opening PDF…"), "正在打开 PDF…")
        XCTAssertEqual(AppLanguage.japanese.text("Opening PDF…"), "PDF を開いています…")

        XCTAssertEqual(AppLanguage.english.text("Downloading PDF…"), "Downloading PDF…")
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("Downloading PDF…"), "正在下载 PDF…")
        XCTAssertEqual(AppLanguage.japanese.text("Downloading PDF…"), "PDF をダウンロード中…")

        XCTAssertEqual(AppLanguage.english.text("Cannot preview this PDF"), "Cannot preview this PDF")
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("Cannot preview this PDF"), "无法预览此 PDF")
        XCTAssertEqual(AppLanguage.japanese.text("Cannot preview this PDF"), "この PDF をプレビューできません")

        XCTAssertEqual(
            AppLanguage.japanese.text(PDFDocumentLoadFailure.cloudUnavailable.message),
            "この PDF はまだクラウドからダウンロードされていません。接続とクラウドドライブの状態を確認して再読み込みしてください。"
        )
    }
}
