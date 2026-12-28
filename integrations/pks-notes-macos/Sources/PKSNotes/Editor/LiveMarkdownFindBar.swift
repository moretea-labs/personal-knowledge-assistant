import AppKit
import LeafspanShared
import SwiftUI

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
        let resolved = resolveMatches(in: text, query: query, caseSensitive: caseSensitive, wholeWord: wholeWord, useRegex: useRegex)
        guard !resolved.ranges.isEmpty else { return nil }
        let safeIndex = min(max(0, index), resolved.ranges.count - 1)
        let targetRange = resolved.ranges[safeIndex]
        let effectiveReplacement = resolvedReplacement(
            for: safeIndex,
            in: text,
            template: replacement,
            regex: resolved.regex,
            regexMatches: resolved.regexMatches
        )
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
        let resolved = resolveMatches(in: text, query: query, caseSensitive: caseSensitive, wholeWord: wholeWord, useRegex: useRegex)
        guard !resolved.ranges.isEmpty else { return nil }
        let mutable = NSMutableString(string: text)
        for idx in resolved.ranges.indices.reversed() {
            let effectiveReplacement = resolvedReplacement(
                for: idx,
                in: text,
                template: replacement,
                regex: resolved.regex,
                regexMatches: resolved.regexMatches
            )
            mutable.replaceCharacters(in: resolved.ranges[idx], with: effectiveReplacement)
        }
        return (mutable as String, resolved.ranges.count)
    }

    private static func resolveMatches(
        in text: String,
        query: String,
        caseSensitive: Bool,
        wholeWord: Bool,
        useRegex: Bool
    ) -> (regex: NSRegularExpression?, regexMatches: [NSTextCheckingResult]?, ranges: [NSRange]) {
        let ns = text as NSString
        let regex = useRegex ? (try? compiledRegex(for: query, caseSensitive: caseSensitive)) : nil
        let regexMatches = regex.map {
            $0.matches(in: text, options: [], range: NSRange(location: 0, length: ns.length))
                .filter { $0.range.location != NSNotFound && (!wholeWord || matchesWholeWordBoundaries($0.range, in: ns)) }
        }
        let ranges = regexMatches?.map(\.range) ?? matchRanges(
            for: query,
            in: text,
            caseSensitive: caseSensitive,
            wholeWord: wholeWord,
            useRegex: useRegex
        )
        return (regex, regexMatches, ranges)
    }

    private static func resolvedReplacement(
        for index: Int,
        in text: String,
        template: String,
        regex: NSRegularExpression?,
        regexMatches: [NSTextCheckingResult]?
    ) -> String {
        guard let regex, let checkingResult = regexMatches?[index] else { return template }
        return regex.replacementString(for: checkingResult, in: text, offset: 0, template: template)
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
