#if os(iOS)
import SwiftUI
import WidgetKit

/// The host supplies margins, background and the date of the timeline entry.
struct PhoneStatusFace: View {
    let value: SnapshotCache
    let date: Date
    let medium: Bool

    private var online: Bool { value.isOnline(at: date) }
    private var volumeSymbol: String {
        switch value.state.volume ?? -1 {
        case -1: "speaker.fill"
        case 0: "speaker.slash.fill"
        case 1...33: "speaker.wave.1.fill"
        case 34...66: "speaker.wave.2.fill"
        default: "speaker.wave.3.fill"
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let diameter = max(26, min(medium ? 64 : 56,
                medium ? proxy.size.width * 0.2 : proxy.size.width * 0.44,
                proxy.size.height - (medium ? 36 : 48)))
            if medium {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Image(systemName: "laptopcomputer")
                            .font(.system(size: 34, weight: .medium))
                            .foregroundStyle(.primary)
                            .accessibilityHidden(true)
                        Spacer(minLength: 2)
                        name
                        network
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    meters(diameter: diameter)
                }
                .frame(maxHeight: .infinity)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    Spacer(minLength: 2)
                    meters(diameter: diameter)
                        .frame(maxWidth: .infinity)
                    Spacer(minLength: 2)
                    HStack(spacing: 5) {
                        network
                        Spacer(minLength: 0)
                        if online { Circle().fill(.green).frame(width: 8, height: 8) }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityValue(online ? Text("Connected") : Text("Offline"))
                }
                .frame(maxHeight: .infinity)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private var name: some View {
        HStack(spacing: 6) {
            if online {
                Circle().fill(.green).frame(width: 8, height: 8)
            }
            Text(verbatim: value.name)
                .font(.headline)
                .lineLimit(2)
                .truncationMode(.middle)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: value.name))
        .accessibilityValue(online ? Text("Connected") : Text("Offline"))
    }

    private var network: some View {
        HStack(spacing: 5) {
            Image(systemName: value.state.wifi == false ? "wifi.slash" : "wifi")
                .fontWeight(.semibold)
            Text(verbatim: value.wifi).lineLimit(1).truncationMode(.middle)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .privacySensitive()
        .accessibilityElement(children: .combine)
    }

    private func meters(diameter: CGFloat) -> some View {
        HStack(spacing: medium ? 14 : 12) {
            meter("Volume", symbol: volumeSymbol, level: value.state.volume, text: value.sound,
                  tint: .blue, diameter: diameter)
            meter("Battery", symbol: value.powerIcon, level: value.state.battery, text: value.battery,
                  tint: value.state.power == .battery && (value.state.battery ?? 100) <= 20 ? .red : .green,
                  diameter: diameter)
        }
        .opacity(online ? 1 : 0.65)
    }

    private func meter(_ title: LocalizedStringKey, symbol: String, level: Int?, text: String,
                       tint: Color, diameter: CGFloat) -> some View {
        VStack(spacing: medium ? 6 : 3) {
            ZStack {
                Circle().strokeBorder(.quaternary, lineWidth: diameter * 0.1)
                if let level {
                    Circle().inset(by: diameter * 0.05)
                        .trim(from: 0, to: CGFloat(level) / 100)
                        .stroke(tint, style: StrokeStyle(lineWidth: diameter * 0.1, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .widgetAccentable()
                }
                Image(systemName: symbol)
                    .font(.system(size: diameter * 0.34, weight: .medium))
            }
            .frame(width: diameter, height: diameter)
            Text(verbatim: text)
                .font(medium ? .headline : .caption.weight(.semibold))
                .monospacedDigit()
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(verbatim: text))
    }
}
#endif
