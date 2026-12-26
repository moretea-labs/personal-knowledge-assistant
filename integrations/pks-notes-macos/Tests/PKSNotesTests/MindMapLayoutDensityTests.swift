import CoreGraphics
import XCTest
@testable import PKSNotes

final class MindMapLayoutDensityTests: XCTestCase {
    func testDensityIsAViewPreferenceAndChineseLabelsArePresent() {
        XCTAssertEqual(MindMapLayoutDensity.allCases.map(\.rawValue),
                       ["compact", "standard", "spacious"])
        XCTAssertEqual(MindMapLayoutDensity.defaultsKey, "PKSNotesMindMapDensity")
        XCTAssertEqual(MindMapLayoutDensity(rawValue: "standard"), .standard)
        XCTAssertNil(MindMapLayoutDensity(rawValue: "unsupported"))
        XCTAssertLessThan(MindMapLayoutDensity.compact.scale,
                          MindMapLayoutDensity.standard.scale)
        XCTAssertLessThan(MindMapLayoutDensity.standard.scale,
                          MindMapLayoutDensity.spacious.scale)
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("Layout Density"), "布局密度")
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("Compact"), "紧凑")
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("Spacious"), "宽松")
    }

    func testLayoutSnapshotCachesConnectorLookupsAndStableBranchIndicesAfterCollapse() throws {
        let nodes = MindMapOutline.nodes(in: """
        # Research
        - Alpha
          - Alpha child
        - Beta
        - Gamma
        """)
        let collapsedNodes = nodes.filter { $0.title != "Alpha child" }
        let layout = MindMapSpatialLayout.layout(collapsedNodes)
        let fullBranchIndices = MindMapVisualStyle.branchIndices(nodes)

        XCTAssertEqual(layout.placementsByID.count, layout.placements.count)
        for placement in layout.placements {
            XCTAssertEqual(layout.placementsByID[placement.id], placement)
            XCTAssertEqual(layout.branchByID[placement.id], fullBranchIndices[placement.id])
        }
        XCTAssertNil(layout.placementsByID[nodes.first(where: { $0.title == "Alpha child" })?.id ?? -1])
    }

    func testLongChineseAndEnglishTitlesGrowCardHeightWithoutOverlaps() throws {
        let longChinese = String(repeating: "跨文档关联和搜索结果需要保持准确且容易理解", count: 6)
        let longEnglish = String(repeating: "Knowledge graph navigation and research context ", count: 6)
            .trimmingCharacters(in: .whitespaces)
        let markdown = """
        # Research Notes
        - \(longChinese)
          - Related [[Reference|source note]] and **important** background
        - \(longEnglish)
          - Short
        - Third branch
        """
        let nodes = MindMapOutline.nodes(in: markdown)
        XCTAssertEqual(nodes.count, 6)
        let longChineseID = try XCTUnwrap(nodes.first(where: { $0.title == longChinese })?.id)
        let longEnglishID = try XCTUnwrap(nodes.first(where: { $0.title == longEnglish })?.id)
        for style in MindMapVisualStyle.allCases {
            for density in MindMapLayoutDensity.allCases {
                let layout = MindMapSpatialLayout.layout(nodes, density: density, style: style)
                let chinese = try XCTUnwrap(layout.placements.first(where: { $0.id == longChineseID }))
                let english = try XCTUnwrap(layout.placements.first(where: { $0.id == longEnglishID }))
                XCTAssertGreaterThan(chinese.size.height, 50 * density.scale)
                XCTAssertGreaterThan(english.size.height, 50 * density.scale)
                let rects = layout.placements.map {
                    CGRect(x: $0.center.x - $0.size.width / 2,
                           y: $0.center.y - $0.size.height / 2,
                           width: $0.size.width, height: $0.size.height)
                }
                for i in rects.indices {
                    for j in rects.indices where j > i {
                        XCTAssertFalse(
                            rects[i].intersects(rects[j]),
                            "Long titles must not overlap for style \(style.rawValue), density \(density.rawValue)"
                        )
                    }
                }
            }
        }
        XCTAssertEqual(MindMapOutline.nodes(in: markdown), nodes)
    }

    func testSpatialLayoutHandlesDeepOutlineWithoutRecursiveTraversal() {
        let nodes = (0..<4_096).map { depth in
            MindMapNode(id: depth, depth: depth, title: "n")
        }

        let layout = MindMapSpatialLayout.layout(nodes)

        XCTAssertEqual(layout.placements.count, nodes.count)
        XCTAssertNil(layout.placements.first?.parentID)
        XCTAssertEqual(layout.placements.last?.parentID, nodes.count - 2)
        XCTAssertTrue(layout.placements.allSatisfy {
            $0.center.x.isFinite && $0.center.y.isFinite
                && $0.size.width.isFinite && $0.size.height.isFinite
        })
        XCTAssertGreaterThan(layout.size.width, 1_000_000)
    }

    func testPNGExportBudgetCountsPhysicalPixelsAtRendererScale() {
        XCTAssertTrue(MindMapExportBudget.allowsPNG(size: CGSize(width: 2_000, height: 2_500)))
        XCTAssertFalse(MindMapExportBudget.allowsPNG(size: CGSize(width: 2_001, height: 2_500)))
        XCTAssertTrue(MindMapExportBudget.allowsPNG(
            size: CGSize(width: 4_000, height: 5_000), scale: 1
        ))
        XCTAssertFalse(MindMapExportBudget.allowsPNG(
            size: CGSize(width: 4_000, height: 5_000), scale: 2
        ))
        XCTAssertFalse(MindMapExportBudget.allowsPNG(size: .zero))
    }


    func testPNGExportAdaptsScaleForLargeMapsWithinPixelBudget() {
        XCTAssertEqual(
            MindMapExportBudget.recommendedPNGScale(size: CGSize(width: 2_000, height: 2_500)),
            2
        )
        XCTAssertEqual(
            MindMapExportBudget.recommendedPNGScale(size: CGSize(width: 4_000, height: 5_000)) ?? 0,
            1,
            accuracy: 0.001
        )
        XCTAssertNil(
            MindMapExportBudget.recommendedPNGScale(size: CGSize(width: 8_000, height: 5_000))
        )
    }

    func testPNGExportBudgetRejectsInvalidAndOverflowDimensions() {
        let invalidSizes: [CGSize] = [
            .zero,
            CGSize(width: -100, height: 100),
            CGSize(width: 100, height: -100),
            CGSize(width: CGFloat.nan, height: 100),
            CGSize(width: 100, height: CGFloat.infinity),
            CGSize(width: 1e200, height: 1e200)
        ]

        for size in invalidSizes {
            XCTAssertFalse(MindMapExportBudget.allowsPNG(size: size))
            XCTAssertNil(MindMapExportBudget.recommendedPNGScale(size: size))
        }

        let validSize = CGSize(width: 1_000, height: 1_000)
        for invalidScale in [CGFloat.zero, -1, CGFloat.nan, CGFloat.infinity] {
            XCTAssertFalse(MindMapExportBudget.allowsPNG(size: validSize, scale: invalidScale))
        }
    }

    func testPNGExportRecommendedScaleEnforcesMinimumScaleCliff() {
        let justInside = CGSize(width: 5_962, height: 5_963)
        let justOutside = CGSize(width: 5_963, height: 5_963)

        if let scale = MindMapExportBudget.recommendedPNGScale(size: justInside) {
            XCTAssertGreaterThanOrEqual(scale, MindMapExportBudget.minimumPNGScale)
            XCTAssertTrue(MindMapExportBudget.allowsPNG(size: justInside, scale: scale))
        } else {
            XCTFail("Expected scale inside minimumPNGScale budget for \(justInside)")
        }
        XCTAssertNil(MindMapExportBudget.recommendedPNGScale(size: justOutside))
    }

    func testMultipleRootLayoutPreservesMarkdownPreorderAndVerticalOrder() {
        let nodes = [
            MindMapNode(id: 10, depth: 0, title: "First root"),
            MindMapNode(id: 11, depth: 1, title: "First child"),
            MindMapNode(id: 12, depth: 2, title: "First grandchild"),
            MindMapNode(id: 13, depth: 1, title: "Second child"),
            MindMapNode(id: 20, depth: 0, title: "Second root"),
            MindMapNode(id: 21, depth: 1, title: "Second root child"),
            MindMapNode(id: 30, depth: 0, title: "Third root")
        ]

        let layout = MindMapSpatialLayout.layout(nodes)

        XCTAssertEqual(layout.placements.map(\.node), nodes)
        XCTAssertEqual(layout.placements.map(\.parentID), [nil, 10, 11, 10, nil, 20, nil])
        let rootY = layout.placements.filter { $0.parentID == nil }.map(\.center.y)
        XCTAssertEqual(rootY.count, 3)
        XCTAssertLessThan(rootY[0], rootY[1])
        XCTAssertLessThan(rootY[1], rootY[2])
    }

    func testSpacingChangesGeometryWithoutOverlappingOrChangingMarkdownNodes() {
        let branches = (0..<32).map { index in
            "- Branch \(index) — \(String(repeating: "跨文档关联与研究资料", count: 2))\n  - Topic \(index)\n    - Detail \(index)\n    - Reference \(index)"
        }
        let markdown = "# Study Map\n" + branches.joined(separator: "\n")
        let nodes = MindMapOutline.nodes(in: markdown)
        XCTAssertEqual(nodes.count, 129)

        for style in MindMapVisualStyle.allCases {
            let compact = MindMapSpatialLayout.layout(nodes, density: .compact, style: style)
            let standard = MindMapSpatialLayout.layout(nodes, density: .standard, style: style)
            let spacious = MindMapSpatialLayout.layout(nodes, density: .spacious, style: style)

            XCTAssertEqual(
                MindMapSpatialLayout.layout(nodes, density: .standard, style: style),
                standard
            )
            XCTAssertLessThan(compact.size.width, standard.size.width)
            XCTAssertLessThan(standard.size.width, spacious.size.width)
            XCTAssertLessThan(compact.size.height, standard.size.height)
            XCTAssertLessThan(standard.size.height, spacious.size.height)

            for (density, layout) in [
                (MindMapLayoutDensity.compact, compact),
                (.standard, standard),
                (.spacious, spacious)
            ] {
                XCTAssertEqual(layout.placements.map(\.node), nodes)
                XCTAssertTrue(layout.size.width.isFinite && layout.size.height.isFinite)
                let rects = layout.placements.map { placement in
                    CGRect(
                        x: placement.center.x - placement.size.width / 2,
                        y: placement.center.y - placement.size.height / 2,
                        width: placement.size.width,
                        height: placement.size.height
                    )
                }
                for i in rects.indices {
                    for j in rects.indices where j > i {
                        XCTAssertFalse(
                            rects[i].intersects(rects[j]),
                            "Style \(style.rawValue), density \(density.rawValue) overlaps nodes \(i) and \(j)"
                        )
                    }
                }
            }
        }
        XCTAssertEqual(MindMapOutline.nodes(in: markdown), nodes)
    }
}
