// ⌚ The button on the watch face (a complication): tap → the app opens recording.
import SwiftUI
import WidgetKit

@main
struct TalkWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "com.clawd.dictate.harness.watch.talk", provider: Still()) { _ in Face() }
            .configurationDisplayName("Talk")
            .description("Record a note for the harness.")
            .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryInline, .accessoryRectangular])
    }
}

/// Nothing on it ever changes.
struct Still: TimelineProvider {
    struct Entry: TimelineEntry { let date: Date }
    func placeholder(in c: Context) -> Entry { Entry(date: .now) }
    func getSnapshot(in c: Context, completion: @escaping (Entry) -> Void) { completion(Entry(date: .now)) }
    func getTimeline(in c: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        completion(Timeline(entries: [Entry(date: .now)], policy: .never))
    }
}

private struct Face: View {
    @Environment(\.widgetFamily) private var family
    var body: some View {
        Group {
            switch family {
            case .accessoryInline, .accessoryRectangular: Label("Talk to clawd", systemImage: "mic.fill").font(.headline)
            default: ZStack { AccessoryWidgetBackground(); Image(systemName: "mic.fill").font(.title2).foregroundStyle(.red).widgetAccentable() }
            }
        }
        .containerBackground(.clear, for: .widget)
        .widgetURL(URL(string: "clawdwatch://record"))
    }
}
