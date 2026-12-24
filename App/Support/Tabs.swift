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

/// A main item with its pages as tabs across the top, as in the desktop app.
/// The tabs scroll away with the page, and Back brings them up again.
struct TabbedPage<Choice: Hashable & CaseIterable & RawRepresentable, Content: View>: View where Choice.RawValue == String {
    @Binding var tab: Choice
    @ViewBuilder let content: (Choice) -> Content

    /// Follows the choice once it rests, so passing over a tab loads nothing.
    @State private var shown: Choice?
    @State private var row = TabRow()
    @FocusState private var isFocused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Picker("Pages", selection: $tab) {
                    ForEach(Array(Choice.allCases), id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.tabs)
                .fixedSize()
                .focused($isFocused)
                .frame(maxWidth: .infinity, minHeight: PageFrame<EmptyView, EmptyView>.rowHeight, alignment: .leading)
                .focusSection()
                .zIndex(1)
                content(shown ?? tab)
                    .frame(maxWidth: .infinity, minHeight: 700, alignment: .top)
                    .onExitCommand { isFocused = true }
            }
        }
        .scrollClipDisabled()
        .background { Color.black.ignoresSafeArea() }
        .environment(\.tabRow, row)
        .onChange(of: isFocused) { row.isFocused = isFocused }
        .task(id: tab) {
            guard shown != nil else { return shown = tab }
            try? await Task.sleep(for: .milliseconds(250))
            if !Task.isCancelled { shown = tab }
        }
    }
}

/// A scrolling page with a title and buttons. Under a tab row the title goes,
/// and the buttons move up beside the tabs.
struct PageFrame<Buttons: View, Content: View>: View {
    static var rowHeight: CGFloat { 90 }

    let title: String
    @ViewBuilder let buttons: Buttons
    @ViewBuilder let content: Content
    @Environment(\.tabRow) private var tabRow

    var body: some View {
        if tabRow != nil {
            VStack(alignment: .leading, spacing: 30) {
                HStack(spacing: 20) { buttons }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .frame(height: Self.rowHeight)
                    .padding(.top, -Self.rowHeight)
                content
            }
            .padding(.bottom, 60)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    HStack(spacing: 20) {
                        Text(title).titleStyle(57)
                        Spacer()
                        buttons
                    }
                    .padding(.top, 60)
                    .focusSection()
                    content
                }
                .padding(.bottom, 60)
            }
            .scrollClipDisabled()
            .background { Color.black.ignoresSafeArea() }
        }
    }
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
