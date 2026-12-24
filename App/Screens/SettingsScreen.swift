import PlaybackKit
import SwiftUI

struct SettingsScreen: View {
    @Environment(AppModel.self) private var model
    @State private var confirmsSignOut = false

    var body: some View {
        VStack(alignment: .leading, spacing: 40) {
            Text("Settings").titleStyle(57)
            VStack(alignment: .leading, spacing: 16) {
                Text("Audio").font(.system(size: 25, weight: .semibold)).foregroundStyle(.secondary)
                AudioControls()
            }
            VStack(alignment: .leading, spacing: 16) {
                Text("Server").font(.system(size: 25, weight: .semibold)).foregroundStyle(.secondary)
                if let session = model.session {
                    Text("\(session.user.username) at \(session.server.url.absoluteString)")
                }
                Button("Sign out", role: .destructive) { confirmsSignOut = true }
            }
        }
        .frame(maxWidth: 1000, maxHeight: .infinity, alignment: .topLeading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 60)
        .background { Color.black.ignoresSafeArea() }
        .confirmationDialog("Sign out of this server?", isPresented: $confirmsSignOut, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) { model.signOut() }
        }
    }
}

/// Switches engine and rate matching mid-song, so the two can be compared.
struct AudioControls: View {
    @Environment(Player.self) private var player

    var body: some View {
        VStack(spacing: 12) {
            row("Player", player.engineKind.label) { player.use(player.engineKind == .custom ? .system : .custom) }
            row("Match source sample rate", player.matchesSourceRate ? "On" : "Off") {
                player.setMatchesSourceRate(!player.matchesSourceRate)
            }
        }
        .focusSection()
    }

    private func row(_ title: String, _ value: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer()
                Text(value).opacity(0.6)
            }
            .font(.system(size: 29, weight: .medium))
            .frame(height: 76)
        }
        .buttonStyle(RowButtonStyle())
        .background(.white.opacity(0.08), in: .rect(cornerRadius: 16))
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
        case .custom: "Decoded and joined by this app. No volume or tone changes."
        case .system: "Streamed and decoded by AVPlayer."
        }
    }
}
