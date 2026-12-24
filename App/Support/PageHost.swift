import SwiftUI

/// One of the main pages, with the menu over it. The other pages stay as they
/// were left, off screen, so each is told when it comes and goes and keeps its
/// place. In UIKit because only a parent of both can move the focus from the
/// menu back to exactly where it was.
///
/// What's in the environment doesn't reach them, so `content` has to add it.
struct PageHost<Choice: Hashable, Content: View, Menu: View>: UIViewControllerRepresentable {
    let choice: Choice
    let menu: MainMenu
    @ViewBuilder let content: (Choice) -> Content
    @ViewBuilder let strip: Menu

    func makeUIViewController(context: Context) -> PageHostController {
        let host = PageHostController()
        menu.host = host
        return host
    }

    func updateUIViewController(_ host: PageHostController, context: Context) {
        host.show(choice, AnyView(content(choice)))
        host.menu.rootView = AnyView(strip)
        host.widen(menu.isOpen)
    }
}

final class PageHostController: UIViewController {
    let menu = UIHostingController(rootView: AnyView(EmptyView()))
    private var pages: [AnyHashable: UIHostingController<AnyView>] = [:]
    private var shown: UIHostingController<AnyView>?
    private var wanted: UIFocusItem?
    private var isWide = false

    override var preferredFocusEnvironments: [any UIFocusEnvironment] {
        if let wanted { [wanted] } else if let shown { [shown] } else { [] }
    }

    var focusedItem: UIFocusItem? { UIFocusSystem.focusSystem(for: self)?.focusedItem }
    var pageIsFocused: Bool { focusedItem.map { shown?.contains($0) == true } ?? false }

    override func viewDidLoad() {
        super.viewDidLoad()
        add(menu)
        menu.view.autoresizingMask = .flexibleHeight
        menu.view.frame.size.width = MenuStrip.closedWidth
    }

    /// Whatever the menu's view covers can't be reached by moving the focus, even
    /// where nothing is drawn, so it's only as wide as it has to be.
    func widen(_ isOpen: Bool) {
        guard isOpen != isWide else { return }
        isWide = isOpen
        if isOpen {
            menu.view.frame.size.width = MenuStrip.openWidth
        } else {
            // Once it has finished closing.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [self] in
                if !isWide { menu.view.frame.size.width = MenuStrip.closedWidth }
            }
        }
    }

    func show(_ choice: AnyHashable, _ content: AnyView) {
        let page = pages[choice] ?? UIHostingController(rootView: content)
        page.rootView = content
        guard page !== shown else { return }
        pages[choice] = page
        if let shown {
            shown.willMove(toParent: nil)
            shown.view.removeFromSuperview()
            shown.removeFromParent()
        }
        shown = page
        add(page)
        view.bringSubviewToFront(menu.view)
    }

    /// Moves the focus from the menu to something on the page, or to what the
    /// page itself puts first.
    func focusPage(_ item: UIFocusItem?) {
        wanted = item
        setNeedsFocusUpdate()
        updateFocusIfNeeded()
        wanted = nil
    }

    func returnToTop() {
        func find(_ view: UIView) -> UIScrollView? {
            if let scroll = view as? UIScrollView, scroll.contentSize.height > scroll.bounds.height { return scroll }
            return view.subviews.lazy.compactMap(find).first
        }
        if let scroll = shown.flatMap({ find($0.view) }) {
            scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: -scroll.adjustedContentInset.top), animated: false)
        }
        // What comes first depends on what's on screen.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { self.focusPage(nil) }
    }

    private func add(_ child: UIViewController) {
        child.view.backgroundColor = .clear
        addChild(child)
        child.view.frame = view.bounds
        child.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(child.view)
        child.didMove(toParent: self)
    }
}
