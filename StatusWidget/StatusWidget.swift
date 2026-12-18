import WidgetKit
import SwiftUI
import RemoteProtocol

struct StatusEntry: TimelineEntry {
    var date = Date()
    var value: SnapshotCache?
}

struct StatusProvider: TimelineProvider {
    func placeholder(in context: Context) -> StatusEntry {
        var state = MacSnapshot()
        state.wifi = true
        state.ssid = "Home"
        state.battery = 85
        state.power = .charging
        let preview = SnapshotCache(name: "MacBook Air", state: state, time: .now, locked: true)
        return StatusEntry(date: preview.time, value: preview)
    }

    func getSnapshot(in context: Context, completion: @escaping (StatusEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : StatusEntry(value: SnapshotCache.latest))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<StatusEntry>) -> Void) {
        let current = StatusEntry(value: SnapshotCache.latest)
        completion(Timeline(entries: [current], policy: .after(current.date.addingTimeInterval(900))))
    }
}

struct StatusWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: StatusEntry

    var body: some View {
        Group {
            if let value = entry.value {
                #if os(iOS)
                PhoneStatusFace(value: value, medium: family == .systemMedium)
                #else
                VStack(alignment: .leading, spacing: 4) {
                    Label(value.wifi, systemImage: value.wifiIcon)
                        .font(.headline).privacySensitive().lineLimit(1).truncationMode(.middle)
                    HStack {
                        Label(value.lockText, systemImage: value.lockIcon)
                            .privacySensitive()
                            .accessibilityLabel("Screen Lock")
                            .accessibilityValue(Text(verbatim: value.lockText))
                        Label(value.battery, systemImage: value.powerIcon)
                    }.lineLimit(1).minimumScaleFactor(0.65)
                    HStack {
                        Image(systemName: "clock")
                        Text(value.time, style: .relative)
                    }.foregroundStyle(.secondary).font(.caption2)
                }.font(.caption).frame(maxWidth: .infinity, alignment: .leading)
                #endif
            } else {
                Label("Open MyMac to connect", systemImage: "desktopcomputer").font(.caption)
            }
        }
        #if os(iOS)
        .containerBackground(Color(uiColor: .systemBackground), for: .widget)
        #else
        .containerBackground(.fill.tertiary, for: .widget)
        #endif
    }
}

@main
struct StatusWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "MacStatus", provider: StatusProvider()) { entry in
            StatusWidgetView(entry: entry)
        }
        .configurationDisplayName("Mac Status")
        .description("Your Mac’s last reported Wi-Fi, screen lock and battery status.")
        #if os(iOS)
        .supportedFamilies([.systemSmall, .systemMedium])
        #else
        .supportedFamilies([.accessoryRectangular])
        #endif
    }
}
