import AurralKit
import PlaybackKit
import SwiftUI

struct Artwork: View {
    let path: String?
    let size: ImageStore.Size
    var cornerRadius: CGFloat = 14
    /// Shown while there's no image. Nil shows nothing at all.
    var placeholder: String? = "music.note"
    @Environment(ImageStore.self) private var images
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            if let image = image ?? path.flatMap({ images.cached($0, size: size) }) {
                Image(decorative: image, scale: 1).resizable().scaledToFill()
            } else if let placeholder {
                Color(white: 0.14)
                GeometryReader { Image(systemName: placeholder).font(.system(size: $0.size.width * 0.3)).foregroundStyle(.white.opacity(0.25)).frame(maxWidth: .infinity, maxHeight: .infinity) }
            } else {
                Color.clear
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(.rect(cornerRadius: cornerRadius))
        .task(id: path) {
            image = nil
            guard let path else { return }
            let loaded = await images.image(path, size: size)
            // A slow cover mustn't replace the one that's wanted now.
            if !Task.isCancelled { image = loaded }
        }
    }
}

/// The album's own colours, blurred until no shapes are left.
struct ArtworkBackdrop: View {
    let path: String?
    var shade = 0.62
    @Environment(ImageStore.self) private var images
    @State private var image: CGImage?

    var body: some View {
        Color.black
            .overlay {
                if let image = image ?? path.flatMap({ images.cached($0, size: .tiny) }) {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .scaledToFill()
                        .blur(radius: 140, opaque: true)
                        .overlay(.black.opacity(shade))
                        .transition(.opacity)
                }
            }
            .clipped()
            .ignoresSafeArea()
            .animation(.easeInOut(duration: 0.8), value: image)
            .task(id: path) {
                var loaded: CGImage?
                if let path { loaded = await images.image(path, size: .tiny) }
                if !Task.isCancelled { image = loaded }
            }
    }
}

struct PlayingBars: View {
    let isPlaying: Bool
    @Environment(\.isFocused) private var isFocused

    var body: some View {
        Image(systemName: "chart.bar.fill")
            .symbolEffect(.variableColor.iterative, options: .repeating, isActive: isPlaying)
            .foregroundStyle(isFocused ? Color.brandOnLight : .brand)
            .accessibilityLabel(isPlaying ? "Playing" : "Paused")
    }
}

/// What's playing, always top right, and the way to the player. With nothing
/// playing here, it's what could be picked up from elsewhere.
struct PlayingButton: View {
    /// Called as it opens a page.
    var opened: () -> Void = {}
    @Environment(AppModel.self) private var model
    @Environment(\.openPage) private var openPage

    var body: some View {
        let player = model.deck
        if let item = player.current, !player.isIdle {
            Button { opened(); openPage(.player) } label: {
                HStack(spacing: 16) {
                    Artwork(path: item.artworkPath, size: .grid).frame(width: 42).clipShape(.circle)
                    words(item.title)
                    if let remote = model.connect.remote { Text("on \(remote.device.shortName)").font(.system(size: 22, weight: .medium)).opacity(0.65).lineLimit(1) }
                    PlayingBars(isPlaying: player.isPlaying).font(.system(size: 24))
                }
                .padding(.leading, 8)
                .padding(.trailing, 24)
            }
            .buttonStyle(PlayingButtonStyle())
            .accessibilityLabel("Now Playing, \(item.title)")
        } else if let offer = model.connect.offer {
            Button { opened(); openPage(.devices) } label: {
                HStack(spacing: 14) {
                    switch offer {
                    case .live(let remote):
                        Image(systemName: remote.device.symbol).font(.system(size: 24))
                        words(remote.isPlaying ? "Playing on \(remote.device.shortName)" : "Paused on \(remote.device.shortName)")
                        PlayingBars(isPlaying: remote.isPlaying).font(.system(size: 24))
                    case .saved:
                        Image(systemName: "play.fill").font(.system(size: 22))
                        words(model.connect.savedTitle)
                    }
                }
                .padding(.horizontal, 24)
            }
            .buttonStyle(PlayingButtonStyle())
        }
    }

    private func words(_ text: String) -> some View {
        Text(text).font(.system(size: 25, weight: .semibold)).lineLimit(1).frame(maxWidth: 380, alignment: .leading).fixedSize()
    }
}

private struct PlayingButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Label(configuration: configuration) }

    /// Looks the same while it can't be reached, since the song still plays.
    private struct Label: View {
        let configuration: Configuration
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .foregroundStyle(isFocused ? .black : .white)
                .frame(height: 58)
                .background(.white.opacity(isFocused ? 1 : 0), in: .capsule)
                .glassEffect(.regular, in: .capsule)
                .scaleEffect(isFocused ? 1.06 : 1)
                .opacity(configuration.isPressed ? 0.8 : 1)
                .animation(.smooth(duration: 0.18), value: isFocused)
        }
    }
}
