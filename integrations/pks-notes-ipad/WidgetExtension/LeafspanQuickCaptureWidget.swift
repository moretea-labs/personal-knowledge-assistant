import LeafspanShared
import SwiftUI
import WidgetKit

enum LeafspanWidgetL10n {
    static func text(_ en: String, zh: String, ja: String) -> String {
        switch LeafspanStudyLanguage.resolve() {
        case .simplifiedChinese: return zh
        case .japanese: return ja
        case .english: return en
        }
    }
}

struct LeafspanQuickCaptureEntry: TimelineEntry {
    let date: Date
}

struct LeafspanQuickCaptureProvider: TimelineProvider {
    func placeholder(in context: Context) -> LeafspanQuickCaptureEntry {
        LeafspanQuickCaptureEntry(date: Date())
    }

    func getSnapshot(in context: Context, completion: @escaping (LeafspanQuickCaptureEntry) -> Void) {
        completion(LeafspanQuickCaptureEntry(date: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<LeafspanQuickCaptureEntry>) -> Void) {
        completion(Timeline(entries: [LeafspanQuickCaptureEntry(date: Date())], policy: .never))
    }
}

struct LeafspanQuickCaptureWidget: Widget {
    let kind = "LeafspanQuickCaptureWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: LeafspanQuickCaptureProvider()) { _ in
            LeafspanQuickCaptureWidgetView()
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName(LeafspanWidgetL10n.text("Quick Capture", zh: "闪记", ja: "クイックキャプチャ"))
        .description(
            LeafspanWidgetL10n.text(
                "Jump straight into a text or voice short note.",
                zh: "一键开始文字或语音短笔记。",
                ja: "テキストまたは音声のショートノートをすぐに記録します。"
            )
        )
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular])
    }
}

private struct LeafspanQuickCaptureWidgetView: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryCircular:
            Link(destination: LeafspanDeepLink.quickCaptureURL) {
                ZStack {
                    AccessoryWidgetBackground()
                    Image(systemName: "bolt.fill")
                        .font(.title3)
                }
            }
        case .accessoryRectangular:
            Link(destination: LeafspanDeepLink.voiceCaptureURL) {
                HStack(spacing: 8) {
                    Image(systemName: "mic.fill")
                        .font(.headline)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Leafspan")
                            .font(.caption.weight(.semibold))
                        Text(LeafspanWidgetL10n.text("Voice Short Note", zh: "语音短笔记", ja: "音声ショートノート"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
            }
        case .systemMedium:
            HStack(spacing: 12) {
                Link(destination: LeafspanDeepLink.quickCaptureURL) {
                    actionTile(
                        title: LeafspanWidgetL10n.text("Quick Note", zh: "快速笔记", ja: "クイックメモ"),
                        subtitle: LeafspanWidgetL10n.text("Type a thought", zh: "记下此刻想法", ja: "思いつきを入力"),
                        symbol: "bolt.fill"
                    )
                }
                Link(destination: LeafspanDeepLink.voiceCaptureURL) {
                    actionTile(
                        title: LeafspanWidgetL10n.text("Voice Note", zh: "语音闪记", ja: "音声メモ"),
                        subtitle: LeafspanWidgetL10n.text("Speak & transcribe", zh: "点击即说，实时转写", ja: "話してそのまま文字起こし"),
                        symbol: "mic.fill"
                    )
                }
            }
        default:
            Link(destination: LeafspanDeepLink.quickCaptureURL) {
                VStack(alignment: .leading, spacing: 8) {
                    Image(systemName: "bolt.fill")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                    Spacer(minLength: 0)
                    Text(LeafspanWidgetL10n.text("Quick Capture", zh: "闪记", ja: "クイックキャプチャ"))
                        .font(.headline)
                    Text(LeafspanWidgetL10n.text("New Short Note", zh: "新建短笔记", ja: "新規ショートノート"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func actionTile(title: String, subtitle: String, symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: symbol)
                .font(.title3.weight(.semibold))
                .foregroundStyle(Color.accentColor)
            Spacer(minLength: 0)
            Text(title)
                .font(.subheadline.weight(.semibold))
            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.background.secondary))
    }
}
