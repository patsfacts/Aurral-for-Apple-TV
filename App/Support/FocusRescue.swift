import SwiftUI

/// When whatever has the focus goes away, tvOS can leave nothing selected, and
/// then most buttons on the remote do nothing. This notices, and asks for the
/// focus to go wherever the page would first put it.
struct FocusRescue: UIViewRepresentable {
    func makeUIView(context: Context) -> Watcher { Watcher() }
    func updateUIView(_ view: Watcher, context: Context) {}

    final class Watcher: UIView {
        private var watching: Task<Void, Never>?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            watching?.cancel()
            guard window != nil else { return }
            watching = Task { [weak self] in
                var misses = 0
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(300))
                    guard let window = self?.window, let system = UIFocusSystem.focusSystem(for: window) else { continue }
                    // It's also gone for a moment whenever a page changes.
                    misses = system.focusedItem == nil && UIApplication.shared.applicationState == .active ? misses + 1 : 0
                    guard misses >= 2 else { continue }
                    misses = 0
                    system.requestFocusUpdate(to: window)
                    system.updateFocusIfNeeded()
                }
            }
        }
    }
}
