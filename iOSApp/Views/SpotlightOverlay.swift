import RemoteClientCore
import SwiftUI

/// The design's magnifier, drawn in an 18-unit box and scaled to the frame.
/// Stroke widths are in those units.
struct Magnifier: View {
    let size: CGFloat
    let ringWidth: CGFloat
    let handleWidth: CGFloat
    let color: Color

    private struct Ring: Shape {
        func path(in rect: CGRect) -> Path {
            let s = rect.width / 18
            return Path(ellipseIn: CGRect(x: (7.6 - 5.9) * s, y: (7.6 - 5.9) * s, width: 11.8 * s, height: 11.8 * s))
        }
    }

    private struct Handle: Shape {
        func path(in rect: CGRect) -> Path {
            let s = rect.width / 18
            var p = Path()
            p.move(to: CGPoint(x: 12 * s, y: 12 * s))
            p.addLine(to: CGPoint(x: 16.3 * s, y: 16.3 * s))
            return p
        }
    }

    var body: some View {
        let s = size / 18
        ZStack {
            Ring().stroke(color, lineWidth: ringWidth * s)
            Handle().stroke(color, style: StrokeStyle(lineWidth: handleWidth * s, lineCap: .round))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct InputBackdrop: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @ViewBuilder var body: some View {
        if reduceTransparency {
            Color(uiColor: .systemGroupedBackground)
        } else if #available(iOS 26, *) {
            Color.black.opacity(0.08).glassEffect(.clear, in: Rectangle())
        } else {
            Rectangle().fill(.ultraThinMaterial)
        }
    }
}

struct SpotlightOverlay: View {
    let model: RemoteViewModel
    let dismiss: () -> Void
    @State private var submitted = false
    @State private var query = ""
    @FocusState private var isFocused: Bool
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        ZStack(alignment: .top) {
            InputBackdrop()
                .ignoresSafeArea()
                .contentShape(.rect)
                .onTapGesture { dismiss() }
                .accessibilityElement()
                .accessibilityLabel("Spotlight Search")
                .accessibilityAction(named: "Close Spotlight") { dismiss() }

            VStack(spacing: 10) {
                pill
                if let results = model.spotlightCard, !results.titles.isEmpty {
                    ResultsCard(results: results, maxHeight: compact ? 108 : 370)
                }
            }
            .frame(maxWidth: compact ? 540 : .infinity)
            .padding(.horizontal, 14)
            .padding(.top, compact ? 12 : 70)
        }
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { dismiss() }
        .onAppear {
            model.setSpotlightOpen(true)
            isFocused = true
        }
        .onChange(of: query) { model.typeSpotlight(query) }
        .onDisappear {
            model.setSpotlightOpen(false)
            if !submitted { model.tap(.spotlight, feedback: false) }
        }
    }

    private var compact: Bool { verticalSizeClass == .compact }

    private var pill: some View {
        HStack(spacing: 12) {
            Magnifier(size: 22, ringWidth: 1.6, handleWidth: 1.8, color: .secondary)
            TextField(
                "",
                text: $query,
                prompt: Text("Spotlight Search").foregroundColor(Color(uiColor: .secondaryLabel))
            )
            .font(.title2)
            .foregroundStyle(.primary)
            .lineLimit(1)
            .focused($isFocused)
            .submitLabel(.go)
            .onSubmit(go)
            .accessibilityLabel("Spotlight Search")
        }
        .padding(.horizontal, 20)
        .frame(minHeight: 56)
        .searchGlass(in: Capsule())
    }

    private func go() {
        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            submitted = true
            model.goSpotlight()
        }
        dismiss()
    }
}

extension View {
    func searchResultsGlass() -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return searchGlass(in: shape)
            .clipShape(shape)
            .shadow(color: .black.opacity(0.12), radius: 15, y: 6)
    }

    @ViewBuilder func searchGlass<S: Shape>(in shape: S) -> some View {
        if #available(iOS 26, *) {
            glassEffect(.regular, in: shape)
        } else {
            background(.regularMaterial, in: shape)
        }
    }
}

/// The Mac's results as text. Display only: rows have no press state and no action.
private struct ResultsCard: View {
    let results: SpotlightResults
    let maxHeight: CGFloat

    var body: some View {
        ScrollView {
            VStack(spacing: 2) {
                ForEach(Array(results.titles.enumerated()), id: \.offset) { index, title in
                    ResultRow(title: title, results: results, isTopHit: index == 0)
                }
            }
            .padding(6)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: maxHeight)
        .fixedSize(horizontal: false, vertical: true)
        .searchResultsGlass()
    }
}

private struct ResultRow: View {
    let title: String
    let results: SpotlightResults
    let isTopHit: Bool

    var body: some View {
        HStack(spacing: 12) {
            Text(title.first.map { String($0).uppercased() } ?? "")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .background(
                    LinearGradient(
                        colors: [Color(red: 142 / 255, green: 142 / 255, blue: 147 / 255),
                                 Color(red: 99 / 255, green: 99 / 255, blue: 102 / 255)],
                        startPoint: .top, endPoint: .bottom),
                    in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(0.22), lineWidth: 0.5))
                .accessibilityHidden(true)
            Text(attributed)
                .font(.body)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            if isTopHit {
                Text("Open")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 9)
                    .frame(height: 24)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 7))
                    .accessibilityHidden(true)
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, 12)
        .frame(minHeight: 52)
        .background(isTopHit ? Color.accentColor.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }

    /// Matched characters in semibold, the rest regular.
    private var attributed: AttributedString {
        var text = AttributedString(title)
        text.font = .body
        for range in results.matchedRanges(in: title) {
            if let bold = Range(range, in: text) { text[bold].font = .body.weight(.semibold) }
        }
        return text
    }
}
