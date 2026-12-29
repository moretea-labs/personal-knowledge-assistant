import Foundation
import LeafspanShared
import SwiftUI

enum IPadEditorFindReplaceEngine {
    static func validateRegex(
        _ query: String,
        caseSensitive: Bool = false,
        useRegex: Bool
    ) -> String? {
        guard useRegex, !query.isEmpty else { return nil }
        do {
            _ = try compiledRegex(for: query, caseSensitive: caseSensitive)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    static func matches(
        for query: String,
        in text: String,
        caseSensitive: Bool,
        wholeWord: Bool = false,
        useRegex: Bool = false
    ) -> [NSRange] {
        resolveMatches(
            in: text,
            query: query,
            caseSensitive: caseSensitive,
            wholeWord: wholeWord,
            useRegex: useRegex
        ).ranges
    }

    static func steppedIndex(current: Int, delta: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        let normalized = ((current % count) + count) % count
        return (((normalized + delta) % count) + count) % count
    }

    static func clampedIndex(_ index: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return min(max(0, index), count - 1)
    }

    static func replacingMatch(
        at index: Int,
        in text: String,
        query: String,
        replacement: String,
        caseSensitive: Bool,
        wholeWord: Bool = false,
        useRegex: Bool = false
    ) -> (updated: String, matches: [NSRange], nextIndex: Int)? {
        let resolved = resolveMatches(
            in: text,
            query: query,
            caseSensitive: caseSensitive,
            wholeWord: wholeWord,
            useRegex: useRegex
        )
        guard !resolved.ranges.isEmpty else { return nil }
        let safeIndex = clampedIndex(index, count: resolved.ranges.count)
        let targetRange = resolved.ranges[safeIndex]
        let effectiveReplacement = resolvedReplacement(
            for: safeIndex,
            in: text,
            template: replacement,
            regex: resolved.regex,
            regexMatches: resolved.regexMatches
        )
        let ns = text as NSString
        let updated = ns.replacingCharacters(in: targetRange, with: effectiveReplacement)
        let remainingMatches = matches(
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
        caseSensitive: Bool,
        wholeWord: Bool = false,
        useRegex: Bool = false
    ) -> (updated: String, replacedCount: Int)? {
        let resolved = resolveMatches(
            in: text,
            query: query,
            caseSensitive: caseSensitive,
            wholeWord: wholeWord,
            useRegex: useRegex
        )
        guard !resolved.ranges.isEmpty else { return nil }
        let mutable = NSMutableString(string: text)
        for index in resolved.ranges.indices.reversed() {
            let effectiveReplacement = resolvedReplacement(
                for: index,
                in: text,
                template: replacement,
                regex: resolved.regex,
                regexMatches: resolved.regexMatches
            )
            mutable.replaceCharacters(in: resolved.ranges[index], with: effectiveReplacement)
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
        guard !query.isEmpty, !text.isEmpty else { return (nil, nil, []) }
        let ns = text as NSString
        let totalLength = ns.length

        if useRegex {
            guard let regex = try? compiledRegex(for: query, caseSensitive: caseSensitive) else {
                return (nil, nil, [])
            }
            let filtered = regex.matches(in: text, options: [], range: NSRange(location: 0, length: totalLength))
                .filter { result in
                    result.range.location != NSNotFound
                        && result.range.length > 0
                        && (!wholeWord || matchesWholeWordBoundaries(result.range, in: ns))
                }
            return (regex, filtered, filtered.map(\.range))
        }

        let options: NSString.CompareOptions = caseSensitive ? [] : [.caseInsensitive]
        var results: [NSRange] = []
        var searchLocation = 0
        while searchLocation < totalLength {
            let remaining = NSRange(location: searchLocation, length: totalLength - searchLocation)
            let found = ns.range(of: query, options: options, range: remaining)
            guard found.location != NSNotFound, found.length > 0 else { break }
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
        return (nil, nil, results)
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

enum IPadEditorFindBarLayoutPolicy {
    static let compactWidthThreshold: CGFloat = 540

    static func usesCompactLayout(
        containerWidth: CGFloat?,
        isCompactSizeClass: Bool
    ) -> Bool {
        if let containerWidth, containerWidth > 0 {
            return containerWidth < compactWidthThreshold
        }
        return isCompactSizeClass
    }
}

private struct IPadFindBarWidthPreferenceKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 {
            value = next
        }
    }
}

struct IPadEditorFindBar: View {
    @Binding var query: String
    @Binding var replacement: String
    @Binding var caseSensitive: Bool
    @Binding var wholeWord: Bool
    @Binding var useRegex: Bool
    @Binding var showsReplace: Bool
    let matchCount: Int
    let currentIndex: Int
    let regexError: String?
    let theme: IPadActiveTheme
    let focusTrigger: UInt64
    let onPrevious: () -> Void
    let onNext: () -> Void
    let onReplaceCurrent: () -> Void
    let onReplaceAll: () -> Void
    let onDismiss: () -> Void

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @FocusState private var findFieldFocused: Bool
    @FocusState private var replaceFieldFocused: Bool
    @State private var containerWidth: CGFloat = 0

    private var counterLabel: String {
        guard !query.isEmpty else { return "" }
        guard matchCount > 0 else { return "0 / 0" }
        let safeIndex = IPadEditorFindReplaceEngine.clampedIndex(currentIndex, count: matchCount)
        return "\(safeIndex + 1) / \(matchCount)"
    }

    private var activeRegexError: String? {
        guard useRegex, let regexError, !regexError.isEmpty else { return nil }
        return regexError
    }

    private var usesCompactLayout: Bool {
        IPadEditorFindBarLayoutPolicy.usesCompactLayout(
            containerWidth: containerWidth > 0 ? containerWidth : nil,
            isCompactSizeClass: horizontalSizeClass == .compact
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if usesCompactLayout {
                HStack(spacing: 8) {
                    replaceDisclosureButton
                    findInputBox
                    doneButton
                }
                HStack(spacing: 8) {
                    optionTogglesGroup
                    Spacer(minLength: 8)
                    navigationButtonsGroup
                }
            } else {
                HStack(spacing: 8) {
                    replaceDisclosureButton
                    findInputBox
                    optionTogglesGroup
                    navigationButtonsGroup
                    doneButton
                }
            }

            if let activeRegexError {
                HStack(spacing: 6) {
                    if !usesCompactLayout {
                        Color.clear
                            .frame(width: 28, height: 1)
                    }
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.red.opacity(0.85))
                    Text(activeRegexError)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.red.opacity(0.9))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .accessibilityIdentifier("leafspan.editor.find.regexErrorMessage")
            }

            if showsReplace {
                HStack(spacing: 8) {
                    if !usesCompactLayout {
                        Color.clear
                            .frame(width: 28, height: 1)
                    }

                    HStack(spacing: 6) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(theme.mutedInk)

                        TextField(String(localized: "Replace with"), text: $replacement)
                            .textFieldStyle(.plain)
                            .font(.system(size: 14))
                            .foregroundStyle(theme.ink)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .focused($replaceFieldFocused)
                            .submitLabel(.done)
                            .onSubmit {
                                if matchCount > 0 { onReplaceCurrent() }
                            }
                            .accessibilityIdentifier("leafspan.editor.find.replacement")
                    }
                    .frame(minWidth: 80, maxWidth: .infinity)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(theme.surface)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(
                                replaceFieldFocused ? theme.accent.opacity(0.55) : theme.hairline,
                                lineWidth: 1
                            )
                    )

                    Button(String(localized: "Replace"), action: onReplaceCurrent)
                        .buttonStyle(.plain)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .foregroundStyle(matchCount > 0 ? theme.ink : theme.mutedInk.opacity(0.45))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(theme.surface)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(theme.hairline, lineWidth: 0.8)
                        )
                        .disabled(matchCount == 0)
                        .accessibilityIdentifier("leafspan.editor.find.replaceOne")

                    Button(String(localized: "Replace All"), action: onReplaceAll)
                        .buttonStyle(.plain)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .foregroundStyle(matchCount > 0 ? theme.accent : theme.mutedInk.opacity(0.45))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(matchCount > 0 ? theme.accent.opacity(0.12) : theme.surface)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(matchCount > 0 ? theme.accent.opacity(0.35) : theme.hairline, lineWidth: 0.8)
                        )
                        .disabled(matchCount == 0)
                        .accessibilityIdentifier("leafspan.editor.find.replaceAll")
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            GeometryReader { proxy in
                Color.clear.preference(key: IPadFindBarWidthPreferenceKey.self, value: proxy.size.width)
            }
        )
        .onPreferenceChange(IPadFindBarWidthPreferenceKey.self) { width in
            if width > 0, abs(containerWidth - width) > 0.5 {
                containerWidth = width
            }
        }
        .background(theme.sidebarCanvas)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(theme.hairline)
                .frame(height: 0.5)
        }
        .onAppear {
            DispatchQueue.main.async { findFieldFocused = true }
        }
        .onChange(of: focusTrigger) { _, _ in
            DispatchQueue.main.async { findFieldFocused = true }
        }
    }

    private var replaceDisclosureButton: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.16)) {
                showsReplace.toggle()
            }
            if showsReplace {
                DispatchQueue.main.async { replaceFieldFocused = true }
            }
        } label: {
            Image(systemName: showsReplace ? "chevron.down" : "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(theme.mutedInk)
                .frame(width: 28, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(showsReplace ? String(localized: "Hide Replace") : String(localized: "Show Replace"))
        .accessibilityIdentifier("leafspan.editor.find.toggleReplace")
    }

    private var findInputBox: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(theme.mutedInk)

            TextField(String(localized: "Find in Document"), text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .foregroundStyle(theme.ink)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .focused($findFieldFocused)
                .submitLabel(.search)
                .onSubmit {
                    if matchCount > 0 { onNext() }
                }
                .accessibilityIdentifier("leafspan.editor.find.query")

            if activeRegexError != nil {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.red.opacity(0.85))
                    .accessibilityLabel(String(localized: "Invalid regular expression"))
                    .accessibilityIdentifier("leafspan.editor.find.regexError")
            } else if !query.isEmpty {
                Text(counterLabel)
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(matchCount == 0 ? Color.red.opacity(0.85) : theme.mutedInk)
                    .accessibilityIdentifier("leafspan.editor.find.counter")
            }

            if !query.isEmpty {
                Button {
                    query = ""
                    findFieldFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(theme.mutedInk)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Clear"))
                .accessibilityIdentifier("leafspan.editor.find.clear")
            }
        }
        .frame(minWidth: 100, maxWidth: .infinity)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(theme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(
                    activeRegexError != nil
                        ? Color.red.opacity(0.55)
                        : (findFieldFocused ? theme.accent.opacity(0.55) : theme.hairline),
                    lineWidth: 1
                )
        )
    }

    private var optionTogglesGroup: some View {
        HStack(spacing: 4) {
            optionToggle(
                label: "Aa",
                isOn: $caseSensitive,
                accessibilityLabel: String(localized: "Match Case"),
                identifier: "leafspan.editor.find.caseSensitive"
            )
            optionToggle(
                label: "ab",
                isOn: $wholeWord,
                accessibilityLabel: String(localized: "Whole Word"),
                identifier: "leafspan.editor.find.wholeWord"
            )
            optionToggle(
                label: ".*",
                isOn: $useRegex,
                accessibilityLabel: String(localized: "Regular Expression"),
                identifier: "leafspan.editor.find.useRegex"
            )
        }
    }

    private var navigationButtonsGroup: some View {
        HStack(spacing: 2) {
            Button(action: onPrevious) {
                Image(systemName: "chevron.up")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(matchCount > 0 ? theme.ink : theme.mutedInk.opacity(0.45))
            .disabled(matchCount == 0)
            .accessibilityLabel(String(localized: "Previous Match"))
            .accessibilityIdentifier("leafspan.editor.find.previous")

            Button(action: onNext) {
                Image(systemName: "chevron.down")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(matchCount > 0 ? theme.ink : theme.mutedInk.opacity(0.45))
            .disabled(matchCount == 0)
            .accessibilityLabel(String(localized: "Next Match"))
            .accessibilityIdentifier("leafspan.editor.find.next")
        }
    }

    private var doneButton: some View {
        Button(String(localized: "Done"), action: onDismiss)
            .buttonStyle(.plain)
            .font(.system(size: 14, weight: .medium))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(theme.accent)
            .keyboardShortcut(.cancelAction)
            .accessibilityIdentifier("leafspan.editor.find.done")
    }

    private func optionToggle(
        label: String,
        isOn: Binding<Bool>,
        accessibilityLabel: String,
        identifier: String
    ) -> some View {
        Button {
            isOn.wrappedValue.toggle()
        } label: {
            Text(label)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(isOn.wrappedValue ? theme.accent : theme.mutedInk)
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isOn.wrappedValue ? theme.accent.opacity(0.14) : Color.clear)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(isOn.wrappedValue ? theme.accent.opacity(0.35) : theme.hairline, lineWidth: 0.8)
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(isOn.wrappedValue ? [.isSelected] : [])
        .accessibilityIdentifier(identifier)
    }
}
