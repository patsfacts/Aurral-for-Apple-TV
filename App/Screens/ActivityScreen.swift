import AurralKit
import SwiftUI

/// What's downloading, what needs a decision, and what has arrived.
struct ActivityScreen: View {
    let goToDiscover: () -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.openPage) private var openPage
    @State private var activity: Activity?
    /// Beyond the first page, which is refreshed.
    @State private var older: [ActivityItem] = []
    @State private var hasMore = false
    @State private var isLoadingMore = false
    @State private var error: String?
    @State private var failure: String?
    @State private var chosen: ActivityItem?
    @State private var isCancelling = false
    @State private var isRetrying = false
    @State private var isWorking = false
    @State private var attempt = 0

    private var history: [ActivityItem] {
        let recent = activity?.history ?? [], known = Set(recent.map(\.id))
        return recent + older.filter { !known.contains($0.id) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 50) {
                HStack(spacing: 20) {
                    Text("Activity").titleStyle(57)
                    Spacer()
                    if let activity, model.oldServer == nil { controls(activity) }
                }
                .focusSection()
                if let version = model.oldServer {
                    NeedsNewerAurral(part: "Activity", version: version) {
                        error = nil
                        attempt += 1
                    }
                } else if let activity {
                    if activity.queue.isEmpty, activity.reviewCount == 0, history.isEmpty {
                        ContentUnavailableView {
                            Label("No recent activity", systemImage: "arrow.down.to.line")
                        } description: {
                            Text("When you add music, you can watch it arrive here.")
                        } actions: {
                            Button("Go to Discover", systemImage: "sparkles", action: goToDiscover)
                        }
                        .frame(maxWidth: .infinity, minHeight: 600)
                    }
                    if !activity.queue.isEmpty { queue(activity) }
                    if activity.reviewCount > 0 { review(activity) }
                    if !history.isEmpty { recent }
                } else if let error {
                    LoadFailure(title: "Couldn’t load activity", message: error) { attempt += 1 }.frame(maxWidth: .infinity, minHeight: 600)
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 600)
                }
            }
            .padding(.top, 60)
            .padding(.bottom, 60)
        }
        .pageScroll()
        .background { Color.black.ignoresSafeArea() }
        .failureAlert("Couldn’t update downloads", $failure)
        .itemActions($chosen, failure: $failure) { await refresh() }
        .confirmationDialog("Cancel all downloads?", isPresented: $isCancelling, titleVisibility: .visible) {
            Button("Cancel all", role: .destructive) { run { try await $0.cancelAllDownloads() } }
            Button("Keep", role: .cancel) {}
        } message: {
            Text("\((activity?.cancelable ?? 0).downloads) will stop.")
        }
        .confirmationDialog("Retry all cancelled downloads?", isPresented: $isRetrying, titleVisibility: .visible) {
            Button("Retry all") { run { try await $0.retryCancelledDownloads() } }
            Button("Keep", role: .cancel) {}
        } message: {
            Text("\((activity?.retryable ?? 0).downloads) will be queued again.")
        }
        .task(id: attempt) {
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(for: .seconds(activity?.queue.isEmpty == false ? 4 : 15))
            }
        }
    }

    @ViewBuilder private func controls(_ activity: Activity) -> some View {
        if model.abilities.isAdmin, !activity.queue.isEmpty || activity.isPaused {
            Button(activity.isPaused ? "Resume" : "Pause", systemImage: activity.isPaused ? "play.fill" : "pause.fill") {
                run { try await $0.setPaused(!activity.isPaused) }
            }
        } else if activity.isPaused {
            Text("Downloads paused").foregroundStyle(.secondary)
        }
        if activity.cancelable > 0 { Button("Cancel all", systemImage: "xmark") { isCancelling = true } }
        if activity.retryable > 0, model.abilities.addsAlbums { Button("Retry cancelled", systemImage: "arrow.counterclockwise") { isRetrying = true } }
    }

    private func queue(_ activity: Activity) -> some View {
        section("Queue", detail: activity.isPaused ? "Paused" : activity.queue.reduce(0) { $0 + $1.remaining }.tracks + " left") {
            ForEach(activity.queue) { group in
                Button { open(group) } label: {
                    ActivityRow(title: group.title, subtitle: group.subtitle, imagePath: group.artworkPath) {
                        VStack(alignment: .trailing, spacing: 10) {
                            Text(group.track.map { $0.progress.map { "\(Int($0 * 100))%" } ?? $0.result } ?? group.progress).monospacedDigit()
                            if let fraction = group.fraction ?? group.track?.progress { ProgressLine(fraction: fraction).frame(width: 340) }
                        }
                    }
                }
                .buttonStyle(RowButtonStyle())
            }
        }
    }

    private func review(_ activity: Activity) -> some View {
        section("Review") {
            Button { openPage(.review) } label: {
                HStack(spacing: 26) {
                    Image(systemName: "exclamationmark.triangle").font(.system(size: 38)).foregroundStyle(.orange).frame(width: 72)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(activity.reviewCount.tracks) to review").font(.system(size: 29, weight: .medium))
                        Text("They don’t quite match what was requested.").font(.system(size: 24)).opacity(0.65)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 24, weight: .semibold)).opacity(0.5)
                }
                .frame(height: 96)
            }
            .buttonStyle(RowButtonStyle())
        }
    }

    private var recent: some View {
        section("History") {
            ForEach(history) { item in
                Button { chosen = item } label: { ActivityItemRow(item: item, showsDate: true) }
                    .buttonStyle(RowButtonStyle())
                    .onAppear { if item.id == history.last?.id { loadMore() } }
            }
        }
    }

    private func section(_ title: String, detail: String? = nil, @ViewBuilder rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline, spacing: 18) {
                Text(title).titleStyle(38)
                if let detail { Text(detail).font(.system(size: 26, weight: .medium)).foregroundStyle(.secondary) }
            }
            LazyVStack(spacing: 4, content: rows).padding(.horizontal, -28)
        }
        .focusSection()
    }

    /// An album follows its own download; anything else lists its tracks.
    private func open(_ group: ActivityGroup) {
        if let track = group.track {
            chosen = track
        } else if let id = group.albumMBID {
            openPage(.catalogAlbum(CatalogAlbum(id: id, title: group.title, artist: group.artist ?? "")))
        } else if !group.id.hasPrefix("import:") {
            openPage(.downloads(group))
        }
    }

    private func run(_ request: @escaping (AurralClient) async throws -> Void) {
        guard !isWorking else { return }
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                try await model.load(request)
                await refresh()
            } catch is CancellationError {
            } catch {
                failure = error.explanation
            }
        }
    }

    private func refresh() async {
        do {
            let new = try await model.load { try await $0.activity() }
            try Task.checkCancellation()
            if older.isEmpty { hasMore = new.hasMoreHistory }
            if new != activity { activity = new }
            error = nil
            await model.activity.refresh()
        } catch is CancellationError {
        } catch AurralError.server(status: 404, _) {
            if activity == nil { error = "Activity needs a newer version of Aurral on your server." }
        } catch {
            if activity == nil { self.error = error.explanation }
        }
    }

    private func loadMore() {
        guard hasMore, !isLoadingMore else { return }
        isLoadingMore = true
        Task {
            defer { isLoadingMore = false }
            guard let page = try? await model.load({ try await $0.history(from: history.count) }) else { return }
            let known = Set(history.map(\.id))
            older += page.items.filter { !known.contains($0.id) }
            hasMore = page.hasMore
        }
    }
}

/// The tracks of one entry in the queue.
struct DownloadsScreen: View {
    let group: ActivityGroup

    @Environment(AppModel.self) private var model
    @State private var items: [ActivityItem]?
    @State private var error: String?
    @State private var failure: String?
    @State private var chosen: ActivityItem?
    @State private var attempt = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(group.title).titleStyle(57)
                    Text(group.subtitle).font(.system(size: 29, weight: .medium)).foregroundStyle(.secondary)
                }
                if let items, !items.isEmpty {
                    LazyVStack(spacing: 4) {
                        ForEach(items) { item in
                            Button { chosen = item } label: { ActivityItemRow(item: item) }.buttonStyle(RowButtonStyle())
                        }
                    }
                    .padding(.horizontal, -28)
                } else if items != nil {
                    ContentUnavailableView("No tracks remaining", systemImage: "checkmark").frame(maxWidth: .infinity, minHeight: 600).focusable()
                } else if let error {
                    LoadFailure(title: "Couldn’t load activity", message: error) { attempt += 1 }.frame(maxWidth: .infinity, minHeight: 600)
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 600)
                }
            }
            .padding(.vertical, 60)
        }
        .pageScroll()
        .background { Color.black.ignoresSafeArea() }
        .failureAlert("Couldn’t update downloads", $failure)
        .itemActions($chosen, failure: $failure) { await refresh() }
        .task(id: attempt) {
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func refresh() async {
        do {
            let new = try await model.load { try await $0.tracks(in: group) }
            if new != items { items = new }
        } catch is CancellationError {
        } catch {
            if items == nil { self.error = error.explanation }
        }
    }
}

/// Files that don't quite match, one at a time.
struct ReviewScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var items: [ActivityItem]?
    @State private var index = 0
    @State private var error: String?
    @State private var failure: String?
    @State private var isWorking = false
    @State private var attempt = 0
    @FocusState private var previewIsFocused: Bool

    private var item: ActivityItem? { items.flatMap { $0.indices.contains(index) ? $0[index] : $0.first } }

    var body: some View {
        ZStack {
            if let item {
                decision(item)
            } else if items != nil {
                ContentUnavailableView {
                    Label("No tracks to review", systemImage: "checkmark.circle")
                } actions: {
                    Button("Done") { dismiss() }
                }
            } else if let error {
                LoadFailure(title: "Couldn’t load activity", message: error) { attempt += 1 }
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { ArtworkBackdrop(path: item?.artworkPath) }
        .failureAlert("Couldn’t review this download", $failure)
        .task(id: attempt) { await load() }
    }

    private func decision(_ item: ActivityItem) -> some View {
        HStack(spacing: 100) {
            Artwork(path: item.artworkPath, size: .large).frame(width: 540).shadow(color: .black.opacity(0.4), radius: 40, y: 24)
            VStack(alignment: .leading, spacing: 0) {
                Text("\(min(index, (items?.count ?? 1) - 1) + 1) of \(items?.count ?? 1) to review").font(.system(size: 25, weight: .medium)).foregroundStyle(.secondary)
                Text(item.title).titleStyle(66).lineLimit(2).minimumScaleFactor(0.7).padding(.top, 6)
                Text([item.artist, item.album].compactMap(\.self).joined(separator: " · ")).font(.system(size: 30, weight: .medium)).foregroundStyle(.white.opacity(0.8)).lineLimit(1).padding(.top, 4)
                if let reason = item.detail { Text(reason).font(.system(size: 30, weight: .medium)).foregroundStyle(.orange).padding(.top, 22) }
                HStack(alignment: .top, spacing: 24) {
                    if let expected = item.expected { panel("Requested", expected.clock, nil) }
                    if item.actual != nil || item.filename != nil { panel("Found", item.actual?.clock, item.filename, isDifferent: true) }
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 34)
                HStack(spacing: 20) {
                    let isPlaying = isAuditioning(item) && model.player.isPlaying
                    Button(isPlaying ? "Pause" : "Preview", systemImage: isPlaying ? "pause.fill" : "waveform") { listen(to: item) }.focused($previewIsFocused)
                    Button("Keep", systemImage: "checkmark") { decide(item) { try await $0.keep($1) } }
                    Button("Find another", systemImage: "magnifyingglass") { decide(item) { try await $0.findAnother($1) } }
                    if (items?.count ?? 0) > 1 { Button("Skip") { index = (index + 1) % (items?.count ?? 1) } }
                }
                .disabled(isWorking)
                .padding(.top, 44)
                if let error = model.player.errorMessage {
                    Label(error, systemImage: "exclamationmark.triangle").font(.system(size: 26)).foregroundStyle(.orange).padding(.top, 26)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func panel(_ label: String, _ length: String?, _ filename: String?, isDifferent: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label).font(.system(size: 24)).foregroundStyle(.secondary)
            if let length { Text(length).font(.system(size: 40, weight: .semibold)).monospacedDigit().foregroundStyle(isDifferent ? AnyShapeStyle(.orange) : AnyShapeStyle(.white)) }
            if let filename { Text(filename.split(separator: "/").last.map(String.init) ?? filename).font(.system(size: 24)).lineLimit(2) }
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.white.opacity(0.08), in: .rect(cornerRadius: 28))
    }

    /// Always on this Apple TV, even while it's controlling something else.
    private func isAuditioning(_ item: ActivityItem) -> Bool {
        model.player.state != .idle && item.preview?.streamPath != nil && model.player.current?.mediaKey == item.preview?.streamPath
    }

    private func listen(to item: ActivityItem) {
        guard let song = item.preview else { return }
        if isAuditioning(item) { model.player.togglePlayPause() } else { model.audition(song) }
    }

    private func decide(_ item: ActivityItem, _ action: @escaping (AurralClient, String) async throws -> Void) {
        guard let id = item.jobID, !isWorking else { return }
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                try await model.load { try await action($0, id) }
                if isAuditioning(item) { model.player.stop() }
                items?.removeAll { $0.id == item.id }
                index = min(index, max(0, (items?.count ?? 1) - 1))
                // Back to Preview, so pressing twice can't decide about the next one.
                isWorking = false
                try? await Task.sleep(for: .milliseconds(50))
                previewIsFocused = true
                await model.activity.refresh()
            } catch is CancellationError {
            } catch {
                failure = error.explanation
            }
        }
    }

    private func load() async {
        error = nil
        do {
            items = try await model.load { try await $0.activity() }.review.filter(\.canReview)
            previewIsFocused = true
        } catch is CancellationError {
        } catch {
            if items == nil { self.error = error.explanation }
        }
    }
}

// MARK: - Rows

private struct ActivityRow<Trailing: View>: View {
    let title: String
    let subtitle: String
    let imagePath: String?
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 26) {
            Artwork(path: imagePath, size: .grid, cornerRadius: 8).frame(width: 72)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 29, weight: .medium)).lineLimit(1)
                if !subtitle.isEmpty { Text(subtitle).font(.system(size: 24)).opacity(0.65).lineLimit(1) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing.font(.system(size: 25))
        }
        .frame(height: 96)
    }
}

private struct ActivityItemRow: View {
    let item: ActivityItem
    var showsDate = false

    var body: some View {
        ActivityRow(title: item.title, subtitle: [item.artist, item.cause].compactMap(\.self).joined(separator: " · "), imagePath: item.artworkPath) {
            VStack(alignment: .trailing, spacing: 10) {
                HStack(spacing: 12) {
                    if item.isAdded { Image(systemName: "checkmark").font(.system(size: 22, weight: .bold)) }
                    if item.status == "failed" { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange) }
                    Text(result).monospacedDigit().opacity(0.75)
                }
                if let progress = item.progress, !showsDate { ProgressLine(fraction: progress).frame(width: 240) }
            }
        }
    }

    private var result: String {
        if let progress = item.progress, !showsDate { return "\(Int(progress * 100))%" }
        guard showsDate, let date = item.date else { return item.result }
        let isToday = Calendar.current.isDateInToday(date)
        return "\(item.result) \(date.formatted(isToday ? .dateTime.hour().minute() : .dateTime.month(.abbreviated).day()))"
    }
}

private struct ProgressLine: View {
    let fraction: Double
    @Environment(\.isFocused) private var isFocused

    var body: some View {
        Capsule().fill(.primary.opacity(0.2))
            .overlay(alignment: .leading) { GeometryReader { Capsule().fill(.foreground).frame(width: $0.size.width * min(max(0, fraction), 1)) } }
            .frame(height: 8)
            .animation(.easeInOut, value: fraction)
    }
}

private extension Int {
    var downloads: String { self == 1 ? "1 download" : "\(formatted()) downloads" }
}

private extension View {
    /// What can be done about one download.
    func itemActions(_ chosen: Binding<ActivityItem?>, failure: Binding<String?>, changed: @escaping () async -> Void) -> some View {
        modifier(ItemActions(chosen: chosen, failure: failure, changed: changed))
    }
}

private struct ItemActions: ViewModifier {
    @Binding var chosen: ActivityItem?
    @Binding var failure: String?
    let changed: () async -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.openPage) private var openPage

    func body(content: Content) -> some View {
        content.confirmationDialog(chosen?.title ?? "", isPresented: Binding { chosen != nil } set: { if !$0 { chosen = nil } }, titleVisibility: .visible, presenting: chosen) { item in
            if let id = item.albumMBID {
                Button("Open album") { openPage(.catalogAlbum(CatalogAlbum(id: id, title: item.album ?? item.title, artist: item.artist ?? ""))) }
            }
            if let job = item.jobID {
                if item.canRetry, model.abilities.addsAlbums { Button("Retry") { run { try await $0.retryDownload(job) } } }
                if item.canCancel { Button("Cancel download", role: .destructive) { run { try await $0.cancelDownload(job) } } }
            }
            Button("Close", role: .cancel) {}
        } message: { item in
            Text([item.artist, item.album, item.cause, item.detail ?? item.result].compactMap(\.self).joined(separator: "\n"))
        }
    }

    private func run(_ request: @escaping (AurralClient) async throws -> Void) {
        Task {
            do {
                try await model.load(request)
                await changed()
            } catch is CancellationError {
            } catch {
                failure = error.explanation
            }
        }
    }
}
