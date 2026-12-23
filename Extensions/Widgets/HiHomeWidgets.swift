import AppIntents
import HiCore
import HiDesign
import SwiftUI
import WidgetKit

// 主屏小组件（§10.6）：小 = 一个大 mic（录一段）；中 = 最近 3 条记忆标题 + "Needs you N"（ia-spec 3.9；中性，无红色计数）。

struct HiEntry: TimelineEntry {
    let date: Date
    let snapshot: HiShared.Snapshot
}

struct HiSnapshotProvider: TimelineProvider {
    func placeholder(in context: Context) -> HiEntry { HiEntry(date: .now, snapshot: .init(titles: ["Quote v3 · 4200 USD", "Voice 47 sec", "Friday review"], pending: 1, updatedAt: .now)) }
    func getSnapshot(in context: Context, completion: @escaping (HiEntry) -> Void) { completion(entry()) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<HiEntry>) -> Void) {
        completion(Timeline(entries: [entry()], policy: .after(.now.addingTimeInterval(3600))))
    }
    private func entry() -> HiEntry { HiEntry(date: .now, snapshot: HiShared.snapshot ?? .init(titles: [], pending: 0, updatedAt: .now)) }
}

struct HiMicWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "chat.anet.hi.widget.mic", provider: HiSnapshotProvider()) { _ in
            MicWidgetView().hiLanguage()
            .containerBackground(Color.sh.background, for: .widget)
        }
        .configurationDisplayName("Record")
        .description("One tap to record a thought.")
        .supportedFamilies([.systemSmall])
    }
}

struct HiRecentWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "chat.anet.hi.widget", provider: HiSnapshotProvider()) { e in
            RecentView(snapshot: e.snapshot).hiLanguage()
                .containerBackground(Color.sh.background, for: .widget)
                .widgetURL(HiLinks.home)          // a tap opens Home (ia-spec 3.9)
        }
        .configurationDisplayName("Recent")
        .description("Recent memories and what needs you.")
        .supportedFamilies([.systemMedium])
    }
}

