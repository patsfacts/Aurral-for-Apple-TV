import AurralKit
import SwiftUI

/// Every song in the library. Picking one plays on from there, in this order.
struct SongsScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openPage) private var openPage
    @AppStorage("songSort") private var sort = LibrarySort.name
    @AppStorage("songSortReversed") private var isReversed = false
    @State private var list = PagedList<Song>()
    @State private var start = 0
    @State private var letter: Character?
    @State private var isJumping = false
    @State private var reload = 0
    @State private var opened: Song.ID?
    @FocusState private var focused: Song.ID?

    private var query: SongQuery { SongQuery(sort: sort, isReversed: isReversed) }

    var body: some View {
        ScrollView {
            HStack(spacing: 20) {
                Text("Tracks").titleStyle(57)
                Spacer()
                Button("Shuffle", systemImage: "shuffle") {
                    Task {
                        try? await model.play(query, shuffled: true)
                        openPage(.player)
                    }
                }
                .disabled(list.items.isEmpty)
                if sort == .name, !isReversed { letterMenu }
                SortMenu(sort: $sort, sorts: [.name, .artist, .newest, .played, .plays, .released], isReversed: $isReversed)
            }
            .padding(.top, 60)
            .padding(.bottom, 30)
            .focusSection()

            if list.items.isEmpty || isJumping {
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
        .scrollClipDisabled()
        .background { Color.black.ignoresSafeArea() }
        .defaultFocus($focused, opened ?? list.items.first?.id, priority: .userInitiated)
        .onChange(of: query) {
            start = 0
            letter = nil
        }
        .task(id: request) {
            let isFirst = list.request == nil
            let query = query, start = start
            if await list.load(request, { _, loaded in
                let result = try await model.load { try await $0.songs(query, offset: start + loaded) }
                return (result.songs, result.hasMore)
            }) {
                opened = nil
                if isFirst || letter != nil { focused = list.items.first?.id }
            }
        }
    }

    private var request: String { "\(sort) \(isReversed) \(start) \(reload)" }

    private var letterMenu: some View {
        Menu(letter.map { "From " + String($0) } ?? "Jump to letter") {
            if letter != nil { Button("Beginning") { letter = nil; start = 0 } }
            ForEach(Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ"), id: \.self) { choice in
                Button(String(choice)) { jump(to: choice) }
            }
        }
        .disabled(isJumping)
    }

    private func jump(to choice: Character) {
        isJumping = true
        Task {
            if let index = try? await model.load({ try await $0.firstSong(from: choice) }) {
                letter = choice
                start = index
            }
            isJumping = false
        }
    }

    private func play(_ index: Int) {
        opened = list.items[index].id
        // A few songs back, so Previous works too.
        let first = max(0, index - 20)
        model.play(Array(list.items[first...]), from: index - first,
                   then: AppModel.SongSource(query: query, offset: start + list.items.count))
    }

    @ViewBuilder private var emptyState: some View {
        if isJumping {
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
