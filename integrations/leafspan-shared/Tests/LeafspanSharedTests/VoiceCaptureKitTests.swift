import Foundation
import Testing
@testable import LeafspanShared

@Suite("Voice Capture Kit")
struct VoiceCaptureKitTests {
    @Test("Normalizes CJK and English mixed transcripts and removes stray spaces before CJK punctuation")
    func normalizesMixedTranscript() {
        let raw = "  今天学习了   Swift Concurrency ， 非常有用 。  "
        let normalized = LeafspanVoiceCaptureFormatting.normalizeTranscript(raw)
        #expect(normalized == "今天学习了 Swift Concurrency， 非常有用。")
    }

    @Test("Appends transcript cleanly to existing text")
    func appendsTranscript() {
        let appended = LeafspanVoiceCaptureFormatting.appendTranscript("第二句", to: "第一句")
        #expect(appended == "第一句\n第二句")
        #expect(LeafspanVoiceCaptureFormatting.appendTranscript("首句", to: "  ") == "首句")
    }

    @Test("Formats PDF/Document dictation summary quote")
    func formatsDictationSummary() {
        let summary = LeafspanVoiceCaptureFormatting.formatDictationSummary(
            "核心结论是减少主线程阻塞。",
            sourceTitle: "Concurrency Paper",
            pageNumber: 12
        )
        #expect(summary == "> **Voice Summary** (Concurrency Paper · p.12): 核心结论是减少主线程阻塞。")
        let zhSummary = LeafspanVoiceCaptureFormatting.formatDictationSummary(
            "核心结论是减少主线程阻塞。",
            sourceTitle: "并发论文",
            pageNumber: 12,
            chinese: true
        )
        #expect(zhSummary == "> **语音总结** (并发论文 · p.12): 核心结论是减少主线程阻塞。")
        let jaSummary = LeafspanVoiceCaptureFormatting.formatDictationSummary(
            "メインスレッドのブロックを減らすことが重要です。",
            sourceTitle: "並行処理論文",
            pageNumber: 12,
            language: .japanese
        )
        #expect(jaSummary == "> **音声サマリー** (並行処理論文 · p.12): メインスレッドのブロックを減らすことが重要です。")
    }

    #if canImport(Speech) && canImport(AVFoundation) && (os(macOS) || os(iOS))
    @Test("Ignores empty speech updates so existing or in-flight transcripts are never overwritten")
    func ignoresEmptyTranscriptUpdates() {
        #expect(
            LeafspanVoiceCaptureEngine.mergedTranscriptUpdate(
                spoken: "   ",
                basePrefix: "已有内容"
            ) == nil
        )
        #expect(
            LeafspanVoiceCaptureEngine.mergedTranscriptUpdate(
                spoken: "补充一句",
                basePrefix: "已有内容"
            ) == "已有内容\n补充一句"
        )
    }

    @Test("Treats benign speech termination errors as non-fatal")
    func benignSpeechTerminationErrors() {
        let noSpeech = NSError(domain: "kAFAssistantErrorDomain", code: 1110, userInfo: nil)
        let cancelled = NSError(domain: "kAFAssistantErrorDomain", code: 216, userInfo: nil)
        let realFailure = NSError(domain: "kAFAssistantErrorDomain", code: 500, userInfo: nil)
        #expect(LeafspanVoiceCaptureEngine.isBenignSpeechTerminationError(noSpeech))
        #expect(LeafspanVoiceCaptureEngine.isBenignSpeechTerminationError(cancelled))
        #expect(!LeafspanVoiceCaptureEngine.isBenignSpeechTerminationError(realFailure))
    }

    @Test("Localizes voice capture error messages for English, Chinese, and Japanese locales")
    func localizesErrorMessages() {
        #expect(
            LeafspanVoiceCaptureEngine.localizedErrorText(
                "Speech recognition permission was denied.",
                zh: "语音识别权限已被拒绝。",
                ja: "音声認識のアクセス権限が拒否されました。",
                preferredLanguages: ["zh-Hans-CN"]
            ) == "语音识别权限已被拒绝。"
        )
        #expect(
            LeafspanVoiceCaptureEngine.localizedErrorText(
                "Speech recognition permission was denied.",
                zh: "语音识别权限已被拒绝。",
                ja: "音声認識のアクセス権限が拒否されました。",
                preferredLanguages: ["ja-JP"]
            ) == "音声認識のアクセス権限が拒否されました。"
        )
        #expect(
            LeafspanVoiceCaptureEngine.localizedErrorText(
                "Speech recognition permission was denied.",
                zh: "语音识别权限已被拒绝。",
                ja: "音声認識のアクセス権限が拒否されました。",
                preferredLanguages: ["en-US"]
            ) == "Speech recognition permission was denied."
        )
    }
    #endif
}
