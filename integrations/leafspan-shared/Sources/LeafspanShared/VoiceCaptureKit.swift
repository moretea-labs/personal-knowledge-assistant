import Foundation

#if canImport(AVFoundation)
import AVFoundation
#endif
#if canImport(Speech)
import Speech
#endif

public enum LeafspanVoiceCaptureDestination: String, Codable, CaseIterable, Sendable {
    case shortNote
    case cursorInsert
    case documentSummary
}

/// Pure text formatting & CJK/English mixed-language normalization for voice transcripts.
public enum LeafspanVoiceCaptureFormatting {
    private static let cjkTrailingPunctuation: Set<Character> = ["，", "。", "！", "？", "；", "：", "、", "）", "》", "」"]

    public static func normalizeTranscript(_ raw: String) -> String {
        let collapsed = raw
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !collapsed.isEmpty else { return "" }

        // Remove accidental space before CJK punctuation (e.g. "测试 ，" -> "测试，")
        var result = ""
        result.reserveCapacity(collapsed.count)
        let chars = Array(collapsed)
        for i in chars.indices {
            let ch = chars[i]
            if ch == " ", i + 1 < chars.count, cjkTrailingPunctuation.contains(chars[i + 1]) {
                continue
            }
            result.append(ch)
        }
        return result
    }

    public static func appendTranscript(_ spoken: String, to existing: String) -> String {
        let cleanSpoken = normalizeTranscript(spoken)
        let cleanExisting = existing.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSpoken.isEmpty else { return cleanExisting }
        guard !cleanExisting.isEmpty else { return cleanSpoken }
        return cleanExisting + "\n" + cleanSpoken
    }

    public static func formatDictationSummary(
        _ spoken: String,
        sourceTitle: String? = nil,
        pageNumber: Int? = nil,
        language: LeafspanStudyLanguage
    ) -> String {
        let clean = normalizeTranscript(spoken)
        guard !clean.isEmpty else { return "" }
        let label: String
        switch language {
        case .simplifiedChinese:
            label = "语音总结"
        case .japanese:
            label = "音声サマリー"
        case .english:
            label = "Voice Summary"
        }
        var metaParts: [String] = []
        if let sourceTitle, !sourceTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            metaParts.append(sourceTitle.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if let pageNumber, pageNumber > 0 {
            metaParts.append("p.\(pageNumber)")
        }
        if metaParts.isEmpty {
            return "> **\(label)**: \(clean)"
        }
        return "> **\(label)** (\(metaParts.joined(separator: " · "))): \(clean)"
    }

    public static func formatDictationSummary(
        _ spoken: String,
        sourceTitle: String? = nil,
        pageNumber: Int? = nil,
        chinese: Bool = false
    ) -> String {
        formatDictationSummary(
            spoken,
            sourceTitle: sourceTitle,
            pageNumber: pageNumber,
            language: chinese ? .simplifiedChinese : .english
        )
    }
}

#if canImport(Speech) && canImport(AVFoundation) && (os(macOS) || os(iOS))
/// Shared offline-first voice transcription engine across macOS, iPadOS, and iPhone.
/// Prefers on-device `SFSpeechRecognizer` with automatic punctuation and CJK/English support.
@MainActor
public final class LeafspanVoiceCaptureEngine: ObservableObject {
    public enum CaptureState: Equatable {
        case idle
        case requestingPermission
        case recording
        case paused
        case error(String)
    }

    @Published public private(set) var state: CaptureState = .idle
    @Published public private(set) var liveTranscript: String = ""
    @Published public private(set) var audioLevel: CGFloat = 0

    public var isRecording: Bool { state == .recording }
    public var isPaused: Bool { state == .paused }
    public var isListeningOrPaused: Bool { state == .recording || state == .paused }

    private var audioEngine: AVAudioEngine?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var recognizer: SFSpeechRecognizer?
    private var baseTranscriptPrefix: String = ""
    private var latestCombinedTranscript: String = ""
    private var activeTranscriptHandler: ((String) -> Void)?
    private var sessionToken: UInt64 = 0
    private var isFinalResultReceived: Bool = false
    private var isFinishingGracefully: Bool = false
    #if os(iOS)
    private var isAudioSessionActive: Bool = false
    private nonisolated static let audioSessionQueue = DispatchQueue(label: "com.leafspan.voiceCapture.audioSession", qos: .utility)
    private nonisolated static let audioSessionStateLock = NSLock()
    private nonisolated(unsafe) static var audioSessionGeneration: UInt64 = 0
    #endif

    public init() {}

    public func toggleRecording(
        existingText: String,
        onTranscriptUpdate: @escaping (String) -> Void
    ) {
        if isRecording || state == .requestingPermission {
            stopRecording()
        } else {
            Task {
                await startRecording(existingText: existingText, onTranscriptUpdate: onTranscriptUpdate)
            }
        }
    }

    public func pauseRecording() {
        guard isRecording || state == .requestingPermission else { return }
        sessionToken &+= 1
        audioEngine?.stop()
        audioEngine?.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        audioEngine = nil
        recognitionRequest = nil
        recognitionTask = nil
        audioLevel = 0
        if !latestCombinedTranscript.isEmpty {
            baseTranscriptPrefix = latestCombinedTranscript
        }
        state = .paused
        #if os(iOS)
        deactivateAudioSessionIfNeeded()
        #endif
    }

    public func resumeRecording(
        currentText: String? = nil,
        onTranscriptUpdate: ((String) -> Void)? = nil
    ) {
        guard let handler = onTranscriptUpdate ?? activeTranscriptHandler else { return }
        let seedText = currentText ?? baseTranscriptPrefix
        Task {
            await startRecording(existingText: seedText, onTranscriptUpdate: handler)
        }
    }

    public func togglePause(
        currentText: String,
        onTranscriptUpdate: @escaping (String) -> Void
    ) {
        if isRecording || state == .requestingPermission {
            pauseRecording()
        } else {
            Task {
                await startRecording(existingText: currentText, onTranscriptUpdate: onTranscriptUpdate)
            }
        }
    }

    public func startRecording(
        existingText: String,
        onTranscriptUpdate: @escaping (String) -> Void
    ) async {
        guard !isRecording, state != .requestingPermission else { return }
        sessionToken &+= 1
        let activeToken = sessionToken
        isFinalResultReceived = false
        isFinishingGracefully = false
        state = .requestingPermission
        activeTranscriptHandler = onTranscriptUpdate
        baseTranscriptPrefix = existingText.trimmingCharacters(in: .whitespacesAndNewlines)
        latestCombinedTranscript = baseTranscriptPrefix

        let speechStatus = await requestSpeechAuthorization()
        guard sessionToken == activeToken else { return }
        guard speechStatus == .authorized else {
            state = .error(permissionDeniedMessage(for: speechStatus))
            return
        }

        let micGranted = await requestMicrophonePermission()
        guard sessionToken == activeToken else { return }
        guard micGranted else {
            state = .error(
                Self.localizedErrorText(
                    "Microphone access is required for voice capture.",
                    zh: "需要麦克风权限才能进行语音闪记。",
                    ja: "音声キャプチャにはマイクへのアクセス権限が必要です。"
                )
            )
            return
        }

        beginAudioSessionAndRecognition(activeToken: activeToken, onTranscriptUpdate: onTranscriptUpdate)
    }

    /// Gracefully ends audio capture and waits briefly for the recognizer's final flush
    /// before tearing down, preventing trailing words from being truncated on Hold-to-Talk release.
    public func finishRecording(gracePeriodMs: UInt64 = 320) async {
        guard isRecording else {
            stopRecording()
            return
        }
        let activeToken = sessionToken
        isFinishingGracefully = true
        audioEngine?.stop()
        audioEngine?.inputNode.removeTap(onBus: 0)
        audioEngine = nil
        audioLevel = 0
        recognitionRequest?.endAudio()

        let stepNs: UInt64 = 40_000_000
        let deadlineNs = gracePeriodMs * 1_000_000
        var elapsedNs: UInt64 = 0
        while elapsedNs < deadlineNs && !isFinalResultReceived && sessionToken == activeToken {
            try? await Task.sleep(nanoseconds: stepNs)
            elapsedNs += stepNs
        }
        if sessionToken == activeToken {
            stopRecording()
        }
    }

    public func stopRecording() {
        sessionToken &+= 1
        isFinishingGracefully = false
        audioEngine?.stop()
        audioEngine?.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        audioEngine = nil
        recognitionRequest = nil
        recognitionTask = nil
        audioLevel = 0
        switch state {
        case .recording, .paused, .requestingPermission:
            state = .idle
        case .idle, .error:
            break
        }
        #if os(iOS)
        deactivateAudioSessionIfNeeded()
        #endif
    }

    #if os(iOS)
    private func deactivateAudioSessionIfNeeded() {
        guard isAudioSessionActive else { return }
        isAudioSessionActive = false
        let generation: UInt64 = {
            Self.audioSessionStateLock.lock()
            defer { Self.audioSessionStateLock.unlock() }
            Self.audioSessionGeneration &+= 1
            return Self.audioSessionGeneration
        }()
        Self.audioSessionQueue.async {
            Self.audioSessionStateLock.lock()
            let isCurrent = Self.audioSessionGeneration == generation
            Self.audioSessionStateLock.unlock()
            guard isCurrent else { return }
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
    #endif

    private func beginAudioSessionAndRecognition(
        activeToken: UInt64,
        onTranscriptUpdate: @escaping (String) -> Void
    ) {
        guard sessionToken == activeToken else { return }
        guard let speechRecognizer = resolveAvailableRecognizer() else {
            state = .error(
                Self.localizedErrorText(
                    "Speech recognition is currently unavailable.",
                    zh: "当前语音识别服务不可用。",
                    ja: "現在、音声認識サービスを利用できません。"
                )
            )
            return
        }
        recognizer = speechRecognizer

        do {
            #if os(iOS)
            Self.audioSessionStateLock.lock()
            Self.audioSessionGeneration &+= 1
            Self.audioSessionStateLock.unlock()
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            isAudioSessionActive = true
            #endif

            let engine = AVAudioEngine()
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            request.addsPunctuation = true
            if speechRecognizer.supportsOnDeviceRecognition {
                request.requiresOnDeviceRecognition = true
            }

            let inputNode = engine.inputNode
            let recordingFormat = inputNode.outputFormat(forBus: 0)
            guard recordingFormat.sampleRate > 0, recordingFormat.channelCount > 0 else {
                state = .error(
                    Self.localizedErrorText(
                        "No valid microphone input format is available.",
                        zh: "当前没有可用的麦克风输入格式。",
                        ja: "利用可能なマイク入力フォーマットが見つかりません。"
                    )
                )
                stopRecording()
                return
            }
            inputNode.removeTap(onBus: 0)
            let levelThrottle = AudioLevelThrottle(minInterval: 0.06)
            Self.installAudioTap(
                on: inputNode,
                format: recordingFormat,
                request: request,
                levelThrottle: levelThrottle
            ) { [weak self] level in
                Task { @MainActor [weak self] in
                    guard let self, self.sessionToken == activeToken, self.isRecording else { return }
                    self.audioLevel = level
                }
            }

            engine.prepare()
            try engine.start()

            audioEngine = engine
            recognitionRequest = request
            state = .recording

            recognitionTask = Self.startRecognitionTask(
                recognizer: speechRecognizer,
                request: request
            ) { [weak self] spoken, isFinal, error in
                Task { @MainActor [weak self] in
                    guard let self, self.sessionToken == activeToken else { return }
                    if let spoken {
                        if let combined = Self.mergedTranscriptUpdate(
                            spoken: spoken,
                            basePrefix: self.baseTranscriptPrefix
                        ) {
                            self.liveTranscript = spoken
                            self.latestCombinedTranscript = combined
                            self.activeTranscriptHandler?(combined)
                        }
                        if isFinal {
                            self.isFinalResultReceived = true
                            self.stopRecording()
                        }
                    } else if let error {
                        if self.isRecording {
                            if self.isFinishingGracefully || Self.isBenignSpeechTerminationError(error) {
                                self.stopRecording()
                            } else {
                                self.state = .error(error.localizedDescription)
                                self.stopRecording()
                            }
                        }
                    }
                }
            }
        } catch {
            state = .error(error.localizedDescription)
            stopRecording()
        }
    }

    private func resolveAvailableRecognizer() -> SFSpeechRecognizer? {
        let candidates: [SFSpeechRecognizer?] = [
            SFSpeechRecognizer(locale: preferredSpeechLocale()),
            SFSpeechRecognizer(locale: Locale.current),
            SFSpeechRecognizer()
        ]
        return candidates.compactMap { $0 }.first { $0.isAvailable }
    }

    nonisolated static func mergedTranscriptUpdate(
        spoken: String,
        basePrefix: String
    ) -> String? {
        let cleanSpoken = LeafspanVoiceCaptureFormatting.normalizeTranscript(spoken)
        guard !cleanSpoken.isEmpty else { return nil }
        return LeafspanVoiceCaptureFormatting.appendTranscript(cleanSpoken, to: basePrefix)
    }

    nonisolated static func isBenignSpeechTerminationError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == "kAFAssistantErrorDomain" && [203, 216, 1110].contains(nsError.code) {
            return true
        }
        if nsError.domain == NSCocoaErrorDomain && nsError.code == NSUserCancelledError {
            return true
        }
        return false
    }

    private func preferredSpeechLocale() -> Locale {
        if let preferred = Locale.preferredLanguages.first {
            return Locale(identifier: preferred)
        }
        return Locale.current
    }

    private nonisolated static func installAudioTap(
        on inputNode: AVAudioInputNode,
        format: AVAudioFormat,
        request: SFSpeechAudioBufferRecognitionRequest,
        levelThrottle: AudioLevelThrottle,
        onLevel: @escaping @Sendable (CGFloat) -> Void
    ) {
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
            guard levelThrottle.shouldEmit() else { return }
            let level = computeNormalizedLevel(from: buffer)
            onLevel(level)
        }
    }

    private nonisolated static func startRecognitionTask(
        recognizer: SFSpeechRecognizer,
        request: SFSpeechAudioBufferRecognitionRequest,
        onEvent: @escaping @Sendable (String?, Bool, Error?) -> Void
    ) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { result, error in
            if let result {
                let spoken = LeafspanVoiceCaptureFormatting.normalizeTranscript(
                    result.bestTranscription.formattedString
                )
                onEvent(spoken, result.isFinal, nil)
            } else {
                onEvent(nil, false, error)
            }
        }
    }

    private nonisolated func requestSpeechAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
    }

    private nonisolated func requestMicrophonePermission() async -> Bool {
        #if os(iOS)
        return await AVAudioApplication.requestRecordPermission()
        #elseif os(macOS)
        return await AVCaptureDevice.requestAccess(for: .audio)
        #endif
    }

    nonisolated static func localizedErrorText(
        _ en: String,
        zh: String,
        ja: String,
        preferredLanguages: [String] = Locale.preferredLanguages
    ) -> String {
        switch LeafspanStudyLanguage.resolve(preferredLanguages: preferredLanguages) {
        case .simplifiedChinese: return zh
        case .japanese: return ja
        case .english: return en
        }
    }

    private func permissionDeniedMessage(for status: SFSpeechRecognizerAuthorizationStatus) -> String {
        switch status {
        case .denied:
            return Self.localizedErrorText(
                "Speech recognition permission was denied.",
                zh: "语音识别权限已被拒绝。",
                ja: "音声認識のアクセス権限が拒否されました。"
            )
        case .restricted:
            return Self.localizedErrorText(
                "Speech recognition is restricted on this device.",
                zh: "此设备上的语音识别功能受限。",
                ja: "このデバイスでは音声認識が制限されています。"
            )
        case .notDetermined:
            return Self.localizedErrorText(
                "Speech recognition permission has not been granted yet.",
                zh: "尚未授予语音识别权限。",
                ja: "音声認識のアクセス権限がまだ許可されていません。"
            )
        case .authorized:
            return ""
        @unknown default:
            return Self.localizedErrorText(
                "Speech recognition is unavailable.",
                zh: "语音识别不可用。",
                ja: "音声認識を利用できません。"
            )
        }
    }

    private nonisolated static func computeNormalizedLevel(from buffer: AVAudioPCMBuffer) -> CGFloat {
        guard let channelData = buffer.floatChannelData?[0] else { return 0 }
        let frameLength = Int(buffer.frameLength)
        guard frameLength > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<frameLength {
            let sample = channelData[i]
            sum += sample * sample
        }
        let rms = sqrt(sum / Float(frameLength))
        return CGFloat(min(max(rms * 8.5, 0), 1))
    }

    private final class AudioLevelThrottle: @unchecked Sendable {
        private let lock = NSLock()
        private let minInterval: CFAbsoluteTime
        private var lastEmit: CFAbsoluteTime = 0

        init(minInterval: CFAbsoluteTime) {
            self.minInterval = minInterval
        }

        func shouldEmit() -> Bool {
            let now = CFAbsoluteTimeGetCurrent()
            lock.lock()
            defer { lock.unlock() }
            guard now - lastEmit >= minInterval else { return false }
            lastEmit = now
            return true
        }
    }
}
#endif
