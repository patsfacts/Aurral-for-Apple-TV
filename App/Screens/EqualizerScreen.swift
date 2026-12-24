import PlaybackKit
import SwiftUI

/// Ten bands, shaped with the remote while the music plays. Nothing sits above
/// or below them, so up and down never move away.
struct EqualizerScreen: View {
    @Environment(Player.self) private var player
    @FocusState private var band: Int?

    private var equalizer: Equalizer { player.settings.equalizer }

    var body: some View {
        HStack(spacing: 60) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Equalizer").titleStyle(57).padding(.bottom, 14)
                row(player.settings.isEqualizerOn ? "On" : "Off", icon: "power") { player.settings.isEqualizerOn.toggle() }
                    .padding(.bottom, 14)
                ForEach(Equalizer.presets) { preset in
                    row(preset.name, icon: preset.equalizer == equalizer ? "checkmark" : nil) {
                        player.settings.equalizer = preset.equalizer
                        player.settings.isEqualizerOn = true
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(width: 400)
            .focusSection()
            VStack(alignment: .leading, spacing: 24) {
                bands
                Text(hint).font(.system(size: 25)).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { ArtworkBackdrop(path: player.current?.artworkPath) }
        .defaultFocus($band, 4)
    }

    private var hint: String {
        if player.engineKind != .custom { return "Needs the custom player. Choose it in Settings." }
        return band != nil ? "Up and down to change a band. Select to reset it." : "Boosts turn everything else down instead, so nothing distorts."
    }

    private func row(_ title: String, icon: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer()
                if let icon { Image(systemName: icon) }
            }
            .font(.system(size: 29, weight: .medium))
            .frame(height: 66)
        }
        .buttonStyle(RowButtonStyle())
    }

    private var bands: some View {
        HStack(spacing: 0) {
            ForEach(Equalizer.frequencies.indices, id: \.self) { index in
                BandColumn(frequency: Equalizer.frequencies[index], gain: equalizer[index], isChosen: index == band)
                    .frame(maxWidth: .infinity)
                    .contentShape(.rect)
                    .focusable()
                    .focused($band, equals: index)
                    .onMoveCommand { direction in
                        if direction == .up { set(index, to: equalizer[index] + 1) }
                        if direction == .down { set(index, to: equalizer[index] - 1) }
                    }
                    .onTapGesture { set(index, to: 0) }
                    .accessibilityElement()
                    .accessibilityLabel("\(Equalizer.frequencies[index].bandLabel) hertz")
                    .accessibilityValue("\(Int(equalizer[index])) decibels")
            }
        }
        .padding(.vertical, 40)
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .opacity(player.settings.isEqualizerOn ? 1 : 0.5)
        .glassEffect(.regular, in: .rect(cornerRadius: 48))
        .focusSection()
    }

    private func set(_ band: Int, to gain: Double) {
        player.settings.equalizer[band] = gain
        if !player.settings.isEqualizerOn { player.settings.isEqualizerOn = true }
    }
}

private struct BandColumn: View {
    let frequency: Double
    let gain: Double
    let isChosen: Bool

    var body: some View {
        VStack(spacing: 18) {
            Text(gain == 0 ? "0" : gain.formatted(.number.sign(strategy: .always()).precision(.fractionLength(0))))
                .font(.system(size: 28, weight: .semibold)).monospacedDigit().foregroundStyle(isChosen ? .white : .white.opacity(0.7))
            GeometryReader { area in
                let middle = area.size.height / 2, length = middle * abs(gain) / Equalizer.range.upperBound
                ZStack(alignment: .top) {
                    Capsule().fill(.white.opacity(isChosen ? 0.22 : 0.12)).frame(width: 16)
                    Capsule().fill(isChosen ? Color.brand : .white.opacity(0.8)).frame(width: 16, height: length)
                        .offset(y: gain > 0 ? middle - length : middle)
                    Circle().fill(.white).frame(width: isChosen ? 44 : 30, height: isChosen ? 44 : 30)
                        .shadow(color: .black.opacity(0.4), radius: 8, y: 4)
                        .offset(y: middle - middle * gain / Equalizer.range.upperBound - (isChosen ? 22 : 15))
                }
                .frame(maxWidth: .infinity)
            }
            Text(frequency.bandLabel).font(.system(size: 26, weight: isChosen ? .bold : .medium)).foregroundStyle(isChosen ? .white : .white.opacity(0.7))
        }
        .animation(.spring(duration: 0.2), value: gain)
        .animation(.easeOut(duration: 0.12), value: isChosen)
    }
}

private extension Double {
    /// Such as 250 or 4k.
    var bandLabel: String { self >= 1000 ? "\(Int(self / 1000))k" : "\(Int(self))" }
}
