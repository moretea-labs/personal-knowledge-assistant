import Foundation
import LeafspanShared
import SwiftUI

enum IPadEditorFindReplaceEngine {
    static func matches(
        for query: String,
        in text: String,
        caseSensitive: Bool
    ) -> [NSRange] {
        guard !query.isEmpty, !text.isEmpty else { return [] }
        let ns = text as NSString
        let options: NSString.CompareOptions = caseSensitive ? [] : [.caseInsensitive]
        var results: [NSRange] = []
        var searchRange = NSRange(location: 0, length: ns.length)

        while searchRange.location < ns.length && searchRange.length > 0 {
            let found = ns.range(of: query, options: options, range: searchRange)
            guard found.location != NSNotFound, found.length > 0 else { break }
            results.append(found)
            let nextLocation = NSMaxRange(found)
            guard nextLocation > searchRange.location, nextLocation <= ns.length else { break }
            searchRange = NSRange(location: nextLocation, length: ns.length - nextLocation)
        }
        return results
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
        caseSensitive: Bool
    ) -> (updated: String, matches: [NSRange], nextIndex: Int)? {
        let currentMatches = matches(for: query, in: text, caseSensitive: caseSensitive)
        guard !currentMatches.isEmpty else { return nil }
        let safeIndex = clampedIndex(index, count: currentMatches.count)
        let targetRange = currentMatches[safeIndex]
        let ns = text as NSString
        let updated = ns.replacingCharacters(in: targetRange, with: replacement)
        let remainingMatches = matches(for: query, in: updated, caseSensitive: caseSensitive)
        let nextIndex: Int
        if remainingMatches.isEmpty {
            nextIndex = 0
        } else {
            let insertedEnd = targetRange.location + (replacement as NSString).length
            nextIndex = remainingMatches.firstIndex(where: { $0.location >= insertedEnd }) ?? 0
        }
        return (updated, remainingMatches, nextIndex)
    }

    static func replacingAll(
        in text: String,
        query: String,
        replacement: String,
        caseSensitive: Bool
    ) -> (updated: String, replacedCount: Int)? {
        let currentMatches = matches(for: query, in: text, caseSensitive: caseSensitive)
        guard !currentMatches.isEmpty else { return nil }
        let mutable = NSMutableString(string: text)
        for range in currentMatches.reversed() {
            mutable.replaceCharacters(in: range, with: replacement)
        }
        return (mutable as String, currentMatches.count)
    }
}

struct IPadEditorFindBar: View {
    @Binding var query: String
    @Binding var replacement: String
    @Binding var caseSensitive: Bool
    @Binding var showsReplace: Bool
    let matchCount: Int
    let currentIndex: Int
    let theme: IPadActiveTheme
    let focusTrigger: UInt64
    let onPrevious: () -> Void
    let onNext: () -> Void
    let onReplaceCurrent: () -> Void
    let onReplaceAll: () -> Void
    let onDismiss: () -> Void

    @FocusState private var findFieldFocused: Bool

    private var counterLabel: String {
        guard !query.isEmpty else { return "" }
        guard matchCount > 0 else { return "0 / 0" }
        let safeIndex = IPadEditorFindReplaceEngine.clampedIndex(currentIndex, count: matchCount)
        return "\(safeIndex + 1) / \(matchCount)"
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        showsReplace.toggle()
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

                    if !query.isEmpty {
                        Text(counterLabel)
                            .font(.system(size: 12, weight: .medium).monospacedDigit())
                            .foregroundStyle(matchCount == 0 ? Color.red.opacity(0.85) : theme.mutedInk)
                            .accessibilityIdentifier("leafspan.editor.find.counter")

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
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(theme.surface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(findFieldFocused ? theme.accent.opacity(0.55) : theme.hairline, lineWidth: 1)
                )

                Button {
                    caseSensitive.toggle()
                } label: {
                    Text("Aa")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(caseSensitive ? theme.accent : theme.mutedInk)
                        .frame(width: 32, height: 32)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(caseSensitive ? theme.accent.opacity(0.14) : Color.clear)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(caseSensitive ? theme.accent.opacity(0.35) : theme.hairline, lineWidth: 0.8)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Match Case"))
                .accessibilityAddTraits(caseSensitive ? [.isSelected] : [])
                .accessibilityIdentifier("leafspan.editor.find.caseSensitive")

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

                Button(String(localized: "Done"), action: onDismiss)
                    .buttonStyle(.plain)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(theme.accent)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("leafspan.editor.find.done")
            }

            if showsReplace {
                HStack(spacing: 8) {
                    Color.clear
                        .frame(width: 28, height: 1)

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
                            .submitLabel(.done)
                            .onSubmit {
                                if matchCount > 0 { onReplaceCurrent() }
                            }
                            .accessibilityIdentifier("leafspan.editor.find.replacement")
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(theme.surface)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(theme.hairline, lineWidth: 1)
                    )

                    Button(String(localized: "Replace"), action: onReplaceCurrent)
                        .buttonStyle(.plain)
                        .font(.system(size: 13, weight: .medium))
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
}
