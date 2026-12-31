import AppKit
import Foundation
import SwiftUI
import XCTest
@testable import PKSNotes

final class CommunityThemeTests: XCTestCase {
    private var sampleURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Examples/quiet-study.leafspan-theme")
    }

    func testImportPreviewTokensExportAndDelete() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = CommunityThemeStore(directory: root.appendingPathComponent("Themes"))
        let theme = try store.importFile(sampleURL)

        XCTAssertEqual(theme.id, "quiet-study")
        XCTAssertEqual(theme.name, "Quiet Study")
        XCTAssertEqual(store.installed(), [theme])
        XCTAssertEqual(store.load(id: theme.id), theme)
        XCTAssertEqual(NotesTheme.community(theme).rawValue, "community:quiet-study")
        XCTAssertEqual(NotesTheme.community(theme).typography.pageWidth, 730)
        XCTAssertEqual(NotesTheme.community(theme).quoteRuleWidth, 2)
        XCTAssertTrue(NotesTheme.community(theme).quoteItalic)

        let exported = root.appendingPathComponent("export.leafspan-theme")
        try store.export(theme, to: exported)
        XCTAssertEqual(try Data(contentsOf: exported), try Data(contentsOf: sampleURL))

        XCTAssertThrowsError(try store.importFile(sampleURL)) { error in
            XCTAssertEqual(error as? CommunityThemeError, .duplicate)
        }
        try store.delete(id: theme.id)
        XCTAssertNil(store.load(id: theme.id))
        XCTAssertEqual(store.installed(), [])
    }

    func testRejectsUnsupportedDataUnsafeIDsAndUnusableContrast() throws {
        let raw = try Data(contentsOf: sampleURL)
        XCTAssertEqual(try CommunityThemeStore.decode(raw).id, "quiet-study")
        let original = try XCTUnwrap(JSONSerialization.jsonObject(with: raw) as? [String: Any])

        func rejects(_ change: (inout [String: Any]) -> Void) {
            var modified = original
            change(&modified)
            let data = try! JSONSerialization.data(withJSONObject: modified)
            XCTAssertThrowsError(try CommunityThemeStore.decode(data))
        }

        rejects { $0["formatVersion"] = 999 }
        rejects { $0["id"] = "../escape" }
        rejects { $0["assets"] = ["../../unsafe"] }
        rejects { $0["name"] = "\n" }
        rejects {
            var palette = $0["colors"] as! [String: Any]
            palette["ink"] = ["light": "#FFFFFF", "dark": "#000000"]
            $0["colors"] = palette
        }
        rejects {
            var typography = $0["typography"] as! [String: Any]
            typography["bodySize"] = -42
            $0["typography"] = typography
        }
        XCTAssertThrowsError(try CommunityThemeStore.decode(Data(repeating: 65, count: 65_537)))
        XCTAssertNil(CommunityThemeStore(directory: FileManager.default.temporaryDirectory).load(id: "../escape"))
        XCTAssertEqual(NotesTheme.restored("community:missing-package"), .leafspan)
        XCTAssertEqual(NotesTheme.allCases.count, 14)
        XCTAssertEqual(NotesTheme.allCases.first, .leafspan)
        XCTAssertEqual(NotesTheme.lapis.heading2RuleStyle, .accentBar)
        XCTAssertEqual(NotesTheme.newsprint.heading2RuleStyle, .underlined)
        XCTAssertEqual(NotesTheme.matcha.heading2RuleStyle, .underlined)
        XCTAssertEqual(NotesTheme.leafspan.heading2RuleStyle, .underlined)
    }

    func testRejectsSymbolicLinkAndDirectoryInputs() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = CommunityThemeStore(directory: root.appendingPathComponent("Themes"))
        let symlink = root.appendingPathComponent("linked.leafspan-theme")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: sampleURL)
        XCTAssertThrowsError(try store.importFile(symlink))
        let directory = root.appendingPathComponent("folder.leafspan-theme", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        XCTAssertThrowsError(try store.importFile(directory))
    }

    func testCommunityPaletteRespectsLightDarkContrast() throws {
        let theme = try CommunityThemeStore.decode(Data(contentsOf: sampleURL))
        let colors = theme.colors
        XCTAssertTrue(colors.isValid)
        XCTAssertGreaterThanOrEqual(
            CommunityReadingTheme.ColorPair.contrast(colors.canvas.light, colors.ink.light), 4.5
        )
        XCTAssertGreaterThanOrEqual(
            CommunityReadingTheme.ColorPair.contrast(colors.canvas.dark, colors.ink.dark), 4.5
        )
    }

    func testAllBuiltInThemesExportValidV2StarterPackages() throws {
        for preset in NotesTheme.allCases {
            let exported = preset.exportStarterPackage()
            XCTAssertEqual(exported.formatVersion, 2)
            XCTAssertNil(exported.validationError(), "Preset \(preset.rawValue) starter template failed validation: \(exported.validationError() ?? "")")
            let data = try JSONEncoder().encode(exported)
            let decoded = try CommunityThemeStore.decode(data)
            XCTAssertEqual(decoded.id, exported.id)
            XCTAssertNotNil(decoded.chrome)
            XCTAssertNotNil(decoded.syntax)
        }
    }

    func testSyntaxHighlighterColorsKeywordsStringsCommentsAndNumbers() {
        let palette = NotesTheme.tokyoNight.syntaxPalette
        let sample = """
        // Greeting helper
        func greet(count: Int) -> String {
            return "Hello \\(count)" + String(42)
        }
        """
        let highlighted = LeafspanCodeSyntaxHighlighter.highlightAttributed(sample, language: "swift", palette: palette)
        XCTAssertEqual(String(highlighted.characters), sample)
        let runs = Array(highlighted.runs)
        XCTAssertTrue(runs.contains(where: { $0.foregroundColor == palette.comment }))
        XCTAssertTrue(runs.contains(where: { $0.foregroundColor == palette.keyword }))
        XCTAssertTrue(runs.contains(where: { $0.foregroundColor == palette.string }))
        XCTAssertTrue(runs.contains(where: { $0.foregroundColor == palette.number }))
    }

    func testThemeImportRejectsEvictedPlaceholderAndDanglingSymlink() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CommunityThemePlaceholder-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let store = CommunityThemeStore(directory: directory)
        let theme = try CommunityThemeStore.decode(Data(contentsOf: sampleURL))
        let target = directory.appendingPathComponent("\(theme.id).leafspan-theme")

        let placeholder = directory.appendingPathComponent(".\(target.lastPathComponent).icloud")
        try Data("placeholder".utf8).write(to: placeholder)
        XCTAssertThrowsError(try store.importFile(sampleURL))
        XCTAssertTrue(FileManager.default.fileExists(atPath: placeholder.path))

        try FileManager.default.removeItem(at: placeholder)
        try FileManager.default.createSymbolicLink(
            at: target,
            withDestinationURL: directory.appendingPathComponent("missing-theme.json")
        )
        XCTAssertThrowsError(try store.importFile(sampleURL))
    }

    func testImportTyporaCSSHandlesBOMDistinctCJKIDsReportAndInvalidCSSFileError() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("pks-macos-typora-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let store = CommunityThemeStore(directory: root.appendingPathComponent("Themes", isDirectory: true))
        let bom = Data([0xEF, 0xBB, 0xBF])
        let css1 = """
        @charset "UTF-8";
        :root { --BgColor: #fafbfd; --TextColor: #263242; --PrimaryColor: #2f5f98; }
        body { background-color: var(--BgColor); color: var(--TextColor); }
        h2 { border-left: 4px solid rgba(47, 95, 152, 0.85); color: var(--PrimaryColor); }
        @font-face { font-family: "Custom"; src: url("x.woff2"); }
        """
        let url1 = root.appendingPathComponent("青玉.css")
        try (bom + Data(css1.utf8)).write(to: url1)

        let css2 = """
        :root { --bg-color: #fbf8f1; --text-color: #2c2a25; --primary-color: #4a6b53; }
        body { background-color: var(--bg-color); color: var(--text-color); }
        """
        let url2 = root.appendingPathComponent("墨韵.css")
        try Data(css2.utf8).write(to: url2)

        let r1 = try store.importTyporaCSS(url1)
        let r2 = try store.importTyporaCSS(url2)

        XCTAssertNotEqual(r1.theme.id, r2.theme.id)
        XCTAssertNotEqual(r1.theme.id, "typora")
        XCTAssertFalse(r1.mappedRules.isEmpty)
        XCTAssertTrue(r1.skippedRules.contains(where: { $0.contains("@font-face") }))
        XCTAssertEqual(store.installed().count, 2)

        let badExt = root.appendingPathComponent("notes.txt")
        try Data("body {}".utf8).write(to: badExt)
        XCTAssertThrowsError(try store.importTyporaCSS(badExt)) { error in
            XCTAssertEqual(error as? CommunityThemeError, .invalidCSSFile)
            XCTAssertTrue(error.localizedDescription.contains("128 KB"))
        }
    }

    func testCuratedGalleryPartitionCustomFontFallbackAndHeadingTransform() throws {
        XCTAssertEqual(NotesTheme.curatedCases.count, 8)
        XCTAssertEqual(NotesTheme.classicCases.count, 6)
        XCTAssertEqual(Set(NotesTheme.curatedCases.map(\.rawValue)).union(NotesTheme.classicCases.map(\.rawValue)), Set(NotesTheme.allCases.map(\.rawValue)))
        XCTAssertTrue(Set(NotesTheme.curatedCases.map(\.rawValue)).isDisjoint(with: Set(NotesTheme.classicCases.map(\.rawValue))))

        XCTAssertEqual(NotesTheme.newsprint.heading1RuleStyle, .underlined)
        XCTAssertEqual(NotesTheme.nord.heading2RuleStyle, .accentBar)

        XCTAssertNotNil(NotesTheme.resolvedCustomFontName("Helvetica"))
        XCTAssertNil(NotesTheme.resolvedCustomFontName("NonExistentLeafspanFontXYZ"))
        XCTAssertNil(NotesTheme.resolvedCustomFontName("   "))

        XCTAssertEqual(
            NotesTheme.leafspan.chromeToolbarSurface(for: .light, tintsChrome: false),
            NotesGeometry.secondaryToolbarSurface(for: .light)
        )

        let raw = try Data(contentsOf: sampleURL)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: raw) as? [String: Any])
        var typo = try XCTUnwrap(json["typography"] as? [String: Any])
        typo["headingTransform"] = "uppercase"
        typo["headingFontName"] = "Helvetica"
        typo["headingLetterSpacing"] = 0.04
        json["typography"] = typo
        let validData = try JSONSerialization.data(withJSONObject: json)
        let decoded = try CommunityThemeStore.decode(validData)
        let community = NotesTheme.community(decoded)
        XCTAssertEqual(community.headingTransform, .uppercase)
        XCTAssertEqual(community.headingFontName, "Helvetica")
        XCTAssertEqual(community.headingLetterSpacing, 0.04, accuracy: 0.0001)

        typo["headingTransform"] = "invalid-transform"
        json["typography"] = typo
        let invalidData = try JSONSerialization.data(withJSONObject: json)
        XCTAssertThrowsError(try CommunityThemeStore.decode(invalidData))
    }

    func testV3BodyLetterSpacingInlineCodeBorderAndLinkUnderlinePolicyFlowToLiveAndPreview() throws {
        let raw = try Data(contentsOf: sampleURL)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: raw) as? [String: Any])
        var typo = try XCTUnwrap(json["typography"] as? [String: Any])
        typo["bodyLetterSpacing"] = 0.03
        json["typography"] = typo

        var blocks = try XCTUnwrap(json["blocks"] as? [String: Any])
        blocks["inlineCodeBorder"] = ["light": "#C0CBD8", "dark": "#3E4B5B"]
        blocks["linkUnderlinePolicy"] = "always"
        json["blocks"] = blocks

        let data = try JSONSerialization.data(withJSONObject: json)
        let decoded = try CommunityThemeStore.decode(data)
        let theme = NotesTheme.community(decoded)

        XCTAssertEqual(theme.bodyLetterSpacing, 0.03, accuracy: 0.0001)
        XCTAssertNotNil(theme.inlineCodeBorder)
        XCTAssertEqual(theme.linkUnderlinePolicy, .always)

        let liveTheme = LiveMarkdownCoordinatorSupport.makeLiveTheme(theme, fontSize: 16, lineSpacing: 6)
        XCTAssertEqual(liveTheme.bodyLetterSpacing, 0.03, accuracy: 0.0001)
        XCTAssertNotNil(liveTheme.inlineCodeBorderColor)
        XCTAssertEqual(liveTheme.linkUnderlinePolicy, .always)
        XCTAssertFalse(liveTheme.calmInternalLinks)

        let storage = NSTextStorage(string: "Body text with `code` and [Doc](other.md) and [Web](https://example.com)")
        MacLiveMarkdownStyler.applyLiveStyling(
            to: storage,
            selection: NSRange(location: storage.length, length: 0),
            theme: liveTheme,
            isFocused: false
        )
        let bodyKern = storage.attribute(.kern, at: 0, effectiveRange: nil) as? CGFloat
        XCTAssertEqual(bodyKern ?? 0, 0.03 * 16, accuracy: 0.01)

        let codeIdx = (storage.string as NSString).range(of: "code").location
        XCTAssertNotNil(storage.attribute(.leafspanInlineCodeBorder, at: codeIdx, effectiveRange: nil))

        let internalAttrs = LiveMarkdownLinkStyleHelper.attributes(forURLString: "other.md", theme: liveTheme)
        XCTAssertEqual(internalAttrs[.underlineStyle] as? Int, NSUnderlineStyle.single.rawValue)

        let previewAttr = try XCTUnwrap(
            MarkdownPreviewLinkRenderer.attributedString(
                fromMarkdown: "See [Doc](other.md) and [Web](https://example.com)",
                theme: theme,
                bodySize: 16
            )
        )
        let linkRuns = previewAttr.runs.filter { $0.link != nil }
        XCTAssertEqual(linkRuns.count, 2)
        XCTAssertTrue(linkRuns.allSatisfy { $0.underlineStyle != nil })

        // Verify .none suppresses external & internal underlines
        blocks["linkUnderlinePolicy"] = "none"
        json["blocks"] = blocks
        let noneTheme = NotesTheme.community(try CommunityThemeStore.decode(try JSONSerialization.data(withJSONObject: json)))
        let noneLive = LiveMarkdownCoordinatorSupport.makeLiveTheme(noneTheme, fontSize: 16, lineSpacing: 6)
        let noneExternalAttrs = LiveMarkdownLinkStyleHelper.attributes(forURLString: "https://example.com", theme: noneLive)
        XCTAssertNil(noneExternalAttrs[.underlineStyle])
    }

    func testResolvedBodyFontAndReadPreviewListMarkerColorParity() throws {
        let raw = try Data(contentsOf: sampleURL)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: raw) as? [String: Any])
        var typo = try XCTUnwrap(json["typography"] as? [String: Any])
        typo["bodyFontName"] = "Helvetica"
        json["typography"] = typo

        var blocks = try XCTUnwrap(json["blocks"] as? [String: Any])
        blocks["listMarkerColor"] = ["light": "#2F5F98", "dark": "#7FB2F0"]
        json["blocks"] = blocks

        let decoded = try CommunityThemeStore.decode(try JSONSerialization.data(withJSONObject: json))
        let customTheme = NotesTheme.community(decoded)
        XCTAssertEqual(customTheme.bodyFontName, "Helvetica")
        XCTAssertEqual(customTheme.resolvedBodyFont(size: 16), .custom("Helvetica", size: 16))

        typo["bodyFontName"] = "NonExistentLeafspanFontXYZ"
        json["typography"] = typo
        let fallbackTheme = NotesTheme.community(try CommunityThemeStore.decode(try JSONSerialization.data(withJSONObject: json)))
        XCTAssertNil(fallbackTheme.bodyFontName)
        XCTAssertEqual(fallbackTheme.resolvedBodyFont(size: 16), .system(size: 16, design: fallbackTheme.typography.design))

        func srgbComponents(_ color: NSColor, appearance name: NSAppearance.Name) -> (CGFloat, CGFloat, CGFloat, CGFloat)? {
            var resolved: NSColor?
            NSAppearance(named: name)?.performAsCurrentDrawingAppearance {
                resolved = color.usingColorSpace(.sRGB)
            }
            guard let c = resolved else { return nil }
            return (c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent)
        }

        let liveTheme = LiveMarkdownCoordinatorSupport.makeLiveTheme(customTheme, fontSize: 16, lineSpacing: 6)
        let liveMarker = try XCTUnwrap(liveTheme.listMarkerColor)
        let expectedMarker = NSColor(customTheme.listMarkerColor)
        let bullet1 = NSColor(customTheme.bulletMarkerColor(forLevel: 1))
        let bullet2 = NSColor(customTheme.bulletMarkerColor(forLevel: 2))
        let bullet3 = NSColor(customTheme.bulletMarkerColor(forLevel: 3))

        for appearanceName in [NSAppearance.Name.aqua, .darkAqua] {
            let liveRGBA = try XCTUnwrap(srgbComponents(liveMarker, appearance: appearanceName))
            let expectedRGBA = try XCTUnwrap(srgbComponents(expectedMarker, appearance: appearanceName))
            let b1RGBA = try XCTUnwrap(srgbComponents(bullet1, appearance: appearanceName))
            let b2RGBA = try XCTUnwrap(srgbComponents(bullet2, appearance: appearanceName))
            let b3RGBA = try XCTUnwrap(srgbComponents(bullet3, appearance: appearanceName))

            XCTAssertEqual(liveRGBA.0, expectedRGBA.0, accuracy: 0.01)
            XCTAssertEqual(liveRGBA.1, expectedRGBA.1, accuracy: 0.01)
            XCTAssertEqual(liveRGBA.2, expectedRGBA.2, accuracy: 0.01)
            XCTAssertEqual(liveRGBA.3, expectedRGBA.3, accuracy: 0.01)
            XCTAssertEqual(b1RGBA.0, expectedRGBA.0, accuracy: 0.01)
            XCTAssertEqual(b2RGBA.0, expectedRGBA.0, accuracy: 0.01)
            XCTAssertEqual(b3RGBA.3, expectedRGBA.3 * 0.85, accuracy: 0.01)
        }
    }

    func testImportSupportsJSONExtensionAndBOMEncodingsWhileRejectingNULPayloads() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("pks-macos-json-bom-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let store = CommunityThemeStore(directory: root.appendingPathComponent("Themes", isDirectory: true))
        let rawData = try Data(contentsOf: sampleURL)
        var jsonObj = try XCTUnwrap(JSONSerialization.jsonObject(with: rawData) as? [String: Any])

        // 1. Plain .json file import succeeds and is persisted as .leafspan-theme
        jsonObj["id"] = "json-imported"
        jsonObj["name"] = "JSON Imported"
        let jsonData = try JSONSerialization.data(withJSONObject: jsonObj)
        let jsonURL = root.appendingPathComponent("json-imported.json")
        try jsonData.write(to: jsonURL)

        let importedJSON = try store.importFile(jsonURL)
        XCTAssertEqual(importedJSON.id, "json-imported")
        XCTAssertEqual(store.load(id: "json-imported")?.name, "JSON Imported")

        // 2. UTF-8 BOM .json import succeeds
        jsonObj["id"] = "utf8-bom-json"
        jsonObj["name"] = "UTF8 BOM JSON"
        let utf8BOMData = Data([0xEF, 0xBB, 0xBF]) + (try JSONSerialization.data(withJSONObject: jsonObj))
        let utf8BOMURL = root.appendingPathComponent("utf8-bom.json")
        try utf8BOMData.write(to: utf8BOMURL)

        let importedUTF8BOM = try store.importFile(utf8BOMURL)
        XCTAssertEqual(importedUTF8BOM.id, "utf8-bom-json")
        XCTAssertEqual(store.load(id: "utf8-bom-json")?.name, "UTF8 BOM JSON")

        // 3. UTF-16LE BOM .leafspan-theme import succeeds and normalizes on disk
        jsonObj["id"] = "utf16-bom-theme"
        jsonObj["name"] = "UTF16 BOM Theme"
        let utf16Text = try XCTUnwrap(String(data: JSONSerialization.data(withJSONObject: jsonObj), encoding: .utf8))
        var utf16Payload = Data([0xFF, 0xFE])
        for unit in utf16Text.utf16 {
            utf16Payload.append(UInt8(unit & 0xFF))
            utf16Payload.append(UInt8((unit >> 8) & 0xFF))
        }
        let utf16URL = root.appendingPathComponent("utf16-bom.leafspan-theme")
        try utf16Payload.write(to: utf16URL)

        let importedUTF16 = try store.importFile(utf16URL)
        XCTAssertEqual(importedUTF16.id, "utf16-bom-theme")
        XCTAssertEqual(store.load(id: "utf16-bom-theme")?.name, "UTF16 BOM Theme")

        // 4. Rejects unsupported extensions and NUL-corrupted non-BOM JSON data
        let txtURL = root.appendingPathComponent("bad-ext.txt")
        try jsonData.write(to: txtURL)
        XCTAssertThrowsError(try store.importFile(txtURL)) { error in
            XCTAssertEqual(error as? CommunityThemeError, .invalidFile)
        }
        var nulData = jsonData
        nulData.append(0x00)
        XCTAssertThrowsError(try CommunityThemeStore.decode(nulData)) { error in
            XCTAssertEqual(error as? CommunityThemeError, .invalidTheme)
        }
    }

    func testLiveSelectionChangePreservesBodyLetterSpacingAndIsolatesHeadingsAndCode() throws {
        let raw = try Data(contentsOf: sampleURL)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: raw) as? [String: Any])
        var typo = try XCTUnwrap(json["typography"] as? [String: Any])
        typo["bodyFontName"] = "Helvetica"
        typo["bodyLetterSpacing"] = 0.03
        typo["headingLetterSpacing"] = 0.0
        json["typography"] = typo

        let data = try JSONSerialization.data(withJSONObject: json)
        let decoded = try CommunityThemeStore.decode(data)
        let liveTheme = LiveMarkdownCoordinatorSupport.makeLiveTheme(
            NotesTheme.community(decoded),
            fontSize: 16,
            lineSpacing: 6
        )

        let source = """
        # Heading One
        First line with `inline` code
        Second line prose
        ```swift
        let x = 1
        ```
        [^1]: Footnote body
        """
        let ns = source as NSString
        let line1Sel = NSRange(location: ns.range(of: "First").location, length: 0)
        let line2Sel = NSRange(location: ns.range(of: "Second").location, length: 0)

        let storage = NSTextStorage(string: source)
        let styled = try XCTUnwrap(
            MacLiveMarkdownStyler.applyLiveStyling(
                to: storage,
                selection: line1Sel,
                theme: liveTheme,
                isFocused: true
            )
        )

        // Headings with headingLetterSpacing == 0 and code blocks/inline code must not inherit bodyLetterSpacing.
        let headingKern = storage.attribute(.kern, at: ns.range(of: "Heading One").location, effectiveRange: nil) as? CGFloat
        XCTAssertEqual(headingKern ?? 0, 0, accuracy: 0.001)
        let inlineCodeKern = storage.attribute(.kern, at: ns.range(of: "inline").location, effectiveRange: nil) as? CGFloat
        XCTAssertEqual(inlineCodeKern ?? 0, 0, accuracy: 0.001)
        let codeBlockKern = storage.attribute(.kern, at: ns.range(of: "let x = 1").location, effectiveRange: nil) as? CGFloat
        XCTAssertEqual(codeBlockKern ?? 0, 0, accuracy: 0.001)

        // Footnote body preserves custom bodyFontName.
        let fnFont = storage.attribute(.font, at: ns.range(of: "Footnote body").location, effectiveRange: nil) as? NSFont
        XCTAssertEqual(fnFont?.familyName, "Helvetica")

        // Moving cursor between lines must preserve bodyLetterSpacing (.kern) on both the old and new active lines.
        let handled = MacLiveMarkdownStyler.applySelectionChangeStyling(
            to: storage,
            document: styled.document,
            oldSelection: line1Sel,
            oldIsFocused: true,
            newSelection: line2Sel,
            newIsFocused: true,
            theme: liveTheme
        )
        XCTAssertTrue(handled)

        let oldLineKern = storage.attribute(.kern, at: ns.range(of: "First").location, effectiveRange: nil) as? CGFloat
        let newLineKern = storage.attribute(.kern, at: ns.range(of: "Second").location, effectiveRange: nil) as? CGFloat
        XCTAssertEqual(oldLineKern ?? 0, 0.03 * 16, accuracy: 0.01)
        XCTAssertEqual(newLineKern ?? 0, 0.03 * 16, accuracy: 0.01)
    }

    func testExportStarterWritesUninstalledPresetPackageWhileExportStillRequiresInstalledFile() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("pks-starter-export-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let store = CommunityThemeStore(directory: root.appendingPathComponent("Themes", isDirectory: true))
        let starter = NotesTheme.lapis.exportStarterPackage()
        let outURL = root.appendingPathComponent("lapis-starter.leafspan-theme")

        // Strict store.export rejects uninstalled starter templates.
        XCTAssertThrowsError(try store.export(starter, to: outURL)) { error in
            XCTAssertEqual(error as? CommunityThemeError, .missing)
        }

        // exportStarter encodes and writes any valid starter package directly.
        try store.exportStarter(starter, to: outURL)
        let decoded = try CommunityThemeStore.decode(Data(contentsOf: outURL))
        XCTAssertEqual(decoded.id, "custom-lapis")
        XCTAssertEqual(decoded.colors.canvas.light, "#FAFBFD")
        XCTAssertEqual(decoded.colors.link.light, "#2F5F98")

        // Built-in midnight & graphite export their true palettes instead of paper fallback.
        XCTAssertEqual(NotesTheme.midnight.exportStarterPackage().colors.canvas.light, "#F6F8FA")
        XCTAssertEqual(NotesTheme.graphite.exportStarterPackage().colors.canvas.dark, "#202123")
    }

    func testSharedExportThemePreservesBuiltInV3TokensAndCommunityThemeFields() throws {
        let lapisExport = NotesTheme.lapis.sharedExportTheme
        XCTAssertNil(lapisExport.validationError())
        XCTAssertEqual(lapisExport.colors.canvas.light, "#FAFBFD")
        XCTAssertEqual(lapisExport.blocks.heading2RuleStyle, "accentBar")
        XCTAssertEqual(lapisExport.blocks.headingColor?.light, "#214A7B")
        XCTAssertEqual(lapisExport.blocks.inlineCodeColor?.light, "#245085")
        XCTAssertNotNil(lapisExport.blocks.blockquoteBackground)

        let newsprintExport = NotesTheme.newsprint.sharedExportTheme
        XCTAssertNil(newsprintExport.validationError())
        XCTAssertEqual(newsprintExport.blocks.heading1RuleStyle, "underlined")
        XCTAssertEqual(newsprintExport.blocks.heading2RuleStyle, "underlined")
        XCTAssertTrue(newsprintExport.blocks.quoteItalic)

        var json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: sampleURL)) as? [String: Any]
        )
        json["formatVersion"] = 3
        var typo = try XCTUnwrap(json["typography"] as? [String: Any])
        typo["bodyLetterSpacing"] = 0.04
        typo["heading1Alignment"] = "center"
        json["typography"] = typo
        var blocks = try XCTUnwrap(json["blocks"] as? [String: Any])
        blocks["heading2RuleStyle"] = "accentBar"
        blocks["linkUnderlinePolicy"] = "hoverOnly"
        blocks["inlineCodeBorder"] = ["light": "#CBD5E1", "dark": "#334155"]
        json["blocks"] = blocks

        let decoded = try CommunityThemeStore.decode(JSONSerialization.data(withJSONObject: json))
        let shared = NotesTheme.community(decoded).sharedExportTheme
        XCTAssertEqual(shared.formatVersion, 3)
        XCTAssertEqual(shared.typography.bodyLetterSpacing, 0.04)
        XCTAssertEqual(shared.typography.heading1Alignment, "center")
        XCTAssertEqual(shared.blocks.heading2RuleStyle, "accentBar")
        XCTAssertEqual(shared.blocks.linkUnderlinePolicy, "hoverOnly")
        XCTAssertEqual(shared.blocks.inlineCodeBorder?.light, "#CBD5E1")
    }

    func testV3Heading4To6ScalesResolvedHeadingFontAndLiveStylingParity() throws {
        // Built-in presets expose legible monotonic H4-H6 scales (>= 1.0) and export them in sharedExportTheme.
        for preset in NotesTheme.allCases {
            XCTAssertEqual(preset.heading4Scale, 1.08, accuracy: 0.0001)
            XCTAssertEqual(preset.heading5Scale, 1.02, accuracy: 0.0001)
            XCTAssertEqual(preset.heading6Scale, 1.00, accuracy: 0.0001)
            let exported = preset.sharedExportTheme
            XCTAssertEqual(exported.typography.heading4 ?? 0, 1.08, accuracy: 0.0001)
            XCTAssertEqual(exported.typography.heading5 ?? 0, 1.02, accuracy: 0.0001)
            XCTAssertEqual(exported.typography.heading6 ?? 0, 1.00, accuracy: 0.0001)
        }

        // Custom v3 heading4/5/6 + headingFontName + codeFontName propagate to NotesTheme & Live Editor.
        var json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: sampleURL)) as? [String: Any]
        )
        json["formatVersion"] = 3
        var typo = try XCTUnwrap(json["typography"] as? [String: Any])
        typo["headingFontName"] = "Georgia"
        typo["codeFontName"] = "Menlo"
        typo["heading4"] = 1.16
        typo["heading5"] = 1.09
        typo["heading6"] = 0.96
        json["typography"] = typo

        let decoded = try CommunityThemeStore.decode(JSONSerialization.data(withJSONObject: json))
        let theme = NotesTheme.community(decoded)
        XCTAssertEqual(theme.heading4Scale, 1.16, accuracy: 0.0001)
        XCTAssertEqual(theme.heading5Scale, 1.09, accuracy: 0.0001)
        XCTAssertEqual(theme.heading6Scale, 0.96, accuracy: 0.0001)
        XCTAssertEqual(theme.resolvedHeadingFont(size: 18, weight: .bold), .custom("Georgia", size: 18).weight(.bold))

        let liveTheme = LiveMarkdownCoordinatorSupport.makeLiveTheme(theme, fontSize: 16, lineSpacing: 6)
        XCTAssertEqual(liveTheme.heading4Scale, 1.16, accuracy: 0.0001)
        XCTAssertEqual(liveTheme.heading5Scale, 1.09, accuracy: 0.0001)
        XCTAssertEqual(liveTheme.heading6Scale, 0.96, accuracy: 0.0001)
        XCTAssertEqual(liveTheme.codeFontName, "Menlo")

        let source = "#### Level Four\n##### Level Five\n###### Level Six"
        let ns = source as NSString
        let storage = NSTextStorage(string: source)
        MacLiveMarkdownStyler.applyLiveStyling(
            to: storage,
            selection: NSRange(location: storage.length, length: 0),
            theme: liveTheme,
            isFocused: false
        )
        let h4Font = storage.attribute(.font, at: ns.range(of: "Level Four").location, effectiveRange: nil) as? NSFont
        let h5Font = storage.attribute(.font, at: ns.range(of: "Level Five").location, effectiveRange: nil) as? NSFont
        let h6Font = storage.attribute(.font, at: ns.range(of: "Level Six").location, effectiveRange: nil) as? NSFont
        XCTAssertEqual(h4Font?.pointSize ?? 0, (16 * 1.16).rounded(), accuracy: 0.01)
        XCTAssertEqual(h5Font?.pointSize ?? 0, (16 * 1.09).rounded(), accuracy: 0.01)
        XCTAssertEqual(h6Font?.pointSize ?? 0, (16 * 0.96).rounded(), accuracy: 0.01)
        XCTAssertEqual(h4Font?.familyName, "Georgia")
    }

    func testReadPreviewLinkRendererAppliesCodeFontInlineCodeColorAndInvalidatesCacheOnReimport() throws {
        func assertColorsMatch(_ lhs: Color?, _ rhs: Color?, file: StaticString = #filePath, line: UInt = #line) throws {
            let lColor = NSColor(try XCTUnwrap(lhs, file: file, line: line))
            let rColor = NSColor(try XCTUnwrap(rhs, file: file, line: line))
            for appearanceName in [NSAppearance.Name.aqua, .darkAqua] {
                var lResolved: NSColor?
                var rResolved: NSColor?
                NSAppearance(named: appearanceName)?.performAsCurrentDrawingAppearance {
                    lResolved = lColor.usingColorSpace(.sRGB)
                    rResolved = rColor.usingColorSpace(.sRGB)
                }
                let l = try XCTUnwrap(lResolved, file: file, line: line)
                let r = try XCTUnwrap(rResolved, file: file, line: line)
                XCTAssertEqual(l.redComponent, r.redComponent, accuracy: 0.01, file: file, line: line)
                XCTAssertEqual(l.greenComponent, r.greenComponent, accuracy: 0.01, file: file, line: line)
                XCTAssertEqual(l.blueComponent, r.blueComponent, accuracy: 0.01, file: file, line: line)
                XCTAssertEqual(l.alphaComponent, r.alphaComponent, accuracy: 0.01, file: file, line: line)
            }
        }

        let raw = try Data(contentsOf: sampleURL)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: raw) as? [String: Any])
        json["formatVersion"] = 3
        var typo = try XCTUnwrap(json["typography"] as? [String: Any])
        typo["codeFontName"] = "Menlo"
        json["typography"] = typo

        var blocks = try XCTUnwrap(json["blocks"] as? [String: Any])
        blocks["inlineCodeColor"] = ["light": "#245085", "dark": "#93C5FD"]
        blocks["linkUnderlinePolicy"] = "always"
        json["blocks"] = blocks

        let firstTheme = NotesTheme.community(try CommunityThemeStore.decode(try JSONSerialization.data(withJSONObject: json)))
        let sampleMarkdown = "See `config.json` and [`api()`](https://example.com) in [Docs](https://example.com)"
        let firstAttr = try XCTUnwrap(
            MarkdownPreviewLinkRenderer.attributedString(
                fromMarkdown: sampleMarkdown,
                theme: firstTheme,
                bodySize: 16
            )
        )

        let codeOnlyRun = try XCTUnwrap(firstAttr.runs.first { run in
            String(firstAttr[run.range].characters) == "config.json"
        })
        try assertColorsMatch(codeOnlyRun.foregroundColor, firstTheme.inlineCodeColor)
        XCTAssertEqual(codeOnlyRun.font, NotesThemeInlineStyling.resolvedCodeFont(for: firstTheme, size: 16 * firstTheme.inlineCodeScale, weight: .regular))
        try assertColorsMatch(codeOnlyRun.backgroundColor, firstTheme.codeBackground)

        let codeLinkRun = try XCTUnwrap(firstAttr.runs.first { run in
            String(firstAttr[run.range].characters) == "api()"
        })
        try assertColorsMatch(codeLinkRun.foregroundColor, firstTheme.linkColor)
        XCTAssertNotNil(codeLinkRun.underlineStyle)

        // Updating tokens under the same community theme id must not return stale cached AttributedString.
        blocks["linkUnderlinePolicy"] = "none"
        blocks["inlineCodeColor"] = ["light": "#8A3B12", "dark": "#F1BD99"]
        json["blocks"] = blocks
        let updatedTheme = NotesTheme.community(try CommunityThemeStore.decode(try JSONSerialization.data(withJSONObject: json)))
        XCTAssertEqual(updatedTheme.rawValue, firstTheme.rawValue)
        XCTAssertNotEqual(NotesThemeInlineStyling.cacheKey(for: updatedTheme), NotesThemeInlineStyling.cacheKey(for: firstTheme))

        let updatedAttr = try XCTUnwrap(
            MarkdownPreviewLinkRenderer.attributedString(
                fromMarkdown: sampleMarkdown,
                theme: updatedTheme,
                bodySize: 16
            )
        )
        let updatedCodeRun = try XCTUnwrap(updatedAttr.runs.first { run in
            String(updatedAttr[run.range].characters) == "config.json"
        })
        try assertColorsMatch(updatedCodeRun.foregroundColor, updatedTheme.inlineCodeColor)
        let updatedLinkRuns = updatedAttr.runs.filter { $0.link != nil }
        XCTAssertEqual(updatedLinkRuns.count, 2)
        XCTAssertTrue(updatedLinkRuns.allSatisfy { $0.underlineStyle == nil })

        let cellAttr = MacLiveInlineTableFormatter.attributedCell("`key` [link](https://example.com)", isHeader: false, theme: updatedTheme)
        let cellCodeRun = try XCTUnwrap(cellAttr.runs.first { run in
            String(cellAttr[run.range].characters) == "key"
        })
        try assertColorsMatch(cellCodeRun.foregroundColor, updatedTheme.inlineCodeColor)
        XCTAssertEqual(cellCodeRun.font, NotesThemeInlineStyling.resolvedCodeFont(for: updatedTheme, size: 12, weight: .regular))
    }

    func testV3InlineCodeScaleCodeBlockScaleCodeCornerAndQuoteOpacityFlowToLiveEditor() throws {
        let raw = try Data(contentsOf: sampleURL)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: raw) as? [String: Any])
        json["formatVersion"] = 3

        var typo = try XCTUnwrap(json["typography"] as? [String: Any])
        typo["codeFontName"] = "Menlo"
        typo["codePadding"] = 20
        typo["codeCorner"] = 13
        json["typography"] = typo

        var blocks = try XCTUnwrap(json["blocks"] as? [String: Any])
        blocks["inlineCodeScale"] = 0.78
        blocks["codeBlockScale"] = 0.80
        blocks["quoteOpacity"] = 0.64
        json["blocks"] = blocks

        let decoded = try CommunityThemeStore.decode(try JSONSerialization.data(withJSONObject: json))
        let theme = NotesTheme.community(decoded)
        let liveTheme = LiveMarkdownCoordinatorSupport.makeLiveTheme(theme, fontSize: 20, lineSpacing: 6)

        XCTAssertEqual(liveTheme.inlineCodeScale, 0.78, accuracy: 0.001)
        XCTAssertEqual(liveTheme.codeBlockScale, 0.80, accuracy: 0.001)
        XCTAssertEqual(liveTheme.codePadding, 20, accuracy: 0.001)
        XCTAssertEqual(liveTheme.codeCorner, 13, accuracy: 0.001)

        var expectedQuoteAlpha: CGFloat = 0
        NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance {
            expectedQuoteAlpha = liveTheme.blockquoteTextColor.usingColorSpace(.sRGB)?.alphaComponent ?? 0
        }
        XCTAssertEqual(expectedQuoteAlpha, 0.64, accuracy: 0.02)

        let source = """
        ## Title `hcode`

        Body `bcode` text.

        > Quoted line

        ```swift
        let x = 1
        ```
        """
        let ns = source as NSString
        let storage = NSTextStorage(string: source)
        let result = try XCTUnwrap(
            MacLiveMarkdownStyler.applyLiveStyling(
                to: storage,
                selection: NSRange(location: 0, length: 0),
                theme: liveTheme,
                isFocused: false
            )
        )

        let bodyCodeFont = storage.attribute(.font, at: ns.range(of: "bcode").location, effectiveRange: nil) as? NSFont
        XCTAssertEqual(bodyCodeFont?.pointSize ?? 0, (20 * 0.78).rounded(), accuracy: 0.01)
        XCTAssertEqual(bodyCodeFont?.familyName, "Menlo")

        let headingSize = (20 * liveTheme.heading2Scale).rounded()
        let headingCodeFont = storage.attribute(.font, at: ns.range(of: "hcode").location, effectiveRange: nil) as? NSFont
        XCTAssertEqual(headingCodeFont?.pointSize ?? 0, (headingSize * 0.78).rounded(), accuracy: 0.01)

        let codeBodyIdx = ns.range(of: "let x = 1").location
        let codeBlockFont = storage.attribute(.font, at: codeBodyIdx, effectiveRange: nil) as? NSFont
        XCTAssertEqual(codeBlockFont?.pointSize ?? 0, (20 * 0.80).rounded(), accuracy: 0.01)
        XCTAssertEqual(codeBlockFont?.familyName, "Menlo")
        let codeCorner = storage.attribute(.leafspanCodeBlockCornerRadius, at: codeBodyIdx, effectiveRange: nil) as? CGFloat
        XCTAssertEqual(codeCorner ?? -1, 13, accuracy: 0.01)
        let codeParagraph = try XCTUnwrap(storage.attribute(.paragraphStyle, at: codeBodyIdx, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertEqual(codeParagraph.firstLineHeadIndent, 20, accuracy: 0.01)
        XCTAssertEqual(codeParagraph.headIndent, 20, accuracy: 0.01)
        XCTAssertEqual(codeParagraph.tailIndent, -20, accuracy: 0.01)

        let quoteColor = storage.attribute(.foregroundColor, at: ns.range(of: "Quoted line").location, effectiveRange: nil) as? NSColor
        var actualQuoteAlpha: CGFloat = 0
        NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance {
            actualQuoteAlpha = quoteColor?.usingColorSpace(.sRGB)?.alphaComponent ?? 0
        }
        XCTAssertEqual(actualQuoteAlpha, 0.64, accuracy: 0.02)

        // Built-in Newsprint also carries distinct codeCorner (6) and quoteTextOpacity (0.84).
        let newsprintLive = LiveMarkdownCoordinatorSupport.makeLiveTheme(.newsprint, fontSize: 18, lineSpacing: 5)
        XCTAssertEqual(newsprintLive.codeCorner, 6, accuracy: 0.01)
        var newsprintQuoteAlpha: CGFloat = 0
        NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance {
            newsprintQuoteAlpha = newsprintLive.blockquoteTextColor.usingColorSpace(.sRGB)?.alphaComponent ?? 0
        }
        XCTAssertEqual(newsprintQuoteAlpha, 0.84, accuracy: 0.02)

        // Incremental selection reveal preserves codeBlockScale and codeCorner.
        let fenceRange = ns.range(of: "```swift")
        let handled = MacLiveMarkdownStyler.applySelectionChangeStyling(
            to: storage,
            document: result.document,
            oldSelection: NSRange(location: 0, length: 0),
            oldIsFocused: false,
            newSelection: NSRange(location: fenceRange.location, length: 0),
            newIsFocused: true,
            theme: liveTheme
        )
        XCTAssertTrue(handled)
        let activeFenceFont = storage.attribute(.font, at: fenceRange.location, effectiveRange: nil) as? NSFont
        XCTAssertEqual(activeFenceFont?.pointSize ?? 0, (20 * 0.80).rounded(), accuracy: 0.01)
        let activeFenceCorner = storage.attribute(.leafspanCodeBlockCornerRadius, at: fenceRange.location, effectiveRange: nil) as? CGFloat
        XCTAssertEqual(activeFenceCorner ?? -1, 13, accuracy: 0.01)
        let activeFenceParagraph = try XCTUnwrap(storage.attribute(.paragraphStyle, at: fenceRange.location, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertEqual(activeFenceParagraph.firstLineHeadIndent, 20, accuracy: 0.01)
    }
}
