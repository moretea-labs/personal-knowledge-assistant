import Foundation

/// Shared editor engine preference across macOS, iPadOS, and iOS.
/// Defaults to Typora-style live WYSIWYG (`livePreview`) while preserving
/// lossless 1-click switching to classic raw source & split preview (`classicSource`).
public enum LeafspanMarkdownEditorEngineMode: String, Codable, CaseIterable, Sendable {
    case livePreview
    case classicSource

    public static let userDefaultsKey = "leafspan.markdownEditorEngineMode"

    public static func restored(from rawValue: String?) -> LeafspanMarkdownEditorEngineMode {
        guard let rawValue, let mode = LeafspanMarkdownEditorEngineMode(rawValue: rawValue) else {
            return .livePreview
        }
        return mode
    }
}

/// Parsed YAML frontmatter summary for collapsing raw YAML into a top tag capsule bar.
public struct LeafspanLiveFrontmatterSummary: Equatable, Sendable {
    public let range: NSRange
    public let tags: [String]
    public let propertyCount: Int

    public init(range: NSRange, tags: [String], propertyCount: Int) {
        self.range = range
        self.tags = tags
        self.propertyCount = propertyCount
    }
}

/// Result of splitting optional leading YAML frontmatter (`---` ... `---` / `...`) from Markdown body.
public struct LeafspanFrontmatterSplit: Equatable, Sendable {
    public let summary: LeafspanLiveFrontmatterSummary?
    public let body: String
    public let bodyStartLineIndex: Int

    public init(summary: LeafspanLiveFrontmatterSummary?, body: String, bodyStartLineIndex: Int) {
        self.summary = summary
        self.body = body
        self.bodyStartLineIndex = bodyStartLineIndex
    }
}

public extension LeafspanLiveFrontmatterSummary {
    /// Returns the 0-based line index (in `\n`-split lines) immediately following
    /// optional leading YAML frontmatter (`---` ... `---` / `...`), or `0` when absent.
    static func bodyStartLineIndex(in source: String) -> Int {
        guard let summary = LeafspanLiveMarkdownEngine.extractFrontmatter(in: source) else {
            return 0
        }
        let ns = source as NSString
        let end = min(ns.length, NSMaxRange(summary.range))
        var newlineCount = 0
        for idx in 0..<end where ns.character(at: idx) == 0x0A {
            newlineCount += 1
        }
        let endsWithNewline = end > 0 && (ns.character(at: end - 1) == 0x0A || ns.character(at: end - 1) == 0x0D)
        return endsWithNewline ? newlineCount : (newlineCount + 1)
    }

    /// Splits leading YAML frontmatter from the Markdown body while reporting the 0-based
    /// line index where body content begins in `\n`-split source lines.
    static func split(in source: String) -> LeafspanFrontmatterSplit {
        let normalizedSource = source.hasPrefix("\u{FEFF}") ? String(source.dropFirst()) : source
        guard let summary = LeafspanLiveMarkdownEngine.extractFrontmatter(in: normalizedSource) else {
            return LeafspanFrontmatterSplit(summary: nil, body: normalizedSource, bodyStartLineIndex: 0)
        }
        let ns = normalizedSource as NSString
        let end = min(ns.length, NSMaxRange(summary.range))
        let body = ns.substring(from: end)
        let bodyStartLineIndex = bodyStartLineIndex(in: normalizedSource)
        return LeafspanFrontmatterSplit(summary: summary, body: body, bodyStartLineIndex: bodyStartLineIndex)
    }
}

public enum LeafspanCalloutKind: String, Equatable, Sendable {
    case note
    case tip
    case important
    case warning
    case caution
}

public enum LeafspanLiveMarkdownLineKind: Equatable, Sendable {
    case frontmatter
    case heading(level: Int)
    case taskItem(checked: Bool, checkboxRange: NSRange)
    case bulletList
    case orderedList
    case blockquote
    case calloutHeader(kind: LeafspanCalloutKind)
    case codeFence(isOpening: Bool)
    case codeBlockBody
    case mathBlockDelimiter(isOpening: Bool)
    case mathBlockBody
    case tableRow(isSeparator: Bool)
    case horizontalRule
    case referenceDefinition
    case footnoteDefinition
    case paragraph
}

public enum LeafspanLiveMarkdownInlineSpan: Equatable, Sendable {
    case bold(contentRange: NSRange, leadingSyntax: NSRange, trailingSyntax: NSRange)
    case italic(contentRange: NSRange, leadingSyntax: NSRange, trailingSyntax: NSRange)
    case boldItalic(contentRange: NSRange, leadingSyntax: NSRange, trailingSyntax: NSRange)
    case strikethrough(contentRange: NSRange, leadingSyntax: NSRange, trailingSyntax: NSRange)
    case highlight(contentRange: NSRange, leadingSyntax: NSRange, trailingSyntax: NSRange)
    case inlineCode(contentRange: NSRange, leadingSyntax: NSRange, trailingSyntax: NSRange)
    case inlineMath(contentRange: NSRange, leadingSyntax: NSRange, trailingSyntax: NSRange)
    case image(altRange: NSRange, path: String, leadingSyntax: NSRange, trailingSyntax: NSRange)
    case link(labelRange: NSRange, urlString: String, leadingSyntax: NSRange, trailingSyntax: NSRange)
    case wikiLink(labelRange: NSRange, target: String, leadingSyntax: NSRange, trailingSyntax: NSRange)
    case footnoteReference(labelRange: NSRange, leadingSyntax: NSRange, trailingSyntax: NSRange)
}

public enum LeafspanTableAlignment: String, Codable, Equatable, Sendable {
    case none
    case left
    case center
    case right

    public var markdownSeparator: String {
        switch self {
        case .none: "---"
        case .left: ":---"
        case .center: ":---:"
        case .right: "---:"
        }
    }

    public var next: LeafspanTableAlignment {
        switch self {
        case .none: .left
        case .left: .center
        case .center: .right
        case .right: .none
        }
    }
}

public struct LeafspanLiveMarkdownTable: Equatable, Sendable {
    public let range: NSRange
    public let headers: [String]
    public let alignments: [LeafspanTableAlignment]
    public let rows: [[String]]

    public init(
        range: NSRange,
        headers: [String],
        alignments: [LeafspanTableAlignment],
        rows: [[String]]
    ) {
        self.range = range
        self.headers = headers
        self.alignments = alignments
        self.rows = rows
    }

    public func updatingHeader(at column: Int, to value: String) -> LeafspanLiveMarkdownTable {
        guard headers.indices.contains(column) else { return self }
        var nextHeaders = headers
        nextHeaders[column] = value
        return LeafspanLiveMarkdownTable(range: range, headers: nextHeaders, alignments: alignments, rows: rows)
    }

    public func updatingCell(row: Int, column: Int, to value: String) -> LeafspanLiveMarkdownTable {
        guard rows.indices.contains(row), headers.indices.contains(column) else { return self }
        var nextRows = rows
        var targetRow = nextRows[row]
        while targetRow.count < headers.count { targetRow.append("") }
        targetRow[column] = value
        nextRows[row] = targetRow
        return LeafspanLiveMarkdownTable(range: range, headers: headers, alignments: alignments, rows: nextRows)
    }

    public func addingRow() -> LeafspanLiveMarkdownTable {
        let emptyRow = Array(repeating: "", count: max(1, headers.count))
        return LeafspanLiveMarkdownTable(range: range, headers: headers, alignments: alignments, rows: rows + [emptyRow])
    }

    public func removingRow(at row: Int) -> LeafspanLiveMarkdownTable {
        guard rows.indices.contains(row) else { return self }
        var nextRows = rows
        nextRows.remove(at: row)
        return LeafspanLiveMarkdownTable(range: range, headers: headers, alignments: alignments, rows: nextRows)
    }

    public func addingColumn(title: String = "Column") -> LeafspanLiveMarkdownTable {
        let nextHeaders = headers + [title]
        let nextAlignments = alignments + [.none]
        let nextRows = rows.map { row in
            var padded = row
            while padded.count < headers.count { padded.append("") }
            return padded + [""]
        }
        return LeafspanLiveMarkdownTable(range: range, headers: nextHeaders, alignments: nextAlignments, rows: nextRows)
    }

    public func removingColumn(at column: Int) -> LeafspanLiveMarkdownTable {
        guard headers.count > 1, headers.indices.contains(column) else { return self }
        var nextHeaders = headers
        nextHeaders.remove(at: column)
        var nextAlignments = alignments
        if nextAlignments.indices.contains(column) {
            nextAlignments.remove(at: column)
        }
        let nextRows = rows.map { row in
            var copy = row
            if copy.indices.contains(column) { copy.remove(at: column) }
            return copy
        }
        return LeafspanLiveMarkdownTable(range: range, headers: nextHeaders, alignments: nextAlignments, rows: nextRows)
    }

    public func cyclingAlignment(at column: Int) -> LeafspanLiveMarkdownTable {
        guard headers.indices.contains(column) else { return self }
        var nextAlignments = alignments
        while nextAlignments.count < headers.count { nextAlignments.append(.none) }
        nextAlignments[column] = nextAlignments[column].next
        return LeafspanLiveMarkdownTable(range: range, headers: headers, alignments: nextAlignments, rows: rows)
    }

    public func serializedMarkdown() -> String {
        let colCount = max(1, headers.count)
        func escapedCell(_ raw: String) -> String {
            raw.replacingOccurrences(of: "|", with: "\\|")
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespaces)
        }
        let headerLine = "| " + (0..<colCount).map { i in
            let cell = headers.indices.contains(i) ? escapedCell(headers[i]) : ""
            return cell.isEmpty ? " " : cell
        }.joined(separator: " | ") + " |"

        let separatorLine = "| " + (0..<colCount).map { i in
            let align = alignments.indices.contains(i) ? alignments[i] : .none
            return align.markdownSeparator
        }.joined(separator: " | ") + " |"

        let bodyLines = rows.map { row in
            "| " + (0..<colCount).map { i in
                let cell = row.indices.contains(i) ? escapedCell(row[i]) : ""
                return cell.isEmpty ? " " : cell
            }.joined(separator: " | ") + " |"
        }

        return ([headerLine, separatorLine] + bodyLines).joined(separator: "\n")
    }

    public func replacing(in source: String) -> String {
        let ns = source as NSString
        let safeLoc = min(max(0, range.location), ns.length)
        let safeLen = min(max(0, range.length), ns.length - safeLoc)
        return ns.replacingCharacters(in: NSRange(location: safeLoc, length: safeLen), with: serializedMarkdown())
    }

    private static let linkDisplayRegex = try? NSRegularExpression(
        pattern: #"\[([^\]\n]+)\](?:\(([^)\n]+)\)|\[[^\]\n]*\])"#
    )

    /// Formats a Markdown table cell for compact preview display (strips link syntax
    /// while leaving raw Markdown untouched for lossless visual table editing).
    public static func displayCellText(_ raw: String) -> String {
        guard raw.contains("["), let regex = Self.linkDisplayRegex else { return raw }
        let range = NSRange(location: 0, length: (raw as NSString).length)
        return regex.stringByReplacingMatches(in: raw, range: range, withTemplate: "$1")
    }
}

/// Stateful wrapper for visual Markdown table editors on macOS and iPadOS.
/// Tracks stable column/row UUID identities across deletions so SwiftUI TextField
/// focus never jumps to adjacent rows or columns, and provides bounded undo/redo
/// plus unsaved-change detection for structural edits.
public struct LeafspanTableEditorState: Equatable, Sendable {
    public struct Snapshot: Equatable, Sendable {
        public let table: LeafspanLiveMarkdownTable
        public let columnIDs: [UUID]
        public let rowIDs: [UUID]

        public init(table: LeafspanLiveMarkdownTable, columnIDs: [UUID], rowIDs: [UUID]) {
            self.table = table
            self.columnIDs = columnIDs
            self.rowIDs = rowIDs
        }
    }

    public static let maxUndoDepth = 50

    public let initialTable: LeafspanLiveMarkdownTable
    public private(set) var table: LeafspanLiveMarkdownTable
    public private(set) var columnIDs: [UUID]
    public private(set) var rowIDs: [UUID]
    private var undoStack: [Snapshot] = []
    private var redoStack: [Snapshot] = []

    public init(initialTable: LeafspanLiveMarkdownTable) {
        self.initialTable = initialTable
        self.table = initialTable
        self.columnIDs = (0..<initialTable.headers.count).map { _ in UUID() }
        self.rowIDs = (0..<initialTable.rows.count).map { _ in UUID() }
    }

    public var hasUnsavedChanges: Bool { table != initialTable }
    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    public func columnIndex(for id: UUID) -> Int? {
        columnIDs.firstIndex(of: id)
    }

    public func rowIndex(for id: UUID) -> Int? {
        rowIDs.firstIndex(of: id)
    }

    private func currentSnapshot() -> Snapshot {
        Snapshot(table: table, columnIDs: columnIDs, rowIDs: rowIDs)
    }

    private mutating func recordUndoSnapshot() {
        undoStack.append(currentSnapshot())
        if undoStack.count > Self.maxUndoDepth {
            undoStack.removeFirst(undoStack.count - Self.maxUndoDepth)
        }
        redoStack.removeAll()
    }

    private mutating func apply(_ snapshot: Snapshot) {
        table = snapshot.table
        columnIDs = snapshot.columnIDs
        rowIDs = snapshot.rowIDs
    }

    public mutating func updateHeader(at column: Int, to value: String) {
        let updated = table.updatingHeader(at: column, to: value)
        guard updated != table else { return }
        table = updated
    }

    public mutating func updateCell(row: Int, column: Int, to value: String) {
        let updated = table.updatingCell(row: row, column: column, to: value)
        guard updated != table else { return }
        table = updated
    }

    public mutating func addRow() {
        recordUndoSnapshot()
        table = table.addingRow()
        rowIDs.append(UUID())
    }

    public mutating func removeRow(at row: Int) {
        guard table.rows.indices.contains(row), rowIDs.indices.contains(row) else { return }
        recordUndoSnapshot()
        table = table.removingRow(at: row)
        rowIDs.remove(at: row)
    }

    public mutating func addColumn(title: String = "Column") {
        recordUndoSnapshot()
        table = table.addingColumn(title: title)
        columnIDs.append(UUID())
    }

    public mutating func removeColumn(at column: Int) {
        guard table.headers.count > 1,
              table.headers.indices.contains(column),
              columnIDs.indices.contains(column) else { return }
        recordUndoSnapshot()
        table = table.removingColumn(at: column)
        columnIDs.remove(at: column)
    }

    public mutating func cycleAlignment(at column: Int) {
        guard table.headers.indices.contains(column) else { return }
        recordUndoSnapshot()
        table = table.cyclingAlignment(at: column)
    }

    @discardableResult
    public mutating func undo() -> Bool {
        guard let previous = undoStack.popLast() else { return false }
        redoStack.append(currentSnapshot())
        apply(previous)
        return true
    }

    @discardableResult
    public mutating func redo() -> Bool {
        guard let next = redoStack.popLast() else { return false }
        undoStack.append(currentSnapshot())
        apply(next)
        return true
    }
}

public enum LeafspanLiveRichBlockKind: Equatable, Sendable {
    case image(alt: String, path: String)
    case leafnoteEmbed(path: String, pageIndex: Int, caption: String)
    case math(source: String)
    case mermaid(source: String)
    case table(LeafspanLiveMarkdownTable)

    public func hasSameCase(as other: LeafspanLiveRichBlockKind) -> Bool {
        switch (self, other) {
        case (.image, .image),
             (.leafnoteEmbed, .leafnoteEmbed),
             (.math, .math),
             (.mermaid, .mermaid),
             (.table, .table):
            return true
        default:
            return false
        }
    }
}

public struct LeafspanLiveRichBlock: Equatable, Identifiable, Sendable {
    public let id: String
    public let range: NSRange
    public let kind: LeafspanLiveRichBlockKind

    public init(id: String, range: NSRange, kind: LeafspanLiveRichBlockKind) {
        self.id = id
        self.range = range
        self.kind = kind
    }

    public func isActive(selection: NSRange) -> Bool {
        let selStart = selection.location
        let selEnd = selection.location + selection.length
        let rStart = range.location
        let rEnd = NSMaxRange(range)
        if selection.length == 0 {
            return selStart >= rStart && selStart <= rEnd
        }
        return selStart <= rEnd && selEnd >= rStart
    }

    /// Preserves open rich-block source-edit IDs across a full re-parse when prior
    /// `shiftingRichBlocks` updated `previousBlocks` ranges while keeping their original IDs.
    public static func remappingShiftedEditingIDs(
        _ editingIDs: Set<String>,
        previousBlocks: [LeafspanLiveRichBlock],
        updatedBlocks: [LeafspanLiveRichBlock]
    ) -> Set<String> {
        guard !editingIDs.isEmpty else { return editingIDs }
        let updatedIDs = Set(updatedBlocks.map(\.id))
        let prevByID = Dictionary(previousBlocks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var next: Set<String> = []
        for id in editingIDs {
            if updatedIDs.contains(id) {
                next.insert(id)
            } else if let prev = prevByID[id],
                      let match = updatedBlocks.first(where: { $0.range == prev.range && $0.kind.hasSameCase(as: prev.kind) }) {
                next.insert(match.id)
            }
        }
        return next
    }
}

public struct LeafspanLiveMarkdownLine: Equatable, Sendable {
    public let lineRange: NSRange
    public let fullLineRange: NSRange
    public let kind: LeafspanLiveMarkdownLineKind
    public let syntaxPrefixRange: NSRange?
    public let inlineSpans: [LeafspanLiveMarkdownInlineSpan]

    public init(
        lineRange: NSRange,
        fullLineRange: NSRange,
        kind: LeafspanLiveMarkdownLineKind,
        syntaxPrefixRange: NSRange?,
        inlineSpans: [LeafspanLiveMarkdownInlineSpan]
    ) {
        self.lineRange = lineRange
        self.fullLineRange = fullLineRange
        self.kind = kind
        self.syntaxPrefixRange = syntaxPrefixRange
        self.inlineSpans = inlineSpans
    }

    /// Returns true if the caret or selection touches this line.
    public func isActive(selection: NSRange) -> Bool {
        let selStart = selection.location
        let selEnd = selection.location + selection.length
        let lineStart = lineRange.location
        let lineEnd = lineRange.location + lineRange.length
        if selection.length == 0 {
            return selStart >= lineStart && selStart <= lineEnd
        }
        return selStart <= lineEnd && selEnd >= lineStart
    }
}

public struct LeafspanLiveMarkdownDocument: Equatable, Sendable {
    public let source: String
    public let frontmatter: LeafspanLiveFrontmatterSummary?
    public let lines: [LeafspanLiveMarkdownLine]
    public let richBlocks: [LeafspanLiveRichBlock]

    public init(
        source: String,
        frontmatter: LeafspanLiveFrontmatterSummary?,
        lines: [LeafspanLiveMarkdownLine],
        richBlocks: [LeafspanLiveRichBlock] = []
    ) {
        self.source = source
        self.frontmatter = frontmatter
        self.lines = lines
        self.richBlocks = richBlocks
    }
}

