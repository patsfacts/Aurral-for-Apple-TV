import SwiftUI

/// Any button beside Play: a circle with its icon, which widens to show its
/// label while it's focused.
struct PillButton: View {
    let title: String
    let icon: Image
    let action: () -> Void

    init(_ title: String, systemImage: String, action: @escaping () -> Void) {
        self.init(title, icon: Image(systemName: systemImage), action: action)
    }

    init(_ title: String, icon: Image, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.action = action
    }

    var body: some View {
        Button(title, action: action).buttonStyle(PillButtonStyle(icon: icon))
            // Its words aren't drawn while it's a circle, and the icon's own name
            // would be read instead, such as "Two People" for Credits.
            .accessibilityLabel(title)
    }
}

private struct PillButtonStyle: ButtonStyle {
    let icon: Image

    func makeBody(configuration: Configuration) -> some View { Pill(configuration: configuration, icon: icon) }

    private struct Pill: View {
        let configuration: Configuration
        let icon: Image
        @Environment(\.isFocused) private var isFocused
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            Widening(amount: isFocused ? 1 : 0) {
                HStack(spacing: 12) {
                    icon.resizable().scaledToFit().fontWeight(.medium).frame(width: 30, height: 30)
                    configuration.label.font(.system(size: 29, weight: .semibold)).lineLimit(1).opacity(isFocused ? 1 : 0)
                }
                .padding(.leading, 22)
                .padding(.trailing, 26)
                .fixedSize()
            }
            .foregroundStyle(isFocused ? .black : .white)
            .background(.white.opacity(isFocused ? 0.95 : 0.16), in: .capsule)
            .clipShape(.capsule)
            .shadow(color: .black.opacity(isFocused ? 0.35 : 0), radius: 16, y: 10)
            .opacity(isEnabled ? configuration.isPressed ? 0.8 : 1 : 0.4)
            .animation(reduceMotion ? nil : .timingCurve(0.22, 1, 0.36, 1, duration: 0.2), value: isFocused)
        }
    }
}

/// From a circle around the icon to all of its content. A layout of its own so
/// that the buttons beside it slide along.
private struct Widening: Layout {
    private static let height: CGFloat = 66
    var amount: Double

    var animatableData: Double {
        get { amount }
        set { amount = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let full = subviews.first?.sizeThatFits(.unspecified).width ?? 0
        return CGSize(width: Self.height + (full - Self.height) * amount, height: Self.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        // Centers the icon in the circle.
        subviews.first?.place(at: CGPoint(x: bounds.minX - 4 * (1 - amount), y: bounds.midY), anchor: .leading, proposal: .unspecified)
    }
}
