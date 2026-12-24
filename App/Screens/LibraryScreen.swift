import AurralKit
import SwiftUI

/// Where the app opens: the last album played, then the library's lists.
struct LibraryScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openPage) private var openPage
    @State private var home: LibraryHome?
    /// Drawn once each time the app opens, so Back returns to the same albums.
    @State private var explore: [Album] = []
    @State private var hero: Album?
    @State private var error: String?
    @State private var attempt = 0
    @State private var loadedAt: (date: Date, plays: Int)?
    @FocusState private var heroIsFocused: Bool

    var body: some View {
        ScrollView {
            if let home {
                VStack(alignment: .leading, spacing: 60) {
                    if let hero { banner(hero, isPlayedBefore: home.played.contains(hero)) }
                    shelf("Recently played", home.played.filter { $0.id != hero?.id })
                    shelf("Recently added", home.newest)
                    shelf("Explore", explore)
                    shelf("Most played", home.mostPlayed)
                    shelf("Recently released", home.released)
                }
                .padding(.bottom, 60)
            } else {
                Group {
                    if let error {
                        LoadFailure(title: "Couldn’t load your library", message: error) { attempt += 1 }
                    } else {
                        ProgressView()
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 800)
            }
        }
        .scrollClipDisabled()
        .background { Color.black.ignoresSafeArea() }
        .defaultFocus($heroIsFocused, true)
        .task(id: attempt) { await load() }
    }

    private func banner(_ album: Album, isPlayedBefore: Bool) -> some View {
        HStack(alignment: .center, spacing: 50) {
            Artwork(path: album.coverPath, size: .grid).frame(width: 280).shadow(color: .black.opacity(0.4), radius: 30, y: 16)
            VStack(alignment: .leading, spacing: 0) {
                Text(isPlayedBefore ? "Jump back in" : "New in your library").font(.system(size: 25, weight: .medium)).foregroundStyle(.white.opacity(0.75))
                Text(album.title).titleStyle(76).lineLimit(1).minimumScaleFactor(0.6)
                Text([album.artist, album.year].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 30, weight: .medium)).foregroundStyle(.white.opacity(0.8)).lineLimit(1)
                HStack(spacing: 20) {
                    PlayButtons { try await model.play(album, shuffled: $0) }
                    Button("Open album") { openPage(.album(album)) }
                }
                .focused($heroIsFocused)
                .padding(.top, 28)
            }
        }
        .padding(.top, 26)
        .frame(maxWidth: .infinity, alignment: .leading)
        .focusSection()
        .background(alignment: .top) {
            ArtworkBackdrop(path: album.coverPath, shade: 0.35)
                .frame(width: 1920, height: 560)
                .mask { LinearGradient(stops: [.init(color: .black, location: 0.45), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom) }
                .offset(y: -120)
        }
    }

    @ViewBuilder private func shelf(_ title: String, _ albums: [Album]) -> some View {
        if !albums.isEmpty {
            Shelf(title: title, items: albums, page: Page.album) { Card($0) }
        }
    }

    private func load() async {
        // Runs each time this page comes back, but only plays change it quickly.
        if let loadedAt, loadedAt.plays == model.plays.sent, loadedAt.date.timeIntervalSinceNow > -600 { return }
        error = nil
        do {
            let plays = model.plays.sent
            let new = try await model.load { try await $0.home() }
            if explore.isEmpty { explore = new.random }
            let playing = model.player.current?.albumID
            hero = new.played.first { $0.id != playing } ?? hero ?? new.newest.first
            home = new
            loadedAt = (.now, plays)
        } catch is CancellationError {
        } catch {
            if home == nil { self.error = error.explanation }
        }
    }
}
