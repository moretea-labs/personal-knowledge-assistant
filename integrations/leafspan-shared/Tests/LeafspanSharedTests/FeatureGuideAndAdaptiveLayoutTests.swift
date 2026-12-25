import CoreGraphics
import Foundation
import LeafspanShared
import XCTest

final class FeatureGuideAndAdaptiveLayoutTests: XCTestCase {
    // MARK: - LeafspanFeatureGuideCatalog

    func testFeatureGuideCatalogHasUniqueNonEmptyIdentifiersAndIcons() {
        let cards = LeafspanFeatureGuideCatalog.cards
        XCTAssertFalse(cards.isEmpty)

        var seenIDs: Set<String> = []
        for card in cards {
            XCTAssertFalse(card.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            XCTAssertEqual(card.id, card.id.trimmingCharacters(in: .whitespacesAndNewlines))
            XCTAssertTrue(seenIDs.insert(card.id).inserted, "Duplicate feature guide card id: \(card.id)")

            let icon = card.icon.trimmingCharacters(in: .whitespacesAndNewlines)
            XCTAssertFalse(icon.isEmpty, "Empty icon for card: \(card.id)")
            XCTAssertFalse(icon.contains(" "), "SF Symbol name must not contain whitespace: \(icon)")
        }
    }

    func testFeatureGuideCatalogMaintainsBilingualParityAndBadgeSymmetry() {
        for card in LeafspanFeatureGuideCatalog.cards {
            let enTitle = card.title(chinese: false)
            let zhTitle = card.title(chinese: true)
            XCTAssertEqual(enTitle, card.titleEN)
            XCTAssertEqual(zhTitle, card.titleZH)
            XCTAssertFalse(enTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Missing EN title for \(card.id)")
            XCTAssertFalse(zhTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Missing ZH title for \(card.id)")

            let enSummary = card.summary(chinese: false)
            let zhSummary = card.summary(chinese: true)
            XCTAssertEqual(enSummary, card.summaryEN)
            XCTAssertEqual(zhSummary, card.summaryZH)
            XCTAssertFalse(enSummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Missing EN summary for \(card.id)")
            XCTAssertFalse(zhSummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Missing ZH summary for \(card.id)")

            let enBadge = card.badge(chinese: false)
            let zhBadge = card.badge(chinese: true)
            XCTAssertEqual(enBadge, card.badgeEN)
            XCTAssertEqual(zhBadge, card.badgeZH)
            XCTAssertEqual(
                enBadge == nil,
                zhBadge == nil,
                "Badge presence mismatch between EN and ZH for \(card.id)"
            )
            if let enBadge, let zhBadge {
                XCTAssertFalse(enBadge.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                XCTAssertFalse(zhBadge.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    func testFeatureGuideCatalogIncludesV15CoreCardsAndProTiering() {
        let byID = Dictionary(uniqueKeysWithValues: LeafspanFeatureGuideCatalog.cards.map { ($0.id, $0) })

        XCTAssertTrue(LeafspanFeatureGuideCatalog.cards.contains { $0.isPro })
        XCTAssertTrue(LeafspanFeatureGuideCatalog.cards.contains { !$0.isPro })

        guard let livePreview = byID["livePreview"] else {
            return XCTFail("Expected livePreview card")
        }
        XCTAssertFalse(livePreview.isPro)
        XCTAssertEqual(livePreview.badge(chinese: false), "v1.5 New")
        XCTAssertEqual(livePreview.badge(chinese: true), "v1.5 新增")

        guard let voiceQuickCapture = byID["voiceQuickCapture"] else {
            return XCTFail("Expected voiceQuickCapture card")
        }
        XCTAssertFalse(voiceQuickCapture.isPro)
        XCTAssertEqual(voiceQuickCapture.badge(chinese: false), "v1.5 New")
        XCTAssertEqual(voiceQuickCapture.badge(chinese: true), "v1.5 新增")

        guard let pdfStudyLinkage = byID["pdfStudyLinkage"] else {
            return XCTFail("Expected pdfStudyLinkage card")
        }
        XCTAssertTrue(pdfStudyLinkage.isPro)
        XCTAssertEqual(pdfStudyLinkage.badge(chinese: false), "v1.5 New")
        XCTAssertEqual(pdfStudyLinkage.badge(chinese: true), "v1.5 新增")

        guard let pdfCitations = byID["pdfCitations"] else {
            return XCTFail("Expected pdfCitations card")
        }
        XCTAssertFalse(pdfCitations.isPro)

        guard let mindMap = byID["mindMap"] else {
            return XCTFail("Expected mindMap card")
        }
        XCTAssertTrue(mindMap.isPro)
    }

    // MARK: - LeafspanAdaptiveLayout

    func testAdaptiveLayoutCompactBoundaries() {
        for width: CGFloat in [-100, 0, 390, 699.9] {
            let layout = LeafspanAdaptiveLayout.resolve(width: width)
            XCTAssertEqual(layout.paneClass, .compact, "Unexpected paneClass for width \(width)")
            XCTAssertFalse(layout.showsPersistentSidebar)
            XCTAssertFalse(layout.supportsThreeColumns)
            XCTAssertFalse(layout.supportsInspectorBesideContent)
        }
    }

    func testAdaptiveLayoutBalancedBoundaries() {
        for width: CGFloat in [700, 820, 1024, 1049.9] {
            let layout = LeafspanAdaptiveLayout.resolve(width: width)
            XCTAssertEqual(layout.paneClass, .balanced, "Unexpected paneClass for width \(width)")
            XCTAssertTrue(layout.showsPersistentSidebar)
            XCTAssertFalse(layout.supportsThreeColumns)
            XCTAssertFalse(layout.supportsInspectorBesideContent)
        }
    }

    func testAdaptiveLayoutExpandedBoundariesWithoutInspector() {
        for width: CGFloat in [1050, 1194, 1279.9] {
            let layout = LeafspanAdaptiveLayout.resolve(width: width)
            XCTAssertEqual(layout.paneClass, .expanded, "Unexpected paneClass for width \(width)")
            XCTAssertTrue(layout.showsPersistentSidebar)
            XCTAssertTrue(layout.supportsThreeColumns)
            XCTAssertFalse(layout.supportsInspectorBesideContent)
        }
    }

    func testAdaptiveLayoutExpandedBoundariesWithInspector() {
        for width: CGFloat in [1280, 1440, 2560] {
            let layout = LeafspanAdaptiveLayout.resolve(width: width)
            XCTAssertEqual(layout.paneClass, .expanded, "Unexpected paneClass for width \(width)")
            XCTAssertTrue(layout.showsPersistentSidebar)
            XCTAssertTrue(layout.supportsThreeColumns)
            XCTAssertTrue(layout.supportsInspectorBesideContent)
        }
    }

    func testAdaptiveLayoutPaneClassRawValuesAndEquatableInit() {
        XCTAssertEqual(LeafspanPaneClass.compact.rawValue, "compact")
        XCTAssertEqual(LeafspanPaneClass.balanced.rawValue, "balanced")
        XCTAssertEqual(LeafspanPaneClass.expanded.rawValue, "expanded")

        let manual = LeafspanAdaptiveLayout(
            paneClass: .expanded,
            showsPersistentSidebar: true,
            supportsThreeColumns: true,
            supportsInspectorBesideContent: true
        )
        XCTAssertEqual(manual, LeafspanAdaptiveLayout.resolve(width: 1280))
    }
}
