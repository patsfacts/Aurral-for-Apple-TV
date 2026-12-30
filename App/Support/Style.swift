import CoreText
import SwiftUI

/// Archivo, for titles only. Everything else uses the system font.
enum Typeface {
    static func register() {
        guard let url = Bundle.main.url(forResource: "archivo-latin-wght-normal", withExtension: "woff2") else { return }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }
}

extension View {
    func titleStyle(_ size: CGFloat) -> some View {
        font(.custom("ArchivoRoman-ExtraBold", fixedSize: size)).tracking(-0.03 * size)
    }
}

extension Color {
    /// For what's playing, and small accents only.
    static let brand = Color(red: 0x84 / 255, green: 0xCC / 255, blue: 0x16 / 255)
    /// Dark enough to read on a focused button.
    static let brandOnLight = Color(red: 0x3F / 255, green: 0x62 / 255, blue: 0x12 / 255)
}

extension Double {
    /// Seconds as 3:07 or 1:02:03.
    var clock: String {
        let total = Int(rounded(.down))
        let minutes = total / 60 % 60, seconds = String(format: "%02d", total % 60)
        return total >= 3600 ? "\(total / 3600):\(String(format: "%02d", minutes)):\(seconds)" : "\(minutes):\(seconds)"
    }
}

/// A full-width row that turns white when focused, as tvOS lists do.
struct RowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Row(configuration: configuration)
    }

    private struct Row: View {
        let configuration: Configuration
        @Environment(\.isFocused) private var isFocused
        @Environment(\.isEnabled) private var isEnabled
        @State private var isPressed = false

        var body: some View {
            configuration.label
                .foregroundStyle(isFocused ? .black : .white)
                .opacity(isEnabled ? 1 : 0.4)
                .padding(.horizontal, 28)
                .background(isFocused ? AnyShapeStyle(Color(white: 0.95)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 16))
                // Otherwise the text casts a shadow of its own.
                .compositingGroup()
                .scaleEffect(isPressed ? 0.98 : isFocused ? 1.02 : 1)
                .shadow(color: .black.opacity(isFocused ? 0.35 : 0), radius: 20, y: 12)
                .animation(.easeOut(duration: 0.15), value: isFocused)
                // Holding opens a menu, and after that tvOS never says it was let go.
                .task(id: configuration.isPressed) {
                    isPressed = configuration.isPressed
                    try? await Task.sleep(for: .milliseconds(600))
                    if !Task.isCancelled { isPressed = false }
                }
        }
    }
}
