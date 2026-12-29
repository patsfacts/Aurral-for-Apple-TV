import AurralKit
import SwiftUI

/// Your playlists, or your Flows.
struct PlaylistsScreen: View {
    var showsFlows = false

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

    private var shown: [Playlist] { sorted(playlists.map(model.upToDate)?.filter { $0.isFlow == showsFlows }) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 60) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(showsFlows ? "Flows" : "Playlists").titleStyle(57)
                        if showsFlows { Text("Playlists that refresh by themselves").font(.system(size: 25)).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    Menu("Sort: \(sort.rawValue)", systemImage: "chevron.down") {
                        Picker("Sort", selection: $sort) { ForEach(Sort.allCases) { Text($0.rawValue).tag($0) } }
                    }
                }
                .padding(.bottom, -6)
                .focusSection()
                if playlists != nil {
                    if shown.isEmpty {
                        ContentUnavailableView(showsFlows ? "No Flows yet" : "No playlists yet", systemImage: showsFlows ? "water.waves" : "music.note.list", description: Text("Make one in Aurral on your phone or computer, and it will show up here."))
                            .frame(maxWidth: .infinity, minHeight: 600)
                    }
                    if !shown.isEmpty { grid(shown) }
                } else if let error {
                    LoadFailure(title: "Couldn’t load your \(showsFlows ? "Flows" : "playlists")", message: error) { attempt += 1 }.frame(maxWidth: .infinity, minHeight: 600)
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 600)
                }
            }
            .padding(.top, 60)
            .padding(.bottom, 60)
        }
        .pageScroll()
        .background { Color.black.ignoresSafeArea() }
        .defaultFocus($focused, opened ?? shown.first?.id, priority: .userInitiated)
        // Only for coming Back to it. After that, Back goes to the top.
        .onChange(of: focused) { if focused != nil { opened = nil } }
        .task(id: attempt) { await load() }
    }

    private func grid(_ playlists: [Playlist]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(304), spacing: 40, alignment: .top), count: 5), spacing: 60) {
            ForEach(playlists) { playlist in
                Button {
                    opened = playlist.id
                    openPage(.playlist(playlist))
                } label: {
                    Card(playlist, width: 304)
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
            playlists = try await model.playlists()
            if isFirst { focused = shown.first?.id }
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
    @Environment(\.dismiss) private var dismiss
    @State private var songs: [Song]?
    @State private var error: String?
    @State private var attempt = 0
    /// As the server lists it, which says who may change what.
    @State private var listed: Playlist?
    /// The track being moved, and the order to go back to.
    @State private var moving: (id: Song.ID, before: [Song])?
    /// The server takes a moment, and its list would undo a change on screen.
    @State private var lastEdit = Date.distantPast
    @State private var edits = false
    @State private var failure: String?
    /// How many of a Flow's tracks were asked for while this page is open.
    @State private var asked: Int?
    @State private var isRequesting = false
    @State private var confirmsDownload = false
    @State private var refusal: String?
    @FocusState private var playIsFocused: Bool
    @FocusState private var editIsFocused: Bool
    @FocusState private var row: Song.ID?

    /// One found by searching doesn't say whether it's a copy of one from Discover.
    private var taste: TasteSubject? { listed != nil || playlist.isFlow ? .list((listed ?? playlist).list) : nil }
    private var isManaged: Bool { listed.map(model.manages) ?? false }
    private var canEdit: Bool { listed.map { !$0.isFlow && !$0.isSynced } == true && model.abilities.addsPlaylists }

    var body: some View {
        page
            .onExitCommand(perform: moving == nil ? nil : { cancelMove() })
            .overlay(alignment: .bottom) { if moving != nil { hint } }
            .animation(.smooth(duration: 0.25), value: moving?.id)
            // Nothing else on the page can have the focus until it's placed.
            .onChange(of: row) { if let moving, row != moving.id { row = moving.id } }
            .modifier(dialogs)
            .failureAlert("Couldn’t change this playlist", $failure)
            .failureAlert("Couldn’t download these tracks", $refusal)
            .confirmationDialog("Download \(count(.saved).tracks)?", isPresented: $confirmsDownload, titleVisibility: .visible) {
                Button("Download") { download() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("They’ll play here as they arrive.")
            }
            .task(id: attempt) { await load() }
            .task {
                guard !playlist.isFlow, let found = try? await model.playlists() else { return }
                listed = found.first { $0.id == playlist.id }
                if let listed { songs = songs?.map { $0.started(from: listed.list) } }
            }
    }

    private var page: some View {
        CollectionPage(title: model.name(of: playlist), summary: summary, note: isFlow ? note : nil, artworkPath: playlist.artworkPath) {
            buttons.disabled(moving != nil)
        } list: {
            if let songs, !songs.isEmpty {
                ScrollViewReader { list in
                    SongList { ForEach(songs) { line($0) } }
                        .onMoveCommand { step($0, list) }
                }
            } else if songs != nil {
                ContentUnavailableView("No tracks yet", systemImage: "music.note.list")
            } else if let error {
                LoadFailure(title: "Couldn’t load this playlist", message: error) { attempt += 1 }
            } else {
                ProgressView()
            }
        }
    }

    @ViewBuilder private var buttons: some View {
        Group {
            PlayOrPreview(songs: songs, focus: $playIsFocused) { play(shuffled: $0) }
            PillButton("Shuffle", systemImage: "shuffle") { play(shuffled: true) }
        }
        .disabled(songs?.contains(where: \.isPlayable) != true)
        if isFlow { downloadButton }
        if canEdit && isManaged || taste.flatMap(model.taste.isExcluded) != nil { PillButton("More", systemImage: "ellipsis") { edits = true }.focused($editIsFocused) }
    }

    private func line(_ song: Song) -> some View {
        SongButton(song: song, edits: canEdit ? edits(for: song) : nil) {
            if let songs { model.play(songs, from: songs.firstIndex(of: song) ?? 0) }
        }
        .focused($row, equals: song.id)
        .disabled(moving != nil && moving?.id != song.id)
        .id(song.id)
    }

    private var hint: some View {
        Text("Up or down to move, Select to place it, Back to cancel")
            .font(.system(size: 27, weight: .medium)).padding(.horizontal, 36).frame(height: 76)
            .glassEffect(.regular, in: .capsule).padding(.bottom, 20)
            .transition(.move(edge: .bottom).combined(with: .opacity)).allowsHitTesting(false)
    }

    private var dialogs: PlaylistDialogs {
        PlaylistDialogs(name: model.name(of: playlist), isManaged: canEdit && isManaged, hasTracksToEdit: canEdit, taste: taste, isOpen: $edits, rename: rename, delete: delete) { insist { editIsFocused = true } }
    }

    // MARK: A Flow's missing tracks

    private var isFlow: Bool { listed?.isFlow ?? playlist.isFlow }
    private func count(_ states: Song.Missing...) -> Int { songs?.count { $0.missing.map(states.contains) == true } ?? 0 }
    /// Just after asking, the server still says they were never downloaded.
    private var onTheWay: Int { count(.queued, .downloading) + (asked == nil ? 0 : count(.saved)) }

    private var note: String {
        if onTheWay > 0 { return "\(onTheWay.tracks) left" }
        if asked != nil, count(.failed) > 0 { return "\(count(.failed).tracks) couldn’t be downloaded" }
        return count(.saved) > 0 ? "\(count(.saved).tracks) not downloaded" : " "
    }

    /// One button all along, whatever it says, or the focus would jump each time
    /// that changes. For the same reason it stays until the page closes.
    @ViewBuilder private var downloadButton: some View {
        if let words = downloadWords {
            PillButton(words.title, systemImage: words.symbol) {
                if isRequesting { return }
                if onTheWay > 0 || asked != nil && count(.failed) > 0 { openActivity() } else if asked == nil { confirmsDownload = true }
            }
            .accessibilityLabel(words.spoken ?? words.title)
        }
    }

    private var downloadWords: (title: String, symbol: String, spoken: String?)? {
        if isRequesting { return ("Requesting…", "clock", nil) }
        if let asked, onTheWay > 0 {
            let done = max(0, asked - onTheWay)
            return ("\(done) of \(asked)", "arrow.down.circle", "Downloading, \(done) of \(asked)")
        }
        if onTheWay > 0 { return ("Activity", "arrow.down.circle", nil) }
        if asked != nil { return count(.failed) > 0 ? ("Activity", "exclamationmark.circle", nil) : ("Downloaded", "checkmark", "All tracks downloaded") }
        return count(.saved) > 0 && model.abilities.addsAlbums ? ("Download \(count(.saved).tracks)", "arrow.down.circle", nil) : nil
    }

    private func download() {
        let wanted = count(.saved)
        guard !isRequesting, wanted > 0 else { return }
        isRequesting = true
        Task {
            defer { isRequesting = false }
            do {
                try await model.load { try await $0.downloadMissing(in: playlist) }
                asked = wanted
                attempt += 1
                Task { await model.activity.refresh() }
            } catch is CancellationError {
            } catch {
                refusal = error.explanation
            }
        }
    }

    private func openActivity() {
        Task {
            let group = try? await model.load { try await $0.downloads() }.first { $0.playlistID == playlist.id }
            openPage(group.map(Page.downloads) ?? .activity)
        }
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

    // MARK: Changing it

    private func edits(for song: Song) -> SongButton.Edits {
        SongButton.Edits(isMoving: moving?.id == song.id, isFirst: songs?.first == song, isLast: songs?.last == song,
                         move: { if let songs, moving == nil { moving = (song.id, songs) } }, place: place,
                         toTop: { send(song, toTop: true) }, toBottom: { send(song, toTop: false) }, remove: { remove(song) })
    }

    private func step(_ direction: MoveCommandDirection, _ list: ScrollViewProxy) {
        guard let moving, let at = songs?.firstIndex(where: { $0.id == moving.id }) else { return }
        let to = switch direction { case .up: at - 1; case .down: at + 1; default: at }
        guard to != at, songs?.indices.contains(to) == true else { return }
        withAnimation(.smooth(duration: 0.2)) {
            songs?.swapAt(at, to)
            list.scrollTo(moving.id, anchor: .center)
        }
    }

    private func place() {
        guard let before = moving?.before else { return }
        moving = nil
        saveOrder(insteadOf: before)
    }

    private func cancelMove() {
        guard let moving else { return }
        withAnimation(.smooth(duration: 0.25)) { songs = moving.before }
        self.moving = nil
    }

    private func send(_ song: Song, toTop: Bool) {
        guard let before = moving?.before ?? songs, let at = songs?.firstIndex(where: { $0.id == song.id }) else { return }
        moving = nil
        withAnimation(.smooth(duration: 0.3)) {
            if let moved = songs?.remove(at: at) { songs?.insert(moved, at: toTop ? 0 : before.count - 1) }
        }
        focus(on: song.id)
        saveOrder(insteadOf: before)
    }

    private func saveOrder(insteadOf before: [Song]) {
        guard let songs, songs != before else { return }
        change(insteadOf: before) { try await $0.reorder(playlist, to: songs) }
    }

    private func remove(_ song: Song) {
        guard let before = moving?.before ?? songs, let at = songs?.firstIndex(where: { $0.id == song.id }) else { return }
        moving = nil
        withAnimation(.smooth(duration: 0.3)) { _ = songs?.remove(at: at) }
        // The one that takes its place, or the last.
        if let next = songs?.dropFirst(at).first ?? songs?.last { focus(on: next.id) }
        change(insteadOf: before) { try await $0.remove(song, from: playlist) }
    }

    private func change(insteadOf before: [Song], _ request: @escaping (AurralClient) async throws -> Void) {
        lastEdit = .now
        Task {
            do {
                try await model.load(request)
            } catch {
                songs = before
                failure = error.explanation
            }
            lastEdit = .now
        }
    }

    private func rename(to typed: String) {
        let name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != model.name(of: playlist) else { return }
        Task { do { try await model.rename(playlist, to: name) } catch { failure = error.explanation } }
    }

    private func delete() {
        Task {
            do {
                try await model.delete(playlist)
                dismiss()
            } catch { failure = error.explanation }
        }
    }

    /// Asks until it's there: the menu that was open gives the focus back late.
    private func focus(on id: Song.ID) { insist { row = id } }

    private func insist(_ focus: @escaping () -> Void) {
        Task {
            for _ in 0..<15 {
                focus()
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    /// Keeps up while songs are still downloading, for as long as the page shows.
    private func load() async {
        error = nil
        while songs == nil || onTheWay > 0 {
            do {
                let asked = Date.now
                let received = try await model.load { try await $0.songs(in: playlist) }
                let found = received.map { $0.started(from: (listed ?? playlist).list) }
                if moving == nil, lastEdit.addingTimeInterval(5) < asked {
                    let couldPlay = songs?.contains(where: \.isPlayable) == true
                    if found != songs { songs = found }
                    if !couldPlay { playIsFocused = true }
                    if onTheWay == 0 { return }
                }
                try await Task.sleep(for: .seconds(asked == nil ? 10 : 3))
            } catch is CancellationError {
                return
            } catch {
                if songs == nil { self.error = error.explanation }
                return
            }
        }
    }
}

/// What the More button opens.
struct PlaylistDialogs: ViewModifier {
    let name: String
    /// Only whoever made it, or an admin, can rename and delete it.
    var isManaged = false
    var hasTracksToEdit = false
    let taste: TasteSubject?
    @Binding var isOpen: Bool
    var rename: (String) -> Void = { _ in }
    var delete: () -> Void = {}
    /// Back to the button, or the focus would go to Play.
    let closed: () -> Void
    @State private var isNaming = false
    @State private var newName = ""
    @State private var confirmsDelete = false
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content
            .confirmationDialog(name, isPresented: $isOpen, titleVisibility: .visible) {
                if isManaged {
                    Button("Rename") {
                        newName = name
                        isNaming = true
                    }
                }
                if let taste { TasteButton(subject: taste) }
                if isManaged {
                    Button("Delete playlist", role: .destructive) { confirmsDelete = true }
                }
            } message: {
                Text(message)
            }
            .onChange(of: isNaming) { if !isNaming { closed() } }
            .onChange(of: confirmsDelete) { if !confirmsDelete { closed() } }
            .alert("Rename playlist", isPresented: $isNaming) {
                TextField("Name", text: $newName)
                Button("Save") { rename(newName) }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Delete “\(name)”?", isPresented: $confirmsDelete) {
                Button("Delete playlist", role: .destructive, action: delete)
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Your music will stay in your Library.")
            }
    }

    private var message: String {
        let isExcluded = taste.flatMap(model.taste.isExcluded), name = taste?.name ?? ""
        return [isExcluded.map { $0 ? "Plays started from \(name) don’t shape your recommendations." : "Excluding only affects future plays started from \(name)." },
                hasTracksToEdit ? "To move or remove a track, hold Select on it." : nil].compactMap { $0 }.joined(separator: " ")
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
            playlists = try await model.upToDate(model.playlists()).filter { !$0.isFlow && !$0.isSynced }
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
