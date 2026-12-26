import Foundation
import XCTest
@testable import LeafspanShared

final class ResourceGovernanceTests: XCTestCase {
    func testCostLRUEvictsBeforeInsertingNearIntMaxWithoutOverflow() {
        let cache = LeafspanCostLRU<String, String>(maxCostBytes: Int.max, maxCount: 10)
        let halfPlus = (Int.max / 2) + 10

        cache.insert("first", forKey: "a", costBytes: halfPlus)
        XCTAssertEqual(cache.value(forKey: "a"), "first")
        XCTAssertEqual(cache.metrics().currentCostBytes, halfPlus)

        // Previously triggered signed Int overflow before evictIfNeeded ran.
        cache.insert("second", forKey: "b", costBytes: halfPlus)
        XCTAssertNil(cache.value(forKey: "a"))
        XCTAssertEqual(cache.value(forKey: "b"), "second")
        XCTAssertEqual(cache.metrics().count, 1)
        XCTAssertEqual(cache.metrics().currentCostBytes, halfPlus)
        XCTAssertEqual(cache.metrics().evictions, 1)
    }

    func testCostLRUUpdateExistingEntryEvictsOthersBeforeOverflowing() {
        let cache = LeafspanCostLRU<String, String>(maxCostBytes: Int.max, maxCount: 10)
        let halfPlus = (Int.max / 2) + 10

        cache.insert("alpha", forKey: "a", costBytes: halfPlus)
        cache.insert("beta", forKey: "b", costBytes: 100)
        XCTAssertEqual(cache.metrics().count, 2)

        // Expanding "b" to Int.max must evict "a" without overflowing or evicting "b" itself.
        cache.insert("beta-huge", forKey: "b", costBytes: Int.max)
        XCTAssertNil(cache.value(forKey: "a"))
        XCTAssertEqual(cache.value(forKey: "b"), "beta-huge")
        XCTAssertEqual(cache.metrics().count, 1)
        XCTAssertEqual(cache.metrics().currentCostBytes, Int.max)
    }

    func testCostLRUEvictionOrderCountCapAndOversizedRejection() {
        let cache = LeafspanCostLRU<String, Int>(maxCostBytes: 100, maxCount: 2)
        cache.insert(1, forKey: "a", costBytes: 40)
        cache.insert(2, forKey: "b", costBytes: 40)

        // Access "a" so "b" becomes LRU.
        XCTAssertEqual(cache.value(forKey: "a"), 1)

        // Inserting "c" hits maxCount=2 and evicts "b".
        cache.insert(3, forKey: "c", costBytes: 40)
        XCTAssertNil(cache.value(forKey: "b"))
        XCTAssertEqual(cache.value(forKey: "a"), 1)
        XCTAssertEqual(cache.value(forKey: "c"), 3)

        // Oversized entry is rejected without evicting existing warm entries.
        cache.insert(99, forKey: "huge", costBytes: 101)
        XCTAssertNil(cache.value(forKey: "huge"))
        XCTAssertEqual(cache.value(forKey: "a"), 1)
        XCTAssertEqual(cache.value(forKey: "c"), 3)

        // Updating an existing key to an oversized cost removes that key only.
        cache.insert(999, forKey: "a", costBytes: 101)
        XCTAssertNil(cache.value(forKey: "a"))
        XCTAssertEqual(cache.value(forKey: "c"), 3)
        XCTAssertEqual(cache.metrics().currentCostBytes, 40)
    }

    func testCostLRUTrimAndRestoreBudget() {
        let cache = LeafspanCostLRU<String, Int>(maxCostBytes: 100, maxCount: 4)
        cache.insert(1, forKey: "a", costBytes: 30)
        cache.insert(2, forKey: "b", costBytes: 30)
        cache.insert(3, forKey: "c", costBytes: 30)

        cache.trim(toFraction: 0.5)
        XCTAssertEqual(cache.metrics().maxCostBytes, 50)
        XCTAssertEqual(cache.metrics().maxCount, 2)
        XCTAssertEqual(cache.metrics().count, 1)
        XCTAssertEqual(cache.value(forKey: "c"), 3)

        cache.trim(toFraction: 0.0)
        XCTAssertEqual(cache.metrics().count, 0)
        XCTAssertEqual(cache.metrics().maxCostBytes, 0)
        XCTAssertEqual(cache.metrics().maxCount, 0)

        cache.insert(4, forKey: "d", costBytes: 10)
        XCTAssertNil(cache.value(forKey: "d"))

        cache.trim(toFraction: 1.0)
        XCTAssertEqual(cache.metrics().maxCostBytes, 100)
        XCTAssertEqual(cache.metrics().maxCount, 4)
        cache.insert(5, forKey: "e", costBytes: 10)
        XCTAssertEqual(cache.value(forKey: "e"), 5)

        cache.trim(toFraction: .nan)
        XCTAssertEqual(cache.metrics().count, 0)
        XCTAssertEqual(cache.metrics().maxCostBytes, 0)
    }

    func testCostLRUTrimNearIntMaxDoesNotTrapOnDoubleRounding() {
        let nearMaxCost = Int.max - 100
        let nearMaxCount = Int.max - 100
        let cache = LeafspanCostLRU<String, String>(maxCostBytes: nearMaxCost, maxCount: nearMaxCount)
        cache.insert("item", forKey: "k", costBytes: 64)

        // Double(Int.max - 100) rounds up to 2^63; Int(...) would trap without the guard.
        cache.trim(toFraction: 1.0)
        XCTAssertEqual(cache.metrics().maxCostBytes, nearMaxCost)
        XCTAssertEqual(cache.metrics().maxCount, nearMaxCount)
        XCTAssertEqual(cache.value(forKey: "k"), "item")

        cache.trim(toFraction: 0.9999999999999999)
        XCTAssertGreaterThan(cache.metrics().maxCostBytes, 0)
        XCTAssertLessThanOrEqual(cache.metrics().maxCostBytes, nearMaxCost)
        XCTAssertGreaterThan(cache.metrics().maxCount, 0)
        XCTAssertLessThanOrEqual(cache.metrics().maxCount, nearMaxCount)

        let exactMaxCache = LeafspanCostLRU<String, String>(maxCostBytes: Int.max, maxCount: Int.max)
        exactMaxCache.trim(toFraction: 1.0)
        XCTAssertEqual(exactMaxCache.metrics().maxCostBytes, Int.max)
        XCTAssertEqual(exactMaxCache.metrics().maxCount, Int.max)
    }

    func testSystemPressureSnapshotBudgetProfileMatrix() {
        let normal = LeafspanSystemPressureSnapshot().budgetProfile
        XCTAssertEqual(normal.cacheScaleFactor, 1.0)
        XCTAssertEqual(normal.maxConcurrentBackgroundJobs, 3)
        XCTAssertTrue(normal.allowsBackgroundPrewarm)
        XCTAssertTrue(normal.allowsDiskCacheWrites)

        let lowDisk = LeafspanSystemPressureSnapshot(isLowDiskSpace: true).budgetProfile
        XCTAssertEqual(lowDisk.cacheScaleFactor, 0.75)
        XCTAssertEqual(lowDisk.maxConcurrentBackgroundJobs, 2)
        XCTAssertTrue(lowDisk.allowsBackgroundPrewarm)
        XCTAssertFalse(lowDisk.allowsDiskCacheWrites)

        let warning = LeafspanSystemPressureSnapshot(memoryPressure: .warning).budgetProfile
        XCTAssertEqual(warning.cacheScaleFactor, 0.5)
        XCTAssertEqual(warning.maxConcurrentBackgroundJobs, 1)
        XCTAssertFalse(warning.allowsBackgroundPrewarm)
        XCTAssertTrue(warning.allowsDiskCacheWrites)

        let warningLowDisk = LeafspanSystemPressureSnapshot(thermalState: .serious, isLowDiskSpace: true).budgetProfile
        XCTAssertEqual(warningLowDisk.cacheScaleFactor, 0.5)
        XCTAssertFalse(warningLowDisk.allowsDiskCacheWrites)

        for critical in [
            LeafspanSystemPressureSnapshot(memoryPressure: .critical),
            LeafspanSystemPressureSnapshot(thermalState: .critical),
            LeafspanSystemPressureSnapshot(isBackgrounded: true),
            LeafspanSystemPressureSnapshot(isAsleep: true),
        ] {
            let profile = critical.budgetProfile
            XCTAssertEqual(profile.cacheScaleFactor, 0.0)
            XCTAssertEqual(profile.maxConcurrentBackgroundJobs, 0)
            XCTAssertFalse(profile.allowsBackgroundPrewarm)
            XCTAssertFalse(profile.allowsDiskCacheWrites)
        }
    }
}
