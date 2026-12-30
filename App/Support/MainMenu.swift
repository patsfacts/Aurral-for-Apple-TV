import SwiftUI

struct MenuItem: Identifiable {
    let id: MainScreen.Place
    let title: String
    let symbol: String
}

/// Whether the main menu is open, and where the focus was on each page.
@Observable
final class MainMenu {
    private struct Last { weak var item: UIFocusItem? }

    private(set) var isOpen = false
    @ObservationIgnored weak var host: PageHostController?
    @ObservationIgnored private var last: [MainScreen.Place: Last] = [:]
    @ObservationIgnored private var covered = Last()

    /// Over `place`, from `item` or wherever the focus is.
    func open(over place: MainScreen.Place, from item: UIFocusItem? = nil) {
        guard !isOpen else { return }
        last[place] = Last(item: item ?? host?.focusedItem)
        isOpen = true
    }

    /// Back to where the focus was on that page, or into it for the first time.
    func close(to place: MainScreen.Place) {
        guard isOpen else { return }
        isOpen = false
        Task { await focusPage(last[place]?.item) }
    }

    /// To the start of the page, for choosing the one that's open already.
    func startOver(_ place: MainScreen.Place) {
        guard isOpen else { return }
        isOpen = false
        last[place] = nil
        Task {
            // Another tab may have to be drawn first.
            try? await Task.sleep(for: .milliseconds(60))
            host?.returnToTop()
            await focusPage(nil)
        }
    }

    /// Something comes over the pages. The circle in the menu isn't a place to
    /// come back to, so then it's wherever the page was before.
    func cover(_ place: MainScreen.Place) {
        guard let item = host.flatMap({ UIFocusSystem.focusSystem(for: $0)?.focusedItem }) else { return covered = last[place] ?? Last() }
        covered = host?.menu.contains(item) == true ? last[place] ?? Last() : Last(item: item)
    }

    /// It has gone again, and the focus returns to where it was.
    func uncover() {
        let item = covered.item
        Task {
            for attempt in 0..<60 {
                try? await Task.sleep(for: .milliseconds(attempt < 10 ? 20 : 100))
                guard !isOpen, let host, let system = UIFocusSystem.focusSystem(for: host) else { return }
                if let item, attempt < 10 {
                    if system.focusedItem === item { return }
                    if host.contains(item) {
                        host.focusPage(item)
                    } else {
                        // On a page that's open over the main ones.
                        system.requestFocusUpdate(to: item)
                        system.updateFocusIfNeeded()
                    }
                } else {
                    if system.focusedItem != nil { return }
                    host.focusPage(nil)
                }
            }
        }
    }

    /// For a link to a page, whatever was open before.
    func leave() {
        isOpen = false
        Task { await focusPage(nil) }
    }

    /// Asks until the focus is there: the page can't take it until it's drawn as
    /// enabled again, and a new one may still be loading.
    private func focusPage(_ item: UIFocusItem?) async {
        for attempt in 0..<150 {
            try? await Task.sleep(for: .milliseconds(attempt < 10 ? 20 : 100))
            guard !isOpen, let host, !host.pageIsFocused else { return }
            // It may have gone while the menu was open.
            host.focusPage(attempt < 10 ? item : nil)
        }
    }
}

/// What a main page can ask of the menu beside it. Comparable, so passing it
/// down doesn't redraw the page.
struct PageMenu: Equatable {
    let menu: MainMenu
    let place: MainScreen.Place

    nonisolated static func == (a: PageMenu, b: PageMenu) -> Bool { a.menu === b.menu && a.place == b.place }

    func open() { menu.open(over: place) }
    func returnToTop() { menu.host?.returnToTop() }
}

/// The main menu: a strip of icons beside a main page, which widens to show
/// their names once the focus is in it.
struct MenuStrip: View {
    /// Room for the strip, on top of the usual margin.
    static let room: CGFloat = 80
    static let closedWidth: CGFloat = 130
    /// With its shadow.
    static let openWidth: CGFloat = 480
    static let ease = Animation.timingCurve(0.22, 1, 0.36, 1, duration: 0.2)

    let items: [MenuItem]
    /// Who's listening, with two or more to choose from.
    let person: Person?
    let menu: MainMenu
    @Binding var place: MainScreen.Place
    let askWho: () -> Void
    /// Shows the first tab of the page that's open.
    let goHome: () -> Void

    @FocusState private var focused: MainScreen.Place?
    @State private var move: (heading: UIFocusHeading, from: UIFocusItem?)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        strip
            .padding(.leading, 40)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            // As tall as the screen, so Left finds it from any row.
            .focusSection()
            .ignoresSafeArea()
            .animation(reduceMotion ? nil : Self.ease, value: menu.isOpen)
            .onReceive(NotificationCenter.default.publisher(for: UIFocusSystem.didUpdateNotification)) { note in
                guard let context = note.focusContext else { return }
                move = (context.focusHeading, context.previouslyFocusedItem)
                openIfEntered()
            }
            // When the focus can't get here by itself, Left comes to nothing.
            .onReceive(NotificationCenter.default.publisher(for: UIFocusSystem.movementDidFailNotification)) { note in
                if note.focusContext?.focusHeading == .left, menu.host?.pageIsFocused == true { menu.open(over: place) }
            }
            .onChange(of: focused) { openIfEntered() }
            .onChange(of: menu.isOpen) { if menu.isOpen { focused = place } }
    }

    /// The focus can also land here because a page has nothing else yet, which
    /// isn't asking for the menu.
    private func openIfEntered() {
        if focused != nil, !menu.isOpen, let move, move.heading == .left { menu.open(over: place, from: move.from) }
    }

    private var strip: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let person {
                Button {
                    guard menu.isOpen else { return menu.open(over: place) }
                    menu.close(to: place)
                    askWho()
                } label: { Text(person.name) }
                    .buttonStyle(MenuRowStyle(person: person, isCurrent: false, isOpen: menu.isOpen))
                    .focused($focused, equals: .who)
                    .disabled(!menu.isOpen)
                    .accessibilityLabel("\(person.name), change who’s listening")
                    .accessibilityHidden(!menu.isOpen)
                    .padding(.bottom, 8)
            }
            ForEach(items) { item in
                Button { choose(item.id) } label: { Text(item.title) }
                    .buttonStyle(MenuRowStyle(symbol: item.symbol, isCurrent: item.id == place, isOpen: menu.isOpen))
                    .focused($focused, equals: item.id)
                    .disabled(!menu.isOpen && item.id != place)
                    // While it's closed the name isn't drawn, and the icon's would be read.
                    .accessibilityLabel(item.title)
                    .accessibilityAddTraits(item.id == place ? .isSelected : [])
                    .accessibilityHidden(!menu.isOpen && item.id != place)
            }
        }
        .padding(10)
        .frame(width: menu.isOpen ? 340 : 76, alignment: .leading)
        .background(Color(red: 38 / 255, green: 38 / 255, blue: 44 / 255), in: .rect(cornerRadius: 38))
        .clipShape(.rect(cornerRadius: 38))
        .shadow(color: .black.opacity(menu.isOpen ? 0.5 : 0), radius: 40, y: 20)
        .onMoveCommand { direction in
            if direction == .right { menu.close(to: place) }
            if direction == .left { menu.open(over: place) }
        }
        // Nil once it's open, so Back leaves the app.
        .onExitCommand(perform: menu.isOpen ? nil : { menu.open(over: place) })
    }

    private func choose(_ new: MainScreen.Place) {
        guard menu.isOpen else { return menu.open(over: place) }
        if new == place {
            goHome()
            return menu.startOver(place)
        }
        place = new
        menu.close(to: new)
    }
}

private extension Notification {
    var focusContext: UIFocusUpdateContext? { userInfo?[UIFocusSystem.focusUpdateContextUserInfoKey] as? UIFocusUpdateContext }
}

private struct MenuRowStyle: ButtonStyle {
    var symbol = ""
    var person: Person?
    let isCurrent: Bool
    let isOpen: Bool

    func makeBody(configuration: Configuration) -> some View { Row(configuration: configuration, style: self) }

    private struct Row: View {
        let configuration: Configuration
        let style: MenuRowStyle
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            HStack(spacing: 14) {
                Group {
                    if let person = style.person { PersonCircle(person: person, size: 46) } else { Image(systemName: style.symbol).font(.system(size: 28, weight: .medium)) }
                }
                .frame(width: 56, height: 56)
                configuration.label
                    .font(.system(size: 29, weight: .semibold))
                    .lineLimit(1)
                    .frame(width: 236, alignment: .leading)
                    .opacity(style.isOpen ? 1 : 0)
            }
            .foregroundStyle(isFocused ? .black : .white.opacity(style.isOpen || style.isCurrent ? 1 : 0.8))
            .frame(width: style.isOpen ? 320 : 56, height: 56, alignment: .leading)
            .background(.white.opacity(isFocused ? 0.95 : style.isCurrent ? 0.24 : 0), in: .capsule)
            .contentShape(.capsule)
            .opacity(configuration.isPressed ? 0.8 : 1)
        }
    }
}
