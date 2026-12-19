import AppKit
import XCTest
import LeafspanShared
@testable import PKSNotes

final class LiveMarkdownInlineAndCopyTests: XCTestCase {
    func testSegmentedSplitPreservesExactRoundTripWithMermaidAndTable() {
        let source = """
        # 调度模型

        ```mermaid
        flowchart TD
          A[Start] --> B[End]
        ```

        说明段落。

        | 模式 | 调用返回时 | 风险 |
        |---|---|---|
        | 同步 | 结束返回 | 超时 |
        | 异步 | 立即返回 | 锁早释放 |

        尾段内容。
        """

        let doc = LeafspanLiveMarkdownEngine.parse(source)
        XCTAssertEqual(doc.richBlocks.count, 2)

        let segments = MacLiveDocumentSegment.split(text: source, richBlocks: doc.richBlocks)
        XCTAssertEqual(segments.count, 5)

        let ns = source as NSString
        var reconstructed = ""
        for segment in segments {
            switch segment {
            case .text(_, _, let slice):
                reconstructed += slice
            case .rich(let block):
                reconstructed += ns.substring(with: block.range)
            }
        }
        XCTAssertEqual(reconstructed, source)
    }

    func testCodeBlockExtractorReturnsCleanCodeBodyWithoutFences() {
        let source = """
        正文前

        ```java
        public class Demo {

            public void run() {}
        }
        ```

        正文后
        """

        let blocks = LiveMarkdownCodeBlockExtractor.extract(from: source)
        XCTAssertEqual(blocks.count, 1)
        XCTAssertEqual(blocks[0].language, "java")
        XCTAssertEqual(
            blocks[0].codeBody,
            "public class Demo {\n\n    public void run() {}\n}"
        )
    }

    func testUnfocusedBulletListTaskBlockquoteAndRuleUseVisualMarkers() {
        let source = """
        - 第一项
          - 嵌套项
        - [x] 已完成任务
        > 引用内容
        ---
        - [Migration Guide](https://example.com/guide)
        """
        let storage = NSTextStorage(string: source)
        let theme = LeafspanLiveMarkdownTheme(
            bodyFontSize: 15,
            lineSpacing: 4,
            useSerifFont: false,
            inkColor: .labelColor,
            mutedInkColor: .secondaryLabelColor,
            syntaxRevealColor: .tertiaryLabelColor,
            accentColor: .controlAccentColor,
            linkColor: .linkColor,
            codeBackgroundColor: .textBackgroundColor,
            codeTextColor: .labelColor,
            highlightBackgroundColor: .systemYellow
        )

        // Even when selection sits at the very end of the segment, unfocused views must not reveal raw syntax.
        MacLiveMarkdownStyler.applyLiveStyling(
            to: storage,
            selection: NSRange(location: (source as NSString).length, length: 0),
            theme: theme,
            isFocused: false
        )

        let ns = source as NSString
        let topBulletRange = ns.range(of: "- 第一项")
        let topMarker = storage.attribute(.leafspanBulletMarker, at: topBulletRange.location, effectiveRange: nil) as? LiveMarkdownBulletMarker
        XCTAssertEqual(topMarker?.level, 0)
        XCTAssertEqual(storage.attribute(.foregroundColor, at: topBulletRange.location, effectiveRange: nil) as? NSColor, .clear)

        let nestedBulletRange = ns.range(of: "- 嵌套项")
        let nestedMarker = storage.attribute(.leafspanBulletMarker, at: nestedBulletRange.location, effectiveRange: nil) as? LiveMarkdownBulletMarker
        XCTAssertEqual(nestedMarker?.level, 1)

        let taskBoxRange = ns.range(of: "[x]")
        let taskAttr = storage.attribute(.leafspanTaskCheckbox, at: taskBoxRange.location, effectiveRange: nil) as? LiveMarkdownTaskCheckbox
        XCTAssertEqual(taskAttr?.checked, true)

        let quoteRange = ns.range(of: "引用内容")
        let barAttr = storage.attribute(.leafspanBlockquoteBar, at: quoteRange.location, effectiveRange: nil) as? LiveMarkdownBlockquoteBar
        XCTAssertEqual(barAttr?.depth, 1)

        let hrRange = ns.range(of: "---")
        XCTAssertNotNil(storage.attribute(.leafspanHorizontalRule, at: hrRange.location, effectiveRange: nil))

        let linkBracketRange = ns.range(of: "[Migration Guide]")
        XCTAssertEqual(storage.attribute(.foregroundColor, at: linkBracketRange.location, effectiveRange: nil) as? NSColor, .clear)
    }
}
