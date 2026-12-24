import AurralKit
import SwiftUI

struct AlbumsScreen: View {
    @Environment(AppModel.self) private var model
    @AppStorage("albumSort") private var sort = LibrarySort.newest

    var body: some View {
        LibraryGrid(title: "Albums", symbol: "square.stack", sort: $sort, sorts: LibrarySort.allCases, page: Page.album) { sort, page in
            let result = try await model.load { try await $0.albums(sort: sort, page: page) }
            return (result.items, result.hasMore)
        } card: {
            Card($0, width: 260)
        }
    }
}

struct ArtistsScreen: View {
    @Environment(AppModel.self) private var model
    @AppStorage("artistSort") private var sort = LibrarySort.name

    var body: some View {
        LibraryGrid(title: "Artists", symbol: "music.microphone", sort: $sort, sorts: [.name, .newest, .played, .plays, .released], page: Page.artist) { sort, page in
            let result = try await model.load { try await $0.artists(sort: sort, page: page) }
            return (result.items, result.hasMore)
        } card: {
            Card($0, width: 260)
        }
    }
}

/// Six cards across, sorted, and as long as the library is.
private struct LibraryGrid<Item: Identifiable & Sendable, Label: View>: View where Item.ID: Sendable {
    let title: String
    let symbol: String
    @Binding var sort: LibrarySort
    let sorts: [LibrarySort]
    let page: (Item) -> Page
    let fetch: (LibrarySort, Int) async throws -> (items: [Item], hasMore: Bool)
    @ViewBuilder let card: (Item) -> Label

    @Environment(\.openPage) private var openPage
    @State private var list = PagedList<Item>()
    @State private var reload = 0
    @State private var opened: Item.ID?
    @FocusState private var focused: Item.ID?

    private let columns = Array(repeating: GridItem(.fixed(260), spacing: 40, alignment: .top), count: 6)

    var body: some View {
        ScrollView {
            HStack {
                Text(title).titleStyle(57)
                Spacer()
                SortMenu(sort: $sort, sorts: sorts)
            }
            .padding(.top, 60)
            .padding(.bottom, 30)
            .focusSection()

            if list.items.isEmpty {
                emptyState.frame(maxWidth: .infinity, minHeight: 600)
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
                        .focused($focused, equals: item.id)
                        .onAppear { list.reached(item) }
                    }
                }
                .focusSection()
            }
        }
        .scrollClipDisabled()
        .background { Color.black.ignoresSafeArea() }
        .defaultFocus($focused, opened ?? list.items.first?.id, priority: .userInitiated)
        .task(id: "\(sort) \(reload)") {
            let isFirst = list.request == nil
            let sort = sort
            // Coming Back runs this too, and must keep the listener's place.
            if await list.load("\(sort) \(reload)", { page, _ in try await fetch(sort, page) }) {
                opened = nil
                if isFirst { focused = list.items.first?.id }
            }
        }
    }

    @ViewBuilder private var emptyState: some View {
        if let error = list.error {
            LoadFailure(title: "Couldn’t load your \(title.lowercased())", message: error) { reload += 1 }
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

struct SortMenu: View {
    @Binding var sort: LibrarySort
    let sorts: [LibrarySort]
    var isReversed: Binding<Bool>?

    var body: some View {
        Menu("Sort: \(sort.label)", systemImage: "chevron.down") {
            Picker("Sort", selection: $sort) {
                ForEach(sorts) { Text($0.label).tag($0) }
            }
            if let isReversed {
                Divider()
                Toggle("Reverse order", isOn: isReversed)
            }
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
