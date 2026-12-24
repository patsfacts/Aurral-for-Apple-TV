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
    @Environment(AppModel.self) private var model

    var body: some View {
        let player = model.deck
        if let item = player.current, !player.isIdle {
            HStack(spacing: 16) {
                Artwork(path: item.artworkPath, size: .grid).frame(width: 42).clipShape(.circle)
                Text(item.title).font(.system(size: 25, weight: .semibold)).lineLimit(1).frame(maxWidth: 380, alignment: .leading).fixedSize()
                if model.connect.remote != nil { Text("on \(model.connect.remote?.device.shortName ?? "")").font(.system(size: 22, weight: .medium)).foregroundStyle(.secondary).lineLimit(1) }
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
