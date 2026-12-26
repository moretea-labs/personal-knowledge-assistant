import Foundation
#if os(macOS)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

// MARK: - Cost-Budgeted LRU Cache

public struct LeafspanCacheMetrics: Sendable, Equatable {
    public let count: Int
    public let currentCostBytes: Int
    public let maxCount: Int
    public let maxCostBytes: Int
    public let hits: Int
    public let misses: Int
    public let evictions: Int

    public init(
        count: Int,
        currentCostBytes: Int,
        maxCount: Int,
        maxCostBytes: Int,
        hits: Int,
        misses: Int,
        evictions: Int
    ) {
        self.count = count
        self.currentCostBytes = currentCostBytes
        self.maxCount = maxCount
        self.maxCostBytes = maxCostBytes
        self.hits = hits
        self.misses = misses
        self.evictions = evictions
    }
}

/// Thread-safe, cost-budgeted LRU cache.
///
/// Unlike `NSCache` with only `countLimit`, this enforces a deterministic byte
/// cost budget (`maxCostBytes`) alongside an optional `maxCount` cap, supports
/// deterministic pressure trimming (`trim(toFraction:)`), and exposes metrics
/// for diagnostics.
public final class LeafspanCostLRU<Key: Hashable & Sendable, Value: Sendable>: @unchecked Sendable {
    private final class Node {
        let key: Key
        var value: Value
        var costBytes: Int
        var prev: Node?
        var next: Node?

        init(key: Key, value: Value, costBytes: Int) {
            self.key = key
            self.value = value
            self.costBytes = costBytes
        }
    }

    private let lock = NSLock()
    private var map: [Key: Node] = [:]
    private var head: Node? // Most recently used
    private var tail: Node? // Least recently used

    private var baseMaxCostBytes: Int
    private var baseMaxCount: Int
    private var activeMaxCostBytes: Int
    private var activeMaxCount: Int
    private var currentCostBytes: Int = 0
    private var hits: Int = 0
    private var misses: Int = 0
    private var evictions: Int = 0

    public init(maxCostBytes: Int, maxCount: Int = Int.max) {
        let clampedCost = max(0, maxCostBytes)
        let clampedCount = max(0, maxCount)
        self.baseMaxCostBytes = clampedCost
        self.baseMaxCount = clampedCount
        self.activeMaxCostBytes = clampedCost
        self.activeMaxCount = clampedCount
    }

    public func value(forKey key: Key) -> Value? {
        lock.lock()
        defer { lock.unlock() }
        guard let node = map[key] else {
            misses += 1
            return nil
        }
        hits += 1
        moveToHead(node)
        return node.value
    }

    public func insert(_ value: Value, forKey key: Key, costBytes: Int) {
        let cost = max(1, costBytes)
        lock.lock()
        defer { lock.unlock() }

        if activeMaxCostBytes == 0 || activeMaxCount == 0 {
            return
        }

        // Reject single entries larger than the active byte budget without evicting existing warm entries.
        if cost > activeMaxCostBytes {
            if let existing = map.removeValue(forKey: key) {
                currentCostBytes -= existing.costBytes
                unlink(existing)
            }
            return
        }

        if let existing = map[key] {
            currentCostBytes -= existing.costBytes
            unlink(existing)
            existing.value = value
            existing.costBytes = cost
            evictIfNeeded(
                targetCostBytes: activeMaxCostBytes,
                targetCount: activeMaxCount,
                incomingCostBytes: cost,
                incomingCount: 0
            )
            insertAtHead(existing)
            currentCostBytes += cost
        } else {
            evictIfNeeded(
                targetCostBytes: activeMaxCostBytes,
                targetCount: activeMaxCount,
                incomingCostBytes: cost,
                incomingCount: 1
            )
            let node = Node(key: key, value: value, costBytes: cost)
            map[key] = node
            insertAtHead(node)
            currentCostBytes += cost
        }
    }

    public func removeValue(forKey key: Key) {
        lock.lock()
        defer { lock.unlock() }
        guard let node = map.removeValue(forKey: key) else { return }
        currentCostBytes -= node.costBytes
        unlink(node)
    }

    public func removeAll() {
        lock.lock()
        defer { lock.unlock() }
        map.removeAll()
        head = nil
        tail = nil
        currentCostBytes = 0
    }

    /// Trims cached entries to `fraction` (0.0...1.0) of the base budget.
    /// Does not permanently alter the base budget; restores when `fraction >= 1.0`.
    public func trim(toFraction fraction: Double) {
        let clamped = min(1.0, max(0.0, fraction))
        lock.lock()
        defer { lock.unlock() }
        if clamped <= 0.0 {
            activeMaxCostBytes = 0
            activeMaxCount = 0
            evictions += map.count
            map.removeAll()
            head = nil
            tail = nil
            currentCostBytes = 0
            return
        }
        activeMaxCostBytes = Self.scaledBudget(baseMaxCostBytes, fraction: clamped)
        activeMaxCount = Self.scaledBudget(baseMaxCount, fraction: clamped)
        evictIfNeeded(targetCostBytes: activeMaxCostBytes, targetCount: activeMaxCount)
    }

    private static func scaledBudget(_ base: Int, fraction: Double) -> Int {
        guard base > 0 else { return 0 }
        if fraction >= 1.0 { return base }
        let scaled = Double(base) * fraction
        guard scaled.isFinite, scaled >= 1.0 else { return 1 }
        if scaled >= Double(Int.max) { return base }
        return min(base, Int(scaled))
    }

    public func metrics() -> LeafspanCacheMetrics {
        lock.lock()
        defer { lock.unlock() }
        return LeafspanCacheMetrics(
            count: map.count,
            currentCostBytes: currentCostBytes,
            maxCount: activeMaxCount,
            maxCostBytes: activeMaxCostBytes,
            hits: hits,
            misses: misses,
            evictions: evictions
        )
    }

    private func insertAtHead(_ node: Node) {
        node.prev = nil
        node.next = head
        head?.prev = node
        head = node
        if tail == nil {
            tail = node
        }
    }

    private func moveToHead(_ node: Node) {
        guard head !== node else { return }
        unlink(node)
        insertAtHead(node)
    }

    private func unlink(_ node: Node) {
        let prev = node.prev
        let next = node.next
        if let prev {
            prev.next = next
        } else {
            head = next
        }
        if let next {
            next.prev = prev
        } else {
            tail = prev
        }
        node.prev = nil
        node.next = nil
    }

    private func evictIfNeeded(
        targetCostBytes: Int,
        targetCount: Int,
        incomingCostBytes: Int = 0,
        incomingCount: Int = 0
    ) {
        let maxAllowedCost = max(0, targetCostBytes - incomingCostBytes)
        let maxAllowedCount = max(0, targetCount - incomingCount)
        while (currentCostBytes > maxAllowedCost || map.count > maxAllowedCount), let lru = tail {
            map.removeValue(forKey: lru.key)
            currentCostBytes -= lru.costBytes
            unlink(lru)
            evictions += 1
        }
    }
}

// MARK: - In-Flight Task Coalescer

/// Deduplicates concurrent identical async work (e.g., multi-window semantic
/// snapshot builds, thumbnail renders, or hash computations) so only one worker
/// runs per key at a time.
public final class LeafspanInFlightCoalescer<Key: Hashable & Sendable, Value: Sendable>: @unchecked Sendable {
    private struct Entry {
        let token: UUID
        let task: Task<Value, Never>
    }

    private let lock = NSLock()
    private var inFlight: [Key: Entry] = [:]

    public init() {}

    public func run(
        key: Key,
        priority: TaskPriority = .userInitiated,
        operation: @escaping @Sendable () async -> Value
    ) async -> Value {
        let task: Task<Value, Never> = lock.withLock {
            if let existing = inFlight[key] {
                return existing.task
            }
            let token = UUID()
            let created = Task.detached(priority: priority) { [weak self] in
                let result = await operation()
                self?.remove(key: key, token: token)
                return result
            }
            inFlight[key] = Entry(token: token, task: created)
            return created
        }
        return await task.value
    }

    public func cancel(key: Key) {
        let entry: Entry? = lock.withLock {
            inFlight.removeValue(forKey: key)
        }
        entry?.task.cancel()
    }

    public func cancelAll() {
        let entries: [Entry] = lock.withLock {
            let values = Array(inFlight.values)
            inFlight.removeAll()
            return values
        }
        for entry in entries {
            entry.task.cancel()
        }
    }

    private func remove(key: Key, token: UUID) {
        lock.lock()
        if inFlight[key]?.token == token {
            inFlight.removeValue(forKey: key)
        }
        lock.unlock()
    }
}

// MARK: - Shared Resource Governor

public enum LeafspanMemoryPressureLevel: Int, Sendable, Comparable {
    case normal = 0
    case warning = 1
    case critical = 2

    public static func < (lhs: LeafspanMemoryPressureLevel, rhs: LeafspanMemoryPressureLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

public struct LeafspanResourceBudgetProfile: Sendable, Equatable {
    public let cacheScaleFactor: Double
    public let maxConcurrentBackgroundJobs: Int
    public let allowsBackgroundPrewarm: Bool
    public let allowsDiskCacheWrites: Bool

    public init(
        cacheScaleFactor: Double,
        maxConcurrentBackgroundJobs: Int,
        allowsBackgroundPrewarm: Bool,
        allowsDiskCacheWrites: Bool
    ) {
        self.cacheScaleFactor = cacheScaleFactor
        self.maxConcurrentBackgroundJobs = maxConcurrentBackgroundJobs
        self.allowsBackgroundPrewarm = allowsBackgroundPrewarm
        self.allowsDiskCacheWrites = allowsDiskCacheWrites
    }
}

public struct LeafspanSystemPressureSnapshot: Sendable, Equatable {
    public var memoryPressure: LeafspanMemoryPressureLevel
    public var thermalState: ProcessInfo.ThermalState
    public var isLowPowerMode: Bool
    public var isLowDiskSpace: Bool
    public var isBackgrounded: Bool
    public var isAsleep: Bool

    public init(
        memoryPressure: LeafspanMemoryPressureLevel = .normal,
        thermalState: ProcessInfo.ThermalState = .nominal,
        isLowPowerMode: Bool = false,
        isLowDiskSpace: Bool = false,
        isBackgrounded: Bool = false,
        isAsleep: Bool = false
    ) {
        self.memoryPressure = memoryPressure
        self.thermalState = thermalState
        self.isLowPowerMode = isLowPowerMode
        self.isLowDiskSpace = isLowDiskSpace
        self.isBackgrounded = isBackgrounded
        self.isAsleep = isAsleep
    }

    public var budgetProfile: LeafspanResourceBudgetProfile {
        if isBackgrounded || isAsleep || memoryPressure == .critical || thermalState == .critical {
            return LeafspanResourceBudgetProfile(
                cacheScaleFactor: 0.0,
                maxConcurrentBackgroundJobs: 0,
                allowsBackgroundPrewarm: false,
                allowsDiskCacheWrites: false
            )
        }
        if memoryPressure == .warning || thermalState == .serious || isLowPowerMode {
            return LeafspanResourceBudgetProfile(
                cacheScaleFactor: 0.5,
                maxConcurrentBackgroundJobs: 1,
                allowsBackgroundPrewarm: false,
                allowsDiskCacheWrites: !isLowDiskSpace
            )
        }
        if isLowDiskSpace {
            return LeafspanResourceBudgetProfile(
                cacheScaleFactor: 0.75,
                maxConcurrentBackgroundJobs: 2,
                allowsBackgroundPrewarm: true,
                allowsDiskCacheWrites: false
            )
        }
        return LeafspanResourceBudgetProfile(
            cacheScaleFactor: 1.0,
            maxConcurrentBackgroundJobs: 3,
            allowsBackgroundPrewarm: true,
            allowsDiskCacheWrites: true
        )
    }
}

/// Coordinates memory pressure, thermal state, low-power mode, low disk space,
/// macOS sleep/wake, and iPad background cancellation across all shared caches
/// and background workers.
public final class LeafspanResourceGovernor: @unchecked Sendable {
    public static let shared = LeafspanResourceGovernor()

    public enum TaskScope: Sendable {
        case backgroundPrewarm
        case viewportWork
    }

    private struct RegisteredCache {
        let id: String
        let trim: @Sendable (Double) -> Void
    }

    private struct RegisteredTask {
        let scope: TaskScope
        let cancel: @Sendable () -> Void
    }

    private let lock = NSLock()
    private var state = LeafspanSystemPressureSnapshot(
        thermalState: ProcessInfo.processInfo.thermalState,
        isLowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled
    )
    private var caches: [RegisteredCache] = []
    private var tasks: [UUID: RegisteredTask] = [:]
    private var started = false
    private var memoryPressureSource: DispatchSourceMemoryPressure?
    private var observers: [NSObjectProtocol] = []
    private var lastDiskProbeAt: Date = .distantPast
    private var cachedLowDisk: Bool = false

    public init() {}

    public func start() {
        lock.lock()
        guard !started else {
            lock.unlock()
            return
        }
        started = true
        state.thermalState = ProcessInfo.processInfo.thermalState
        state.isLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        lock.unlock()

        let source = DispatchSource.makeMemoryPressureSource(
            eventMask: [.warning, .critical],
            queue: DispatchQueue.global(qos: .utility)
        )
        source.setEventHandler { [weak self, weak source] in
            guard let self, let source else { return }
            let data = source.data
            if data.contains(.critical) {
                self.updateMemoryPressure(.critical)
            } else if data.contains(.warning) {
                self.updateMemoryPressure(.warning)
            }
        }
        source.resume()

        let nc = NotificationCenter.default
        var newObservers: [NSObjectProtocol] = []
        newObservers.append(nc.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.updateThermalState(ProcessInfo.processInfo.thermalState)
        })
        newObservers.append(nc.addObserver(
            forName: Notification.Name.NSProcessInfoPowerStateDidChange,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.updateLowPowerMode(ProcessInfo.processInfo.isLowPowerModeEnabled)
        })

        #if os(macOS)
        let wsNC = NSWorkspace.shared.notificationCenter
        newObservers.append(wsNC.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.setAsleep(true)
        })
        newObservers.append(wsNC.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.setAsleep(false)
        })
        #elseif canImport(UIKit)
        newObservers.append(nc.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.updateMemoryPressure(.critical)
        })
        newObservers.append(nc.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.setBackgrounded(true)
        })
        newObservers.append(nc.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.setBackgrounded(false)
        })
        #endif

        lock.lock()
        memoryPressureSource = source
        observers.append(contentsOf: newObservers)
        lock.unlock()
    }

    public func snapshot() -> LeafspanSystemPressureSnapshot {
        lock.lock()
        defer { lock.unlock() }
        return state
    }

    public func currentBudget() -> LeafspanResourceBudgetProfile {
        snapshot().budgetProfile
    }

    public func registerCache(id: String, trim: @escaping @Sendable (Double) -> Void) {
        lock.lock()
        caches.removeAll { $0.id == id }
        caches.append(RegisteredCache(id: id, trim: trim))
        let scale = state.budgetProfile.cacheScaleFactor
        lock.unlock()
        if scale < 1.0 {
            trim(scale)
        }
    }

    @discardableResult
    public func registerTask(
        scope: TaskScope,
        cancel: @escaping @Sendable () -> Void
    ) -> UUID {
        let id = UUID()
        lock.lock()
        let profile = state.budgetProfile
        let shouldCancelImmediately = profile.maxConcurrentBackgroundJobs == 0
            || (!profile.allowsBackgroundPrewarm && scope == .backgroundPrewarm)
        if !shouldCancelImmediately {
            tasks[id] = RegisteredTask(scope: scope, cancel: cancel)
        }
        lock.unlock()
        if shouldCancelImmediately {
            cancel()
        }
        return id
    }

    public func unregisterTask(_ id: UUID) {
        lock.lock()
        tasks.removeValue(forKey: id)
        lock.unlock()
    }

    /// Checks available capacity on the volume containing `url` (cached for 15s
    /// to avoid repeated filesystem probes) and updates `isLowDiskSpace`.
    @discardableResult
    public func isLowDiskSpace(
        at url: URL,
        minimumBytes: Int64 = 512 * 1024 * 1024
    ) -> Bool {
        let now = Date()
        lock.lock()
        if now.timeIntervalSince(lastDiskProbeAt) < 15.0 {
            let cached = cachedLowDisk
            lock.unlock()
            return cached
        }
        lock.unlock()

        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        let available = values?.volumeAvailableCapacityForImportantUsage ?? Int64.max
        let low = available < minimumBytes

        lock.lock()
        lastDiskProbeAt = now
        cachedLowDisk = low
        let changed = state.isLowDiskSpace != low
        state.isLowDiskSpace = low
        lock.unlock()

        if changed {
            applyPolicy()
        }
        return low
    }

    public func updateMemoryPressure(_ level: LeafspanMemoryPressureLevel) {
        mutateState { $0.memoryPressure = level }
    }

    public func updateThermalState(_ thermalState: ProcessInfo.ThermalState) {
        mutateState { $0.thermalState = thermalState }
    }

    public func updateLowPowerMode(_ enabled: Bool) {
        mutateState { $0.isLowPowerMode = enabled }
    }

    public func updateLowDiskSpace(_ lowDisk: Bool) {
        mutateState { $0.isLowDiskSpace = lowDisk }
    }

    public func setBackgrounded(_ backgrounded: Bool) {
        mutateState { $0.isBackgrounded = backgrounded }
    }

    public func setAsleep(_ asleep: Bool) {
        mutateState { $0.isAsleep = asleep }
    }

    private func mutateState(_ update: (inout LeafspanSystemPressureSnapshot) -> Void) {
        lock.lock()
        let previous = state.budgetProfile
        update(&state)
        let current = state.budgetProfile
        lock.unlock()

        if current != previous || current.cacheScaleFactor < 1.0 {
            applyPolicy()
        }
    }

    private func applyPolicy() {
        lock.lock()
        let profile = state.budgetProfile
        let activeCaches = caches
        var tasksToCancel: [@Sendable () -> Void] = []
        if !profile.allowsBackgroundPrewarm {
            for (id, entry) in tasks where entry.scope == .backgroundPrewarm {
                tasksToCancel.append(entry.cancel)
                tasks.removeValue(forKey: id)
            }
        }
        if profile.maxConcurrentBackgroundJobs == 0 {
            for (id, entry) in tasks {
                tasksToCancel.append(entry.cancel)
                tasks.removeValue(forKey: id)
            }
        }
        lock.unlock()

        for cancel in tasksToCancel {
            cancel()
        }
        for cache in activeCaches {
            cache.trim(profile.cacheScaleFactor)
        }
    }
}
