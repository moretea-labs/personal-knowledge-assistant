import Foundation

public struct LeafspanMarkdownHeading: Identifiable, Equatable, Sendable {
    public let id: Int
    public let level: Int
    public let title: String
    public let utf16Offset: Int
    public let sectionID: Int

    public init(id: Int, level: Int, title: String, utf16Offset: Int, sectionID: Int) {
        self.id = id
        self.level = level
        self.title = title
        self.utf16Offset = utf16Offset
        self.sectionID = sectionID
    }
}

public struct LeafspanMarkdownPresentation: Equatable, Sendable {
    public let headings: [LeafspanMarkdownHeading]

    public init(headings: [LeafspanMarkdownHeading]) {
        self.headings = headings
    }

    public var documentTitle: String? {
        headings.first(where: { $0.level == 1 && $0.utf16Offset == 0 })?.title
    }

    public var scrollHeadings: [LeafspanMarkdownHeading] {
        let body = headings.filter { !($0.utf16Offset == 0 && $0.level == 1) }
        guard let firstLevel = body.map(\.level).min() else { return [] }
        return body.filter { $0.level <= firstLevel + 1 }
    }
}

/// Platform-neutral Markdown structure parsing.
///
/// This deliberately produces semantic presentation data rather than SwiftUI/AppKit/UIKit
/// views. Rich rendering stays in platform surfaces until its renderer is extracted.
public enum LeafspanMarkdownParser {
    public static func presentation(in source: String) -> LeafspanMarkdownPresentation {
        LeafspanMarkdownPresentation(headings: headings(in: source))
    }

    public static func headings(in source: String) -> [LeafspanMarkdownHeading] {
        headings(in: source, codeLines: nil)
    }

    public static func headings(
        in source: String,
        codeLines suppliedCodeLines: [Bool]?
    ) -> [LeafspanMarkdownHeading] {
        guard !Task.isCancelled else { return [] }

        let lines = source.utf8
            .split(separator: 0x0A, omittingEmptySubsequences: false)
            .map { String(decoding: $0, as: UTF8.self) }
        let codeLines: [Bool]
        if let suppliedCodeLines, suppliedCodeLines.count == lines.count {
            codeLines = suppliedCodeLines
        } else {
            codeLines = LeafspanMarkdownBlockClassifier.blockCodeLineFlags(in: source)
        }
        guard codeLines.count == lines.count else { return [] }

        let frontmatterLineCount = LeafspanLiveFrontmatterSummary.bodyStartLineIndex(in: source)
        var result: [LeafspanMarkdownHeading] = []
        var utf16Offset = 0
        var sectionID = 0
        var currentSectionHasLines = frontmatterLineCount > 0

        for (index, line) in lines.enumerated() {
            if index.isMultiple(of: 128), Task.isCancelled { return [] }
            if index >= frontmatterLineCount {
                let parseLine = (index == 0 && line.hasPrefix("\u{FEFF}")) ? String(line.dropFirst()) : line
                if !codeLines[index], let heading = heading(in: parseLine) {
                    if currentSectionHasLines { sectionID += 1 }
                    result.append(
                        LeafspanMarkdownHeading(
                            id: result.count,
                            level: heading.level,
                            title: heading.title,
                            utf16Offset: utf16Offset,
                            sectionID: sectionID
                        )
                    )
                }
                currentSectionHasLines = true
            }

            utf16Offset += line.utf16.count
            if index < lines.count - 1 { utf16Offset += 1 }
        }

        return result
    }

    public static func heading<S: StringProtocol>(
        in line: S
    ) -> (level: Int, title: String)? {
        let level = line.prefix { $0 == "#" }.count
        guard (1...6).contains(level), line.dropFirst(level).first == " " else {
            return nil
        }
        let title = String(line.dropFirst(level + 1))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        return (level, title)
    }

}