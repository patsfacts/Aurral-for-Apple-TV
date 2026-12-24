import AurralKit
import SwiftUI

@main
struct AurralTVApp: App {
    @State private var model = AppModel()

    init() {
        Typeface.register()
        Screensaver.bringOver()
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if model.session == nil {
                    SignInScreen()
                } else {
                    MainScreen()
                }
            }
            .environment(model)
            .environment(model.player)
            .environment(model.images)
        }
    }
}
