import PlaybackKit
import SwiftUI

/// What's playing, gliding slowly over black. For leaving on, when moving
/// pictures would be too much.
struct DriftingSong: View {
    let item: PlaybackItem?
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @State private var drift = Drift()
    @State private var size = CGSize.zero
    /// With Reduce Motion it fades out and in somewhere else instead.
    @State private var place: CGPoint?
    @State private var isShown = true

    var body: some View {
        TimelineView(.animation(paused: reducesMotion)) { time in
            let at = reducesMotion ? place ?? CGPoint(x: 190, y: 170) : drift.advance(to: time.date, size: size)
            ZStack(alignment: .topLeading) {
                if let item {
                    SongBlock(item: item)
                        .onGeometryChange(for: CGSize.self, of: \.size) { size = $0 }
                        .id(item.id)
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.8), value: item?.id)
            .opacity(isShown ? 1 : 0)
            // One picture that moves by fractions of a pixel, or the words shimmer.
            .compositingGroup()
            .transformEffect(CGAffineTransform(translationX: at.x, y: at.y))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background(.black)
        .accessibilityHidden(true)
        .task(id: reducesMotion) {
            guard reducesMotion else { return isShown = true }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                withAnimation(.easeInOut(duration: 1)) { isShown = false }
                try? await Task.sleep(for: .seconds(1))
                place = drift.jump(size: size)
                withAnimation(.easeInOut(duration: 1)) { isShown = true }
            }
        }
        // The next song's title may be longer.
        .onChange(of: size) { if reducesMotion { place = drift.jump(size: size) } }
    }
}

private struct SongBlock: View {
    let item: PlaybackItem

    var body: some View {
        HStack(spacing: 44) {
            Artwork(path: item.artworkPath, size: .large).frame(width: 300, height: 300).opacity(0.85)
            VStack(alignment: .leading, spacing: 0) {
                Text(item.title).titleStyle(60).lineLimit(2).fixedSize(horizontal: false, vertical: true).foregroundStyle(.white.opacity(0.8))
                Text(item.artist).font(.system(size: 34, weight: .medium)).lineLimit(1).foregroundStyle(.white.opacity(0.7)).padding(.top, 12)
                if !item.album.isEmpty { Text(item.album).font(.system(size: 28, weight: .medium)).lineLimit(1).foregroundStyle(.white.opacity(0.56)).padding(.top, 2) }
            }
            .frame(maxWidth: 640, alignment: .leading)
        }
        .fixedSize()
    }
}
