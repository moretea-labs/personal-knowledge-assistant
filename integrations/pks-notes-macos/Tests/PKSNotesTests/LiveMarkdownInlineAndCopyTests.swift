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
}
