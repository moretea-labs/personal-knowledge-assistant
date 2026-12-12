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
    }
}
