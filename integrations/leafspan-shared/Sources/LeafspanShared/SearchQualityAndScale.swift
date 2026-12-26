import Darwin
import Foundation
import NaturalLanguage
#if canImport(PDFKit)
import PDFKit
#endif
#if canImport(Vision)
import Vision
#endif
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// MARK: - DL-14: Independent PDF Content Indexing & OCR Scope

public struct LeafspanPDFContentScopePolicy: Sendable, Equatable {
    public var enabled: Bool
    public var indexNativeText: Bool
    public var ocrEnabled: Bool
    public var maxFileSizeBytes: Int
    public var maxPagesPerDocument: Int
    public var maxExtractedTextBytes: Int
    public var ocrMaxPagesPerDocument: Int
    public var ocrMinimumNativeCharsPerPage: Int
    public var ocrRecognitionLanguages: [String]

    public init(
        enabled: Bool = false,
        indexNativeText: Bool = true,
        ocrEnabled: Bool = false,
        maxFileSizeBytes: Int = 32 * 1024 * 1024,
        maxPagesPerDocument: Int = 200,
        maxExtractedTextBytes: Int = 2 * 1024 * 1024,
        ocrMaxPagesPerDocument: Int = 25,
        ocrMinimumNativeCharsPerPage: Int = 20,
        ocrRecognitionLanguages: [String] = ["zh-Hans", "zh-Hant", "en-US"]
    ) {
        self.enabled = enabled
        self.indexNativeText = indexNativeText
        self.ocrEnabled = ocrEnabled
        self.maxFileSizeBytes = max(1, maxFileSizeBytes)
        self.maxPagesPerDocument = max(1, maxPagesPerDocument)
        self.maxExtractedTextBytes = max(1, maxExtractedTextBytes)
        self.ocrMaxPagesPerDocument = max(0, ocrMaxPagesPerDocument)
        self.ocrMinimumNativeCharsPerPage = max(0, ocrMinimumNativeCharsPerPage)
        self.ocrRecognitionLanguages = ocrRecognitionLanguages
    }

    public static let disabled = LeafspanPDFContentScopePolicy(enabled: false)
    public static let nativeOnly = LeafspanPDFContentScopePolicy(enabled: true, indexNativeText: true, ocrEnabled: false)
    public static let nativeAndOCR = LeafspanPDFContentScopePolicy(enabled: true, indexNativeText: true, ocrEnabled: true)
}

public enum LeafspanPDFIndexStatus: String, Sendable, Equatable {
    case disabledMetadataOnly = "metadata_only"
    case indexedNative = "indexed_pdf_native"
    case indexedOCR = "indexed_pdf_ocr"
    case noExtractableTextMetadataOnly = "pdf_no_extractable_text"
    case skippedDataless = "deferred"
    case skippedOversize = "pdf_oversize_metadata_only"
    case skippedUnsafePath = "pdf_unsafe_path"
}

public struct LeafspanPDFContentExtractionResult: Sendable, Equatable {
    public let text: String?
    public let pageCount: Int
    public let nativePagesExtracted: Int
    public let ocrPagesProcessed: Int
    public let truncated: Bool
    public let indexStatus: LeafspanPDFIndexStatus

    public init(
        text: String?,
        pageCount: Int,
        nativePagesExtracted: Int,
        ocrPagesProcessed: Int,
        truncated: Bool,
        indexStatus: LeafspanPDFIndexStatus
    ) {
        self.text = text
        self.pageCount = pageCount
        self.nativePagesExtracted = nativePagesExtracted
        self.ocrPagesProcessed = ocrPagesProcessed
        self.truncated = truncated
        self.indexStatus = indexStatus
    }
}

public enum LeafspanPDFContentExtractor {
    public typealias NativePageProvider = @Sendable (URL, Int) -> (pageCount: Int, pageTexts: [String])?
    public typealias OCRPageHandler = @Sendable (URL, Int, [String]) -> String?

    public static func extract(
        from url: URL,
        workspaceRoot: URL? = nil,
        policy: LeafspanPDFContentScopePolicy,
        fileSizeBytes: Int? = nil,
        isDataless: Bool = false,
        nativePageProvider: NativePageProvider? = nil,
        ocrPageHandler: OCRPageHandler? = nil
    ) -> LeafspanPDFContentExtractionResult {
        let canonicalURL: URL
        switch validateLocalPDF(
            url,
            workspaceRoot: workspaceRoot,
            policy: policy,
            fileSizeBytes: fileSizeBytes,
            isDataless: isDataless
        ) {
        case .valid(let validated):
            canonicalURL = validated
        case .failure(let failure):
            return failure
        }

        #if canImport(PDFKit)
        var cachedPDFDocument: PDFDocument?
        let nativeData: (pageCount: Int, pageTexts: [String])?
        if let nativePageProvider {
            nativeData = nativePageProvider(canonicalURL, policy.maxPagesPerDocument)
        } else if let loaded = defaultNativeDocumentAndPages(url: canonicalURL, maxPages: policy.maxPagesPerDocument) {
            cachedPDFDocument = loaded.document
            nativeData = (loaded.pageCount, loaded.pageTexts)
        } else {
            nativeData = nil
        }
        #else
        let nativeData = nativePageProvider?(canonicalURL, policy.maxPagesPerDocument)
        #endif
        guard let nativeData else {
            return emptyResult(status: .noExtractableTextMetadataOnly)
        }

        let pageLimit = min(nativeData.pageCount, policy.maxPagesPerDocument)
        var sections: [String] = []
        var totalUTF8Bytes = 0
        var nativePagesExtracted = 0
        var ocrPagesProcessed = 0
        var truncated = nativeData.pageCount > policy.maxPagesPerDocument

        for pageIndex in 0..<pageLimit {
            let rawNative = pageIndex < nativeData.pageTexts.count ? nativeData.pageTexts[pageIndex] : ""
            #if canImport(PDFKit)
            let (pageText, usedOCR) = extractPageText(
                url: canonicalURL,
                pageIndex: pageIndex,
                rawNative: rawNative,
                policy: policy,
                ocrPagesProcessed: &ocrPagesProcessed,
                ocrPageHandler: ocrPageHandler,
                cachedDocument: &cachedPDFDocument
            )
            #else
            let (pageText, usedOCR) = extractPageText(
                url: canonicalURL,
                pageIndex: pageIndex,
                rawNative: rawNative,
                policy: policy,
                ocrPagesProcessed: &ocrPagesProcessed,
                ocrPageHandler: ocrPageHandler
            )
            #endif
            guard !pageText.isEmpty else { continue }
            if !usedOCR {
                nativePagesExtracted += 1
            }

            if appendSection(
                pageIndex: pageIndex,
                pageText: pageText,
                maxBytes: policy.maxExtractedTextBytes,
                sections: &sections,
                totalUTF8Bytes: &totalUTF8Bytes
            ) {
                truncated = true
                break
            }
        }

        let combined = sections.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !combined.isEmpty else {
            return emptyResult(
                pageCount: nativeData.pageCount,
                ocrPagesProcessed: ocrPagesProcessed,
                truncated: truncated,
                status: .noExtractableTextMetadataOnly
            )
        }
        return LeafspanPDFContentExtractionResult(
            text: combined,
            pageCount: nativeData.pageCount,
            nativePagesExtracted: nativePagesExtracted,
            ocrPagesProcessed: ocrPagesProcessed,
            truncated: truncated,
            indexStatus: ocrPagesProcessed > 0 ? .indexedOCR : .indexedNative
        )
    }

    private static func emptyResult(
        pageCount: Int = 0,
        ocrPagesProcessed: Int = 0,
        truncated: Bool = false,
        status: LeafspanPDFIndexStatus
    ) -> LeafspanPDFContentExtractionResult {
        LeafspanPDFContentExtractionResult(
            text: nil,
            pageCount: pageCount,
            nativePagesExtracted: 0,
            ocrPagesProcessed: ocrPagesProcessed,
            truncated: truncated,
            indexStatus: status
        )
    }

    private enum PDFValidationOutcome {
        case valid(URL)
        case failure(LeafspanPDFContentExtractionResult)
    }

    private static func validateLocalPDF(
        _ url: URL,
        workspaceRoot: URL?,
        policy: LeafspanPDFContentScopePolicy,
        fileSizeBytes: Int?,
        isDataless: Bool
    ) -> PDFValidationOutcome {
        guard policy.enabled else {
            return .failure(emptyResult(status: .disabledMetadataOnly))
        }
        let standardized = url.standardizedFileURL
        guard standardized.isFileURL else {
            return .failure(emptyResult(status: .skippedUnsafePath))
        }
        if isDataless {
            return .failure(emptyResult(status: .skippedDataless))
        }

        var directInfo = Darwin.stat()
        if standardized.path.withCString({ Darwin.lstat($0, &directInfo) }) == 0 {
            if (directInfo.st_mode & mode_t(S_IFMT)) == mode_t(S_IFLNK) {
                return .failure(emptyResult(status: .skippedUnsafePath))
            }
            if (directInfo.st_flags & UInt32(SF_DATALESS)) != 0 {
                return .failure(emptyResult(status: .skippedDataless))
            }
        } else if LeafspanCloudFileInspector.hasEvictedPlaceholder(at: standardized) {
            return .failure(emptyResult(status: .skippedDataless))
        } else {
            return .failure(emptyResult(status: .noExtractableTextMetadataOnly))
        }

        if LeafspanSearchFileAccess.isDataless(standardized)
            || LeafspanCloudFileInspector.hasEvictedPlaceholder(at: standardized) {
            return .failure(emptyResult(status: .skippedDataless))
        }

        let canonicalURL: URL
        if let workspaceRoot {
            guard case .success(let containedURL) = LeafspanPathSecurity.validateContainedURL(
                standardized,
                in: workspaceRoot,
                allowSymlinks: false
            ) else {
                return .failure(emptyResult(status: .skippedUnsafePath))
            }
            canonicalURL = containedURL.standardizedFileURL
        } else {
            canonicalURL = standardized.resolvingSymlinksInPath().standardizedFileURL
        }

        var canonicalInfo = Darwin.stat()
        guard canonicalURL.path.withCString({ Darwin.lstat($0, &canonicalInfo) }) == 0 else {
            return .failure(emptyResult(status: .noExtractableTextMetadataOnly))
        }
        if (canonicalInfo.st_mode & mode_t(S_IFMT)) == mode_t(S_IFLNK) {
            return .failure(emptyResult(status: .skippedUnsafePath))
        }
        if (canonicalInfo.st_flags & UInt32(SF_DATALESS)) != 0
            || LeafspanSearchFileAccess.isDataless(canonicalURL)
            || LeafspanCloudFileInspector.hasEvictedPlaceholder(at: canonicalURL) {
            return .failure(emptyResult(status: .skippedDataless))
        }
        guard (canonicalInfo.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG) else {
            return .failure(emptyResult(status: .noExtractableTextMetadataOnly))
        }

        let maxBytes = Int64(policy.maxFileSizeBytes)
        if let fileSizeBytes, Int64(fileSizeBytes) > maxBytes {
            return .failure(emptyResult(status: .skippedOversize))
        }
        if canonicalInfo.st_size > maxBytes {
            return .failure(emptyResult(status: .skippedOversize))
        }
        if canonicalInfo.st_size <= 0 {
            return .failure(emptyResult(status: .noExtractableTextMetadataOnly))
        }
        return .valid(canonicalURL)
    }

    #if canImport(PDFKit)
    private static func extractPageText(
        url: URL,
        pageIndex: Int,
        rawNative: String,
        policy: LeafspanPDFContentScopePolicy,
        ocrPagesProcessed: inout Int,
        ocrPageHandler: OCRPageHandler?,
        cachedDocument: inout PDFDocument?
    ) -> (text: String, usedOCR: Bool) {
        let cleanedNative = rawNative.trimmingCharacters(in: .whitespacesAndNewlines)
        var pageText = policy.indexNativeText ? cleanedNative : ""
        var usedOCR = false

        if policy.ocrEnabled,
           ocrPagesProcessed < policy.ocrMaxPagesPerDocument,
           cleanedNative.count < policy.ocrMinimumNativeCharsPerPage {
            let ocrRaw: String?
            if let ocrPageHandler {
                ocrRaw = ocrPageHandler(url, pageIndex, policy.ocrRecognitionLanguages)
            } else {
                if cachedDocument == nil {
                    cachedDocument = PDFDocument(url: url)
                }
                ocrRaw = defaultOCRPage(
                    document: cachedDocument,
                    pageIndex: pageIndex,
                    languages: policy.ocrRecognitionLanguages
                )
            }
            let ocrText = ocrRaw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !ocrText.isEmpty {
                pageText = pageText.isEmpty ? ocrText : "\(pageText)\n\(ocrText)"
                ocrPagesProcessed += 1
                usedOCR = true
            }
        }
        return (pageText, usedOCR)
    }
    #else
    private static func extractPageText(
        url: URL,
        pageIndex: Int,
        rawNative: String,
        policy: LeafspanPDFContentScopePolicy,
        ocrPagesProcessed: inout Int,
        ocrPageHandler: OCRPageHandler?
    ) -> (text: String, usedOCR: Bool) {
        let cleanedNative = rawNative.trimmingCharacters(in: .whitespacesAndNewlines)
        var pageText = policy.indexNativeText ? cleanedNative : ""
        var usedOCR = false

        if policy.ocrEnabled,
           ocrPagesProcessed < policy.ocrMaxPagesPerDocument,
           cleanedNative.count < policy.ocrMinimumNativeCharsPerPage {
            let ocrText = ocrPageHandler?(url, pageIndex, policy.ocrRecognitionLanguages)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !ocrText.isEmpty {
                pageText = pageText.isEmpty ? ocrText : "\(pageText)\n\(ocrText)"
                ocrPagesProcessed += 1
                usedOCR = true
            }
        }
        return (pageText, usedOCR)
    }
    #endif

    private static func appendSection(
        pageIndex: Int,
        pageText: String,
        maxBytes: Int,
        sections: inout [String],
        totalUTF8Bytes: inout Int
    ) -> Bool {
        let entry = "[Page \(pageIndex + 1)]\n\(pageText)"
        let entryBytes = entry.lengthOfBytes(using: .utf8) + 2
        if totalUTF8Bytes + entryBytes > maxBytes {
            let remaining = max(0, maxBytes - totalUTF8Bytes)
            if remaining > 32 {
                let clipped = clipUTF8(entry, maxBytes: remaining)
                if !clipped.isEmpty {
                    sections.append(clipped)
                }
            }
            return true
        }
        sections.append(entry)
        totalUTF8Bytes += entryBytes
        return false
    }

    #if canImport(PDFKit)
    private static func defaultNativeDocumentAndPages(
        url: URL,
        maxPages: Int
    ) -> (document: PDFDocument, pageCount: Int, pageTexts: [String])? {
        guard let document = PDFDocument(url: url),
              !document.isLocked,
              document.pageCount > 0 else { return nil }
        let count = document.pageCount
        let limit = min(count, maxPages)
        var texts: [String] = []
        texts.reserveCapacity(limit)
        for index in 0..<limit {
            texts.append(document.page(at: index)?.string ?? "")
        }
        return (document, count, texts)
    }

    #if canImport(CoreGraphics)
    static func ocrPixelSize(
        for bounds: CGRect,
        scale: CGFloat = 2.0,
        maxDimension: Int = 3000
    ) -> (width: Int, height: Int)? {
        guard maxDimension > 0,
              scale.isFinite, scale > 0,
              bounds.origin.x.isFinite, bounds.origin.y.isFinite,
              bounds.width.isFinite, bounds.height.isFinite,
              bounds.width > 1, bounds.height > 1 else {
            return nil
        }
        let maxDim = CGFloat(maxDimension)
        let scaledW = bounds.width * scale
        let scaledH = bounds.height * scale
        guard scaledW.isFinite, scaledH.isFinite else { return nil }
        let width = Int(min(scaledW, maxDim))
        let height = Int(min(scaledH, maxDim))
        guard width > 0, height > 0 else { return nil }
        return (width, height)
    }
    #endif

    private static func defaultOCRPage(
        document: PDFDocument?,
        pageIndex: Int,
        languages: [String]
    ) -> String? {
        #if canImport(Vision) && canImport(CoreGraphics)
        guard let document,
              !document.isLocked,
              let page = document.page(at: pageIndex) else {
            return nil
        }
        let bounds = page.bounds(for: .mediaBox)
        guard let pixelSize = ocrPixelSize(for: bounds, scale: 2.0, maxDimension: 3000) else {
            return nil
        }
        let width = pixelSize.width
        let height = pixelSize.height
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil,
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.saveGState()
        context.scaleBy(x: CGFloat(width) / bounds.width, y: CGFloat(height) / bounds.height)
        context.translateBy(x: -bounds.origin.x, y: -bounds.origin.y)
        page.draw(with: .mediaBox, to: context)
        context.restoreGState()
        guard let cgImage = context.makeImage() else { return nil }

        var recognizedLines: [String] = []
        let request = VNRecognizeTextRequest { request, _ in
            guard let observations = request.results as? [VNRecognizedTextObservation] else { return }
            for observation in observations {
                if let candidate = observation.topCandidates(1).first?.string, !candidate.isEmpty {
                    recognizedLines.append(candidate)
                }
            }
        }
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = languages
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try? handler.perform([request])
        let joined = recognizedLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return joined.isEmpty ? nil : joined
        #else
        return nil
        #endif
    }
    #endif

    private static func clipUTF8(_ text: String, maxBytes: Int) -> String {
        var result = ""
        var used = 0
        for scalar in text.unicodeScalars {
            let s = String(scalar)
            let bytes = s.lengthOfBytes(using: .utf8)
            if used + bytes > maxBytes { break }
            result.append(s)
            used += bytes
        }
        return result
    }
}

// MARK: - DL-14: Chinese Word Segmentation & Query Tokenization

public enum LeafspanChineseTokenizer {
    private static let stopWords: Set<String> = [
        "的", "了", "和", "与", "或", "在", "是", "我", "我们", "你", "你们", "这", "这个", "那", "那个",
        "一个", "相关", "关于", "笔记", "文档", "资料", "文件", "搜索", "查找", "请", "帮我"
    ]

    public static func containsHan(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            (0x4E00...0x9FFF).contains(scalar.value)
                || (0x3400...0x4DBF).contains(scalar.value)
                || (0xF900...0xFAFF).contains(scalar.value)
        }
    }

    /// Segments mixed Chinese/Latin query text into word-level tokens using `NLTokenizer`,
    /// supplemented by bounded Han bigrams for compound/OOV phrases.
    public static func tokenize(
        _ text: String,
        includeBigramsForCompoundHan: Bool = true,
        includeStopWords: Bool = false,
        includeSingleCharacterNonHan: Bool = false,
        maxTokens: Int = 32
    ) -> [String] {
        let normalized = text.precomposedStringWithCompatibilityMapping
            .lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return [] }

        var tokens: [String] = []
        var seen: Set<String> = []
        func appendToken(_ raw: String) {
            let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !token.isEmpty,
                  includeStopWords || !stopWords.contains(token),
                  !seen.contains(token) else { return }
            if !includeSingleCharacterNonHan && !containsHan(token) && token.count < 2 { return }
            seen.insert(token)
            tokens.append(token)
        }

        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = normalized
        if containsHan(normalized) {
            tokenizer.setLanguage(.simplifiedChinese)
        }
        tokenizer.enumerateTokens(in: normalized.startIndex..<normalized.endIndex) { range, _ in
            let token = String(normalized[range])
            appendToken(token)
            if includeBigramsForCompoundHan && containsHan(token) && token.count >= 3 {
                let chars = Array(token)
                for idx in 0..<(chars.count - 1) {
                    appendToken(String([chars[idx], chars[idx + 1]]))
                    if tokens.count >= maxTokens { break }
                }
            }
            return tokens.count < maxTokens
        }

        if tokens.isEmpty {
            let fallbackParts = normalized.split(whereSeparator: \.isWhitespace).map(String.init)
            for part in fallbackParts {
                appendToken(part)
                if tokens.count >= maxTokens { break }
            }
        }
        return Array(tokens.prefix(maxTokens))
    }
}

// MARK: - DL-14: Incremental Backlink Index (Bounded Reverse Adjacency)

public struct LeafspanFileStamp: Sendable, Equatable {
    public let modifiedTimeInterval: TimeInterval
    public let fileSize: Int64
    public let deviceID: UInt64
    public let inode: UInt64

    public init(
        modifiedTimeInterval: TimeInterval,
        fileSize: Int64,
        deviceID: UInt64 = 0,
        inode: UInt64 = 0
    ) {
        self.modifiedTimeInterval = modifiedTimeInterval
        self.fileSize = fileSize
        self.deviceID = deviceID
        self.inode = inode
    }
}

public final class LeafspanIncrementalBacklinkIndex: @unchecked Sendable {
    public struct ReconcileStats: Sendable, Equatable {
        public let parsedCount: Int
        public let skippedUnchangedCount: Int
        public let removedCount: Int
        public let totalIndexedFiles: Int
    }

    private let lock = NSLock()
    private let maxIndexedFiles: Int
    private var stampsBySource: [String: LeafspanFileStamp] = [:]
    private var outgoingTargetKeysBySource: [String: Set<String>] = [:]
    private var incomingSourcesByTargetKey: [String: Set<String>] = [:]
    private var insertionOrder: [String] = []

    public init(maxIndexedFiles: Int = 20_000) {
        self.maxIndexedFiles = max(1, maxIndexedFiles)
    }

    public var indexedFileCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return stampsBySource.count
    }

    public static func targetKeys(forTarget target: URL) -> [String] {
        let standardized = target.standardizedFileURL
        let stem = standardized.deletingPathExtension().lastPathComponent.lowercased()
        let filename = standardized.lastPathComponent.lowercased()
        var keys = [standardized.path.lowercased(), filename]
        if !stem.isEmpty, stem != filename {
            keys.append(stem)
        }
        return keys
    }

    public static func extractTargetKeys(from markdownContent: String) -> Set<String> {
        var keys: Set<String> = []
        for token in LeafspanMarkdownLinkExtractor.tokens(in: markdownContent) {
            let rawTarget: String
            switch token {
            case .wikiLink(let target):
                rawTarget = target
            case .markdownLink(_, let destination):
                rawTarget = destination
            case .webURL:
                continue
            }

            guard let localPath = LeafspanMarkdownLinkExtractor.localPath(fromRawTarget: rawTarget) else {
                continue
            }
            let normalized = localPath.lowercased()
            guard !normalized.isEmpty,
                  !LeafspanMarkdownLinkExtractor.isWebScheme(normalized),
                  !LeafspanMarkdownLinkExtractor.hasNonWebURIScheme(normalized) else {
                continue
            }
            keys.insert(normalized)
            let last = (normalized as NSString).lastPathComponent
            if !last.isEmpty && last != "." && last != ".." {
                keys.insert(last)
                let stem = (last as NSString).deletingPathExtension
                if !stem.isEmpty {
                    keys.insert(stem)
                }
            }
        }
        return keys
    }

    public func updateFile(source: URL, stamp: LeafspanFileStamp, content: String) {
        let sourceKey = source.standardizedFileURL.path
        let newTargets = Self.extractTargetKeys(from: content)
        lock.lock()
        defer { lock.unlock() }
        updateLocked(sourceKey: sourceKey, stamp: stamp, targetKeys: newTargets)
    }

    public func removeFile(source: URL) {
        let sourceKey = source.standardizedFileURL.path
        lock.lock()
        defer { lock.unlock() }
        removeLocked(sourceKey: sourceKey)
    }

    public func reconcile(
        files: [(url: URL, stamp: LeafspanFileStamp)],
        readContent: ((URL) -> String?)? = nil
    ) -> ReconcileStats {
        let reader = readContent ?? { LeafspanSearchFileAccess.readLocalMarkdown($0, maxBytes: 4 * 1024 * 1024)?.text }
        var activeKeys: Set<String> = []
        activeKeys.reserveCapacity(files.count)
        for item in files {
            activeKeys.insert(item.url.standardizedFileURL.path)
        }

        lock.lock()
        let existingKeys = Array(stampsBySource.keys)
        var removedCount = 0
        for existing in existingKeys where !activeKeys.contains(existing) {
            removeLocked(sourceKey: existing)
            removedCount += 1
        }
        let stampSnapshot = stampsBySource
        lock.unlock()

        var parsedCount = 0
        var skippedUnchangedCount = 0
        for item in files {
            let sourceKey = item.url.standardizedFileURL.path
            if stampSnapshot[sourceKey] == item.stamp {
                skippedUnchangedCount += 1
                continue
            }
            guard let content = reader(item.url) else { continue }
            let targets = Self.extractTargetKeys(from: content)
            lock.lock()
            updateLocked(sourceKey: sourceKey, stamp: item.stamp, targetKeys: targets)
            lock.unlock()
            parsedCount += 1
        }

        lock.lock()
        let total = stampsBySource.count
        lock.unlock()
        return ReconcileStats(
            parsedCount: parsedCount,
            skippedUnchangedCount: skippedUnchangedCount,
            removedCount: removedCount,
            totalIndexedFiles: total
        )
    }

    public func candidateSources(forTarget target: URL) -> Set<String> {
        let targetPath = target.standardizedFileURL.path
        let keys = Self.targetKeys(forTarget: target)
        lock.lock()
        defer { lock.unlock() }
        var candidates: Set<String> = []
        for key in keys {
            if let sources = incomingSourcesByTargetKey[key] {
                candidates.formUnion(sources)
            }
        }
        candidates.remove(targetPath)
        return candidates
    }

    private func updateLocked(sourceKey: String, stamp: LeafspanFileStamp, targetKeys: Set<String>) {
        if let oldTargets = outgoingTargetKeysBySource[sourceKey] {
            for oldKey in oldTargets {
                incomingSourcesByTargetKey[oldKey]?.remove(sourceKey)
                if incomingSourcesByTargetKey[oldKey]?.isEmpty == true {
                    incomingSourcesByTargetKey.removeValue(forKey: oldKey)
                }
            }
        } else {
            if stampsBySource.count >= maxIndexedFiles, let oldest = insertionOrder.first {
                insertionOrder.removeFirst()
                removeLocked(sourceKey: oldest)
            }
            insertionOrder.append(sourceKey)
        }

        stampsBySource[sourceKey] = stamp
        outgoingTargetKeysBySource[sourceKey] = targetKeys
        for targetKey in targetKeys {
            incomingSourcesByTargetKey[targetKey, default: []].insert(sourceKey)
        }
    }

    private func removeLocked(sourceKey: String) {
        stampsBySource.removeValue(forKey: sourceKey)
        if let oldTargets = outgoingTargetKeysBySource.removeValue(forKey: sourceKey) {
            for oldKey in oldTargets {
                incomingSourcesByTargetKey[oldKey]?.remove(sourceKey)
                if incomingSourcesByTargetKey[oldKey]?.isEmpty == true {
                    incomingSourcesByTargetKey.removeValue(forKey: oldKey)
                }
            }
        }
        if let idx = insertionOrder.firstIndex(of: sourceKey) {
            insertionOrder.remove(at: idx)
        }
    }
}
