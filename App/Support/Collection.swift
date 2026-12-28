import AurralKit
import SwiftUI

/// An album or playlist: cover, title and buttons on the left, songs on the right.
struct CollectionPage<Buttons: View, List: View>: View {
    let title: String
    let summary: String
    /// Where it stands, such as "4 tracks left".
    var note: String?
    let artworkPath: String?
    @ViewBuilder let buttons: Buttons
    @ViewBuilder let list: List

    var body: some View {
        HStack(alignment: .top, spacing: 130) {
            VStack(alignment: .leading, spacing: 0) {
                Artwork(path: artworkPath, size: .large).frame(width: 540, height: 540).shadow(color: .black.opacity(0.4), radius: 40, y: 24)
                Text(title).titleStyle(54).lineLimit(2).minimumScaleFactor(0.7).padding(.top, 36)
                Text(summary).font(.system(size: 29, weight: .medium)).foregroundStyle(.secondary).lineLimit(1).padding(.top, 6)
                if let note {
                    Text(note).font(.system(size: 25, weight: .medium)).foregroundStyle(.white.opacity(0.85)).lineLimit(2).fixedSize(horizontal: false, vertical: true).padding(.top, 10)
                }
                HStack(spacing: 14) { buttons }.fixedSize().padding(.top, note == nil ? 28 : 20)
            }
            // The buttons can be wider than the cover.
            .frame(width: 540, alignment: .leading)
            .focusSection()
            list.frame(maxWidth: .infinity, maxHeight: .infinity).focusSection()
        }
        .padding(.top, 90)
        .background { ArtworkBackdrop(path: artworkPath) }
    }
}

/// The songs beside a cover.
struct SongList<Rows: View>: View {
    @ViewBuilder let rows: Rows

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 4) { rows }.padding(.vertical, 20).padding(.horizontal, 30)
        }
        .scrollClipDisabled()
    }
}

/// An artist's name over their picture.
struct ArtistHeader<Buttons: View>: View {
    let name: String
    let summary: String
    let imagePath: String?
    @ViewBuilder let buttons: Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(name).titleStyle(120).lineLimit(1).minimumScaleFactor(0.5).frame(maxWidth: 1200, alignment: .leading)
            if summary != " " { Text(summary).font(.system(size: 30, weight: .medium)).foregroundStyle(.white.opacity(0.8)) }
            HStack(spacing: 20) { buttons }.padding(.top, 36)
        }
        .padding(.top, 100)
        .frame(maxWidth: .infinity, alignment: .leading)
        .focusSection()
        .background(alignment: .topTrailing) {
            Artwork(path: imagePath, size: .large, cornerRadius: 0, placeholder: nil)
                .frame(width: 1080, height: 1080)
                .mask {
                    LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .center)
                        .mask(LinearGradient(stops: [.init(color: .black, location: 0.2), .init(color: .clear, location: 0.6)], startPoint: .top, endPoint: .bottom))
                }
                .opacity(0.75)
                .offset(x: 80, y: -120)
                .allowsHitTesting(false)
        }
    }
}

/// Up to six songs, down each column and then across.
struct TopSongs: View {
    var title = "Popular"
    let songs: [Song]
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(title).titleStyle(38)
            HStack(alignment: .top, spacing: 60) {
                ForEach([0, 3], id: \.self) { column in
                    VStack(spacing: 4) {
                        ForEach(Array(songs.enumerated().dropFirst(column).prefix(3)), id: \.element.id) { index, song in
                            SongButton(song: song, subtitle: song.album) { model.play(songs, from: index) }
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, -28)
        }
        .focusSection()
    }
}

/// Five covers across.
struct AlbumGrid<Item: Identifiable>: View {
    let title: String
    let items: [Item]
    let page: (Item) -> Page
    /// Where the rest are.
    var showAll: Page?
    let card: (Item) -> Card
    @Environment(\.openPage) private var openPage

    var body: some View {
        HStack {
            Text(title).titleStyle(38)
            Spacer()
            if let showAll { Button("Show all") { openPage(showAll) } }
        }
        .padding(.bottom, showAll == nil ? -26 : -30)
        .focusSection()
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(320), spacing: 40, alignment: .top), count: 5), spacing: 60) {
            ForEach(items) { item in
                Button { openPage(page(item)) } label: { card(item) }.buttonStyle(.borderless).holdMenu(for: page(item), showsArtist: false)
            }
        }
        .focusSection()
    }
}

extension View {
    /// Says what went wrong with something the listener asked for.
    func failureAlert(_ title: String, _ message: Binding<String?>) -> some View {
        alert(title, isPresented: Binding { message.wrappedValue != nil } set: { if !$0 { message.wrappedValue = nil } }) {
            Button("OK") {}
        } message: {
            Text(message.wrappedValue ?? "")
        }
    }
}

/// Plays what's owned, and otherwise a preview of it. As the desktop app, the
/// button says which.
struct PlayOrPreview: View {
    let songs: [Song]?
    let focus: FocusState<Bool>.Binding
    let play: (_ shuffled: Bool) -> Void

    private var previewOnly: Bool { songs?.contains { $0.isPlayable && !$0.isPreview } == false }

    var body: some View {
        Button(previewOnly ? "Preview" : "Play", systemImage: previewOnly ? "waveform" : "play.fill") { play(false) }
            .focused(focus)
            .disabled(songs?.contains(where: \.isPlayable) != true)
    }
}
