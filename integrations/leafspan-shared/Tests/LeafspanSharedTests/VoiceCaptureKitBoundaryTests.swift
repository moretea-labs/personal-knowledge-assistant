import Foundation
import Testing
@testable import LeafspanShared

@Suite("Voice Capture Kit Boundary Tests")
struct VoiceCaptureKitBoundaryTests {
    @Test("Destination enum preserves all cases, raw values, and Codable round-trip")
    func destinationCodableAndCases() throws {
        let all = LeafspanVoiceCaptureDestination.allCases
        #expect(all == [.shortNote, .cursorInsert, .documentSummary])
        let encoded = try JSONEncoder().encode(all)
        let decoded = try JSONDecoder().decode([LeafspanVoiceCaptureDestination].self, from: encoded)
        #expect(decoded == all)
        #expect(LeafspanVoiceCaptureDestination(rawValue: "shortNote") == .shortNote)
        #expect(LeafspanVoiceCaptureDestination(rawValue: "cursorInsert") == .cursorInsert)
        #expect(LeafspanVoiceCaptureDestination(rawValue: "documentSummary") == .documentSummary)
        #expect(LeafspanVoiceCaptureDestination(rawValue: "unknown") == nil)
    }

    @Test("Normalizes empty, whitespace-only, multiline, and all CJK trailing punctuation marks")
    func normalizeTranscriptBoundaries() {
        #expect(LeafspanVoiceCaptureFormatting.normalizeTranscript("") == "")
        #expect(LeafspanVoiceCaptureFormatting.normalizeTranscript("   \t\n\r  ") == "")

        let punctuationSamples: [(String, String)] = [
            ("测试 ，继续", "测试，继续"),
            ("测试 。继续", "测试。继续"),
            ("测试 ！继续", "测试！继续"),
            ("测试 ？继续", "测试？继续"),
            ("测试 ；继续", "测试；继续"),
            ("测试 ：继续", "测试：继续"),
            ("测试 、继续", "测试、继续"),
            ("（内容 ）结束", "（内容）结束"),
            ("《书名 》结束", "《书名》结束"),
            ("「引用 」结束", "「引用」结束"),
        ]
        for (raw, expected) in punctuationSamples {
            #expect(LeafspanVoiceCaptureFormatting.normalizeTranscript(raw) == expected)
        }

        // Multiple spaces, tabs, and newlines before CJK punctuation collapse cleanly.
        let messy = "  第一句 \t\n  ，   第二句   \n 。  "
        #expect(LeafspanVoiceCaptureFormatting.normalizeTranscript(messy) == "第一句， 第二句。")

        // ASCII punctuation keeps its spacing semantics (only whitespace runs collapse).
        #expect(LeafspanVoiceCaptureFormatting.normalizeTranscript("hello   ,   world") == "hello , world")
        #expect(LeafspanVoiceCaptureFormatting.normalizeTranscript("   ，开头") == "，开头")
    }

    @Test("Appends transcript safely across empty, whitespace, and multiline inputs")
    func appendTranscriptBoundaries() {
        #expect(LeafspanVoiceCaptureFormatting.appendTranscript("", to: "") == "")
        #expect(LeafspanVoiceCaptureFormatting.appendTranscript("  \n\t ", to: "  已有文本  ") == "已有文本")
        #expect(LeafspanVoiceCaptureFormatting.appendTranscript("  新内容  ，测试 ", to: "   ") == "新内容，测试")
        #expect(
            LeafspanVoiceCaptureFormatting.appendTranscript("  第三行 。 ", to: "  第一行\n第二行  ")
                == "第一行\n第二行\n第三行。"
        )
    }

    @Test("Formats dictation summary across empty text, whitespace title, and non-positive page bounds")
    func formatDictationSummaryBoundaries() {
        #expect(
            LeafspanVoiceCaptureFormatting.formatDictationSummary(
                "   \n\t  ",
                sourceTitle: "Paper",
                pageNumber: 5,
                chinese: true
            ) == ""
        )

        #expect(
            LeafspanVoiceCaptureFormatting.formatDictationSummary("Key point")
                == "> **Voice Summary**: Key point"
        )
        #expect(
            LeafspanVoiceCaptureFormatting.formatDictationSummary("关键结论", chinese: true)
                == "> **语音总结**: 关键结论"
        )

        // Whitespace-only title and non-positive page numbers are omitted.
        #expect(
            LeafspanVoiceCaptureFormatting.formatDictationSummary(
                "Key point",
                sourceTitle: "   ",
                pageNumber: 0
            ) == "> **Voice Summary**: Key point"
        )
        #expect(
            LeafspanVoiceCaptureFormatting.formatDictationSummary(
                "Key point",
                sourceTitle: nil,
                pageNumber: -12
            ) == "> **Voice Summary**: Key point"
        )

        // Title only.
        #expect(
            LeafspanVoiceCaptureFormatting.formatDictationSummary(
                "Summary text",
                sourceTitle: "  Design Doc  ",
                pageNumber: nil
            ) == "> **Voice Summary** (Design Doc): Summary text"
        )

        // Page number only.
        #expect(
            LeafspanVoiceCaptureFormatting.formatDictationSummary(
                "要点",
                sourceTitle: "  ",
                pageNumber: 3,
                chinese: true
            ) == "> **语音总结** (p.3): 要点"
        )

        // Both title and positive page number.
        #expect(
            LeafspanVoiceCaptureFormatting.formatDictationSummary(
                "要点 。",
                sourceTitle: " 架构笔记 ",
                pageNumber: 7,
                chinese: true
            ) == "> **语音总结** (架构笔记 · p.7): 要点。"
        )
    }

    #if canImport(Speech) && canImport(AVFoundation) && (os(macOS) || os(iOS))
    @Test("Merged transcript update normalizes spoken text and trims base prefix")
    func mergedTranscriptUpdateBoundaries() {
        #expect(LeafspanVoiceCaptureEngine.mergedTranscriptUpdate(spoken: "", basePrefix: "abc") == nil)
        #expect(LeafspanVoiceCaptureEngine.mergedTranscriptUpdate(spoken: " \t\n ", basePrefix: "abc") == nil)
        #expect(LeafspanVoiceCaptureEngine.mergedTranscriptUpdate(spoken: "你好 ，世界", basePrefix: "  ") == "你好，世界")
        #expect(
            LeafspanVoiceCaptureEngine.mergedTranscriptUpdate(spoken: "  第二句 。", basePrefix: "  第一句  ")
                == "第一句\n第二句。"
        )
    }

    @Test("Classifies benign vs fatal speech termination errors strictly by domain and code")
    func speechTerminationErrorClassification() {
        #expect(LeafspanVoiceCaptureEngine.isBenignSpeechTerminationError(
            NSError(domain: "kAFAssistantErrorDomain", code: 203, userInfo: nil)
        ))
        #expect(LeafspanVoiceCaptureEngine.isBenignSpeechTerminationError(
            NSError(domain: "kAFAssistantErrorDomain", code: 216, userInfo: nil)
        ))
        #expect(LeafspanVoiceCaptureEngine.isBenignSpeechTerminationError(
            NSError(domain: "kAFAssistantErrorDomain", code: 1110, userInfo: nil)
        ))
        #expect(LeafspanVoiceCaptureEngine.isBenignSpeechTerminationError(
            NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError, userInfo: nil)
        ))

        // Non-benign codes in recognized domains must remain fatal.
        #expect(!LeafspanVoiceCaptureEngine.isBenignSpeechTerminationError(
            NSError(domain: "kAFAssistantErrorDomain", code: 200, userInfo: nil)
        ))
        #expect(!LeafspanVoiceCaptureEngine.isBenignSpeechTerminationError(
            NSError(domain: "kAFAssistantErrorDomain", code: 1111, userInfo: nil)
        ))
        #expect(!LeafspanVoiceCaptureEngine.isBenignSpeechTerminationError(
            NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoSuchFileError, userInfo: nil)
        ))

        // Matching numeric codes from unrelated domains must not be silenced.
        #expect(!LeafspanVoiceCaptureEngine.isBenignSpeechTerminationError(
            NSError(domain: "com.example.other", code: 203, userInfo: nil)
        ))
        #expect(!LeafspanVoiceCaptureEngine.isBenignSpeechTerminationError(
            NSError(domain: "com.example.other", code: NSUserCancelledError, userInfo: nil)
        ))
    }

    @Test("Localized error text matches English, Chinese, and Japanese prefixes case-insensitively")
    func localizedErrorTextBoundaries() {
        #expect(
            LeafspanVoiceCaptureEngine.localizedErrorText("en", zh: "中文", ja: "日本語", preferredLanguages: ["zh-Hant-TW"]) == "中文"
        )
        #expect(
            LeafspanVoiceCaptureEngine.localizedErrorText("en", zh: "中文", ja: "日本語", preferredLanguages: ["ZH-CN"]) == "中文"
        )
        #expect(
            LeafspanVoiceCaptureEngine.localizedErrorText("en", zh: "中文", ja: "日本語", preferredLanguages: ["ja-JP", "zh-Hans"]) == "日本語"
        )
        #expect(
            LeafspanVoiceCaptureEngine.localizedErrorText("en", zh: "中文", ja: "日本語", preferredLanguages: ["JA"]) == "日本語"
        )
        #expect(
            LeafspanVoiceCaptureEngine.localizedErrorText("en", zh: "中文", ja: "日本語", preferredLanguages: ["fr-FR", "ja-JP"]) == "日本語"
        )
        #expect(
            LeafspanVoiceCaptureEngine.localizedErrorText("en", zh: "中文", ja: "日本語", preferredLanguages: []) == "en"
        )
    }

    @MainActor
    @Test("Idle engine handles stop, pause, resume, and finish gracefully as safe no-ops")
    func idleEngineLifecycleNoOps() async {
        let engine = LeafspanVoiceCaptureEngine()
        #expect(engine.state == .idle)
        #expect(engine.liveTranscript == "")
        #expect(engine.audioLevel == 0)
        #expect(!engine.isRecording)
        #expect(!engine.isPaused)
        #expect(!engine.isListeningOrPaused)

        engine.pauseRecording()
        #expect(engine.state == .idle)

        engine.resumeRecording()
        #expect(engine.state == .idle)

        engine.stopRecording()
        #expect(engine.state == .idle)

        await engine.finishRecording(gracePeriodMs: 0)
        #expect(engine.state == .idle)
        #expect(engine.audioLevel == 0)
    }
    #endif
}
