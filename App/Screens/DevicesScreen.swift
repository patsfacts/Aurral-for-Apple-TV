import AurralKit
import PlaybackKit
import SwiftUI

/// Every place this account is playing, and what can be moved where.
struct DevicesScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 50) {
                Text("Devices").titleStyle(57)
                DeviceList()
            }
            .frame(maxWidth: 1400, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 60)
        }
        .scrollClipDisabled()
        .background { ArtworkBackdrop(path: model.deck.current?.artworkPath) }
        .connectNotices()
    }
}

struct DeviceList: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    @Environment(\.openPage) private var openPage

    private var connect: Connect { model.connect }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            DeviceCard(name: "This Apple TV", symbol: "appletv", isActive: connect.remote == nil, isPlaying: player.isPlaying,
                       detail: player.isIdle ? "Nothing playing" : line(player.isPlaying, player.current?.title, player.current?.artist, player.routeName)) {
                if let remote = connect.remote {
                    if remote.current != nil {
                        Button("Move playback here", systemImage: "arrow.down.left.circle") { move(remote.device) }
                    }
                    Button("Stop controlling", systemImage: "xmark") { connect.stopControlling() }
                } else if player.current != nil {
                    Button("Open player", systemImage: "waveform") { openPage(.player) }
                }
            }
            ForEach(connect.others) { device in
                DeviceCard(name: device.name, symbol: device.symbol, isActive: connect.remote?.device.id == device.id, isPlaying: device.isPlaying,
                           detail: device.hasQueue ? line(device.isPlaying, device.trackTitle, device.trackArtist, device.outputLabel) : "Nothing playing") {
                    if connect.busyID == device.id {
                        ProgressView()
                    } else {
                        if device.hasQueue {
                            Button("Play here", systemImage: "arrow.down.left.circle") { move(device) }
                        }
                        if connect.remote?.device.id != device.id {
                            Button("Control", systemImage: "appletvremote.gen4") {
                                connect.control(device)
                                if device.hasQueue { openPage(.player) }
                            }
                            if !player.isIdle || connect.remote != nil {
                                Button("Move there", systemImage: "arrow.up.right.circle") { Task { await connect.move(to: device) } }
                            }
                        } else {
                            Button("Open player", systemImage: "waveform") { openPage(.player) }
                        }
                    }
                }
            }
            if connect.others.isEmpty {
                Text("Open Aurral on your phone or computer, signed in as \(model.session?.user.username ?? "you"), and it will show up here.")
                    .font(.system(size: 27)).foregroundStyle(.secondary).padding(.top, 10)
            }
            if let saved = connect.saved, let song = saved.song {
                DeviceCard(name: connect.savedTitle, symbol: "clock.arrow.circlepath", isActive: false, isPlaying: false,
                           detail: "\(song.title) · \(saved.position.clock) · \(saved.changed.formatted(.relative(presentation: .named)))") {
                    Button("Pick up", systemImage: "play.fill") {
                        connect.pickUpSaved()
                        openPage(.player)
                    }
                    Button("Dismiss") { connect.dismissSaved() }
                }
                .padding(.top, 30)
            }
        }
    }

    private func line(_ isPlaying: Bool, _ title: String?, _ artist: String?, _ output: String?) -> String {
        [isPlaying ? "Playing" : "Paused", title, artist, output].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " · ")
    }

    private func move(_ device: ConnectDevice) {
        Task { if await connect.playHere(device) { openPage(.player) } }
    }
}

private struct DeviceCard<Buttons: View>: View {
    let name: String
    let symbol: String
    let isActive: Bool
    let isPlaying: Bool
    let detail: String
    @ViewBuilder let buttons: Buttons

    var body: some View {
        HStack(spacing: 30) {
            Image(systemName: symbol).font(.system(size: 44)).frame(width: 76).foregroundStyle(isActive ? Color.brand : .white)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 16) {
                    Text(name).font(.system(size: 33, weight: .semibold))
                    if isPlaying { PlayingBars(isPlaying: true).font(.system(size: 24)) }
                }
                Text(detail).font(.system(size: 25)).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            Spacer(minLength: 20)
            HStack(spacing: 16) { buttons }.font(.system(size: 26, weight: .medium)).fixedSize()
        }
        .padding(.horizontal, 36)
        .frame(height: 150)
        .glassEffect(.regular, in: .rect(cornerRadius: 36))
        .focusSection()
    }
}

extension ConnectDevice {
    /// "Mac" rather than "Aurral on Mac", which reads oddly after "Playing on".
    var shortName: String { name.replacingOccurrences(of: "Aurral on ", with: "") }

    var symbol: String {
        if name.contains("Apple TV") { return "appletv" }
        return switch kind {
        case .desktop: "laptopcomputer"
        case .mobile: name.contains("iPad") ? "ipad" : "iphone"
        case .web: "globe"
        }
    }
}

extension SavedQueue {
    var shortName: String { deviceName.replacingOccurrences(of: "Aurral on ", with: "") }
}

extension View {
    /// Says so when another device can't do something, or goes away.
    func connectNotices() -> some View { modifier(ConnectNotices()) }
}

private struct ConnectNotices: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if let notice = model.connect.notice {
                Label(notice, systemImage: "info.circle")
                    .font(.system(size: 27, weight: .medium))
                    .padding(.horizontal, 36).frame(height: 80)
                    .glassEffect(.regular, in: .capsule)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .task(id: notice) {
                        try? await Task.sleep(for: .seconds(5))
                        if !Task.isCancelled { model.connect.notice = nil }
                    }
                    .allowsHitTesting(false)
            }
        }
        .animation(.smooth, value: model.connect.notice)
    }
}
