import XCTest
@testable import PKSNotes

final class LucideIconTests: XCTestCase {
    func testAllLucideIconsProvideNonEmptyVectorElements() {
        XCTAssertGreaterThanOrEqual(LucideIcon.allCases.count, 50)
        for icon in LucideIcon.allCases {
            XCTAssertFalse(icon.elements.isEmpty, "LucideIcon.\(icon.rawValue) should define vector elements")
        }
    }

    func testCoreChromeAndSidebarSymbolsMapToLucide() {
        let requiredMappings: [(String, LucideIcon)] = [
            ("doc.text", .fileText),
            ("clock", .clock),
            ("star", .star),
            ("magnifyingglass", .search),
            ("questionmark.circle", .circleHelp),
            ("gearshape", .settings),
            ("square.and.pencil", .squarePen),
            ("rectangle.split.2x1", .columns2),
            ("book", .bookOpen),
            ("point.3.connected.trianglepath.dotted", .network),
            ("list.bullet.indent", .listTree),
            ("link", .link2),
            ("ellipsis.circle", .ellipsis),
            ("folder", .folder),
            ("sparkles", .sparkles),
            ("doc.text.magnifyingglass", .fileSearch),
        ]

        for (sfSymbol, expected) in requiredMappings {
            XCTAssertEqual(
                LucideIcon.fromSystemName(sfSymbol),
                expected,
                "Expected SF symbol \(sfSymbol) to map to LucideIcon.\(expected.rawValue)"
            )
        }
        XCTAssertEqual(LucideIcon.fromSystemName("ellipsis"), .ellipsis)
        XCTAssertEqual(LucideIcon.fromSystemName("photo.on.rectangle"), .image)
        XCTAssertNil(LucideIcon.fromSystemName("nonexistent.symbol.name"))
    }

    func testAllLucideIconsRenderTemplateImagesViaSVGPathParser() {
        for icon in LucideIcon.allCases {
            let image = RadixIconCache.shared.templateImage(for: icon, pointSize: 15)
            XCTAssertTrue(image.isTemplate)
            XCTAssertEqual(image.size.width, 15, accuracy: 0.01)
            XCTAssertEqual(image.size.height, 15, accuracy: 0.01)
        }
    }
}
