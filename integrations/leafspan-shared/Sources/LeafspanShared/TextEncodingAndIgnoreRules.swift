import Foundation

// MARK: - 4. File Encoding, Line Endings & Ignore Rules

public enum LeafspanLineEnding: String, Codable, Equatable, Sendable {
    case lf = "\n"
    case crlf = "\r\n"
    case cr = "\r"

    public static func detect(in text: String) -> LeafspanLineEnding {
        var crlfCount = 0
        var lfCount = 0
        var crCount = 0
        let scalars = Array(text.unicodeScalars)
        var i = 0
        while i < scalars.count {
            if scalars[i] == "\r" {
                if i + 1 < scalars.count && scalars[i + 1] == "\n" {
                    crlfCount += 1
                    i += 2
                    continue
                } else {
                    crCount += 1
                }
            } else if scalars[i] == "\n" {
                lfCount += 1
            }
            i += 1
        }
        if crlfCount > lfCount && crlfCount >= crCount { return .crlf }
        if crCount > lfCount && crCount > crlfCount { return .cr }
        return .lf
    }

    public static func normalizeToLF(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }

    public static func apply(_ ending: LeafspanLineEnding, to normalizedLFText: String) -> String {
        let lf = normalizeToLF(normalizedLFText)
        switch ending {
        case .lf:
            return lf
        case .crlf:
            return lf.replacingOccurrences(of: "\n", with: "\r\n")
        case .cr:
            return lf.replacingOccurrences(of: "\n", with: "\r")
        }
    }
}

public enum LeafspanTextEncodingKind: String, Codable, Equatable, Sendable {
    case utf8
    case utf8BOM
    case utf16LittleEndian
    case utf16BigEndian
}

public enum LeafspanTextEncodingError: Error, Equatable, LocalizedError, Sendable {
    case binaryDataDetected
    case unsupportedEncoding

    public var errorDescription: String? {
        localizedDescription(for: .resolve())
    }

    public func localizedDescription(for language: LeafspanStudyLanguage) -> String {
        switch self {
        case .binaryDataDetected:
            return language.localized(
                en: "Binary data detected; cannot decode as text.",
                zh: "检测到二进制数据，无法按文本解码。",
                ja: "バイナリデータが検出されたため、テキストとしてデコードできません。"
            )
        case .unsupportedEncoding:
            return language.localized(
                en: "Text encoding is not valid UTF-8 or UTF-16.",
                zh: "文本编码不是有效的 UTF-8 或 UTF-16。",
                ja: "テキストのエンコーディングが有効な UTF-8 または UTF-16 ではありません。"
            )
        }
    }
}

public struct LeafspanDecodedText: Equatable, Sendable {
    public let textNormalizedLF: String
    public let encoding: LeafspanTextEncodingKind
    public let originalLineEnding: LeafspanLineEnding

    public init(textNormalizedLF: String, encoding: LeafspanTextEncodingKind, originalLineEnding: LeafspanLineEnding) {
        self.textNormalizedLF = textNormalizedLF
        self.encoding = encoding
        self.originalLineEnding = originalLineEnding
    }
}

public enum LeafspanTextEncodingPolicy: Sendable {
    public static func decode(_ data: Data) -> Result<LeafspanDecodedText, LeafspanTextEncodingError> {
        decodeInternal(data, allowTrailingTruncation: false)
    }

    /// Decodes a fixed-size leading byte slice of a text file (UTF-8, UTF-8 BOM,
    /// UTF-16LE, or UTF-16BE), safely trimming an incomplete trailing multi-byte
    /// UTF-8 sequence, odd UTF-16 byte, or split UTF-16 surrogate pair at the slice boundary.
    public static func decodePrefix(_ data: Data) -> Result<LeafspanDecodedText, LeafspanTextEncodingError> {
        decodeInternal(data, allowTrailingTruncation: true)
    }

    private static func decodeInternal(
        _ data: Data,
        allowTrailingTruncation: Bool
    ) -> Result<LeafspanDecodedText, LeafspanTextEncodingError> {
        if data.starts(with: [0xEF, 0xBB, 0xBF]) {
            return decodeUTF8Payload(
                Data(data.dropFirst(3)),
                encoding: .utf8BOM,
                allowTrailingTruncation: allowTrailingTruncation
            )
        }

        if data.starts(with: [0xFF, 0xFE]) {
            let slice = allowTrailingTruncation ? alignedUTF16Prefix(data, littleEndian: true) : data
            return decodeUTF16(slice, encoding: .utf16LittleEndian, stringEncoding: .utf16LittleEndian)
        }

        if data.starts(with: [0xFE, 0xFF]) {
            let slice = allowTrailingTruncation ? alignedUTF16Prefix(data, littleEndian: false) : data
            return decodeUTF16(slice, encoding: .utf16BigEndian, stringEncoding: .utf16BigEndian)
        }

        return decodeUTF8Payload(
            data,
            encoding: .utf8,
            allowTrailingTruncation: allowTrailingTruncation
        )
    }

    private static func decodeUTF8Payload(
        _ payload: Data,
        encoding: LeafspanTextEncodingKind,
        allowTrailingTruncation: Bool
    ) -> Result<LeafspanDecodedText, LeafspanTextEncodingError> {
        guard !payload.contains(0x00) else { return .failure(.binaryDataDetected) }
        if payload.isEmpty {
            return .success(LeafspanDecodedText(
                textNormalizedLF: "",
                encoding: encoding,
                originalLineEnding: .lf
            ))
        }
        let minimumEnd = allowTrailingTruncation ? max(1, payload.count - 3) : payload.count
        var end = payload.count
        while end >= minimumEnd {
            if let raw = String(data: payload.prefix(end), encoding: .utf8) {
                return .success(LeafspanDecodedText(
                    textNormalizedLF: LeafspanLineEnding.normalizeToLF(raw),
                    encoding: encoding,
                    originalLineEnding: LeafspanLineEnding.detect(in: raw)
                ))
            }
            end -= 1
        }
        return .failure(.unsupportedEncoding)
    }

    private static func alignedUTF16Prefix(_ data: Data, littleEndian: Bool) -> Data {
        var end = data.count - (data.count % 2)
        if end >= 4 {
            let base = data.startIndex
            let b0 = UInt16(data[base + end - 2])
            let b1 = UInt16(data[base + end - 1])
            let lastUnit = littleEndian ? (b0 | (b1 << 8)) : ((b0 << 8) | b1)
            if (0xD800...0xDBFF).contains(lastUnit) {
                end -= 2
            }
        }
        return Data(data.prefix(end))
    }

    private static func decodeUTF16(
        _ data: Data,
        encoding: LeafspanTextEncodingKind,
        stringEncoding: String.Encoding
    ) -> Result<LeafspanDecodedText, LeafspanTextEncodingError> {
        guard data.count.isMultiple(of: 2),
              let raw = String(data: data, encoding: stringEncoding) else {
            return .failure(.unsupportedEncoding)
        }
        let cleaned = raw.hasPrefix("\u{FEFF}") ? String(raw.dropFirst()) : raw
        guard !cleaned.unicodeScalars.contains("\0") else {
            return .failure(.binaryDataDetected)
        }
        return .success(LeafspanDecodedText(
            textNormalizedLF: LeafspanLineEnding.normalizeToLF(cleaned),
            encoding: encoding,
            originalLineEnding: LeafspanLineEnding.detect(in: cleaned)
        ))
    }

    public static func encode(
        _ text: String,
        preservingLineEnding lineEnding: LeafspanLineEnding = .lf,
        encoding: LeafspanTextEncodingKind = .utf8
    ) -> Data {
        let formatted = LeafspanLineEnding.apply(lineEnding, to: text)
        switch encoding {
        case .utf8:
            return Data(formatted.utf8)
        case .utf8BOM:
            var data = Data([0xEF, 0xBB, 0xBF])
            data.append(contentsOf: formatted.utf8)
            return data
        case .utf16LittleEndian:
            var data = Data([0xFF, 0xFE])
            if let encoded = formatted.data(using: .utf16LittleEndian) {
                data.append(encoded)
            }
            return data
        case .utf16BigEndian:
            var data = Data([0xFE, 0xFF])
            if let encoded = formatted.data(using: .utf16BigEndian) {
                data.append(encoded)
            }
            return data
        }
    }
}

public struct LeafspanIgnoreRules: Equatable, Sendable {
    public struct Rule: Equatable, Sendable {
        public let pattern: String
        public let negated: Bool
        public let directoryOnly: Bool
        public let anchored: Bool
    }

    public static let defaultIgnoredDirectoryNames: Set<String> = [
        "node_modules", ".build", "DerivedData", "__pycache__", ".Trash",
        "Pods", "venv", ".venv", "dist", "build", "target", ".next", "Caches", ".git"
    ]

    public static let `default` = LeafspanIgnoreRules(rules: [])

    public let rules: [Rule]

    public init(rules: [Rule]) {
        self.rules = rules
    }

    public static func parse(_ content: String) -> LeafspanIgnoreRules {
        let normalized = LeafspanLineEnding.normalizeToLF(content)
        let parsed: [Rule] = normalized.split(separator: "\n", omittingEmptySubsequences: false).compactMap { rawLine in
            var line = String(rawLine).trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { return nil }

            var negated = false
            if line.hasPrefix("!") {
                negated = true
                line.removeFirst()
            }
            guard !line.isEmpty else { return nil }

            var directoryOnly = false
            if line.hasSuffix("/") {
                directoryOnly = true
                line.removeLast()
            }
            guard !line.isEmpty else { return nil }

            var anchored = false
            if line.hasPrefix("/") {
                anchored = true
                line.removeFirst()
            } else if line.contains("/") {
                anchored = true
            }
            guard !line.isEmpty else { return nil }

            return Rule(pattern: line, negated: negated, directoryOnly: directoryOnly, anchored: anchored)
        }
        return LeafspanIgnoreRules(rules: parsed)
    }

    private static let maxIgnoreFileBytes = 1 * 1024 * 1024

    public static func load(fromWorkspaceRoot root: URL, fileManager: FileManager = .default) -> LeafspanIgnoreRules {
        let canonicalRoot = root.standardizedFileURL.resolvingSymlinksInPath()
        let ignoreURL = canonicalRoot.appendingPathComponent(".leafspanignore", isDirectory: false)
        guard case .success(let validatedURL) = LeafspanPathSecurity.validateContainedURL(
            ignoreURL,
            in: canonicalRoot,
            allowSymlinks: false,
            fileManager: fileManager
        ) else {
            return .default
        }
        guard !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: validatedURL, fileManager: fileManager) else {
            return .default
        }
        guard let values = try? validatedURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              values.isRegularFile == true,
              values.isSymbolicLink != true,
              (values.fileSize ?? 0) <= maxIgnoreFileBytes else {
            return .default
        }
        guard let data = try? LeafspanCoordinatedFileIO.coordinatedRead(
            from: validatedURL,
            fileManager: fileManager
        ),
              data.count <= maxIgnoreFileBytes,
              case .success(let decoded) = LeafspanTextEncodingPolicy.decode(data) else {
            return .default
        }
        return parse(decoded.textNormalizedLF)
    }

    public func isIgnored(relativePath: String, isDirectory: Bool) -> Bool {
        let components = relativePath
            .split(separator: "/")
            .map(String.init)
            .filter { !$0.isEmpty && $0 != "." }
        guard !components.isEmpty else { return false }
        let cleanRel = components.joined(separator: "/")
        let basename = components.last ?? cleanRel

        if isDirectory && Self.defaultIgnoredDirectoryNames.contains(basename) {
            return true
        }
        for comp in components.dropLast() {
            if Self.defaultIgnoredDirectoryNames.contains(comp) {
                return true
            }
        }

        // Propagate directory-level ignore rules to descendant paths when callers
        // query a nested file path directly rather than pruning during traversal.
        if components.count > 1 {
            var ancestor = components[0]
            if matchesCustomRules(cleanRel: ancestor, basename: components[0], isDirectory: true) {
                return true
            }
            for component in components.dropFirst().dropLast() {
                ancestor += "/" + component
                if matchesCustomRules(cleanRel: ancestor, basename: component, isDirectory: true) {
                    return true
                }
            }
        }

        return matchesCustomRules(cleanRel: cleanRel, basename: basename, isDirectory: isDirectory)
    }

    private func matchesCustomRules(cleanRel: String, basename: String, isDirectory: Bool) -> Bool {
        var ignored = false
        for rule in rules {
            if rule.directoryOnly && !isDirectory {
                continue
            }
            let matched: Bool
            if rule.anchored {
                matched = globMatch(pattern: rule.pattern, text: cleanRel)
            } else {
                matched = globMatch(pattern: rule.pattern, text: basename)
                    || globMatch(pattern: rule.pattern, text: cleanRel)
            }
            if matched {
                ignored = !rule.negated
            }
        }
        return ignored
    }

    private func globMatch(pattern: String, text: String) -> Bool {
        var regex = "^"
        let chars = Array(pattern)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == "*" {
                if i + 1 < chars.count && chars[i + 1] == "*" {
                    if i + 2 < chars.count && chars[i + 2] == "/" {
                        regex += "(?:.*/)?"
                        i += 3
                        continue
                    } else {
                        regex += ".*"
                        i += 2
                        continue
                    }
                } else {
                    regex += "[^/]*"
                }
            } else if c == "?" {
                regex += "[^/]"
            } else {
                regex += NSRegularExpression.escapedPattern(for: String(c))
            }
            i += 1
        }
        regex += "$"
        return text.range(of: regex, options: .regularExpression) != nil
    }
}

