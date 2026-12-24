import Foundation
import Testing
@testable import LeafspanShared

@Suite("TextEncodingAndIgnoreRulesBoundaryTests")
struct TextEncodingAndIgnoreRulesBoundaryTests {

    @Test("Line ending detection tie-breaking and edge inputs")
    func lineEndingTieBreakingAndEdgeInputs() {
        #expect(LeafspanLineEnding.detect(in: "no newlines at all") == .lf)
        #expect(LeafspanLineEnding.detect(in: "a\rb\nc") == .lf) // CR == LF > CRLF
        #expect(LeafspanLineEnding.detect(in: "a\r\nb\nc\rd") == .lf) // all three equal
        #expect(LeafspanLineEnding.detect(in: "trailing\r") == .cr)
        #expect(LeafspanLineEnding.detect(in: "pair\r\n\r") == .crlf) // CRLF == CR > LF
        #expect(LeafspanLineEnding.normalizeToLF("") == "")
        #expect(LeafspanLineEnding.apply(.crlf, to: "") == "")
        #expect(LeafspanLineEnding.apply(.cr, to: "a\r\nb\nc\rd") == "a\rb\rc\rd")
    }

    @Test("decodePrefix handles UTF-8 and UTF-8 BOM slices, short truncations, and line endings")
    func decodePrefixUTF8AndBOMBoundaries() {
        #expect(
            LeafspanTextEncodingPolicy.decodePrefix(Data())
                == .success(LeafspanDecodedText(textNormalizedLF: "", encoding: .utf8, originalLineEnding: .lf))
        )
        #expect(
            LeafspanTextEncodingPolicy.decodePrefix(Data([0xEF, 0xBB, 0xBF]))
                == .success(LeafspanDecodedText(textNormalizedLF: "", encoding: .utf8BOM, originalLineEnding: .lf))
        )

        // Short incomplete UTF-8 sequences (1–2 bytes) cannot shrink to 0; return unsupportedEncoding.
        #expect(LeafspanTextEncodingPolicy.decodePrefix(Data([0xC3])) == .failure(.unsupportedEncoding))
        #expect(LeafspanTextEncodingPolicy.decodePrefix(Data([0xE8, 0xAE])) == .failure(.unsupportedEncoding))

        // Non-zero-based Data slice for UTF-8 with CRLF detection.
        let paddedUTF8 = Data([0xFF, 0xFE, 0x00, 0x00]) + Data("hi\r\nthere".utf8)
        let utf8Slice = paddedUTF8[4...]
        #expect(utf8Slice.startIndex == 4)
        #expect(
            LeafspanTextEncodingPolicy.decodePrefix(utf8Slice)
                == .success(LeafspanDecodedText(textNormalizedLF: "hi\nthere", encoding: .utf8, originalLineEnding: .crlf))
        )

        // Non-zero-based Data slice for UTF-8 BOM with truncated 3-byte CJK character.
        let paddedBOM = Data([0xAA, 0xBB]) + Data([0xEF, 0xBB, 0xBF]) + Data("ok\r笔".utf8).dropLast(1)
        let bomSlice = paddedBOM[2...]
        #expect(bomSlice.startIndex == 2)
        #expect(
            LeafspanTextEncodingPolicy.decodePrefix(bomSlice)
                == .success(LeafspanDecodedText(textNormalizedLF: "ok\n", encoding: .utf8BOM, originalLineEnding: .cr))
        )
    }

    @Test("decodePrefix handles UTF-16LE and UTF-16BE BOM-only, odd bytes, surrogates, and NUL")
    func decodePrefixUTF16Boundaries() {
        // BOM-only prefixes succeed with empty string.
        #expect(
            LeafspanTextEncodingPolicy.decodePrefix(Data([0xFF, 0xFE]))
                == .success(LeafspanDecodedText(textNormalizedLF: "", encoding: .utf16LittleEndian, originalLineEnding: .lf))
        )
        #expect(
            LeafspanTextEncodingPolicy.decodePrefix(Data([0xFE, 0xFF]))
                == .success(LeafspanDecodedText(textNormalizedLF: "", encoding: .utf16BigEndian, originalLineEnding: .lf))
        )

        // Single odd trailing byte after BOM aligns back to BOM-only.
        #expect(
            LeafspanTextEncodingPolicy.decodePrefix(Data([0xFF, 0xFE, 0x41]))
                == .success(LeafspanDecodedText(textNormalizedLF: "", encoding: .utf16LittleEndian, originalLineEnding: .lf))
        )
        #expect(
            LeafspanTextEncodingPolicy.decodePrefix(Data([0xFE, 0xFF, 0x00]))
                == .success(LeafspanDecodedText(textNormalizedLF: "", encoding: .utf16BigEndian, originalLineEnding: .lf))
        )

        // Complete UTF-16LE and UTF-16BE surrogate pair decodes intact.
        let leFull = LeafspanTextEncodingPolicy.encode("🚀", preservingLineEnding: .lf, encoding: .utf16LittleEndian)
        let beFull = LeafspanTextEncodingPolicy.encode("🚀", preservingLineEnding: .lf, encoding: .utf16BigEndian)
        #expect(
            LeafspanTextEncodingPolicy.decodePrefix(leFull)
                == .success(LeafspanDecodedText(textNormalizedLF: "🚀", encoding: .utf16LittleEndian, originalLineEnding: .lf))
        )
        #expect(
            LeafspanTextEncodingPolicy.decodePrefix(beFull)
                == .success(LeafspanDecodedText(textNormalizedLF: "🚀", encoding: .utf16BigEndian, originalLineEnding: .lf))
        )

        // NUL scalar in UTF-16 prefix is flagged as binary.
        #expect(
            LeafspanTextEncodingPolicy.decodePrefix(Data([0xFF, 0xFE, 0x00, 0x00, 0x41, 0x00]))
                == .failure(.binaryDataDetected)
        )
        #expect(
            LeafspanTextEncodingPolicy.decodePrefix(Data([0xFE, 0xFF, 0x00, 0x00, 0x00, 0x41]))
                == .failure(.binaryDataDetected)
        )
    }

    @Test("Encoding error descriptions and BOM preservation behavior")
    func decodeErrorDescriptionsAndBOMBehavior() {
        #expect(LeafspanTextEncodingError.binaryDataDetected.errorDescription?.isEmpty == false)
        #expect(LeafspanTextEncodingError.unsupportedEncoding.errorDescription?.isEmpty == false)

        // UTF-8 BOM encoding always prefixes EF BB BF.
        let encodedBOM = LeafspanTextEncodingPolicy.encode("a\nb", preservingLineEnding: .crlf, encoding: .utf8BOM)
        #expect(Array(encodedBOM.prefix(3)) == [0xEF, 0xBB, 0xBF])
        #expect(String(data: encodedBOM.dropFirst(3), encoding: .utf8) == "a\r\nb")

        // Double BOM in UTF-16LE strips only the leading BOM scalar.
        let doubleBOM = Data([0xFF, 0xFE, 0xFF, 0xFE, 0x41, 0x00])
        #expect(
            LeafspanTextEncodingPolicy.decode(doubleBOM)
                == .success(LeafspanDecodedText(textNormalizedLF: "\u{FEFF}A", encoding: .utf16LittleEndian, originalLineEnding: .lf))
        )
    }

    @Test("Ignore rules parse CRLF/CR endings, middle-slash anchoring, and combined modifiers")
    func ignoreRulesParseNormalizationAndAnchoring() {
        let content = "# c1\r\n  docs/drafts  \r!/cache/\n  \n!foo/bar/\r\n"
        let parsed = LeafspanIgnoreRules.parse(content)
        #expect(parsed.rules.count == 3)
        #expect(parsed.rules[0] == .init(pattern: "docs/drafts", negated: false, directoryOnly: false, anchored: true))
        #expect(parsed.rules[1] == .init(pattern: "cache", negated: true, directoryOnly: true, anchored: true))
        #expect(parsed.rules[2] == .init(pattern: "foo/bar", negated: true, directoryOnly: true, anchored: true))
    }

    @Test("Ignore rules normalize paths and distinguish default ignored dirs from files")
    func ignoreRulesPathNormalizationAndDefaultDirs() {
        let rules = LeafspanIgnoreRules.parse("*.tmp\n")
        #expect(!rules.isIgnored(relativePath: "", isDirectory: false))
        #expect(!rules.isIgnored(relativePath: "/", isDirectory: true))
        #expect(!rules.isIgnored(relativePath: ".", isDirectory: true))
        #expect(rules.isIgnored(relativePath: "./a//./note.tmp", isDirectory: false))

        // A regular file whose name matches a default ignored directory name is NOT ignored.
        #expect(!rules.isIgnored(relativePath: "build", isDirectory: false))
        #expect(rules.isIgnored(relativePath: "build", isDirectory: true))
        #expect(rules.isIgnored(relativePath: "build/output.bin", isDirectory: false))
        #expect(rules.isIgnored(relativePath: "pkg/.venv/lib/mod.py", isDirectory: false))
    }

    @Test("Ignore rules support negation re-ignoring, double-star globs, and ancestor propagation")
    func ignoreRulesNegationReignoreAndGlobs() {
        let content = """
        *.log
        !important.log
        important.log
        **/*.bak
        logs/**
        docs/**/summary.md
        private/
        !private/public.md
        """
        let rules = LeafspanIgnoreRules.parse(content)

        // Last matching rule wins: important.log is re-ignored.
        #expect(rules.isIgnored(relativePath: "important.log", isDirectory: false))
        #expect(rules.isIgnored(relativePath: "sub/important.log", isDirectory: false))

        // Leading **/ matches root and nested paths.
        #expect(rules.isIgnored(relativePath: "a.bak", isDirectory: false))
        #expect(rules.isIgnored(relativePath: "x/y/a.bak", isDirectory: false))

        // Trailing /** matches nested items.
        #expect(rules.isIgnored(relativePath: "logs/app.txt", isDirectory: false))
        #expect(rules.isIgnored(relativePath: "logs/2026/12/app.txt", isDirectory: false))

        // Interior **/ matches zero or more directories.
        #expect(rules.isIgnored(relativePath: "docs/summary.md", isDirectory: false))
        #expect(rules.isIgnored(relativePath: "docs/a/b/summary.md", isDirectory: false))

        // Ignored ancestor directory propagates to descendants even if a later rule negates a child path.
        #expect(rules.isIgnored(relativePath: "private/public.md", isDirectory: false))
    }

    @Test("Ignore rules load rejects oversized, directory, binary, invalid UTF-8, and placeholder files while accepting BOM/UTF-16")
    func ignoreRulesLoadSecurityAndEncodingGuards() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("leafspan-ignore-boundary-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let ignoreURL = tempRoot.appendingPathComponent(".leafspanignore", isDirectory: false)

        // 1. Oversized (> 1 MiB) falls back to .default.
        let oversized = Data(repeating: 0x61, count: (1 * 1024 * 1024) + 1)
        try oversized.write(to: ignoreURL)
        #expect(LeafspanIgnoreRules.load(fromWorkspaceRoot: tempRoot, fileManager: fm) == .default)

        // 2. Directory named .leafspanignore falls back to .default.
        try fm.removeItem(at: ignoreURL)
        try fm.createDirectory(at: ignoreURL, withIntermediateDirectories: true)
        #expect(LeafspanIgnoreRules.load(fromWorkspaceRoot: tempRoot, fileManager: fm) == .default)

        // 3. Binary (NUL) .leafspanignore falls back to .default.
        try fm.removeItem(at: ignoreURL)
        try Data([0x2A, 0x2E, 0x6D, 0x64, 0x00]).write(to: ignoreURL)
        #expect(LeafspanIgnoreRules.load(fromWorkspaceRoot: tempRoot, fileManager: fm) == .default)

        // 4. Invalid UTF-8 falls back to .default.
        try Data([0xFF, 0x01, 0x02]).write(to: ignoreURL)
        #expect(LeafspanIgnoreRules.load(fromWorkspaceRoot: tempRoot, fileManager: fm) == .default)

        // 5. Evicted iCloud placeholder falls back to .default.
        try fm.removeItem(at: ignoreURL)
        let placeholder = LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: ignoreURL)
        try Data("*.tmp\n".utf8).write(to: placeholder)
        #expect(LeafspanIgnoreRules.load(fromWorkspaceRoot: tempRoot, fileManager: fm) == .default)
        try fm.removeItem(at: placeholder)

        // 6. UTF-8 BOM encoded .leafspanignore loads properly.
        let bomData = LeafspanTextEncodingPolicy.encode("*.cache\n", preservingLineEnding: .crlf, encoding: .utf8BOM)
        try bomData.write(to: ignoreURL)
        let bomLoaded = LeafspanIgnoreRules.load(fromWorkspaceRoot: tempRoot, fileManager: fm)
        #expect(bomLoaded.isIgnored(relativePath: "a.cache", isDirectory: false))

        // 7. UTF-16LE encoded .leafspanignore loads properly.
        let utf16Data = LeafspanTextEncodingPolicy.encode("*.scratch\n", preservingLineEnding: .lf, encoding: .utf16LittleEndian)
        try utf16Data.write(to: ignoreURL)
        let utf16Loaded = LeafspanIgnoreRules.load(fromWorkspaceRoot: tempRoot, fileManager: fm)
        #expect(utf16Loaded.isIgnored(relativePath: "a.scratch", isDirectory: false))
    }
}
