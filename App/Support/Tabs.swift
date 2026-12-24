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

/// Where things sit on the line at the top of the screen, which the menu's own
/// label is on too.
enum TopLine {
    static let center: CGFloat = 82
    /// Down to where a page begins.
    static let height: CGFloat = 132
    /// Clear of the longest label.
    static let tabs: CGFloat = 290
}

/// A main item with its pages as tabs, on one line between the menu's label and
/// what's playing. Moving along them only highlights; Select opens one. They
/// scroll away with the page, and Back brings them up again.
struct TabbedPage<Choice: Hashable & CaseIterable & RawRepresentable, Content: View>: View where Choice.RawValue == String {
    @Binding var tab: Choice
    @ViewBuilder let content: (Choice) -> Content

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
                .padding(.leading, TopLine.tabs - 80)
                .frame(height: 60)
                .padding(.top, TopLine.center - 30)
                .frame(height: TopLine.height, alignment: .top)
                .zIndex(1)
                content(tab)
                    .frame(maxWidth: .infinity, minHeight: 700, alignment: .top)
                    .onExitCommand { focused = tab }
            }
        }
        .ignoresSafeArea(edges: .top)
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
    @State private var place = PagePlace()
    @State private var isReady = false

    func body(content: Content) -> some View {
        content
            .environment(\.pagePlace, place)
            .overlay(alignment: .topTrailing) {
                PlayingButton()
                    // Reached from the top of a page only, and never the first
                    // thing chosen when one opens.
                    .disabled(place.isAway || !isReady)
                    .frame(maxWidth: isAlone ? .infinity : nil, alignment: .trailing)
                    .modifier(FocusSection(isOn: isAlone))
                    .frame(height: TopLine.center * 2)
                    .ignoresSafeArea(edges: .top)
            }
            .task {
                try? await Task.sleep(for: .seconds(1))
                isReady = true
            }
    }
}

extension View {
    /// For the scroll view that is the whole page.
    func pageScroll() -> some View { modifier(PageScroll()) }
    func playingButton(isAlone: Bool = false) -> some View { modifier(WithPlayingButton(isAlone: isAlone)) }
}

/// A page with a title and buttons, which scrolls unless a tab row does that.
struct PageFrame<Buttons: View, Content: View>: View {
    let title: String
    @ViewBuilder let buttons: Buttons
    @ViewBuilder let content: Content
    @Environment(\.tabRow) private var tabRow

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
                buttons
            }
            .frame(minHeight: 66)
            // Under tabs, Up from the left goes straight to those.
            .modifier(FocusSection(isOn: tabRow == nil))
            content
        }
        .padding(.bottom, 60)
    }
}

private struct FocusSection: ViewModifier {
    let isOn: Bool

    func body(content: Content) -> some View { if isOn { content.focusSection() } else { content } }
}

/// Six across, for lists that are here in full.
struct CardGrid<Item: Identifiable, Label: View>: View {
    let items: [Item]
    let page: (Item) -> Page
    @ViewBuilder let card: (Item) -> Label
    @Environment(\.openPage) private var openPage

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(260), spacing: 40, alignment: .top), count: 6), spacing: 60) {
            ForEach(items) { item in
                Button { openPage(page(item)) } label: { card(item) }.buttonStyle(.borderless)
            }
        }
        .focusSection()
    }
}
