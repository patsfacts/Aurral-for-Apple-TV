import AurralKit
import SwiftUI

struct AlbumsScreen: View {
    @Environment(AppModel.self) private var model
    @AppStorage("albumSort") private var sort = LibrarySort.newest
    @AppStorage("albumSortReversed") private var isReversed = false

    var body: some View {
        LibraryGrid(title: "Albums", symbol: "square.stack", sort: $sort, isReversed: $isReversed, sorts: LibrarySort.allCases, sortsWithLetters: [.name, .artist], page: Page.album) { list, page in
            let result = try await model.load { try await $0.albums(sort: list.sort, page: page, pageSize: 100, status: list.status, isReversed: list.isReversed) }
            return (result.items, result.hasMore)
        } find: { letter, list in
            try await model.load { try await $0.firstAlbum(from: letter, sort: list.sort, status: list.status) }
        } card: {
            Card($0, width: SixAcross.main.width)
        } buttons: {}
    }
}

struct ArtistsScreen: View {
    @Environment(AppModel.self) private var model
    @AppStorage("artistSort") private var sort = LibrarySort.name
    @AppStorage("artistSortReversed") private var isReversed = false

    var body: some View {
        LibraryGrid(title: "Artists", symbol: "music.microphone", sort: $sort, isReversed: $isReversed, sorts: [.name, .newest, .played, .plays, .released], sortsWithLetters: [.name], page: Page.artist) { list, page in
            let result = try await model.load { try await $0.artists(sort: list.sort, page: page, pageSize: 100, status: list.status, isReversed: list.isReversed) }
            return (result.items, result.hasMore)
        } find: { letter, list in
            try await model.load { try await $0.firstArtist(from: letter, status: list.status) }
        } card: {
            Card($0, width: SixAcross.main.width)
        } buttons: {}
    }
}

/// The library's albums in one genre.
struct GenreScreen: View {
    let genre: LibraryGenre
    @Environment(AppModel.self) private var model
    @AppStorage("genreSort") private var sort = LibrarySort.played
    @AppStorage("genreSortReversed") private var isReversed = false

    var body: some View {
        LibraryGrid(title: genre.name.sentenceCased, symbol: "guitars", sort: $sort, isReversed: $isReversed, sorts: LibrarySort.allCases, sortsWithLetters: [.name, .artist], isFiltered: false, page: Page.album) { list, page in
            let result = try await model.load { try await $0.albums(sort: list.sort, page: page, pageSize: 100, genre: genre.name, isReversed: list.isReversed) }
            return (result.items, result.hasMore)
        } find: { letter, list in
            try await model.load { try await $0.firstAlbum(from: letter, sort: list.sort, genre: genre.name) }
        } card: {
            Card($0, width: SixAcross.full.width)
        } buttons: {
            PlayButtons { try await model.play(SongQuery(sort: .artist, genre: genre.name), shuffled: $0) }
        }
        .background { Color.black.ignoresSafeArea() }
    }
}

/// A genre in its own color, which is always the same one.
struct GenreTile: View {
    let genre: LibraryGenre
    var width: CGFloat = 400

    var body: some View {
        let hue = Double(genre.name.unicodeScalars.reduce(5) { ($0 * 31 + Int($1.value)) % 997 }) / 997
        VStack(alignment: .leading, spacing: 4) {
            Spacer(minLength: 0)
            Text(genre.name.sentenceCased).titleStyle(40).lineLimit(2).minimumScaleFactor(0.7)
            Text(genre.albums.albums).font(.system(size: 24, weight: .medium)).opacity(0.8)
        }
        .foregroundStyle(.white)
        .padding(28)
        .frame(width: width, height: 220, alignment: .leading)
        .background {
            LinearGradient(colors: [Color(hue: hue, saturation: 0.68, brightness: 0.58), Color(hue: (hue + 0.09).truncatingRemainder(dividingBy: 1), saturation: 0.8, brightness: 0.32)], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }
}

extension String {
    var sentenceCased: String { prefix(1).uppercased() + dropFirst() }
}

/// Which part of the library a grid lists, and in what order.
struct LibraryList: Hashable {
    var sort: LibrarySort
    var isReversed = false
    var status: LibraryStatus?
}

/// Six cards across, sorted, and as long as the library is.
private struct LibraryGrid<Item: Identifiable & Sendable, Label: View, Buttons: View>: View where Item.ID: Sendable {
    let title: String
    let symbol: String
    @Binding var sort: LibrarySort
    @Binding var isReversed: Bool
    let sorts: [LibrarySort]
    let sortsWithLetters: [LibrarySort]
    var isFiltered = true
    let page: (Item) -> Page
    let fetch: (LibraryList, Int) async throws -> (items: [Item], hasMore: Bool)
    let find: (Character, LibraryList) async throws -> LetterPlace?
    @ViewBuilder let card: (Item) -> Label
    @ViewBuilder var buttons: Buttons

    @Environment(\.openPage) private var openPage
    @Environment(\.tabRow) private var tabRow
    @State private var list = PagedList<Item>()
    /// Not remembered, or albums would seem to be missing the next time.
    @State private var status: LibraryStatus?
    @State private var jump = LetterJump()
    @State private var reload = 0
    @State private var opened: Item.ID?
    @State private var selectsFirst = false
    @FocusState private var focused: Item.ID?

    private var columns: [GridItem] { (tabRow == nil ? SixAcross.full : .main).columns }
    private var listed: LibraryList { LibraryList(sort: sort, isReversed: isReversed && sort != .random, status: status) }
    private var isEmpty: Bool { list.items.isEmpty && list.isComplete }

    var body: some View {
        // The buttons are over the last three covers of a row.
        PageFrame(title: title, catchesUp: list.items.count < 4) {
            buttons
            if sortsWithLetters.contains(sort), !listed.isReversed, !isEmpty {
                LetterMenu(jump: $jump) { [find, listed] in try await find($0, listed) } landed: { if !$0 { focusFirst() } else { selectsFirst = true } }
            }
            if isFiltered { ShowMenu(status: $status) }
            SortMenu(sort: $sort, sorts: sorts, isReversed: $isReversed)
        } content: {
            if list.items.isEmpty || jump.isLooking {
                emptyState.frame(maxWidth: .infinity, minHeight: 600).focusSection()
            } else {
                LazyVGrid(columns: columns, spacing: 60) {
                    ForEach(list.items) { item in
                        Button {
                            opened = item.id
                            openPage(page(item))
                        } label: {
                            card(item)
                        }
                        .buttonStyle(.borderless)
                        .holdMenu(for: page(item))
                        .focused($focused, equals: item.id)
                        .onAppear { list.reached(item) }
                    }
                }
                .focusSection()
            }
        }
        .defaultFocus($focused, opened ?? list.items.first?.id, priority: .userInitiated)
        .onChange(of: listed) { jump = LetterJump() }
        .task(id: request) {
            let isFirst = list.request == nil
            let listed = listed, start = jump.start
            // Coming Back runs this too, and must keep the listener's place.
            if await list.load(request, { [fetch] page, _ in
                // The server only counts in whole pages.
                let result = try await fetch(listed, start / 100 + page)
                return (page == 1 ? Array(result.items.dropFirst(start % 100)) : result.items, result.hasMore)
            }), !Task.isCancelled {
                opened = nil
                if selectsFirst { focusFirst() } else if isFirst, tabRow?.isFocused != true { focused = list.items.first?.id }
                selectsFirst = false
            }
        }
    }

    private var request: String { "\(listed) \(jump.start) \(reload)" }

    /// A menu takes the focus back while it closes.
    private func focusFirst() {
        Task {
            for _ in 0..<10 {
                try? await Task.sleep(for: .milliseconds(100))
                focused = list.items.first?.id
            }
        }
    }

    @ViewBuilder private var emptyState: some View {
        if jump.isLooking {
            ProgressView()
        } else if let error = list.error {
            LoadFailure(title: "Couldn’t load your \(title.lowercased())", message: error) { reload += 1 }
        } else if list.isComplete, let status {
            ContentUnavailableView {
                SwiftUI.Label(status.nothing(title.lowercased()), systemImage: symbol)
            } actions: {
                Button("Show all") {
                    selectsFirst = true
                    self.status = nil
                }
            }
        } else if list.isComplete {
            ContentUnavailableView {
                SwiftUI.Label("No music yet", systemImage: symbol)
            } description: {
                Text("Add music in Aurral on your phone or computer, and it will show up here.")
            } actions: {
                Button("Check again") { reload += 1 }
            }
        } else {
            ProgressView()
        }
    }
}

/// Where a list begins, when a letter was chosen.
struct LetterJump: Equatable {
    var letter: Character?
    var start = 0
    var isLooking = false
}

struct LetterMenu: View {
    @Binding var jump: LetterJump
    let find: (Character) async throws -> LetterPlace?
    /// Whether the list begins somewhere else now, and so loads again.
    let landed: (_ isElsewhere: Bool) -> Void

    var body: some View {
        Menu(jump.letter.map { "From " + String($0) } ?? "Jump to letter") {
            if jump.letter != nil { Button("Beginning") { jump = LetterJump() } }
            ForEach(Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ"), id: \.self) { choice in
                Button(String(choice)) { look(for: choice) }
            }
        }
        .disabled(jump.isLooking)
    }

    private func look(for choice: Character) {
        let before = jump
        jump.isLooking = true
        Task {
            let place = try? await find(choice)
            // Another order or filter was chosen meanwhile.
            guard jump.isLooking else { return }
            guard let place else { return jump = before }
            landed(place.index != before.start)
            jump = LetterJump(letter: place.letter.uppercased().first ?? place.letter, start: place.index)
        }
    }
}

private struct ShowMenu: View {
    @Binding var status: LibraryStatus?

    var body: some View {
        Menu("Show: \(status?.label ?? "All")", systemImage: "chevron.down") {
            Picker("Show", selection: $status) {
                Text("All").tag(LibraryStatus?.none)
                ForEach(LibraryStatus.allCases) { Text($0.label).tag(Optional($0)) }
            }
        }
    }
}

struct SortMenu: View {
    @Binding var sort: LibrarySort
    let sorts: [LibrarySort]
    @Binding var isReversed: Bool

    var body: some View {
        Menu("Sort: \(sort.label)", systemImage: "chevron.down") {
            Picker("Sort", selection: $sort) {
                ForEach(sorts) { Text($0.label).tag($0) }
            }
            if sort != .random {
                Divider()
                Toggle("Reverse order", isOn: $isReversed)
            }
        }
    }
}

extension LibraryStatus {
    var label: String {
        switch self {
        case .monitored: "Monitored"
        case .unmonitored: "Not monitored"
        case .missing: "Missing tracks"
        }
    }

    func nothing(_ kind: String) -> String {
        switch self {
        case .monitored: "No \(kind) are monitored"
        case .unmonitored: "All \(kind) are monitored"
        case .missing: "No \(kind) are missing tracks"
        }
    }
}

extension LibrarySort {
    var label: String {
        switch self {
        case .newest: "Recently added"
        case .name: "Name"
        case .artist: "Artist"
        case .played: "Recently played"
        case .plays: "Most played"
        case .released: "Release date"
        case .random: "Random"
        }
    }
}
