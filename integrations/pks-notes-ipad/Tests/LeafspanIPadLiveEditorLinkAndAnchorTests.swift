import LeafspanShared
import SwiftUI
import UIKit
import XCTest
@testable import Leafspan

@MainActor
final class LeafspanIPadLiveEditorLinkAndAnchorTests: XCTestCase {
    func testLiveThemeUsesDistinctSystemLinkColorFromAccentColor() {
        let sepiaTheme = IPadActiveTheme.from(preset: .leafspan)
        let liveTheme = IPadLiveMarkdownUITextViewRepresentable.makeLiveTheme(
            theme: sepiaTheme,
            fontSize: 16,
            lineSpacing: 6,
            useSerifFont: false
        )

        XCTAssertEqual(liveTheme.accentColor, UIColor(sepiaTheme.accent))
        XCTAssertEqual(liveTheme.linkColor, UIColor.link)
        XCTAssertNotEqual(liveTheme.linkColor, liveTheme.accentColor)

        let externalAttrs = IPadLiveMarkdownStyler.linkAttributes(
            forURLString: "https://moretea-lab.tech",
            theme: liveTheme
        )
        let anchorAttrs = IPadLiveMarkdownStyler.linkAttributes(
            forURLString: "#5-wide-aligned-table--nested-checklists",
            theme: liveTheme
        )
        let internalAttrs = IPadLiveMarkdownStyler.linkAttributes(
            forURLString: "01-Welcome.md",
            theme: liveTheme
        )

        XCTAssertEqual(externalAttrs[.foregroundColor] as? UIColor, UIColor.link)
        XCTAssertEqual(
            anchorAttrs[.foregroundColor] as? UIColor,
            liveTheme.accentColor.withAlphaComponent(0.9)
        )
        XCTAssertEqual(internalAttrs[.foregroundColor] as? UIColor, liveTheme.accentColor)
        XCTAssertNil(externalAttrs[.leafspanIPadInlineCodeBackground])
        XCTAssertNil(anchorAttrs[.leafspanIPadInlineCodeBackground])
        XCTAssertNotNil(internalAttrs[.leafspanIPadInlineCodeBackground])
    }

    func testResolvedHeadingJumpRangeFallsBackWhenCachedHeadingsEmpty() {
        let markdown = "# Title\n\n## 5. 对齐宽表格与嵌套清单\n\nBody\n"
        let parsed = LeafspanMarkdownParser.headings(in: markdown)
        let targetID = parsed[1].id

        let fromFallback = IPadLiveMarkdownEditor.resolvedHeadingJumpRange(
            for: targetID,
            in: [],
            fallbackText: markdown
        )
        XCTAssertEqual(fromFallback, NSRange(location: parsed[1].utf16Offset, length: 0))

        XCTAssertNil(
            IPadLiveMarkdownEditor.resolvedHeadingJumpRange(
                for: 999,
                in: parsed,
                fallbackText: markdown
            )
        )
    }

    func testSegmentedScrollAnchorTracksRelativeHeadingOffsetWithinTextSegment() {
        let segment = LeafspanLiveDocumentSegment.text(
            id: "seg-0",
            range: NSRange(location: 100, length: 200),
            content: String(repeating: "a", count: 200)
        )

        let topAnchor = IPadLiveMarkdownEditor.segmentedScrollAnchor(
            for: NSRange(location: 100, length: 0),
            in: segment,
            defaultAnchor: .top
        )
        XCTAssertEqual(topAnchor.y, 0.06, accuracy: 0.001)

        let midAnchor = IPadLiveMarkdownEditor.segmentedScrollAnchor(
            for: NSRange(location: 200, length: 0),
            in: segment,
            defaultAnchor: .top
        )
        XCTAssertEqual(midAnchor.y, 0.50, accuracy: 0.001)

        let bottomAnchor = IPadLiveMarkdownEditor.segmentedScrollAnchor(
            for: NSRange(location: 300, length: 0),
            in: segment,
            defaultAnchor: .top
        )
        XCTAssertEqual(bottomAnchor.y, 0.92, accuracy: 0.001)
    }
}
