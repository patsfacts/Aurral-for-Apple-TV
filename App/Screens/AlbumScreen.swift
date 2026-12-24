import AurralKit
import PlaybackKit
import SwiftUI

struct AlbumScreen: View {
    let album: Album

    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    @Environment(\.openPage) private var openPage
    @State private var tracks: [Track]?
    @State private var error: String?
    @State private var attempt = 0
    @FocusState private var playIsFocused: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 130) {
            details.frame(width: 540).focusSection()
            trackList.focusSection()
        }
        .padding(.top, 90)
        .background { ArtworkBackdrop(path: album.coverPath) }
        .task(id: attempt) { await load() }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 0) {
            Artwork(path: album.coverPath, size: .large)
                .frame(width: 540, height: 540)
                .shadow(color: .black.opacity(0.4), radius: 40, y: 24)
            Text(album.title).titleStyle(54).lineLimit(2).minimumScaleFactor(0.7).padding(.top, 36)
            Text(summary).font(.system(size: 29, weight: .medium)).foregroundStyle(.secondary).lineLimit(1).padding(.top, 6)
            HStack(spacing: 12) {
                Group {
                    Button("Play", systemImage: "play.fill") { play() }.focused($playIsFocused)
                    Button("Shuffle", systemImage: "shuffle") { play(shuffled: true) }
                }
                .disabled(tracks?.contains(where: \.isPlayable) != true)
                if let id = album.favoriteID { FavoriteButton(id: id, isListed: album.isFavorite) }
                if let id = album.artistID {
                    Button { openPage(.artist(Artist(id: id, name: album.artist))) } label: { RoundIcon(symbol: "music.microphone") }
                        .buttonBorderShape(.circle)
                        .accessibilityLabel("Go to \(album.artist)")
                }
            }
            .padding(.top, 28)
        }
    }

    @ViewBuilder private var trackList: some View {
        if let tracks {
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(tracks) { track in
                        if track.disc != tracks.first?.disc || hasDiscs, isFirstOnDisc(track, in: tracks) {
                            Text("Disc \(track.disc)").font(.system(size: 25, weight: .semibold)).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 28).padding(.top, 16)
                        }
                        Button { play(from: track) } label: { row(track) }
                            .buttonStyle(RowButtonStyle())
                            .disabled(!track.isPlayable)
                    }
                }
                .padding(.vertical, 20)
                .padding(.horizontal, 30)
            }
            .scrollClipDisabled()
        } else if let error {
            ContentUnavailableView {
                Label("Couldn’t load this album", systemImage: "wifi.exclamationmark")
            } description: {
                Text(error)
            } actions: {
                Button("Try again") { attempt += 1 }
            }
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func row(_ track: Track) -> some View {
        HStack(spacing: 30) {
            Group {
                if isCurrent(track) {
                    PlayingBars(isPlaying: player.isPlaying)
                } else {
                    Text(track.number > 0 ? "\(track.number)" : "–").opacity(0.6).monospacedDigit()
                }
            }
            .frame(width: 44)
            VStack(alignment: .leading, spacing: 0) {
                Text(track.title).lineLimit(1)
                if !track.artist.isEmpty, track.artist != album.artist {
                    Text(track.artist).font(.system(size: 22)).opacity(0.6).lineLimit(1)
                }
            }
            Spacer()
            if !track.isPlayable {
                Text("No file").font(.system(size: 25)).opacity(0.6)
            } else if let duration = track.duration { Text(duration.clock).font(.system(size: 25)).opacity(0.6).monospacedDigit() }
        }
        .font(.system(size: 29, weight: .medium))
        .frame(height: 80)
    }

    private var hasDiscs: Bool { Set((tracks ?? []).map(\.disc)).count > 1 }

    private func isFirstOnDisc(_ track: Track, in tracks: [Track]) -> Bool {
        tracks.first { $0.disc == track.disc }?.id == track.id
    }

    private func isCurrent(_ track: Track) -> Bool {
        player.state != .idle && track.streamPath != nil && player.current?.mediaKey == track.streamPath
    }

    private var summary: String {
        var parts = [album.artist, album.year].compactMap { $0 }.filter { !$0.isEmpty }
        if let tracks, !tracks.isEmpty {
            let minutes = Int((tracks.compactMap(\.duration).reduce(0, +) / 60).rounded())
            parts.append("\(tracks.count) \(tracks.count == 1 ? "song" : "songs")" + (minutes > 0 ? ", \(minutes) min" : ""))
        }
        return parts.joined(separator: " · ")
    }

    private func play(from track: Track? = nil, shuffled: Bool = false) {
        guard let tracks else { return }
        // Choosing the song that's already on opens it rather than restarting it.
        if let track, isCurrent(track) { return openPage(.player) }
        let start = track.flatMap { tracks.firstIndex(of: $0) } ?? 0
        model.play(tracks.map { $0.song(on: album) }, from: start, shuffled: shuffled)
        openPage(.player)
    }

    private func load() async {
        guard tracks == nil else { return }
        error = nil
        do {
            tracks = try await model.load { try await $0.tracks(albumID: album.id) }
            playIsFocused = true
        } catch is CancellationError {
        } catch {
            self.error = error.explanation
        }
    }
}
