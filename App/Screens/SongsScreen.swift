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
    @State private var selectsFirst = false
    @State private var reload = 0
    @State private var opened: Song.ID?
    @FocusState private var focused: Song.ID?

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
                LetterMenu(jump: $jump) { [model] letter in try await model.load { try await $0.firstSong(from: letter) } } landed: { if !$0 { focusFirst() } else { selectsFirst = true } }
            }
            SortMenu(sort: $sort, sorts: [.name, .artist, .newest, .played, .plays, .released], isReversed: $isReversed)
        } content: {
            if list.items.isEmpty || jump.isLooking {
                emptyState.frame(maxWidth: .infinity, minHeight: 600)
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
            }) {
                opened = nil
                if isFirst && tabRow?.isFocused != true || selectsFirst { focused = list.items.first?.id }
                selectsFirst = false
            }
        }
    }

    private var request: String { "\(sort) \(isReversed) \(jump.start) \(reload)" }

    private func focusFirst() {
        Task {
            // Once the rows are back.
            try? await Task.sleep(for: .milliseconds(50))
            focused = list.items.first?.id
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
        if jump.isLooking {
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
