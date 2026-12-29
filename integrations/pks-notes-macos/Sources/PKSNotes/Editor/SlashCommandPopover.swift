import AppKit
import LeafspanShared
import SwiftUI

@MainActor
final class SlashCommandPopoverModel: ObservableObject {
    @Published var suggestions: [LeafspanSlashCommand] = []
    @Published var selectedIndex: Int = 0
    @Published var studyLanguage: LeafspanStudyLanguage = .english

    var onSelect: ((LeafspanSlashCommand) -> Void)?

    func moveSelection(delta: Int) {
        guard !suggestions.isEmpty else { return }
        selectedIndex = (selectedIndex + delta + suggestions.count) % suggestions.count
    }

    var currentSelection: LeafspanSlashCommand? {
        guard suggestions.indices.contains(selectedIndex) else { return nil }
        return suggestions[selectedIndex]
    }
}

private struct SlashCommandPopoverView: View {
    @ObservedObject var state: SlashCommandPopoverModel

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: state.suggestions.count > 9) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(state.suggestions.enumerated()), id: \.element.id) { index, command in
                        let isSelected = index == state.selectedIndex
                        Button {
                            state.onSelect?(command)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: command.symbolName)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(isSelected ? Color.white : Color.accentColor)
                                    .frame(width: 18)
                                Text(command.localizedTitle(language: state.studyLanguage))
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(isSelected ? Color.white : Color.primary)
                                    .lineLimit(1)
                                Spacer(minLength: 8)
                                Text(command.primaryToken)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(isSelected ? Color.white.opacity(0.85) : Color.secondary)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(isSelected ? Color.accentColor : Color.clear)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .id(command.id)
                    }
                }
                .padding(6)
            }
            .onChange(of: state.selectedIndex) { _, newIndex in
                guard state.suggestions.indices.contains(newIndex) else { return }
                proxy.scrollTo(state.suggestions[newIndex].id, anchor: .center)
            }
        }
        .frame(width: 304)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75)
        )
        .shadow(color: .black.opacity(0.16), radius: 12, y: 4)
    }
}

@MainActor
final class SlashCommandPopoverController {
    static let shared = SlashCommandPopoverController()

    private let state = SlashCommandPopoverModel()
    private var panel: NSPanel?
    private weak var activeTextView: NSTextView?
    private weak var activeModel: NotesModel?
    private var activeRange = NSRange(location: 0, length: 0)
    private var refreshTask: Task<Void, Never>?

    var isVisible: Bool {
        panel?.isVisible == true && !state.suggestions.isEmpty
    }

    func scheduleRefresh(for model: NotesModel?) {
        activeModel = model
        refreshTask?.cancel()
        refreshTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 25_000_000)
            guard !Task.isCancelled else { return }
            self.refreshNow(model: model)
        }
    }

    func refreshNow(model: NotesModel?) {
        guard let textView = MarkdownNativeCommand.activeTextView(),
              !textView.hasMarkedText(),
              textView.selectedRange().length == 0 else {
            dismiss()
            return
        }
        let caret = textView.selectedRange().location
        let studyLanguage = AppLanguage.current.studyLanguage
        guard let query = LeafspanSlashCommandParser.activePrefixQuery(
            in: textView.string,
            caretUTF16Offset: caret,
            language: studyLanguage
        ) else {
            dismiss()
            return
        }

        activeTextView = textView
        activeModel = model
        activeRange = query.tokenRangeUTF16
        state.studyLanguage = studyLanguage
        if state.suggestions != query.suggestions {
            state.suggestions = query.suggestions
            state.selectedIndex = 0
        }
        state.onSelect = { [weak self] command in
            self?.commit(command)
        }
        showPanel(anchoredTo: textView, tokenRange: query.tokenRangeUTF16)
    }

    func handleNavigationKeyDown(_ event: NSEvent) -> Bool {
        guard isVisible else { return false }
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard modifiers.isEmpty else { return false }
        switch event.keyCode {
        case 125: // Down arrow
            state.moveSelection(delta: 1)
            return true
        case 126: // Up arrow
            state.moveSelection(delta: -1)
            return true
        case 53: // Escape
            dismiss()
            return true
        case 48, 36: // Tab or Return
            if let selected = state.currentSelection {
                commit(selected)
                return true
            }
            return false
        default:
            return false
        }
    }

    func revalidateCaret(in textView: NSTextView) {
        guard isVisible else { return }
        guard !textView.hasMarkedText(),
              textView.selectedRange().length == 0,
              LeafspanSlashCommandParser.activePrefixQuery(
                  in: textView.string,
                  caretUTF16Offset: textView.selectedRange().location
              ) != nil else {
            dismiss()
            return
        }
        refreshNow(model: activeModel)
    }

    func dismiss() {
        refreshTask?.cancel()
        panel?.orderOut(nil)
    }

    private func commit(_ command: LeafspanSlashCommand) {
        guard let textView = activeTextView else {
            dismiss()
            return
        }
        let range = activeRange
        let model = activeModel
        dismiss()
        _ = MarkdownSlashCommandHandler.execute(
            command,
            replacing: range,
            in: textView,
            model: model
        )
    }

    private func showPanel(anchoredTo textView: NSTextView, tokenRange: NSRange) {
        let panel = ensurePanel()
        let rowHeight: CGFloat = 30
        let visibleRows = min(state.suggestions.count, 9)
        let height = CGFloat(visibleRows) * rowHeight + 16
        let width: CGFloat = 304
        let screenRect = textView.firstRect(forCharacterRange: tokenRange, actualRange: nil)
        var origin = NSPoint(x: screenRect.minX, y: screenRect.minY - height - 6)
        if let visible = textView.window?.screen?.visibleFrame {
            if origin.y < visible.minY + 12 {
                origin.y = screenRect.maxY + 6
            }
            origin.x = min(max(origin.x, visible.minX + 12), visible.maxX - width - 12)
        }
        panel.setFrame(NSRect(origin: origin, size: NSSize(width: width, height: height)), display: true)
        if !panel.isVisible {
            textView.window?.addChildWindow(panel, ordered: .above)
            panel.orderFront(nil)
        }
    }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 304, height: 220),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.collectionBehavior = [.transient, .ignoresCycle]
        panel.contentView = NSHostingView(rootView: SlashCommandPopoverView(state: state))
        self.panel = panel
        return panel
    }
}
