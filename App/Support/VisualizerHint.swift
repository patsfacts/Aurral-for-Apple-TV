import SwiftUI

/// Which picture is on, and that there are more.
struct VisualizerHint: View {
    let scene: VisualizerView.Scene
    let saysHow: Bool

    var body: some View {
        HStack(spacing: 34) {
            chevron("chevron.left")
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 40) {
                    Text(scene.name).font(.system(size: 29, weight: .semibold))
                    Spacer(minLength: 0)
                    HStack(spacing: 8) {
                        ForEach(VisualizerView.Scene.order, id: \.self) { Circle().fill(.white.opacity($0 == scene ? 1 : 0.4)).frame(width: 11, height: 11) }
                    }
                }
                if saysHow { Text("Press left or right for more").font(.system(size: 25, weight: .medium)).foregroundStyle(.white.opacity(0.75)) }
            }
            .frame(width: 330)
            chevron("chevron.right")
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 36)
        .frame(height: saysHow ? 114 : 80)
        .background(Color(red: 38 / 255, green: 38 / 255, blue: 44 / 255).opacity(0.92), in: .capsule)
        .accessibilityHidden(true)
    }

    private func chevron(_ symbol: String) -> some View { Image(systemName: symbol).font(.system(size: 28, weight: .semibold)) }
}
