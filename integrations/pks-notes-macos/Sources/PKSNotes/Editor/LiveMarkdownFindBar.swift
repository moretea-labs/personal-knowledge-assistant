import AppKit
import LeafspanShared
import SwiftUI

struct LiveMarkdownJumpRequest: Equatable {
    let utf16Offset: Int
    var length: Int = 0
    var claimFocus: Bool = true
    var noteURL: URL? = nil
    var documentIdentity: String? = nil
    let sequence: UInt64

    func matchesTarget(noteURL currentNoteURL: URL?, documentIdentity currentDocumentIdentity: String) -> Bool {
        if let targetIdentity = documentIdentity, !targetIdentity.isEmpty {
            return targetIdentity == currentDocumentIdentity
        }
        if let targetURL = noteURL {
            return targetURL.standardizedFileURL == currentNoteURL?.standardizedFileURL
        }
        return true
    }

    func shouldPreserveAcrossIdentityChange(noteURL currentNoteURL: URL?, documentIdentity currentDocumentIdentity: String) -> Bool {
        if let targetIdentity = documentIdentity, !targetIdentity.isEmpty {
            return targetIdentity == currentDocumentIdentity
        }
        if let targetURL = noteURL {
            return targetURL.standardizedFileURL == currentNoteURL?.standardizedFileURL
        }
        return false
    }
}

struct SearchMatchJumpModifier: ViewModifier {
    @ObservedObject var model: NotesModel
    let isLivePreviewEngine: Bool
    let showingMindMap: Bool
    @FocusState.Binding var editorFocused: Bool
    @Binding var liveEditorJumpRequest: LiveMarkdownJumpRequest?
    @Binding var pendingMarkdownReveal: MarkdownEditorRevealRequest?
    let applyPendingReveal: () -> Void

    func body(content: Content) -> some View {
        content.onChange(of: model.matchJumpSequence) { _, _ in
            guard let hit = model.activeMatch,
                  let selected = model.selected,
                  model.externalBody == nil,
                  !model.loadingNote,
                  !showingMindMap else { return }
            let stdSelected = selected.standardizedFileURL
            guard hit.localFileURL?.standardizedFileURL == stdSelected else { return }
            let effectiveMode = isLivePreviewEngine ? .edit : DocumentReadingModeStore.effectiveMode(for: stdSelected.path)
            guard effectiveMode == .edit || effectiveMode == .split else { return }
            guard let matchRange = MarkdownSearchMatchLocator.matchRange(
                in: model.draft,
                headingPath: hit.headingPath,
                snippet: hit.snippet,
                query: model.matchedQuery
            ) else { return }
            editorFocused = true
            liveEditorJumpRequest = LiveMarkdownJumpRequest(
                utf16Offset: matchRange.location,
                length: matchRange.length,
                claimFocus: true,
                noteURL: stdSelected,
                documentIdentity: model.documentIdentity,
                sequence: (liveEditorJumpRequest?.sequence ?? 0) &+ 1
            )
        }
    }
}

extension LiveMarkdownTextEditor {
    struct StructureSyncResult: Equatable, Sendable {
        let updatedText: String
        let frontmatter: LeafspanLiveFrontmatterSummary?
        let richBlocks: [LeafspanLiveRichBlock]
        let segments: [MacLiveDocumentSegment]
        let referenceDefinitions: [String: String]
        let editingBlockIDs: Set<String>
        let lastSplicedTextHash: Int
        let lastSplicedTextLength: Int
    }

    nonisolated static func resetSpliceDedupSentinel(hash: inout Int, length: inout Int) {
        hash = 0
        length = -1
    }

    nonisolated static func consumeSpliceDedupSentinel(for newValue: String, hash: Int, length: inout Int) -> Bool {
        let len = (newValue as NSString).length
        if newValue.hashValue == hash && len == length {
            length = -1
            return true
        }
        return false
    }

    nonisolated static func computeTableSaveSync(
        in currentText: String,
        table: LeafspanLiveMarkdownTable,
        updatedTable: LeafspanLiveMarkdownTable,
        previousBlocks: [LeafspanLiveRichBlock],
        editingBlockIDs: Set<String>
    ) -> StructureSyncResult {
        let updatedText = updatedTable.replacing(in: currentText)
        let updatedBlocks = mightContainRichBlock(updatedText) ? LeafspanLiveMarkdownEngine.parse(updatedText).richBlocks : []
        let nextEditingIDs: Set<String>
        if updatedBlocks.isEmpty {
            nextEditingIDs = []
        } else if let editedBlock = previousBlocks.first(where: { $0.range == table.range }) {
            let replacementLen = (updatedText as NSString).length - (currentText as NSString).length + table.range.length
            nextEditingIDs = LeafspanLiveMarkdownEngine.remappingEditingBlockIDs(
                editingBlockIDs,
                previousBlocks: previousBlocks,
                editedBlock: editedBlock,
                updatedBlocks: updatedBlocks,
                replacementUTF16Length: replacementLen
            )
        } else {
            nextEditingIDs = LeafspanLiveRichBlock.remappingShiftedEditingIDs(
                editingBlockIDs,
                previousBlocks: previousBlocks,
                updatedBlocks: updatedBlocks
            )
        }
        let frontmatter = updatedText.hasPrefix("---") ? LeafspanLiveMarkdownEngine.extractFrontmatter(in: updatedText) : nil
        let segments = updatedBlocks.isEmpty ? [] : MacLiveDocumentSegment.split(text: updatedText, richBlocks: updatedBlocks)
        let refs = updatedText.contains("]:") ? LeafspanLiveMarkdownEngine.extractReferenceDefinitions(in: updatedText) : [:]
        let textChanged = updatedText != currentText
        return StructureSyncResult(
            updatedText: updatedText,
            frontmatter: frontmatter,
            richBlocks: updatedBlocks,
            segments: segments,
            referenceDefinitions: refs,
            editingBlockIDs: nextEditingIDs,
            lastSplicedTextHash: textChanged ? updatedText.hashValue : 0,
            lastSplicedTextLength: textChanged ? (updatedText as NSString).length : -1
        )
    }

    nonisolated static func computeRichBlockSourceUpdateSync(
        in currentText: String,
        block: LeafspanLiveRichBlock,
        updatedBlockSource: String,
        previousBlocks: [LeafspanLiveRichBlock],
        editingBlockIDs: Set<String>
    ) -> StructureSyncResult? {
        let currentNS = currentText as NSString
        guard block.range.location >= 0, NSMaxRange(block.range) <= currentNS.length else { return nil }
        var remaining = editingBlockIDs
        remaining.remove(block.id)
        let updatedText = currentNS.replacingCharacters(in: block.range, with: updatedBlockSource)
        let updatedBlocks = mightContainRichBlock(updatedText) ? LeafspanLiveMarkdownEngine.parse(updatedText).richBlocks : []
        let nextEditingIDs: Set<String>
        if updatedBlocks.isEmpty {
            nextEditingIDs = []
        } else {
            nextEditingIDs = LeafspanLiveMarkdownEngine.remappingEditingBlockIDs(
                remaining,
                previousBlocks: previousBlocks,
                editedBlock: block,
                updatedBlocks: updatedBlocks,
                replacementUTF16Length: (updatedBlockSource as NSString).length
            )
        }
        let frontmatter = updatedText.hasPrefix("---") ? LeafspanLiveMarkdownEngine.extractFrontmatter(in: updatedText) : nil
        let segments = updatedBlocks.isEmpty ? [] : MacLiveDocumentSegment.split(text: updatedText, richBlocks: updatedBlocks)
        let refs = updatedText.contains("]:") ? LeafspanLiveMarkdownEngine.extractReferenceDefinitions(in: updatedText) : [:]
        let textChanged = updatedText != currentText
        return StructureSyncResult(
            updatedText: updatedText,
            frontmatter: frontmatter,
            richBlocks: updatedBlocks,
            segments: segments,
            referenceDefinitions: refs,
            editingBlockIDs: nextEditingIDs,
            lastSplicedTextHash: textChanged ? updatedText.hashValue : 0,
            lastSplicedTextLength: textChanged ? (updatedText as NSString).length : -1
        )
    }
}

struct LiveMarkdownSegmentFocus: Equatable {
    let stableID: String
    let localOffset: Int
    var length: Int = 0
    var claimFocus: Bool = true
    let sequence: UInt64
}

enum LiveMarkdownCoordinatorSupport {
    static func makeLiveTheme(_ theme: NotesTheme, fontSize: CGFloat, lineSpacing: CGFloat) -> LeafspanLiveMarkdownTheme {
        let ink = NSColor(theme.ink)
        let link = NSColor(theme.linkColor)
        return LeafspanLiveMarkdownTheme(
            bodyFontSize: fontSize,
            lineSpacing: lineSpacing,
            useSerifFont: theme.typography.design == .serif,
            inkColor: ink,
            mutedInkColor: ink.withAlphaComponent(0.58),
            syntaxRevealColor: ink.withAlphaComponent(0.38),
            accentColor: link,
            linkColor: link,
            codeBackgroundColor: NSColor(theme.codeBackground),
            codeTextColor: ink,
            highlightBackgroundColor: NSColor.systemYellow.withAlphaComponent(0.28)
        )
    }

    static func applyTypingAttributes(
        to textView: LiveMarkdownNSTextView,
        storage: NSTextStorage,
        savedSelection: NSRange,
        theme: NotesTheme,
        fontSize: CGFloat,
        lineSpacing: CGFloat
    ) {
        let fallbackFont: NSFont
        if theme.typography.design == .serif,
           let descriptor = NSFont.systemFont(ofSize: fontSize).fontDescriptor.withDesign(.serif),
           let serifFont = NSFont(descriptor: descriptor, size: fontSize) {
            fallbackFont = serifFont
        } else {
            fallbackFont = NSFont.systemFont(ofSize: fontSize)
        }
        let baseParagraph = NSMutableParagraphStyle()
        baseParagraph.lineSpacing = lineSpacing
        baseParagraph.paragraphSpacing = max(4, lineSpacing * 0.65)
        var resolvedTyping: [NSAttributedString.Key: Any] = [
            .font: fallbackFont,
            .foregroundColor: NSColor(theme.ink),
            .paragraphStyle: baseParagraph
        ]
        if storage.length > 0 {
            let sampleIndex = savedSelection.location > 0 ? min(savedSelection.location - 1, storage.length - 1) : 0
            let attrs = storage.attributes(at: sampleIndex, effectiveRange: nil)
            if let sampledFont = attrs[.font] as? NSFont, sampledFont.pointSize >= 1.0 { resolvedTyping[.font] = sampledFont }
            if let sampledColor = attrs[.foregroundColor] as? NSColor, sampledColor != .clear { resolvedTyping[.foregroundColor] = sampledColor }
            if let sampledParagraph = attrs[.paragraphStyle] as? NSParagraphStyle,
               sampledParagraph.maximumLineHeight == 0 || sampledParagraph.maximumLineHeight >= 1.0 {
                resolvedTyping[.paragraphStyle] = sampledParagraph
            }
        }
        textView.typingAttributes = resolvedTyping
    }
}

enum LiveMarkdownFindHistory {
    static let storageKey = "leafspan.macos.find.recentQueries"
    static let maxEntries = 8

    static func load(defaults: UserDefaults = .standard) -> [String] {
        guard let stored = defaults.stringArray(forKey: storageKey) else { return [] }
        return normalized(stored)
    }

    @discardableResult
    static func record(_ query: String, into existing: [String], defaults: UserDefaults = .standard) -> [String] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return existing }
        var updated = existing.filter { $0 != trimmed }
        updated.insert(trimmed, at: 0)
        if updated.count > maxEntries {
            updated = Array(updated.prefix(maxEntries))
        }
        defaults.set(updated, forKey: storageKey)
        return updated
    }

    static func clear(defaults: UserDefaults = .standard) -> [String] {
        defaults.removeObject(forKey: storageKey)
        return []
    }

    private static func normalized(_ values: [String]) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for raw in values {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
            result.append(trimmed)
            if result.count >= maxEntries { break }
        }
        return result
    }
}

enum LiveMarkdownFindMatcher {
    static func validatePattern(
        _ query: String,
        caseSensitive: Bool = false,
        useRegex: Bool = false
    ) -> String? {
        guard useRegex, !query.isEmpty else { return nil }
        do {
            _ = try compiledRegex(for: query, caseSensitive: caseSensitive)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    static func matchRanges(
        for query: String,
        in text: String,
        caseSensitive: Bool = false,
        wholeWord: Bool = false,
        useRegex: Bool = false
    ) -> [NSRange] {
        guard !query.isEmpty, !text.isEmpty else { return [] }
        let ns = text as NSString
        let totalLength = ns.length

        if useRegex {
            guard let regex = try? compiledRegex(for: query, caseSensitive: caseSensitive) else {
                return []
            }
            let fullRange = NSRange(location: 0, length: totalLength)
            return regex.matches(in: text, options: [], range: fullRange)
                .map(\.range)
                .filter { found in
                    found.location != NSNotFound
                        && (!wholeWord || matchesWholeWordBoundaries(found, in: ns))
                }
        }

        let options: NSString.CompareOptions = caseSensitive ? [] : [.caseInsensitive]
        var results: [NSRange] = []
        var searchLocation = 0
        while searchLocation < totalLength {
            let remaining = NSRange(location: searchLocation, length: totalLength - searchLocation)
            let found = ns.range(of: query, options: options, range: remaining)
            if found.location == NSNotFound || found.length == 0 {
                break
            }
            if wholeWord && !matchesWholeWordBoundaries(found, in: ns) {
                let stepRange = ns.rangeOfComposedCharacterSequence(at: found.location)
                let nextLocation = max(found.location + 1, NSMaxRange(stepRange))
                guard nextLocation > searchLocation, nextLocation <= totalLength else { break }
                searchLocation = nextLocation
                continue
            }
            results.append(found)
            let nextLocation = NSMaxRange(found)
            guard nextLocation > searchLocation, nextLocation <= totalLength else { break }
            searchLocation = nextLocation
        }
        return results
    }

    static func replacingMatch(
        at index: Int,
        in text: String,
        query: String,
        replacement: String,
        caseSensitive: Bool = false,
        wholeWord: Bool = false,
        useRegex: Bool = false
    ) -> (updated: String, matches: [NSRange], nextIndex: Int)? {
        let ns = text as NSString
        let regex = useRegex ? (try? compiledRegex(for: query, caseSensitive: caseSensitive)) : nil
        let regexMatches = regex.map {
            $0.matches(in: text, options: [], range: NSRange(location: 0, length: ns.length))
                .filter { $0.range.location != NSNotFound && (!wholeWord || matchesWholeWordBoundaries($0.range, in: ns)) }
        }
        let currentMatches = regexMatches?.map(\.range) ?? matchRanges(
            for: query,
            in: text,
            caseSensitive: caseSensitive,
            wholeWord: wholeWord,
            useRegex: useRegex
        )
        guard !currentMatches.isEmpty else { return nil }
        let safeIndex = min(max(0, index), currentMatches.count - 1)
        let targetRange = currentMatches[safeIndex]
        let effectiveReplacement: String
        if let regex, let checkingResult = regexMatches?[safeIndex] {
            effectiveReplacement = regex.replacementString(
                for: checkingResult,
                in: text,
                offset: 0,
                template: replacement
            )
        } else {
            effectiveReplacement = replacement
        }
        let updated = ns.replacingCharacters(in: targetRange, with: effectiveReplacement)
        let remainingMatches = matchRanges(
            for: query,
            in: updated,
            caseSensitive: caseSensitive,
            wholeWord: wholeWord,
            useRegex: useRegex
        )
        let nextIndex: Int
        if remainingMatches.isEmpty {
            nextIndex = 0
        } else {
            let insertedEnd = targetRange.location + (effectiveReplacement as NSString).length
            nextIndex = remainingMatches.firstIndex(where: { $0.location >= insertedEnd }) ?? 0
        }
        return (updated, remainingMatches, nextIndex)
    }

    static func replacingAll(
        in text: String,
        query: String,
        replacement: String,
        caseSensitive: Bool = false,
        wholeWord: Bool = false,
        useRegex: Bool = false
    ) -> (updated: String, replacedCount: Int)? {
        let ns = text as NSString
        let regex = useRegex ? (try? compiledRegex(for: query, caseSensitive: caseSensitive)) : nil
        let regexMatches = regex.map {
            $0.matches(in: text, options: [], range: NSRange(location: 0, length: ns.length))
                .filter { $0.range.location != NSNotFound && (!wholeWord || matchesWholeWordBoundaries($0.range, in: ns)) }
        }
        let currentMatches = regexMatches?.map(\.range) ?? matchRanges(
            for: query,
            in: text,
            caseSensitive: caseSensitive,
            wholeWord: wholeWord,
            useRegex: useRegex
        )
        guard !currentMatches.isEmpty else { return nil }
        let mutable = NSMutableString(string: text)
        for idx in currentMatches.indices.reversed() {
            let range = currentMatches[idx]
            let effectiveReplacement: String
            if let regex, let checkingResult = regexMatches?[idx] {
                effectiveReplacement = regex.replacementString(
                    for: checkingResult,
                    in: text,
                    offset: 0,
                    template: replacement
                )
            } else {
                effectiveReplacement = replacement
            }
            mutable.replaceCharacters(in: range, with: effectiveReplacement)
        }
        return (mutable as String, currentMatches.count)
    }

    private static func compiledRegex(for query: String, caseSensitive: Bool) throws -> NSRegularExpression {
        let options: NSRegularExpression.Options = caseSensitive ? [] : [.caseInsensitive]
        return try NSRegularExpression(pattern: query, options: options)
    }

    private static func matchesWholeWordBoundaries(_ range: NSRange, in text: NSString) -> Bool {
        if range.location > 0 {
            let prevRange = text.rangeOfComposedCharacterSequence(at: range.location - 1)
            let prevText = text.substring(with: prevRange)
            if prevText.unicodeScalars.contains(where: isWordScalar) {
                return false
            }
        }
        let end = NSMaxRange(range)
        if end < text.length {
            let nextRange = text.rangeOfComposedCharacterSequence(at: end)
            let nextText = text.substring(with: nextRange)
            if nextText.unicodeScalars.contains(where: isWordScalar) {
                return false
            }
        }
        return true
    }

    private static func isWordScalar(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value == 0x5F || CharacterSet.alphanumerics.contains(scalar)
    }
}

struct LiveMarkdownFindBar: View {
    @Binding var query: String
    @Binding var replacement: String
    @Binding var caseSensitive: Bool
    @Binding var wholeWord: Bool
    @Binding var useRegex: Bool
    @Binding var showsReplace: Bool
    let matchCount: Int
    let currentIndex: Int
    let regexError: String?
    let recentQueries: [String]
    let theme: NotesTheme
    let isChinese: Bool
    let focusTrigger: UInt64
    let onPrevious: () -> Void
    let onNext: () -> Void
    let onReplaceCurrent: () -> Void
    let onReplaceAll: () -> Void
    let onSelectRecentQuery: (String) -> Void
    let onClearRecentQueries: () -> Void
    let onDismiss: () -> Void

    @FocusState private var fieldFocused: Bool
    @FocusState private var replacementFocused: Bool

    private var counterLabel: String {
        guard !query.isEmpty else { return "" }
        if matchCount == 0 { return "0 / 0" }
        return "\(min(currentIndex + 1, matchCount)) / \(matchCount)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Button {
                    withAnimation(.easeInOut(duration: 0.14)) {
                        showsReplace.toggle()
                    }
                    if showsReplace {
                        DispatchQueue.main.async { replacementFocused = true }
                    }
                } label: {
                    Image(systemName: showsReplace ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(theme.ink.opacity(0.62))
                        .frame(width: 20, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isChinese ? (showsReplace ? "隐藏替换" : "显示替换") : (showsReplace ? "Hide Replace" : "Show Replace"))
                .accessibilityLabel(isChinese ? (showsReplace ? "隐藏替换" : "显示替换") : (showsReplace ? "Hide Replace" : "Show Replace"))
                .accessibilityIdentifier("live-markdown-find-toggle-replace")

                HStack(spacing: 6) {
                    if recentQueries.isEmpty {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(theme.ink.opacity(0.55))
                    } else {
                        Menu {
                            ForEach(recentQueries, id: \.self) { recent in
                                Button(recent) {
                                    onSelectRecentQuery(recent)
                                    fieldFocused = true
                                }
                            }
                            Divider()
                            Button(isChinese ? "清除最近搜索" : "Clear Recent Searches", role: .destructive) {
                                onClearRecentQueries()
                            }
                        } label: {
                            Image(systemName: "clock.arrow.circlepath")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(theme.ink.opacity(0.6))
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help(isChinese ? "最近搜索" : "Recent Searches")
                        .accessibilityLabel(isChinese ? "最近搜索" : "Recent Searches")
                        .accessibilityIdentifier("live-markdown-find-history")
                    }
                    TextField(
                        isChinese ? "在当前笔记中查找…" : "Find in note…",
                        text: $query
                    )
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .foregroundStyle(theme.ink)
                    .focused($fieldFocused)
                    .onSubmit { onNext() }
                    .onExitCommand { onDismiss() }
                    .accessibilityIdentifier("live-markdown-find-input")

                    if useRegex, let regexError {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.red.opacity(0.85))
                            .help(regexError)
                            .accessibilityLabel(isChinese ? "正则表达式无效" : "Invalid regular expression")
                            .accessibilityIdentifier("live-markdown-find-regex-error")
                    } else if !counterLabel.isEmpty {
                        Text(counterLabel)
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .foregroundStyle(matchCount == 0 ? Color.red.opacity(0.8) : theme.ink.opacity(0.55))
                            .accessibilityIdentifier("live-markdown-find-counter")
                    }

                    if !query.isEmpty {
                        Button {
                            query = ""
                            fieldFocused = true
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11.5))
                                .foregroundStyle(theme.ink.opacity(0.42))
                        }
                        .buttonStyle(.plain)
                        .help(isChinese ? "清空" : "Clear")
                        .accessibilityLabel(isChinese ? "清空" : "Clear")
                        .accessibilityIdentifier("live-markdown-find-clear")
                    }

                    optionToggle(
                        label: "Aa",
                        isOn: $caseSensitive,
                        helpText: isChinese ? "区分大小写" : "Match Case",
                        identifier: "live-markdown-find-case-sensitive"
                    )

                    optionToggle(
                        label: "ab",
                        isOn: $wholeWord,
                        helpText: isChinese ? "全词匹配" : "Whole Word",
                        identifier: "live-markdown-find-whole-word"
                    )

                    optionToggle(
                        label: ".*",
                        isOn: $useRegex,
                        helpText: isChinese ? "正则表达式" : "Regular Expression",
                        identifier: "live-markdown-find-regex"
                    )
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(theme.codeBackground.opacity(0.85))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(theme.ink.opacity(fieldFocused ? 0.25 : 0.12), lineWidth: 1)
                )

                HStack(spacing: 2) {
                    Button(action: onPrevious) {
                        Image(systemName: "chevron.up")
                            .font(.system(size: 11, weight: .semibold))
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.borderless)
                    .disabled(matchCount == 0)
                    .help(isChinese ? "上一个匹配" : "Previous Match")
                    .accessibilityLabel(isChinese ? "上一个匹配" : "Previous Match")

                    Button(action: onNext) {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.borderless)
                    .disabled(matchCount == 0)
                    .help(isChinese ? "下一个匹配" : "Next Match")
                    .accessibilityLabel(isChinese ? "下一个匹配" : "Next Match")
                }

                Button(isChinese ? "完成" : "Done", action: onDismiss)
                    .buttonStyle(.borderless)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(theme.linkColor)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("live-markdown-find-done")
            }

            if showsReplace {
                HStack(spacing: 6) {
                    Spacer().frame(width: 20)

                    HStack(spacing: 6) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(theme.ink.opacity(0.5))
                        TextField(
                            isChinese ? "替换为…" : "Replace with…",
                            text: $replacement
                        )
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .foregroundStyle(theme.ink)
                        .focused($replacementFocused)
                        .onSubmit {
                            if matchCount > 0 { onReplaceCurrent() }
                        }
                        .onExitCommand { onDismiss() }
                        .accessibilityIdentifier("live-markdown-find-replace-input")
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(theme.codeBackground.opacity(0.85))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(theme.ink.opacity(replacementFocused ? 0.25 : 0.12), lineWidth: 1)
                    )

                    Button(isChinese ? "替换" : "Replace", action: onReplaceCurrent)
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(matchCount > 0 ? theme.ink : theme.ink.opacity(0.35))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(theme.codeBackground.opacity(0.85))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(theme.ink.opacity(0.14), lineWidth: 0.8)
                        )
                        .disabled(matchCount == 0)
                        .accessibilityIdentifier("live-markdown-find-replace-one")

                    Button(isChinese ? "全部替换" : "Replace All", action: onReplaceAll)
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(matchCount > 0 ? theme.linkColor : theme.ink.opacity(0.35))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(matchCount > 0 ? theme.linkColor.opacity(0.12) : theme.codeBackground.opacity(0.85))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(matchCount > 0 ? theme.linkColor.opacity(0.35) : theme.ink.opacity(0.14), lineWidth: 0.8)
                        )
                        .disabled(matchCount == 0)
                        .accessibilityIdentifier("live-markdown-find-replace-all")
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(theme.canvas)
        .overlay(alignment: .bottom) {
            Divider().opacity(0.6)
        }
        .padding(.bottom, 6)
        .onAppear {
            DispatchQueue.main.async { fieldFocused = true }
        }
        .onChange(of: focusTrigger) { _, _ in
            DispatchQueue.main.async { fieldFocused = true }
        }
    }

    private func optionToggle(
        label: String,
        isOn: Binding<Bool>,
        helpText: String,
        identifier: String
    ) -> some View {
        Button {
            isOn.wrappedValue.toggle()
        } label: {
            Text(label)
                .font(.system(size: 11, weight: isOn.wrappedValue ? .semibold : .medium, design: .monospaced))
                .foregroundStyle(isOn.wrappedValue ? theme.linkColor : theme.ink.opacity(0.55))
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(isOn.wrappedValue ? theme.linkColor.opacity(0.14) : Color.clear)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(isOn.wrappedValue ? theme.linkColor.opacity(0.4) : Color.clear, lineWidth: 0.8)
                )
        }
        .buttonStyle(.plain)
        .help(helpText)
        .accessibilityLabel(helpText)
        .accessibilityValue(isOn.wrappedValue ? (isChinese ? "已开启" : "On") : (isChinese ? "已关闭" : "Off"))
        .accessibilityIdentifier(identifier)
    }
}

struct LiveMarkdownTagCapsuleBar: View {
    let frontmatter: LeafspanLiveFrontmatterSummary
    let accentColor: Color
    let inkColor: Color
    let surfaceColor: Color
    let onTap: (() -> Void)?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Button {
                    onTap?()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "tag")
                            .font(.system(size: 10.5, weight: .semibold))
                        if frontmatter.tags.isEmpty {
                            Text("\(AppLanguage.current.text("Properties")) (\(frontmatter.propertyCount))")
                                .font(.system(size: 11, weight: .medium))
                        }
                    }
                    .foregroundStyle(accentColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(accentColor.opacity(0.12)))
                }
                .buttonStyle(.plain)
                .disabled(onTap == nil)
                .accessibilityLabel(AppLanguage.current.text("Properties"))

                ForEach(frontmatter.tags, id: \.self) { tag in
                    Button {
                        onTap?()
                    } label: {
                        Text("#\(tag)")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(inkColor.opacity(0.82))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(Capsule().fill(surfaceColor))
                    }
                    .buttonStyle(.plain)
                    .disabled(onTap == nil)
                }
            }
            .padding(.bottom, 8)
        }
    }
}

@MainActor
final class ClassicSourceFocusController {
    weak var textView: NSTextView?
    private(set) var lastHandledJumpSequence: UInt64 = 0
    private(set) var lastHandledFindSequence: UInt64 = 0
    private(set) var focusGeneration: UInt64 = 0
    private(set) var activeDocumentIdentity: String = ""
    private var selectionObserver: NSObjectProtocol?
    private var textObserver: NSObjectProtocol?
    private var lastHasMarkedText = false
    var onMarkedTextChanged: ((Bool) -> Void)?

    deinit {
        if let selectionObserver {
            NotificationCenter.default.removeObserver(selectionObserver)
        }
        if let textObserver {
            NotificationCenter.default.removeObserver(textObserver)
        }
    }

    private func removeObservers() {
        if let selectionObserver {
            NotificationCenter.default.removeObserver(selectionObserver)
            self.selectionObserver = nil
        }
        if let textObserver {
            NotificationCenter.default.removeObserver(textObserver)
            self.textObserver = nil
        }
    }

    func syncMarkedTextState(forceNotify: Bool = false) {
        let marked = textView?.hasMarkedText() ?? false
        if forceNotify || marked != lastHasMarkedText {
            lastHasMarkedText = marked
            onMarkedTextChanged?(marked)
        }
    }

    func attach(_ textView: NSTextView) {
        guard self.textView !== textView else {
            syncMarkedTextState()
            return
        }
        removeObservers()
        self.textView = textView
        syncMarkedTextState(forceNotify: true)
        selectionObserver = NotificationCenter.default.addObserver(
            forName: NSTextView.didChangeSelectionNotification,
            object: textView,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.syncMarkedTextState()
            }
        }
        textObserver = NotificationCenter.default.addObserver(
            forName: NSText.didChangeNotification,
            object: textView,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.syncMarkedTextState()
            }
        }
    }

    func updateDocumentIdentity(_ identity: String) {
        guard activeDocumentIdentity != identity else { return }
        activeDocumentIdentity = identity
        focusGeneration &+= 1
    }

    func invalidate() {
        focusGeneration &+= 1
        removeObservers()
        if lastHasMarkedText {
            lastHasMarkedText = false
            onMarkedTextChanged?(false)
        }
        textView = nil
    }

    nonisolated static func shouldApplyDeferredReclaim(
        scheduledGeneration: UInt64,
        currentGeneration: UInt64,
        scheduledSequence: UInt64,
        currentSequence: UInt64,
        scheduledDocumentIdentity: String,
        currentDocumentIdentity: String,
        isAttachedToWindow: Bool
    ) -> Bool {
        guard isAttachedToWindow else { return false }
        guard scheduledGeneration == currentGeneration else { return false }
        guard scheduledSequence == currentSequence else { return false }
        return scheduledDocumentIdentity == currentDocumentIdentity
    }

    nonisolated static func shouldApplyDeferredFind(
        scheduledGeneration: UInt64,
        currentGeneration: UInt64,
        scheduledDocumentIdentity: String,
        currentDocumentIdentity: String,
        isAttachedToWindow: Bool
    ) -> Bool {
        guard isAttachedToWindow else { return false }
        guard scheduledGeneration == currentGeneration else { return false }
        return scheduledDocumentIdentity == currentDocumentIdentity
    }

    func acknowledgeFindSequence(_ sequence: UInt64) {
        if sequence > lastHandledFindSequence {
            lastHandledFindSequence = sequence
        }
    }

    @discardableResult
    func applyFindRequestIfNeeded(
        sequence: UInt64,
        currentDocumentIdentity: String,
        fallbackTextView: NSTextView? = nil
    ) -> Bool {
        guard sequence != 0, sequence != lastHandledFindSequence else { return false }
        updateDocumentIdentity(currentDocumentIdentity)
        let target = textView ?? fallbackTextView
        guard let target, target.window != nil else { return false }
        lastHandledFindSequence = sequence
        focusGeneration &+= 1
        let scheduledGeneration = focusGeneration
        let scheduledIdentity = activeDocumentIdentity
        Task { @MainActor [weak self, weak target] in
            await Task.yield()
            guard let self, let target,
                  Self.shouldApplyDeferredFind(
                      scheduledGeneration: scheduledGeneration,
                      currentGeneration: self.focusGeneration,
                      scheduledDocumentIdentity: scheduledIdentity,
                      currentDocumentIdentity: self.activeDocumentIdentity,
                      isAttachedToWindow: target.window != nil
                  ) else { return }
            target.usesFindBar = true
            target.window?.makeFirstResponder(target)
            let action = NSMenuItem()
            action.tag = Int(NSTextFinder.Action.showFindInterface.rawValue)
            target.performFindPanelAction(action)
        }
        return true
    }

    @discardableResult
    func applyJumpRequestIfNeeded(
        _ req: LiveMarkdownJumpRequest?,
        currentNoteURL: URL?,
        currentDocumentIdentity: String
    ) -> Bool {
        updateDocumentIdentity(currentDocumentIdentity)
        guard let textView,
              textView.window != nil,
              let req,
              LiveMarkdownTextEditor.shouldApplyPlainTextJump(
                  req,
                  isPlainTextMode: true,
                  lastHandledSequence: lastHandledJumpSequence,
                  currentNoteURL: currentNoteURL,
                  currentDocumentIdentity: currentDocumentIdentity
              ) else {
            return false
        }
        lastHandledJumpSequence = req.sequence
        focusGeneration &+= 1
        let scheduledGeneration = focusGeneration
        let scheduledSequence = req.sequence
        let maxLen = (textView.string as NSString).length
        let safeLoc = min(max(0, req.utf16Offset), maxLen)
        let safeLen = min(max(0, req.length), maxLen - safeLoc)
        let clamped = NSRange(location: safeLoc, length: safeLen)
        if req.claimFocus {
            textView.window?.makeFirstResponder(textView)
        }
        textView.setSelectedRange(clamped)
        textView.scrollRangeToVisible(clamped)
        if clamped.length > 0 { textView.showFindIndicator(for: clamped) }
        if req.claimFocus {
            DispatchQueue.main.async { [weak self, weak textView] in
                guard let self, let textView,
                      Self.shouldApplyDeferredReclaim(
                          scheduledGeneration: scheduledGeneration,
                          currentGeneration: self.focusGeneration,
                          scheduledSequence: scheduledSequence,
                          currentSequence: self.lastHandledJumpSequence,
                          scheduledDocumentIdentity: currentDocumentIdentity,
                          currentDocumentIdentity: self.activeDocumentIdentity,
                          isAttachedToWindow: textView.window != nil
                      ),
                      textView.window?.firstResponder !== textView else { return }
                textView.window?.makeFirstResponder(textView)
                let currentLen = (textView.string as NSString).length
                let loc = min(clamped.location, currentLen)
                let len = min(clamped.length, currentLen - loc)
                let updatedRange = NSRange(location: loc, length: len)
                textView.setSelectedRange(updatedRange)
                textView.scrollRangeToVisible(updatedRange)
            }
        }
        return true
    }
}

struct ClassicSourceEmptyPlaceholderOverlay: View {
    let text: String
    let hasMarkedText: Bool
    let isChineseLocale: Bool
    let bodySize: CGFloat
    let design: Font.Design
    let ink: Color
    var leadingPadding: CGFloat = NotesGeometry.markdownLineFragmentPadding
    var topPadding: CGFloat = NotesGeometry.markdownSectionVerticalInset

    var body: some View {
        if let placeholder = LiveMarkdownNSTextView.emptyDocumentPlaceholder(
            for: text,
            hasMarkedText: hasMarkedText,
            showsPlaceholder: true,
            isChineseLocale: isChineseLocale
        ) {
            HStack(spacing: 0) {
                if placeholder.isHeadingStub {
                    Text("# ").hidden()
                }
                Text(placeholder.text)
            }
            .font(.system(size: bodySize, design: design))
            .foregroundColor(ink.opacity(0.36))
            .padding(.leading, leadingPadding)
            .padding(.top, topPadding)
            .allowsHitTesting(false)
        }
    }
}

struct LeafspanAdaptiveMarkdownEditor: View {
    @AppStorage(LeafspanMarkdownEditorEngineMode.userDefaultsKey)
    private var editorEngineModeRaw = LeafspanMarkdownEditorEngineMode.livePreview.rawValue
    @AppStorage(AppLanguage.defaultsKey)
    private var languageRaw = AppLanguage.system.rawValue

    @Binding var text: String
    @FocusState.Binding var editorFocused: Bool
    let theme: NotesTheme
    let fontAdjustment: CGFloat
    let lineAdjustment: CGFloat
    let onOpenTags: () -> Void
    let onOpenLink: (URL) -> Bool
    let onConfigureTextView: (NSTextView, NSScrollView) -> Void
    var workspaceRoot: URL? = nil
    var currentNoteURL: URL? = nil
    var documentIdentity: String = ""
    var layoutInsets: LiveMarkdownEditorLayoutInsets? = nil
    var jumpRequest: LiveMarkdownJumpRequest? = nil
    var findRequestSequence: UInt64 = 0
    var onFocusDidBegin: (() -> Void)? = nil

    @State private var classicFocusController = ClassicSourceFocusController()
    @State private var classicHasMarkedText = false

    private var bodySize: CGFloat { theme.typography.bodySize + fontAdjustment }
    private var lineSpacingValue: CGFloat { CGFloat(max(0.08, theme.typography.lineSpacing + lineAdjustment) * 9) }
    private var isChinese: Bool { (AppLanguage(rawValue: languageRaw) ?? .system).resolved == .simplifiedChinese }
    private var effectiveDocumentIdentity: String {
        documentIdentity.isEmpty ? (currentNoteURL?.standardizedFileURL.path ?? "") : documentIdentity
    }

    var body: some View {
        if LeafspanMarkdownEditorEngineMode.restored(from: editorEngineModeRaw) == .livePreview {
            LiveMarkdownTextEditor(
                text: $text,
                theme: theme,
                fontSize: bodySize,
                lineSpacing: lineSpacingValue,
                onOpenTags: onOpenTags,
                onOpenLink: onOpenLink,
                onConfigureTextView: onConfigureTextView,
                onResolveDroppedFileURLs: { LeafspanDropLinkFormatter.formatDroppedFileLinks($0, relativeTo: currentNoteURL, workspaceRoot: workspaceRoot) },
                workspaceRoot: workspaceRoot,
                currentNoteURL: currentNoteURL,
                documentIdentity: documentIdentity,
                layoutInsets: layoutInsets,
                jumpRequest: jumpRequest,
                findRequestSequence: findRequestSequence,
                onFocusDidBegin: onFocusDidBegin
            )
            .onAppear {
                classicFocusController.acknowledgeFindSequence(findRequestSequence)
            }
            .onChange(of: findRequestSequence) { _, seq in
                classicFocusController.acknowledgeFindSequence(seq)
            }
        } else {
            TextEditor(text: $text)
                .focused($editorFocused)
                .onChange(of: editorFocused) { _, focused in
                    if focused { onFocusDidBegin?() }
                }
                .font(.system(size: bodySize, design: theme.typography.design))
                .lineSpacing(lineSpacingValue)
                .foregroundColor(theme.ink)
                .tint(theme.linkColor)
                .scrollContentBackground(.hidden)
                .overlay(alignment: .topLeading) {
                    ClassicSourceEmptyPlaceholderOverlay(
                        text: text,
                        hasMarkedText: classicHasMarkedText,
                        isChineseLocale: isChinese,
                        bodySize: bodySize,
                        design: theme.typography.design,
                        ink: theme.ink
                    )
                    .padding(.leading, layoutInsets?.horizontalInset ?? 0)
                    .padding(.top, layoutInsets?.topInset ?? 0)
                }
                .background {
                    EditorTextViewProbe { textView, scrollView in
                        classicFocusController.onMarkedTextChanged = { hasMarked in
                            if classicHasMarkedText != hasMarked {
                                classicHasMarkedText = hasMarked
                            }
                        }
                        classicFocusController.attach(textView)
                        classicFocusController.updateDocumentIdentity(effectiveDocumentIdentity)
                        onConfigureTextView(textView, scrollView)
                        scrollView.hasHorizontalScroller = false
                        LeafspanScrollChrome.apply(to: scrollView)
                        if let insets = layoutInsets {
                            let sideInset = LiveMarkdownEditorLayoutInsets.horizontalContainerInset(
                                viewportWidth: scrollView.contentSize.width,
                                contentWidth: insets.contentWidth,
                                horizontalInset: insets.horizontalInset,
                                trailingMinimumInset: insets.trailingMinimumInset
                            )
                            textView.textContainerInset = NSSize(
                                width: sideInset,
                                height: max(NotesGeometry.markdownSectionVerticalInset, insets.topInset)
                            )
                        }
                        _ = classicFocusController.applyJumpRequestIfNeeded(
                            jumpRequest,
                            currentNoteURL: currentNoteURL,
                            currentDocumentIdentity: effectiveDocumentIdentity
                        )
                        _ = classicFocusController.applyFindRequestIfNeeded(
                            sequence: findRequestSequence,
                            currentDocumentIdentity: effectiveDocumentIdentity
                        )
                    }
                    .frame(width: 0, height: 0)
                }
                .onChange(of: jumpRequest) { _, req in
                    _ = classicFocusController.applyJumpRequestIfNeeded(
                        req,
                        currentNoteURL: currentNoteURL,
                        currentDocumentIdentity: effectiveDocumentIdentity
                    )
                }
                .onChange(of: findRequestSequence) { _, seq in
                    _ = classicFocusController.applyFindRequestIfNeeded(
                        sequence: seq,
                        currentDocumentIdentity: effectiveDocumentIdentity
                    )
                }
                .onChange(of: effectiveDocumentIdentity) { _, identity in
                    classicFocusController.updateDocumentIdentity(identity)
                    _ = classicFocusController.applyJumpRequestIfNeeded(
                        jumpRequest,
                        currentNoteURL: currentNoteURL,
                        currentDocumentIdentity: identity
                    )
                }
                .onDisappear {
                    classicFocusController.invalidate()
                }
        }
    }
}

struct WorkspaceSearchDebounceModifier: ViewModifier {
    let query: String
    @Binding var sidebarTab: SidebarTab
    let model: NotesModel

    func body(content: Content) -> some View {
        content.task(id: query) {
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                if !model.hits.isEmpty || model.searching || model.searchFailed { model.search() }
                return
            }
            if sidebarTab != .search { sidebarTab = .search }
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }
            model.search()
        }
    }
}
