import SwiftUI

struct SettingsIcon: View {
    let symbol: String
    let color: Color
    let size: CGFloat

    private var fill: LinearGradient {
        let colors: [Color] = color == .blue
            ? [Color(.displayP3, red: 0.248, green: 0.556, blue: 0.971),
               Color(.displayP3, red: 0.220, green: 0.502, blue: 0.937)]
            : [color.opacity(0.92), color]
        return LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.235, style: .continuous)
        Image(systemName: symbol)
            .font(.system(size: size * (symbol == "wifi" ? 0.51 : 0.56), weight: .medium))
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.14), radius: size / 22, y: size / 24)
            .frame(width: size, height: size)
            .background(fill, in: shape)
            .overlay(shape.strokeBorder(.white.opacity(0.22), lineWidth: 0.7))
            .accessibilityHidden(true)
    }
}
