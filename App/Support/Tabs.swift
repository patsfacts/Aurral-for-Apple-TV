import SwiftUI

/// Told to the page under a tab row, which leaves out its own title and
/// scrolling, and must not take the focus from someone choosing a tab.
@Observable
final class TabRow {
    fileprivate(set) var isFocused = false
}

extension EnvironmentValues {
    @Entry var tabRow: TabRow?
}

/// Where things sit on the line at the top of the screen.
enum TopLine {
    static let center: CGFloat = 82
    /// Down to where a page begins.
    static let height: CGFloat = 132
    static let trailingEdge: CGFloat = 1840
}

/// A main item with its pages as tabs, on one line with what's playing. Moving
/// along them only highlights; Select opens one. They scroll away with the
/// page, and Back brings them up again.
struct TabbedPage<Choice: Hashable & CaseIterable & RawRepresentable, Content: View>: View where Choice.RawValue == String {
    @Binding var tab: Choice
    @ViewBuilder let content: (Choice) -> Content

    @Environment(\.pagePlace) private var place
    @State private var row = TabRow()
    @FocusState private var focused: Choice?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 2) {
                    ForEach(Array(Choice.allCases), id: \.self) { choice in
                        Button(choice.rawValue) { tab = choice }
                            .buttonStyle(TabButtonStyle(isOpen: choice == tab))
                            .focused($focused, equals: choice)
                            .accessibilityAddTraits(choice == tab ? .isSelected : [])
                    }
                }
                .background(Color(white: 0.13), in: .capsule)
                .focusSection()
                // From below, the open one rather than the nearest.
                .defaultFocus($focused, tab, priority: .userInitiated)
                // The row's own edge is outside its words.
                .padding(.leading, -4)
                .frame(height: 60)
                .padding(.top, TopLine.center - 30)
                .frame(height: TopLine.height, alignment: .top)
                .zIndex(1)
                content(tab)
                    .frame(maxWidth: .infinity, minHeight: 700, alignment: .top)
                    .onExitCommand(perform: place?.isAway == true ? { focused = tab } : nil)
            }
        }
        .ignoresSafeArea(edges: .top)
        // The same margin as the safe area's, but inside the page. tvOS leaves
        // the safe area out when it works out what's being held, so the first
        // cover of six was off the page, and its menu didn't open.
        .contentMargins(.leading, 80 + MenuStrip.room, for: .scrollContent)
        .ignoresSafeArea(edges: .leading)
        .pageScroll()
        .background { Color.black.ignoresSafeArea() }
        .environment(\.tabRow, row)
        .onChange(of: focused) { row.isFocused = focused != nil }
    }
}

private struct TabButtonStyle: ButtonStyle {
    let isOpen: Bool

    func makeBody(configuration: Configuration) -> some View { Label(configuration: configuration, isOpen: isOpen) }

    private struct Label: View {
        let configuration: Configuration
        let isOpen: Bool
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .font(.system(size: 27, weight: .semibold))
                .foregroundStyle(isFocused ? .black : .white.opacity(isOpen ? 1 : 0.7))
                .padding(.horizontal, 28)
                .frame(height: 60)
                .background(isFocused ? .white : .white.opacity(isOpen ? 0.26 : 0), in: .capsule)
                .scaleEffect(isFocused ? 1.06 : 1)
                .opacity(configuration.isPressed ? 0.8 : 1)
                .animation(.smooth(duration: 0.18), value: isFocused)
        }
    }
}

/// Whether a page is scrolled away from its top.
@Observable
final class PagePlace {
    fileprivate(set) var isAway = false
}

extension EnvironmentValues {
    @Entry var pagePlace: PagePlace?
    /// On the main pages only, which have it beside them.
    @Entry var pageMenu: PageMenu?
}

private struct PageScroll: ViewModifier {
    @Environment(\.pagePlace) private var place

    func body(content: Content) -> some View {
        content
            .scrollClipDisabled()
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 40 } action: { _, isAway in place?.isAway = isAway }
    }
}

/// What's playing, top right, on a page of its own or under the tabs.
private struct WithPlayingButton: ViewModifier {
    /// Nothing else is on the top line, so Up from anywhere finds it.
    let isAlone: Bool
    let isShown: Bool
    @Environment(\.pageMenu) private var menu
    @State private var place = PagePlace()
    @State private var isReady = false
    @State private var overhang: CGFloat = 0
    /// It opened the page that's over this one, so Back comes back to it.
    @State private var wasOpened = false
    @FocusState private var isOnButton: Bool

    func body(content: Content) -> some View {
        content
            .environment(\.pagePlace, place)
            // Under tabs, a page long enough to scroll reaches the edge of the screen.
            .onGeometryChange(for: CGFloat.self) { max(0, $0.frame(in: .global).maxX - TopLine.trailingEdge) } action: { overhang = $0 }
            .overlay(alignment: .topTrailing) {
                if isShown {
                    PlayingButton { wasOpened = true }
                        .focused($isOnButton)
                        // Reached from the top of a page only, and never the first
                        // thing chosen when one opens.
                        .disabled(place.isAway || !isReady)
                        .frame(maxWidth: isAlone ? .infinity : nil, alignment: .trailing)
                        .modifier(FocusSection(isOn: isAlone))
                        .frame(height: TopLine.center * 2)
                        .padding(.trailing, overhang)
                        .ignoresSafeArea(edges: .top)
                }
            }
            .task {
                try? await Task.sleep(for: .seconds(1))
                isReady = true
            }
            .onAppear {
                guard wasOpened else { return }
                wasOpened = false
                Task {
                    // Pages with a first choice of their own make it as they return.
                    try? await Task.sleep(for: .milliseconds(400))
                    isOnButton = true
                }
            }
            // Any other page is closed by Back.
            .onExitCommand(perform: menu.map { menu in { goBack(menu) } })
    }

    /// To the top of the page first, and from there to the menu.
    private func goBack(_ menu: PageMenu) {
        guard place.isAway else { return menu.open() }
        menu.returnToTop()
    }
}

extension View {
    /// For the scroll view that is the whole page.
    func pageScroll() -> some View { modifier(PageScroll()) }
    func playingButton(isAlone: Bool = false, isShown: Bool = true) -> some View { modifier(WithPlayingButton(isAlone: isAlone, isShown: isShown)) }
}

/// A page with a title and buttons, which scrolls unless a tab row does that.
struct PageFrame<Buttons: View, Content: View>: View {
    let title: String
    /// Up stops at the buttons even from the left. For pages with too little on
    /// them to come at the buttons from below.
    var catchesUp = false
    @ViewBuilder let buttons: Buttons
    @ViewBuilder let content: Content
    @Environment(\.tabRow) private var tabRow
    @State private var buttonsWidth: CGFloat = 0

    var body: some View {
        if tabRow != nil {
            page
        } else {
            ScrollView { page.padding(.top, 60) }
                .pageScroll()
                .background { Color.black.ignoresSafeArea() }
        }
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: 30) {
            HStack(spacing: 20) {
                Text(title).titleStyle(57)
                Spacer()
                Color.clear.frame(width: buttonsWidth, height: 1)
            }
            .frame(minHeight: 66)
            .overlay(alignment: .trailing) {
                HStack(spacing: 20) { buttons }
                    .fixedSize()
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { buttonsWidth = $0 }
                    // Under tabs, Up from the left goes straight to those. A width rather
                    // than a section that comes and goes, which would drop the focus.
                    .frame(maxWidth: tabRow == nil || catchesUp ? .infinity : nil, alignment: .trailing)
                    .focusSection()
            }
            content
        }
        .padding(.bottom, 60)
    }
}

struct FocusSection: ViewModifier {
    let isOn: Bool

    func body(content: Content) -> some View { if isOn { content.focusSection() } else { content } }
}

/// Cards six across, which are a little smaller beside the menu.
struct SixAcross {
    let width: CGFloat, spacing: CGFloat
    static let main = SixAcross(width: 250, spacing: 36)
    static let full = SixAcross(width: 260, spacing: 40)
    var columns: [GridItem] { Array(repeating: GridItem(.fixed(width), spacing: spacing, alignment: .top), count: 6) }
}

/// Six across on a main page, for lists that are here in full.
struct CardGrid<Item: Identifiable, Label: View>: View {
    let items: [Item]
    let page: (Item) -> Page
    @ViewBuilder let card: (Item) -> Label
    @Environment(\.openPage) private var openPage

    var body: some View {
        LazyVGrid(columns: SixAcross.main.columns, spacing: 60) {
            ForEach(items) { item in
                Button { openPage(page(item)) } label: { card(item) }.buttonStyle(.borderless).holdMenu(for: page(item))
            }
        }
        .focusSection()
    }
}
