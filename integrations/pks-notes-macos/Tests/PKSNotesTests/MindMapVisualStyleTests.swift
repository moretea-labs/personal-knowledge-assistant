import AppKit
import SwiftUI
import XCTest
@testable import PKSNotes

final class MindMapVisualStyleTests: XCTestCase {
    func testThreeDistinctStylesAndSafeRestoration() {
        XCTAssertEqual(MindMapVisualStyle.allCases.map(\.rawValue),
                       ["classic", "colorful", "minimal"])
        XCTAssertEqual(Set(MindMapVisualStyle.allCases.map(\.symbol)).count, 3)
        XCTAssertEqual(MindMapVisualStyle(rawValue: "classic"), .classic)
        XCTAssertNil(MindMapVisualStyle(rawValue: "invalid"))
        XCTAssertEqual(MindMapVisualStyle.defaultsKey, "PKSNotesMindMapStyle")
        XCTAssertTrue(MindMapVisualStyle.colorful.usesBranchColors)
        XCTAssertTrue(MindMapVisualStyle.minimal.angularConnectors)
        XCTAssertFalse(MindMapVisualStyle.classic.angularConnectors)
        XCTAssertGreaterThan(MindMapVisualStyle.colorful.connectorWidth,
                             MindMapVisualStyle.classic.connectorWidth)
        XCTAssertEqual(MindMapVisualStyle.classic.connectorOpacity, 0.30)
        XCTAssertEqual(MindMapVisualStyle.colorful.connectorOpacity, 0.50)
        XCTAssertEqual(MindMapVisualStyle.minimal.connectorOpacity, 0.34)
        XCTAssertEqual(MindMapVisualStyle.classic.cardRadius, 18)
        XCTAssertEqual(MindMapVisualStyle.colorful.cardRadius, 15)
        XCTAssertEqual(MindMapVisualStyle.minimal.cardRadius, 6)
        XCTAssertEqual(MindMapVisualStyle.classic.nodeShadowOpacity(depth: 0), 0)
        XCTAssertEqual(MindMapVisualStyle.classic.nodeShadowOpacity(depth: 1), 0)
        XCTAssertEqual(MindMapVisualStyle.classic.nodeShadowRadius, 0)
        XCTAssertEqual(MindMapVisualStyle.classic.nodeShadowYOffset, 0)
        XCTAssertEqual(MindMapVisualStyle.colorful.nodeShadowOpacity(depth: 0), 0.018)
        XCTAssertEqual(MindMapVisualStyle.classic.unselectedOutlineWidth, 0.8)
        XCTAssertEqual(MindMapVisualStyle.minimal.nodeShadowOpacity(depth: 0), 0)
        XCTAssertEqual(MindMapVisualStyle.minimal.unselectedOutlineWidth, 0.8)
        XCTAssertEqual(MindMapVisualStyle.classic.outlineOpacity(depth: 1), 0.10)
        XCTAssertEqual(MindMapVisualStyle.classic.canvasBackgroundOpacity, 0.035)
        XCTAssertEqual(MindMapVisualStyle.colorful.canvasBackgroundOpacity, 0.012)
        XCTAssertEqual(MindMapVisualStyle.minimal.canvasBackgroundOpacity, 0.005)
        XCTAssertEqual(MindMapVisualStyle.minimal.outlineOpacity(depth: 0), 0.14)
        XCTAssertEqual(MindMapVisualStyle.minimal.outlineOpacity(depth: 1), 0.09)
    }

    func testBranchColorsFollowMarkdownAncestryWithoutExtraStorage() throws {
        let markdown = """
        # Main
        - First
          - First detail
            - Deep detail
        - Second
          - Second detail
        - Third
        """
        let nodes = MindMapOutline.nodes(in: markdown)
        XCTAssertEqual(nodes.map(\.depth), [0, 1, 2, 3, 1, 2, 1])
        let branches = MindMapVisualStyle.branchIndices(nodes)
        XCTAssertEqual(nodes.compactMap { branches[$0.id] }, [0, 1, 1, 1, 2, 2, 3])

        let first = try XCTUnwrap(
            NSColor(MindMapVisualStyle.colorful.branchColor(1)).usingColorSpace(.deviceRGB)
        )
        let second = try XCTUnwrap(
            NSColor(MindMapVisualStyle.colorful.branchColor(2)).usingColorSpace(.deviceRGB)
        )
        XCTAssertNotEqual(first.redComponent, second.redComponent)
        XCTAssertNotEqual(first.greenComponent, second.greenComponent)
    }

    func testStylesRemainVisualOnlyAndLocalizeToChinese() {
        let markdown = "# Topic\n- Branch\n  - Detail\n"
        let before = MindMapOutline.nodes(in: markdown)
        for style in MindMapVisualStyle.allCases {
            XCTAssertFalse(style.label.isEmpty)
            XCTAssertFalse(style.symbol.isEmpty)
            XCTAssertEqual(MindMapOutline.nodes(in: markdown), before)
        }
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("Mind Map Style"), "导图样式")
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("Colorful"), "多彩")
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("Minimal"), "极简")
    }
}


extension MindMapVisualStyleTests {
    func testSelectionExposesNativeAccessibilityTrait() {
        let selected = MindMapSelectionAccessibility.selectionTraits(isSelected: true)
        let unselected = MindMapSelectionAccessibility.selectionTraits(isSelected: false)

        XCTAssertTrue(selected.contains(.isSelected))
        XCTAssertFalse(unselected.contains(.isSelected))

        let removedWhenSelected = MindMapSelectionAccessibility.removedSelectionTraits(isSelected: true)
        let removedWhenUnselected = MindMapSelectionAccessibility.removedSelectionTraits(isSelected: false)

        XCTAssertFalse(removedWhenSelected.contains(.isSelected))
        XCTAssertTrue(removedWhenUnselected.contains(.isSelected))
    }

    func testExpandedDisclosureAnnouncesLocalizedState() {
        XCTAssertEqual(
            MindMapDisclosureAccessibility.accessibilityValue(isExpanded: true, language: .english),
            "Expanded"
        )
        XCTAssertEqual(
            MindMapDisclosureAccessibility.accessibilityValue(isExpanded: false, language: .english),
            "Collapsed"
        )
        XCTAssertEqual(
            MindMapDisclosureAccessibility.accessibilityValue(isExpanded: true, language: .simplifiedChinese),
            "已展开"
        )
        XCTAssertEqual(
            MindMapDisclosureAccessibility.accessibilityValue(isExpanded: false, language: .simplifiedChinese),
            "已折叠"
        )
    }
}


extension MindMapVisualStyleTests {
    func testNodeAccessibilityValueAnnouncesHierarchyAndSelection() {
        XCTAssertEqual(
            MindMapNodeAccessibility.accessibilityValue(level: 1, isSelected: false, language: .english),
            "Level 1"
        )
        XCTAssertEqual(
            MindMapNodeAccessibility.accessibilityValue(level: 3, isSelected: true, language: .english),
            "Selected · Level 3"
        )
        XCTAssertEqual(
            MindMapNodeAccessibility.accessibilityValue(level: 2, isSelected: false, language: .simplifiedChinese),
            "层级 2"
        )
        XCTAssertEqual(
            MindMapNodeAccessibility.accessibilityValue(level: 4, isSelected: true, language: .simplifiedChinese),
            "已选择 · 层级 4"
        )
        XCTAssertEqual(
            MindMapNodeAccessibility.accessibilityValue(level: 0, isSelected: false, language: .english),
            "Level 1"
        )
    }
}

extension MindMapVisualStyleTests {
    func testTaskCompletionAnnouncesCurrentStateInBothLanguages() {
        XCTAssertEqual(
            MindMapTaskAccessibility.accessibilityValue(isCompleted: true, language: .english),
            "Completed"
        )
        XCTAssertEqual(
            MindMapTaskAccessibility.accessibilityValue(isCompleted: false, language: .english),
            "Not completed"
        )
        XCTAssertEqual(
            MindMapTaskAccessibility.accessibilityValue(isCompleted: true, language: .simplifiedChinese),
            "已完成"
        )
        XCTAssertEqual(
            MindMapTaskAccessibility.accessibilityValue(isCompleted: false, language: .simplifiedChinese),
            "未完成"
        )
    }
}

extension MindMapVisualStyleTests {
    func testBranchColorWrapsNegativeAndMinimumIndicesWithoutCrashing() {
        let style = MindMapVisualStyle.colorful
        XCTAssertEqual(style.branchColor(-1), style.branchColor(5))
        XCTAssertEqual(style.branchColor(-6), style.branchColor(0))
        XCTAssertEqual(style.branchColor(Int.min), style.branchColor(4))
        XCTAssertEqual(style.branchColor(6), style.branchColor(0))
        XCTAssertEqual(style.branchColor(7), style.branchColor(1))
        XCTAssertEqual(MindMapVisualStyle.classic.branchColor(-1), .accentColor)
        XCTAssertEqual(MindMapVisualStyle.minimal.branchColor(Int.min), .accentColor)
    }
}
