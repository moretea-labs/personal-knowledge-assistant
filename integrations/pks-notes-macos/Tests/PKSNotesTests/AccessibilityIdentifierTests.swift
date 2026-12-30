import XCTest
@testable import PKSNotes

final class AccessibilityIdentifierTests: XCTestCase {
    func testSidebarTabAccessibilityIdentifiersAreUniqueAndSlugified() {
        let ids = SidebarTab.allCases.map(\.accessibilityIdentifier)
        XCTAssertEqual(ids.count, Set(ids).count, "SidebarTab accessibility identifiers must be unique")
        for id in ids {
            XCTAssertTrue(id.hasPrefix("pks-sidebar-"), "Unexpected prefix: \(id)")
            XCTAssertFalse(id.contains(" "), "SidebarTab identifier must not contain spaces: \(id)")
            XCTAssertEqual(id, id.lowercased(), "SidebarTab identifier must be lowercase: \(id)")
        }
        XCTAssertEqual(SidebarTab.shortNotes.accessibilityIdentifier, "pks-sidebar-short-notes")
    }

    func testSettingsPaneAccessibilityIdentifiersAreUniqueAndSlugified() {
        let ids = PKSNotesSettingsPane.allCases.map(\.accessibilityIdentifier)
        XCTAssertEqual(ids.count, Set(ids).count, "PKSNotesSettingsPane accessibility identifiers must be unique")
        for id in ids {
            XCTAssertTrue(id.hasPrefix("pks-settings-pane-"), "Unexpected prefix: \(id)")
            XCTAssertFalse(id.contains(" "), "Settings pane identifier must not contain spaces: \(id)")
            XCTAssertNotEqual(id, "pks-settings-other-pane")
        }
        XCTAssertEqual(
            ids,
            [
                "pks-settings-pane-appearance",
                "pks-settings-pane-pro",
                "pks-settings-pane-search",
            ]
        )
    }
}
