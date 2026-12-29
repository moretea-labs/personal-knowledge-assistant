import AppIntents
import LeafspanShared
import SwiftUI
import WidgetKit

enum WidgetDisplayMode: String, AppEnum {
    case single
    case list

    static var typeDisplayRepresentation: TypeDisplayRepresentation {
        TypeDisplayRepresentation(name: "Display Mode")
    }

    static var caseDisplayRepresentations: [WidgetDisplayMode: DisplayRepresentation] {
        [
            .single: DisplayRepresentation(title: "Single Note"),
            .list: DisplayRepresentation(title: "Note List")
        ]
    }
}

enum WidgetNoteSource: String, AppEnum {
    case latest
    case pinned
    case tag

    static var typeDisplayRepresentation: TypeDisplayRepresentation {
        TypeDisplayRepresentation(name: "Source")
    }

    static var caseDisplayRepresentations: [WidgetNoteSource: DisplayRepresentation] {
        [
            .latest: DisplayRepresentation(title: "Latest"),
            .pinned: DisplayRepresentation(title: "Pinned"),
            .tag: DisplayRepresentation(title: "By Tag")
        ]
    }
}

struct LeafspanShortNotesIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Short Notes"
    static var description = IntentDescription("Show pinned or recent short notes from Leafspan.")

    @Parameter(title: "Display Mode", default: .list)
    var displayMode: WidgetDisplayMode

    @Parameter(title: "Source", default: .latest)
    var source: WidgetNoteSource

    @Parameter(title: "Tag (when Source is By Tag)", default: "")
    var tagName: String
}

struct LeafspanShortNotesEntry: TimelineEntry {
    let date: Date
    let workspaceName: String
    let items: [LeafspanWidgetShortNoteItem]
    let displayMode: WidgetDisplayMode
    let source: WidgetNoteSource
}

struct LeafspanShortNotesProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> LeafspanShortNotesEntry {
        LeafspanShortNotesEntry(
            date: Date(),
            workspaceName: "Leafspan",
            items: [
                LeafspanWidgetShortNoteItem(
                    id: "sample",
                    relativePath: "Short Notes/sample.md",
                    title: LeafspanWidgetL10n.text("Quick Thought", zh: "灵感速记", ja: "ひらめきメモ"),
                    preview: LeafspanWidgetL10n.text(
                        "Capture ideas, quotes, or voice notes in one tap.",
                        zh: "一键记下想法、摘录或语音短笔记。",
                        ja: "アイデアや引用、音声メモをワンタップで記録。"
                    ),
                    tags: ["idea"],
                    isPinned: true,
                    createdAt: Date(),
                    modifiedAt: Date()
                )
            ],
            displayMode: context.family == .systemSmall ? .single : .list,
            source: .latest
        )
    }

    func snapshot(for configuration: LeafspanShortNotesIntent, in context: Context) async -> LeafspanShortNotesEntry {
        buildEntry(for: configuration, family: context.family)
    }

    func timeline(for configuration: LeafspanShortNotesIntent, in context: Context) async -> Timeline<LeafspanShortNotesEntry> {
        let entry = buildEntry(for: configuration, family: context.family)
        let nextRefresh = Calendar.current.date(byAdding: .minute, value: 30, to: Date()) ?? Date().addingTimeInterval(1800)
        return Timeline(entries: [entry], policy: .after(nextRefresh))
    }

    private func buildEntry(for configuration: LeafspanShortNotesIntent, family: WidgetFamily) -> LeafspanShortNotesEntry {
        let snapshot = LeafspanWidgetSharedStore.loadSnapshot()
        let maxCount: Int
        if configuration.displayMode == .single || family == .systemSmall {
            maxCount = 1
        } else if family == .systemLarge {
            maxCount = 5
        } else {
            maxCount = 3
        }
        let filtered = snapshot?.filtered(
            source: configuration.source.rawValue,
            tag: configuration.tagName,
            limit: maxCount
        ) ?? []
        return LeafspanShortNotesEntry(
            date: Date(),
            workspaceName: snapshot?.workspaceName ?? "Leafspan",
            items: filtered,
            displayMode: family == .systemSmall ? .single : configuration.displayMode,
            source: configuration.source
        )
    }
}

struct LeafspanShortNotesWidget: Widget {
    let kind = "LeafspanShortNotesWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: kind,
            intent: LeafspanShortNotesIntent.self,
            provider: LeafspanShortNotesProvider()
        ) { entry in
            LeafspanShortNotesWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName(LeafspanWidgetL10n.text("Short Notes", zh: "短笔记", ja: "ショートノート"))
        .description(
            LeafspanWidgetL10n.text(
                "View recent or pinned short notes and jump straight into capture.",
                zh: "查看最近或置顶短笔记，并一键开始记录。",
                ja: "最近またはピン留めされたショートノートを表示し、すぐに記録を始められます。"
            )
        )
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

private struct LeafspanShortNotesWidgetView: View {
    let entry: LeafspanShortNotesEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            headerRow
            if entry.items.isEmpty {
                Spacer(minLength: 0)
                if entry.source == .pinned {
                    Link(destination: LeafspanDeepLink.shortNotesURL) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(
                                LeafspanWidgetL10n.text(
                                    "No pinned short notes",
                                    zh: "还没有置顶短笔记",
                                    ja: "ピン留めされたショートノートはありません"
                                )
                            )
                            .font(.subheadline.weight(.semibold))
                            Text(
                                LeafspanWidgetL10n.text(
                                    "Pin a short note in Leafspan to show it here",
                                    zh: "在 Leafspan 中置顶短笔记后将显示在这里",
                                    ja: "Leafspan でショートノートをピン留めするとここに表示されます"
                                )
                            )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                    }
                } else {
                    Link(destination: LeafspanDeepLink.quickCaptureURL) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(
                                LeafspanWidgetL10n.text(
                                    "No short notes yet",
                                    zh: "还没有短笔记",
                                    ja: "ショートノートはまだありません"
                                )
                            )
                            .font(.subheadline.weight(.semibold))
                            Text(
                                LeafspanWidgetL10n.text(
                                    "Tap to capture a quick thought",
                                    zh: "轻点立即记下想法",
                                    ja: "タップして思いつきをすぐ記録"
                                )
                            )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                    }
                }
                Spacer(minLength: 0)
            } else if entry.displayMode == .single || family == .systemSmall {
                if let item = entry.items.first {
                    singleNoteView(item)
                }
            } else {
                listView(Array(entry.items.prefix(family == .systemLarge ? 5 : 3)))
            }
        }
    }

    private var headerRow: some View {
        HStack(spacing: 6) {
            Image(systemName: "leaf.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.green)
            Text(entry.workspaceName)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
            Spacer()
            if family != .systemSmall {
                Link(destination: LeafspanDeepLink.voiceCaptureURL) {
                    Image(systemName: "mic.circle.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                }
            }
            Link(destination: LeafspanDeepLink.quickCaptureURL) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
            }
        }
    }

    private func singleNoteView(_ item: LeafspanWidgetShortNoteItem) -> some View {
        Link(destination: LeafspanDeepLink.openDocumentURL(relativePath: item.relativePath)) {
            VStack(alignment: .leading, spacing: 6) {
                Text(item.preview.isEmpty ? item.title : item.preview)
                    .font(.subheadline)
                    .lineLimit(family == .systemSmall ? 4 : 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    if item.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                    Text(item.createdAt, style: .relative)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func listView(_ items: [LeafspanWidgetShortNoteItem]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(items) { item in
                Link(destination: LeafspanDeepLink.openDocumentURL(relativePath: item.relativePath)) {
                    HStack(spacing: 6) {
                        if item.isPinned {
                            Image(systemName: "pin.fill")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        }
                        Text(item.preview.isEmpty ? item.title : item.preview)
                            .font(.caption)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(item.createdAt, style: .relative)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }
                if item.id != items.last?.id {
                    Divider()
                }
            }
            Spacer(minLength: 0)
        }
    }
}
