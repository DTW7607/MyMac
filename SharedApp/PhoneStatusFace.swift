#if os(iOS)
import SwiftUI
import WidgetKit

struct PhoneStatusFace: View {
    let value: SnapshotCache
    let medium: Bool

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                if medium {
                    Label {
                        Text(verbatim: value.name).truncationMode(.middle)
                    } icon: {
                        Image(systemName: "laptopcomputer")
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                } else {
                    HStack {
                        wifiIcon
                        Spacer(minLength: 4)
                        Label(value.battery, systemImage: value.powerIcon)
                            .font(.subheadline.weight(.semibold))
                            .labelStyle(.titleAndIcon)
                            .minimumScaleFactor(0.8)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    if medium { wifiIcon }
                    Text(verbatim: value.wifi)
                        .font(medium ? .headline : .callout.weight(.semibold))
                        .lineLimit(2)
                        .minimumScaleFactor(0.75)
                        .truncationMode(.middle)
                }
                .privacySensitive()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Wi-Fi")
                .accessibilityValue(Text(verbatim: value.wifi))
                Spacer(minLength: 0)
                Label(value.lockText, systemImage: value.lockIcon)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .privacySensitive()
                    .accessibilityLabel("Screen Lock")
                    .accessibilityValue(Text(verbatim: value.lockText))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            if medium { batteryMeter }
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private var wifiIcon: some View {
        Image(systemName: value.wifiIcon)
            .font(.title2.weight(.semibold))
            .foregroundStyle(value.state.wifi == true ? Color.blue : Color.secondary)
            .widgetAccentable()
            .accessibilityHidden(true)
    }

    private var batteryMeter: some View {
        VStack(spacing: 6) {
            ZStack {
                Circle().strokeBorder(.quaternary, lineWidth: 6)
                if let level = value.state.battery {
                    Circle().inset(by: 3)
                        .trim(from: 0, to: CGFloat(level) / 100)
                        .stroke(value.state.power == .battery && level <= 20 ? Color.red : Color.green,
                                style: StrokeStyle(lineWidth: 6, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .widgetAccentable()
                }
                Image(systemName: value.powerIcon)
                    .font(.title3.weight(.medium))
            }
            .frame(width: 60, height: 60)
            Text(verbatim: value.battery)
                .font(.headline)
                .monospacedDigit()
                .contentTransition(.numericText())
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Battery")
        .accessibilityValue(Text(verbatim: value.battery))
    }
}
#endif
