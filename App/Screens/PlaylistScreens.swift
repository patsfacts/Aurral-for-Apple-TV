import AurralKit
import SwiftUI

/// Your playlists, then Flows below them.
struct PlaylistsScreen: View {
    private enum Sort: String, CaseIterable, Identifiable {
        case edited = "Last edited", name = "Name"
        var id: Self { self }
    }

    @Environment(AppModel.self) private var model
    @Environment(\.openPage) private var openPage
    @AppStorage("playlistSort") private var sort = Sort.edited
    @State private var playlists: [Playlist]?
    @State private var error: String?
    @State private var attempt = 0
    @State private var opened: Playlist.ID?
    @FocusState private var focused: Playlist.ID?

    private var own: [Playlist] { sorted(playlists?.filter { !$0.isFlow }) }
    private var flows: [Playlist] { sorted(playlists?.filter(\.isFlow)) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 60) {
                HStack {
                    Text("Playlists").titleStyle(57)
                    Spacer()
                    Menu("Sort: \(sort.rawValue)", systemImage: "chevron.down") {
                        Picker("Sort", selection: $sort) { ForEach(Sort.allCases) { Text($0.rawValue).tag($0) } }
                    }
                }
                .padding(.bottom, -6)
                .focusSection()
                if let playlists {
                    if playlists.isEmpty {
                        ContentUnavailableView("No playlists yet", systemImage: "music.note.list", description: Text("Make one in Aurral on your phone or computer, and it will show up here."))
                            .frame(maxWidth: .infinity, minHeight: 600)
                    }
                    if !own.isEmpty { grid(own) }
                    if !flows.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Flows").titleStyle(38)
                            Text("Playlists that refresh by themselves").font(.system(size: 25)).foregroundStyle(.secondary)
                        }
                        .padding(.bottom, -16)
                        grid(flows)
                    }
                } else if let error {
                    LoadFailure(title: "Couldn’t load your playlists", message: error) { attempt += 1 }.frame(maxWidth: .infinity, minHeight: 600)
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 600)
                }
            }
            .padding(.top, 60)
            .padding(.bottom, 60)
        }
        .scrollClipDisabled()
        .background { Color.black.ignoresSafeArea() }
        .defaultFocus($focused, opened ?? (own.first ?? flows.first)?.id, priority: .userInitiated)
        .task(id: attempt) { await load() }
    }

    private func grid(_ playlists: [Playlist]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(320), spacing: 40, alignment: .top), count: 5), spacing: 60) {
            ForEach(playlists) { playlist in
                Button {
                    opened = playlist.id
                    openPage(.playlist(playlist))
                } label: {
                    Card(playlist)
                }
                .buttonStyle(.borderless)
                .focused($focused, equals: playlist.id)
            }
        }
        .focusSection()
    }

    private func sorted(_ playlists: [Playlist]?) -> [Playlist] {
        (playlists ?? []).sorted {
            sort == .name ? $0.name.localizedStandardCompare($1.name) == .orderedAscending : ($0.updated ?? .distantPast) > ($1.updated ?? .distantPast)
        }
    }

    /// Runs again on each visit: the list is short, and playlists change often.
    private func load() async {
        error = nil
        let isFirst = playlists == nil
        do {
            playlists = try await model.load { try await $0.playlists() }
            if isFirst { focused = (own.first ?? flows.first)?.id }
        } catch is CancellationError {
        } catch {
            if playlists == nil { self.error = error.explanation }
        }
    }
}

struct PlaylistScreen: View {
    let playlist: Playlist

    @Environment(AppModel.self) private var model
    @Environment(\.openPage) private var openPage
    @State private var songs: [Song]?
    @State private var error: String?
    @State private var attempt = 0
    @FocusState private var playIsFocused: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 130) {
            VStack(alignment: .leading, spacing: 0) {
                Artwork(path: playlist.artworkPath, size: .large).frame(width: 540, height: 540).shadow(color: .black.opacity(0.4), radius: 40, y: 24)
                Text(playlist.name).titleStyle(54).lineLimit(2).minimumScaleFactor(0.7).padding(.top, 36)
                Text(summary).font(.system(size: 29, weight: .medium)).foregroundStyle(.secondary).lineLimit(1).padding(.top, 6)
                HStack(spacing: 20) {
                    Button("Play", systemImage: "play.fill") { play() }
                    Button("Shuffle", systemImage: "shuffle") { play(shuffled: true) }
                }
                .focused($playIsFocused)
                .disabled(songs?.contains(where: \.isPlayable) != true)
                .padding(.top, 28)
            }
            .frame(width: 540)
            .focusSection()
            list.focusSection()
        }
        .padding(.top, 90)
        .background { ArtworkBackdrop(path: playlist.artworkPath) }
        .task(id: attempt) { await load() }
    }

    @ViewBuilder private var list: some View {
        if let songs, !songs.isEmpty {
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(Array(songs.enumerated()), id: \.element.id) { index, song in
                        SongButton(song: song) { model.play(songs, from: index) }
                    }
                }
                .padding(.vertical, 20)
                .padding(.horizontal, 30)
            }
            .scrollClipDisabled()
        } else if songs != nil {
            ContentUnavailableView("No songs yet", systemImage: "music.note.list")
        } else if let error {
            LoadFailure(title: "Couldn’t load this playlist", message: error) { attempt += 1 }
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var summary: String {
        guard let songs, !songs.isEmpty else { return playlist.isFlow ? "Flow" : "Playlist" }
        return "\(songs.count.songs), \(songs.length)"
    }

    private func play(shuffled: Bool = false) {
        guard let songs else { return }
        model.play(songs, shuffled: shuffled)
        openPage(.player)
    }

    private func load() async {
        guard songs == nil else { return }
        error = nil
        do {
            songs = try await model.load { try await $0.songs(in: playlist) }
            playIsFocused = true
        } catch is CancellationError {
        } catch {
            self.error = error.explanation
        }
    }
}
