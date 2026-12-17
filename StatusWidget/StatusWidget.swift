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
        state.volume = 30
        state.battery = 85
        state.power = .charging
        let preview = SnapshotCache.received(name: "MacBook Air", state: state)
        return StatusEntry(date: preview.time, value: preview)
    }

    func getSnapshot(in context: Context, completion: @escaping (StatusEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : StatusEntry(value: SnapshotCache.latest))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<StatusEntry>) -> Void) {
        let current = StatusEntry(value: SnapshotCache.latest)
        #if os(iOS)
        if let value = current.value, let expires = value.onlineUntil, value.isOnline(at: current.date) {
            // The second entry clears the dot even when the app never sends a disconnect.
            let stale = StatusEntry(date: expires, value: value)
            completion(Timeline(entries: [current, stale], policy: .atEnd))
            return
        }
        #endif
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
                PhoneStatusFace(value: value, date: entry.date, medium: family == .systemMedium)
                #else
                VStack(alignment: .leading, spacing: 4) {
                    Label(value.wifi, systemImage: "wifi").privacySensitive().lineLimit(1)
                    HStack {
                        Label(value.sound, systemImage: "speaker.wave.2")
                        Label(value.battery, systemImage: value.powerIcon)
                    }.minimumScaleFactor(0.65)
                    HStack {
                        Image(systemName: "clock")
                        Text(value.time, style: .relative)
                    }.foregroundStyle(.secondary).font(.caption2)
                }.font(.caption).frame(maxWidth: .infinity, alignment: .leading)
                #endif
            } else {
                Label("Open LazyRemote to connect", systemImage: "desktopcomputer").font(.caption)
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
        .description("Last Wi-Fi, volume and battery reading from your Mac.")
        #if os(iOS)
        .supportedFamilies([.systemSmall, .systemMedium])
        #else
        .supportedFamilies([.accessoryRectangular])
        #endif
    }
}
