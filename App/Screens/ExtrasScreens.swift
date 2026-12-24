import AurralKit
import CoreImage.CIFilterBuiltins
import SwiftUI

// Credits and concerts.

struct CreditsScreen: View {
    let title: String
    let artworkPath: String?
    let credits: AlbumCredits
    @Environment(\.openPage) private var openPage

    var body: some View {
        HStack(alignment: .top, spacing: 100) {
            VStack(alignment: .leading, spacing: 30) {
                Artwork(path: artworkPath, size: .large).frame(width: 540, height: 540).shadow(color: .black.opacity(0.4), radius: 40, y: 24)
                Text("Credits").titleStyle(54)
                Text(title).font(.system(size: 29, weight: .medium)).foregroundStyle(.secondary).lineLimit(2).padding(.top, -20)
            }
            .frame(width: 540, alignment: .leading)
            ScrollView {
                VStack(alignment: .leading, spacing: 44) {
                    ForEach(credits.groups) { group in
                        section(group.title) {
                            ForEach(group.people) { person in
                                Button { openPage(.catalogArtist(person)) } label: {
                                    HStack {
                                        Text(person.name).lineLimit(1)
                                        Spacer()
                                    }
                                    .font(.system(size: 31, weight: .medium)).frame(height: 72)
                                }
                                .buttonStyle(RowButtonStyle())
                            }
                        }
                    }
                    ForEach(credits.connections) { connection in
                        section(connection.title) {
                            ForEach(connection.songs, id: \.self) { song in
                                // Focusable so the page can scroll this far.
                                Text(song).font(.system(size: 31, weight: .medium)).lineLimit(1).frame(maxWidth: .infinity, minHeight: 66, alignment: .leading).padding(.horizontal, 28).focusable()
                            }
                        }
                    }
                }
                .padding(.vertical, 20).padding(.horizontal, 30)
            }
            .scrollClipDisabled()
            .focusSection()
        }
        .padding(.top, 90)
        .background { ArtworkBackdrop(path: artworkPath) }
    }

    private func section(_ title: String, @ViewBuilder rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 25, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 28).padding(.bottom, 6)
            rows()
        }
    }
}

/// Dates an artist is playing. Choosing one offers the tickets to a phone.
struct ShowList: View {
    let title: String
    let shows: [Show]
    /// Nil for a list that mixes artists.
    var artist: String?
    @State private var chosen: Show?

    var body: some View {
        VStack(alignment: .leading, spacing: 34) {
            Text(title).titleStyle(38)
            ScrollView(.horizontal) {
                LazyHStack(spacing: 30) {
                    ForEach(shows) { show in
                        Button { chosen = show } label: { card(show) }.buttonStyle(.card)
                    }
                }
            }
            .scrollClipDisabled()
            .scrollIndicators(.hidden)
        }
        .focusSection()
        .fullScreenCover(item: $chosen) { ShowScreen(show: $0, artist: artist ?? $0.artists) }
    }

    private func card(_ show: Show) -> some View {
        HStack(spacing: 28) {
            VStack(spacing: 0) {
                Text(show.day?.formatted(.dateTime.month(.abbreviated)).uppercased() ?? "TBA").font(.system(size: 24, weight: .bold)).foregroundStyle(.secondary)
                Text(show.day?.formatted(.dateTime.day()) ?? "–").titleStyle(60)
            }
            .frame(width: 100)
            VStack(alignment: .leading, spacing: 4) {
                Text(artist == nil ? show.artists ?? show.place : show.place).font(.system(size: 31, weight: .semibold))
                Text(show.venueName ?? "Venue to be announced").font(.system(size: 25)).foregroundStyle(.secondary)
                if let note = note(show) { Text(note).font(.system(size: 23, weight: .medium)).opacity(0.85) }
            }
            .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(30)
        .frame(width: 560, height: 180)
        .background(.white.opacity(0.08))
    }

    private func note(_ show: Show) -> String? {
        let distance = show.distance.map { Measurement(value: $0, unit: UnitLength.miles).formatted(.measurement(width: .abbreviated, usage: .road)) }
        if artist == nil { return [show.city, distance].compactMap { $0 }.joined(separator: " · ") }
        return show.near == true ? "Near you" + (distance.map { " · \($0)" } ?? "") : distance
    }
}

/// One concert, with a code to scan, since a TV is no place to buy tickets.
private struct ShowScreen: View {
    let show: Show
    let artist: String?

    var body: some View {
        HStack(spacing: 120) {
            VStack(alignment: .leading, spacing: 14) {
                if let day = show.day { Text(day.formatted(.dateTime.weekday(.wide).month(.wide).day())).font(.system(size: 36, weight: .semibold)).foregroundStyle(.secondary) }
                Text(artist ?? show.place).titleStyle(90).lineLimit(3).minimumScaleFactor(0.6)
                Text([show.venueName, show.place].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: ", ")).font(.system(size: 36, weight: .medium)).opacity(0.85)
            }
            .frame(maxWidth: 900, alignment: .leading)
            if let tickets = show.tickets, let code = Self.code(tickets.absoluteString) {
                VStack(spacing: 28) {
                    Image(decorative: code, scale: 1).interpolation(.none).resizable().frame(width: 420, height: 420)
                        .padding(36).background(.white, in: .rect(cornerRadius: 36))
                    Text("Scan for tickets").font(.system(size: 31, weight: .semibold))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { Color.black.ignoresSafeArea() }
        .focusable()
    }

    private static func code(_ text: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        return filter.outputImage.flatMap { CIContext().createCGImage($0, from: $0.extent) }
    }
}
