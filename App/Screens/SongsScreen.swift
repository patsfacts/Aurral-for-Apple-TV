import AurralKit
import SwiftUI

/// Every song in the library. Picking one plays on from there, in this order.
struct SongsScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openPage) private var openPage
    @Environment(\.tabRow) private var tabRow
    @AppStorage("songSort") private var sort = LibrarySort.name
    @AppStorage("songSortReversed") private var isReversed = false
    @State private var list = PagedList<Song>()
    @State private var jump = LetterJump()
    @State private var reload = 0
    @State private var opened: Song.ID?
    @FocusState private var focused: Song.ID?
    @FocusState private var isOnLetters: Bool

    private var query: SongQuery { SongQuery(sort: sort, isReversed: isReversed) }

    var body: some View {
        PageFrame(title: "Tracks") {
            PillButton("Shuffle", systemImage: "shuffle") {
                Task {
                    try? await model.play(query, shuffled: true)
                    openPage(.player)
                }
            }
            .disabled(list.items.isEmpty)
            if sort == .name, !isReversed, !(list.items.isEmpty && list.isComplete) {
                LetterMenu(jump: $jump, isFocused: $isOnLetters) { [model] letter in try await model.load { try await $0.firstSong(from: letter) } } landed: { focusFromLetters() }
            }
            SortMenu(sort: $sort, sorts: [.name, .artist, .newest, .played, .plays, .released], isReversed: $isReversed)
        } content: {
            if list.items.isEmpty || jump.search != nil {
                emptyState.frame(maxWidth: .infinity, minHeight: 600).focusSection()
            } else {
                LazyVStack(spacing: 4) {
                    ForEach(Array(list.items.enumerated()), id: \.element.id) { index, song in
                        SongButton(song: song, showsAlbum: true) { play(index) }
                            .focused($focused, equals: song.id)
                            .onAppear { list.reached(song) }
                    }
                }
                .padding(.horizontal, -28)
                .focusSection()
            }
        }
        .defaultFocus($focused, opened ?? list.items.first?.id, priority: .userInitiated)
        .onChange(of: query) { jump = LetterJump() }
        .task(id: request) {
            let isFirst = list.request == nil
            let query = query, start = jump.start
            if await list.load(request, { [model] _, loaded in
                let result = try await model.load { try await $0.songs(query, offset: start + loaded) }
                return (result.songs, result.hasMore)
            }), !Task.isCancelled {
                opened = nil
                if jump.search != nil {
                    guard list.error == nil else { return jump.stop() }
                    jump.finish()
                    focusFromLetters()
                } else if isFirst, tabRow?.isFocused != true { focused = list.items.first?.id }
            }
        }
    }

    private var request: String { "\(sort) \(isReversed) \(jump.start) \(reload)" }

    /// A menu takes the focus back while it closes. Whoever has gone on from it
    /// meanwhile stays where they are.
    private func focusFromLetters() {
        Task {
            guard await $isOnLetters.returns() else { return }
            for _ in 0..<10 {
                try? await Task.sleep(for: .milliseconds(100))
                focused = list.items.first?.id
            }
        }
    }

    private func play(_ index: Int) {
        opened = list.items[index].id
        // A few songs back, so Previous works too.
        let first = max(0, index - 20)
        model.play(Array(list.items[first...]), from: index - first,
                   then: AppModel.SongSource(query: query, offset: jump.start + list.items.count))
    }

    @ViewBuilder private var emptyState: some View {
        if jump.search != nil {
            ProgressView()
        } else if let error = list.error {
            LoadFailure(title: "Couldn’t load your tracks", message: error) { reload += 1 }
        } else if list.isComplete {
            ContentUnavailableView("No tracks here", systemImage: "music.note")
        } else {
            ProgressView()
        }
    }
}
