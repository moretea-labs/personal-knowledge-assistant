import Foundation
import XCTest
@testable import PKSNotes

final class ProAccessTests: XCTestCase {
    func testUnitTestProcessIsNotAnAuthorizedQABundle() {
        XCTAssertFalse(ProAccess.isLocalQA)
    }

    func testFreeTierKeepsAdvancedActionsLocked() {
        for feature in ProAccess.Feature.allCases {
            XCTAssertFalse(ProAccess.allows(feature, unlocked: false))
            XCTAssertTrue(ProAccess.shouldShowBadge(for: feature, unlocked: false))
        }
    }

    func testVerifiedEntitlementUnlocksOnlyKnownAdvancedActions() {
        for feature in ProAccess.Feature.allCases {
            XCTAssertTrue(ProAccess.allows(feature, unlocked: true))
            XCTAssertFalse(ProAccess.shouldShowBadge(for: feature, unlocked: true))
        }
    }

    func testStoreKitFixtureUsesTheProductionNonConsumableID() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "PKSNotes", withExtension: "storekit"))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let products = try XCTUnwrap(json["products"] as? [[String: Any]])
        XCTAssertEqual(products.count, 1)
        XCTAssertEqual(products[0]["productID"] as? String, ProAccess.productID)
        XCTAssertEqual(products[0]["type"] as? String, "NonConsumable")
    }
}
