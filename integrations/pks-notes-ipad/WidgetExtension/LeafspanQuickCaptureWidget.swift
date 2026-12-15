import LeafspanShared
import SwiftUI
import WidgetKit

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
        .configurationDisplayName("Quick Capture")
        .description("Jump straight into a text or voice short note.")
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
                        Text("Voice Short Note")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
            }
        case .systemMedium:
            HStack(spacing: 12) {
                Link(destination: LeafspanDeepLink.quickCaptureURL) {
                    actionTile(title: "Quick Note", subtitle: "Type a thought", symbol: "bolt.fill")
                }
                Link(destination: LeafspanDeepLink.voiceCaptureURL) {
                    actionTile(title: "Voice Note", subtitle: "Speak & transcribe", symbol: "mic.fill")
                }
            }
        default:
            Link(destination: LeafspanDeepLink.quickCaptureURL) {
                VStack(alignment: .leading, spacing: 8) {
                    Image(systemName: "bolt.fill")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                    Spacer(minLength: 0)
                    Text("Quick Capture")
                        .font(.headline)
                    Text("New Short Note")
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
