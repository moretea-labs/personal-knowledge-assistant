import Foundation
import os

/// Cross-platform lightweight performance signpost and measurement utility
/// shared by macOS and iPad hosts as well as automated performance benchmarks.
public enum LeafspanPerfCategory: String, Sendable, CaseIterable {
    case workspaceScan = "workspace_scan"
    case diagramLayout = "diagram_layout"
    case diagramRender = "diagram_render"
    case pdfRender = "pdf_render"
    case pdfPersist = "pdf_persist"
    case searchQuery = "search_query"
    case markdownLoad = "markdown_load"
    case markdownRender = "markdown_render"
}

public struct LeafspanPerfMeasurement<Value>: Sendable where Value: Sendable {
    public let value: Value
    public let elapsedMilliseconds: Double
}

public enum LeafspanPerfSignpost {
    public static let subsystem = "com.moretea.pks.notes.perf"

    private static let logger = OSLog(subsystem: subsystem, category: .pointsOfInterest)

    /// Executes `operation`, emits an `os_signpost` interval for Instruments/MetricKit,
    /// and returns both the operation's result and its monotonic wall-clock duration in ms.
    @discardableResult
    public static func measure<T>(
        _ category: LeafspanPerfCategory,
        label: StaticString = "LeafspanPerf",
        operation: () throws -> T
    ) rethrows -> (value: T, elapsedMilliseconds: Double) {
        let signpostID = OSSignpostID(log: logger)
        os_signpost(.begin, log: logger, name: label, signpostID: signpostID, "%{public}s", category.rawValue)
        let start = ProcessInfo.processInfo.systemUptime
        defer {
            os_signpost(.end, log: logger, name: label, signpostID: signpostID, "%{public}s", category.rawValue)
        }
        let value = try operation()
        let elapsedMs = (ProcessInfo.processInfo.systemUptime - start) * 1_000.0
        return (value, elapsedMs)
    }

    /// Async variant of `measure` for workspace scan, indexing, and background flush workflows.
    @discardableResult
    public static func measureAsync<T>(
        _ category: LeafspanPerfCategory,
        label: StaticString = "LeafspanPerfAsync",
        operation: () async throws -> T
    ) async rethrows -> (value: T, elapsedMilliseconds: Double) {
        let signpostID = OSSignpostID(log: logger)
        os_signpost(.begin, log: logger, name: label, signpostID: signpostID, "%{public}s", category.rawValue)
        let start = ProcessInfo.processInfo.systemUptime
        defer {
            os_signpost(.end, log: logger, name: label, signpostID: signpostID, "%{public}s", category.rawValue)
        }
        let value = try await operation()
        let elapsedMs = (ProcessInfo.processInfo.systemUptime - start) * 1_000.0
        return (value, elapsedMs)
    }

    /// Formats a standardized log line parsed by `run_leafspan_nightly_regression.py`'s
    /// `perf-benchmarks` stage to track trends and enforce regression thresholds.
    public static func formatMetricLine(metric: String, milliseconds: Double, budgetMilliseconds: Double) -> String {
        String(
            format: "[LeafspanPerf] metric=%@ ms=%.3f budget_ms=%.3f",
            metric,
            milliseconds,
            budgetMilliseconds
        )
    }
}
