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
        CollectionPage(title: playlist.name, summary: summary, artworkPath: playlist.artworkPath) {
            Group {
                Button("Play", systemImage: "play.fill") { play() }
                Button("Shuffle", systemImage: "shuffle") { play(shuffled: true) }
            }
            .focused($playIsFocused)
            .disabled(songs?.contains(where: \.isPlayable) != true)
        } list: {
            if let songs, !songs.isEmpty {
                SongList {
                    ForEach(Array(songs.enumerated()), id: \.element.id) { index, song in
                        SongButton(song: song) { model.play(songs, from: index) }
                    }
                }
            } else if songs != nil {
                ContentUnavailableView("No tracks yet", systemImage: "music.note.list")
            } else if let error {
                LoadFailure(title: "Couldn’t load this playlist", message: error) { attempt += 1 }
            } else {
                ProgressView()
            }
        }
        .task(id: attempt) { await load() }
    }

    private var summary: String {
        guard let songs, !songs.isEmpty else { return playlist.isFlow ? "Flow" : "Playlist" }
        return songs.summary
    }

    private func play(shuffled: Bool = false) {
        guard let songs else { return }
        model.play(songs, shuffled: shuffled)
        openPage(.player)
    }

    /// Keeps up while songs are still downloading, for as long as the page shows.
    private func load() async {
        error = nil
        while songs?.allSatisfy(\.isPlayable) != true {
            do {
                let found = try await model.load { try await $0.songs(in: playlist) }
                let couldPlay = songs?.contains(where: \.isPlayable) == true
                if found != songs { songs = found }
                if !couldPlay { playIsFocused = true }
                if found.allSatisfy(\.isPlayable) { return }
                try await Task.sleep(for: .seconds(10))
            } catch is CancellationError {
                return
            } catch {
                if songs == nil { self.error = error.explanation }
                return
            }
        }
    }
}

/// Chooses where a track from the library goes.
struct AddToPlaylistScreen: View {
    let songs: [Song]

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var playlists: [Playlist]?
    @State private var error: String?
    @State private var failure: String?
    @State private var attempt = 0
    /// The one it went into, shown for a moment before going back.
    @State private var chosen: String?
    @State private var isNaming = false
    @State private var name = ""

    var body: some View {
        HStack(alignment: .top, spacing: 110) {
            VStack(alignment: .leading, spacing: 6) {
                Artwork(path: songs.first?.artworkPath, size: .large).frame(width: 540).shadow(color: .black.opacity(0.4), radius: 40, y: 24)
                Text("Add to playlist").titleStyle(54).padding(.top, 34)
                Text(songs.count == 1 ? songs[0].title : songs.count.tracks).font(.system(size: 29, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(width: 540, alignment: .leading)
            Group {
                if let playlists {
                    ScrollView {
                        VStack(spacing: 6) {
                            row("New playlist", detail: nil, id: "new") { isNaming = true }
                            ForEach(playlists) { playlist in
                                row(playlist.name, detail: playlist.songCount.tracks, id: playlist.id) { save(to: playlist.id) { try await $0.add(songs, to: playlist) } }
                            }
                        }
                        .padding(.vertical, 20).padding(.horizontal, 30)
                    }
                    .scrollClipDisabled()
                } else if let error {
                    LoadFailure(title: "Couldn’t load your playlists", message: error) { attempt += 1 }
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.top, 90)
        .background { ArtworkBackdrop(path: songs.first?.artworkPath) }
        .failureAlert("Couldn’t add that", $failure)
        .alert("New playlist", isPresented: $isNaming) {
            TextField("Name", text: $name)
            Button("Create") {
                let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty { save(to: "new") { try await $0.createPlaylist(named: name, with: songs) } }
            }
            Button("Cancel", role: .cancel) {}
        }
        .task(id: attempt) { await load() }
    }

    private func row(_ title: String, detail: String?, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 20) {
                if id == "new" { Image(systemName: "plus") }
                Text(title).lineLimit(1)
                Spacer()
                if chosen == id { Label("Added", systemImage: "checkmark") } else if let detail { Text(detail).font(.system(size: 25)).opacity(0.6) }
            }
            .font(.system(size: 31, weight: .medium)).frame(height: 88)
        }
        .buttonStyle(RowButtonStyle())
    }

    private func load() async {
        error = nil
        do {
            playlists = try await model.load { try await $0.playlists() }.filter { !$0.isFlow && !$0.isSynced }
        } catch is CancellationError {
        } catch {
            self.error = error.explanation
        }
    }

    private func save(to id: String, _ action: @escaping (AurralClient) async throws -> Void) {
        guard chosen == nil else { return }
        chosen = id
        Task {
            do {
                try await model.load(action)
                try? await Task.sleep(for: .seconds(1))
                dismiss()
            } catch {
                chosen = nil
                failure = error.explanation
            }
        }
    }
}
