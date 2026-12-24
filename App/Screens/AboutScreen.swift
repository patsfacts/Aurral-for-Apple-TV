import SwiftUI

/// The start of an artist's story, which opens the rest.
struct AboutCard: View {
    let name: String
    let bio: String
    let imagePath: String?
    @Environment(\.openPage) private var openPage

    var body: some View {
        VStack(alignment: .leading, spacing: 34) {
            Text("About").titleStyle(38)
            Button { openPage(.about(name: name, bio: bio, imagePath: imagePath)) } label: {
                HStack(spacing: 50) {
                    Artwork(path: imagePath, size: .grid, placeholder: "music.microphone").frame(width: 260).clipShape(.circle)
                    VStack(alignment: .leading, spacing: 16) {
                        Text(name).titleStyle(46).lineLimit(1)
                        Text(bio).font(.system(size: 28)).lineSpacing(5).lineLimit(4).opacity(0.75)
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(50)
                .background(.white.opacity(0.08))
                .clipShape(.rect(cornerRadius: 32))
            }
            .buttonStyle(.card)
        }
        .focusSection()
    }
}

struct AboutScreen: View {
    let name: String
    let bio: String
    let imagePath: String?
    @State private var scroll = ScrollPosition()
    @State private var offset: CGFloat = 0
    @State private var furthest: CGFloat = 0

    var body: some View {
        HStack(alignment: .top, spacing: 90) {
            Artwork(path: imagePath, size: .large, placeholder: "music.microphone").frame(width: 640).shadow(color: .black.opacity(0.4), radius: 40, y: 24)
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    Text(name).titleStyle(64)
                    ForEach(Array(bio.split(separator: "\n", omittingEmptySubsequences: true).enumerated()), id: \.offset) { Text($1) }
                        .font(.system(size: 33)).lineSpacing(9).foregroundStyle(.white.opacity(0.88))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 20)
            }
            .scrollPosition($scroll)
            .scrollIndicators(.hidden)
            .onScrollGeometryChange(for: CGFloat.self) { max(0, $0.contentSize.height - $0.containerSize.height) } action: { furthest = $1 }
            // The words aren't buttons, so the page scrolls by itself.
            .focusable()
            .onMoveCommand { direction in
                if direction == .down { move(500) } else if direction == .up { move(-500) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { ArtworkBackdrop(path: imagePath) }
    }

    private func move(_ distance: CGFloat) {
        offset = min(max(0, offset + distance), furthest)
        withAnimation(.smooth(duration: 0.5)) { scroll.scrollTo(y: offset) }
    }
}
