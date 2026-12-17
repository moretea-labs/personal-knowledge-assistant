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
        switch self {
        case .binaryDataDetected:
            return "Binary data detected; cannot decode as text."
        case .unsupportedEncoding:
            return "Text encoding is not valid UTF-8 or UTF-16."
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
        if data.starts(with: [0xEF, 0xBB, 0xBF]) {
            let payload = data.dropFirst(3)
            guard !payload.contains(0x00) else { return .failure(.binaryDataDetected) }
            guard let raw = String(data: Data(payload), encoding: .utf8) else {
                return .failure(.unsupportedEncoding)
            }
            return .success(LeafspanDecodedText(
                textNormalizedLF: LeafspanLineEnding.normalizeToLF(raw),
                encoding: .utf8BOM,
                originalLineEnding: LeafspanLineEnding.detect(in: raw)
            ))
        }

        if data.starts(with: [0xFF, 0xFE]) {
            guard let raw = String(data: data, encoding: .utf16LittleEndian) else {
                return .failure(.unsupportedEncoding)
            }
            let cleaned = raw.hasPrefix("\u{FEFF}") ? String(raw.dropFirst()) : raw
            return .success(LeafspanDecodedText(
                textNormalizedLF: LeafspanLineEnding.normalizeToLF(cleaned),
                encoding: .utf16LittleEndian,
                originalLineEnding: LeafspanLineEnding.detect(in: cleaned)
            ))
        }

        if data.starts(with: [0xFE, 0xFF]) {
            guard let raw = String(data: data, encoding: .utf16BigEndian) else {
                return .failure(.unsupportedEncoding)
            }
            let cleaned = raw.hasPrefix("\u{FEFF}") ? String(raw.dropFirst()) : raw
            return .success(LeafspanDecodedText(
                textNormalizedLF: LeafspanLineEnding.normalizeToLF(cleaned),
                encoding: .utf16BigEndian,
                originalLineEnding: LeafspanLineEnding.detect(in: cleaned)
            ))
        }

        if data.contains(0x00) {
            return .failure(.binaryDataDetected)
        }

        guard let raw = String(data: data, encoding: .utf8) else {
            return .failure(.unsupportedEncoding)
        }
        return .success(LeafspanDecodedText(
            textNormalizedLF: LeafspanLineEnding.normalizeToLF(raw),
            encoding: .utf8,
            originalLineEnding: LeafspanLineEnding.detect(in: raw)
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

    public static func load(fromWorkspaceRoot root: URL, fileManager: FileManager = .default) -> LeafspanIgnoreRules {
        let ignoreURL = root.appendingPathComponent(".leafspanignore")
        guard let data = try? Data(contentsOf: ignoreURL),
              case .success(let decoded) = LeafspanTextEncodingPolicy.decode(data) else {
            return .default
        }
        return parse(decoded.textNormalizedLF)
    }

    public func isIgnored(relativePath: String, isDirectory: Bool) -> Bool {
        let cleanRel = relativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !cleanRel.isEmpty else { return false }
        let components = cleanRel.split(separator: "/").map(String.init)
        let basename = components.last ?? cleanRel

        if isDirectory && Self.defaultIgnoredDirectoryNames.contains(basename) {
            return true
        }
        for comp in components.dropLast() {
            if Self.defaultIgnoredDirectoryNames.contains(comp) {
                return true
            }
        }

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

