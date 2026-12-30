import AurralKit
import PlaybackKit
import SwiftUI

/// Asks who's listening, when the app opens or when somebody wants to switch.
struct WhoScreen: View {
    private enum Choice: Hashable { case person(Person.ID), add }

    let who: AppModel.Who
    @Environment(AppModel.self) private var model
    @State private var removing: Person?
    @FocusState private var focused: Choice?

    var body: some View {
        // On a device being controlled it plays on.
        let isPlaying = model.player.isPlaying
        VStack(spacing: 0) {
            Text("Who’s listening?").titleStyle(76).padding(.top, 206)
            Text("Changing person stops the music.")
                .font(.system(size: 29)).foregroundStyle(.white.opacity(0.75))
                .padding(.top, 18)
                .opacity(isPlaying ? 1 : 0)
                .accessibilityHidden(!isPlaying)
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 100) {
                    ForEach(model.people.list) { person in
                        Button { choose(person) } label: { label(person, isPlaying) }
                            .buttonStyle(CircleStyle { PersonCircle(person: person, size: 220, isBusy: who.chosen == person.id) })
                            .focused($focused, equals: .person(person.id))
                            .contextMenu { Button("Remove from this TV", systemImage: "person.badge.minus", role: .destructive) { removing = person } }
                    }
                    Button { model.signingIn = AppModel.SigningIn() } label: { name("Add a person") }
                        .buttonStyle(CircleStyle {
                            Image(systemName: "plus").font(.system(size: 64, weight: .medium)).foregroundStyle(.white).frame(width: 220, height: 220).background(Color(white: 0.13), in: .circle)
                        })
                        .focused($focused, equals: .add)
                }
                .padding(.vertical, 40)
                // The ring around the first one is wider than its circle.
                .padding(.horizontal, 110)
                .frame(minWidth: 1920)
            }
            .scrollClipDisabled()
            .scrollIndicators(.hidden)
            .focusSection()
            .padding(.top, 60)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .background { Color.black.ignoresSafeArea() }
        // Once somebody is chosen, only their pages come next.
        .onExitCommand(perform: who.chosen != nil ? {} : who.isAsked ? nil : { model.who = nil })
        .defaultFocus($focused, first)
        // The focus is still on its way from the page underneath.
        .task(id: model.signingIn == nil) {
            guard model.signingIn == nil else { return }
            for _ in 0..<10 where focused == nil {
                focused = first
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        .removesPerson($removing)
    }

    private var first: Choice { (who.selected.flatMap { model.people[$0] } ?? model.people.list.first).map { .person($0.id) } ?? .add }

    private func choose(_ person: Person) {
        guard who.chosen == nil else { return }
        // What was opened is for them only.
        model.choose(person.id, then: person.id == who.selected ? who.link : nil)
    }

    private func name(_ text: String) -> some View { Text(text).font(.system(size: 32, weight: .semibold)).lineLimit(1).frame(width: 300) }

    private func label(_ person: Person, _ isPlaying: Bool) -> some View {
        VStack(spacing: 8) {
            name(person.name)
            Group {
                if let server = model.people.server(of: person) { Text(server) }
                if person.needsSignIn { Text("Sign in again").foregroundStyle(.orange) } else if isPlaying, person.id == model.people.currentID { Text("Listening now") }
            }
            .font(.system(size: 24))
            .foregroundStyle(.white.opacity(0.6))
            .lineLimit(1)
            .frame(width: 300)
        }
    }
}

/// Initials in a color, as Aurral has no picture for an account.
struct PersonCircle: View {
    private static let colors = [(0x2F, 0x6F, 0xDE), (0x8B, 0x4F, 0xD9), (0xC2, 0x41, 0x7C), (0x1F, 0x8A, 0x8A), (0x9A, 0x6A, 0x3A), (0x5F, 0x6F, 0x86)]

    let person: Person
    let size: CGFloat
    var isBusy = false

    var body: some View {
        let (red, green, blue) = Self.colors[person.color % Self.colors.count]
        Group {
            if isBusy { ProgressView() } else {
                Text(person.initials).font(.system(size: size * (person.initials.count > 1 ? 0.36 : 0.42), weight: .bold)).foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .background(Color(red: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255), in: .circle)
        .accessibilityHidden(true)
    }
}

/// A circle over a name. A ring goes around it with the focus.
private struct CircleStyle<Picture: View>: ButtonStyle {
    @ViewBuilder let picture: Picture

    func makeBody(configuration: Configuration) -> some View { Item(configuration: configuration, picture: picture) }

    private struct Item: View {
        let configuration: Configuration
        let picture: Picture
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            VStack(spacing: 34) {
                picture
                    .scaleEffect(isFocused ? 238 / 220 : 1)
                    .overlay { Circle().strokeBorder(.white, lineWidth: 6).frame(width: 268, height: 268).opacity(isFocused ? 1 : 0) }
                    .scaleEffect(configuration.isPressed ? 0.96 : 1)
                configuration.label.foregroundStyle(.white.opacity(isFocused ? 1 : 0.8))
            }
            .frame(width: 220)
            .animation(.smooth(duration: 0.2), value: isFocused)
        }
    }
}

extension View {
    /// Asks first, as coming back takes a password.
    func removesPerson(_ person: Binding<Person?>) -> some View { modifier(RemovesPerson(person: person)) }
}

private struct RemovesPerson: ViewModifier {
    @Binding var person: Person?
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content.confirmationDialog("Remove \(person?.name ?? "") from this TV?", isPresented: Binding { person != nil } set: { if !$0 { person = nil } }, titleVisibility: .visible, presenting: person) { person in
            Button("Remove", role: .destructive) { model.remove(person.id) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Favorites, playlists and history stay on the server. Coming back takes a password.")
        }
    }
}
