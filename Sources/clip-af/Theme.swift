import SwiftUI

/// The panel's colours. It is always dark.
enum Palette {
    static let bg = Color(red: 0.09, green: 0.10, blue: 0.11)
    static let surface = Color(red: 0.12, green: 0.13, blue: 0.15)
    static let surfaceHigh = Color(red: 0.19, green: 0.21, blue: 0.24)
    static let border = Color.white.opacity(0.09)
    static let borderStrong = Color.white.opacity(0.18)
    static let fg = Color(red: 0.92, green: 0.93, blue: 0.94)
    static let muted = Color(red: 0.58, green: 0.61, blue: 0.66)
    static let accent = Color(red: 0.45, green: 0.69, blue: 0.98)
    static let ok = Color(red: 0.45, green: 0.80, blue: 0.54)
    static let warn = Color(red: 0.95, green: 0.71, blue: 0.35)
}

enum Metric {
    static let hair: CGFloat = 1
    static let gap: CGFloat = 8
    static let pad: CGFloat = 12
    static let radiusSmall: CGFloat = 6
    static let controlHeight: CGFloat = 26
}

struct HairDivider: View {
    var body: some View { Rectangle().fill(Palette.border).frame(height: Metric.hair) }
}

struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(0.6).foregroundStyle(Palette.muted)
    }
}

extension View {
    /// The base look of the whole panel.
    func panelStyle() -> some View {
        foregroundStyle(Palette.fg).tint(Palette.accent).environment(\.colorScheme, .dark)
    }

    /// A sunken box for a text field or a value.
    func well() -> some View {
        background(Palette.surface, in: .rect(cornerRadius: Metric.radiusSmall))
            .overlay(RoundedRectangle(cornerRadius: Metric.radiusSmall).strokeBorder(Palette.border))
    }
}

struct PanelButtonStyle: ButtonStyle {
    let filled: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 10)
            .frame(height: Metric.controlHeight)
            .foregroundStyle(filled ? Palette.bg : Palette.fg)
            .background(filled ? Palette.accent : Palette.surfaceHigh, in: .rect(cornerRadius: Metric.radiusSmall))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(.rect)
    }
}

extension ButtonStyle where Self == PanelButtonStyle {
    static var filled: PanelButtonStyle { PanelButtonStyle(filled: true) }
    static var quiet: PanelButtonStyle { PanelButtonStyle(filled: false) }
}
