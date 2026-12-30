import AurralKit
import PlaybackKit
import SwiftUI

struct SettingsScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openPage) private var openPage
    @AppStorage(Screensaver.key) private var screensaver = Screensaver.standard
    @State private var choosesScreensaver = false
    @AppStorage("surprises") private var surprises = true
    @AppStorage(AppModel.AskWho.key) private var askWho = AppModel.AskWho.later
    @State private var choosesAskWho = false
    @State private var confirmsSignOut = false
    @State private var chosen: Person?
    @State private var removing: Person?

    var body: some View {
        @Bindable var model = model
        ScrollView {
            VStack(alignment: .leading, spacing: 50) {
                Text("Settings").titleStyle(57)
                SettingsSection("Playback", note: "These change the sound, so they’re off until you turn them on. Signal path shows what’s in use.") { SoundControls() }
                SettingsSection("Queue", note: model.isAlone ? nil : model.people.current.map { "Only for \($0.name). Everything else on this page is for anyone using this TV." }) {
                    SettingRow(title: "Autoplay", detail: "Similar music when the queue ends", value: model.isAutoplayOn ? "On" : "Off") { model.isAutoplayOn.toggle() }
                    SettingRow(title: "Skip previews", detail: "In albums and playlists where you have some of the tracks", value: model.skipsPreviews ? "On" : "Off") { model.skipsPreviews.toggle() }
                }
                SettingsSection("Now Playing") {
                    SettingRow(title: "Screensaver", detail: "Opens a visualizer when Now Playing is left alone", value: (screensaver > 0 ? "After " : "") + Screensaver.label(screensaver)) { choosesScreensaver = true }
                        .confirmationDialog("Screensaver", isPresented: $choosesScreensaver, titleVisibility: .visible) {
                            ForEach(Screensaver.choices, id: \.self) { choice in
                                Button(Screensaver.label(choice) + (choice == screensaver ? "  ✓" : "")) { screensaver = choice }
                            }
                        }
                    SettingRow(title: "Surprises", detail: "Some songs bring their own weather", value: surprises ? "On" : "Off") { surprises.toggle() }
                }
                SettingsSection("Audio engine") { AudioControls() }
                if let recap = model.wrapped {
                    SettingsSection("Wrapped") { SettingRow(title: "Your \(String(recap.year)) Wrapped", detail: "Your year in music", value: "Watch") { openPage(.wrapped(recap)) } }
                }
                SettingsSection("Account") {
                    SettingRow(title: "Your listening", detail: "What you’ve played, and when", value: "Open") { openPage(.listening) }
                    if let version = model.oldServer {
                        SettingRow(title: "Aurral \(version)", detail: "Activity, Explore and hearts on songs need \(Bootstrap.fullVersion) or later", value: "Check again") { Task { await model.checkVersion() } }
                    }
                }
                people
            }
            .frame(maxWidth: 1200, alignment: .leading)
            .frame(maxWidth: .infinity)
            // Down from Now Playing, which is beside the rows more than over them.
            .focusSection()
            .padding(.vertical, 60)
        }
        .pageScroll()
        .background { Color.black.ignoresSafeArea() }
        .confirmationDialog("Sign out of this server?", isPresented: $confirmsSignOut, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) { model.people.currentID.map(model.remove) }
        }
        .confirmationDialog(chosen?.name ?? "", isPresented: Binding { chosen != nil } set: { if !$0 { chosen = nil } }, titleVisibility: .visible, presenting: chosen) { person in
            if person.id != model.people.currentID { Button("Switch to \(person.name)") { model.choose(person.id) } }
            Button("Remove from this TV", role: .destructive) {
                // Once this dialog has closed, or the next one doesn't open.
                Task {
                    try? await Task.sleep(for: .milliseconds(500))
                    removing = person
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { person in
            Text(person.session.server.url.absoluteString + (person.id != model.people.currentID && model.player.isPlaying ? "\nChanging person stops the music." : ""))
        }
        .removesPerson($removing)
    }

    private var people: some View {
        SettingsSection("People") {
            ForEach(model.people.list) { person in
                let isOn = person.id == model.people.currentID, address = person.session.server.url.absoluteString
                if model.isAlone {
                    SettingRow(title: person.name, detail: address, value: "Sign out") { confirmsSignOut = true }
                } else {
                    SettingRow(title: person.name, detail: address, value: person.needsSignIn ? "Sign in again" : isOn ? "Listening now" : "", person: person) { chosen = person }
                }
            }
            if !model.isAlone {
                SettingRow(title: "Ask who’s listening", detail: "When Aurral opens on this TV", value: askWho.rawValue) { choosesAskWho = true }
                    .confirmationDialog("Ask who’s listening", isPresented: $choosesAskWho, titleVisibility: .visible) {
                        ForEach(AppModel.AskWho.allCases, id: \.self) { choice in
                            Button(choice.rawValue + (choice == askWho ? "  ✓" : "")) { askWho = choice }
                        }
                    }
            }
            SettingRow(title: "Add a person", detail: "Everyone keeps their own favorites, playlists and history", value: "Add") { model.signingIn = AppModel.SigningIn() }
        }
    }
}

struct SettingsSection<Rows: View>: View {
    let title: String
    let note: String?
    let rows: Rows

    init(_ title: String, note: String? = nil, @ViewBuilder rows: () -> Rows) {
        self.title = title
        self.note = note
        self.rows = rows()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.system(size: 27, weight: .semibold)).foregroundStyle(.secondary)
            VStack(spacing: 12) { rows }
            if let note { Text(note).font(.system(size: 23)).foregroundStyle(.secondary).padding(.top, 4) }
        }
        .focusSection()
    }
}

struct SettingRow: View {
    let title: String
    var detail: String?
    let value: String
    var person: Person?
    let action: () -> Void

    var body: some View {
        Button(action: action) { SettingLabel(title: title, detail: detail, value: value, person: person) }
            .buttonStyle(RowButtonStyle())
            .background(.white.opacity(0.08), in: .rect(cornerRadius: 16))
    }
}

private struct SettingLabel: View {
    let title: String
    let detail: String?
    let value: String
    let person: Person?

    var body: some View {
        HStack(spacing: 30) {
            if let person { PersonCircle(person: person, size: 56).padding(.trailing, -6) }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).lineLimit(1)
                if let detail { Text(detail).font(.system(size: 23, weight: .regular)).opacity(0.6).lineLimit(1) }
            }
            Spacer()
            Text(value).opacity(0.6).lineLimit(1)
        }
        .font(.system(size: 29, weight: .medium))
        .frame(height: detail == nil ? 76 : 96)
    }
}

/// Volume leveling, crossfade and the equalizer.
struct SoundControls: View {
    @Environment(Player.self) private var player
    @Environment(\.openPage) private var openPage
    @State private var isChoosingCrossfade = false

    private static let lengths = [0.0, 2, 4, 6, 8, 10, 12]

    var body: some View {
        let settings = player.settings
        Group {
            SettingRow(title: "Volume leveling", detail: "Turns loud tracks down to match the rest", value: settings.levelsVolume ? "On" : "Off") { player.settings.levelsVolume.toggle() }
            SettingRow(title: "Crossfade", detail: "Albums stay gapless", value: settings.crossfade.crossfadeLabel) { isChoosingCrossfade = true }
            SettingRow(title: "Equalizer", detail: "Ten bands, with presets", value: settings.isEqualizerOn ? settings.equalizer.presetName ?? "Custom" : "Off") { openPage(.equalizer) }
        }
        .disabled(player.engineKind != .custom)
        .confirmationDialog("Crossfade", isPresented: $isChoosingCrossfade, titleVisibility: .visible) {
            ForEach(Self.lengths, id: \.self) { length in
                Button(length.crossfadeLabel + (length == settings.crossfade ? "  ✓" : "")) { player.settings.crossfade = length }
            }
        }
    }
}

extension Double {
    var crossfadeLabel: String { self > 0 ? "\(Int(self)) seconds" : "Off" }
}

/// Switches engine and rate matching mid-song, so the two can be compared.
struct AudioControls: View {
    @Environment(Player.self) private var player

    var body: some View {
        SettingRow(title: "Player", detail: player.engineKind.detail, value: player.engineKind.label) { player.use(player.engineKind == .custom ? .system : .custom) }
        SettingRow(title: "Match source sample rate", value: player.matchesSourceRate ? "On" : "Off") { player.setMatchesSourceRate(!player.matchesSourceRate) }
    }
}

extension EngineKind {
    var label: String {
        switch self {
        case .custom: "Custom"
        case .system: "Apple’s player"
        }
    }

    var detail: String {
        switch self {
        case .custom: "Needed for leveling, crossfade and the equalizer"
        case .system: "Plays everything as it is, with no sound settings"
        }
    }
}

extension Player {
    /// What's being done to the samples right now.
    var processing: (title: String, detail: String) {
        guard engineKind == .custom, settings.changesSound else { return ("None", "No volume or tone changes.") }
        var parts: [String] = []
        if settings.levelsVolume {
            parts.append(levelingGain.map { $0 < -0.05 ? "leveled by \($0.formatted(.number.precision(.fractionLength(1)))) dB" : "loud enough already, so not leveled" } ?? "no loudness known, so not leveled")
        }
        if settings.equalizerIsActive { parts.append("equalizer on \(settings.equalizer.presetName ?? "Custom")") }
        if settings.softensVocals { parts.append("lead vocal taken down for singing") }
        if settings.crossfade > 0 { parts.append("crossfade of \(Int(settings.crossfade)) seconds between albums") }
        let detail = parts.joined(separator: ", ")
        return ("Changed by you", detail.prefix(1).uppercased() + detail.dropFirst() + ".")
    }
}
