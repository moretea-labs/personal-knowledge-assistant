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

    @Test("Formats timestamped daily note entry")
    func formatsDailyNoteEntry() {
        var comps = DateComponents()
        comps.year = 2026
        comps.month = 12
        comps.day = 15
        comps.hour = 9
        comps.minute = 5
        let cal = Calendar(identifier: .gregorian)
        let date = cal.date(from: comps)!
        let entry = LeafspanVoiceCaptureFormatting.formatDailyNoteEntry("记录一个灵感", timestamp: date, calendar: cal)
        #expect(entry == "- 09:05 记录一个灵感")
    }

    @Test("Formats PDF/Document dictation summary quote")
    func formatsDictationSummary() {
        let summary = LeafspanVoiceCaptureFormatting.formatDictationSummary(
            "核心结论是减少主线程阻塞。",
            sourceTitle: "Concurrency Paper",
            pageNumber: 12
        )
        #expect(summary == "> **Voice Summary** (Concurrency Paper · p.12): 核心结论是减少主线程阻塞。")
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

    @Test("Localizes voice capture error messages for Chinese and English locales")
    func localizesErrorMessages() {
        #expect(
            LeafspanVoiceCaptureEngine.localizedErrorText(
                "Speech recognition permission was denied.",
                zh: "语音识别权限已被拒绝。",
                preferredLanguages: ["zh-Hans-CN"]
            ) == "语音识别权限已被拒绝。"
        )
        #expect(
            LeafspanVoiceCaptureEngine.localizedErrorText(
                "Speech recognition permission was denied.",
                zh: "语音识别权限已被拒绝。",
                preferredLanguages: ["en-US"]
            ) == "Speech recognition permission was denied."
        )
    }
    #endif
}
