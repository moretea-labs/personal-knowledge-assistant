import LeafspanShared
import XCTest
@testable import PKSNotes

final class LeafspanOnboardingTests: XCTestCase {
    @MainActor
    func testCreateStarterGuideCreatesNonDestructiveBilingualKit() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Onboarding-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let zhResult = try await LeafspanOnboardingKit.createStarterGuide(in: root, language: .simplifiedChinese)
        XCTAssertTrue(FileManager.default.fileExists(atPath: zhResult.welcomeNoteURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: zhResult.samplePDFURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: zhResult.studyNoteURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: zhResult.shortcutsNoteURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: zhResult.flowchartURL.path))

        let loadedFlow = try await LeafspanInkPackageStore(rootURL: zhResult.flowchartURL).loadDocument()
        let flow = try XCTUnwrap(loadedFlow)
        XCTAssertEqual(flow.canvasMode, .infinite)
        XCTAssertEqual(flow.nodes.count, 5)
        XCTAssertEqual(flow.connectors.count, 4)

        // Calling a second time must never overwrite the first folder
        let zhResult2 = try await LeafspanOnboardingKit.createStarterGuide(in: root, language: .simplifiedChinese)
        XCTAssertNotEqual(zhResult.folderURL.path, zhResult2.folderURL.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: zhResult2.welcomeNoteURL.path))

        let jaResult = try await LeafspanOnboardingKit.createStarterGuide(in: root, language: .japanese)
        XCTAssertEqual(jaResult.folderURL.lastPathComponent, "Leafspan スタートガイド")
        XCTAssertTrue(FileManager.default.fileExists(atPath: jaResult.welcomeNoteURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: jaResult.samplePDFURL.path))
    }

    func testHelpCenterCatalogLocalizesAndFiltersAcrossENZHJA() throws {
        let enGroups = LeafspanHelpCenterCatalog.shortcutGroups(for: .english)
        let zhGroups = LeafspanHelpCenterCatalog.shortcutGroups(for: .simplifiedChinese)
        let jaGroups = LeafspanHelpCenterCatalog.shortcutGroups(for: .japanese)

        XCTAssertEqual(enGroups.count, 6)
        XCTAssertEqual(zhGroups.count, 6)
        XCTAssertEqual(jaGroups.count, 6)

        for (enGroup, (zhGroup, jaGroup)) in zip(enGroups, zip(zhGroups, jaGroups)) {
            XCTAssertEqual(enGroup.id, zhGroup.id)
            XCTAssertEqual(enGroup.id, jaGroup.id)
            XCTAssertNotEqual(jaGroup.title, enGroup.title)
            XCTAssertEqual(enGroup.items.count, zhGroup.items.count)
            XCTAssertEqual(enGroup.items.count, jaGroup.items.count)

            for (enItem, jaItem) in zip(enGroup.items, jaGroup.items) {
                XCTAssertFalse(jaItem.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                XCTAssertNotEqual(jaItem.title, enItem.title, "Missing JA title for \(enItem.title)")
                if let enDetail = enItem.detail {
                    let jaDetail = try XCTUnwrap(jaItem.detail)
                    XCTAssertNotEqual(jaDetail, enDetail, "Missing JA detail for \(enItem.title)")
                }
            }
        }

        let jaMatches = LeafspanHelpCenterCatalog.filteredShortcutGroups(from: jaGroups, query: "フローチャート")
        XCTAssertFalse(jaMatches.isEmpty)
        XCTAssertTrue(jaMatches.contains { $0.id == "flowchart" || $0.id == "markdown" })

        let keyMatches = LeafspanHelpCenterCatalog.filteredShortcutGroups(from: jaGroups, query: "⌘P")
        XCTAssertEqual(keyMatches.first?.items.first?.keys, "⌘P")

        XCTAssertNotEqual(
            LeafspanHelpCenterCatalog.searchPlaceholder(language: .japanese),
            LeafspanHelpCenterCatalog.searchPlaceholder(language: .english)
        )
        XCTAssertNotEqual(
            LeafspanHelpCenterCatalog.clearFilterLabel(language: .japanese),
            LeafspanHelpCenterCatalog.clearFilterLabel(language: .english)
        )
        XCTAssertNotEqual(
            LeafspanHelpCenterCatalog.emptySearchTitle(language: .japanese),
            LeafspanHelpCenterCatalog.emptySearchTitle(language: .english)
        )
        XCTAssertNotEqual(
            LeafspanHelpCenterCatalog.starterGuideHelpText(hasWorkspace: true, language: .japanese),
            LeafspanHelpCenterCatalog.starterGuideHelpText(hasWorkspace: true, language: .english)
        )
        XCTAssertNotEqual(
            LeafspanHelpCenterCatalog.starterGuideHelpText(hasWorkspace: false, language: .japanese),
            LeafspanHelpCenterCatalog.starterGuideHelpText(hasWorkspace: false, language: .english)
        )
    }

    func testWelcomeDeskSettingsAndFeatureGuideJapaneseCopy() {
        XCTAssertNotEqual(
            WelcomeDeskCopy.noWorkspaceStarterHint(language: .japanese),
            WelcomeDeskCopy.noWorkspaceStarterHint(language: .english)
        )
        XCTAssertNotEqual(
            WelcomeDeskCopy.starterGuideCardTitle(language: .japanese),
            WelcomeDeskCopy.starterGuideCardTitle(language: .english)
        )
        XCTAssertNotEqual(
            WelcomeDeskCopy.starterGuideCardBody(language: .japanese),
            WelcomeDeskCopy.starterGuideCardBody(language: .english)
        )
        XCTAssertEqual(PKSNotesSettingsCopy.windowTitle(language: .english), "Leafspan Settings")
        XCTAssertEqual(PKSNotesSettingsCopy.windowTitle(language: .simplifiedChinese), "Leafspan 设置")
        XCTAssertEqual(PKSNotesSettingsCopy.windowTitle(language: .japanese), "Leafspan 設定")

        for card in LeafspanFeatureGuideCatalog.cards {
            XCTAssertNotEqual(
                card.title(language: AppLanguage.japanese.studyLanguage),
                card.title(language: AppLanguage.english.studyLanguage),
                "Expected JA feature guide title for \(card.id)"
            )
            XCTAssertNotEqual(
                card.summary(language: AppLanguage.japanese.studyLanguage),
                card.summary(language: AppLanguage.english.studyLanguage),
                "Expected JA feature guide summary for \(card.id)"
            )
        }
    }
}
