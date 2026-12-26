import Foundation
import XCTest
@testable import PKSNotes

final class MindMapInterchangeBoundaryTests: XCTestCase {
    func testExportOPMLStripsIllegalXML10ControlCharactersAndRoundTrips() throws {
        let markdown = "# Root\u{0000}One\u{0001}\u{0008}\n- Child\u{000B}\u{000C}Two\u{001F}\n"
        let data = try MindMapInterchange.exportOPML(markdown)
        let xml = String(decoding: data, as: UTF8.self)

        XCTAssertFalse(xml.unicodeScalars.contains { scalar in
            (0x00...0x08).contains(scalar.value)
                || scalar.value == 0x0B
                || scalar.value == 0x0C
                || (0x0E...0x1F).contains(scalar.value)
        })

        let imported = try MindMapInterchange.importOPML(data)
        let titles = MindMapOutline.nodes(in: imported).map(\.title)
        // \u{0000}, \u{0001}, \u{0008}, \u{001F} are stripped by xmlAttribute;
        // \u{000B} (VT) and \u{000C} (FF) are normalized as line breaks during OPML import.
        XCTAssertEqual(titles, ["RootOne", "Child  Two"])
    }

    func testExportOPMLEscapesTabInAttributeAndPreservesValidXML() throws {
        let markdown = "# Root\n- A\tB\n"
        let data = try MindMapInterchange.exportOPML(markdown)
        let xml = String(decoding: data, as: UTF8.self)

        XCTAssertTrue(xml.contains("A&#9;B"))
        let imported = try MindMapInterchange.importOPML(data)
        let titles = MindMapOutline.nodes(in: imported).map(\.title)
        XCTAssertEqual(titles, ["Root", "A\tB"])
    }
}
