import XCTest
@testable import PKSNotes

final class MindMapWikiLinkCRLFTests: XCTestCase {
    func testAppendWikiLinkKeepsCRLFLineEndingOutsideTheTitle() throws {
        let source = "# Root\r\n- Foo\r\n- Bar\r\n"
        let linked = try XCTUnwrap(
            MindMapOutline.appendWikiLink(in: source, nodeID: 1, target: "Note", label: "")
        )

        XCTAssertEqual(linked, "# Root\r\n- Foo [[Note]]\r\n- Bar\r\n")
        let node = try XCTUnwrap(MindMapOutline.nodes(in: linked).first { $0.id == 1 })
        XCTAssertEqual(node.title, "Foo [[Note]]")
        XCTAssertFalse(node.title.contains("\r"))
        XCTAssertEqual(
            MindMapOutline.appendWikiLink(in: linked, nodeID: 1, target: "Note", label: ""),
            linked,
            "Connecting the same target twice must not duplicate the link."
        )
        XCTAssertEqual(
            MindMapOutline.rename(in: linked, nodeID: 1, to: "Renamed"),
            "# Root\r\n- Renamed\r\n- Bar\r\n",
            "A linked CRLF node must stay renamable."
        )
    }

    func testAppendWikiLinkOnUnterminatedCRLFLastLine() {
        XCTAssertEqual(
            MindMapOutline.appendWikiLink(
                in: "# Root\r\n- Foo",
                nodeID: 1,
                target: "Note",
                label: "Label"
            ),
            "# Root\r\n- Foo [[Note|Label]]"
        )
    }

    func testAppendWikiLinkStaysInsideHeadingWithClosingSequence() throws {
        let source = "# Root #\r\n- Foo\r\n"
        let linked = try XCTUnwrap(
            MindMapOutline.appendWikiLink(in: source, nodeID: 0, target: "Note", label: "")
        )

        XCTAssertEqual(linked, "# Root [[Note]]\r\n- Foo\r\n")
        XCTAssertEqual(MindMapOutline.nodes(in: linked).first?.title, "Root [[Note]]")
    }

    func testAppendWikiLinkKeepsHashesThatAreNotAClosingSequence() {
        XCTAssertEqual(
            MindMapOutline.appendWikiLink(in: "## C#\n", nodeID: 0, target: "Note", label: ""),
            "## C# [[Note]]\n"
        )
    }
}
