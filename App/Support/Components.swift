import AurralKit
import PlaybackKit
import SwiftUI

struct Artwork: View {
    let path: String?
    let size: ImageStore.Size
    @Environment(ImageStore.self) private var images
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            if let image = image ?? path.flatMap({ images.cached($0, size: size) }) {
                Image(decorative: image, scale: 1).resizable().scaledToFill()
            } else {
                Color(white: 0.14)
                Image(systemName: "music.note").font(.system(size: 60)).foregroundStyle(.white.opacity(0.25))
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(.rect(cornerRadius: 14))
        .task(id: path) {
            image = nil
            if let path { image = await images.image(path, size: size) }
        }
    }
}

/// The album's own colours, blurred until no shapes are left.
struct ArtworkBackdrop: View {
    let path: String?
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
                        .overlay(.black.opacity(0.62))
                        .transition(.opacity)
                }
            }
            .clipped()
            .ignoresSafeArea()
            .animation(.easeInOut(duration: 0.8), value: image)
            .task(id: path) {
                if let path { image = await images.image(path, size: .tiny) } else { image = nil }
            }
    }
}

struct PlayingBars: View {
    let isPlaying: Bool

    var body: some View {
        Image(systemName: "chart.bar.fill")
            .symbolEffect(.variableColor.iterative, options: .repeating, isActive: isPlaying)
            .foregroundStyle(Color.brand)
            .accessibilityLabel(isPlaying ? "Playing" : "Paused")
    }
}

/// What's playing, always top right. Never takes focus: Now Playing in the
/// sidebar is the way in.
struct PlayingStatus: View {
    @Environment(Player.self) private var player

    var body: some View {
        if let item = player.current, player.state != .idle {
            HStack(spacing: 16) {
                Artwork(path: item.artworkPath, size: .grid).frame(width: 42).clipShape(.circle)
                Text(item.title).font(.system(size: 25, weight: .semibold)).lineLimit(1).frame(maxWidth: 380, alignment: .leading).fixedSize()
                PlayingBars(isPlaying: player.isPlaying).font(.system(size: 24))
            }
            .padding(.leading, 8)
            .padding(.trailing, 24)
            .frame(height: 58)
            .glassEffect(.regular, in: .capsule)
            .accessibilityElement(children: .combine)
        }
    }
}
